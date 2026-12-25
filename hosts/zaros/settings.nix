{
  config,
  pkgs,
  ...
}:
let
  user = config.my.user.name;
  inherit (config.my.infrastructure) machines;
in
{
  home-manager.users.${user} = {
    my.infrastructure.ssh.hosts.saradomin.HostName = machines.saradomin.lanAddress;
    my.recording.microphone = "alsa_input.usb-3142_fifine_Microphone-00.analog-stereo";

    programs.artcraft = {
      apps = {
        filmcraft.enable = true;
        photocraft.enable = true;
        effectcraft.enable = true;
        pdfcraft.enable = true;
        soundcraft.enable = true;
      };
      mcp.enable = true;
    };
  };

  boot.binfmt = {
    emulatedSystems = [ "aarch64-linux" ];
    preferStaticEmulators = true;
  };

  networking.hostName = "zaros";

  console = {
    font = "ter-v24b";
    packages = [ pkgs.terminus_font ];
  };

  my = {
    chronicle.agent = {
      clientId = "chronicle-agent-zaros";
      # 16 threads and 30 GB: four game clients of about 2.7 GB each, with room
      # left for the desktop and a dev client.
      slots = 4;
    };
    # CI of Mapa do Acerto; the repository variable CI_RUNNER sends it elsewhere. 16 threads
    # and 30 GB: five jobs at once, one PR's worth, each below the desktop in priority.
    githubActionsRunner = {
      url = "https://github.com/FelipeMalacarne/mapa-do-acerto";
      labels = [ "mapa-ci" ];
      count = 5;
      githubApp = {
        id = 6387177;
        login = "FelipeMalacarne";
      };
    };
    rgb.color = config.lib.stylix.colors.withHashtag.base0E;
  };

  system.stateVersion = "24.11";
}
