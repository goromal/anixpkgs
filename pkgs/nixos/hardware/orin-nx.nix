{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot.initrd.availableKernelModules = [
    "nvme"
  ];
  boot.initrd.kernelModules = [ ];
  boot.kernelModules = [ ];
  boot.extraModulePackages = [ ];

  # Root encrypted in place (FDE pilot). The LUKS UUID was chosen up front and
  # passed to `cryptsetup reencrypt --uuid`; the ext4 inside keeps its label.
  boot.initrd.luks.devices.cryptroot = {
    device = "/dev/disk/by-uuid/4d905855-538f-444f-851d-1c9df0da0664";
    allowDiscards = true;
  };

  fileSystems."/" = {
    device = "/dev/mapper/cryptroot";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/EFI";
    fsType = "vfat";
    options = [
      "fmask=0022"
      "dmask=0022"
    ];
  };

  # Prevent OOM during large builds (e.g. PyTorch): one job at a time, all
  # cores available to it, with swap headroom for peak allocation spikes.
  swapDevices = [
    {
      device = "/swapfile";
      size = 8192;
    }
  ];

  nixpkgs.hostPlatform = lib.mkDefault "aarch64-linux";
}
