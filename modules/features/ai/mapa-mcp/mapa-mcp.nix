{
  config,
  self,
  secretsDir,
  ...
}:
let
  registry = config.flake.modules;
  # Each bot has its own service token for the Mapa do Acerto admin MCP (ADR-107 in that repo):
  # `ops-token` in secrets/mapa-mcp.yaml becomes /run/secrets/mapa-mcp/ops-token.
  bots = [ "ops" ];
  tokenDir = "/run/secrets/mapa-mcp";
  url = "https://mapa-mcp.ftm.dev.br/mcp";
in
{
  # The token file is readable only by the user; the launcher reads it on every start, so a
  # rotated token takes effect on the next session.
  flake.modules.nixos.mapa-mcp =
    { config, lib, ... }:
    {
      imports = [ registry.nixos.sops ];

      sops.secrets = lib.listToAttrs (
        map (bot: {
          name = "mapa-mcp/${bot}-token";
          value = {
            sopsFile = secretsDir + "/mapa-mcp.yaml";
            key = "${bot}-token";
            path = "${tokenDir}/${bot}-token";
            owner = config.my.user.name;
            mode = "0400";
          };
        }) bots
      );

      home-manager.sharedModules = [ registry.homeManager.mapa-mcp ];
    };

  # `mapa-mcp <bot>` is a stdio MCP server for one Orca bot: mcp-proxy bridges it to the remote
  # streamable HTTP endpoint with the bot's token as the bearer. It stays out of programs.mcp,
  # which every Claude Code session on the host would load as the bot.
  flake.modules.homeManager.mapa-mcp =
    { lib, pkgs, ... }:
    {
      home.packages = [
        (pkgs.writeShellApplication {
          name = "mapa-mcp";
          text = ''
            case "$*" in
              ${lib.concatStringsSep "|" bots}) ;;
              *)
                echo 'usage: mapa-mcp <bot>, where <bot> is one of: ${lib.concatStringsSep " " bots}' >&2
                exit 2
                ;;
            esac
            token_file="${tokenDir}/$1-token"
            if [[ ! -r "$token_file" || ! -s "$token_file" ]]; then
              echo "mapa-mcp: no token for bot $1 at $token_file; is mapa-mcp imported on this host?" >&2
              exit 1
            fi
            API_ACCESS_TOKEN="$(< "$token_file")"
            export API_ACCESS_TOKEN
            exec ${lib.getExe pkgs.mcp-proxy} --transport streamablehttp ${url}
          '';
        })
      ];
    };

  perSystem =
    {
      lib,
      pkgs,
      evalHome,
      fixtures,
      mkAssertCheck,
      ...
    }:
    {
      checks.mapa-mcp = import ./config/test-launcher.nix {
        inherit
          lib
          pkgs
          self
          evalHome
          fixtures
          mkAssertCheck
          secretsDir
          ;
      };
    };
}
