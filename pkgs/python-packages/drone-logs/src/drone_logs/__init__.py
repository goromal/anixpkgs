"""Flight-session log collection for drones built from anixpkgs.

`drone-logs-index` runs on the drone: it reads the log sources the NixOS
configuration registered (/etc/drone-logs/sources.json) and the autopilot
gateway's flight-session records, and prints sessions or one session's
manifest. `drone-logs` runs on a personal machine: it asks the drone for a
manifest over SSH and pulls the listed files with rsync.
"""
