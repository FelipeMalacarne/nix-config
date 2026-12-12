{
  flake.modules.nixos.docker =
    { config, ... }:
    let
      user = config.my.user.name;
      dataRoot = config.virtualisation.docker.daemon.settings.data-root or "/var/lib/docker";
    in
    {
      virtualisation.docker.enable = true;
      users.users.${user}.extraGroups = [ "docker" ];

      # A data root on a missing mount would fill the filesystem below it. The
      # socket waits too, or clients would hang on a daemon that cannot start.
      systemd.services.docker.unitConfig.RequiresMountsFor = [ dataRoot ];
      systemd.sockets.docker.unitConfig.RequiresMountsFor = [ dataRoot ];
      # Databases run in volumes and rewrite their files in place. On Btrfs,
      # new volumes inherit No_COW from this directory; elsewhere tmpfiles
      # ignores the attribute.
      systemd.tmpfiles.settings.docker."${dataRoot}/volumes" = {
        d = { };
        h.argument = "+C";
      };
    };
}
