{
  # Background work runs below the desktop. Weights, not quotas: an idle host still gives it
  # every core, and it yields once the desktop wants them. Memory caps are shares of RAM,
  # without swap, so a job that outgrows its cap stalls or dies instead of pushing the
  # desktop out to swap.
  flake.modules.nixos.background-caps =
    { config, lib, ... }:
    {
      # A top-level slice: a weight competes only with its siblings, so the same weight on a
      # service inside system.slice would not lower it below user.slice.
      systemd.slices.ci.sliceConfig = {
        CPUWeight = 20;
        # Takes effect only with a scheduler or controller that honors it: BFQ or iocost.
        IOWeight = 20;
        MemoryHigh = "33%";
        MemoryMax = "45%";
        MemorySwapMax = 0;
      };

      # dockerd, not the runner, starts a job's `services:` containers and build steps, so
      # they reach the slice through the daemon. Every other container lands there too.
      virtualisation.docker.daemon.settings.cgroup-parent = "ci.slice";

      systemd.services =
        lib.mapAttrs' (
          name: _: lib.nameValuePair "github-runner-${name}" { serviceConfig.Slice = "ci.slice"; }
        ) config.services.github-runners
        // {
          # Outside the slice, so a build of the host never competes with CI for its memory.
          nix-daemon.serviceConfig = {
            MemoryHigh = "25%";
            MemoryMax = "40%";
            MemorySwapMax = 0;
          };
        };
      # Desktop tasks preempt idle-policy builds at once.
      nix.daemonCPUSchedPolicy = "idle";
      # Honored only by BFQ, like IOWeight.
      nix.daemonIOSchedClass = "idle";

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
