{ config, secretsDir, ... }:
let
  registry = config.flake.modules;
in
{
  # Cloudflare credentials for `task release` in the Mapa do Acerto repo, plus the R2
  # (S3-compatible) keys. The rendered env file is /run/secrets/rendered/mapa-release.env.
  flake.modules.nixos.mapa-release =
    { config, lib, ... }:
    let
      keys = [
        "cf-api-token"
        "cf-account-id"
        "cf-s3-access-key-id"
        "cf-s3-secret-access-key"
        "cf-s3-endpoint"
      ];
      placeholder = key: config.sops.placeholder."mapa/${key}";
    in
    {
      imports = [ registry.nixos.sops ];

      sops.secrets = lib.listToAttrs (
        map (key: {
          name = "mapa/${key}";
          value = {
            sopsFile = secretsDir + "/mapa-release.yaml";
            inherit key;
          };
        }) keys
      );

      sops.templates."mapa-release.env" = {
        owner = config.my.user.name;
        mode = "0400";
        content = ''
          CLOUDFLARE_API_TOKEN=${placeholder "cf-api-token"}
          CLOUDFLARE_ACCOUNT_ID=${placeholder "cf-account-id"}
          R2_ACCESS_KEY_ID=${placeholder "cf-s3-access-key-id"}
          R2_SECRET_ACCESS_KEY=${placeholder "cf-s3-secret-access-key"}
          R2_ENDPOINT=${placeholder "cf-s3-endpoint"}
        '';
      };
    };
}
