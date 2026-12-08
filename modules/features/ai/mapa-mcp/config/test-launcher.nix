{
  lib,
  pkgs,
  self,
  evalHome,
  fixtures,
  mkAssertCheck,
  secretsDir,
  tokenDir,
  url,
}:
let
  absent = evalHome [ ];
  selected = evalHome [ self.modules.homeManager.mapa-mcp ];
  host = fixtures.mkFeatureConfig [
    self.modules.nixos.base
    self.modules.nixos.mapa-mcp
  ];
  secret = host.sops.secrets."mapa-mcp/ops-token";
  isLauncher = package: lib.getName package == "mapa-mcp";
  launcher = lib.findFirst isLauncher null selected.home.packages;
  encrypted = builtins.readFile (secretsDir + "/mapa-mcp.yaml");
  evaluation = mkAssertCheck "mapa-mcp-evaluation" [
    {
      assertion = !(lib.any isLauncher absent.home.packages);
      message = "mapa-mcp must not be installed without importing its aspect.";
    }
    {
      assertion = launcher != null && !(selected.programs.mcp.enable or false);
      message = "mapa-mcp must install the launcher and stay out of programs.mcp, which every session would load as the bot.";
    }
    {
      assertion =
        secret.owner == host.my.user.name
        && secret.mode == "0400"
        && secret.path == "${tokenDir}/ops-token"
        && secret.key == "ops-token"
        && secret.sopsFile == secretsDir + "/mapa-mcp.yaml";
      message = "The ops token must come from secrets/mapa-mcp.yaml to ${tokenDir}/ops-token, owned by the user with mode 0400.";
    }
    {
      assertion = lib.any isLauncher (fixtures.homeOf host).home.packages;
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
    test "$*" = '--transport streamablehttp ${url}'
    test "$API_ACCESS_TOKEN" = mapa_svc_fixture-not-a-credential
    touch "$PROXY_STARTED"
  '';
in
pkgs.runCommand "mapa-mcp" { } ''
  test -e ${evaluation}
  substitute ${lib.getExe launcher} "$TMPDIR/launcher" \
    --replace-fail ${lib.getExe pkgs.mcp-proxy} ${mockProxy} \
    --replace-fail ${tokenDir} "$TMPDIR/secrets"
  chmod +x "$TMPDIR/launcher"
  mkdir "$TMPDIR/secrets"
  printf '%s\n' mapa_svc_fixture-not-a-credential > "$TMPDIR/secrets/ops-token"
  export PROXY_STARTED="$TMPDIR/started"
  export API_ACCESS_TOKEN=stale-fixture-token

  "$TMPDIR/launcher" ops > "$TMPDIR/stdout" 2> "$TMPDIR/stderr"
  test -f "$PROXY_STARTED"
  test ! -s "$TMPDIR/stdout"
  test ! -s "$TMPDIR/stderr"
  rm "$PROXY_STARTED"

  for bot in lead ../ops Ops ""; do
    if "$TMPDIR/launcher" "$bot" > "$TMPDIR/stdout" 2> "$TMPDIR/stderr"; then
      echo "mapa-mcp must refuse bot '$bot'" >&2
      exit 1
    fi
    test ! -e "$PROXY_STARTED"
    test ! -s "$TMPDIR/stdout"
    if grep -Fq 'fixture-not-a-credential' "$TMPDIR/stderr"; then
      echo 'mapa-mcp must not print the token' >&2
      exit 1
    fi
  done
  grep -Fq 'usage: mapa-mcp <bot>' "$TMPDIR/stderr"
  "$TMPDIR/launcher" lead 2> "$TMPDIR/stderr" || true
  grep -Fq 'add lead-token to secrets/mapa-mcp.yaml' "$TMPDIR/stderr"
  touch "$out"
''
