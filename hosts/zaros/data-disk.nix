{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  user = config.my.user.name;
  # users.users.<name>.home would recurse through fileSystems.
  home = "/home/${user}";
  disk = config.disko.devices.disk.storage;
  partition = disk.content.partitions.data.device;
  # nofail: zaros boots without this disk. A service that keeps its data here
  # requires the mount instead, so it never writes to the system disk. The
  # Docker and nix-daemon sockets wait for these mounts before sockets.target,
  # so a missing disk holds the boot for the device timeout: 10 seconds
  # rather than the default 90. The NVMe appears within 2 seconds.
  area = mountpoint: {
    inherit mountpoint;
    mountOptions = [
      "compress=zstd:1"
      "noatime"
      "nofail"
      "x-systemd.device-timeout=10s"
    ];
  };
  owner = {
    inherit user;
    inherit (config.users.users.${user}) group;
  };
in
{
  imports = [ inputs.disko.nixosModules.disko ];

  # The areas of the data disk. Each service points at its area itself
  # (./data-disk-services.nix), so the layout names no service.
  # vmWithDisko boots the first disk by name, so this one sorts after "main".
  disko.devices.disk.storage = {
    # PCIe slot of the 2 TB KINGSTON SNV3S2000G. by-id would publish the serial.
    device = "/dev/disk/by-path/pci-0000:02:00.0-nvme-1";
    type = "disk";
    # The Disko script of the system disk's reinstall also formats and mounts
    # this disk. Its destroy stage must skip it, because it holds the staging.
    # Step 1 of docs/installer.md wipes it explicitly.
    destroy = false;
    imageSize = "8G";
    content = {
      type = "gpt";
      partitions.data = {
        size = "100%";
        content = {
          type = "btrfs";
          extraArgs = [
            "-L"
            "data"
          ];
          subvolumes = {
            "@games" = area "/data/games";
            "@repos" = area "${home}/repos";
            "@repos-snapshots" = area "${home}/repos/.snapshots";
            "@cache" = area "${home}/.cache";
            # Recordings, kept out of the /home snapshots.
            "@videos" = area "${home}/Videos";
            # Worktrees and other build-heavy work trees.
            "@work" = area "/data/work";
            "@containers" = area "/data/containers";
            "@nix-build" = area "/data/nix-build";
            "@vm" = area "/data/vm";
            # Local AI models, which can be downloaded again.
            "@models" = area "/data/models";
            # Heavy jobs' work files and evidence, and the reinstall staging.
            "@scratch" = area "/data/scratch";
          };
        };
      };
    };
  };

  # Mounting an area under the home before the user exists, as on the first
  # boot after a reinstall, creates the home as root, and a new subvolume's
  # root directory belongs to root. Hand them to the user once mounted.
  systemd.tmpfiles.settings.data-disk = {
    ${home}.d = owner // {
      mode = config.users.users.${user}.homeMode;
    };
    "${home}/.cache".d = owner // {
      mode = "0700";
    };
    "${home}/repos".d = owner // {
      mode = "0755";
    };
    "${home}/Videos".d = owner // {
      mode = "0755";
    };
    "/data/scratch".d = owner // {
      mode = "0700";
    };
    "/data/vm" = {
      d = owner // {
        mode = "0755";
      };
      # Disk images rewrite their blocks in place. New files inherit No_COW
      # from the directory; it does not change files that already hold data.
      h.argument = "+C";
    };
  };

  # tmpfiles runs before the areas are mounted: at boot it races the nofail
  # mounts, and a switch mounts new filesystems after it. Its rules would land
  # on the system disk, below the mount points. This applies them again once
  # every area they name is mounted.
  systemd.services.data-disk-areas = {
    description = "Owners and attributes of the data disk's areas";
    wantedBy = [ "multi-user.target" ];
    unitConfig.RequiresMountsFor = lib.attrNames config.systemd.tmpfiles.settings.data-disk;
    restartTriggers = [ config.environment.etc."tmpfiles.d".source ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${config.systemd.package}/bin/systemd-tmpfiles --create /etc/tmpfiles.d/data-disk.conf";
    };
  };

  # btop lists every subvolume mount as a disk of its own, each with the whole
  # filesystem's size and use. Show the system root and one area per disk.
  home-manager.users.${user}.programs.btop.settings.disks_filter = "/ /data/games";

  # A scrub covers the whole filesystem, whichever area it names.
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ "/data/games" ];
  };

  # Activating this layout while the disk still holds the ext4 filesystem
  # would leave every area unmounted. A missing disk passes: zaros runs
  # without it.
  system.preSwitchChecks.dataDiskLayout = ''
    if [ -e ${lib.escapeShellArg disk.device} ] &&
      [ "$(${pkgs.util-linux}/bin/blkid -s TYPE -o value ${lib.escapeShellArg partition})" != btrfs ]; then
      echo "This configuration mounts ${partition} as Btrfs, but it is not Btrfs. Run step 1 of docs/installer.md first." >&2
      exit 1
    fi
  '';
}
