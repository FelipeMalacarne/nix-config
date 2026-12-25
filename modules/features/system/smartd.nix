{ self, config, ... }:
let
  registry = config.flake.modules;
in
{
  # Watches the SMART health of every disk it finds and runs their self-tests:
  # a short one every night and a long one on the 15th of each month, away from
  # the monthly ZFS scrub on the first. The exporter reports the same disks to
  # Prometheus, which alerts where smartd, with no mail or desktop to notify,
  # cannot. It scans for disks and recognises the SAT bridge of a USB disk;
  # the module gives it the raw I/O capability and the sd* devices it needs.
  flake.modules.nixos.smartd = {
    imports = [ registry.nixos.prometheus-exporters ];

    services.smartd = {
      enable = true;
      autodetect = true;
      defaults.autodetected = "-a -o on -s (S/../.././02|L/../15/./03)";
    };

    my.prometheus.exporters = [ "smartctl" ];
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
      selected = fixtures.mkFeatureConfig [
        self.modules.nixos.server
        self.modules.nixos.smartd
      ];
    in
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        smartd = mkAssertCheck "smartd" [
          {
            assertion = !fixtures.serverOnly.services.smartd.enable;
            message = "The server profile must not enable smartd.";
          }
          {
            assertion =
              selected.services.smartd.enable
              && selected.services.smartd.autodetect
              && lib.hasInfix "S/" selected.services.smartd.defaults.autodetected
              && lib.hasInfix "L/" selected.services.smartd.defaults.autodetected;
            message = "Importing smartd must watch every disk and schedule short and long self-tests.";
          }
          {
            assertion =
              lib.elem "smartctl" selected.my.prometheus.exporters
              && selected.services.prometheus.exporters.smartctl.enable
              && !selected.services.prometheus.exporters.smartctl.openFirewall
              && selected.networking.firewall.interfaces == { };
            message = "Importing smartd must export SMART health to Prometheus, reachable only through my.prometheus.scrapeInterfaces.";
          }
        ];
      };
    };
}
