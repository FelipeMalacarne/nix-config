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
    "saradomin.tail34cc60.ts.net"
  ];

  my.adguard-home = {
    listenAddresses = [
      saradomin.lanAddress
      saradomin.tailnetAddress
    ];
    webAddress = saradomin.lanAddress;
    webProxyCidrs = [ k3sPodCidr ];
    lanCidrs = [ lanCidr ];
    zones = [
      "saradomin.ftm.dev.br"
      "saradomin"
    ];
    views = [
      {
        clientCidr = lanCidr;
        answer = saradomin.lanAddress;
      }
      {
        clientCidr = "100.64.0.0/10";
        answer = "100.95.138.31";
      }
    ];
  };

  # Home Assistant runs on the host network so Wake-on-LAN broadcasts reach the
  # LAN (gielinor: apps/home-assistant). Only Traefik, on the k3s pod network,
  # may reach its port.
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -s ${k3sPodCidr} -p tcp --dport 8123 -j nixos-fw-accept
  '';
}
