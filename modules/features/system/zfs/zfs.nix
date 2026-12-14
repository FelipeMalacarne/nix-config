{
  flake.modules.nixos.zfs =
    { config, lib, ... }:
    let
      cfg = config.my.zfs;
      zfs = "${config.boot.zfs.package}/sbin/zfs";
      inExtraPool =
        fs: fs.fsType == "zfs" && lib.elem (lib.head (lib.splitString "/" fs.device)) cfg.extraPools;
    in
    {
      options.my.zfs = {
        hostId = lib.mkOption {
          type = lib.types.strMatching "[0-9a-f]{8}";
          example = "c9f0eb3c";
          description = ''
            The host ID that ZFS records in every pool this host imports. A
            pool last imported under another ID needs a forced import. Keep it
            stable across reinstalls, for example the first 8 hex characters of
            /etc/machine-id.
          '';
        };

        arcMax = lib.mkOption {
          type = lib.types.ints.positive;
          example = 3 * 1024 * 1024 * 1024;
          description = ''
            Upper bound of the ARC, the ZFS read cache, in bytes. Without it,
            the ARC competes with applications for most of the RAM.
          '';
        };

        extraPools = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "media" ];
          description = ''
            Pools outside the boot path, such as a pool on a removable disk.
            Each is imported after the boot pools are mounted, and nothing
            waits for it: when its disk is missing, its import fails alone.
            ZFS or its consumers mount its datasets, never fileSystems.
          '';
        };

        dailySnapshots = lib.mkOption {
          type = lib.types.attrsOf (
            lib.types.submodule {
              options.recursive = lib.mkOption {
                type = lib.types.bool;
                default = false;
                description = "Whether to snapshot the dataset's children too, atomically.";
              };
            }
          );
          default = { };
          example = {
            "rpool/root" = { };
            "rpool/k8s".recursive = true;
          };
          description = ''
            Datasets that sanoid snapshots once a day. It keeps the last
            seven daily snapshots and no other kind.
          '';
        };
      };

      config = {
        assertions = [
          {
            assertion = !lib.any inExtraPool (lib.attrValues config.fileSystems);
            message = "my.zfs.extraPools must not be mounted through fileSystems: that mount would wait for the pool at boot.";
          }
        ];

        boot.supportedFilesystems.zfs = true;
        # A forced import also takes a pool that another system still uses.
        boot.zfs.forceImportRoot = false;
        boot.zfs.extraPools = cfg.extraPools;
        boot.kernelParams = [ "zfs.zfs_arc_max=${toString cfg.arcMax}" ];
        networking.hostId = cfg.hostId;

        services.zfs = {
          autoScrub.enable = true;
          trim.enable = true;
        };

        services.sanoid = lib.mkIf (cfg.dailySnapshots != { }) {
          enable = true;
          # Sanoid's own defaults also keep 48 hourly and 6 monthly snapshots.
          templates.daily = {
            hourly = 0;
            daily = 7;
            monthly = 0;
            yearly = 0;
            autosnap = true;
            autoprune = true;
          };
          datasets = lib.mapAttrs (_: dataset: {
            useTemplate = [ "daily" ];
            recursive = if dataset.recursive then "zfs" else false;
          }) cfg.dailySnapshots;
        };

        # Upstream makes zfs-import.target require each pool's import and
        # orders it before the target. zfs-mount.service, and with it
        # local-fs.target, would then wait up to a minute for a missing disk,
        # and the target would fail.
        systemd.services = lib.genAttrs (map (pool: "zfs-import-${pool}") cfg.extraPools) (_: {
          requiredBy = lib.mkForce [ ];
          before = lib.mkForce [ "shutdown.target" ];
          after = [ "zfs-mount.service" ];
          wantedBy = [ "zfs.target" ];
          # Imports run with -N, and zfs-mount.service has already run.
          postStart = "${zfs} mount -a";
        });
      };
    };
}
