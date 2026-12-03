{ config, lib, ... }:
let
  personalProfile = "personal";
in
{
  # Work stays on skhd's alt+shift+b default profile.
  services.skhd.skhdConfig = ''
    alt + shift - p : open -na Firefox --env MOZ_DISABLE_SAFE_MODE_KEY=1 --args -P ${lib.escapeShellArg personalProfile}
  '';

  home-manager.users.${config.my.user.name}.my.firefox = {
    # The existing default profile holds work accounts.
    defaultProfileLabel = "work";
    extraProfiles = [ personalProfile ];
  };
}
