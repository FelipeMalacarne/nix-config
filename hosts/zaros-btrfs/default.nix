# Zaros after the system-disk reinstall (FEL-93), step 2 of docs/installer.md:
# zaros with the Btrfs system disk. Until then, zaros keeps the installed ext4
# system disk. The reinstall makes zaros this output and removes it.
{ self, ... }:
{
  imports = with self.modules.nixos; [
    ../zaros
    ../zaros/disk.nix
    ./settings.nix
    ./vm.nix
    # system
    home-snapshots
  ];
}
