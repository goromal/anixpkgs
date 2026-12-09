"""drone-logs: list a drone's flight sessions and pull one session's logs.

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
"""
import argparse
import json
import os
import shlex
import subprocess
import sys


def ssh(host, *args):
    cmd = ["ssh", host, shlex.join(["drone-logs-index", *args])]
    try:
        return subprocess.run(cmd, check=True, capture_output=True, text=True).stdout
    except subprocess.CalledProcessError as e:
        raise SystemExit(f"{' '.join(cmd)}: {e.stderr.strip() or e}")


def duration(record):
    from .index import parse_utc
    if not record.get("disarmed_utc"):
        return "in progress"
    s = int(parse_utc(record["disarmed_utc"]) - parse_utc(record["armed_utc"]))
    return f"{s // 60}m{s % 60:02d}s"


def sessions(host):
    records = json.loads(ssh(host, "sessions"))
    if not records:
        print("no flight sessions recorded")
        return
    for r in records:
        print(f"{r['id']:22s} {r['armed_utc']}  {duration(r):>11s}  {r.get('closed_by') or ''}")


def pull(host, session, out_dir, margin):
    m = json.loads(ssh(host, "manifest", session, "--margin", str(margin)))
    sid = m["session"]["id"]
    dest = os.path.join(out_dir, sid)
    os.makedirs(os.path.join(dest, "configs"), exist_ok=True)
    with open(os.path.join(dest, "manifest.json"), "w") as f:
        json.dump(m, f, indent=1)
    for name, c in m["configs"].items():
        if "content" in c:
            with open(os.path.join(dest, "configs", name), "w") as f:
                f.write(c["content"])
    total = 0
    for name, src in m["sources"].items():
        files = src["files"]
        total += len(files)
        print(f"{name}: {len(files)} file(s) from {src['path']}", flush=True)
        if not files:
            continue
        target = os.path.join(dest, name)
        os.makedirs(target, exist_ok=True)
        subprocess.run(["rsync", "-a", "--partial", "--info=progress2", "--files-from=-",
                        f"{host}:{src['path'].rstrip('/')}/", target + "/"],
                       input="\n".join(files) + "\n", text=True, check=True)
    print(f"session {sid}: {total} file(s) in {dest}")


def main(argv=None):
    ap = argparse.ArgumentParser(prog="drone-logs", description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("sessions", help="list the drone's flight sessions")
    s.add_argument("host")
    p = sub.add_parser("pull", help="pull one session's logs")
    p.add_argument("host")
    p.add_argument("session", nargs="?", default="latest")
    p.add_argument("-o", "--out", default="flights", help="destination directory [flights]")
    p.add_argument("--margin", type=float, default=30.0,
                   help="seconds added before and after the session [30]")
    args = ap.parse_args(argv)
    try:
        if args.cmd == "sessions":
            sessions(args.host)
        else:
            pull(args.host, args.session, args.out, args.margin)
    except subprocess.CalledProcessError as e:
        sys.exit(e.returncode)


if __name__ == "__main__":
    main()
