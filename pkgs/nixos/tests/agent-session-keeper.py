"""Integration regression for native fork launch/restore, using real tmux.

Run with KEEPER_RUN and KEEPER_RESTORE pointing to the built Nix scripts.
Agent stubs report native IDs but never contact a provider.
"""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import uuid

SOURCE = "11111111-1111-1111-1111-111111111111"
CHILD = "22222222-2222-2222-2222-222222222222"


class KeeperForkTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="keeper-test-", dir=os.environ.get("TEST_DATA_DIR"))
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.socket = "keeper-test-" + uuid.uuid4().hex[:8]
        self.state = Path.home() / ".local/state/agent-sessions" / self.socket
        self.addCleanup(lambda: shutil.rmtree(self.state, ignore_errors=True))
        self.addCleanup(lambda: self.tmux("kill-server", check=False))
        stub = '''import json, os, pathlib, sys, time
args = sys.argv[1:]
root = pathlib.Path(os.environ["TEST_SESSION_DIR"])
with (root / "calls.jsonl").open("a") as f:
    f.write(json.dumps(args) + "\\n")
if os.environ.get("TEST_FAIL"):
    sys.exit(1)
id = "22222222-2222-2222-2222-222222222222"
if pathlib.Path(sys.argv[0]).name == "claude":
    pathlib.Path(os.environ["AGENT_SESSION_ID_FILE"]).write_text(id)
else:
    lock = root / "thread-writer-locks" / (id + ".lock")
    lock.parent.mkdir(exist_ok=True)
    handle = lock.open("w")
time.sleep(120)
'''
        for agent in ("claude", "codex"):
            script = self.root / agent
            script.write_text("#!" + sys.executable + "\n" + stub)
            script.chmod(0o755)
        launcher = self.root / "launch"
        launcher.write_text("#!" + sys.executable + '''
import json, os, sys
os.environ["AGENT_SESSION_ARGS"] = json.dumps(sys.argv[1:])
os.execv(os.environ["KEEPER_RUN"], [os.environ["KEEPER_RUN"], sys.argv[2]])
''')
        launcher.chmod(0o755)
        self.launcher = str(launcher)
        self.env = {**os.environ, "PATH": str(self.root) + ":" + os.environ["PATH"],
                    "TEST_SESSION_DIR": str(self.root), "TMPDIR": str(self.root)}

    def tmux(self, *args, check=True):
        return subprocess.run(["tmux", "-L", self.socket, *args], check=check,
                              capture_output=True, text=True, env=getattr(self, "env", None))

    def wait_for(self, predicate):
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            try:
                result = predicate()
                if result:
                    return result
            except (FileNotFoundError, json.JSONDecodeError, subprocess.CalledProcessError):
                pass
            time.sleep(.1)
        self.fail("Timed out; pane: " + self.tmux("capture-pane", "-p", check=False).stdout)

    def launch(self, agent, fail=False):
        self.name = "test-" + agent
        self.record = self.state / (self.name + ".json")
        args = ["new-session", "-d", "-s", self.name,
                "-e", "AGENT_FORK_ID=" + SOURCE, "-e", "AGENT_FORK_PARENT=main",
                "-e", "AGENT_FORK_TITLE=Costs\\;", "-e", "AGENT_FORK_PROMPT=Explore costs"]
        if fail:
            args += ["-e", "TEST_FAIL=1"]
        self.tmux(*args, self.launcher, str(self.root), agent)

    def test_both_forks_record_child_and_restore_without_reforking(self):
        for agent in ("claude", "codex"):
            with self.subTest(agent=agent):
                self.launch(agent)
                record = self.wait_for(lambda: json.loads(self.record.read_text()))
                self.assertEqual(record["agent_id"], CHILD)
                self.assertEqual(record["options"]["@parent"], "main")
                self.assertEqual(record["options"]["@title"], "Costs;")
                self.assertEqual(record["options"]["@fork_state"], "ready")
                call = json.loads((self.root / "calls.jsonl").read_text().splitlines()[-1])
                if agent == "claude":
                    self.assertEqual(call[:3], ["--resume", SOURCE, "--fork-session"])
                else:
                    self.assertEqual(call[:2], ["fork", SOURCE])
                self.assertEqual(call[-1], "Explore costs")
                self.tmux("kill-session", "-t", self.name)
                subprocess.run([os.environ["KEEPER_RESTORE"], self.socket, "/dev/null", self.launcher],
                               env=self.env, check=True, capture_output=True)
                self.wait_for(lambda: self.record.exists())
                call = json.loads((self.root / "calls.jsonl").read_text().splitlines()[-1])
                self.assertEqual(call[:2], ["--resume" if agent == "claude" else "resume", CHILD])
                self.assertNotIn("--fork-session", call)
                title = lambda: self.tmux("show-option", "-v", "-t", self.name, "@title").stdout.strip()
                self.wait_for(lambda: title() == "Costs;")
                self.assertNotIn(SOURCE, call)
                self.tmux("kill-session", "-t", self.name)
                self.record.unlink(missing_ok=True)

    def test_start_prompt_opens_a_new_conversation_once(self):
        for agent in ("claude", "codex"):
            with self.subTest(agent=agent):
                self.name = "test-start-" + agent
                self.record = self.state / (self.name + ".json")
                self.tmux("new-session", "-d", "-s", self.name,
                          "-e", "AGENT_START_PROMPT=About\nthis passage",
                          self.launcher, str(self.root), agent)
                self.wait_for(lambda: json.loads(self.record.read_text())["agent_id"] == CHILD)
                call = json.loads((self.root / "calls.jsonl").read_text().splitlines()[-1])
                self.assertEqual(call[-1], "About\nthis passage")
                self.tmux("kill-session", "-t", self.name)
                subprocess.run([os.environ["KEEPER_RESTORE"], self.socket, "/dev/null", self.launcher],
                               env=self.env, check=True, capture_output=True)
                self.wait_for(lambda: self.record.exists())
                call = json.loads((self.root / "calls.jsonl").read_text().splitlines()[-1])
                self.assertEqual(call[:2], ["--resume" if agent == "claude" else "resume", CHILD])
                self.assertNotIn("About\nthis passage", call)
                self.tmux("kill-session", "-t", self.name)
                self.record.unlink(missing_ok=True)

    def test_failed_exploration_resume_does_not_start_fresh(self):
        self.name = "test-resume"
        self.record = self.state / (self.name + ".json")
        self.tmux("new-session", "-d", "-s", self.name,
                  "-e", "AGENT_RESUME_ID=" + CHILD, "-e", "AGENT_STRICT_RESUME=1",
                  "-e", "TEST_FAIL=1", self.launcher, str(self.root), "claude")
        self.wait_for(lambda: self.tmux("show-option", "-v", "-t", self.name, "@fork_state").stdout.strip() == "failed")
        self.assertFalse(self.record.exists())
        calls = (self.root / "calls.jsonl").read_text().splitlines()
        self.assertEqual(len(calls), 1)
        self.assertEqual(json.loads(calls[0])[:2], ["--resume", CHILD])

    def test_failed_fork_is_visible_and_never_falls_back_to_blank(self):
        self.launch("claude", fail=True)
        self.wait_for(lambda: self.tmux("show-option", "-v", "-t", self.name, "@fork_state").stdout.strip() == "failed")
        self.assertFalse(self.record.exists())
        self.assertEqual(len((self.root / "calls.jsonl").read_text().splitlines()), 1)


if __name__ == "__main__":
    unittest.main()
