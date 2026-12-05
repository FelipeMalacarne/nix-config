{
  flake.modules.homeManager.grafana-mcp = {
    programs.mcp = {
      enable = true;
      servers.grafana.url = "https://grafana-mcp.ftm.dev.br/mcp";
    };
  };

  perSystem =
    { mkRemoteMcpCheck, ... }:
    {
      checks.grafana-mcp = mkRemoteMcpCheck "grafana";
    };
}
