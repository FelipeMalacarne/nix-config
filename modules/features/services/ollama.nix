{
  flake.modules.nixos.ollama =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.ollama;
      # A dynamic user owns only its state directory, so models kept elsewhere
      # need a static owner.
      modelsOutsideState = !lib.hasPrefix "${cfg.home}/" cfg.modelsDir;
    in
    {
      services.ollama = {
        enable = true;
        package = lib.mkDefault (
          if config.hardware.nvidia.modesetting.enable then pkgs.ollama-cuda else pkgs.ollama
        );
        user = lib.mkIf modelsOutsideState "ollama";
      };

      systemd.tmpfiles.settings.ollama = lib.mkIf modelsOutsideState {
        ${cfg.modelsDir}.d = {
          inherit (cfg) user group;
          mode = "0755";
        };
      };
      # Models on a missing mount would fill the filesystem below it.
      systemd.services.ollama.unitConfig.RequiresMountsFor = [ cfg.modelsDir ];
    };
}
