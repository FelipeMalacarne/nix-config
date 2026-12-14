{
  config,
  lib,
  pkgs,
  ...
}:
let
  fsType = config.fileSystems."/".fsType;
in
{
  # Saradomin has two layouts until the reinstall of docs/saradomin-zfs.md:
  # ext4 in disk.nix and ZFS in zfs-disk.nix. Activating one over the other's
  # root would leave the SSD unbootable.
  system.preSwitchChecks.systemDiskLayout = ''
    root=$(${pkgs.util-linux}/bin/findmnt --noheadings --output FSTYPE --target /)
    if [ "$root" != ${lib.escapeShellArg fsType} ]; then
      echo "This configuration mounts / as ${fsType}, but the running / is $root." >&2
      exit 1
    fi
  '';
}
