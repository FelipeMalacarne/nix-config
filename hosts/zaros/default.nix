{ config, self, ... }:
{
  imports = with self.modules.nixos; [
    ./hardware.nix
    ./ext4.nix
    ./settings.nix
    ./desktop.nix
    ./power.nix
    ./backups.nix
    ./data-disk.nix
    ./storage.nix
    # profiles
    base
    desktop
    development
    ai
    # shell
    ssh-credentials
    # dev
    docker
    programming-credentials
    mapa-release
    k8s-credentials
    # ai
    claude-remote-control
    mapa-mcp
    orca
    playwright-mcp-credentials
    # desktop
    hyprland
    umbriel
    noctalia
    noctalia-greeter
    # apps
    chronicle-agent
    recording
    # games
    gaming
    recomplauncher
    # services
    ollama
    openssh
    restic
    tailscale
    wol
    # system
    flatpak
    internal-ca
    nvidia
    rgb
    virtualization
    zram
  ];

  home-manager.users.${config.my.user.name}.imports = with self.modules.homeManager; [
    # dev
    toolchain-cloud
    # toolchain-elixir
    toolchain-go
    toolchain-laravel
    toolchain-node
    toolchain-python
    # ai
    grafana-mcp
    linear-context-skill
    domain-modeling-skill
    # apps
    artcraft
    chronicle
    office
    webapps
    webos-dev-manager
    torrent
    signal
    # games
    scape2011
    microbot
  ];
}
