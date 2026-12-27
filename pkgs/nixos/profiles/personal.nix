{
  config,
  pkgs,
  lib,
  ...
}:
{
  imports = [ ../pc-base.nix ];

  config = {
    services.bitd.checks = [ "avahi" ];
    machines.base = {
      machineType = "x86_linux";
      cloudDirs = [
        {
          name = "configs";
          cloudname = "dropbox:configs";
          dirname = "configs";
        }
        {
          name = "secrets";
          cloudname = "dropbox:secrets";
          dirname = "secrets";
        }
        {
          name = "data";
          cloudname = "box:data";
          dirname = "data";
          # Mostly local-only; list the parts to compare in syncCheckSubdirs.
          syncCheck = false;
        }
        {
          name = "documents";
          cloudname = "drive:Documents";
          dirname = "Documents";
        }
        {
          name = "games";
          cloudname = "dropbox:games";
          dirname = "games";
        }
        {
          name = "games2";
          cloudname = "drive:MoreGames";
          dirname = "more-games";
        }
      ];
    };
    machines.features = {
      desktop.enable = true;
      quickshellDesktop.enable = true;
      development.enable = true;
      recreation.enable = true;
      headsetAudio.enable = true;
      externalDrives.enable = true;
      homeVpn.enable = true;
      agentUi.enable = true;
      upgradeUi.enable = true;
      rcrsyncUi.enable = true;
      nexus.enable = true;
      fileServers.enable = true;
      metrics.enable = true;
      notesWiki.enable = false;
      orchestrator.enable = true;
      auth.enable = false;
      budget.enable = false;
      assistant.enable = false;
      languageQuiz.enable = false;
      music.enable = false;
      tester.enable = false;
      disciple.enable = false;
      tasks.enable = false;
      videoDownload.enable = false;
      brom.enable = false;
      intake.enable = false;
      mail.enable = false;
      plex.enable = false;
      vikunja.enable = false;
      gameStreaming.enable = true;
      drone.enable = true;
      gpu.enable = false;
      notebooks.enable = false;
      imageGeneration.enable = false;
      aiArt.enable = false;
      localLlm.enable = false;
      folio.enable = true;
      tactical.enable = false;
      agents.frameworks = [
        "claude"
        "codex"
      ];
      orchestrator.jobs = [ ];
      orchestrator.extraPackages = [ ];
    };
    # Budget spreadsheets edited on this machine; folio's state comes from its feature.
    machines.appState.budgets.schedule = {
      OnBootSec = "5m";
      OnUnitActiveSec = "60m";
    };
    services.logind.settings.Login.HandleLidSwitch = "ignore";
  };
}
