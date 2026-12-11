{ lib, ... }:
{
  # Boots the layout in QEMU, reachable with ssh -p 2222 felipe@localhost:
  #   systemd-run --user --pty --same-dir -p MemorySwapMax=0 -p MemoryHigh=5G \
  #     -E TMPDIR=/mnt/games/zaros-scratch -- \
  #     nix run .#nixosConfigurations.zaros-btrfs.config.system.build.vmWithDisko
  # The script keeps its disk overlays in TMPDIR, here off the system disk.
  virtualisation.vmVariantWithDisko = {
    virtualisation = {
      memorySize = 4096;
      cores = 4;
      graphics = false;
      forwardPorts = [
        {
          from = "host";
          host.port = 2222;
          guest.port = 22;
        }
      ];
    };
    # QEMU has no NVIDIA GPU, and the VM replaces the nvidia video driver.
    hardware.nvidia-container-toolkit.enable = lib.mkForce false;
    # Lets checks run over SSH. The VM holds no secrets.
    security.sudo.wheelNeedsPassword = false;
  };
}
