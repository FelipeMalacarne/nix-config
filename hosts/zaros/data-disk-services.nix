{ config, ... }:
let
  user = config.my.user.name;
  buildDir = "/data/nix-build";
in
{
  # Points each service at its area of ./data-disk.nix.
  virtualisation.docker.daemon.settings.data-root = "/data/containers/docker";
  my.orca.workspaces = "/data/work/orca";
  my.githubActionsRunner.workRoot = "/data/work/github-actions-runner";
  services.ollama.modelsDir = "/data/models/ollama";

  # Only the build's temporary directory moves; its sandbox chroot and outputs
  # stay in /nix/store.
  nix.settings.build-dir = buildDir;
  # Without the data disk the daemon stays down rather than build on the
  # system disk. Its socket stays closed too, so clients such as the Home
  # Manager activation fail at once instead of hanging until a timeout.
  systemd.services.nix-daemon.unitConfig.RequiresMountsFor = [ buildDir ];
  systemd.sockets.nix-daemon.unitConfig.RequiresMountsFor = [ buildDir ];

  services.snapper.configs.repos = {
    SUBVOLUME = "/home/${user}/repos";
    ALLOW_USERS = [ user ];
    SYNC_ACL = true;
    TIMELINE_CREATE = true;
    TIMELINE_CLEANUP = true;
    TIMELINE_LIMIT_HOURLY = 12;
    TIMELINE_LIMIT_DAILY = 3;
    TIMELINE_LIMIT_WEEKLY = 0;
    TIMELINE_LIMIT_MONTHLY = 0;
    TIMELINE_LIMIT_QUARTERLY = 0;
    TIMELINE_LIMIT_YEARLY = 0;
  };
}
