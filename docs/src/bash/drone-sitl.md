# drone-sitl

Fly the drone SITL interactively with live Foxglove visualization.

Boots the drone SITL VM (JSON physics backend, autopilot gateway, INDI
outer loop) flying the figure-8 until interrupted, and opens Foxglove
connected to the VM's Foxglove bridge. See the drone SITL README in
`pkgs/nixos/sitl-envs/`.

