{
  pkgs,
  config,
  lib,
  ...
}:
with (import ../dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
let
  cfg = config.mods.opts;
  browser-aliases =
    if cfg.browserExec == null then
      null
    else
      (anixpkgs.callPackage ../../bash-packages/browser-aliases {
        browserExec = cfg.browserExec;
      });
  version-string = "anix - ${if local-build then "Local Build" else "v${anixpkgs-version}"} - ${
    if cfg.standalone then "Home-Manager" else "NixOS"
  } ${nixos-version}";
  wallpaper-regen = pkgs.callPackage ../../bash-packages/wallpaper-regen {
    pkgData = anixpkgs.pkgData;
    screenResolution = cfg.screenResolution;
    label = version-string;
  };
  # The Nexus hub UI as a standalone browser web app.
  nexus-url = "https://192.168.50.194/nexus/";
  nexus-app = [
    (pkgs.makeDesktopItem {
      name = "nexus";
      desktopName = "Nexus";
      comment = "Nexus LAN hub";
      icon = "nexus";
      exec = "${cfg.browserExec} --app=${nexus-url}";
      # Chrome's Wayland app id for --app windows, so the dock groups them.
      startupWMClass = "chrome-192.168.50.194__nexus_-Default";
      terminal = false;
      categories = [ "Network" ];
    })
    (pkgs.runCommand "nexus-icon" { } ''
      install -Dm644 ${anixpkgs.pkgData.icons.apps.nexus.data} $out/share/icons/hicolor/512x512/apps/nexus.png
    '')
  ];
in
{
  dconf.settings = (
    {
      "org/gnome/desktop/background" = {
        "picture-uri" = "${cfg.homeDir}/.background-image";
      };
      "org/gnome/desktop/screensaver" = {
        "picture-uri" = "${cfg.homeDir}/.background-image";
      };
    }
    // (
      if (cfg.standalone == false) then
        {
          "org/gnome/desktop/wm/preferences" = {
            "button-layout" = ":minimize,maximize,close";
          };
          "org/gnome/desktop/interface" = {
            "clock-format" = "12h";
            "clock-show-weekday" = true;
          };
          "org/gnome/desktop/notifications" = {
            "show-banners" = lib.mkDefault false;
          };
          "org/gnome/desktop/privacy" = {
            "remember-recent-files" = false;
          };
          "org/gnome/shell" = {
            "favorite-apps" = [
              "org.gnome.Nautilus.desktop"
              "google-chrome.desktop"
              "terminator.desktop"
              "pinta.desktop"
              "gimp.desktop"
              "org.inkscape.Inkscape.desktop"
              "audacity.desktop"
              "blender.desktop"
              "homevpn-gui.desktop"
              "folio.desktop"
              "nexus.desktop"
            ];
            "enabled-extensions" = [ "Vitals@CoreCoding.com" ];
          };
          "org/gnome/shell/extensions/dash-to-dock" = {
            "dash-max-icon-size" = "16";
          };
          "org/gnome/desktop/peripherals/touchpad" = {
            "tap-to-click" = true;
            "two-finger-scrolling-enabled" = true;
          };
          "org/gnome/mutter" = {
            "dynamic-workspaces" = false;
          };
          "org/gnome/desktop/wm/preferences" = {
            "num-workspaces" = 1;
          };
        }
      else
        { }
    )
  );

  home.packages =
    with pkgs;
    [
      wallpaper-regen
      typora
      terminator
      anixpkgs.getres
    ]
    ++ (
      if cfg.standalone == false then
        [
          kooha # wayland-compatible screen recorder
          gnome-tweaks
          gnomeExtensions.vitals
          sqlitebrowser
          vlc
          evince
          calibre
          xclip
          graphviz
          gimp
          simplescreenrecorder
          pinta
          pandoc
          texlive.combined.scheme-full
          poppler-utils
          meld
          libreoffice-qt
          unstable.google-chrome
        ]
        ++ nexus-app
        ++ [
          unstable.inkscape
          unstable.audacity
          blender
        ]
      else
        [ ]
    )
    ++ (
      if browser-aliases != null then
        (
          [ browser-aliases ]
          ++ (
            if cfg.standalone == true then
              [
                (pkgs.writeShellScriptBin "captive-browser" ''
                  ${cfg.browserExec} "http://nmcheck.gnome.org/" ${anixpkgs.redirects.suppress_all}
                '')
              ]
            else
              [ ]
          )
        )
      else
        [ ]
    );

  gtk = lib.mkIf (cfg.standalone == false) {
    enable = true;
    iconTheme = {
      name = "Nordzy";
      package = pkgs.nordzy-icon-theme;
    };
    theme = {
      name = "Nordic";
      package = pkgs.nordic;
    };
  };

  home.file =
    with anixpkgs.pkgData;
    (
      {
        ".config/terminator/config".source = ../res/terminator-config; # https://rigel.netlify.app/#terminal
        ".local/share/nautilus/scripts/terminal".source = (pkgs.writeShellScript "terminal" "terminator");
        ".config/nautilus/scripts-accels".text = "F4 terminal";
        "Templates/EmptyDocument".text = "";
      }
      // (
        if (cfg.standalone == false) then
          {
            ".face".source = img.ajt-logo-white.data;
            ".config/gtk-4.0/${themes.nordic-gtk4.thumbnail.name}".source = themes.nordic-gtk4.thumbnail.data;
          }
        else
          { }
      )
    );

  systemd.user.services.wallpaper-regen = {
    Unit = {
      Description = "Regenerate desktop wallpaper";
      After = [ "graphical-session.target" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "${wallpaper-regen}/bin/wallpaper-regen";
    };
    Install = {
      WantedBy = [ "default.target" ];
    };
  };

  systemd.user.timers.wallpaper-regen = {
    Unit = {
      Description = "Regenerate desktop wallpaper every 15 minutes";
      After = [ "graphical-session.target" ];
    };
    Timer = {
      OnBootSec = "5";
      OnUnitActiveSec = "15min";
      Persistent = true;
    };
    Install = {
      WantedBy = [ "timers.target" ];
    };
  };
}
