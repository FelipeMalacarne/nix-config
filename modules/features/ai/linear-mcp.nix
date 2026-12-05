let
  url = "https://mcp.linear.app/mcp";
in
{
  flake.modules.homeManager.linear-mcp = {
    programs.mcp = {
      enable = true;
      servers.linear.url = url;
    };
  };

  perSystem =
    { mkRemoteMcpCheck, ... }:
    {
      checks.linear-mcp = mkRemoteMcpCheck "linear" url;
    };
}
