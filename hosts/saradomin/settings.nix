{
  config,
  pkgs,
  ...
}:
let
  user = config.my.user.name;
  inherit (config.my.infrastructure.machines) zaros;
in
{
  networking.hostName = "saradomin";

  home-manager.users.${user} = {
    home.packages = [
      (pkgs.writeShellApplication {
        name = "wake-zaros";
        text = ''
          wakeonlan ${zaros.macAddress}
        '';
      })
    ];
  };

  system.stateVersion = "25.11";
}
