{
  lib,
  makeRustPlatform,
  cargo,
  rustc,
  rosEnv,
  makeWrapper,
  clang,
  llvmPackages,
  pkg-config,
  pkg-src,
  mavlink-definitions,
}:
(makeRustPlatform { inherit cargo rustc; }).buildRustPackage {
  pname = "autopilot-gateway";
  version = "0.1.0";
  src = pkg-src;
  cargoHash = "sha256-K5SpDb2sqDPQD1u5vxCpdNMY24VuaPrWoZu8nWx23Y8=";
  cargoBuildFlags = [
    "-p"
    "autopilot-gateway"
  ];
  nativeBuildInputs = [
    clang
    pkg-config
    makeWrapper
  ];
  buildInputs = [ rosEnv ];
  # r2r generates its bindings with bindgen, from the ROS packages on
  # AMENT_PREFIX_PATH; a sourced ROS environment would set both variables.
  ROS_DISTRO = "jazzy";
  AMENT_PREFIX_PATH = "${rosEnv}";
  LIBCLANG_PATH = "${llvmPackages.libclang.lib}/lib";
  # The MAVLink dialect is generated from the same message definitions the
  # firmware is built from.
  MAVLINK_DEFINITIONS = mavlink-definitions;
  # The daemon's tests need no ROS graph, but they are run in the repository's
  # own CI; here they would only rebuild everything with the test profile.
  doCheck = false;
  postInstall = ''
    wrapProgram $out/bin/autopilot-gateway \
      --prefix AMENT_PREFIX_PATH : ${rosEnv} \
      --prefix LD_LIBRARY_PATH : ${rosEnv}/lib
  '';
  meta = {
    description = "MAVLink gateway between ROS 2 mission-computer services and ArduPilot.";
    longDescription = ''
      Written in Rust. [Repository](https://github.com/goromal/autopilot-gateway)

      The single process on the mission computer that talks to the autopilot.
      Built on [msrs](./msrs.md): every decision (command lease, guarded
      vehicle commands, flat-setpoint forwarding, contingency-route upload and
      the failsafe heartbeat) is a pure, replayable state machine step. It
      speaks MAVLink to ArduPilot and ROS 2 to clients, relays MAVLink to
      ground stations over UDP and records the autopilot's DataFlash log
      streamed over MAVLink.
    '';
    mainProgram = "autopilot-gateway";
  };
}
