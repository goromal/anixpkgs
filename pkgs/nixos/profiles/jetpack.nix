{
  config,
  pkgs,
  lib,
  ...
}:
with (import ../dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
let
  lock = builtins.fromJSON (builtins.readFile ../../../flake.lock);
  jetpackSrc = builtins.fetchTarball {
    url = "https://github.com/anduril/jetpack-nixos/archive/${lock.nodes.jetpack-nixos.locked.rev}.tar.gz";
    sha256 = lock.nodes.jetpack-nixos.locked.narHash;
  };
  jetpackModule = import (jetpackSrc + "/modules/default.nix") (import (jetpackSrc + "/overlay.nix"));
in
{
  imports = [
    jetpackModule
    ../pc-base.nix
  ];

  config = {
    services.bitd.checks = [ "avahi" ];
    # nixpkgs marks NCCL unsupported on pre-Thor Jetsons. PyTorch still carries
    # it as a dependency even though single-GPU services do not use it.
    nixpkgs.config.allowUnsupportedSystem = true;

    # All supported Orin variants use Ampere compute capability 8.7. Avoid
    # compiling large CUDA packages such as PyTorch for unrelated GPU targets.
    nixpkgs.config.cudaCapabilities = [ "8.7" ];
    nixpkgs.overlays = [ emulatedAarch64SdlTestsOverlay ];

    hardware.nvidia-jetpack.enable = true;
    # configureCuda would turn on cudaSupport for the whole system package set.
    # Keep it CPU-only; GPU workloads use machines.cudaNode.pkgs instead.
    hardware.nvidia-jetpack.configureCuda = false;
    hardware.graphics.enable = true;

    machines.base = {
      machineType = "jetson";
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
        }
      ];
    };
    machines.features = {
      desktop.enable = false;
      quickshellDesktop.enable = false;
      development.enable = true;
      recreation.enable = false;
      headsetAudio.enable = false;
      externalDrives.enable = true;
      homeVpn.enable = false;
      agentUi.enable = true;
      upgradeUi.enable = true;
      rcrsyncUi.enable = true;
      healthUi.enable = true;
      nexus.enable = true;
      remoteUnlock = {
        enable = false;
        # jetpack-nixos adds these to the initrd only for L4T >= 38; JetPack 6
        # (R36) needs them explicitly: the Orin NX devkit's Realtek NIC, the
        # Orin AGX devkit's on-SoC Ethernet (nvethernet; its Aquantia PHY
        # driver is built in), and the fan and SoC thermal drivers. Without
        # the fan, sustained work in the initrd (in-place encryption) tripped
        # the thermal power-off.
        kernelModules = [
          "r8168"
          "nvethernet"
          "pwm-tegra"
          "pwm-fan"
          "tegra-bpmp-thermal"
        ];
      };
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
      zPages.enable = false;
      tasks.enable = false;
      videoDownload.enable = true;
      brom.enable = true;
      intake.enable = false;
      mail.enable = false;
      plex.enable = false;
      vikunja.enable = false;
      gameStreaming.enable = false;
      drone.enable = false;
      gpu.enable = true;
      notebooks.enable = true;
      imageGeneration.enable = true;
      aiArt.enable = false;
      localLlm.enable = false;
      folio.enable = false;
      tactical.enable = false;
      agents.frameworks = [
        "claude"
        "codex"
      ];
      orchestrator.extraPackages = [
        anixpkgs.wiki-tools
        anixpkgs.task-tools
        anixpkgs.notion-tools
        anixpkgs.goromail
        anixpkgs.sread
        anixpkgs.gmail-parser
        anixpkgs.providence-tasker
        anixpkgs.daily_tactical_server
        anixpkgs.surveys_report
      ];
    };
    users.users.andrew.hashedPassword = lib.mkForce "$6$Kof8OUytwcMojJXx$vc82QBfFMxCJ96NuEYsrIJ0gJORjgpkeeyO9PzCBgSGqbQePK73sa13oK1FGY1CGd09qbAlsdiXWmO6m9c3K.0";
    environment.systemPackages = [
      anixpkgs.jetson-stats
    ];
  };
}
