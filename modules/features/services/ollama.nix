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
      systemd.services.ollama = {
        # Models on a missing mount would fill the filesystem below it.
        unitConfig.RequiresMountsFor = [ cfg.modelsDir ];
        # The sandbox makes modelsDir writable and fails to start when it is
        # missing, as on a mount that tmpfiles ran before. Create it again,
        # outside the sandbox, once the mount is there.
        serviceConfig.ExecStartPre = lib.mkIf modelsOutsideState [
          "+${config.systemd.package}/bin/systemd-tmpfiles --create /etc/tmpfiles.d/ollama.conf"
        ];
      };
    };
}
