# Installer ISO for reinstalling or rescuing the NixOS hosts:
# nix build .#installer-iso
{ self, ... }:
{
  imports = with self.modules.nixos; [
    ./settings.nix
    infrastructure
  ];
}
