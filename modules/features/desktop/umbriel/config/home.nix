{
  config,
  lib,
  pkgs,
  ...
}:
let
  umbriel = lib.getExe config.programs.umbriel.package;
  shellCommands = config.my.desktop.shellCommands;
  once = action: {
    inherit action;
    repeat = false;
  };
  spawn = command: once "spawn ${command}";
  wpctl = "${pkgs.wireplumber}/bin/wpctl";
  playerctl = lib.getExe pkgs.playerctl;
  brightnessctl = lib.getExe pkgs.brightnessctl;
  # Mirrors Hyprland's grimblast binds without its hyprctl dependency.
  screenshot = lib.getExe (
    pkgs.writeShellApplication {
      name = "umbriel-screenshot";
      runtimeInputs = [
        pkgs.grim
        pkgs.slurp
        pkgs.wl-clipboard
      ];
      text = ''
        case "$1" in
          output) grim -g "$(slurp -o)" - | wl-copy --type image/png ;;
          area) grim -g "$(slurp)" - | wl-copy --type image/png ;;
          save)
            dir="''${XDG_SCREENSHOTS_DIR:-''${XDG_PICTURES_DIR:-$HOME/Pictures}}"
            mkdir -p "$dir"
            grim -g "$(slurp)" "$dir/$(date +%F_%H-%M-%S).png"
            ;;
          *) exit 2 ;;
        esac
      '';
    }
  );
  workspaceNames = map toString (lib.range 1 9);
  workspaceBindings = builtins.listToAttrs (
    lib.concatMap (name: [
      # --name selects by name; a bare number is a per-output position.
      (lib.nameValuePair "Mod+${name}" "workspace-switch --name ${name}")
      (lib.nameValuePair "Mod+Shift+${name}" "window-move-to-workspace --name ${name}")
    ]) workspaceNames
  );
  # Vim keys match Hyprland; arrows stay as an alternative.
  directions = {
    left = [
      "H"
      "Left"
    ];
    down = [
      "J"
      "Down"
    ];
    up = [
      "K"
      "Up"
    ];
    right = [
      "L"
      "Right"
    ];
  };
  movementBindings = builtins.listToAttrs (
    lib.concatLists (
      lib.mapAttrsToList (
        direction: keys:
        lib.concatMap (key: [
          (lib.nameValuePair "Mod+${key}" "window-focus-${direction}")
          (lib.nameValuePair "Mod+Shift+${key}" "window-swap-${direction}")
          (lib.nameValuePair "Mod+Ctrl+${key}" "window-move-${direction}")
        ]) keys
      ) directions
    )
  );
  resizeBindings = {
    "Mod+Alt+H" = "window-modify-primary-extent -0.05";
    "Mod+Alt+L" = "window-modify-primary-extent +0.05";
    "Mod+Alt+K" = "window-modify-secondary-extent -0.05";
    "Mod+Alt+J" = "window-modify-secondary-extent +0.05";
  };
  applicationBindings = builtins.listToAttrs (
    map (
      binding:
      lib.nameValuePair (lib.concatStringsSep "+" (
        [ "Mod" ] ++ map lib.toUpper binding.modifiers ++ [ (lib.toUpper binding.key) ]
      )) (spawn binding.command)
    ) (lib.attrValues config.my.desktop.applicationBindings)
  );
  monitors = lib.attrValues config.my.desktop.monitors;
  colors = config.lib.stylix.colors.withHashtag;
in
{
  config = {
    programs.umbriel = {
      enable = true;
      settings = {
        general = {
          mod_key = "Super";
          xwayland = true;
          autostart = lib.optional (
            config.my.desktop.shellStartupCommand != null
          ) config.my.desktop.shellStartupCommand;
        };
        layout = {
          mode = "scrolling";
          gap = 8;
          extent_presets = [
            0.333
            0.5
            0.667
          ];
          scrolling = {
            default_extent_fraction = 0.5;
            center_focused = "on_overflow";
          };
        };
        appearance = {
          border_width = 2;
          corner_radius = 10;
          tab_bar.font = "${config.stylix.fonts.sansSerif.name} ${toString config.stylix.fonts.sizes.desktop}";
        };
        colors = {
          background = colors.base00;
          text_primary = colors.base05;
          text_muted = colors.base04;
          accent_primary = colors.base0D;
          accent_secondary = colors.base0E;
          warning = colors.base0A;
          error = colors.base08;
          backdrop = colors.base00;
          border = {
            focused = colors.base0D;
            unfocused = colors.base03;
            outer = colors.base01;
          };
        };
        input = {
          keyboard = {
            layout = "us";
            variant = "intl";
            options = "caps:shiftlock";
            repeat_rate = 40;
            repeat_delay = 600;
          };
          cursor = {
            theme = config.home.pointerCursor.name;
            size = config.home.pointerCursor.size;
            hide_when_typing = true;
          };
          # Hyprland's follow_mouse = 1, without scrolling the strip on hover.
          focus = {
            follows_mouse = "sloppy";
            follows_mouse_max_scroll = 0.0;
          };
        };
        output = builtins.listToAttrs (
          map (
            monitor:
            lib.nameValuePair monitor.match.waylandDescription (
              {
                mode = "${toString monitor.mode.width}x${toString monitor.mode.height}@${toString monitor.mode.refresh}";
                position = [
                  monitor.position.x
                  monitor.position.y
                ];
                inherit (monitor) scale;
                transform = if monitor.rotation == 0 then "normal" else toString monitor.rotation;
                focus_at_startup = monitor.role == "primary";
              }
              // lib.optionalAttrs (monitor.workspaces != [ ]) {
                inherit (monitor) workspaces;
              }
            )
          ) monitors
        );
        workspace = lib.optionals (monitors == [ ]) (map (name: { inherit name; }) workspaceNames);
        keybinds = {
          "Mod+Return" = spawn config.my.desktop.terminalCommand;
          "Mod+W" = once "window-close";
          "Mod+Q" = once "window-kill";
          "Mod+F" = once "window-toggle-fullscreen";
          "Mod+M" = once "window-toggle-maximize";
          "Mod+Ctrl+F" = once "window-toggle-maximize-to-edges";
          "Mod+T" = once "window-toggle-floating";
          "Mod+Ctrl+T" = once "window-focus-switch-floating";
          "Mod+C" = once "column-center";
          "Mod+Shift+Space" = once "workspace-set-layout toggle scrolling dwindle";
          "Mod+Alt+T" = once "layout-toggle-split";
          "Mod+Shift+P" = once "window-toggle-pinned";
          "Mod+Shift+R" = once "config-reload";
          "Mod+Shift+Q" = once "session-quit";
          "Mod+Shift+Escape" = (once "shortcuts-inhibit-toggle") // {
            allow_when_inhibited = true;
          };
          "Mod+Space" = spawn shellCommands.launcher;
          "Mod+Period" = spawn shellCommands.dashboard;
          "Mod+Comma" = spawn shellCommands.settings;
          "Mod+Delete" = spawn shellCommands.session;
          "Mod+Escape" = spawn shellCommands.lock;
          "Mod+Slash" = once "cheatsheet-toggle";
          "Print" = spawn "${screenshot} output";
          "Shift+Print" = spawn "${screenshot} area";
          "Mod+Print" = spawn "${screenshot} save";
          "Mod+S" = once "scratchpad-toggle";
          "Mod+Shift+S" = once "window-move-to-scratchpad";
          "Mod+Ctrl+S" = once "window-restore-from-scratchpad";
          "Mod+Tab" = "workspace-focus-last";
          "Mod+BracketRight" = "workspace-next";
          "Mod+BracketLeft" = "workspace-previous";
          "Mod+Shift+BracketRight" = "window-move-to-workspace-next";
          "Mod+Shift+BracketLeft" = "window-move-to-workspace-previous";
          "Mod+Shift+Period" = "window-move-to-output-next";
          "Mod+Shift+Comma" = "window-move-to-output-previous";
          "Mod+E" = once "column-toggle-tabbed";
          "Mod+Alt+Right" = "column-focus-tab-next";
          "Mod+Alt+Left" = "column-focus-tab-previous";
          "Mod+Ctrl+Comma" = "window-consume-or-expel-left";
          "Mod+Ctrl+Period" = "window-consume-or-expel-right";
          "Mod+Home" = "column-focus-first";
          "Mod+End" = "column-focus-last";
          "Mod+Shift+Home" = "column-move-to-first";
          "Mod+Shift+End" = "column-move-to-last";
          "Mod+O" = once "overview-toggle";
          "Mod+R" = "window-cycle-primary-extent";
          "Mod+Ctrl+R" = "window-cycle-primary-extent-back";
          "Mod+WheelUp" = "window-focus-left";
          "Mod+WheelDown" = "window-focus-right";
          "Mod+Shift+WheelUp" = "column-move-left";
          "Mod+Shift+WheelDown" = "column-move-right";
          "Mod+Ctrl+WheelUp" = {
            action = "workspace-previous";
            cooldown_ms = 150;
          };
          "Mod+Ctrl+WheelDown" = {
            action = "workspace-next";
            cooldown_ms = 150;
          };
          "Mod+MouseMiddle" = "layout-scroll-drag";
          "XF86AudioRaiseVolume" = "spawn ${wpctl} set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+";
          "XF86AudioLowerVolume" = "spawn ${wpctl} set-volume @DEFAULT_AUDIO_SINK@ 5%-";
          "XF86MonBrightnessUp" = "spawn ${brightnessctl} set +5%";
          "XF86MonBrightnessDown" = "spawn ${brightnessctl} set 5%-";
          "XF86AudioMute" = (spawn "${wpctl} set-mute @DEFAULT_AUDIO_SINK@ toggle") // {
            allow_when_locked = true;
          };
          "XF86AudioMicMute" = (spawn "${wpctl} set-mute @DEFAULT_AUDIO_SOURCE@ toggle") // {
            allow_when_locked = true;
          };
          "XF86AudioPlay" = (spawn "${playerctl} play-pause") // {
            allow_when_locked = true;
          };
          "XF86AudioNext" = (spawn "${playerctl} next") // {
            allow_when_locked = true;
          };
          "XF86AudioPrev" = (spawn "${playerctl} previous") // {
            allow_when_locked = true;
          };
        }
        // workspaceBindings
        // movementBindings
        // resizeBindings
        // applicationBindings;
      };
    };

    services.swayidle = {
      enable = true;
      systemdTargets = [ "umbriel-session.target" ];
      timeouts = [
        {
          timeout = 180;
          command = shellCommands.lock;
        }
        {
          timeout = 240;
          command = "${umbriel} msg dpms-off";
          resumeCommand = "${umbriel} msg dpms-on";
        }
      ];
      events = {
        lock = shellCommands.lock;
        before-sleep = shellCommands.lock;
        after-resume = "${umbriel} msg dpms-on";
      };
    };
  };
}
