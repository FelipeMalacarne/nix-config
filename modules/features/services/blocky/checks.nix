{ self, ... }:
{
  perSystem =
    {
      lib,
      system,
      fixtures,
      mkAssertCheck,
      ...
    }:
    let
      # Documentation-range addresses; the feature's behavior, not a host's values.
      blocky = fixtures.mkFeatureConfig [
        self.modules.nixos.server
        self.modules.nixos.blocky
        {
          my.blocky = {
            listenAddress = "192.0.2.10";
            lanCidrs = [ "192.0.2.0/24" ];
            metricsCidrs = [ "198.51.100.0/24" ];
            allowedDomains = [
              "a.example"
              "b.example"
            ];
          };
        }
      ];
      service = blocky.services.blocky;
      settings = service.settings;
      firewall = blocky.networking.firewall;
    in
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        blocky = mkAssertCheck "blocky" [
          {
            assertion = service.enable && service.enableConfigCheck;
            message = "Blocky must run on the host with its configuration validated at build time.";
          }
          {
            assertion = settings.ports.dns == [ "192.0.2.10:53" ] && settings.ports.http == "192.0.2.10:4000";
            message = "DNS and metrics must listen only on the LAN address.";
          }
          {
            assertion =
              lib.all
                (
                  proto:
                  lib.hasInfix "-s 192.0.2.0/24 -p ${proto} --dport 53 -j nixos-fw-accept" firewall.extraCommands
                )
                [
                  "udp"
                  "tcp"
                ];
            message = "DNS must be reachable from the LAN over UDP and TCP.";
          }
          {
            assertion =
              lib.hasInfix "-s 198.51.100.0/24 -p tcp --dport 4000 -j nixos-fw-accept" firewall.extraCommands
              && !(builtins.elem 4000 firewall.allowedTCPPorts);
            message = "Metrics must be reachable only from the scraper CIDRs.";
          }
          {
            assertion =
              settings.upstreams.groups.default != [ ]
              && lib.all (lib.hasPrefix "https://") settings.upstreams.groups.default;
            message = "Blocky must resolve through encrypted upstreams.";
          }
          {
            # domainswild2 lists bare names, which Blocky matches exactly and
            # so lets every subdomain of an ad domain through.
            assertion = lib.all (url: !lib.hasSuffix "domainswild2" url) settings.blocking.denylists.ads;
            message = "Blocklists must use wildcard entries so subdomains are blocked too.";
          }
          {
            assertion =
              settings.blocking.clientGroupsBlock.default == [ "ads" ]
              && settings.blocking.allowlists.ads == [ "a.example\nb.example\n" ];
            message = "Every client must be filtered, with the allowed domains as one inline list.";
          }
          {
            assertion = builtins.elem "network-online.target" blocky.systemd.services.blocky.after;
            message = "Blocky must start after the network is online, so its LAN address exists.";
          }
        ];
      };
    };
}
