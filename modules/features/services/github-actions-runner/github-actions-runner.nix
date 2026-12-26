{ config, secretsDir, ... }:
let
  registry = config.flake.modules;
in
{
  # Ephemeral self-hosted GitHub Actions runners that register through a GitHub App. Jobs get
  # the host's nix and Docker; everything else comes from the workflow's own dev shell.
  flake.modules.nixos.github-actions-runner =
    { config, lib, ... }:
    let
      cfg = config.my.githubActionsRunner;
      user = "github-runner";
      # Runner name to the pool it serves.
      runners = lib.concatMapAttrs (
        poolName: pool:
        lib.listToAttrs (
          map (n: lib.nameValuePair "${config.networking.hostName}-${poolName}-${toString n}" pool) (
            lib.range 1 pool.count
          )
        )
      ) cfg.pools;
      names = lib.attrNames runners;
      units = map (name: "github-runner-${name}") names;
      workDir = name: "${cfg.workRoot}/${name}";
      # Shared by every runner, so jobs keep caches between runs; they find it in $CI_CACHE_DIR.
      # It shares the work directories' filesystem, so a store such as pnpm's reflinks from it.
      cacheDir = "${cfg.workRoot}/cache";
    in
    {
      imports = [
        registry.nixos.docker
        registry.nixos.sops
      ];

      options.my.githubActionsRunner = {
        pools = lib.mkOption {
          default = { };
          description = "Runners per repository: a personal account cannot share them between repositories.";
          type = lib.types.attrsOf (
            lib.types.submodule {
              options = {
                url = lib.mkOption {
                  type = lib.types.str;
                  example = "https://github.com/owner/repo";
                  description = "Repository or organization the runners register with.";
                };
                labels = lib.mkOption {
                  type = lib.types.listOf lib.types.str;
                  default = [ ];
                  description = "Labels that workflows select with `runs-on`, besides the defaults.";
                };
                count = lib.mkOption {
                  type = lib.types.ints.positive;
                  default = 1;
                  description = "Number of runners. Each runs one job at a time.";
                };
              };
            }
          );
        };
        githubApp = {
          id = lib.mkOption {
            type = lib.types.ints.positive;
            description = "App ID of the GitHub App that registers the runners.";
          };
          login = lib.mkOption {
            type = lib.types.str;
            description = "Account the App is installed on.";
          };
        };
        workRoot = lib.mkOption {
          type = lib.types.str;
          default = "/var/lib/github-actions-runner";
          description = "Directory that holds each runner's work directory, which is also its HOME.";
        };
      };

      config = {
        sops.secrets."github-actions-runner/github-app-private-key" = {
          sopsFile = secretsDir + "/github-actions-runner.yaml";
          key = "github-app-private-key";
        };

        # The work directories live outside the state directory, so they need a static owner.
        users.users.${user} = {
          isSystemUser = true;
          group = user;
        };
        users.groups.${user} = { };

        # Upstream `count` would give every runner the same workDir, hence one entry each.
        services.github-runners = lib.mapAttrs (name: pool: {
          enable = true;
          inherit (pool) url;
          githubApp = {
            inherit (cfg.githubApp) id login;
            privateKeyFile = config.sops.secrets."github-actions-runner/github-app-private-key".path;
          };
          ephemeral = true;
          extraLabels = pool.labels;
          inherit user;
          group = user;
          workDir = workDir name;
          extraPackages = [ config.virtualisation.docker.package ];
          extraEnvironment.CI_CACHE_DIR = cacheDir;
          serviceOverrides = {
            SupplementaryGroups = [ "docker" ];
            ReadWritePaths = [ cacheDir ];
            # The runner reads /proc/1/cgroup before it starts `services:` containers.
            ProtectProc = "default";
            # Upstream restarts only after a clean exit; a failed registration retries too. An
            # ephemeral runner restarts after every job, so the delay is paid per job.
            Restart = lib.mkForce "always";
            RestartSec = "5s";
          };
        }) runners;

        systemd.tmpfiles.settings.github-actions-runner =
          lib.genAttrs ([ cacheDir ] ++ map workDir names)
            (_: {
              d = {
                inherit user;
                group = user;
                mode = "0700";
              };
            });

        # Same reason as ollama-models: tmpfiles can run before a work root on its own mount
        # exists, and the runner's sandbox fails on a missing work directory.
        systemd.services = {
          github-actions-runner-work = {
            description = "Work directories of the GitHub Actions runners";
            unitConfig.RequiresMountsFor = [ cfg.workRoot ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = "${config.systemd.package}/bin/systemd-tmpfiles --create /etc/tmpfiles.d/github-actions-runner.conf";
            };
          };
        }
        // lib.genAttrs units (_: {
          unitConfig.RequiresMountsFor = [ cfg.workRoot ];
          requires = [ "github-actions-runner-work.service" ];
          after = [ "github-actions-runner-work.service" ];
        });
      };
    };
}
