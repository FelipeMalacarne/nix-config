{
  lib,
  pkgs,
  self,
  evalHome,
  fixtures,
  mkAssertCheck,
  secretsDir,
}:
let
  absent = evalHome [ ];
  selected = evalHome [ self.modules.homeManager.mapa-mcp ];
  host = fixtures.mkFeatureConfig [
    self.modules.nixos.base
    self.modules.nixos.mapa-mcp
  ];
  hostHome = fixtures.homeOf host;
  secrets = lib.filterAttrs (name: _: lib.hasPrefix "mapa-mcp/" name) host.sops.secrets;
  secret = host.sops.secrets."mapa-mcp/ops-token";
  isLauncher = package: lib.getName package == "mapa-mcp";
  launcher = lib.findFirst isLauncher null selected.home.packages;
  registers = home: (home.programs.mcp.servers or { }) ? mapa;
  encrypted = builtins.readFile (secretsDir + "/mapa-mcp.yaml");
  evaluation = mkAssertCheck "mapa-mcp-evaluation" [
    {
      assertion = !(lib.any isLauncher absent.home.packages);
      message = "mapa-mcp must not be installed without importing its aspect.";
    }
    {
      assertion = launcher != null && !(registers selected) && !(registers hostHome);
      message = "mapa-mcp must install the launcher and stay out of programs.mcp, which every session would load as the bot.";
    }
    {
      assertion = builtins.attrNames secrets == [ "mapa-mcp/ops-token" ];
      message = "mapa-mcp must declare exactly the ops bot's token.";
    }
    {
      assertion =
        secret.owner == host.my.user.name
        && secret.mode == "0400"
        && secret.path == "/run/secrets/mapa-mcp/ops-token"
        && secret.key == "ops-token"
        && secret.sopsFile == secretsDir + "/mapa-mcp.yaml";
      message = "The ops token must come from secrets/mapa-mcp.yaml to /run/secrets/mapa-mcp/ops-token, owned by the user with mode 0400.";
    }
    {
      assertion = lib.any isLauncher hostHome.home.packages;
      message = "The NixOS aspect must forward the launcher to the user's Home Manager.";
    }
    {
      assertion =
        lib.hasInfix "ops-token: ENC[AES256_GCM," encrypted && !(lib.hasInfix "mapa_svc_" encrypted);
      message = "secrets/mapa-mcp.yaml must hold the ops token only encrypted.";
    }
  ];
  mockProxy = pkgs.writeShellScript "mock-mcp-proxy" ''
    set -euo pipefail
    test "$*" = '--transport streamablehttp https://mapa-mcp.ftm.dev.br/mcp'
    test "$API_ACCESS_TOKEN" = mapa_svc_fixture-not-a-credential
    touch "$PROXY_STARTED"
  '';
in
pkgs.runCommand "mapa-mcp" { } ''
  test -e ${evaluation}
  substitute ${lib.getExe launcher} "$TMPDIR/launcher" \
    --replace-fail ${lib.getExe pkgs.mcp-proxy} ${mockProxy} \
    --replace-fail /run/secrets/mapa-mcp "$TMPDIR/secrets"
  chmod +x "$TMPDIR/launcher"
  mkdir "$TMPDIR/secrets"
  for bot in ops lead; do
    printf '%s\n' mapa_svc_fixture-not-a-credential > "$TMPDIR/secrets/$bot-token"
  done
  export PROXY_STARTED="$TMPDIR/started"
  export API_ACCESS_TOKEN=stale-fixture-token

  "$TMPDIR/launcher" ops > "$TMPDIR/stdout" 2> "$TMPDIR/stderr"
  test -f "$PROXY_STARTED"
  test ! -s "$TMPDIR/stdout"
  test ! -s "$TMPDIR/stderr"
  rm "$PROXY_STARTED"

  refuse() {
    if "$TMPDIR/launcher" "$@" > "$TMPDIR/stdout" 2> "$TMPDIR/stderr"; then
      echo "mapa-mcp must refuse: $*" >&2
      exit 1
    fi
    test ! -e "$PROXY_STARTED"
    test ! -s "$TMPDIR/stdout"
  }
  # Only the bots the aspect declares; lead has a token file but is not one of them.
  for bot in lead ../ops Ops ""; do
    refuse "$bot"
    grep -Fq 'usage: mapa-mcp <bot>, where <bot> is one of: ops' "$TMPDIR/stderr"
  done
  refuse ops extra
  refuse
  : > "$TMPDIR/secrets/ops-token"
  refuse ops
  grep -Fq 'no token for bot ops' "$TMPDIR/stderr"
  rm "$TMPDIR/secrets/ops-token"
  refuse ops
  grep -Fq 'no token for bot ops' "$TMPDIR/stderr"
  touch "$out"
''
