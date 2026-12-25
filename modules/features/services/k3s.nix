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

        systemReservedMemory = lib.mkOption {
          type = lib.types.nullOr lib.types.ints.positive;
          default = null;
          example = 4 * 1024 * 1024 * 1024;
          description = ''
            Memory, in bytes, kept from the pods for everything else on the
            host: k3s itself, the system and the ZFS ARC. Without it, k3s
            counts all of the RAM as the pods'.
          '';
        };
      };

      config = {
        services.k3s = {
          enable = true;
          role = "server";
          disable = [ "traefik" ] ++ cfg.disable;
          extraFlags = toString (map (san: "--tls-san=${san}") cfg.tlsSans);
          extraKubeletConfig = lib.mkIf (cfg.systemReservedMemory != null) {
            systemReserved.memory = toString cfg.systemReservedMemory;
          };
        };

        # open k3s api port within tailscale interface only
        networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 6443 ];
      };
    };
}
