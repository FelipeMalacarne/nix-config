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
      inherit (fixtures) serverOnly;
      withZfs =
        modules:
        fixtures.mkFeatureConfig (
          [
            self.modules.nixos.server
            self.modules.nixos.zfs
            {
              my.zfs = {
                hostId = "0123abcd";
                arcMax = 1024;
              };
            }
          ]
          ++ modules
        );
      selected = withZfs [ ];
      withExtraPool = withZfs [ { my.zfs.extraPools = [ "media" ]; } ];
      mediaImport = withExtraPool.systemd.services.zfs-import-media;
      holds = host: lib.all (check: check.assertion) host.assertions;
      waitsFor = unit: lib.elem unit (mediaImport.requiredBy ++ mediaImport.before);
    in
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        zfs = mkAssertCheck "zfs" [
          {
            assertion =
              !(serverOnly.boot.supportedFilesystems.zfs or false) && serverOnly.networking.hostId == null;
            message = "The server profile must not enable ZFS.";
          }
          {
            assertion =
              selected.boot.supportedFilesystems.zfs
              && selected.networking.hostId == "0123abcd"
              && lib.elem "zfs.zfs_arc_max=1024" selected.boot.kernelParams;
            message = "Importing zfs must enable ZFS with my.zfs.hostId as the host ID and my.zfs.arcMax as the ARC limit.";
          }
          {
            assertion = selected.services.zfs.autoScrub.enable && selected.services.zfs.trim.enable;
            message = "ZFS must scrub and trim its pools.";
          }
          {
            assertion = !selected.boot.zfs.forceImportRoot;
            message = "ZFS must not force the import of a pool that another system may still use.";
          }
          {
            assertion =
              !(builtins.tryEval (withZfs [ { my.zfs.hostId = "C9F0EB3C"; } ]).networking.hostId).success;
            message = "my.zfs.hostId must be 8 lowercase hex characters.";
          }
          {
            assertion =
              withExtraPool.boot.zfs.extraPools == [ "media" ]
              && lib.elem "zfs.target" mediaImport.wantedBy
              && lib.elem "zfs-mount.service" mediaImport.after
              && lib.hasInfix "mount -a" mediaImport.postStart;
            message = "An extra pool must be imported once the boot pools are mounted, and its datasets mounted then.";
          }
          {
            assertion = lib.all (unit: !waitsFor unit) [
              "zfs-import.target"
              "zfs-mount.service"
              "local-fs.target"
              "multi-user.target"
            ];
            message = "Nothing in the boot may wait for an extra pool: its disk may be missing.";
          }
          {
            assertion =
              holds withExtraPool
              && !holds (withZfs [
                {
                  my.zfs.extraPools = [ "media" ];
                  fileSystems."/media/library" = {
                    device = "media/library";
                    fsType = "zfs";
                  };
                }
              ]);
            message = "An extra pool must not be mounted through fileSystems.";
          }
        ];
      };
    };
}
