{ self, ... }:
{
  perSystem =
    {
      lib,
      system,
      fixtures,
      mkAssertCheck,
      ...
    }:
    let
      withMounts =
        fileSystems:
        fixtures.mkFeatureConfig [
          self.modules.nixos.base
          self.modules.nixos.home-snapshots
          { inherit fileSystems; }
        ];
      subvolume = fsType: {
        device = "/dev/vda";
        inherit fsType;
      };
      btrfs = withMounts {
        "/home" = subvolume "btrfs";
        "/home/.snapshots" = subvolume "btrfs";
      };
      home = btrfs.services.snapper.configs.home;
      holds = host: lib.all (check: check.assertion) host.assertions;
    in
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        home-snapshots = mkAssertCheck "home-snapshots" [
          {
            assertion =
              holds btrfs
              && !holds (withMounts {
                "/home" = subvolume "btrfs";
              })
              && !holds (withMounts {
                "/home" = subvolume "btrfs";
                "/home/.snapshots" = subvolume "ext4";
              })
              && !holds (withMounts {
                "/home" = subvolume "ext4";
                "/home/.snapshots" = subvolume "btrfs";
              });
            message = "home-snapshots must require Btrfs subvolumes at /home and /home/.snapshots.";
          }
          {
            assertion =
              home.SUBVOLUME == "/home"
              && home.TIMELINE_CREATE
              && home.TIMELINE_CLEANUP
              && btrfs.systemd.timers ? snapper-timeline
              && btrfs.systemd.timers ? snapper-cleanup;
            message = "Snapper must take and prune timeline snapshots of /home.";
          }
          {
            # Snapper's defaults would also keep 10 monthly and 10 yearly snapshots.
            assertion =
              home.TIMELINE_LIMIT_MONTHLY == 0
              && home.TIMELINE_LIMIT_QUARTERLY == 0
              && home.TIMELINE_LIMIT_YEARLY == 0;
            message = "Snapper must not keep /home snapshots longer than weekly.";
          }
          {
            assertion = home.ALLOW_USERS == [ btrfs.my.user.name ] && home.SYNC_ACL;
            message = "The primary user must browse and restore snapshots without root.";
          }
        ];
      };
    };
}
