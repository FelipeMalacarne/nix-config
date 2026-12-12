{ inputs, lib, ... }:
let
  toolchains = import ./config/toolchains.nix { inherit (inputs) laravel-cli; };
  # Download caches that default to places outside XDG_CACHE_HOME, which a
  # host may keep on another disk than the home.
  cacheVariables =
    cacheHome:
    let
      node = {
        npm_config_cache = "${cacheHome}/npm";
        pnpm_config_store_dir = "${cacheHome}/pnpm/store";
      };
    in
    {
      go.GOMODCACHE = "${cacheHome}/go/mod";
      inherit node;
      # The Laravel stack carries Node.
      laravel = node;
    };
in
{
  # README "Language toolchains" shows host and dev shell use.
  flake.modules.homeManager = lib.mapAttrs' (
    name: packages:
    lib.nameValuePair "toolchain-${name}" (
      { config, pkgs, ... }:
      {
        home.packages = packages pkgs;
        home.sessionVariables = (cacheVariables config.xdg.cacheHome).${name} or { };
      }
    )
  ) toolchains;

  perSystem =
    { pkgs, ... }:
    {
      devShells = lib.mapAttrs (
        name: packages:
        pkgs.mkShell {
          inherit name;
          packages = packages pkgs;
        }
      ) toolchains;
    };
}
