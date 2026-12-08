"""drone-logs-index: list flight sessions, or the files of one session.

usage: drone-logs-index sessions
       drone-logs-index manifest [SESSION_ID|latest] [--margin SECONDS]

Reads /etc/drone-logs/sources.json (override with $DRONE_LOGS_SOURCES):
  {"sessions_dir": PATH, "sources": {NAME: DIR}, "configs": {NAME: FILE}}

A session's files are those in each source directory that were written
during the session window [armed - margin, disarmed + margin]: last
modified after the window starts and created before it ends. A session still
in progress ends now. Files whose creation time the filesystem does not
report are included when their modification time qualifies.
"""
import argparse
import datetime as dt
import json
import os
import socket
import subprocess
import sys
import time

DEFAULT_SOURCES = "/etc/drone-logs/sources.json"
DEFAULT_MARGIN_S = 30.0


def parse_utc(s):
    return dt.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=dt.timezone.utc).timestamp()


def load_sessions(sessions_dir):
    """Session records, oldest first."""
    out = []
    if not os.path.isdir(sessions_dir):
        return out
    for name in sorted(os.listdir(sessions_dir)):
        if not name.endswith(".json") or name.startswith("."):
            continue
        try:
            with open(os.path.join(sessions_dir, name)) as f:
                out.append(json.load(f))
        except (OSError, ValueError):
            continue
    return sorted(out, key=lambda r: r["armed_utc"])


def window(record, margin_s, now=None):
    start = parse_utc(record["armed_utc"]) - margin_s
    end_utc = record.get("disarmed_utc")
    end = (parse_utc(end_utc) if end_utc else (now if now is not None else time.time())) + margin_s
    return start, end


def birth_times(paths):
    """Creation times (epoch s) from statx via stat(1); 0 when unknown."""
    if not paths:
        return {}
    try:
        out = subprocess.run(["stat", "-c", "%W %n", "--", *paths], capture_output=True,
                             text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        return {p: 0.0 for p in paths}
    births = {}
    for line in out.splitlines():
        t, _, path = line.partition(" ")
        births[path] = float(t) if t.isdigit() else 0.0
    return births


def select(source_dir, start, end, births=birth_times):
    """Files under source_dir (relative paths, sorted) written in [start, end]."""
    candidates = []
    for root, dirs, files in os.walk(source_dir):
        dirs.sort()
        for name in files:
            path = os.path.join(root, name)
            if os.path.islink(path) or name.startswith("."):
                continue
            try:
                mtime = os.stat(path).st_mtime
            except OSError:
                continue
            if mtime >= start:
                candidates.append(path)
    born = births(candidates)
    keep = [p for p in candidates if not (born.get(p, 0.0) > end)]
    return sorted(os.path.relpath(p, source_dir) for p in keep)


def system_info():
    info = {"host": socket.gethostname()}
    try:
        info["nixos"] = json.loads(subprocess.run(["nixos-version", "--json"], capture_output=True,
                                                  text=True, check=True).stdout)
    except (OSError, subprocess.CalledProcessError, ValueError):
        pass
    try:
        info["system"] = os.path.realpath("/run/current-system")
    except OSError:
        pass
    return info


def manifest(cfg, record, margin_s, now=None):
    start, end = window(record, margin_s, now)
    sources = {}
    for name, path in sorted(cfg.get("sources", {}).items()):
        files = select(path, start, end) if os.path.isdir(path) else []
        sources[name] = {"path": path, "files": files}
    configs = {}
    for name, path in sorted(cfg.get("configs", {}).items()):
        try:
            with open(path) as f:
                configs[name] = {"path": path, "content": f.read()}
        except OSError as e:
            configs[name] = {"path": path, "error": str(e)}
    return {"session": record, "window_utc": [start, end], "system": system_info(),
            "sources": sources, "configs": configs}


def find(sessions, wanted):
    if not sessions:
        raise SystemExit("no flight sessions recorded")
    if wanted in (None, "latest"):
        return sessions[-1]
    for r in sessions:
        if r["id"] == wanted:
            return r
    raise SystemExit(f"no session {wanted!r}")


def main(argv=None):
    ap = argparse.ArgumentParser(prog="drone-logs-index", description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("sessions", help="print the session records (JSON list)")
    m = sub.add_parser("manifest", help="print one session's manifest (JSON)")
    m.add_argument("session", nargs="?", default="latest")
    m.add_argument("--margin", type=float, default=DEFAULT_MARGIN_S,
                   help="seconds added before and after the session")
    args = ap.parse_args(argv)
    with open(os.environ.get("DRONE_LOGS_SOURCES", DEFAULT_SOURCES)) as f:
        cfg = json.load(f)
    sessions = load_sessions(cfg["sessions_dir"])
    if args.cmd == "sessions":
        json.dump(sessions, sys.stdout, indent=1)
    else:
        json.dump(manifest(cfg, find(sessions, args.session), args.margin), sys.stdout, indent=1)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
