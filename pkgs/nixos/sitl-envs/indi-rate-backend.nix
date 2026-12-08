# In-firmware INDI attitude/rate backend: boots the SITL stack, engages the
# in-firmware INDI rate controller (CC_TYPE=3) and flies the trajectory battery
# via stock GUIDED position streaming, exporting RMSE + the .BIN INDI health.
# Same command path as the stock baseline -- this keeps the stock outer loop
# and only swaps the inner attitude/rate controller.
# Run: nix-build pkgs/nixos/sitl-envs/indi-rate-backend.nix
with import ../dependencies.nix;
let
  pkgs = (
    import (fetchTarball "https://github.com/NixOS/nixpkgs/tarball/nixos-${nixos-version}") {
      config = { };
      overlays = [ ];
    }
  );
  # The trajectory-server (rclpy, through the ROS python with the indi_harness
  # env's site-packages on PYTHONPATH) publishes the contingency route the
  # gateway needs to keep its failsafe heartbeat while airborne.
  rosPy = ros-pkgs.rosPackages.jazzy.buildEnv {
    paths =
      (with ros-pkgs.rosPackages.jazzy; [
        ros-core
        geometry-msgs
        nav-msgs
      ])
      ++ [ anixpkgs.autopilot-gateway-interfaces ];
  };
  indiPy = anixpkgs.python313.withPackages (ps: [ ps.indi-harness ]);
  clientPy = "env PYTHONPATH=${indiPy}/lib/python3.13/site-packages ${rosPy}/bin/python3";
in
pkgs.testers.runNixOSTest {
  name = "indi-rate-backend";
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
        # Select the INDI backend (CC_TYPE=3) and apply it to all three axes;
        # baseline_cc engages it mid-flight with the aux-function command. G1/filter/gain flight config
        # ships in the firmware param defaults (CC3_G1_RP/YAW=1000, FILT_HZ=40).
        services.ardupilot-sim.parameters = lib.mkAfter [
          "CC_TYPE 3"
          "CC_AXIS_MASK 7"
        ];
        # Same prearm/EKF warm-up probe stock-guided uses (arm() needs a sim GPS lock
        # before NAV_TAKEOFF will climb); prints STATUSTEXT/GPS/params so an
        # arm/takeoff failure in the headless battery is explainable.
        environment.etc."arm-probe.py".source = ./arm-probe.py;
      };
  };
  testScript =
    { nodes, ... }:
    ''
      machines[0].wait_for_unit("default.target")
      machines[0].wait_for_unit("ardusitl.service")
      machines[0].wait_for_unit("autopilot-gateway.service")
      machines[0].wait_until_succeeds("ss -tn state established '( dport = :5760 )' | grep -q 5760", timeout=120)
      # Contingency routes for the gateway (no case is ever ready here: this
      # flight streams GUIDED targets through the GCS relay).
      machines[0].execute(
          "(${clientPy} -m indi_harness.offboard.traj_server --ready-file /tmp/no_case"
          " >/tmp/traj.log 2>&1 &)"
      )
      machines[0].succeed("python3 -c 'import indi_harness.sitl.baseline_cc'")
      # EKF/GPS warm-up before flying. The probe output is captured, not
      # printed -- it is only surfaced (with the ardusitl journal) if the
      # battery fails to arm/fly, keeping the CI log quiet on success.
      arm_probe = machines[0].execute("timeout 180 python3 /etc/arm-probe.py 2>&1")[1]
      try:
          machines[0].succeed(
              "timeout 3600 python3 -m indi_harness.sitl.baseline_cc"
              " --logs-dir /data/drone/ardusitl/logs"
              " --out /tmp/indi_rate >&2"
          )
      except Exception:
          print("=== arm/EKF/GPS probe ===")
          print(arm_probe)
          print("=== ardusitl journal (arm/EKF/GPS/CC lines) ===")
          print(machines[0].execute("journalctl -u ardusitl --no-pager | grep -iE 'prearm|arm|ekf|gps|home|custom' | grep -iv 'Loaded defaults' | tail -60")[1])
          print(machines[0].execute("find /data/drone -name '*.BIN' 2>/dev/null; ls -la /data/drone/ardusitl 2>/dev/null")[1])
          raise
      # Hard requirement: the scored 5-case battery JSON (exported as an
      # artifact rather than dumped to stdout).
      machines[0].succeed("test -s /tmp/indi_rate/indi_rate.json")
      machines[0].copy_from_vm("/tmp/indi_rate/indi_rate.json", "")
      # Export the newest .BIN (INDI health source of truth) for offline scoring
      # of predicted-vs-measured angular accel.
      machines[0].succeed("cp $(ls -t /data/drone/ardusitl/logs/*.BIN | head -1) /tmp/indi_rate/indi_rate.BIN")
      machines[0].copy_from_vm("/tmp/indi_rate/indi_rate.BIN", "")
      # INDI health summary (proves the INDI backend actually flew it).
      print(machines[0].succeed(
          "python3 -c \""
          "from indi_harness.sitl.binlog import read_indi_health; import numpy as np; "
          "h=read_indi_health('/tmp/indi_rate/indi_rate.BIN'); "
          "print('INDI msgs', len(h['time_us']), 'sat_frac', round(float(h['sat'].mean()),3))\""
      ))
    '';
}
