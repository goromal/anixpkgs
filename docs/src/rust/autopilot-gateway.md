# autopilot-gateway

MAVLink gateway between ROS 2 mission-computer services and ArduPilot.

Written in Rust. [Repository](https://github.com/goromal/autopilot-gateway)

The single process on the mission computer that talks to the autopilot.
Built on [msrs](./msrs.md): every decision (command lease, guarded
vehicle commands, flat-setpoint forwarding, contingency-route upload and
the failsafe heartbeat) is a pure, replayable state machine step. It
speaks MAVLink to ArduPilot and ROS 2 to clients, relays MAVLink to
ground stations over UDP and records the autopilot's DataFlash log
streamed over MAVLink.

