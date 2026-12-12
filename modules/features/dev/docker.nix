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
      # tmpfiles runs before a data root on its own mount exists: at boot it
      # races the nofail mounts, and a switch mounts new filesystems after it.
      # Applying the rules again once the data root is mounted sets them there.
      systemd.services.docker.serviceConfig.ExecStartPre = [
        "-${config.systemd.package}/bin/systemd-tmpfiles --create /etc/tmpfiles.d/docker.conf"
      ];
    };
}
