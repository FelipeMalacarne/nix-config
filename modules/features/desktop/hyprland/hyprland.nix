{ config, ... }:
let
  registry = config.flake.modules;
in
{
  flake.modules.nixos.hyprland =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      my.desktop.sessions = [ "hyprland" ];
      home-manager.sharedModules = [ registry.homeManager.hyprland ];
      # The Lua session exports LC_CTYPE=pt_BR.UTF-8 for the cedilla compose map.
      i18n.extraLocales = [ "pt_BR.UTF-8/UTF-8" ];
      programs.hyprland = {
        enable = true;
        withUWSM = true;
      };
      services.displayManager.defaultSession = lib.mkIf (
        config.my.desktop.defaultSession == "hyprland"
      ) "hyprland-uwsm";
      home-manager.users.${config.my.user.name}.home.sessionVariables.HYPRLAND_LUA_STUBS =
        "${pkgs.hyprland}/share/hypr/stubs";
      xdg.portal = {
        enable = true;
        config.hyprland.default = [
          "hyprland"
          "gtk"
        ];
      };
    };

  flake.modules.homeManager.hyprland =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      brightnessctl = lib.getExe pkgs.brightnessctl;
      grimblast = lib.getExe pkgs.grimblast;
      hyprctl = "${pkgs.hyprland}/bin/hyprctl";
      playerctl = lib.getExe pkgs.playerctl;
      wpctl = "${pkgs.wireplumber}/bin/wpctl";
      shellCommands = config.my.desktop.shellCommands;
      shellCommandJson = name: builtins.toJSON shellCommands.${name};
      terminalCommand = config.my.desktop.terminalCommand;
      uwsm = lib.getExe pkgs.uwsm;
      jq = lib.getExe pkgs.jq;
      pgrep = "${pkgs.procps}/bin/pgrep";
      head = "${pkgs.coreutils}/bin/head";
      readlink = "${pkgs.coreutils}/bin/readlink";
      termHere = pkgs.writeShellScript "term-here" ''
        pid=$(${hyprctl} activewindow -j 2>/dev/null | ${jq} -r '.pid // empty')
        cwd=""
        if [ -n "$pid" ]; then
          while child=$(${pgrep} -P "$pid" 2>/dev/null | ${head} -1) && [ -n "$child" ]; do
            pid=$child
          done
          cwd=$(${readlink} "/proc/$pid/cwd" 2>/dev/null)
        fi
        if [ -n "$cwd" ] && [ -d "$cwd" ]; then
          exec ${uwsm} app -- ${terminalCommand} --working-directory="$cwd"
        else
          exec ${uwsm} app -- ${terminalCommand}
        fi
      '';
      commandPaths = {
        "@LAUNCHER@" = shellCommandJson "launcher";
        "@DASHBOARD@" = shellCommandJson "dashboard";
        "@SETTINGS@" = shellCommandJson "settings";
        "@SESSION@" = shellCommandJson "session";
        "@LOCK@" = shellCommandJson "lock";
        "@BRIGHTNESSCTL@" = brightnessctl;
        "@GRIMBLAST@" = grimblast;
        "@HYPRCTL@" = hyprctl;
        "@PLAYERCTL@" = playerctl;
        "@WPCTL@" = wpctl;
        "@TERM_HERE@" = "${termHere}";
        "@WORKSPACE_NUMBERS@" = "{ ${
          lib.concatMapStringsSep ", " toString config.my.desktop.workspaceNumbers
        } }";
      };
      luaConfig =
        builtins.replaceStrings (builtins.attrNames commandPaths) (builtins.attrValues commandPaths)
          (builtins.readFile ./config/hyprland.lua);
      sharedBindingsLua = lib.concatMapStringsSep "\n" (
        binding:
        let
          key = lib.concatStringsSep " + " (
            [ "SUPER" ] ++ map lib.toUpper binding.modifiers ++ [ (lib.toUpper binding.key) ]
          );
        in
        "hl.bind(${builtins.toJSON key}, hl.dsp.exec_cmd(${builtins.toJSON "${uwsm} app -- ${binding.command}"}))"
      ) (lib.attrValues config.my.desktop.applicationBindings);
      rotationTransform =
        rotation:
        if rotation == 90 then
          ", transform = 1"
        else if rotation == 180 then
          ", transform = 2"
        else if rotation == 270 then
          ", transform = 3"
        else
          "";
      topologyLua = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (
          name: output:
          let
            waylandOutput = "desc:${output.match.waylandDescription}";
            mode = "${toString output.mode.width}x${toString output.mode.height}@${toString output.mode.refresh}";
            position = "${toString output.position.x}x${toString output.position.y}";
          in
          ''
            hl.monitor({ output = ${builtins.toJSON waylandOutput}, mode = ${builtins.toJSON mode}, position = ${builtins.toJSON position}, scale = ${toString output.scale}${rotationTransform output.rotation} })
            ${lib.concatMapStringsSep "\n" (
              workspace:
              "hl.workspace_rule({ workspace = ${builtins.toJSON workspace}, monitor = ${builtins.toJSON waylandOutput} })"
            ) config.my.desktop.monitorWorkspaces.${name}}
          ''
        ) config.my.desktop.monitors
      );
    in
    {
      config = {
        wayland.windowManager.hyprland = {
          enable = true;
          configType = "lua";
          extraLuaFiles.sharedBindings = {
            content = sharedBindingsLua;
            autoLoad = true;
          };
          extraLuaFiles.main = {
            content = topologyLua + "\n" + luaConfig;
            autoLoad = true;
          };
        };
      };
    };
}
