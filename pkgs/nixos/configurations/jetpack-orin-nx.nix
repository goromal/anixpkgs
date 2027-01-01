{
  config,
  pkgs,
  lib,
  ...
}:
{
  imports = [
    ../profiles/jetpack.nix
    ../hardware/orin-nx.nix
  ];
  machines.base.nixosState = "25.11";
  machines.base.wifiInterfaceName = "wlp1s0";
  hardware.nvidia-jetpack.som = "orin-nx";
  hardware.nvidia-jetpack.carrierBoard = "devkit";
  networking.hostName = "jetson-orin-nx";
  # FDE pilot: initrd SSH on port 2222 unlocks the LUKS root after a reboot.
  machines.features.remoteUnlock = {
    enable = lib.mkForce true;
    # Early-boot HTTPS unlock page at https://192.168.50.86/ (fde-unlock-cert).
    https.enable = true;
  };

  nix.settings.max-jobs = lib.mkForce 1;
  nix.settings.cores = lib.mkForce 4;

  machines.base.remoteBuilders = [
    "jetson-orin-agx"
    "personal-dell"
  ];
}
