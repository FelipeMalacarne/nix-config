{ config, lib, ... }:
let
  sessionType = lib.types.enum [
    "i3"
    "hyprland"
    "umbriel"
  ];
  monitors = config.my.desktop.monitors;
  x11 = builtins.elem "i3" config.my.desktop.sessions;
  wayland = lib.any (session: builtins.elem session config.my.desktop.sessions) [
    "hyprland"
    "umbriel"
  ];
  monitorList = lib.attrValues monitors;
  roles = map (monitor: monitor.role) monitorList;
  identifiers = lib.filter (identifier: identifier != null) (
    lib.concatMap (
      monitor:
      lib.optional wayland monitor.match.waylandDescription ++ lib.optional x11 monitor.match.xrandrOutput
    ) monitorList
  );
  namedWorkspaces = map (monitor: monitor.workspaces) (
    lib.filter (monitor: builtins.isAttrs monitor.workspaces) monitorList
  );
  workspaceNames = lib.concatMap lib.attrNames namedWorkspaces;
  workspaceNumbers = lib.concatMap lib.attrValues namedWorkspaces;
  hasLegacyAssignments = lib.any (
    monitor: builtins.isList monitor.workspaces && monitor.workspaces != [ ]
  ) monitorList;
  monitorWorkspaces = lib.mapAttrs (
    _: monitor:
    if builtins.isAttrs monitor.workspaces then
      map toString (lib.sort builtins.lessThan (lib.attrValues monitor.workspaces))
    else
      monitor.workspaces
  ) monitors;
  assignedWorkspaces = lib.concatLists (lib.attrValues monitorWorkspaces);
in
{
  options.my.desktop.sessions = lib.mkOption {
    type = lib.types.listOf sessionType;
    default = [ ];
    description = "Desktop sessions made available on this system; each session aspect adds its own.";
  };

  options.my.desktop.defaultSession = lib.mkOption {
    type = sessionType;
    default =
      if builtins.elem "hyprland" config.my.desktop.sessions then
        "hyprland"
      else if config.my.desktop.sessions != [ ] then
        builtins.head config.my.desktop.sessions
      else
        "hyprland";
    defaultText = lib.literalExpression "Hyprland when available, otherwise the first selected session";
    description = "Default desktop session; must be one of my.desktop.sessions.";
  };

  options.my.desktop.shell = lib.mkOption {
    type = lib.types.str;
    default = "none";
    description = "Registered desktop shell provider name, or none; each shell aspect sets its own.";
  };

  options.my.desktop.workspaceNumbers = lib.mkOption {
    type = lib.types.listOf lib.types.int;
    readOnly = true;
    internal = true;
    default =
      if workspaceNumbers == [ ] || hasLegacyAssignments then
        lib.range 1 9
      else
        lib.sort builtins.lessThan workspaceNumbers;
  };

  options.my.desktop.monitorWorkspaces = lib.mkOption {
    type = lib.types.attrsOf (lib.types.listOf lib.types.str);
    readOnly = true;
    internal = true;
    default = monitorWorkspaces;
  };

  options.my.desktop.monitors = lib.mkOption {
    default = { };
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          role = lib.mkOption {
            type = lib.types.enum [
              "primary"
              "secondary"
            ];
          };
          match = lib.mkOption {
            default = { };
            type = lib.types.submodule {
              options = {
                waylandDescription = lib.mkOption {
                  type = lib.types.nullOr lib.types.nonEmptyStr;
                  default = null;
                  description = "Required when a Wayland session is selected. Umbriel requires the full make, model, and serial, not a description prefix.";
                };
                xrandrOutput = lib.mkOption {
                  type = lib.types.nullOr lib.types.nonEmptyStr;
                  default = null;
                  description = "XRandR connector name, required only when i3 is selected.";
                };
              };
            };
          };
          mode = lib.mkOption {
            type = lib.types.submodule {
              options = {
                width = lib.mkOption { type = lib.types.ints.positive; };
                height = lib.mkOption { type = lib.types.ints.positive; };
                refresh = lib.mkOption { type = lib.types.numbers.positive; };
              };
            };
          };
          position = lib.mkOption {
            type = lib.types.submodule {
              options = {
                x = lib.mkOption { type = lib.types.int; };
                y = lib.mkOption { type = lib.types.int; };
              };
            };
          };
          rotation = lib.mkOption {
            type = lib.types.enum [
              0
              90
              180
              270
            ];
            default = 0;
          };
          scale = lib.mkOption {
            type = lib.types.numbers.positive;
            default = 1;
          };
          workspaces = lib.mkOption {
            type = lib.types.either (lib.types.attrsOf (lib.types.ints.between 1 9)) (
              lib.types.listOf lib.types.str
            );
            default = [ ];
            description = "Named workspaces and their shortcut numbers, or a list of native workspace IDs.";
          };
        };
      }
    );
  };

  config.assertions = [
    {
      assertion = !wayland || lib.all (monitor: monitor.match.waylandDescription != null) monitorList;
      message = "my.desktop monitors require a Wayland description when hyprland or umbriel is selected";
    }
    {
      assertion = !x11 || lib.all (monitor: monitor.match.xrandrOutput != null) monitorList;
      message = "my.desktop monitors require an XRandR output when i3 is selected";
    }
    {
      assertion = config.my.desktop.sessions != [ ];
      message = "my.desktop.sessions must not be empty";
    }
    {
      assertion = lib.unique config.my.desktop.sessions == config.my.desktop.sessions;
      message = "my.desktop.sessions must contain unique values";
    }
    {
      assertion = builtins.elem config.my.desktop.defaultSession config.my.desktop.sessions;
      message = "my.desktop.defaultSession must be a member of my.desktop.sessions";
    }
    {
      assertion = monitorList == [ ] || lib.length (lib.filter (role: role == "primary") roles) == 1;
      message = "my.desktop.monitors must define exactly one primary monitor";
    }
    {
      assertion = lib.length (lib.unique identifiers) == lib.length identifiers;
      message = "my.desktop monitor identifiers must be unique";
    }
    {
      assertion = lib.length (lib.unique assignedWorkspaces) == lib.length assignedWorkspaces;
      message = "my.desktop workspace IDs must be unique across monitors.";
    }
    {
      assertion = lib.length (lib.unique workspaceNames) == lib.length workspaceNames;
      message = "my.desktop workspace names must be unique across monitors.";
    }
    {
      assertion = !x11 || lib.all (monitor: monitor.scale == 1) monitorList;
      message = "my.desktop monitor scale must be 1 for i3/XRandR-compatible topology";
    }
    {
      assertion =
        config.my.desktop.shell == "none"
        || lib.any (session: builtins.elem session config.my.desktop.sessions) [
          "hyprland"
          "umbriel"
        ];
      message = "A selected desktop shell requires an available Wayland session (hyprland or umbriel); select shell = none for an X11-only desktop";
    }
  ];
}
