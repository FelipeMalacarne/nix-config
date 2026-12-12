{ inputs, ... }:
let
  mountOptions = [
    "compress=zstd:1"
    "noatime"
  ];
in
{
  imports = [ inputs.disko.nixosModules.disko ];

  disko.devices.disk.main = {
    # PCIe slot of the 1 TB KINGSTON SNV2S1000G. by-id would publish the serial.
    device = "/dev/disk/by-path/pci-0000:10:00.0-nvme-1";
    type = "disk";
    # vmWithDisko builds an image of this size; it must hold the swap partition.
    imageSize = "40G";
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
        # A partition rather than a Btrfs swap file, so hibernation resumes
        # without a resume_offset.
        swap = {
          size = "34G";
          content = {
            type = "swap";
            resumeDevice = true;
            # The lowest priority: overflow for zram, which swaps first.
            priority = 0;
          };
        };
        root = {
          size = "100%";
          content = {
            type = "btrfs";
            extraArgs = [ "-f" ];
            subvolumes = {
              "@root" = {
                mountpoint = "/";
                inherit mountOptions;
              };
              "@home" = {
                mountpoint = "/home";
                inherit mountOptions;
              };
              "@home-snapshots" = {
                mountpoint = "/home/.snapshots";
                inherit mountOptions;
              };
              "@nix" = {
                mountpoint = "/nix";
                inherit mountOptions;
              };
            };
          };
        };
      };
    };
  };

  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ "/" ];
  };
}
