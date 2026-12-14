{ self, ... }:
{
  # Watches the SMART health of every disk it finds and runs their self-tests:
  # a short one every night and a long one on the first of each month.
  flake.modules.nixos.smartd = {
    services.smartd = {
      enable = true;
      autodetect = true;
      defaults.autodetected = "-a -o on -s (S/../.././02|L/../01/./03)";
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
        ];
      };
    };
}
