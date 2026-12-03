{
  config,
  lib,
  pkgs,
  ...
}:
let
  terminal = config.my.desktop.terminalCommand;
  launchers = config.my.desktop.launchers;
  bindingOptions = {
    key = lib.mkOption { type = lib.types.str; };
    modifiers = lib.mkOption {
      type = lib.types.listOf (
        lib.types.enum [
          "shift"
          "control"
          "alt"
        ]
      );
      default = [ ];
    };
  };
  fastfetchPause = pkgs.writeShellApplication {
    name = "fastfetch-pause";
    runtimeInputs = [ pkgs.fastfetch ];
    text = ''
      fastfetch
      read -r -p "Press enter to close..."
    '';
  };
  bindings = {
    yazi = {
      command = lib.getExe config.programs.yazi.package;
      key = "f";
      modifiers = [ "shift" ];
      inTerminal = true;
    };
    btop = {
      command = lib.getExe config.programs.btop.package;
      key = "t";
      modifiers = [ "shift" ];
      inTerminal = true;
    };
    fastfetch = {
      command = lib.getExe fastfetchPause;
      key = "i";
      modifiers = [ "shift" ];
      inTerminal = true;
    };
    browser = {
      command = lib.getExe config.programs.firefox.finalPackage;
      key = "b";
      modifiers = [ "shift" ];
    };
  };
  launcherBindings = lib.mapAttrs (_: launcher: {
    inherit (launcher) key modifiers;
    command = "${lib.getExe' pkgs.gtk3 "gtk-launch"} ${lib.escapeShellArg launcher.desktopId}";
  }) launchers;
  applicationBindings =
    lib.mapAttrs (_: binding: {
      inherit (binding) key modifiers;
      command =
        if binding.inTerminal or false then "${terminal} -e ${binding.command}" else binding.command;
    }) bindings
    // launcherBindings;
  chords = map (
    binding:
    lib.concatStringsSep "+" (
      lib.sort builtins.lessThan binding.modifiers ++ [ (lib.toLower binding.key) ]
    )
  ) (lib.attrValues applicationBindings);
in
{
  options.my.desktop.terminalCommand = lib.mkOption {
    type = lib.types.str;
    internal = true;
    description = "Terminal executable used by desktop application bindings; must support -e and --working-directory. Override terminalDesktopId alongside it.";
  };
  options.my.desktop.terminalDesktopId = lib.mkOption {
    type = lib.types.str;
    internal = true;
    description = "Desktop entry ID corresponding to terminalCommand, used by application integrations.";
  };
  options.my.desktop.launchers = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = bindingOptions // {
          desktopId = lib.mkOption {
            type = lib.types.strMatching "[[:alnum:]_][[:alnum:]_.-]*[.]desktop";
            description = "Desktop ID of an entry declared in Home Manager's xdg.desktopEntries.";
          };
        };
      }
    );
    default = { };
    description = "Desktop entries opened by shared compositor shortcuts. The compositor supplies Mod.";
  };
  options.my.desktop.applicationBindings = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = bindingOptions // {
          command = lib.mkOption { type = lib.types.str; };
        };
      }
    );
    internal = true;
    readOnly = true;
    description = "Shared application bindings with terminal wrapping but no session-manager prefix; the compositor supplies Mod.";
  };
  config = {
    my.desktop.terminalCommand = lib.mkDefault (lib.getExe config.programs.ghostty.package);
    my.desktop.terminalDesktopId = lib.mkDefault "com.mitchellh.ghostty.desktop";
    my.desktop.applicationBindings = applicationBindings;
    assertions = [
      {
        assertion = lib.intersectLists (lib.attrNames bindings) (lib.attrNames launchers) == [ ];
        message = "my.desktop.launchers must use names distinct from the built-in application bindings.";
      }
      {
        assertion = lib.length chords == lib.length (lib.unique chords);
        message = "Desktop application bindings must use distinct shortcuts.";
      }
    ]
    ++ lib.mapAttrsToList (name: launcher: {
      assertion = config.xdg.desktopEntries ? ${lib.removeSuffix ".desktop" launcher.desktopId};
      message = "my.desktop.launchers.${name} requires the desktop entry ${launcher.desktopId}.";
    }) launchers;
  };
}
