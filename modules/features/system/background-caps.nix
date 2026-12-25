{
  # Background work runs below the desktop. Weights, not quotas: an idle host still gives it
  # every core, and it yields once the desktop wants them. Memory caps are sized for zaros's
  # 30 GiB.
  flake.modules.nixos.background-caps =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      # The runner starts a job's `services:` and its steps' containers through the docker on
      # its PATH, so this one sends them to the slice and leaves dockerd's other containers
      # where they are. buildx starts its docker-container builder through the API, hence the
      # driver option.
      ciDocker = pkgs.writeTextFile {
        name = "docker-in-ci-slice";
        destination = "/bin/docker";
        executable = true;
        text = ''
          #!${pkgs.runtimeShell}
          docker=${config.virtualisation.docker.package}/bin/docker
          case "$1" in
            create | run) exec "$docker" "$1" --cgroup-parent=ci.slice "''${@:2}" ;;
          esac
          case "$1 $2" in
            "container create" | "container run") exec "$docker" "$1" "$2" --cgroup-parent=ci.slice "''${@:3}" ;;
            "buildx create") exec "$docker" buildx create --driver-opt=cgroup-parent=ci.slice "''${@:3}" ;;
          esac
          exec "$docker" "$@"
        '';
      };
    in
    {
      # A top-level slice: a weight competes only with its siblings, so the same weight on a
      # service inside system.slice would not lower it below user.slice.
      systemd.slices.ci.sliceConfig = {
        CPUWeight = 20;
        # Takes effect only with a scheduler or controller that honors it: BFQ or iocost.
        IOWeight = 20;
        # One job peaks at 12 GiB and four or more heavy jobs often overlap. 20 GiB holds the
        # largest job beside three typical ones and leaves 10 GiB for the desktop and builds.
        # Above 18 GiB the slice gives back its page cache before the kernel kills a job.
        MemoryHigh = "18G";
        MemoryMax = "20G";
        # The jobs' Postgres keeps its data in tmpfs, which only swap can take out of RAM.
        MemorySwapMax = "4G";
      };

      systemd.services =
        lib.mapAttrs' (
          name: _:
          lib.nameValuePair "github-runner-${name}" {
            serviceConfig.Slice = "ci.slice";
            # Before the runner's own docker.
            path = lib.mkBefore [ ciDocker ];
          }
        ) config.services.github-runners
        // {
          # Every build runs here, the host's and CI's alike: a job's `nix develop` builds and
          # downloads through this daemon, outside the slice. No MemoryMax, which would kill a
          # build; above this the daemon reclaims and swaps.
          nix-daemon.serviceConfig.MemoryHigh = "10G";
        };
      # Desktop tasks preempt idle-policy builds at once.
      nix.daemonCPUSchedPolicy = "idle";
      # Honored by BFQ and mq-deadline, not by none.
      nix.daemonIOSchedClass = "idle";
      # Each build already uses every core, so 4 at once keep the CPU busy. The default, one per
      # core, runs 16 compilers of every core each and multiplies the daemon's memory peak.
      nix.settings.max-jobs = 4;

      # Orca runs its agents in one scope per daemon, beside the session's apps in app.slice.
      systemd.user.units."orca-daemon-.scope" = {
        overrideStrategy = "asDropin";
        text = ''
          [Scope]
          CPUWeight=20
        '';
      };
    };
}
