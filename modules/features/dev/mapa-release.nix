{ config, secretsDir, ... }:
let
  registry = config.flake.modules;
in
{
  # Cloudflare credentials for `task release` in the Mapa do Acerto repo.
  # The rendered env file is /run/secrets/rendered/mapa-release.env.
  flake.modules.nixos.mapa-release = { config, ... }: {
    imports = [ registry.nixos.sops ];

    sops.secrets."mapa/cloudflare-api-token" = {
      sopsFile = secretsDir + "/mapa-release.yaml";
      key = "cloudflare-api-token";
    };
    sops.secrets."mapa/cloudflare-account-id" = {
      sopsFile = secretsDir + "/mapa-release.yaml";
      key = "cloudflare-account-id";
    };

    sops.templates."mapa-release.env" = {
      owner = config.my.user.name;
      mode = "0400";
      content = ''
        CLOUDFLARE_API_TOKEN=${config.sops.placeholder."mapa/cloudflare-api-token"}
        CLOUDFLARE_ACCOUNT_ID=${config.sops.placeholder."mapa/cloudflare-account-id"}
      '';
    };
  };
}
