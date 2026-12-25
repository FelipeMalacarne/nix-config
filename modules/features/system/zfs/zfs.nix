{ config, ... }:
let
  registry = config.flake.modules;
in
{
  flake.modules.nixos.zfs =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.zfs;
      zfs = "${config.boot.zfs.package}/sbin/zfs";
      poolOf = dataset: lib.head (lib.splitString "/" dataset);
      inExtraPool = fs: fs.fsType == "zfs" && lib.elem (poolOf fs.device) cfg.extraPools;
      inherit (cfg.replica) target;
      # rpool/k8s goes to <target>/rpool-k8s, through syncoid-rpool-k8s.service.
      # Flat names keep every replica a child of the target, the one dataset
      # that exists before the first run.
      replicas = lib.mapAttrs' (
        dataset: snapshots:
        lib.nameValuePair (lib.replaceStrings [ "/" ] [ "-" ] dataset) {
          inherit dataset;
          inherit (snapshots) recursive;
        }
      ) cfg.dailySnapshots;
      replicating = target != null && cfg.dailySnapshots != { };
      textfileDir = "/var/lib/node-exporter-textfile";
      zpoolStatusMetrics = pkgs.writeShellApplication {
        name = "zpool-status-metrics";
        runtimeInputs = [
          config.boot.zfs.package
          pkgs.coreutils
          pkgs.jq
        ];
        text = builtins.readFile ./config/zpool-status-metrics.sh;
      };
    in
    {
      imports = [ registry.nixos.prometheus-exporters ];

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

        replica.target = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          example = "media/replicas";
          description = ''
            A dataset on another pool that receives every dataset of
            dailySnapshots, with its daily snapshots, once a day. Each lands
            in a child named after its path, so rpool/k8s and its children go
            to <target>/rpool-k8s. The replicas never mount, and they keep
            30 days of daily snapshots. Create the target once, with
            mountpoint=none.
          '';
        };
      };

      config = {
        assertions = [
          {
            assertion = !lib.any inExtraPool (lib.attrValues config.fileSystems);
            message = "my.zfs.extraPools must not be mounted through fileSystems: that mount would wait for the pool at boot.";
          }
          {
            assertion =
              target == null || !lib.elem (poolOf target) (map poolOf (lib.attrNames cfg.dailySnapshots));
            message = "my.zfs.replica.target must be on another pool than the datasets it replicates: a replica on the same disks does not survive their loss.";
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

        # Dataset usage and quotas, pool health, and the creation time of each
        # snapshot, which tells a stale sanoid or syncoid run from a fresh one.
        # The snapshot collector costs one series per snapshot and property, so
        # it exports the creation time and the space used only. The volume collector
        # is off because the pools hold no zvols, only filesystems.
        my.prometheus.exporters = [ "zfs" ];
        services.prometheus.exporters.zfs = {
          extraFlags = [
            "--collector.dataset-snapshot"
            "--properties.dataset-snapshot=creation,used"
            "--no-collector.dataset-volume"
            "--properties.dataset-filesystem=available,used,referenced,refquota,quota,usedbysnapshots,written"
          ];
        };

        # node-exporter's textfile collector reads this directory through the
        # host root that its DaemonSet mounts. zpool status carries what the
        # exporter above cannot: the errors of each vdev, the permanent data
        # errors and the end of the last scrub, so a scrub that finds checksum
        # errors on an ONLINE pool is no longer silent.
        users.users.zpool-textfile = {
          isSystemUser = true;
          group = "zpool-textfile";
        };
        users.groups.zpool-textfile = { };
        systemd.tmpfiles.rules = [ "d ${textfileDir} 0755 zpool-textfile zpool-textfile -" ];
        systemd.timers.zpool-status-textfile = {
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnBootSec = "1min";
            OnUnitActiveSec = "5min";
          };
        };

        services.sanoid = lib.mkIf (cfg.dailySnapshots != { }) (
          lib.mkMerge [
            {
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
            }
            # The replicas receive only daily snapshots, which sanoid prunes
            # there too. The target keeps a month of history, the source a
            # week.
            (lib.mkIf replicating {
              templates.replica = {
                daily = 30;
                autosnap = false;
                autoprune = true;
              };
              datasets.${target} = {
                useTemplate = [ "replica" ];
                recursive = true;
              };
            })
          ]
        );

        services.syncoid = lib.mkIf replicating {
          enable = true;
          # Sanoid runs hourly in UTC and takes the daily snapshots in its
          # first run after 23:59, at 00:00.
          interval = "*-*-* 00:30:00 UTC";
          # Sends sanoid's snapshots, which sanoid prunes on the target too,
          # and never takes or destroys a snapshot on the source.
          commonArgs = [
            "--no-sync-snap"
            "--include-snaps=^autosnap_"
          ];
          localSourceAllow = [
            "hold"
            "send"
          ];
          localTargetAllow = [
            "create"
            "mount"
            "receive"
            "rollback"
          ];
          service = {
            # After a missed run, the timer starts the units at boot: wait
            # for sanoid's snapshots and for the target's pool.
            after = [
              "sanoid.service"
              "zfs-import-${poolOf target}.service"
            ];
            serviceConfig = {
              # Upstream's simple units count as started at once, so units
              # ordered after them would not wait for the transfer.
              Type = "oneshot";
              # A run fails before it sends anything without its target, as
              # when the target's pool is missing. The sends carry no
              # properties, so every replica inherits the target's mount
              # point, which must be none.
              ExecStartPre = [
                "+${pkgs.writeShellScript "syncoid-target" ''
                  mountpoint=$(${zfs} get -H -o value mountpoint ${lib.escapeShellArg target}) || exit 1
                  if [ "$mountpoint" != none ]; then
                    echo "${target} has mountpoint=$mountpoint; its replicas would mount." >&2
                    exit 1
                  fi
                ''}"
              ];
            };
          };
          commands = lib.mapAttrs (name: replica: {
            source = replica.dataset;
            target = "${target}/${name}";
            inherit (replica) recursive;
            # The receive does not mount it either.
            recvOptions = "u";
            # The units run one at a time. A unit's first run receives with
            # permissions on the target that every unit revokes as it ends.
            service.after = map (other: "syncoid-${other}.service") (
              lib.filter (other: other < name) (lib.attrNames replicas)
            );
          }) replicas;
        };

        # Upstream makes zfs-import.target require each pool's import and
        # orders it before the target. zfs-mount.service, and with it
        # local-fs.target, would then wait up to a minute for a missing disk,
        # and the target would fail.
        systemd.services = lib.mkMerge [
          {
            zpool-status-textfile = {
              description = "Write zpool status as Prometheus metrics";
              after = [ "zfs.target" ];
              environment = {
                TEXTFILE = "${textfileDir}/zpool_status.prom";
                JQ_PROGRAM = "${./config/zpool-status.jq}";
              };
              serviceConfig = {
                Type = "oneshot";
                # zpool status blocks on a suspended pool, such as a USB disk
                # unplugged under IO; the staleness of the collected timestamp
                # alerts for the rest.
                TimeoutStartSec = "2min";
                ExecStart = lib.getExe zpoolStatusMetrics;
                User = "zpool-textfile";
                Group = "zpool-textfile";
                # A failed run leaves the old file, whose collected timestamp then
                # ages for alerting to notice.
                ReadWritePaths = [ textfileDir ];
                ProtectSystem = "strict";
                ProtectHome = true;
                PrivateTmp = true;
                PrivateNetwork = true;
                NoNewPrivileges = true;
                ProtectKernelModules = true;
                ProtectControlGroups = true;
                RestrictAddressFamilies = [ "AF_UNIX" ];
                MemoryDenyWriteExecute = true;
                RestrictNamespaces = true;
                LockPersonality = true;
                CapabilityBoundingSet = "";
              };
            };
          }
          (lib.genAttrs (map (pool: "zfs-import-${pool}") cfg.extraPools) (_: {
            requiredBy = lib.mkForce [ ];
            before = lib.mkForce [ "shutdown.target" ];
            after = [ "zfs-mount.service" ];
            wantedBy = [ "zfs.target" ];
            # Imports run with -N, and zfs-mount.service has already run.
            postStart = "${zfs} mount -a";
          }))
          # So that syncoid, ordered after sanoid, waits for its snapshots.
          (lib.mkIf replicating { sanoid.serviceConfig.Type = "oneshot"; })
        ];
      };
    };
}
