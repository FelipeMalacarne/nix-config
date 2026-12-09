{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:
{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "ahci"
    "usb_storage"
    "usbhid"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ "kvm-amd" ];
  boot.extraModulePackages = [ ];

  fileSystems."/mnt/games" = {
    device = "/dev/disk/by-uuid/8701a071-fed6-475b-a14c-40ef8e46e76a";
    fsType = "ext4";
    options = [
      "defaults"
      "nofail"
      "user"
      "exec"
    ];
  };

  # Activating a configuration that mounts / with another filesystem than the
  # running one, such as the ext4 layout on the reinstalled Btrfs disk, would
  # leave the system disk unbootable.
  system.preSwitchChecks.systemDiskLayout =
    let
      fsType = config.fileSystems."/".fsType;
      # stat -f reports ext4 as ext2/ext3.
      statType = if fsType == "ext4" then "ext2/ext3" else fsType;
    in
    ''
      root=$(${pkgs.coreutils}/bin/stat -f -c %T /)
      if [ "$root" != ${lib.escapeShellArg statType} ]; then
        echo "This configuration mounts / as ${fsType}, but the running / is $root." >&2
        exit 1
      fi
    '';

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
