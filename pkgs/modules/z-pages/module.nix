{
  pkgs,
  config,
  lib,
  ...
}:
with (import ../../nixos/dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
let
  cfg = config.services.z-pages;
  # The page list only changes when anixdata does, so it is built with the system
  # and served as static files; there is no daemon.
  site = pkgs.runCommand "z-pages-site" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    mkdir $out
    python3 ${./build_site.py} ${cfg.pagesDir} ${./index.html} $out
  '';
  staticLocation = dir: {
    alias = "${dir}/";
    index = "index.html";
    extraConfig = ''
      charset utf-8;
      add_header Cache-Control "no-cache";
    '';
  };
in
{
  options.services.z-pages = {
    enable = lib.mkEnableOption "searchable list of the HTML pages kept in anixdata";
    pagesDir = lib.mkOption {
      type = lib.types.path;
      description = "Directory of pages: <name>.html files and <name>/index.html directories";
      default = anixpkgs.pkgData.z-pages.data;
    };
  };

  config = lib.mkIf cfg.enable {
    machines.base.runWebServer = true;

    machines.base.webServices = [
      {
        name = "Z-Pages";
        tag = "Aspiration";
        path = "/z-pages/";
        unthemedPaths = [ "/z-pages/view/" ];
        description = "Searchable collection of assorted pages";
        icon = "file-lines";
        faviconSvg = anixpkgs.pkgData.icons.favicons.file-lines.data;
      }
    ];

    services.nginx.virtualHosts."${config.networking.hostName}.local".locations = {
      "= /z-pages".return = "301 /z-pages/";
      "/z-pages/" = staticLocation site;
      "/z-pages/view/" = staticLocation "${site}/view";
    };
  };
}
