{
  # The installed system disk, as nixos-generate-config wrote it. The
  # zaros-btrfs output replaces this file with ./disk.nix; the reinstall
  # that switches layouts is FEL-93's runbook step 4.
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
    { device = "/dev/disk/by-uuid/736bdac5-bc95-48a4-977e-cf74946e1fb6"; }
  ];
}
