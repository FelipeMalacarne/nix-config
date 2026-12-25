{ self, ... }:
{
  perSystem =
    {
      lib,
      pkgs,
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
      exporter = selected.services.prometheus.exporters.zfs;
      textfileService = selected.systemd.services.zpool-status-textfile;
      textfileTimer = selected.systemd.timers.zpool-status-textfile;
      withExtraPool = withZfs [ { my.zfs.extraPools = [ "media" ]; } ];
      mediaImport = withExtraPool.systemd.services.zfs-import-media;
      withSnapshots = withZfs [
        {
          my.zfs.dailySnapshots = {
            "rpool/root" = { };
            "rpool/k8s".recursive = true;
          };
        }
      ];
      sanoid = withSnapshots.services.sanoid;
      replicaTo =
        target:
        withZfs [
          {
            my.zfs = {
              extraPools = [ "media" ];
              dailySnapshots = {
                "rpool/root" = { };
                "rpool/rancher/server" = { };
                "rpool/k8s".recursive = true;
              };
              replica.target = target;
            };
          }
        ];
      withReplica = replicaTo "media/replicas";
      syncoid = withReplica.services.syncoid;
      replicaUnits = [
        "rpool-k8s"
        "rpool-rancher-server"
        "rpool-root"
      ];
      unit = name: withReplica.systemd.services."syncoid-${name}";
      execStart = name: (unit name).serviceConfig.ExecStart;
      holds = host: lib.all (check: check.assertion) host.assertions;
      waitsFor = unit: lib.elem unit (mediaImport.requiredBy ++ mediaImport.before);
    in
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        zpool-status-textfile = import ./config/test-zpool-status.nix { inherit pkgs; };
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
              exporter.enable
              && lib.all (flag: lib.elem flag exporter.extraFlags) [
                "--collector.dataset-snapshot"
                "--properties.dataset-snapshot=creation,used"
                "--no-collector.dataset-volume"
              ]
              && lib.any (lib.hasInfix "refquota") exporter.extraFlags;
            message = "The ZFS exporter must run with the snapshot collector exporting the creation time and used space, and with refquota among the dataset properties.";
          }
          {
            assertion =
              textfileService.serviceConfig.Type == "oneshot"
              && textfileService.serviceConfig.User == "zpool-textfile"
              && textfileService.environment.TEXTFILE == "/var/lib/node-exporter-textfile/zpool_status.prom"
              && textfileService.serviceConfig.TimeoutStartSec == "2min"
              && textfileTimer.timerConfig.OnUnitActiveSec == "5min"
              && lib.elem "timers.target" textfileTimer.wantedBy
              && lib.elem "d /var/lib/node-exporter-textfile 0755 zpool-textfile zpool-textfile -" selected.systemd.tmpfiles.rules;
            message = "zpool status must be written every five minutes, by an unprivileged user, to a directory that node-exporter reads through the host root.";
          }
          {
            assertion = !selected.services.sanoid.enable;
            message = "ZFS must not run sanoid without datasets to snapshot.";
          }
          {
            assertion =
              sanoid.enable
              &&
                lib.attrNames sanoid.datasets == [
                  "rpool/k8s"
                  "rpool/root"
                ]
              && sanoid.datasets."rpool/k8s".recursive == "zfs"
              && sanoid.datasets."rpool/root".recursive == false
              && lib.all (dataset: dataset.useTemplate == [ "daily" ]) (lib.attrValues sanoid.datasets);
            message = "Sanoid must snapshot each dataset of my.zfs.dailySnapshots, its children atomically when recursive.";
          }
          {
            assertion =
              sanoid.templates.daily.daily == 7
              && lib.all (kind: sanoid.templates.daily.${kind} == 0) [
                "hourly"
                "monthly"
                "yearly"
              ]
              && sanoid.templates.daily.autosnap
              && sanoid.templates.daily.autoprune;
            message = "Sanoid must keep seven daily snapshots and no hourly, monthly or yearly ones.";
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
          {
            assertion =
              !withSnapshots.services.syncoid.enable && !(withSnapshots.services.sanoid.templates ? replica);
            message = "ZFS must not replicate without my.zfs.replica.target.";
          }
          {
            assertion =
              lib.attrNames syncoid.commands == replicaUnits
              && lib.hasSuffix " rpool/k8s media/replicas/rpool-k8s" (execStart "rpool-k8s")
              && lib.hasSuffix " rpool/rancher/server media/replicas/rpool-rancher-server" (
                execStart "rpool-rancher-server"
              )
              && lib.hasInfix " -r " (execStart "rpool-k8s")
              && !lib.hasInfix " -r " (execStart "rpool-root");
            message = "Syncoid must replicate each dataset of my.zfs.dailySnapshots to a child of the target named after its path, its children too when recursive.";
          }
          {
            assertion = lib.all (
              name:
              lib.hasInfix "--no-sync-snap '--include-snaps=^autosnap_'" (execStart name)
              && lib.intersectLists [ "snapshot" "destroy" ] syncoid.commands.${name}.localSourceAllow == [ ]
            ) replicaUnits;
            message = "Syncoid must send sanoid's snapshots only, and may never take or destroy a snapshot on the source.";
          }
          {
            assertion = lib.all (
              name:
              lib.hasInfix "--sendoptions '' --recvoptions u " (execStart name)
              && lib.hasPrefix "+" (lib.head (unit name).serviceConfig.ExecStartPre)
              && lib.hasSuffix "-syncoid-target" (lib.head (unit name).serviceConfig.ExecStartPre)
            ) replicaUnits;
            message = "A run must fail without its target, and a replica must never mount: syncoid sends no properties and receives unmounted, once a check finds the target, whose mount point every replica inherits, with mountpoint=none.";
          }
          {
            assertion = lib.all (
              name:
              withReplica.systemd.timers."syncoid-${name}".timerConfig.Persistent
              && (unit name).serviceConfig.Type or null == "oneshot"
              && withReplica.systemd.services.sanoid.serviceConfig.Type or null == "oneshot"
              && lib.all (dependency: lib.elem dependency (unit name).after) [
                "sanoid.service"
                "zfs-import-media.service"
              ]
            ) replicaUnits;
            message = "Syncoid must run daily, catch up a missed run, and wait for sanoid's snapshots and the target's pool; both must be oneshot units for that wait to hold.";
          }
          {
            assertion =
              lib.elem "syncoid-rpool-k8s.service" (unit "rpool-root").after
              && lib.elem "syncoid-rpool-rancher-server.service" (unit "rpool-root").after
              && !lib.elem "syncoid-rpool-root.service" (unit "rpool-k8s").after;
            message = "The syncoid units must run one at a time: each revokes the target's permissions that another's first run uses.";
          }
          {
            assertion =
              withReplica.services.sanoid.datasets."media/replicas".useTemplate == [ "replica" ]
              && withReplica.services.sanoid.datasets."media/replicas".recursive == true
              && withReplica.services.sanoid.templates.replica.daily == 30
              && !withReplica.services.sanoid.templates.replica.autosnap
              && withReplica.services.sanoid.templates.replica.autoprune;
            message = "Sanoid must keep 30 daily snapshots of every replica and take none there.";
          }
          {
            assertion = holds withReplica && !holds (replicaTo "rpool/replicas");
            message = "A replica must be on another pool than the datasets it replicates.";
          }
        ];
      };
    };
}
