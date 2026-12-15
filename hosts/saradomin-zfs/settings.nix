{
  # ../saradomin/zfs-disk.nix replaces the installed ext4 layout.
  disabledModules = [ ../saradomin/disk.nix ];

  # After the reinstall, every volume lives in an OpenEBS ZFS class; the
  # migration recreates the old local-path volumes there.
  my.k3s.disable = [ "local-storage" ];
}
