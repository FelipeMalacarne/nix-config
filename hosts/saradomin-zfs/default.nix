# Saradomin after the reinstall of docs/saradomin-zfs.md. Until then,
# saradomin keeps its ext4 layout. The reinstall replaces ../saradomin/disk.nix
# with ../saradomin/zfs-disk.nix, zram and ./vm.nix in saradomin itself and
# removes this output.
{ self, ... }:
{
  imports = with self.modules.nixos; [
    ../saradomin
    ../saradomin/zfs-disk.nix
    ./settings.nix
    ./vm.nix
    # system
    zram
  ];
}
