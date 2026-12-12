{
  config,
  inputs,
  self,
  ...
}:
let
  registry = config.flake.modules;
in
{
  flake.modules.nixos.orca =
    { config, lib, ... }:
    let
      inherit (config.my.orca) workspaces;
      user = config.my.user.name;
    in
    {
      options.my.orca.workspaces = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "/data/work/orca";
        description = "Directory that holds Orca's worktrees, bind-mounted at ~/orca/workspaces. Null keeps them in the home.";
      };

      config = lib.mkMerge [
        { home-manager.sharedModules = [ registry.homeManager.orca ]; }
        (lib.mkIf (workspaces != null) {
          # users.users.<name>.home would recurse through fileSystems.
          fileSystems."/home/${user}/orca/workspaces" = {
            device = workspaces;
            fsType = "none";
            options = [
              "bind"
              "nofail"
              "x-systemd.requires-mounts-for=${workspaces}"
            ];
          };
          systemd.tmpfiles.settings.orca.${workspaces}.d = {
            inherit user;
            inherit (config.users.users.${user}) group;
            mode = "0755";
          };
        })
      ];
    };

  flake.modules.homeManager.orca =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      home.packages = [ inputs.orca.packages.${pkgs.stdenv.hostPlatform.system}.default ];

      # Orca sets ORCA_TERMINAL_HANDLE in its terminals and in the structured
      # sessions it starts for workers.
      programs.claude-code.rules = lib.mkIf config.programs.claude-code.enable {
        orca = ''
          # Orca

          When `ORCA_TERMINAL_HANDLE` is set, this session runs inside Orca.
          This rule then replaces the Herdr rule, even when `HERDR_ENV` is `1`.

          - Orca owns worktrees: get one through `orca orchestration worker-start`
            or `orca worktree create`, which run the repository's `orca.yaml`.
            Never use `git worktree add`, `EnterWorktree` or
            `herdr worktree create`.
          - The agent that opens a pull request owns it until it is ready to
            merge: it follows the checks and fixes what fails.
          - That agent merges the pull request only after a clean independent
            verification by another agent that did not write the code, using
            the repository's `verify` skill when it has one.
          - Before saying work is done, show real evidence: the command output,
            check result or artifact that proves it.
          - Orca runs in a buildFHSEnv sandbox that mounts a tmpfs over
            `''${glibc}/etc` only, not over the whole store path. Nix reads store
            contents through this view, so `nix store verify`,
            `nix-store --verify-path`, `nix-store --verify --check-contents`,
            `nix store repair`, `nix-store --dump`, `nix-copy-closure` and
            `nix copy` from the local store see that glibc path as modified.
            Run them in the host namespace through
            `systemd-run --user --pipe --wait --quiet --same-dir --`. A path
            that fails only inside Orca is intact: never repair it.
        '';
      };
    };

  perSystem =
    {
      lib,
      pkgs,
      evalHome,
      mkAssertCheck,
      ...
    }:
    let
      claudeClient.programs.claude-code = {
        enable = true;
        package = pkgs.writeShellScriptBin "claude" "exit 0";
      };
      alone = evalHome [ self.modules.homeManager.orca ];
      withHerdr = evalHome [
        self.modules.homeManager.orca
        self.modules.homeManager.herdr
        claudeClient
      ];
      # Rules wrap at any word, so sentences are compared word by word.
      words = text: lib.filter (w: lib.isString w && w != "") (builtins.split "[[:space:]]+" text);
      says = rule: sentence: lib.hasInfix (toString (words sentence)) (toString (words rule));
      inherit (withHerdr.programs.claude-code.rules) orca herdr;
    in
    {
      checks.orca = mkAssertCheck "orca" [
        {
          assertion = !alone.programs.claude-code.enable && alone.programs.claude-code.rules == { };
          message = "Orca must not enable Claude Code or publish its rule to a disabled client.";
        }
        {
          assertion =
            says orca "When `ORCA_TERMINAL_HANDLE` is set, this session runs inside Orca."
            && says orca "This rule then replaces the Herdr rule, even when `HERDR_ENV` is `1`."
            && says herdr "When `HERDR_ENV` is `1` and `ORCA_TERMINAL_HANDLE` is not set, this session runs inside a Herdr pane and this rule applies."
            && says herdr "Inside Orca, the Orca rule replaces it.";
          message = "Inside Orca the Orca rule must replace the Herdr rule, which applies only outside Orca.";
        }
        {
          assertion =
            says orca "get one through `orca orchestration worker-start` or `orca worktree create`, which run the repository's `orca.yaml`."
            && says orca "Never use `git worktree add`, `EnterWorktree` or `herdr worktree create`.";
          message = "Inside Orca, worktrees must come from Orca, never from git, EnterWorktree or Herdr.";
        }
        {
          assertion =
            says orca "The agent that opens a pull request owns it until it is ready to merge"
            && says orca "That agent merges the pull request only after a clean independent verification by another agent that did not write the code";
          message = "The PR owner must merge only after another agent verifies the PR independently.";
        }
        {
          assertion =
            says orca "mounts a tmpfs over `\${glibc}/etc` only, not over the whole store path."
            && says orca "Run them in the host namespace through `systemd-run --user --pipe --wait --quiet --same-dir --`."
            && says orca "A path that fails only inside Orca is intact: never repair it.";
          message = "Inside Orca, store integrity checks and nix copy must run in the host namespace.";
        }
      ];
    };
}
