{ config, ... }:
let
  home = config.users.users.${config.my.user.name}.home;
in
{
  my.restic.paths = [
    "${home}/Documents"
    "${home}/.local/share/PrismLauncher/instances/ProjectOzone 3/minecraft/saves"
    "${home}/.runelite/screenshots"
  ];
}
