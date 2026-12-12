# Zaros after the system-disk reinstall (FEL-93), step 2 of docs/installer.md,
# with the data disk of step 1. Until then, zaros keeps the installed ext4
# layouts. The reinstall makes zaros this output and removes it.
{ self, ... }:
{
  imports = with self.modules.nixos; [
    ../zaros
    ../zaros/disk.nix
    ../zaros/data-disk.nix
    ../zaros/storage.nix
    ./settings.nix
    ./vm.nix
    # system
    home-snapshots
  ];
}
