{ config, ... }:
let
  games = config.fileSystems."/mnt/games".mountPoint;
  buildDir = "${games}/nix-build";
in
{
  # The system disk, a DRAM-less QLC NVMe, stalls under sustained writes. The
  # games disk takes the heavy ones. tmpfiles rules here only create
  # directories: none may clean the reinstall staging in ${games}/migration.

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
  };
}
