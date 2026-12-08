# In-firmware INDI angular-acceleration inversion: boots the SITL stack, engages
# the in-firmware INDI rate controller (CC_TYPE=3) tuned for true omega_dot-
# inversion (CC3_OMG_FILT=80, CC3_G1_RP=500), flies the trajectory battery via
# stock GUIDED position streaming, exports RMSE + the .BIN INDI health, then
# asserts an excitation-aware omega_dot-tracking gate on the excited (roll/pitch)
# axes -- proving the rate loop truly inverts the measured angular acceleration.
# The tuning is what makes the inversion real: an earlier de-tuned INDI
# limit-cycled on angular-accel-estimator group delay; raising the estimate
# cutoff (30->80 Hz) and dropping the effectiveness toward its true value
# (G1_RP 1000->500) gives clean omega_dot-inversion on roll/pitch (RATE-gyro RMS
# 3-4 deg/s). The bidi-DShot extensions (G2 rotor-inertia, measured-actuator-
# state feedback, per-motor RPM loop) are deferred to hardware -- SITL does not
# model the physics they address. Same command path as the stock baseline:
# stock outer loop, INDI inner controller only.
# Run: nix-build pkgs/nixos/sitl-envs/indi-angular-accel-inversion.nix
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
  name = "indi-angular-accel-inversion";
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
        # baseline_cc engages it mid-flight with the aux-function command. Pin the angular-acceleration feedback config explicitly
        # (CC3_OMG_FILT=80 estimator cutoff, CC3_G1_RP=500 near-true roll/pitch
        # effectiveness) even though these are now the firmware param defaults --
        # this env is the permanent record of the config that fixed the
        # delay-driven limit cycle.
        services.ardupilot-sim.parameters = lib.mkAfter [
          "CC_TYPE 3"
          "CC_AXIS_MASK 7"
          "CC3_OMG_FILT 80"
          "CC3_G1_RP 500"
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
              " --out /tmp/indi_angular_accel >&2"
          )
      except Exception:
          print("=== arm/EKF/GPS probe ===")
          print(arm_probe)
          print("=== ardusitl journal (arm/EKF/GPS/CC lines) ===")
          print(machines[0].execute("journalctl -u ardusitl --no-pager | grep -iE 'prearm|arm|ekf|gps|home|custom' | grep -iv 'Loaded defaults' | tail -60")[1])
          print(machines[0].execute("find /data/drone -name '*.BIN' 2>/dev/null; ls -la /data/drone/ardusitl 2>/dev/null")[1])
          raise
      # Hard requirement: the scored 5-case battery JSON. baseline_cc hardcodes
      # the filename "indi_rate.json" into --out; reference the file it actually
      # writes and rename it to the actuator feedback artifact name.
      machines[0].succeed("test -s /tmp/indi_angular_accel/indi_rate.json")
      machines[0].succeed("cp /tmp/indi_angular_accel/indi_rate.json /tmp/indi_angular_accel/indi_angular_accel.json")
      machines[0].copy_from_vm("/tmp/indi_angular_accel/indi_angular_accel.json", "")
      # Export the newest .BIN (INDI health source of truth) for offline scoring
      # of predicted-vs-measured angular accel.
      machines[0].succeed("cp $(ls -t /data/drone/ardusitl/logs/*.BIN | head -1) /tmp/indi_angular_accel/indi_angular_accel.BIN")
      machines[0].copy_from_vm("/tmp/indi_angular_accel/indi_angular_accel.BIN", "")
      # INDI health summary (proves the INDI backend actually flew it).
      print(machines[0].succeed(
          "python3 -c \""
          "from indi_harness.sitl.binlog import read_indi_health; import numpy as np; "
          "h=read_indi_health('/tmp/indi_angular_accel/indi_angular_accel.BIN'); "
          "print('INDI msgs', len(h['time_us']), 'sat_frac', round(float(h['sat'].mean()),3))\""
      ))
      # angular-acceleration feedback exit gate: excitation-aware omega_dot-tracking. omega_gate_ok skips
      # unexcited axes (yaw is quiescent on this battery) and requires the excited
      # roll/pitch axes to track with NRMSE < 0.75 -- proves real omega_dot
      # inversion (not legacy INDI rate controller's attenuated / limit-cycling predictor).
      print(machines[0].succeed(
          "python3 -c \""
          "from indi_harness.sitl.binlog import read_indi_health; "
          "from indi_harness.sitl.align import omega_gate_ok; "
          "ok,per=omega_gate_ok(read_indi_health('/tmp/indi_angular_accel/indi_angular_accel.BIN')); "
          "print('omega gate', ok, {a:(round(v['nrmse'],3),round(v['exc_rms'],3),v['excited']) for a,v in per.items()}); "
          "assert ok\""
      ))
    '';
}
