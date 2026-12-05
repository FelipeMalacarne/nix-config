{ self, ... }:
let
  url = "https://grafana-mcp.ftm.dev.br/mcp";
in
{
  flake.modules.homeManager.grafana-mcp = {
    programs.mcp = {
      enable = true;
      servers.grafana.url = url;
    };
  };

  perSystem =
    { evalHome, mkAssertCheck, ... }:
    let
      absent = evalHome [ ];
      selected = evalHome [ self.modules.homeManager.grafana-mcp ];
      server = selected.programs.mcp.servers.grafana;
    in
    {
      checks.grafana-mcp = mkAssertCheck "grafana-mcp" [
        {
          assertion = !(absent.programs.mcp.servers ? grafana);
          message = "Grafana MCP must not be registered without importing its aspect.";
        }
        {
          assertion =
            selected.programs.mcp.enable && builtins.attrNames selected.programs.mcp.servers == [ "grafana" ];
          message = "Importing grafana-mcp must register only the Grafana server in the shared MCP registry.";
        }
        {
          assertion = server.url == url && server.command == null && server.headers == { };
          message = "Grafana must use its remote endpoint with client-managed OAuth, no local command or static headers.";
        }
        {
          assertion =
            !(selected.programs.opencode.enable or false) && !(selected.programs.claude-code.enable or false);
          message = "The MCP aspect must not enable any client by itself.";
        }
      ];
    };
}
