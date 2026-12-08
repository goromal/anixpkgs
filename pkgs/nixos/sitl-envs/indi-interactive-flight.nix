# Interactive figure-8 flight: the drone SITL VM on the JSON physics backend,
# flying the figure-8 (lemniscate) with the in-firmware INDI outer loop until
# stopped, with a Foxglove bridge for live visualization from the host.
#
# Not a CI gate. Start it with `drone-sitl` (machines with the drone feature),
# which also opens Foxglove connected to it, or by hand:
#   nix-build pkgs/nixos/sitl-envs/indi-interactive-flight.nix -A driver
#   ./result/bin/nixos-test-driver --output_dir out
# Host ports: 8765 (Foxglove WebSocket), 14550/udp (ground station, e.g.
# QGroundControl through the gateway's relay). On exit (Ctrl-C) the drone's
# log root is copied to the output directory as drone-logs.tar.gz.
#
# Like the other SITL environments, the VM is built from the anixpkgs release
# in dependencies.nix unless `local-build = true` there.
{
  # Cases flown in turn, repeatedly (see indi_harness.sitl.baseline).
  cases ? "lemniscate_slow,lemniscate_fast",
  drag ? false,
}:
with import ../dependencies.nix;
let
  pkgs = (
    import (fetchTarball "https://github.com/NixOS/nixpkgs/tarball/nixos-${nixos-version}") {
      config = { };
      overlays = [ ];
    }
  );
  rosPy = ros-pkgs.rosPackages.jazzy.buildEnv {
    paths =
      (with ros-pkgs.rosPackages.jazzy; [
        ros-core
        geometry-msgs
        nav-msgs
        tf2-msgs
      ])
      ++ [ anixpkgs.autopilot-gateway-interfaces ];
  };
  bridgeEnv = ros-pkgs.rosPackages.jazzy.buildEnv {
    paths =
      (with ros-pkgs.rosPackages.jazzy; [
        ros-core
        foxglove-bridge
        rosbag2-interfaces
        geometry-msgs
        nav-msgs
        tf2-msgs
      ])
      ++ [ anixpkgs.autopilot-gateway-interfaces ];
  };
  indiPy = anixpkgs.python313.withPackages (ps: [ ps.indi-harness ]);
  indiSitePackages = "${indiPy}/lib/python3.13/site-packages";
  clientPy = "env PYTHONPATH=${indiSitePackages} ${rosPy}/bin/python3";
  udpOnlyProfile = import ../ros/fastdds-udp-only.nix { inherit pkgs; };
in
pkgs.testers.runNixOSTest {
  name = "indi-interactive-flight";
  nodes = {
    drone =
      {
        config,
        pkgs,
        lib,
        ...
      }:
      {
        imports = [ ../configurations/drone-obc-sitl.nix ];
        virtualisation.cores = 4;
        virtualisation.memorySize = 8192;
        virtualisation.diskSize = 8192;
        virtualisation.forwardPorts = [
          {
            from = "host";
            host.port = 8765;
            guest.port = 8765;
          }
          {
            from = "host";
            proto = "udp";
            host.port = 14550;
            guest.port = 14550;
          }
        ];
        networking.firewall.enable = false;

        services.ardupilot-sim.platform = "JSON:127.0.0.1";
        # The parameter set the drag-rejection comparison flies.
        services.ardupilot-sim.parameters = lib.mkAfter [
          "FRAME_TYPE 1"
          "MOT_THST_HOVER 0.30"
          "MOT_HOVER_LEARN 0"
          "MOT_THST_EXPO 0"
          "MOT_SPIN_ARM 0"
          "MOT_SPIN_MIN 0"
          "MOT_SPIN_MAX 1"
          "MOT_BAT_VOLT_MIN 0"
          "MOT_BAT_VOLT_MAX 0"
          "CC_TYPE 3"
          "CC_AXIS_MASK 7"
          "CC3_OMG_FILT 80"
          "CC3_G1_RP 500"
          "CC3_G1_YAW 28.8"
          "CC3_OUTER_EN 1"
          "CC3_B_THR_EN 0"
          "CC3_B_ACC_FILT 8"
          "CC3_USE_RPM 1"
          "CC3_G2_YAW 0"
        ];

        systemd.services.jsonsim-backend = {
          description = "pysignals JSON physics backend for ArduPilot SITL";
          before = [ "ardusitl.service" ];
          wantedBy = [ "multi-user.target" ];
          serviceConfig = {
            Type = "simple";
            ExecStart = "${indiPy}/bin/python3 -m indi_harness.sitl.jsonsim ${
              if drag then "--drag" else "--no-drag"
            } --port 9002";
            Restart = "on-failure";
            RestartSec = 2;
          };
        };

        # Foxglove WebSocket bridge to the ROS 2 graph.
        systemd.services.foxglove-bridge = {
          description = "Foxglove WebSocket bridge";
          environment = {
            FASTRTPS_DEFAULT_PROFILES_FILE = "${udpOnlyProfile}";
            # A system service has no home directory for ROS 2's log files.
            ROS_LOG_DIR = "/var/log/foxglove-bridge";
          };
          serviceConfig = {
            Type = "simple";
            LogsDirectory = "foxglove-bridge";
            ExecStart = "${bridgeEnv}/bin/ros2 run foxglove_bridge foxglove_bridge --ros-args -p port:=8765 -p address:=0.0.0.0";
            Restart = "always";
            RestartSec = 2;
          };
          wantedBy = [ "multi-user.target" ];
        };
      };
  };
  testScript =
    { nodes, ... }:
    ''
      machines[0].wait_for_unit("default.target")
      machines[0].wait_for_unit("jsonsim-backend.service")
      machines[0].wait_for_unit("autopilot-gateway.service")
      machines[0].wait_for_unit("foxglove-bridge.service")
      machines[0].wait_until_succeeds("ss -tln '( sport = :8765 )' | grep -q 8765", timeout=120)
      print("FOXGLOVE READY ws://localhost:8765", flush=True)

      machines[0].execute(
          "(${clientPy} -m indi_harness.offboard.traj_server --ready-file /tmp/trajectory_ready"
          " >/tmp/traj.log 2>&1 &)"
      )
      machines[0].execute(
          "(${clientPy} -m indi_harness.sitl.baseline_outer --out /tmp/flight"
          " --ready-file /tmp/trajectory_ready --cases ${cases} --repeat 0"
          " >/tmp/runner.log 2>&1 & echo $! >/tmp/runner.pid)"
      )
      print("FLYING ${cases} until interrupted (Ctrl-C)", flush=True)
      import signal
      import time

      # Stop on Ctrl-C or SIGTERM, even when started from a script (which
      # starts background jobs with SIGINT ignored).
      def stop_flying(*_):
          raise KeyboardInterrupt

      signal.signal(signal.SIGINT, stop_flying)
      signal.signal(signal.SIGTERM, stop_flying)
      shown = 0
      try:
          while True:
              time.sleep(5)
              # Echo the runner's new lines; stop if it exits.
              _, runner_log = machines[0].execute("cat /tmp/runner.log")
              lines = runner_log.splitlines()
              for line in lines[shown:]:
                  if not line.startswith("[autopilot]"):
                      print(f"runner: {line}", flush=True)
              shown = len(lines)
              rc, _ = machines[0].execute("kill -0 $(cat /tmp/runner.pid)")
              if rc != 0:
                  print("the flight runner exited", flush=True)
                  print(machines[0].execute("tail -20 /tmp/traj.log")[1])
                  break
      except KeyboardInterrupt:
          print("interrupted: collecting the drone's logs", flush=True)
      finally:
          # Stop the writers so every file is closed, then export the log root.
          machines[0].execute(
              "systemctl stop autopilot-gateway rosbag-recorder;"
              " tar -C /data/drone -czf /tmp/drone-logs.tar.gz logs")
          machines[0].copy_from_machine("/tmp/drone-logs.tar.gz", "")
          print("LOGS EXPORTED drone-logs.tar.gz", flush=True)
    '';
}
