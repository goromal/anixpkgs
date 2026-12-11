{
  config,
  lib,
  pkgs,
  ...
}:
with import ../dependencies.nix;
let
  features = config.machines.features;
in
{
  config = lib.mkIf features.quickshellDesktop.enable {
    assertions = [
      {
        assertion = features.desktop.enable;
        message = "machines.features.quickshellDesktop adds a session to GDM and needs machines.features.desktop.";
      }
    ];

    programs.hyprland.enable = true;
    services.displayManager.sessionPackages = [ anixpkgs.facet ];

    environment.systemPackages = [
      anixpkgs.facet
      pkgs.brightnessctl
      pkgs.wireplumber
    ];

    fonts.packages = [
      pkgs.jetbrains-mono
      (pkgs.google-fonts.override { fonts = [ "SpaceGrotesk" ]; })
    ];
  };
}
