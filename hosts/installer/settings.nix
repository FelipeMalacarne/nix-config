{
  config,
  inputs,
  modulesPath,
  pkgs,
  ...
}:
{
  imports = [ (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix") ];

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # ZFS also makes the ISO a rescue system for Saradomin's pools. Set without
  # mkDefault, so a kernel the ZFS module does not support fails evaluation.
  boot.supportedFilesystems.zfs = true;

  environment.systemPackages = [
    inputs.disko.packages.${pkgs.stdenv.hostPlatform.system}.disko
    pkgs.git
    pkgs.rsync
  ];

  # The installer profile already starts sshd and permits root logins.
  users.users.root.openssh.authorizedKeys.keyFiles = config.my.infrastructure.ssh.authorizedKeys;
}
