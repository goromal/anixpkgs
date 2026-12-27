{
  pkgs,
  lib,
  config,
  ...
}:
with import ../../../nixos/dependencies.nix;
let
  cfg = config.services.anix-upgrade-ui;
  globalCfg = config.machines.base;
  bitdCfg = config.services.bitd;
in
{
  options.services.anix-upgrade-ui = {
    enable = lib.mkEnableOption "enable anix-upgrade web UI";
    package = lib.mkOption {
      type = lib.types.package;
      description = "The anix-upgrade-ui package to use";
      default = anixpkgs.anix_upgrade_ui;
    };
    anixUpgradeBin = lib.mkOption {
      type = lib.types.str;
      description = "Path to the anix-upgrade binary";
      default = "${anixpkgs.anix-upgrade}/bin/anix-upgrade";
    };
    port = lib.mkOption {
      type = lib.types.port;
      description = "Port to run the server on";
      default = service-ports.anix_upgrade_ui;
    };
    subdomain = lib.mkOption {
      type = lib.types.str;
      description = "Subdomain path for reverse proxy";
      default = "/anix-upgrade";
    };
  };

  config = lib.mkIf cfg.enable {
    # anix-upgrade passes --tarball-ttl 0 for branch builds, but the Nix daemon
    # ignores that flag from untrusted users. Trust the service user so branch
    # upgrades always fetch a fresh tarball rather than using a stale cache.
    nix.settings.trusted-users = [ "andrew" ];

    machines.base.webServices = [
      {
        name = "anix-upgrade";
        tag = "Utilities";
        path = "/anix-upgrade/";
        description = "System upgrade management";
        icon = "arrows-rotate";
        faviconSvg = anixpkgs.pkgData.icons.favicons."arrows-rotate".data;
      }
    ];

    systemd.services.anix-upgrade-ui = {
      description = "anix-upgrade Web UI";
      unitConfig.StartLimitIntervalSec = 0;
      path = with pkgs; [
        git
        gawk
        gnused
        "/run/wrappers"
        "/run/current-system/sw"
      ];
      environment.HOME = globalCfg.homeDir;
      serviceConfig = {
        Type = "simple";
        # bitctl serves Nexus a read-only view of bitd, whose gRPC port stays on loopback.
        # Reboot escalates through atsudo, the same path anix-upgrade itself uses.
        ExecStart = "${cfg.package}/bin/anix-upgrade-ui --port ${builtins.toString cfg.port} --subdomain ${cfg.subdomain} --anix-upgrade-bin ${cfg.anixUpgradeBin}${lib.optionalString bitdCfg.enable " --bitctl-bin ${bitdCfg.package}/bin/bitctl"}${lib.optionalString config.services.bit_ui.enable " --health-page ${config.services.bit_ui.subdomain}/"} --reboot-cmd \"/run/current-system/sw/bin/atsudo /run/current-system/sw/bin/systemctl reboot\"";
        # nixos-rebuild may restart this UI while its upgrade child is still
        # finishing. Leave that child running so the replacement UI can keep
        # following its persisted PID and log.
        KillMode = "process";
        # A memory-heavy compiler child may be selected by the kernel OOM
        # killer. Let the runner observe the failed command instead of having
        # systemd stop the entire UI cgroup and lose its exit status.
        OOMPolicy = "continue";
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
        proxyWebsockets = true;
        extraConfig = ''
          proxy_set_header Host $host;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto $scheme;
          proxy_read_timeout 3600;
          proxy_send_timeout 3600;
        '';
      };
    };
  };
}
