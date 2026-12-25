{ config, ... }:
let
  inherit (config.networking) hostName;
  inherit (config.my.infrastructure.machines) saradomin;
  lanCidr = "10.10.0.0/22";
  k3sPodCidr = "10.42.0.0/16";
in
{
  my.k3s.tlsSans = [
    saradomin.tailnetAddress
    hostName
    saradomin.tailnetName
  ];

  my.blocky = {
    listenAddress = saradomin.lanAddress;
    lanCidrs = [ lanCidr ];
    metricsCidrs = [ k3sPodCidr ];
  };

  # Public DNS answers *.saradomin.ftm.dev.br with the LAN address; this route
  # carries it to tailnet clients away from home.
  my.tailscale.advertiseRoutes = [ "${saradomin.lanAddress}/32" ];

  # Prometheus runs in a pod. Its scrapes reach the host through cni0, the
  # bridge of the pods' network, so neither the LAN nor the tailnet sees the
  # exporters (ZFS, SMART).
  my.prometheus.scrapeInterfaces = [ "cni0" ];

  # Home Assistant runs on the host network so Wake-on-LAN broadcasts reach the
  # LAN (gielinor: apps/home-assistant). Only Traefik, on the k3s pod network,
  # may reach its port.
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -s ${k3sPodCidr} -p tcp --dport 8123 -j nixos-fw-accept
  '';
}
