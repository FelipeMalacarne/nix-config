{
  # The installed system disk, as nixos-generate-config wrote it. The
  # zaros-btrfs output replaces this file with ./disk.nix; docs/installer.md
  # holds the reinstall that switches layouts.
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/6b85d1a7-4aaf-428d-afa6-8365249f9c2b";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/E936-7E6F";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  swapDevices = [
    {
      device = "/dev/disk/by-uuid/736bdac5-bc95-48a4-977e-cf74946e1fb6";
      # The lowest priority: overflow for zram, which swaps first.
      priority = 0;
    }
  ];
}
