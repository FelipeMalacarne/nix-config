{ config, ... }:
let
  registry = config.flake.modules;
in
{
  flake.modules.homeManager.codex = {
    imports = with registry.homeManager; [
      github-mcp
      linear-mcp
      playwright-mcp
    ];

    programs.codex = {
      enable = true;
      enableMcpIntegration = true;
      mutableSettings = true;
    };
  };
}
