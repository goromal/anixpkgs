{
  pkgs,
  lib,
  config,
  ...
}:
with import ../../../nixos/dependencies.nix;
let
  cfg = config.services.bit_ui;
  bitdCfg = config.services.bitd;
  rcrsyncCfg = config.services.rcrsync_ui;
  exclusive = lib.filter (name: bitdCfg.plugins.${name}.exclusive or false) (
    lib.unique bitdCfg.checks
  );
in
{
  options.services.bit_ui = {
    enable = lib.mkEnableOption "enable the bitd health checks web UI";
    package = lib.mkOption {
      type = lib.types.package;
      description = "The bit_ui package to use";
      default = anixpkgs.bit_ui;
    };
    port = lib.mkOption {
      type = lib.types.port;
      description = "Port to run the server on";
      default = service-ports.bit_ui;
    };
    subdomain = lib.mkOption {
      type = lib.types.str;
      description = "Subdomain path for reverse proxy";
      default = "/bit";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = bitdCfg.enable;
        message = "services.bit_ui requires services.bitd.enable.";
      }
    ];

    machines.base.webServices = [
      {
        name = "Health Checks";
        tag = "Utilities";
        path = "${cfg.subdomain}/";
        description = "See and run this machine's bitd checks";
        icon = "clipboard-check";
        faviconSvg = anixpkgs.pkgData.icons.fa6-solid."clipboard-check".data;
      }
    ];

    systemd.services.bit_ui = {
      description = "bitd health checks Web UI";
      unitConfig = {
        StartLimitIntervalSec = 0;
      };
      environment.BITD_ENDPOINT = "http://127.0.0.1:${builtins.toString bitdCfg.port}";
      serviceConfig = {
        Type = "simple";
        ExecStart = lib.escapeShellArgs (
          [
            "${cfg.package}/bin/bit_ui"
            "--port"
            cfg.port
            "--subdomain"
            cfg.subdomain
            "--bitctl-bin"
            "${bitdCfg.package}/bin/bitctl"
          ]
          ++ lib.optionals rcrsyncCfg.enable [
            "--rcrsync-url"
            "${rcrsyncCfg.subdomain}/"
          ]
          ++ lib.optionals (exclusive != [ ]) ([ "--exclusive" ] ++ exclusive)
        );
        Restart = "always";
        RestartSec = 5;
        User = "andrew";
        Group = "dev";
      };
      wantedBy = [ "multi-user.target" ];
    };

    machines.base.runWebServer = true;
    services.nginx.virtualHosts."${config.networking.hostName}.local" = {
      locations."${cfg.subdomain}/" = {
        proxyPass = "http://127.0.0.1:${builtins.toString cfg.port}${cfg.subdomain}/";
        extraConfig = ''
          proxy_set_header Host $host;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto $scheme;
        '';
      };
    };
  };
}
