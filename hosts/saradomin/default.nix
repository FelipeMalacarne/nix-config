{ self, ... }:
{
  imports = with self.modules.nixos; [
    ./disk.nix
    ./disk-guard.nix
    ./hardware.nix
    ./settings.nix
    ./network.nix
    ./storage.nix
    # profiles
    server
    ai
    # shell
    ssh-credentials
    # services
    blocky
    k3s
    openssh
    tailscale
    # system
    internal-ca
    lan-hosts
    smartd
    zfs
  ];
}
