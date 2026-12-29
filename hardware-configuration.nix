# Based on /etc/nixos/hardware-configuration.nix (nixos-generate-config)
# for the Ryzen AI MAX+ 395 desktop, plus a few repo-specific additions.
{
  config,
  lib,
  modulesPath,
  ...
}: {
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot = {
    supportedFilesystems = ["ntfs" "nfs"];
    initrd = {
      availableKernelModules = ["nvme" "thunderbolt" "xhci_pci" "usbhid" "usb_storage" "sd_mod"];
      kernelModules = [];
    };
    loader = {
      systemd-boot.enable = true;
      efi.canTouchEfiVariables = true;
    };
    kernelModules = ["kvm-amd" "amdgpu"];
    extraModulePackages = [];
  };

  hardware.graphics.enable32Bit = true;
  hardware.flipperzero.enable = true;

  fileSystems."/" = {
    device = "/dev/disk/by-uuid/0275b212-b970-4e84-b714-8a0844cd78b1";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/E46A-9AC6";
    fsType = "vfat";
    options = ["fmask=0077" "dmask=0077"];
  };

  swapDevices = [
    {device = "/dev/disk/by-uuid/a089cd24-3fe5-442e-a807-2ca4f7e27986";}
  ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
