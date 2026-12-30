{
  pkgs,
  config,
  lib,
  ...
}:
with import ../../../nixos/dependencies.nix;
let
  cfg = config.services.stampserver;
in
{
  options.services.stampserver = {
    enable = lib.mkEnableOption "enable stamp server";
    package = lib.mkOption {
      type = lib.types.package;
      description = "The stamp server package to use";
      default = pkgs.stampserver;
    };
    rootDir = lib.mkOption {
      type = lib.types.str;
      description = "Home directory (will be cwd of the server)";
      default = "/data/andrew";
    };
    secretsFile = lib.mkOption {
      type = lib.types.str;
      description = "Path to JSON file with username, secret_key and password_hash";
      default = "/data/andrew/secrets/flask/stampserver.json";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules = [
      "d ${cfg.rootDir}                   - andrew dev"
      "d ${cfg.rootDir}/defaultStampables - andrew dev"
    ];

    machines.base.webServices = [
      {
        name = "Files";
        tag = "Content";
        path = "/stamp/";
        description = "Manage filesystem";
        icon = "folder";
        faviconSvg = anixpkgs.pkgData.icons.favicons.folder.data;
      }
    ];

    systemd.services.stampserver-setup = {
      description = "Reset stampables symlink to defaultStampables";
      wantedBy = [ "multi-user.target" ];
      before = [ "stampserver.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.coreutils}/bin/ln -sfn ${cfg.rootDir}/defaultStampables ${cfg.rootDir}/stampables";
      };
    };

    systemd.services.stampserver = {
      enable = true;
      description = "Stamp server";
      unitConfig = {
        StartLimitIntervalSec = 0;
      };
      serviceConfig = {
        Type = "simple";
        ExecStart = "${cfg.package}/bin/stampserver --port ${builtins.toString service-ports.stampserver} --data-dir ${cfg.rootDir}/stampables --subdomain /stamp --secrets-file ${cfg.secretsFile}";
        ReadWritePaths = [ "/" ];
        WorkingDirectory = cfg.rootDir;
        Restart = "always";
        RestartSec = 5;
        User = "andrew";
        Group = "dev";
      };
      wantedBy = [ "multi-user.target" ];
    };

    machines.base.runWebServer = true;
    services.nginx.virtualHosts."${config.networking.hostName}.local" = {
      locations."/stamp/" = {
        proxyPass = "http://127.0.0.1:${builtins.toString service-ports.stampserver}/stamp/";
        proxyWebsockets = true;
        extraConfig = ''
          # Request URLs carry media file names; keep them out of the log.
          access_log off;
          proxy_set_header Host $host;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto $scheme;
          proxy_read_timeout 600;
          proxy_send_timeout 600;
          # Media uploads (videos, HEIC photos) routinely exceed nginx's 10 MB
          # default body limit; raise it so /api/upload isn't rejected with 413.
          client_max_body_size 512m;
        '';
      };
    };
  };
}
