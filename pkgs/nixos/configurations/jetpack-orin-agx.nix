{
  config,
  pkgs,
  lib,
  ...
}:
{
  imports = [
    ../profiles/jetpack.nix
    ../hardware/orin-agx.nix
  ];
  machines.base.nixosState = "25.11";
  machines.base.wifiInterfaceName = "wlP1p1s0";
  hardware.nvidia-jetpack.som = "orin-agx";
  hardware.nvidia-jetpack.carrierBoard = "devkit";
  networking.hostName = "jetson-orin-agx";
  # Encrypted root (hardware/orin-agx.nix); unlocked over initrd SSH on port
  # 2222 or at https://192.168.50.56/ (fde-unlock-cert).
  machines.features.remoteUnlock = {
    enable = lib.mkForce true;
    https.enable = true;
  };
  # One-shot in-place encryption entry; remove once the root is encrypted.
  machines.fdeMaintenance = {
    enable = true;
    device = "/dev/disk/by-id/nvme-VSFAN8CI1920G-V11-H_65347-0030-part2";
    luksUuid = "2b17107f-0116-466a-9839-1e1454bf777b";
    consoleTty = "/dev/ttyTCU0";
  };

  services.comfyui.cozy.workflows = [
    "imggen-quantized"
    "imggen2-quantized"
  ];
  services.bitd.checks = [ "cozy_imggen_quantized" ];

  nix.settings.max-jobs = lib.mkForce 1;
  nix.settings.cores = lib.mkForce 4;

  machines.base.acceptRemoteBuilds = true;
}
