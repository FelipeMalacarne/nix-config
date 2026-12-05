{
  flake.modules.homeManager.linear-mcp = {
    programs.mcp = {
      enable = true;
      servers.linear.url = "https://mcp.linear.app/mcp";
    };
  };

  perSystem =
    { mkRemoteMcpCheck, ... }:
    {
      checks.linear-mcp = mkRemoteMcpCheck "linear";
    };
}
