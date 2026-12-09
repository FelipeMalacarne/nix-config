{ config, ... }:
let
  registry = config.flake.modules;
in
{
  # Opt-in per host: routes Codex through the company LiteLLM gateway with the
  # key that claude-gateway uses.
  flake.modules.darwin.codex-gateway = {
    imports = [ registry.darwin.claude-gateway-key ];
    home-manager.sharedModules = [ registry.homeManager.codex-gateway ];
  };

  flake.modules.homeManager.codex-gateway = {
    imports = [ registry.homeManager.codex ];
    programs.codex.settings = {
      model_provider = "attq";
      model_providers.attq = {
        name = "ATTQ gateway";
        base_url = "https://llm.attq/v1";
        wire_api = "responses";
        # Codex runs the command for each token, so the key stays in the
        # SOPS-decrypted file and never reaches the Nix store.
        auth = {
          command = "cat";
          args = [ "/run/secrets/claude-gateway-key" ];
        };
      };
    };
  };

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
