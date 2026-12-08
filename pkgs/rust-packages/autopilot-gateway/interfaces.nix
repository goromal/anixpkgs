# ROS 2 messages and services of the autopilot gateway, from the gateway's
# repository. Built in the jazzy scope so every client and the gateway share
# one type support.
{
  buildRosPackage,
  ament-cmake,
  rosidl-default-generators,
  rosidl-default-runtime,
  builtin-interfaces,
  geometry-msgs,
  nav-msgs,
  pkg-src,
}:
buildRosPackage {
  pname = "ros-jazzy-autopilot-gateway-interfaces";
  version = "0.1.0";
  src = "${pkg-src}/interfaces/autopilot_gateway_interfaces";
  buildType = "ament_cmake";
  nativeBuildInputs = [
    ament-cmake
    rosidl-default-generators
  ];
  propagatedBuildInputs = [
    rosidl-default-runtime
    builtin-interfaces
    geometry-msgs
    nav-msgs
  ];
  meta.description = "ROS 2 messages and services of the autopilot gateway";
}
