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
        requires = lib.mkIf modelsOutsideState [ "ollama-models.service" ];
        after = lib.mkIf modelsOutsideState [ "ollama-models.service" ];
      };
      # tmpfiles runs before a models directory on its own mount exists: at
      # boot it races nofail mounts, and a switch mounts new filesystems after
      # it. The sandbox of ollama.service, even for an ExecStartPre=+, fails on
      # a missing modelsDir, so this unit creates it once the mount is there.
      systemd.services.ollama-models = lib.mkIf modelsOutsideState {
        description = "Ollama's models directory";
        unitConfig.RequiresMountsFor = [ cfg.modelsDir ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${config.systemd.package}/bin/systemd-tmpfiles --create /etc/tmpfiles.d/ollama.conf";
        };
      };
    };
}
