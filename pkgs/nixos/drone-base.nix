{
  config,
  pkgs,
  lib,
  ...
}:
with (import ./dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
let
  cfg = config.drone.base;
  glancesPackage = import ./glances.nix { inherit pkgs; };
  # Core ROS2 infrastructure: rclcpp/rclpy, an rmw implementation, and the
  # ros2 CLI suite (ros2 topic/service/node/param/run/launch/...)
  rosEnv = ros-pkgs.rosPackages.jazzy.buildEnv {
    paths =
      with ros-pkgs.rosPackages.jazzy;
      [
        ros-core
        demo-nodes-cpp
        demo-nodes-py
        rosbag2
        rosbag2-storage-mcap
        rosbag2-storage-sqlite3
        tf2-msgs
      ]
      ++ [ anixpkgs.autopilot-gateway-interfaces ];
  };
  # Autopilot parameters the gateway relies on: it is the autopilot's GCS
  # (system 245) and owns the failsafe heartbeat, whose loss flies the
  # contingency route (FS_GCS_ENABLE 6); and the DataFlash log is streamed to
  # it over MAVLink as well as written locally.
  autopilotParameters = [
    "MAV_GCS_SYSID 245"
    "FS_GCS_ENABLE 6"
    "FS_GCS_TIMEOUT 5"
    "LOG_BACKEND_TYPE 3"
  ];
in
{
  options.drone.base = {
    homeRoot = lib.mkOption {
      type = lib.types.str;
      description = "Home root directory for primary user (default: /data)";
      default = "/data";
    };
    homeUser = lib.mkOption {
      type = lib.types.str;
      description = "Primary user (default: drone)";
      default = "drone";
    };
    nixosState = lib.mkOption {
      type = lib.types.str;
      description = "Initiating state of the NixOS install (example: '22.05')";
    };
    machine = lib.mkOption {
      type = lib.types.enum [ "sitl" ]; # TODO e.g., jetson, pi4
      description = "Machine that the closure is targeting.";
    };
    bootMntPt = lib.mkOption {
      type = lib.types.str;
      description = "(x86_linux) Boot partition mount point (default: /boot/efi)";
      default = "/boot";
    };
    runAPSITL = lib.mkOption {
      type = lib.types.bool;
      description = "Run Ardupilot onboard the computer in SITL mode (default: false). Configured via the services.ardupilot-sim option set.";
      default = false;
    };
    fcSerialDevice = lib.mkOption {
      type = lib.types.str;
      description = "Serial connection (<device>:<baudrate>) to an external flight controller, used by the autopilot gateway when runAPSITL is false";
      default = "/dev/ttyACM0:115200";
    };
  };

  imports = [
    ../python-packages/orchestrator/module.nix
    ../cxx-packages/arducopter/sitl-module.nix
    ../rust-packages/autopilot-gateway/module.nix
    ./drone-logs.nix
    ../modules/bitd/module.nix
  ];

  config = {
    system.stateVersion = cfg.nixosState;

    boot = {
      kernelPackages =
        let
          machineKernelPkgs = {
            sitl = pkgs.linuxPackages_latest;
          };
        in
        machineKernelPkgs.${cfg.machine};
      kernel.sysctl = {
        "net.core.default_qdisc" = "fq";
        "net.ipv4.tcp_congestion_control" = "bbr";
        "net.ipv4.tcp_notsent_lowat" = "16384";
        "net.ipv4.tcp_low_latency" = "1";
        "net.ipv4.tcp_slow_start_after_idle" = "0";
        "net.ipv4.tcp_mtu_probing" = "1";
        "net.ipv4.conf.all.forwarding" = "1";
        "net.ipv4.conf.default.forwarding" = "1";
      };
      loader =
        let
          machineLoaders = {
            sitl = {
              systemd-boot.enable = true;
              efi = {
                canTouchEfiVariables = true;
                efiSysMountPoint = cfg.bootMntPt;
              };
            };
          };
        in
        machineLoaders.${cfg.machine};
    };

    nix = {
      nixPath = [
        "nixos-config=/etc/nixos/configuration.nix"
        "nixpkgs=/nix/var/nix/profiles/per-user/root/channels/nixos"
        "anixpkgs=${cfg.homeRoot}/${cfg.homeUser}/sources/anixpkgs"
      ];
      settings = {
        auto-optimise-store = true;
        max-jobs = 4;
        cores = 4;
        substituters = [
          "https://cache.nixos.org/"
          "https://github-public.cachix.org"
          "https://ros.cachix.org"
        ];
        trusted-public-keys = [
          "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
          "github-public.cachix.org-1:xofQDaQZRkCqt+4FMyXS5D6RNenGcWwnpAXRXJ2Y5kc="
          "ros.cachix.org-1:dSyZxI8geDCJrwgvCOHDoAfOm5sV1wCPjBkKL+38Rvo="
        ];
      };
      extraOptions = ''
        narinfo-cache-positive-ttl = 0
        narinfo-cache-negative-ttl = 0
        experimental-features = nix-command flakes
      '';
    };

    nixpkgs.overlays = lib.mkForce [ ];

    time.timeZone = "America/Los_Angeles";

    networking.useDHCP = false;
    networking.networkmanager.enable = true;

    i18n.defaultLocale = "en_US.UTF-8";
    console = {
      font = "Lat2-Terminus16";
      keyMap = "us";
    };

    services.openssh = {
      enable = true;
      settings = {
        X11Forwarding = false;
      };
    };
    programs.ssh.startAgent = true;

    programs.vim.enable = true;
    programs.vim.defaultEditor = true;

    services.journald = {
      rateLimitBurst = 0;
      rateLimitInterval = "0s";
    };

    environment.systemPackages =
      let
        anix = pkgname: anixpkgs.${pkgname}.out;
      in
      with pkgs;
      (
        [
          ack
          procs
          tldr
          fzf
          fdupes
          zoxide
          duf
          gcc
          gdb
          tig
          scc
          most
          gnumake
          just
          hyperfine
          cmake
          valgrind
          iotop
          iperf
          iftop
          # python with the S1 trajectory harness replaces the bare python3
          # (avoids a bin/python3 collision between two interpreters).
          (anixpkgs.python313.withPackages (ps: [ ps.indi-harness ]))
          xsel
          htop
          jq
          libpwquality
          libinput
          rsync
          lsof
          mc
          coreutils
          ripgrep
          diff-so-fancy
          entr
          bat
          sd
          clang
          clang-tools
          fastfetch
          onefetch
          man-pages
          black
          mosh
          nethogs
          tcpdump
          gparted
          logkeys
          traceroute
          mtr
          fish
          screen
          minicom
          exiftool
          dhcpcd
          dnsutils
          v4l-utils
          usbutils
          ffmpeg
          chrony
          unzip
          wget
          aria2
          httpie
          ethtool
          arp-scan
          dtc
          ncdu
          nmap
          navi
          unstable.mprocs
          bandwhich
          btop
          glancesPackage
          gping
          dog
          tmux
          # TODO: anix upgrade workflows don't currently work without home-manager
          # (anixpkgs.anix-version.override { standalone = false; }).out
          # (anixpkgs.anix-upgrade.override {
          #   standalone = false;
          # }).out
        ]
        ++ (map (x: anix x) [
          "color-prints"
          "fix-perms"
          "secure-delete"
          "sunnyside"
          "make-title"
          "pb"
          "dirgroups"
          "dirgather"
          "fixfname"
          "nix-deps"
          "nix-diffs"
          # TODO: docs interfere
          # "orchestrator"
        ])
        ++ [ rosEnv ]
      );

    services.ardupilot-sim = {
      enable = cfg.runAPSITL;
      package = anixpkgs.arducopter.sitl;
      rootDir = "${cfg.homeRoot}/${cfg.homeUser}/ardusitl";
      user = cfg.homeUser;
      group = "dev";
      # Upstream SITL copter defaults (frame class/type, INS calibration, RC
      # ranges): without them a fresh eeprom fails prearm ("Motors: Check
      # frame class and type", "3D Accel calibration needed") and the vehicle
      # can never arm — sim_vehicle.py always launches SITL with this file.
      baseDefaultsFile = "${anixpkgs.arducopter.sitl.src}/Tools/autotest/default_params/copter.parm";
      parameters = autopilotParameters;
    };

    # The single MAVLink link to the autopilot: commands, flat setpoints,
    # contingency routes and the failsafe heartbeat for ROS 2 clients, a UDP
    # relay for ground stations, and the DataFlash log streamed over MAVLink.
    services.autopilot-gateway = {
      enable = true;
      package = anixpkgs.autopilot-gateway;
      user = cfg.homeUser;
      group = "dev";
      stateDir = "${config.drone.logs.root}/autopilot-gateway";
      settings = {
        session_dir = config.drone.logs.sessionsDir;
        autopilot_endpoint =
          if cfg.runAPSITL then
            "tcp:127.0.0.1:${toString service-ports.mavlink.ap-sitl-tcp}"
          else
            "serial:${cfg.fcSerialDevice}";
        gcs_endpoint = "udp:0.0.0.0:${toString service-ports.mavlink.gateway-gcs-udp}";
        # The trajectory streamer publishes the contingency routes until a
        # contingency manager exists.
        core.route_source = "any";
      };
    };

    # Every service's logs, selectable per flight session (drone-logs).
    drone.logs = {
      sources = {
        autopilot-gateway = config.services.autopilot-gateway.stateDir;
      }
      // lib.optionalAttrs cfg.runAPSITL {
        # The SITL autopilot's own SD-card log.
        ardupilot-sitl = "${config.services.ardupilot-sim.rootDir}/logs";
      };
      configs."autopilot-gateway.toml" = "${config.services.autopilot-gateway.configFile}";
      rosbag.rosEnv = rosEnv;
    };

    systemd.services.autopilot-gateway = lib.mkIf cfg.runAPSITL {
      after = [ "ardusitl.service" ];
      wants = [ "ardusitl.service" ];
    };

    # Built-in tests: the gateway publishing the autopilot's state into the
    # ROS 2 graph (which needs a live MAVLink link to the autopilot).
    services.bitd = {
      enable = true;
      user = cfg.homeUser;
      group = "dev";
      checks = [ "ros2_topics" ];
      plugins.ros2_topics.settings = {
        ros2 = "${rosEnv}/bin/ros2";
        topics = [
          {
            name = "/autopilot/vehicle_state";
            type = "autopilot_gateway_interfaces/msg/VehicleState";
          }
          {
            name = "/autopilot/gateway_status";
            type = "autopilot_gateway_interfaces/msg/GatewayStatus";
          }
        ];
      };
    };

    services.orchestratord = {
      enable = false; # TODO needed?
      user = cfg.homeUser;
      orchestratorPkg = anixpkgs.orchestrator;
      pathPkgs = with pkgs; [
        bash
        coreutils
      ];
    };

    environment.shellAliases = {
      jfu = "journalctl -fu";
      nohistory = "set +o history";
    };

    systemd.tmpfiles.rules = [ "d ${cfg.homeRoot} 0777 root root" ];

    users.groups.dev = {
      gid = 1000;
    };

    users.users.${cfg.homeUser} = {
      isNormalUser = true;
      uid = 1000;
      home = "${cfg.homeRoot}/${cfg.homeUser}";
      createHome = true;
      description = "Primary User";
      group = "dev";
      extraGroups = [
        "users"
        "wheel"
        "networkmanager"
        "dialout"
        "video"
        "docker"
        "systemd-journal"
        "wireshark"
      ];
      subUidRanges = [
        {
          count = 1;
          startUid = 1000;
        }
        {
          count = 65536;
          startUid = 100000;
        }
      ];
      subGidRanges = [
        {
          count = 1;
          startGid = 100;
        }
        {
          count = 65536;
          startGid = 100000;
        }
      ];
      hashedPassword = "$6$0fv.6VfJi8qfOLtZ$nJ9OeiLzDenXaogPJl1bIe6ipx4KTnsyPExB.9sZk/dEXfFv34PtRRxZf28RKwrpcg5bgmee6QiQFGQQhv4rS/";
      openssh.authorizedKeys.keys = [
        "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDARsquoLlZN+DIsqoBh1tQ4h5E+V1UD7SpBZCpzcWMHY+N8SJ6CnYKUiQU8FSCWSOhdZ1r52za+iMl0g983S71cH70attk5KvQYHYGfqpSckwIQ326wE6e+fPQAytgqv6CS+xjNzcpRwVRzBmlB1IyqNCl79OnWsg0TXxL/GBt3UUI9p6XjAeZhxpqb2NPZYHV+TZPPvI3/1X0LadBZZWFPbtoI+XbHABtW06YUDpR+BQSpFGtq+2eIjRgoo4WEHPewV73zzLVIYZ3xaa0Whmm4qTPpNtw+U1tHZkxUAjU92Y7Mq7oehd5z6YGRQ+UxSAuSYkR7xTt63KFb/vTjJg0W0LphwPYnfzG1M+jhK/6rGAdL0AYaUiMDTwl6gSkROKAzab63wf9gbeo+6Smgv3LQYCXvAFccEKtqlt1RLP/SUdTCdjVL728c0+WohrOD3tyRR8XU94CdOyLrhRG0k4Bcb0W0GYaLxsUSkc/wSyg6An9ITldBfH0FOON2sft52M= andrew@andrew-Precision-5550"
      ];
    };
    users.mutableUsers = true;

    programs.wireshark.enable = true;
  };
}
