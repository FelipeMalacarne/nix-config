# Zaros after the system-disk reinstall (FEL-93), step 2 of docs/installer.md:
# zaros-data-btrfs with the Btrfs system disk. Until then, zaros keeps the
# installed ext4 layouts. The reinstall makes zaros this output and removes it.
{ self, ... }:
{
  imports = with self.modules.nixos; [
    ../zaros-data-btrfs
    ../zaros/disk.nix
    ./settings.nix
    ./vm.nix
    # system
    home-snapshots
  ];
}
