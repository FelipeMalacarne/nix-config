{ config, lib, ... }:
let
  games = "/mnt/games";
  buildDir = "${games}/nix-build";
  user = config.my.user.name;
  owner = {
    inherit user;
    inherit (config.users.users.${user}) group;
  };
in
# The 2 TB KINGSTON SNV3S2000G as installed, one ext4 filesystem. Step 1 of
# docs/installer.md replaces it with ./data-disk.nix and ./storage.nix, and
# then removes this file.
#
# The system disk, a DRAM-less QLC NVMe, stalls under sustained writes. The
# games disk takes the heavy ones. tmpfiles rules here only create
# directories. A VM variant replaces fileSystems and has no games disk.
lib.mkMerge [
  {
    fileSystems.${games} = {
      device = "/dev/disk/by-uuid/8701a071-fed6-475b-a14c-40ef8e46e76a";
      fsType = "ext4";
      options = [
        "defaults"
        "nofail"
        "user"
        "exec"
      ];
    };
  }
  (lib.mkIf (config.fileSystems ? ${games}) {
    # Only the build's temporary directory moves; its sandbox chroot and outputs
    # stay in /nix/store.
    nix.settings.build-dir = buildDir;
    # Without the games disk, the daemon still starts and builds on the system disk.
    systemd.services.nix-daemon.unitConfig.WantsMountsFor = [ buildDir ];

    systemd.tmpfiles.settings.games-disk = {
      # Like /nix/var/nix/builds. Nix warns against a world-writable build dir:
      # together with other flaws, it has let builds escape the sandbox.
      ${buildDir}.d = {
        user = "root";
        group = "root";
        mode = "0755";
      };
      # Work directories of heavy jobs: disk images, VM disks and binary caches.
      "${games}/zaros-scratch".d = owner // {
        mode = "0700";
      };
      # What the nix-config rehearsals record.
      "${games}/nix-config-evidence".d = owner // {
        mode = "0755";
      };
    };
  })
]
