{ config, ... }:
{
  my.desktop = {
    defaultSession = "umbriel";

    monitors = {
      main = {
        role = "primary";
        match = {
          # Live Wayland probe: DP-4; XRandR's original connector stays separate.
          waylandDescription = "Samsung Electric Company Odyssey G61SD HNBYB00003";
          xrandrOutput = "DP-1";
        };
        mode = {
          width = 2560;
          height = 1440;
          refresh = 239.76;
        };
        position = {
          x = 0;
          y = 0;
        };
        workspaces = {
          browser = 1;
          editor = 2;
          agents = 3;
          games = 4;
          utility = 5;
        };
      };
      secondary = {
        role = "secondary";
        match = {
          # Confirmed historical identity; this portrait output is currently disconnected.
          waylandDescription = "Samsung Electric Company LS27A600U HNMW900149";
          xrandrOutput = "DP-2";
        };
        mode = {
          width = 2560;
          height = 1440;
          refresh = 74.97;
        };
        position = {
          x = -2560;
          y = 0;
        };
        rotation = 0;
        workspaces = {
          chat = 6;
          media = 7;
          status = 8;
          spare = 9;
        };
      };
    };
  };

  home-manager.users.${config.my.user.name} =
    { config, lib, ... }:
    {
      xdg.desktopEntries.herdr = {
        name = "Herdr";
        exec = "${config.my.desktop.terminalCommand} -e ${lib.getExe config.programs.herdr.package}";
        terminal = false;
        categories = [ "Development" ];
      };

      my.desktop.launchers = {
        herdr = {
          desktopId = "herdr.desktop";
          key = "a";
          modifiers = [ "shift" ];
        };
        discord = {
          desktopId = "webapp-discord.desktop";
          key = "d";
          modifiers = [ "shift" ];
        };
        obs-chapter = {
          desktopId = "obs-chapter.desktop";
          key = "F9";
        };
      };
    };
}
