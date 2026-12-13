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
    # Facet is the default session; GNOME stays available at the login screen.
    services.displayManager.defaultSession = lib.mkDefault "facet";

    # GTK 3/4 menus in the Facet session: `facet session` creates these files at
    # login and removes them at logout, so GNOME keeps its own menus.
    home-manager.users.andrew.gtk.gtk3.extraCss = ''
      @import url("file://${config.users.users.andrew.home}/.local/state/facet/gtk3-menus.css");
    '';
    home-manager.users.andrew.gtk.gtk4.extraCss = ''
      @import url("file://${config.users.users.andrew.home}/.local/state/facet/gtk4-menus.css");
    '';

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
