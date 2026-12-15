{ inputs, ... }:
let
  # Mounted by NixOS through fileSystems, which orders nested mounts such as
  # /var/lib before /var/lib/rancher/k3s/server.
  mounted = mountpoint: {
    type = "zfs_fs";
    inherit mountpoint;
    options.mountpoint = "legacy";
  };
in
{
  imports = [ inputs.disko.nixosModules.disko ];

  # Disko declares the SSD alone. The media and tank pools are created once
  # by hand, as docs/saradomin-zfs.md describes, so a reinstall never formats
  # the HDDs.
  disko.devices = {
    disk.main = {
      # SATA port of the 512 GB SSD. Kernel names swap with the old HDD on
      # ata-1, and by-id would publish the serial.
      device = "/dev/disk/by-path/pci-0000:00:17.0-ata-2.0";
      type = "disk";
      # vmWithDisko builds an image of this size; it must hold the swap
      # partition and rpool's 30 GiB reservation.
      imageSize = "48G";
      content = {
        type = "gpt";
        partitions = {
          esp = {
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [
                "fmask=0077"
                "dmask=0077"
              ];
            };
          };
          swap = {
            size = "8G";
            content = {
              type = "swap";
              discardPolicy = "both";
              # The lowest priority: overflow for zram, which swaps first.
              priority = 0;
            };
          };
          rpool = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "rpool";
            };
          };
        };
      };
    };

    zpool.rpool = {
      type = "zpool";
      options.ashift = "12";
      rootFsOptions = {
        compression = "lz4";
        atime = "off";
        xattr = "sa";
        acltype = "posixacl";
        mountpoint = "none";
      };
      datasets = {
        root = mounted "/";
        nix = mounted "/nix";
        var = mounted "/var/lib";
        log = mounted "/var/log";
        # rancher/server holds the k3s datastore and cluster CA, and
        # rancher/agent the container images, which need no snapshots.
        rancher = {
          type = "zfs_fs";
          options.mountpoint = "none";
        };
        "rancher/server" = mounted "/var/lib/rancher/k3s/server";
        "rancher/agent" = mounted "/var/lib/rancher/k3s/agent";
        # Parent of the OpenEBS ZFS LocalPV volumes of the ssd, ssd-db and
        # ssd-shared classes, which may take at most 200 GiB together,
        # snapshots included.
        k8s = {
          type = "zfs_fs";
          options = {
            mountpoint = "none";
            quota = "200G";
          };
        };
        # Parent of the ssd-nosnap volumes: metrics and logs, which nobody
        # restores. They stay out of the snapshots and the tank replica,
        # where their rewrites would only take space.
        k8s-nosnap = {
          type = "zfs_fs";
          options = {
            mountpoint = "none";
            quota = "80G";
          };
        };
        # Space that no dataset may take, so a full pool still has room for
        # ZFS itself and for deletes. Lower it to free space in an emergency.
        reserved = {
          type = "zfs_fs";
          options = {
            mountpoint = "none";
            refreservation = "30G";
          };
        };
      };
    };
  };

  my.zfs.dailySnapshots = {
    "rpool/root" = { };
    "rpool/var" = { };
    "rpool/rancher/server" = { };
    "rpool/k8s".recursive = true;
  };
}
