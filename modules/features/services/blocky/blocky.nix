{
  flake.modules.nixos.blocky =
    { config, lib, ... }:
    let
      cfg = config.my.blocky;
      metricsPort = 4000;
    in
    {
      options.my.blocky = {
        listenAddress = lib.mkOption {
          type = lib.types.str;
          description = "LAN address on which Blocky serves DNS and its metrics.";
        };

        lanCidrs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "LAN CIDRs allowed through the host firewall to the DNS listener.";
        };

        metricsCidrs = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Source CIDRs allowed to scrape Blocky's Prometheus metrics.";
        };

        allowedDomains = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Domains exempt from the blocklists.";
        };
      };

      config = {
        assertions = [
          {
            assertion = cfg.lanCidrs != [ ];
            message = "my.blocky.lanCidrs must contain at least one network.";
          }
        ];

        services.blocky = {
          enable = true;
          settings = {
            ports = {
              dns = [ "${cfg.listenAddress}:53" ];
              http = "${cfg.listenAddress}:${toString metricsPort}";
            };
            upstreams = {
              groups.default = [
                "https://cloudflare-dns.com/dns-query"
                "https://dns.quad9.net/dns-query"
              ];
              strategy = "parallel_best";
            };
            bootstrapDns = [
              {
                upstream = "https://cloudflare-dns.com/dns-query";
                ips = [
                  "1.1.1.1"
                  "1.0.0.1"
                ];
              }
              {
                upstream = "https://dns.quad9.net/dns-query";
                ips = [
                  "9.9.9.9"
                  "149.112.112.112"
                ];
              }
            ];
            blocking = {
              # Blocky blocks a plain entry only as an exact name; the
              # `*.domain` entries of this format also cover subdomains.
              denylists.ads = [ "https://big.oisd.nl/domainswild" ];
              # An inline list is a multi-line string; Blocky reads a single line as a URL.
              allowlists = lib.optionalAttrs (cfg.allowedDomains != [ ]) {
                ads = [ (lib.concatLines cfg.allowedDomains) ];
              };
              clientGroupsBlock.default = [ "ads" ];
              # Serve DNS while the lists download, so a slow or offline start never blocks resolution.
              loading.strategy = "fast";
            };
            caching.prefetching = true;
            prometheus.enable = true;
          };
        };

        # The listener binds the LAN address, which must exist before Blocky starts.
        systemd.services.blocky = {
          after = [ "network-online.target" ];
          serviceConfig.RestartSec = 5;
        };

        networking.firewall.extraCommands = lib.concatStringsSep "\n" [
          (lib.concatMapStringsSep "\n" (cidr: ''
            iptables -A nixos-fw -s ${cidr} -p udp --dport 53 -j nixos-fw-accept
            iptables -A nixos-fw -s ${cidr} -p tcp --dport 53 -j nixos-fw-accept
          '') cfg.lanCidrs)
          (lib.concatMapStringsSep "\n" (cidr: ''
            iptables -A nixos-fw -s ${cidr} -p tcp --dport ${toString metricsPort} -j nixos-fw-accept
          '') cfg.metricsCidrs)
        ];
      };
    };
}
