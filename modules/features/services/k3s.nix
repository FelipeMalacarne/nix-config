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
          example = 2 * 1024 * 1024 * 1024;
          description = ''
            Memory, in bytes, the kubelet keeps from the pods for the rest of
            the host. Without it, k3s counts all of the RAM as the pods'.
          '';
        };
      };

      config = {
        services.k3s = {
          enable = true;
          role = "server";
          disable = [ "traefik" ] ++ cfg.disable;
          extraFlags = toString (map (san: "--tls-san=${san}") cfg.tlsSans);
          # k3s copies this file to
          # /var/lib/rancher/k3s/agent/etc/kubelet.conf.d/10-cli-config.conf on
          # every start and never deletes it. To undo the reservation after
          # setting the option back to null or rolling back, run
          # `sudo rm /var/lib/rancher/k3s/agent/etc/kubelet.conf.d/10-cli-config.conf`
          # and then `sudo systemctl restart k3s`.
          extraKubeletConfig = lib.mkIf (cfg.systemReservedMemory != null) {
            systemReserved.memory = toString cfg.systemReservedMemory;
          };
        };

        # open k3s api port within tailscale interface only
        networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 6443 ];
      };
    };
}
