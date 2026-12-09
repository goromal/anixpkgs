# https://nix.dev/tutorials/nixos/integration-testing-using-virtual-machines.html
# $(nix-build -A driverInteractive minimal-test.nix)/bin/nixos-test-driver
with import ../dependencies.nix;
let
  pkgs = (
    import (fetchTarball "https://github.com/NixOS/nixpkgs/tarball/nixos-${nixos-version}") {
      config = { };
      overlays = [ ];
    }
  );
in
pkgs.testers.runNixOSTest {
  name = "drone-sim";
  nodes = {
    drone =
      { config, pkgs, ... }:
      {
        imports = [ ../configurations/drone-obc-sitl.nix ];
        virtualisation.cores = 4;
        virtualisation.memorySize = 8192;
        virtualisation.diskSize = 8192;
        virtualisation.forwardPorts = [
          {
            from = "host";
            host.port = 4444;
            guest.port = 22;
          }
        ];
      };
    # drone-physics = { config, pkgs, ... }: {
    #   # ...
    # };
  };
  testScript =
    { nodes, ... }:
    ''
      print("Waiting for default target on drone...")
      machines[0].wait_for_unit("default.target")
      print("Warming up the ros2 CLI daemon...")
      machines[0].execute("timeout 120 ros2 daemon start")
      print("Waiting for Ardupilot SITL...")
      machines[0].wait_for_unit("ardusitl.service")
      print("Waiting for the autopilot gateway...")
      machines[0].wait_for_unit("autopilot-gateway.service")
      print("Checking that the gateway is connected to the SITL...")
      machines[0].wait_until_succeeds("ss -tn state established '( dport = :5760 )' | grep -q 5760", timeout=120)
      print("Checking that the gateway is listening for ground stations...")
      machines[0].wait_until_succeeds("ss -uln '( sport = :14550 )' | grep -q 14550", timeout=60)
      print("Checking that the gateway publishes the autopilot's state into the ROS2 graph...")
      # Timeouts are sized for heavily-loaded CI runners. The per-attempt
      # `timeout` guards keep one wedged ros2 CLI invocation from eating the
      # whole retry budget.
      try:
          machines[0].wait_until_succeeds(
              "timeout 60 ros2 topic echo --once /autopilot/vehicle_state"
              " autopilot_gateway_interfaces/msg/VehicleState > /tmp/state 2>/dev/null"
              " && grep -q 'link_up: true' /tmp/state",
              timeout=600,
          )
      except Exception:
          print("=== ardusitl journal ===")
          print(machines[0].execute("journalctl -u ardusitl --no-pager | grep -iv 'Loaded defaults' | tail -40")[1])
          print("=== autopilot-gateway journal ===")
          print(machines[0].execute("journalctl -u autopilot-gateway --no-pager | tail -40")[1])
          raise
      print("Checking ROS2 CLI...")
      machines[0].succeed("ros2 topic list")
      print("Checking ROS2 pub/sub...")
      machines[0].execute("ros2 run demo_nodes_cpp talker >/dev/null 2>&1 &")
      # The explicit message type makes echo subscribe and block for data
      # instead of exiting immediately when the talker's publisher hasn't
      # been discovered yet (a race this loses on slow CI runners).
      machines[0].wait_until_succeeds(
          "timeout 30 ros2 topic echo --once /chatter std_msgs/msg/String",
          timeout=120,
      )
      print("Done.")
    '';
}
