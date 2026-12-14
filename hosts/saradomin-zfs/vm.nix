{
  # Boots the layout in QEMU without network beyond the host, reachable with
  # ssh -p 2223 felipe@localhost:
  #   TMPDIR=/data/vm \
  #     nix run .#nixosConfigurations.saradomin-zfs.config.system.build.vmWithDisko
  # The script keeps its disk overlays in TMPDIR. The VM has no media disk.
  virtualisation.vmVariantWithDisko = {
    virtualisation = {
      memorySize = 4096;
      cores = 2;
      graphics = false;
      restrictNetwork = true;
      forwardPorts = [
        {
          from = "host";
          host.port = 2223;
          guest.port = 22;
        }
      ];
    };
    # Lets checks run over SSH. The VM holds no secrets.
    security.sudo.wheelNeedsPassword = false;
  };
}
