{ self, ... }:
let
  package =
    pkgs:
    pkgs.writeShellApplication {
      name = "can-start-worker";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.gawk
      ];
      text = builtins.readFile ./config/can-start-worker.sh;
    };
in
{
  # Agents ask `can-start-worker` before a heavy job, such as a build, a VM or
  # one check of `make check-each`, and wait while it does not answer `sim`.
  flake.modules.homeManager.can-start-worker =
    { pkgs, ... }:
    {
      home.packages = [ (package pkgs) ];
    };

  perSystem =
    {
      lib,
      pkgs,
      evalHome,
      mkAssertCheck,
      ...
    }:
    {
      # It reads the Linux /proc and /sys.
      checks = lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
        can-start-worker = import ./config/test-can-start-worker.nix {
          inherit
            lib
            pkgs
            self
            evalHome
            mkAssertCheck
            ;
          package = package pkgs;
        };
      };
    };
}
