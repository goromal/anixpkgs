# drone-logs

Index and pull a drone's flight-session logs

`drone-logs-index` runs on the drone and lists flight sessions (recorded
by the autopilot gateway) or one session's files across every registered
log source. `drone-logs` runs on a personal machine and pulls a session
over SSH and rsync into `flights/<session>/<source>/`, with a manifest
and the service configurations in use. See the drone SITL README in
`pkgs/nixos/sitl-envs/`.

## Usage

```bash
usage: drone-logs [-h] {sessions,pull} ...

drone-logs: list a drone's flight sessions and pull one session's logs.

usage: drone-logs sessions HOST
       drone-logs pull HOST [SESSION_ID|latest] [-o DIR] [--margin SECONDS]

HOST is anything ssh accepts (user@host, an ssh config alias). The drone
must run drone-logs-index (installed by its anixpkgs configuration). A pull
writes DIR/<session id>/:
  manifest.json        the session, its time window, the drone's system
                       version and every service's file list
  configs/<name>       the service configurations in use (needed, e.g., to
                       replay the gateway's decision log)
  <source>/...         each log source's files for the session
rsync resumes interrupted transfers: re-run the same pull to complete it.

positional arguments:
  {sessions,pull}
    sessions       list the drone's flight sessions
    pull           pull one session's logs

options:
  -h, --help       show this help message and exit
``````bash
usage: drone-logs-index [-h] {sessions,manifest} ...

drone-logs-index: list flight sessions, or the files of one session.

usage: drone-logs-index sessions
       drone-logs-index manifest [SESSION_ID|latest] [--margin SECONDS]

Reads /etc/drone-logs/sources.json (override with $DRONE_LOGS_SOURCES):
  {"sessions_dir": PATH, "sources": {NAME: DIR}, "configs": {NAME: FILE}}

A session's files are those in each source directory that were written
during the session window [armed - margin, disarmed + margin]: last
modified after the window starts and created before it ends. A session still
in progress ends now. Files whose creation time the filesystem does not
report are included when their modification time qualifies.

positional arguments:
  {sessions,manifest}
    sessions           print the session records (JSON list)
    manifest           print one session's manifest (JSON)

options:
  -h, --help           show this help message and exit
```

