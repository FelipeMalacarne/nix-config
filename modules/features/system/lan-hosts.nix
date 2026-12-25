{ config, self, ... }:
let
  registry = config.flake.modules;
in
{
  # MagicDNS answers a machine's short name with its tailnet address, so two
  # machines on the same LAN would talk through WireGuard. Hosts that never
  # leave home import this aspect to reach the others on the LAN by short name.
  # The full MagicDNS names still resolve to the tailnet.
  flake.modules.nixos.lan-hosts =
    { config, lib, ... }:
    let
      others = lib.filterAttrs (
        name: machine: name != config.networking.hostName && machine.lanAddress != null
      ) config.my.infrastructure.machines;
    in
    {
      imports = [ registry.nixos.infrastructure ];

      networking.hosts = lib.mapAttrs' (
        name: machine: lib.nameValuePair machine.lanAddress [ name ]
      ) others;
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
      # Documentation-range addresses; the feature's behavior, not a host's values.
      mkHome =
        modules:
        fixtures.mkFeatureConfig (
          [
            self.modules.nixos.server
            {
              networking.hostName = "home-a";
              my.infrastructure.machines = {
                home-a.lanAddress = "192.0.2.10";
                home-b.lanAddress = "192.0.2.20";
                roaming.tailnetName = "roaming.example.ts.net";
              };
            }
          ]
          ++ modules
        );
      unselected = mkHome [ ];
      selected = mkHome [ self.modules.nixos.lan-hosts ];
    in
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        lan-hosts = mkAssertCheck "lan-hosts" [
          {
            assertion = !(unselected.networking.hosts ? "192.0.2.20");
            message = "The server profile must not add LAN host entries.";
          }
          {
            assertion = selected.networking.hosts."192.0.2.20" == [ "home-b" ];
            message = "Each other machine with a LAN address must resolve by its short name.";
          }
          {
            assertion = !(selected.networking.hosts ? "192.0.2.10");
            message = "A host must not map its own name to its LAN address; NixOS maps it locally.";
          }
          {
            assertion =
              !lib.any (names: builtins.elem "roaming" names) (builtins.attrValues selected.networking.hosts);
            message = "Machines without a LAN address must keep resolving through MagicDNS.";
          }
        ];
      };
    };
}
