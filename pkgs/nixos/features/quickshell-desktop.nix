{
  config,
  lib,
  pkgs,
  ...
}:
with (import ../dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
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
    # The module installs Hyprland as a cap_sys_nice wrapper so it can run itself
    # SCHED_RR, but Hyprland 0.55 lowers the ambient capability only on its main
    # thread, so every app it launches inherits CAP_SYS_NICE. The desktop portals
    # (no capabilities) then can't open those apps' /proc/<pid>/root and refuse
    # their requests: Chrome's save dialog never opened, so downloads failed.
    security.wrappers.Hyprland.enable = false;
    # Password check for the facet lock screen.
    security.pam.services.facet-lock = { };
    services.displayManager.sessionPackages = [ anixpkgs.facet ];
    # Facet is the default session; GNOME stays available at the login screen.
    services.displayManager.defaultSession = lib.mkDefault "facet";

    # GTK 3/4 colors in the Facet session: `facet session` creates these files at
    # login and removes them at logout, so GNOME keeps its own look.
    home-manager.users.andrew.gtk.gtk3.extraCss = ''
      @import url("file://${config.users.users.andrew.home}/.local/state/facet/gtk3-menus.css");
    '';
    home-manager.users.andrew.gtk.gtk4.extraCss = ''
      @import url("file://${config.users.users.andrew.home}/.local/state/facet/gtk4-menus.css");
    '';

    # Terminal colors in the Facet session (enabled in res/terminator-config).
    home-manager.users.andrew.home.file.".config/terminator/plugins/facet.py".source =
      "${anixpkgs.facet}/share/facet/terminator/facet.py";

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
