{
  config,
  pkgs,
  lib,
  ...
}:
with lib;
with (import ../../nixos/dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
let
  globalCfg = config.machines.base;
  cfg = config.services.folio-backend;

  # Links to passages point at the hub from every machine, so they open anywhere.
  publicHost = if cfg.isHub then "${config.networking.hostName}.local" else cfg.hubHost;
  publicUrl = optionalString (publicHost != "") "https://${publicHost}/folio/";

  agents = config.machines.features.agents.frameworks;
  companion = cfg.agentCompanion && agents != [ ];

  folioCompanion = import ../../nixos/agent-companion.nix { inherit pkgs lib; } {
    name = "folio";
    inherit agents;
    skill = "folio-usage";
    appLabel = "the Folio reading app";
    skillScope = "all mcp__folio__* work";
    terminalPort = service-ports.folio.agentTerminal;
    terminalBasePath = "/folio/agent/terminal";
    authHeader = "X-Folio-Agent-Authenticated";
    backendService = "folio-backend";
    homeDir = globalCfg.homeDir;
  };
in
{
  options.services.folio-backend = {
    enable = mkEnableOption "folio Book Study Companion backend";

    dataDir = mkOption {
      type = types.str;
      default = "/var/lib/folio";
      description = "Directory holding the folio SQLite database.";
    };

    desktop = mkEnableOption "folio Electron desktop shell + Gnome launcher";

    isHub = mkEnableOption "folio hub role (ground-truth DB + lock server)";

    hubHost = mkOption {
      type = types.str;
      default = "";
      description = "For spokes: the hub's mDNS host (e.g. \"ats.local\"), resolved via wormhole.";
    };

    agentCompanion = mkEnableOption "folio agent companion (temp-dir agent terminals)";

    agentSecretsFile = mkOption {
      type = types.str;
      default = "${globalCfg.homeDir}/secrets/flask/folio_agent.json";
      description = "Secrets file for the companion; provisioned as a copy of agent_ui.json.";
    };

    agentSpoolDir = mkOption {
      type = types.str;
      default = "/tmp/folio-agent";
      description = "Base directory holding ephemeral agent session working dirs.";
    };
  };

  config = mkIf cfg.enable {
    systemd.tmpfiles.rules = [
      "d ${cfg.dataDir} 0750 andrew dev -"
      "z ${cfg.dataDir}/folio.db 0640 andrew dev -"
    ];

    assertions = [
      {
        assertion = !companion || config.services.agent_ui.enable;
        message = "folio agentCompanion needs services.agent_ui.enable (shared secrets source).";
      }
    ];

    systemd.services.folio-backend = {
      description = "folio backend (FastAPI)";
      after = [ "network.target" ];
      wantedBy = [ "multi-user.target" ];
      path = lib.optionals companion folioCompanion.servicePath;

      serviceConfig = {
        Type = "simple";
        User = "andrew";
        Group = "dev";
        # Run as root (the "+" prefix) to (re)claim ownership of the data dir and
        # DB before the andrew-owned service opens it. Makes the migration off the
        # old dedicated "folio" user robust: a pre-existing folio.db keeps the old
        # (now-removed) owner, which tmpfiles "z" does not reliably re-chown.
        ExecStartPre = [
          "+${pkgs.coreutils}/bin/chown -R andrew:dev ${cfg.dataDir}"
        ]
        ++ lib.optional companion (
          "+${pkgs.coreutils}/bin/install -o andrew -g dev -m0600 "
          + "${config.services.agent_ui.secretsFile} ${cfg.agentSecretsFile}"
        );
        ExecStart = "${anixpkgs.folio-backend}/bin/folio-backend";
        ExecStartPost = lib.optional companion folioCompanion.restoreSessions;
        WorkingDirectory = cfg.dataDir;
        Restart = "on-failure";
        RestartSec = "5s";
        # Companion tmux sessions run on a `-L folio-agent` server spawned by this
        # unit; kill only the main process on stop so a restart/redeploy leaves
        # those sessions alive ("persist until closed").
        KillMode = "process";
        Environment = [
          "HOME=${globalCfg.homeDir}"
          "FOLIO_DB=${cfg.dataDir}/folio.db"
          "FOLIO_HOST=127.0.0.1"
          "FOLIO_PORT=${toString service-ports.folio.internal}"
          "FOLIO_STATIC_DIR=${anixpkgs.folio-frontend}"
          "FOLIO_MACHINE=${config.networking.hostName}"
          "FOLIO_IS_HUB=${if cfg.isHub then "true" else "false"}"
          "FOLIO_HUB_HOST=${cfg.hubHost}"
          "FOLIO_HUB_PORT=${toString service-ports.folio.public}"
          "FOLIO_PUBLIC_URL=${publicUrl}"
        ]
        ++ lib.optionals companion [
          # Comma-joined, not space: a space in a systemd Environment= value is
          # parsed as a separator between assignments, which silently dropped every
          # agent after the first. folio-backend splits on comma or whitespace.
          "FOLIO_AGENTS=${lib.concatStringsSep "," agents}"
          "FOLIO_AGENT_SECRETS=${cfg.agentSecretsFile}"
          "FOLIO_AGENT_SPOOL=${cfg.agentSpoolDir}"
          "FOLIO_AGENT_TMUX=${pkgs.tmux}/bin/tmux"
          "FOLIO_AGENT_TMUX_CONFIG=${folioCompanion.tmuxConf}"
          "FOLIO_AGENT_SESSION_CMD=${folioCompanion.sessionCommand}"
          "FOLIO_AGENT_SEND_CMD=${folioCompanion.sendCommand}"
          # Lets the backend reverse-proxy /folio/agent/terminal/** to ttyd, so the
          # Electron desktop (which loads the SPA from the backend, bypassing nginx)
          # can reach the terminal instead of a 404 (black panel).
          "FOLIO_AGENT_TERMINAL_ORIGIN=http://127.0.0.1:${toString service-ports.folio.agentTerminal}"
        ];
      };
    };

    # No --check-origin (unlike agent-ui): the backend also proxies this terminal for
    # the Electron desktop, whose Origin is the backend's own port. The WS is already
    # protected by the nginx auth_request gate + the SameSite=strict session cookie
    # (a cross-site WS can't carry the cookie), so the origin check is redundant.
    systemd.services.folio-agent-terminal = lib.mkIf companion folioCompanion.terminalService;

    # ---- web: nginx serves folio at /folio/ on the machine's main site, like every
    # other UI; the backend itself binds localhost only. It used to be opened on its
    # own port, which made iOS home-screen web apps (Nexus) lose their place. ----
    machines.base.runWebServer = true;
    services.nginx.virtualHosts."${config.networking.hostName}.local" = {
      locations."/folio/" = {
        proxyPass = "http://127.0.0.1:${toString service-ports.folio.internal}";
        # The companion's session cookie is HTTPS-only.
        extraConfig = ''
          if ($scheme = http) {
            return 301 https://$host:${toString globalCfg.webServerSecurePort}$request_uri;
          }
          client_max_body_size 512m;
          proxy_set_header Host $host;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto $scheme;
        '';
      };
      # SSE (agent view-follow F + live sync G) must not be buffered.
      locations."= /folio/api/view/stream" = {
        proxyPass = "http://127.0.0.1:${toString service-ports.folio.internal}";
        extraConfig = ''
          proxy_set_header Host $host;
          proxy_buffering off;
          proxy_cache off;
          proxy_read_timeout 3600s;
        '';
      };
      locations."= /folio/agent/auth-check" = lib.mkIf companion {
        proxyPass = "http://127.0.0.1:${toString service-ports.folio.internal}/agent/auth-check";
        extraConfig = ''
          internal;
          proxy_pass_request_body off;
          proxy_set_header Content-Length "";
        '';
      };
      locations."/folio/agent/terminal/" = lib.mkIf companion {
        proxyPass = "http://127.0.0.1:${toString service-ports.folio.agentTerminal}";
        proxyWebsockets = true;
        extraConfig = ''
          auth_request /folio/agent/auth-check;
          proxy_set_header X-Folio-Agent-Authenticated yes;
          proxy_set_header Host $host;
          proxy_read_timeout 86400;
          proxy_send_timeout 86400;
        '';
      };
    };

    # The dedicated port stays for other machines' folios (the hub's lease and DB
    # transfer) and sends old bookmarks to the main site.
    services.nginx.virtualHosts."${config.networking.hostName}.local:${toString service-ports.folio.public}" =
      {
        onlySSL = true;
        sslCertificateKey = "${globalCfg.homeDir}/secrets/vpn/key.pem";
        sslCertificate = "${globalCfg.homeDir}/secrets/vpn/chain.pem";
        # Plain HTTP sent to this SSL-only port (nginx's 497) goes to HTTPS.
        extraConfig = ''
          client_max_body_size 512m;
          error_page 497 =301 https://$host:$server_port$request_uri;
        '';
        listen = [
          {
            addr = "0.0.0.0";
            port = service-ports.folio.public;
            ssl = true;
          }
        ];
        locations."~ ^/(folio/?)?$" = {
          return = "302 https://$host:${toString globalCfg.webServerSecurePort}/folio/";
        };
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString service-ports.folio.internal}";
          extraConfig = ''
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
          '';
        };
      };
    machines.base.webServices = [
      {
        name = "folio";
        tag = "Aspiration";
        path = "/folio/";
        description = "Book Study Companion";
        icon = "book-open";
        faviconSvg = anixpkgs.pkgData.icons.fa6-solid."book-open".data;
      }
    ];

    networking.firewall.allowedTCPPorts = [ service-ports.folio.public ];

    environment.systemPackages = mkIf cfg.desktop [
      (anixpkgs.folio-desktop.override { publicUrl = publicUrl; })
    ];

    services.folio-mcp.enable = mkDefault (!cfg.isHub);
  };
}
