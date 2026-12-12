# Zaros after step 1 of docs/installer.md: the data disk on Btrfs, the system
# disk still on the installed ext4 layout. Until step 1 runs, zaros keeps the
# ext4 games disk. Step 1 then makes zaros this output and removes it.
{ ... }:
{
  imports = [
    ../zaros
    ../zaros/data-disk.nix
    ../zaros/storage.nix
    ./settings.nix
  ];
}
