{
  flake.modules.nixos.k3s =
    { config, lib, ... }:
    let
      cfg = config.my.k3s;
    in
    {
      options.my.k3s = {
        tlsSans = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "Additional TLS SANs to include in the k3s API server certificate.";
        };

        disable = lib.mkOption {
          # The packaged components of `k3s server --disable`, but Traefik.
          type = lib.types.listOf (
            lib.types.enum [
              "coredns"
              "servicelb"
              "local-storage"
              "metrics-server"
              "runtimes"
            ]
          );
          default = [ ];
          example = [ "local-storage" ];
          description = "Packaged components k3s does not deploy, besides Traefik, which it never deploys.";
        };
      };

      config = {
        services.k3s = {
          enable = true;
          role = "server";
          disable = [ "traefik" ] ++ cfg.disable;
          extraFlags = toString (map (san: "--tls-san=${san}") cfg.tlsSans);
        };

        # open k3s api port within tailscale interface only
        networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 6443 ];
      };
    };
}
