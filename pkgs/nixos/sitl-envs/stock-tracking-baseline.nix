# Stock-controller tracking baseline: boots the SITL stack and flies the
# trajectory battery through the stock ArduCopter guided controller, exporting
# RMSE artifacts -- the reference the INDI controllers are measured against.
# Run: nix-build pkgs/nixos/sitl-envs/stock-tracking-baseline.nix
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
  name = "stock-tracking-baseline";
  nodes = {
    drone =
      { config, pkgs, ... }:
      {
        imports = [ ../configurations/drone-obc-sitl.nix ];
        virtualisation.cores = 4;
        virtualisation.memorySize = 8192;
        virtualisation.diskSize = 8192;
        # Diagnostic probe: prints prearm STATUSTEXT / ACKs / key params so
        # arming failures in the headless battery are explainable from logs.
        environment.etc."stock-arm-probe.py".source = ./arm-probe.py;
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
      # EKF needs sim GPS lock before arming; the battery's arm() retries, but
      # give the stack a generous head start on loaded runners.
      machines[0].succeed("python3 -c 'import indi_harness.sitl.baseline'")
      print(machines[0].execute("timeout 180 python3 /etc/stock-arm-probe.py 2>&1")[1])
      try:
          machines[0].succeed(
              "timeout 3600 python3 -m indi_harness.sitl.baseline"
              " --logs-dir /data/drone/ardusitl/logs"
              " --out /tmp/stock_guided >&2"
          )
      except Exception:
          print("=== ardusitl journal (arm/EKF/GPS lines) ===")
          print(machines[0].execute("journalctl -u ardusitl --no-pager | grep -iE 'prearm|arm|ekf|gps|home' | tail -60")[1])
          print("=== log dir ===")
          print(machines[0].execute("find /data/drone -name '*.BIN' 2>/dev/null; ls -la /data/drone/ardusitl 2>/dev/null")[1])
          raise
      machines[0].succeed("test -s /tmp/stock_guided/stock_guided.json")
      machines[0].copy_from_vm("/tmp/stock_guided/stock_guided.json", "")
      print(machines[0].succeed("cat /tmp/stock_guided/stock_guided.json"))
    '';
}
