{
  config,
  lib,
  pkgs,
  ...
}:
let
  games = "/mnt/games";
  buildDir = "${games}/nix-build";
  user = config.my.user.name;
  owner = {
    inherit user;
    inherit (config.users.users.${user}) group;
  };
in
# The data disk, the 2 TB KINGSTON SNV3S2000G, as installed: one ext4
# filesystem at /mnt/games. Step 1 of docs/installer.md replaces this file
# with ./data-disk.nix and ./storage.nix, and then removes it.
#
# The system disk, a DRAM-less QLC NVMe, stalls under sustained writes. The
# data disk takes the heavy ones. tmpfiles rules here only create
# directories. A VM variant replaces fileSystems and has no data disk.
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

    # The mirror of the check in ./data-disk.nix. Once step 1 has made the data
    # disk Btrfs, this layout would mount none of it and put Docker and the
    # Nix builds back on the system disk. The partition label is the one
    # ./data-disk.nix gives it.
    system.preSwitchChecks.dataDiskLayout = ''
      part=/dev/disk/by-partlabel/disk-storage-data
      if [ "$(${pkgs.util-linux}/bin/blkid -s TYPE -o value "$part" 2>/dev/null)" = btrfs ]; then
        echo "This configuration mounts the data disk as ext4 at ${games}, but $part is Btrfs. Activate zaros-data-btrfs." >&2
        exit 1
      fi
    '';
  }
  (lib.mkIf (config.fileSystems ? ${games}) {
    # Only the build's temporary directory moves; its sandbox chroot and outputs
    # stay in /nix/store.
    nix.settings.build-dir = buildDir;
    # Without the data disk, the daemon still starts and builds on the system disk.
    systemd.services.nix-daemon.unitConfig.WantsMountsFor = [ buildDir ];

    systemd.tmpfiles.settings.data-disk-ext4 = {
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
