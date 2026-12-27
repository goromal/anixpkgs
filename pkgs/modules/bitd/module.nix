{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.bitd;
  anixPkgs = if pkgs ? bit-rs then pkgs else pkgs.extend (import ../../../overlay.nix);
  ports = import ../../nixos/service-ports.nix;
  # Cozy checks restart ComfyUI after their job so it frees the RAM its loaded
  # models hold. --no-block keeps the stop/start out of the check's deadline;
  # authorization (the comfyui module's polkit rule) is still checked up front.
  comfyuiRestart = [
    "${pkgs.systemd}/bin/systemctl"
    "--no-block"
    "restart"
    "comfyui.service"
  ];
  json = pkgs.formats.json { };
  cozyVideoOutput = "${
    config.services.comfyui.cozy.outputDir or "/data/andrew/comfyui/output"
  }/video";
  known = builtins.attrNames cfg.plugins;
  selected = lib.unique cfg.checks;
  valid = builtins.filter (name: builtins.hasAttr name cfg.plugins) selected;
  configuration = json.generate "bitd.json" (
    {
      listen = "127.0.0.1:${toString cfg.port}";
      checks = map (
        name:
        let
          plugin = cfg.plugins.${name};
        in
        {
          inherit name;
          inherit (plugin) kind command;
          timeout_ms = plugin.timeoutMs;
          config = plugin.settings;
        }
        // lib.optionalAttrs (plugin.kind == "health") { rate_hz = plugin.rateHz; }
        // lib.optionalAttrs plugin.exclusive { exclusive = true; }
        // lib.optionalAttrs (plugin.failAfter > 1) { fail_after = plugin.failAfter; }
      ) valid;
    }
    // lib.optionalAttrs (cfg.statsdPort != null) {
      statsd = "127.0.0.1:${toString cfg.statsdPort}";
    }
  );
in
{
  options.services.bitd = {
    enable = lib.mkEnableOption "machine built-in tests";
    package = lib.mkOption {
      type = lib.types.package;
      default = anixPkgs.bit-rs;
      description = "Package containing bitd, bitctl, and initial plugin outputs.";
    };
    port = lib.mkOption {
      type = lib.types.port;
      default = ports.bitd;
    };
    statsdPort = lib.mkOption {
      type = lib.types.nullOr lib.types.port;
      default = null;
      description = "Local statsd port that receives each health check's state as the gauge bitd_check_state.";
    };
    user = lib.mkOption {
      type = lib.types.str;
      default = "andrew";
      description = "User that bitd and its plugins run as.";
    };
    group = lib.mkOption {
      type = lib.types.str;
      default = "dev";
    };
    checks = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Plugin names to install and run. Lists contributed by modules are merged and deduplicated.";
    };
    plugins = lib.mkOption {
      default = { };
      description = "Runtime plugin definitions and per-machine configuration.";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            kind = lib.mkOption {
              type = lib.types.enum [
                "health"
                "regression"
              ];
            };
            command = lib.mkOption {
              type = lib.types.str;
              description = "Absolute executable implementing the BIT stdin JSON / exit status interface.";
            };
            rateHz = lib.mkOption {
              type = lib.types.nullOr lib.types.float;
              default = null;
            };
            timeoutMs = lib.mkOption {
              type = lib.types.ints.positive;
              default = 4000;
            };
            exclusive = lib.mkOption {
              type = lib.types.bool;
              default = false;
              description = "Regression only: never run alongside another regression check (e.g. it needs the GPU to itself).";
            };
            failAfter = lib.mkOption {
              type = lib.types.ints.positive;
              default = 1;
              description = "Health only: consecutive scheduled misses before the check reports failure; until then it keeps its last result.";
            };
            settings = lib.mkOption {
              type = lib.types.attrsOf json.type;
              default = { };
            };
            writablePaths = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
              description = ''
                Paths this plugin must write despite the unit's
                ProtectSystem=strict / ProtectHome=read-only. Added to bitd's
                ReadWritePaths only while the plugin is selected; a missing
                path is skipped rather than failing the unit.
              '';
            };
          };
        }
      );
    };
  };
  config = lib.mkIf cfg.enable {
    # Every machine with bitd watches for failed or crash-looping system units.
    services.bitd.checks = [ "systemd_units" ];
    services.bitd.plugins = {
      internet = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.internet}/bin/bit-check-internet";
        rateHz = lib.mkDefault 0.2;
        timeoutMs = lib.mkDefault 4500;
      };
      avahi = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.avahi}/bin/bit-check-avahi";
        rateHz = lib.mkDefault 0.2;
        # Room for two bounded resolve attempts; a single slow sample (e.g.
        # behind a Nexus discovery browse) is not a failure.
        timeoutMs = lib.mkDefault 4500;
        failAfter = lib.mkDefault 2;
        settings.hostname = lib.mkDefault "${config.networking.hostName}.local";
      };
      # Units that merge Nix-managed settings into each agent's config file.
      claude_settings = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.user_units}/bin/bit-check-user-units";
        rateHz = lib.mkDefault (1.0 / 60.0);
        settings.units = lib.mkDefault [ "claude-settings-update.service" ];
      };
      codex_settings = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.user_units}/bin/bit-check-user-units";
        rateHz = lib.mkDefault (1.0 / 60.0);
        settings.units = lib.mkDefault [ "codex-settings-update.service" ];
      };
      systemd_units = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.systemd_units}/bin/bit-check-systemd-units";
        rateHz = lib.mkDefault (1.0 / 30.0);
        settings = {
          max_restarts = lib.mkDefault 3;
          window_seconds = lib.mkDefault 600;
          # Unit names expected to fail or restart often on this machine.
          ignore = lib.mkDefault [ ];
        };
      };
      memory = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.memory}/bin/bit-check-memory";
        rateHz = lib.mkDefault (1.0 / 60.0);
        settings = {
          # Warn above earlyoom's ~10% kill line, while there is still time to act.
          min_headroom_percent = lib.mkDefault 15;
          max_full_pressure_percent = lib.mkDefault 10;
        };
      };
      backup_freshness = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.backup_freshness}/bin/bit-check-backup-freshness";
        rateHz = lib.mkDefault (1.0 / 600.0);
        settings = {
          history_file = lib.mkDefault "${config.machines.base.homeDir}/.local/state/rcrsync/history.jsonl";
          max_age_hours = lib.mkDefault 36;
          targets = lib.mkDefault [ ];
        };
      };
      restore_drill = {
        kind = "regression";
        command = lib.mkDefault "${cfg.package.restore_drill}/bin/bit-check-restore-drill";
        # Downloads every database backup machines.appState lists.
        timeoutMs = lib.mkDefault 1800000;
        settings = {
          sqlite3 = lib.mkDefault "${pkgs.sqlite}/bin/sqlite3";
          targets = lib.mkDefault [ ];
        };
        # rclone may refresh a single-use OAuth token mid-drill; failing to
        # save it would break every later transfer.
        writablePaths = [
          "${config.machines.base.homeDir}/.config/rclone"
          "${config.machines.base.homeDir}/.cache/rclone"
        ];
      };
      cloud_quota = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.cloud_quota}/bin/bit-check-cloud-quota";
        rateHz = lib.mkDefault (1.0 / 600.0);
        settings = {
          files = lib.mkDefault [ ];
          max_used_percent = lib.mkDefault 90;
          max_age_hours = lib.mkDefault 72;
        };
      };
      agent_sessions = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.agent_sessions}/bin/bit-check-agent-sessions";
        rateHz = lib.mkDefault (1.0 / 60.0);
        settings = {
          # tmux sockets of Agent UI and the agent-companion apps.
          sockets = lib.mkDefault [
            "agent-ui"
            "folio-agent"
            "budget-agent"
            "assistant-agent"
          ];
          max_memory_percent = lib.mkDefault 40;
        };
      };
      ssh_known_hosts = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.ssh_known_hosts}/bin/bit-check-ssh-known-hosts";
        rateHz = lib.mkDefault (1.0 / 300.0);
        settings = {
          hosts = lib.mkDefault [ "github.com" ];
          files = lib.mkDefault [
            "${config.machines.base.homeDir}/.ssh/known_hosts"
            "/etc/ssh/ssh_known_hosts"
          ];
          seeds = lib.mkDefault [ "${config.machines.base.homeDir}/data/.ssh/known_hosts" ];
          ssh_keygen = lib.mkDefault "${pkgs.openssh}/bin/ssh-keygen";
        };
      };
      nvidia_power = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.nvidia_power}/bin/bit-check-nvidia-power";
        # Every 5 minutes: each query wakes a runtime-suspended laptop dGPU.
        rateHz = lib.mkDefault (1.0 / 300.0);
        timeoutMs = lib.mkDefault 15000;
        settings.nvidia_smi = lib.mkDefault "${config.hardware.nvidia.package.bin}/bin/nvidia-smi";
      };
      cozy_imgedit2 = {
        kind = "regression";
        exclusive = lib.mkDefault true;
        command = lib.mkDefault "${cfg.package.cozy_imgedit2}/bin/bit-check-cozy-imgedit2";
        # Flux.2 dev streams ~66 GB through a 4 GB laptop GPU: 28 steps take
        # ~12.5 min cool but >15 min once the GPU is warm and throttling
        # (27 -> 32.5 s/step across back-to-back runs), so 15 min was too tight.
        timeoutMs = lib.mkDefault 1200000;
        settings = {
          url = lib.mkDefault "http://127.0.0.1:${toString ports.cozy}/cozy";
          token_file = lib.mkDefault "${config.machines.base.homeDir}/secrets/flask/cozy-api-token";
          png_command = lib.mkDefault "${anixPkgs.png}/bin/png";
          # Reserve time for upload, HTTP deadlines, and cancelling the job.
          max_seconds = lib.mkDefault 1170;
          restart_command = lib.mkDefault comfyuiRestart;
        };
      };
      cozy_imggen_quantized = {
        kind = "regression";
        exclusive = lib.mkDefault true;
        command = lib.mkDefault "${cfg.package.cozy_imggen_quantized}/bin/bit-check-cozy-imggen-quantized";
        # 120 s job budget plus HTTP deadlines and cancelling the job.
        timeoutMs = lib.mkDefault 150000;
        settings = {
          url = lib.mkDefault "http://127.0.0.1:${toString ports.cozy}/cozy";
          token_file = lib.mkDefault "${config.machines.base.homeDir}/secrets/flask/cozy-api-token";
          # Every run starts a freshly restarted ComfyUI: ~40 s with the model
          # weights in page cache, ~65 s when they must be re-read from disk
          # (e.g. right after a deploy). A power-capped GPU is ~10x slower.
          max_seconds = lib.mkDefault 120;
          width = lib.mkDefault 500;
          height = lib.mkDefault 500;
          restart_command = lib.mkDefault comfyuiRestart;
        };
      };
      cozy_video = {
        kind = "regression";
        exclusive = lib.mkDefault true;
        command = lib.mkDefault "${cfg.package.cozy_video}/bin/bit-check-cozy-video";
        timeoutMs = lib.mkDefault 420000;
        settings = {
          url = lib.mkDefault "http://127.0.0.1:${toString ports.cozy}/cozy";
          token_file = lib.mkDefault "${config.machines.base.homeDir}/secrets/flask/cozy-api-token";
          video = lib.mkDefault "${anixPkgs.pkgData.media.bitd.cozy-video-dolphins.data}";
          expect_file = lib.mkDefault "${anixPkgs.pkgData.media.bitd.cozy-video-dolphins-expect.data}";
          ffprobe_command = lib.mkDefault "${pkgs.ffmpeg}/bin/ffprobe";
          output_dir = lib.mkDefault (builtins.dirOf cozyVideoOutput);
          max_seconds = lib.mkDefault 390;
        };
        writablePaths = lib.mkDefault [ cozyVideoOutput ];
      };
      ardupilot = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.ardupilot}/bin/bit-check-ardupilot";
        rateHz = lib.mkDefault 0.2;
        timeoutMs = lib.mkDefault 4500;
        settings = {
          # SITL's second serial port: the first belongs to the autopilot
          # gateway, which serves ground stations over UDP only.
          address = lib.mkDefault "127.0.0.1:${toString (ports.mavlink.ap-sitl-tcp + 2)}";
          max_seconds = lib.mkDefault 3;
        };
      };
      # Needs settings.ros2 (the machine's ros2 CLI) and settings.topics.
      ros2_topics = {
        kind = "health";
        command = lib.mkDefault "${cfg.package.ros2_topics}/bin/bit-check-ros2-topics";
        # Each run starts the Python ros2 CLI once per topic.
        rateHz = lib.mkDefault (1.0 / 15.0);
        timeoutMs = lib.mkDefault 12000;
        settings.max_seconds = lib.mkDefault 8;
      };
    };
    assertions = [
      {
        assertion = builtins.all (name: lib.elem name known) selected;
        message = "Unknown services.bitd.checks: ${
          lib.concatStringsSep ", " (builtins.filter (name: !(lib.elem name known)) selected)
        }";
      }
      {
        assertion = builtins.all (
          name:
          let
            p = cfg.plugins.${name};
          in
          p.timeoutMs <= 86400000
          && (
            if p.kind == "health" then
              p.rateHz != null && p.rateHz >= 0.00001 && p.rateHz <= 100.0
            else
              p.rateHz == null
          )
        ) valid;
        message = "bitd health plugins need a positive rateHz <= 100; regression plugins must omit rateHz; timeoutMs must be <= 86400000.";
      }
      {
        assertion = builtins.all (
          name: cfg.plugins.${name}.exclusive -> cfg.plugins.${name}.kind == "regression"
        ) valid;
        message = "Only bitd regression plugins can be exclusive.";
      }
      {
        assertion = builtins.all (
          name: cfg.plugins.${name}.failAfter > 1 -> cfg.plugins.${name}.kind == "health"
        ) valid;
        message = "Only bitd health plugins can set failAfter above 1.";
      }
    ];
    environment.systemPackages = [ cfg.package ];
    environment.shellAliases.b = "bitctl";
    environment.etc."bitd.json".source = configuration;
    environment.sessionVariables.BITD_ENDPOINT = "http://127.0.0.1:${toString cfg.port}";
    systemd.services.bitd = {
      description = "Machine health and regression checks";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = [
        pkgs.systemd
        pkgs.avahi
      ];
      serviceConfig = {
        ExecStartPre = "${cfg.package}/bin/bitd --config ${configuration} --check-config";
        ExecStart = "${cfg.package}/bin/bitd --config ${configuration}";
        User = cfg.user;
        Group = cfg.group;
        Restart = "on-failure";
        RestartSec = 5;
        TimeoutStopSec = 10;
        KillMode = "control-group";
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = "read-only";
        ReadWritePaths = map (path: "-${path}") (
          lib.unique (lib.concatMap (name: cfg.plugins.${name}.writablePaths) valid)
        );
        PrivateTmp = true;
        StandardOutput = "journal";
        StandardError = "journal";
      };
    };
  };
}
