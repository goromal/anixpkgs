{
  pkgs,
  config,
  lib,
  ...
}:
let
  cfg = config.services.autopilot-gateway;
  configFile = (pkgs.formats.toml { }).generate "autopilot-gateway.toml" (
    {
      log_dir = "${cfg.stateDir}/dataflash";
      link_log_dir = "${cfg.stateDir}/tlog";
      copper_log_dir = "${cfg.stateDir}/copper";
    }
    // cfg.settings
  );
  # Disable the FastDDS shared-memory transport for the gateway's ROS 2
  # participant. SHM segments are not accessible across Unix users, which
  # silently breaks data delivery to ROS 2 nodes running as a different user
  # than the gateway (discovery still works, so topics appear but carry no
  # samples). Loopback UDP works for any local client.
  udpOnlyProfile = pkgs.writeText "autopilot-gateway-udp-only-profile.xml" ''
    <?xml version="1.0" encoding="UTF-8" ?>
    <profiles xmlns="http://www.eprosima.com/XMLSchemas/fastRTPS_Profiles">
      <transport_descriptors>
        <transport_descriptor>
          <transport_id>udp_only</transport_id>
          <type>UDPv4</type>
        </transport_descriptor>
      </transport_descriptors>
      <participant profile_name="udp_only_participant" is_default_profile="true">
        <rtps>
          <userTransports>
            <transport_id>udp_only</transport_id>
          </userTransports>
          <useBuiltinTransports>false</useBuiltinTransports>
        </rtps>
      </participant>
    </profiles>
  '';
in
{
  options.services.autopilot-gateway = {
    enable = lib.mkEnableOption "the autopilot gateway (MAVLink to ArduPilot, ROS 2 to clients)";
    package = lib.mkOption {
      type = lib.types.package;
      description = "The autopilot-gateway package to use";
    };
    user = lib.mkOption {
      type = lib.types.str;
      description = "Service owner user";
    };
    group = lib.mkOption {
      type = lib.types.str;
      description = "Service owner group";
    };
    stateDir = lib.mkOption {
      type = lib.types.str;
      description = "Working directory: DataFlash logs, link logs and the copper decision log";
    };
    settings = lib.mkOption {
      type = (pkgs.formats.toml { }).type;
      default = { };
      description = ''
        Gateway configuration (see the gateway's settings.rs and, under
        `core`, config.rs). Unset keys keep the gateway's defaults.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules = [
      "d ${cfg.stateDir} 0755 ${cfg.user} ${cfg.group} -"
    ];
    systemd.services.autopilot-gateway = {
      description = "Autopilot gateway";
      environment = {
        FASTRTPS_DEFAULT_PROFILES_FILE = "${udpOnlyProfile}";
      };
      serviceConfig = {
        Type = "simple";
        ExecStart = "${lib.getExe cfg.package} ${configFile}";
        WorkingDirectory = cfg.stateDir;
        Restart = "always";
        RestartSec = 1;
        # SIGTERM stops the cycle, ends the DataFlash session and flushes the
        # copper log.
        KillSignal = "SIGTERM";
        TimeoutStopSec = 10;
        User = cfg.user;
        Group = cfg.group;
      };
      wantedBy = [ "multi-user.target" ];
    };
  };
}
