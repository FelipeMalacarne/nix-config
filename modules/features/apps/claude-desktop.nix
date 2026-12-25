{ inputs, ... }:
{
  # Packaging and version bumps of Anthropic's official .deb live in the
  # claude-desktop input. Not its default claude-desktop-fhs: that runs the
  # app under bwrap, and the Claude Code sessions it spawns lose sudo and /etc.
  flake.modules.homeManager.claude-desktop =
    { pkgs, ... }:
    {
      home.packages = [
        inputs.claude-desktop.packages.${pkgs.stdenv.hostPlatform.system}.claude-desktop
      ];
    };
}
