{ inputs, self, ... }:
{
  # Shared check helpers, available to every perSystem module as arguments.
  perSystem =
    { lib, pkgs, ... }:
    {
      _module.args = rec {
        # Synthetic NixOS configurations; see ./config/fixtures.nix.
        fixtures = import ./config/fixtures.nix { inherit inputs self; };

        # Evaluates Home Manager modules for a throwaway user.
        evalHome =
          modules:
          (inputs.home-manager.lib.homeManagerConfiguration {
            inherit pkgs;
            modules = [
              {
                home = {
                  username = "feature-check";
                  homeDirectory = "/tmp/feature-check";
                  stateVersion = "24.11";
                };
              }
            ]
            ++ modules;
          }).config;

        # Takes NixOS-style `{ assertion, message }` records. Builds an empty
        # marker when all hold; otherwise fails evaluation listing every
        # failed message, not just the first.
        mkAssertCheck =
          name: assertions:
          let
            failed = lib.filter (check: !check.assertion) assertions;
          in
          if failed == [ ] then
            pkgs.runCommand name { } "touch $out"
          else
            throw "${name} failed:\n${lib.concatMapStringsSep "\n" (check: "- ${check.message}") failed}";

        # Checks an aspect that registers one remote MCP server, authorized by
        # the client's own OAuth flow, in the shared registry.
        mkRemoteMcpCheck =
          server:
          let
            absent = evalHome [ ];
            selected = evalHome [ self.modules.homeManager."${server}-mcp" ];
            entry = selected.programs.mcp.servers.${server};
          in
          mkAssertCheck "${server}-mcp" [
            {
              assertion = !(absent.programs.mcp.servers ? ${server});
              message = "The ${server} MCP server must not be registered without importing its aspect.";
            }
            {
              assertion =
                selected.programs.mcp.enable && builtins.attrNames selected.programs.mcp.servers == [ server ];
              message = "Importing ${server}-mcp must register only the ${server} server in the shared MCP registry.";
            }
            {
              assertion = lib.hasPrefix "https://" entry.url && entry.command == null && entry.headers == { };
              message = "${server} must use its remote endpoint with client-managed OAuth, no local command or static headers.";
            }
            {
              assertion =
                !(selected.programs.opencode.enable or false) && !(selected.programs.claude-code.enable or false);
              message = "The MCP aspect must not enable any client by itself.";
            }
          ];
      };
    };
}
