{ self, ... }:
{
  # The one place that enables a host's Prometheus exporters and decides who may
  # scrape them. A feature adds its exporter to my.prometheus.exporters and sets
  # that exporter's native services.prometheus.exporters options; the host names
  # the interfaces. Exporters listen on every address and none opens the firewall
  # itself, so without an interface here only the host itself reaches them.
  flake.modules.nixos.prometheus-exporters =
    { config, lib, ... }:
    let
      cfg = config.my.prometheus;
      inherit (config.services.prometheus) exporters;
    in
    {
      options.my.prometheus = {
        exporters = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "zfs" ];
          description = ''
            Names of the services.prometheus.exporters that run, as the
            features that need them add them.
          '';
        };

        scrapeInterfaces = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "cni0" ];
          description = ''
            Network interfaces on which the firewall admits scrapes of every
            exporter in my.prometheus.exporters, each on its own port.
          '';
        };
      };

      config = {
        services.prometheus.exporters = lib.genAttrs cfg.exporters (_: {
          enable = true;
        });
        networking.firewall.interfaces = lib.genAttrs cfg.scrapeInterfaces (_: {
          allowedTCPPorts = map (name: exporters.${name}.port) cfg.exporters;
        });
      };
    };

  perSystem =
    {
      lib,
      system,
      fixtures,
      mkAssertCheck,
      ...
    }:
    let
      withExporters =
        modules:
        fixtures.mkFeatureConfig (
          [
            self.modules.nixos.server
            self.modules.nixos.prometheus-exporters
            {
              my.prometheus.exporters = [
                "zfs"
                "smartctl"
              ];
            }
          ]
          ++ modules
        );
      closed = withExporters [ ];
      scraped = withExporters [ { my.prometheus.scrapeInterfaces = [ "cni0" ]; } ];
      ports = [
        scraped.services.prometheus.exporters.zfs.port
        scraped.services.prometheus.exporters.smartctl.port
      ];
    in
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        prometheus-exporters = mkAssertCheck "prometheus-exporters" [
          {
            assertion =
              closed.services.prometheus.exporters.zfs.enable
              && closed.services.prometheus.exporters.smartctl.enable
              && closed.networking.firewall.interfaces == { };
            message = "Listed exporters must run, and without scrape interfaces no exporter port may open on any interface.";
          }
          {
            assertion =
              lib.attrNames scraped.networking.firewall.interfaces == [ "cni0" ]
              &&
                lib.sort lib.lessThan scraped.networking.firewall.interfaces.cni0.allowedTCPPorts
                == lib.sort lib.lessThan ports
              && !lib.any (port: lib.elem port scraped.networking.firewall.allowedTCPPorts) ports;
            message = "Every listed exporter must open its port on the scrape interfaces only, never globally.";
          }
        ];
      };
    };
}
