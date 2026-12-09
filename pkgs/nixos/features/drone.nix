{
  config,
  pkgs,
  lib,
  ...
}:
with import ../dependencies.nix;
{
  config = lib.mkIf config.machines.features.drone.enable {
    environment.systemPackages = [
      anixpkgs.drone-sitl
      anixpkgs.drone-logs
      pkgs.foxglove-studio
    ];
  };
}
