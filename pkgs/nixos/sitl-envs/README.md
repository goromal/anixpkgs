# Drone SITL

NixOS VM tests that boot the drone's mission computer (`drone-obc-sitl`)
with ArduPilot SITL in the same VM, plus an interactive variant for flying
by hand and watching live. The mission computer runs the autopilot gateway
(the only MAVLink link to the autopilot; ROS 2 for everything else), a ROS 2
bag recorder, and, in the flight tests, the trajectory server and flight
runner from indi-harness.

## Environments

| File | What it does | In CI |
| --- | --- | --- |
| `dronesim.nix` | Boot smoke test: SITL, gateway, ROS 2 graph | yes |
| `indi-flatness-outer-loop.nix` | Flies the five-case battery with the INDI outer loop; scores tracking from the DataFlash log the gateway streams | yes (flight gate) |
| `indi-drag-rejection.nix` | JSON physics backend; stock ArduPilot frame/sign check through the gateway's ground-station relay | yes |
| `indi-actuator-probe.nix` | Small-flight actuator and rotor-speed regression (own simulator, no VM) | yes |
| `indi-drag-rejection-ab.nix` | One cell of the drag-rejection comparison (`--argstr controller stock\|custom --arg drag true\|false`) | no |
| `indi-drag-rejection-indi*.nix`, `indi-measured-rpm-tracking.nix`, `indi-angular-accel-inversion.nix`, `indi-rate-backend.nix`, `stock-tracking-baseline.nix` | Diagnostics and earlier baselines | no |
| `indi-interactive-flight.nix` | Interactive figure-8 with a Foxglove bridge (below) | no |

Run one:

```sh
nix-build pkgs/nixos/sitl-envs/indi-flatness-outer-loop.nix -A driver
./result/bin/nixos-test-driver --output_dir out
```

The VM is built from the anixpkgs release named in `pkgs/nixos/dependencies.nix`.
To test changes in your checkout, set `local-build = true;` there for the run
(CI does the same). Never commit it.

## Interactive flight with live visualization

On a machine with the `drone` feature (`machines.features.drone.enable`,
on for personal machines):

```sh
drone-sitl                       # figure-8 (lemniscate_slow, lemniscate_fast) until Ctrl-C
drone-sitl --cases circle_slow   # any battery cases, flown in turn
drone-sitl --drag                # rotor drag on in the physics backend
drone-sitl --no-foxglove --out ./my-run
```

`drone-sitl` builds and boots `indi-interactive-flight.nix`. It uses the
JSON physics backend with the INDI outer loop and the drag-comparison
parameters. When the VM's Foxglove bridge is up, it opens Foxglove connected
to `ws://localhost:8765`. The VM takes off, engages the custom controller
and flies the cases in turn without landing. Ctrl-C stops it. The drone's
whole log root is then copied to `<out>/drone-logs.tar.gz`, laid out as
under "Logs on the drone" below.

It builds the VM from `<anixpkgs>` on `NIX_PATH`, or `~/sources/anixpkgs`, or
`--anixpkgs DIR`. By default the VM gets the anixpkgs release that checkout
pins. Add `--local` to build it from the checkout's own packages instead (for
unreleased changes); the checkout is not modified:

```sh
drone-sitl --anixpkgs ~/dev/drone/sources/anixpkgs --local
```

Ports on your machine while it runs:

| Port | Use |
| --- | --- |
| 8765/tcp | Foxglove WebSocket (all ROS 2 topics) |
| 14550/udp | Ground station (QGroundControl, MAVProxy) through the gateway's relay; send something first, then it streams to you |

### Foxglove

`drone-sitl` opens Foxglove connected to the VM with the layout selected
(`--layout FILE`, default `~/data/drone/foxglove/drone-sitl-layout.json`).
Foxglove can't open a layout file at launch, only a layout it has stored, so
import the file once: *Layouts → Import from file*. It is stored under the
file's name (`drone-sitl-layout`), and when you are signed in it syncs to your
other machines. `drone-sitl` finds it by that name and passes its ID to
Foxglove; until then it prints the import instructions. The file is kept with
your synced data, not in this repository. To change the layout, edit it in
Foxglove (it saves to the stored copy) and export it back over the file. The
layout shows:

- 3D (`map`, ENU): the vehicle (`/autopilot/pose`, with a trail), the
  reference path (`/trajectory/reference_path`) and the current setpoint
  (`/trajectory/setpoint`);
- plots of the tracking error and of altitude against the setpoint;
- the active case, the autopilot's status text and the gateway status.

Topics worth knowing:

| Topic | Type | From |
| --- | --- | --- |
| `/autopilot/pose`, `/tf` (`map → base_link`) | `PoseStamped`, `TFMessage` | gateway: vehicle pose in ROS conventions (ENU world, FLU body) |
| `/autopilot/vehicle_state` | gateway interface | gateway: everything the autopilot reports, in NED |
| `/autopilot/gateway_status`, `/autopilot/contingency_status`, `/autopilot/status_text` | gateway interfaces | gateway |
| `/trajectory/reference_path`, `/trajectory/setpoint`, `/trajectory/tracking_error`, `/trajectory/case` | `Path`, `PoseStamped`, `Float64`, `String` | trajectory server |

The same layout opens recorded bags (`.mcap`): *Open local file*.

The Foxglove desktop app is proprietary (unfree) and asks you to sign in to a
Foxglove account.

## Logs on the drone

Every service logs under one root, `/data/drone/logs/`:

```
logs/
  sessions/<UTC arming>.json   flight sessions (written by the gateway)
  autopilot-gateway/           dataflash/*.bin, copper/*.copper, tlog/*.tlog
  rosbag/<UTC start>/          ROS 2 bag, MCAP, split every 10 min
  ...                          (one directory per registered service)
```

A flight session runs from an arming to the next disarm, link loss or gateway
shutdown. Its record (`id`, `armed_utc`, `disarmed_utc`, `closed_by`) is the
unit of log retrieval. The ArduPilot SITL log (`/data/drone/ardusitl/logs`) is
registered as a source too.

**ROS 2 bag.** The `rosbag-recorder` service records every topic except an
exclusion list (`drone.logs.rosbag.excludeTopics`, `excludeRegex`) to MCAP
with zstd compression. Oldest recordings are deleted beyond
`drone.logs.rosbag.keepBytes` (20 GiB). Service calls are recorded only from
nodes that enable ROS 2 service introspection.

**Adding a service's logs.** Register its log directory and, if it matters
for replay or debugging, its configuration file:

```nix
drone.logs.sources.my-service = "${config.drone.logs.root}/my-service";
drone.logs.configs."my-service.toml" = "${myConfigFile}";
```

Write to that directory and keep within a size budget. The pull tool picks
the files up without changes.

## Pulling a flight's logs

`drone-logs` (machines with the `drone` feature) lists a drone's sessions and
pulls one over SSH and rsync:

```sh
drone-logs sessions drone-host
drone-logs pull drone-host            # latest session
drone-logs pull drone-host 20261208T050803Z -o ~/data/drone/flights
```

`drone-host` is anything `ssh` accepts. A pull writes:

```
flights/<session>/
  manifest.json      session window, the drone's NixOS version and system path, every file pulled
  configs/           e.g. autopilot-gateway.toml as it was during the flight
  autopilot-gateway/ dataflash/…bin, copper/…copper (and tlog/ when enabled)
  rosbag/            …mcap
  ardupilot-sitl/    (SITL only)
```

A session's files are those written between the arming and the disarm, with
30 s added on each side (`--margin`). Re-running an interrupted pull resumes
it. On the drone, `drone-logs-index sessions` and `drone-logs-index manifest
[ID]` show the same data.

After a pull:

```sh
cd flights/<session>
# <run>.copper is the run's name: the slab files are <run>_0.copper, ...
autopilot-gateway --replay autopilot-gateway/copper/<run>.copper configs/autopilot-gateway.toml
mavlogdump.py --types FSP,ICS,MISW,MAVC autopilot-gateway/dataflash/<file>.bin
```

and open `rosbag/…/*.mcap` in Foxglove. The gateway's README covers replay
and its records in detail.

From the interactive VM the logs come out as `drone-logs.tar.gz` instead
(same layout as the log root), since the VM is not reachable over SSH.
