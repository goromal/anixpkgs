{
  config,
  pkgs,
  lib,
  ...
}:
with (import ./dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
let
  cfg = config.drone.logs;
  base = config.drone.base;
  inherit (lib) mkOption types;
  sourcesJson = pkgs.writeText "drone-logs-sources.json" (
    builtins.toJSON {
      sessions_dir = cfg.sessionsDir;
      inherit (cfg) sources configs;
    }
  );
  bagDir = "${cfg.root}/rosbag";
  recorder = pkgs.writeShellScript "rosbag-recorder" ''
    set -eu
    mkdir -p ${bagDir}
    # Retention: delete the oldest recordings beyond the budget.
    while [ "$(${pkgs.coreutils}/bin/du -sb ${bagDir} | cut -f1)" -gt ${toString cfg.rosbag.keepBytes} ]; do
      oldest=$(ls -1 ${bagDir} | sort | head -n1)
      [ -n "$oldest" ] || break
      echo "rosbag retention: deleting ${bagDir}/$oldest"
      rm -rf "${bagDir}/$oldest"
    done
    exec ${cfg.rosbag.rosEnv}/bin/ros2 bag record -a \
      -s mcap --storage-preset-profile zstd_fast \
      -d ${toString cfg.rosbag.splitSeconds} \
      ${
        lib.optionalString (
          cfg.rosbag.excludeTopics != [ ]
        ) "--exclude-topics ${lib.escapeShellArgs cfg.rosbag.excludeTopics}"
      } \
      ${
        lib.optionalString (
          cfg.rosbag.excludeRegex != null
        ) "--exclude-regex ${lib.escapeShellArg cfg.rosbag.excludeRegex}"
      } \
      -o ${bagDir}/$(date -u +%Y%m%dT%H%M%SZ)
  '';
in
{
  options.drone.logs = {
    root = mkOption {
      type = types.str;
      default = "${base.homeRoot}/${base.homeUser}/logs";
      description = "Root directory for every service's logs on the drone.";
    };
    sessionsDir = mkOption {
      type = types.str;
      default = "${cfg.root}/sessions";
      description = "Flight-session records (written by the autopilot gateway).";
    };
    sources = mkOption {
      type = types.attrsOf types.str;
      default = { };
      description = ''
        Log directories by name. A session pull copies each source's files
        written during the session into `<session>/<name>/`. Services register
        here; new services add one line.
      '';
    };
    configs = mkOption {
      type = types.attrsOf types.str;
      default = { };
      description = "Configuration files captured in every session manifest, by name.";
    };
    rosbag = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = "Record every ROS 2 topic (minus the exclusions) to MCAP under `<root>/rosbag`.";
      };
      excludeTopics = mkOption {
        type = types.listOf types.str;
        default = [ ];
        description = "Topics not recorded (exact names).";
      };
      excludeRegex = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Topics and services not recorded (regular expression).";
      };
      splitSeconds = mkOption {
        type = types.int;
        default = 600;
        description = "Start a new bag file after this many seconds.";
      };
      keepBytes = mkOption {
        type = types.int;
        default = 20 * 1024 * 1024 * 1024;
        description = "Recordings kept; the oldest are deleted at recorder start beyond this.";
      };
      rosEnv = mkOption {
        type = types.package;
        description = "ROS 2 environment with rosbag2, MCAP storage and every recorded message type.";
      };
    };
  };

  config = {
    environment.etc."drone-logs/sources.json".source = sourcesJson;
    environment.systemPackages = [ anixpkgs.drone-logs ];
    systemd.tmpfiles.rules = [
      "d ${cfg.root} 0755 ${base.homeUser} dev -"
      "d ${cfg.sessionsDir} 0755 ${base.homeUser} dev -"
    ];
    drone.logs.sources = lib.mkIf cfg.rosbag.enable { rosbag = bagDir; };

    systemd.services.rosbag-recorder = lib.mkIf cfg.rosbag.enable {
      description = "ROS 2 bag recorder (all topics, minus exclusions)";
      environment = {
        # Same transport as the autopilot gateway: UDP only, so data from
        # participants of other users is received.
        FASTRTPS_DEFAULT_PROFILES_FILE = "${import ./ros/fastdds-udp-only.nix { inherit pkgs; }}";
      };
      serviceConfig = {
        Type = "simple";
        ExecStart = "${recorder}";
        # SIGINT lets rosbag2 close the MCAP file cleanly.
        KillSignal = "SIGINT";
        TimeoutStopSec = 15;
        Restart = "always";
        RestartSec = 2;
        User = base.homeUser;
        Group = "dev";
      };
      wantedBy = [ "multi-user.target" ];
    };
  };
}
