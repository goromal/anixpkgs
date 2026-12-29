{
  lib,
  stdenv,
  stdenvNoCC,
  makeWrapper,
  pkg-config,
  python3,
  xcursorgen,
  adwaita-icon-theme,
  coreutils,
  gawk,
  glib,
  gtk3,
  gtk4,
  nordic,
  nordzy-icon-theme,
  grim,
  jq,
  libnotify,
  slurp,
  wl-clipboard,
  xdg-user-dirs,
  util-linux,
  quickshell,
  hyprland,
  hyprlandPlugins,
  pkg-src,
  logo,
}:
let
  # Lets apps that draw their own title bar move/resize their windows (plugin/).
  facet-csd = hyprlandPlugins.mkHyprlandPlugin {
    pluginName = "facet-csd";
    version = "1.0";
    src = "${pkg-src}/plugin";
    inherit (hyprland) nativeBuildInputs;
    meta.description = "Hyprland plugin handling xdg_toplevel move/resize requests";
  };
  # Makes running GTK 3 apps and Files follow a theme change (gtk/menus-reload.c).
  facet-gtk = stdenv.mkDerivation {
    name = "facet-gtk";
    src = "${pkg-src}/gtk";
    nativeBuildInputs = [ pkg-config ];
    buildInputs = [
      gtk3
      gtk4
    ];
    buildPhase = ''
      for v in 3 4; do
        $CC -shared -fPIC -O2 -Wall menus-reload.c -o libfacet-gtk$v.so \
          $(pkg-config --cflags --libs gmodule-2.0 $([ $v = 3 ] && echo gtk+-3.0 || echo gtk4))
      done
    '';
    installPhase = ''
      install -Dm755 libfacet-gtk3.so -t $out/lib
      install -Dm755 libfacet-gtk4.so -t $out/lib/nautilus/extensions-4
    '';
  };
in
stdenvNoCC.mkDerivation {
  pname = "facet";
  version = "0.1.0";
  src = pkg-src;

  nativeBuildInputs = [
    makeWrapper
    (python3.withPackages (ps: [ ps.pillow ]))
    xcursorgen
  ];

  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/facet $out/share/wayland-sessions
    cp -r shell hypr gtk lib terminator $out/share/facet/
    # The Facet-cursors-* pointer themes, rendered from cursor/make_cursor.py, with
    # the other shapes copied from Adwaita so each theme is self-contained.
    python3 cursor/make_cursor.py $out/share/icons ${adwaita-icon-theme}/share/icons/Adwaita/cursors
    # The system's GTK theme and folder icons in facet's colors; for cyan, as they are.
    python3 gtk/recolor.py ${nordic}/share/themes/Nordic ${nordzy-icon-theme}/share/icons/Nordzy $out/share
    ln -s ${nordic}/share/themes/Nordic $out/share/themes/Facet-cyan
    install -Dm755 bin/facet $out/bin/facet
    # Files finds its extensions in the system profile.
    mkdir -p $out/lib/nautilus/extensions-4
    ln -s ${facet-gtk}/lib/nautilus/extensions-4/* $out/lib/nautilus/extensions-4/
    # Facet-only "Settings" launcher (GNOME Settings run as if under GNOME).
    install -Dm644 apps/facet-settings.desktop $out/share/applications/facet-settings.desktop
    # A system Hyprland (programs.hyprland) takes precedence over the pinned one.
    wrapProgram $out/bin/facet \
      --prefix PATH : ${
        lib.makeBinPath [
          coreutils
          gawk
          glib.bin
          util-linux
          quickshell
          # facet screenshot
          grim
          jq
          libnotify
          slurp
          wl-clipboard
          xdg-user-dirs
        ]
      } \
      --suffix PATH : ${lib.makeBinPath [ hyprland ]} \
      --set FACET_HYPRBARS ${hyprlandPlugins.hyprbars}/lib/libhyprbars.so \
      --set FACET_CSD ${facet-csd}/lib/libfacet-csd.so \
      --set FACET_GTK3_RELOAD ${facet-gtk}/lib/libfacet-gtk3.so \
      --set FACET_PYTHON ${python3}/bin/python3 \
      --set FACET_LOGO ${logo}
    # Exec goes through the current system profile: GDM keeps the session list it
    # read at boot, so a store path here would keep launching the old build.
    cat > $out/share/wayland-sessions/facet.desktop <<EOF
    [Desktop Entry]
    Name=Facet
    Comment=Hyprland with the facet Quickshell desktop
    Exec=/run/current-system/sw/bin/facet session
    Type=Application
    DesktopNames=Hyprland
    EOF
    runHook postInstall
  '';

  passthru.providedSessions = [ "facet" ];

  meta = {
    description = "Dark, geometric Quickshell desktop running on Hyprland.";
    longDescription = ''
      [Repository](https://github.com/goromal/facet)

      ![The Facet desktop](https://raw.githubusercontent.com/goromal/facet/main/docs/screenshot.png)

      Provides the `facet` CLI and a `Facet` login session. Enable it on a machine with
      `machines.features.quickshellDesktop`. Inside the session, run `facet dev` from a
      checkout to iterate on the shell with live reload.
    '';
    autoGenUsageCmd = "--help";
  };
}
