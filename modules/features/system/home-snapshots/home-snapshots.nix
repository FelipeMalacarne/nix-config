{
  flake.modules.nixos.home-snapshots =
    { config, ... }:
    let
      user = config.my.user.name;
    in
    {
      # Snapper keeps snapshots in /home/.snapshots. Mounted from a subvolume
      # beside the /home subvolume rather than inside it, the snapshots survive
      # a rollback or replacement of /home.
      assertions = [
        {
          assertion =
            (config.fileSystems."/home".fsType or null) == "btrfs"
            && (config.fileSystems."/home/.snapshots".fsType or null) == "btrfs";
          message = "home-snapshots needs /home and /home/.snapshots on their own Btrfs subvolumes.";
        }
      ];

      services.snapper.configs.home = {
        SUBVOLUME = "/home";
        ALLOW_USERS = [ user ];
        SYNC_ACL = true;
        TIMELINE_CREATE = true;
        TIMELINE_CLEANUP = true;
        TIMELINE_LIMIT_HOURLY = 24;
        TIMELINE_LIMIT_DAILY = 7;
        TIMELINE_LIMIT_WEEKLY = 4;
        TIMELINE_LIMIT_MONTHLY = 0;
        TIMELINE_LIMIT_QUARTERLY = 0;
        TIMELINE_LIMIT_YEARLY = 0;
      };
    };
}
