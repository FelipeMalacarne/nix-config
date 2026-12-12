{
  # ../zaros/disk.nix and ../zaros/data-disk.nix replace the installed layouts.
  disabledModules = [
    ../zaros/ext4.nix
    ../zaros/games-disk.nix
  ];
}
