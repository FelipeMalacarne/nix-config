{ config, secretsDir, ... }:
let
  registry = config.flake.modules;
in
{
  flake.modules.homeManager.playwright-mcp =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      tokenFile = config.my.ai.playwright.extensionTokenFile;
      # Reads the token when the MCP server starts, so only this process sees
      # it and neither the token nor its value enters the store. A missing,
      # unreadable or empty file leaves the variable unset: the extension then
      # asks for confirmation again instead of failing.
      withToken = pkgs.writeShellScript "playwright-mcp-with-token" ''
        if token=$(cat ${lib.escapeShellArg tokenFile} 2>/dev/null) && [ -n "$token" ]; then
          export PLAYWRIGHT_MCP_EXTENSION_TOKEN="$token"
        fi
        exec "$@"
      '';
      npx = lib.getExe' pkgs.nodejs "npx";
    in
    {
      imports = [ registry.homeManager.chromium ];

      options.my.ai.playwright.extensionTokenFile = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = ''
          Runtime file holding the Playwright MCP Bridge token
          (PLAYWRIGHT_MCP_EXTENSION_TOKEN), which lets the extension accept
          the MCP server without the confirmation page. Only its path enters
          the configuration.
        '';
      };

      config.programs.mcp = {
        enable = true;
        servers.playwright = {
          command = if tokenFile == null then npx else "${withToken}";
          args =
            lib.optional (tokenFile != null) npx
            ++ [
              "-y"
              "@playwright/mcp"
            ]
            ++ (
              if config.programs.chromium.enable then
                # Attach to the agent Chromium through the Playwright MCP Bridge
                # extension. The relay launches the browser to open its connect
                # page, so point it at the Nix package.
                [
                  "--extension"
                  "--executable-path"
                  (lib.getExe config.programs.chromium.finalPackage)
                ]
              else
                # Without an agent browser, launch Playwright's own isolated Chromium.
                [
                  "--browser"
                  "chromium"
                ]
            );
        };
      };
    };

  # The extension token, decrypted by sops-nix for the primary user. Linux
  # only, like the agent Chromium that carries the extension.
  flake.modules.nixos.playwright-mcp-credentials =
    { config, ... }:
    let
      user = config.my.user.name;
    in
    {
      imports = [ registry.nixos.sops ];

      sops.secrets.playwright-mcp-extension-token = {
        sopsFile = secretsDir + "/playwright-mcp.yaml";
        key = "extension-token";
        owner = user;
        mode = "0400";
      };

      home-manager.sharedModules = [ registry.homeManager.playwright-mcp ];
      home-manager.users.${user}.my.ai.playwright.extensionTokenFile =
        config.sops.secrets.playwright-mcp-extension-token.path;
    };
}
