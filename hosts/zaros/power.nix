{ config, lib, ... }:
let
  user = config.my.user.name;
  suspendCommand = "/run/current-system/sw/bin/systemctl suspend";
in
{
  my.wol.interface = "enp12s0";

  # Home Assistant on saradomin (gielinor: apps/home-assistant) suspends zaros
  # over SSH. Its key runs only this command, and sudo skips the polkit prompt
  # that a remote session would get.
  users.users.${user}.openssh.authorizedKeys.keys = [
    ''command="/run/wrappers/bin/sudo ${suspendCommand}",restrict ${lib.fileContents ../../keys/home-assistant.pub}''
  ];
  security.sudo.extraRules = [
    {
      users = [ user ];
      commands = [
        {
          command = suspendCommand;
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];
}
