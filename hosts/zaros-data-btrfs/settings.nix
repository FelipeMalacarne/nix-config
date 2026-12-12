{
  # ../zaros/data-disk.nix replaces the installed ext4 data disk.
  disabledModules = [ ../zaros/data-disk-ext4.nix ];
}
