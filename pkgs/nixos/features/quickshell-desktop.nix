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
    # Password check for the facet lock screen.
    security.pam.services.facet-lock = { };
    services.displayManager.sessionPackages = [ anixpkgs.facet ];

    environment.systemPackages = [
      anixpkgs.facet
      pkgs.brightnessctl
      pkgs.wireplumber
    ];

    # Taken from google-fonts: pkgs.jetbrains-mono rebuilds through gftools here.
    fonts.packages = [
      (pkgs.google-fonts.override {
        fonts = [
          "SpaceGrotesk"
          "JetBrainsMono"
        ];
      })
    ];
  };
}
