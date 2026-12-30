{
  config,
  pkgs,
  lib,
  ...
}:
with (import ../dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
let
  cfg = config.machines.base;
  features = config.machines.features;
  inherit (import ../runtime.nix { inherit config pkgs lib; }) machine-rcrsync machine-authm;
in
{
  config = {
    services.authui = {
      enable = features.auth.enable;
      initScript =
        (pkgs.writeShellScriptBin "atsauthui-start" ''
          ${lib.optionalString features.orchestrator.enable "${pkgs.systemd}/bin/systemctl stop orchestratord"}
        '')
        + "/bin/atsauthui-start";
      resetScript =
        (pkgs.writeShellScriptBin "atsauthui-finish" ''
          ${machine-rcrsync}/bin/rcrsync override secrets
          ${lib.optionalString features.orchestrator.enable "${pkgs.systemd}/bin/systemctl start orchestratord"}
        '')
        + "/bin/atsauthui-finish";
    };

    services.budget_ui = {
      enable = features.budget.enable;
      pathPkgs = [
        pkgs.bash
        pkgs.coreutils
        pkgs.util-linux
        pkgs.rclone
        machine-rcrsync
        machine-authm
        anixpkgs.budget_report
        anixpkgs.fixfname
      ];
      # Same gating as folio's companion: it reuses Agent UI's secrets file.
      agentCompanion =
        features.budget.enable && features.agentUi.enable && features.agents.frameworks != [ ];
    };

    services.assistant_ui = {
      enable = features.assistant.enable;
    };

    services.orchestrator_ui = {
      enable = features.orchestrator.enable;
    };

    services.anix-upgrade-ui = {
      enable = features.upgradeUi.enable;
    };

    services.rcrsync_ui = {
      enable = features.rcrsyncUi.enable;
      rcrsync = machine-rcrsync;
    };

    services.bit_ui.enable = features.healthUi.enable;

    services.nexus-ui = {
      advertise = features.nexus.enable;
      enable = features.nexus.enable && features.nexus.role == "hub";
      inherit (features.nexus) hubHost;
    };

    services.agent_ui.enable = features.agentUi.enable;

    services.rankserver = {
      enable = features.fileServers.enable;
      package = anixpkgs.rankserver;
      rootDir = "${cfg.homeDir}/fileservers";
    };

    services.stampserver = {
      enable = features.fileServers.enable;
      package = anixpkgs.stampserver;
      rootDir = "${cfg.homeDir}/fileservers";
    };

    services.la-quiz-web = {
      enable = features.languageQuiz.enable;
      dataDir = "${cfg.homeDir}/data/la-quiz-web";
    };

    services.navidrome-ats = {
      enable = features.music.enable;
      dataDir = "${cfg.homeDir}/data/navidrome";
    };

    services.tester = {
      enable = features.tester.enable;
      dataDir = "${cfg.homeDir}/data/tester";
    };

    services.disciple = {
      enable = features.disciple.enable;
    };

    services.z-pages.enable = features.zPages.enable;

    services.tasks_ui = {
      enable = features.tasks.enable;
      rcrsync = machine-rcrsync;
    };

    services.vdlserver = {
      enable = features.videoDownload.enable;
    };

    services.brom = {
      enable = features.brom.enable;
    };

    services.intake_ui = {
      enable = features.intake.enable;
    };

    services.mail_ui = {
      enable = features.mail.enable;
      rcrsync = machine-rcrsync;
    };

    # Metrics
    services.metricsNode.enable = features.metrics.enable;
    services.metricsNode.openFirewall = features.metrics.enable;
    services.metricsNode.usage = {
      isHub = features.metrics.role == "hub";
      inherit (features.metrics) hubHost;
      # Tactical keeps the durable record of every host's usage and charts it.
      archiveUrl = lib.mkIf (
        features.metrics.role == "hub" && features.tactical.enable
      ) "http://127.0.0.1:${toString service-ports.tactical.web}/tactical/api/usage/ingest";
    };

    # External drives
    machines.externalDrives.enable = features.externalDrives.enable;

    # Notes Wiki
    services.notes-wiki.enable = features.notesWiki.enable;

    # Daily Tactical
    services.tacticald = lib.mkIf features.tactical.enable {
      enable = true;
      user = "andrew";
      group = "dev";
      tacticalPkg = anixpkgs.daily_tactical_server;
      statsdPort = lib.mkIf features.metrics.enable service-ports.statsd;
    };

    # Media
    services.plexNode.enable = features.plex.enable;

    # Mail
    services.mailNode.enable = features.mail.enable;

    # Vikunja Task Management
    services.vikunja-ats = lib.mkIf features.vikunja.enable {
      enable = true;
      domain = "${config.networking.hostName}.local";
    };

    # Backed-up app state (see ../app-state.nix): restored before the units
    # start on a fresh machine and uploaded nightly by <name>-backup jobs.
    machines.appState = {
      tacticald = lib.mkIf features.tactical.enable {
        liveDir = config.services.tacticald.rootDirSource;
        units = [ "tacticald.service" ];
        sqlite = [ "data.db" ];
      };
      vikunja = lib.mkIf features.vikunja.enable {
        liveDir = config.services.vikunja-ats.dataDir;
        owner = "vikunja";
        group = "vikunja";
        units = [ "vikunja.service" ];
        sqlite = [ "vikunja.db" ];
        include = [
          "vikunja.db"
          "files"
        ];
      };
      navidrome = lib.mkIf features.music.enable {
        liveDir = config.services.navidrome-ats.dataDir;
        units = [ "navidrome-ats.service" ];
        sqlite = [ "navidrome.db" ];
      };
      la-quiz-web = lib.mkIf features.languageQuiz.enable {
        liveDir = config.services.la-quiz-web.dataDir;
        units = [ "la-quiz-web.service" ];
        sqlite = [ (baseNameOf config.services.la-quiz-web.dbPath) ];
      };
      tester = lib.mkIf features.tester.enable {
        liveDir = config.services.tester.dataDir;
        units = [ "tester.service" ];
        sqlite = [ (baseNameOf config.services.tester.dbPath) ];
      };
      disciple = lib.mkIf features.disciple.enable {
        liveDir = config.services.disciple.dataDir;
        units = [ "disciple.service" ];
        sqlite = [ (baseNameOf config.services.disciple.dbPath) ];
      };
      # Written by the ats-gmail-rules job; mirror so pruned mail leaves the cloud.
      gmail = lib.mkIf features.mail.enable { mode = "mirror"; };
      goromail = lib.mkIf features.mail.enable {
        liveDir = config.services.mailNode.logDir;
        units = [
          "ats-mailman.service"
          "ats-triaging.service"
        ];
      };
      authui = lib.mkIf features.auth.enable {
        liveDir = config.services.authui.rootDir;
        units = [ "authui.service" ];
      };
      wiki = lib.mkIf features.notesWiki.enable {
        cloudDir = "wiki";
        subdir = "";
        units = [ "phpfpm-notes-wiki.service" ];
      };
      # Spokes keep their own copy beside the hub's: data/folio/<host>.
      folio = lib.mkIf features.folio.enable {
        subdir = if features.folio.role == "hub" then "folio" else "folio/${config.networking.hostName}";
        liveDir = config.services.folio-backend.dataDir;
        units = [ "folio-backend.service" ];
        sqlite = [ "folio.db" ];
        include = [ "folio.db" ];
      };
    };

    machines.cudaNode.enable = features.gpu.enable;
    services.launchpad.enable = features.notebooks.enable;
    services.comfyui.enable = features.imageGeneration.enable;
    machines.localLlm.enable = features.localLlm.enable;
    services.aiart = {
      enable = features.aiArt.enable;
      agents = features.agents.frameworks;
    };
    services.homeVpnNode.enable = features.homeVpn.enable;
    services.folio-backend = {
      enable = features.folio.enable;
      isHub = features.folio.role == "hub";
      desktop = features.folio.desktop;
      hubHost = if features.folio.role == "hub" then "" else features.folio.hubHost;
      # The companion reuses Agent UI's secrets file, so it can only run where
      # Agent UI does. Gate on agentUi too (not just folio + frameworks) so
      # enabling folio without Agent UI cleanly leaves the companion off instead
      # of tripping the module's hard assertion.
      agentCompanion =
        features.folio.enable && features.agentUi.enable && features.agents.frameworks != [ ];
    };
  };
}
