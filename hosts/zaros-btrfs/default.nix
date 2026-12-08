# Zaros after the system-disk reinstall (FEL-93). Until then, zaros keeps the
# installed ext4 layout. The reinstall replaces ../zaros/ext4.nix with
# ../zaros/disk.nix and home-snapshots in zaros itself and removes this output.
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
