{
  config,
  lib,
  modulesPath,
  ...
}:
{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "ahci"
    "sd_mod"
    "sdhci_pci"
  ];
  # i915 takes the GPU over from the built-in simpledrm, whose card0 then
  # disappears. In stage 2, after the initrd dropped its udev database, that
  # left card0's /dev/dri/by-path link dangling, and the Intel GPU device
  # plugin failed on it. Loaded in the initrd, i915 takes over while the udev
  # that made the link can still remove it. The initrd gets its firmware too.
  boot.initrd.kernelModules = [ "i915" ];
  boot.kernelModules = [ "kvm-intel" ];
  boot.extraModulePackages = [ ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
