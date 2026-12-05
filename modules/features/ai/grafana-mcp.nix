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
    { mkRemoteMcpCheck, ... }:
    {
      checks.grafana-mcp = mkRemoteMcpCheck "grafana" url;
    };
}
