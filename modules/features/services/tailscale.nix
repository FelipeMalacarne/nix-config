{
  flake.modules.nixos.tailscale =
    { config, lib, ... }:
    let
      cfg = config.my.tailscale;
    in
    {
      options.my.tailscale = {
        advertiseRoutes = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          example = [ "192.0.2.10/32" ];
          description = "Subnet routes this machine offers to the tailnet. Each one needs approval in the admin console.";
        };

        acceptRoutes = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Whether this machine uses subnet routes that other machines advertise.";
        };
      };

      config = {
        services.tailscale = {
          enable = true;
          useRoutingFeatures = lib.mkIf (cfg.advertiseRoutes != [ ]) "server";
          # tailscaled keeps preferences in its state; setting them on every
          # start makes the configuration, not a past manual command, decide.
          extraSetFlags = [
            "--accept-routes=${lib.boolToString cfg.acceptRoutes}"
          ]
          ++ lib.optional (
            cfg.advertiseRoutes != [ ]
          ) "--advertise-routes=${lib.concatStringsSep "," cfg.advertiseRoutes}";
        };

        networking.firewall = {
          trustedInterfaces = [ "tailscale0" ];
          allowedUDPPorts = [ 41641 ];
        };
      };
    };
}
