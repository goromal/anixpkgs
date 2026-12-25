import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent))

from devshellctl import WorkspaceError, WorkspaceManager, parse_devrc


class WorkspaceManagerTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = Path(self.temporary.name)
        self.dev = self.root / "dev"
        self.devrc = self.root / "devrc"
        self.history = self.root / "devhist"
        self.devrc.write_text(
            f"dev_dir = {self.dev}\n"
            f"data_dir = {self.root / 'data'}\n"
            "[repo] = git@example/repo\n"
            "<helper> = scripts/helper\n"
            "alpha = repo helper\n",
            encoding="utf-8",
        )
        self.repo = self.dev / "alpha" / "sources" / "repo"
        self.repo.mkdir(parents=True)
        subprocess.run(
            ["git", "init", "-b", "master", self.repo], check=True, capture_output=True
        )
        subprocess.run(
            ["git", "-C", self.repo, "config", "user.email", "test@example.com"],
            check=True,
        )
        subprocess.run(
            ["git", "-C", self.repo, "config", "user.name", "Test"], check=True
        )
        (self.repo / "README").write_text("test\n", encoding="utf-8")
        subprocess.run(["git", "-C", self.repo, "add", "README"], check=True)
        subprocess.run(
            ["git", "-C", self.repo, "commit", "-m", "initial"],
            check=True,
            capture_output=True,
        )
        self.manager = WorkspaceManager(
            self.devrc,
            self.history,
            parse_script=str(Path(__file__).parent.parent / "parseWorkspace.py"),
        )

    def tearDown(self):
        self.temporary.cleanup()

    def test_parse_and_list(self):
        config = parse_devrc(self.devrc)
        self.assertEqual(config["workspaces"], {"alpha": ["repo", "helper"]})
        self.assertEqual(self.manager.list()[0]["name"], "alpha")

    def test_status_handles_repository_without_commits(self):
        empty = self.dev / "alpha" / "sources" / "fresh"
        subprocess.run(
            ["git", "init", "-b", "main", empty], check=True, capture_output=True
        )
        (empty / "notes").write_text("draft\n", encoding="utf-8")
        repos = {repo["name"]: repo for repo in self.manager.status("alpha")["repositories"]}
        self.assertEqual(repos["fresh"]["branch"], "main")
        self.assertEqual(repos["fresh"]["head"], "")
        self.assertFalse(repos["fresh"]["clean"])
        self.assertEqual(repos["repo"]["branch"], "master")
        self.assertEqual(self.manager.save_branch("alpha", "fresh")["branch"], "main")

    def test_status_reports_detached_head(self):
        subprocess.run(
            ["git", "-C", self.repo, "checkout", "-q", "--detach"], check=True
        )
        repo = self.manager.status("alpha")["repositories"][0]
        self.assertEqual(repo["branch"], "HEAD")
        self.assertEqual(len(repo["head"]), 40)

    def test_status_reports_repository(self):
        status = self.manager.status("alpha")
        repo = status["repositories"][0]
        self.assertEqual(repo["branch"], "master")
        self.assertTrue(repo["clean"])
        self.assertIsNone(repo["upstream"])
        self.assertTrue(repo["local"])

    def test_save_and_create_branch(self):
        self.manager.save_branch("alpha", "repo")
        history = json.loads(self.history.read_text(encoding="utf-8"))
        self.assertEqual(history["alpha"]["repo"]["branch"], "master")
        self.manager.create_branch("alpha", "repo", "dev/test")
        self.assertEqual(
            self.manager.status("alpha")["repositories"][0]["branch"], "dev/test"
        )

    def _add_origin(self):
        origin = self.root / "origin.git"
        subprocess.run(
            ["git", "init", "--bare", "-b", "master", origin],
            check=True,
            capture_output=True,
        )
        subprocess.run(
            ["git", "-C", self.repo, "remote", "add", "origin", str(origin)], check=True
        )
        subprocess.run(
            ["git", "-C", self.repo, "push", "-u", "origin", "master"],
            check=True,
            capture_output=True,
        )
        return origin

    def _git(self, *args):
        return subprocess.run(
            ["git", "-C", self.repo, *args],
            check=True,
            capture_output=True,
            text=True,
        ).stdout

    def test_checkout_stashes_dirty_repository(self):
        self._add_origin()
        (self.repo / "README").write_text("dirty\n", encoding="utf-8")

        result = self.manager.checkout("alpha", "repo", "master")

        self.assertTrue(result["stashed"])
        self.assertEqual((self.repo / "README").read_text(encoding="utf-8"), "test\n")
        self.assertIn("devshellctl autostash", self._git("stash", "list"))

    def test_checkout_leaves_clean_repository_unstashed(self):
        self._add_origin()

        result = self.manager.checkout("alpha", "repo", "master")

        self.assertFalse(result["stashed"])
        self.assertEqual(self._git("stash", "list"), "")

    def test_rebase_push_accepts_dirty_repository(self):
        self._add_origin()
        (self.repo / "README").write_text("dirty\n", encoding="utf-8")

        self.manager.rebase_push("alpha", "repo")

        self.assertEqual((self.repo / "README").read_text(encoding="utf-8"), "dirty\n")

    def test_nuke_reclones_repository(self):
        self._add_origin()
        (self.repo / "README").write_text("dirty\n", encoding="utf-8")
        (self.repo / "junk").write_text("junk\n", encoding="utf-8")

        self.manager.nuke("alpha", "repo")

        self.assertFalse((self.repo / "junk").exists())
        self.assertEqual((self.repo / "README").read_text(encoding="utf-8"), "test\n")
        self.assertEqual(
            self.manager.status("alpha")["repositories"][0]["branch"], "master"
        )

    def test_nuke_requires_a_remote(self):
        with self.assertRaisesRegex(WorkspaceError, "no remote URL"):
            self.manager.nuke("alpha", "repo")
        self.assertTrue((self.repo / "README").exists())

    def test_status_remembers_cloned_repository(self):
        cloned = self.dev / "alpha" / "sources" / "cloned"
        subprocess.run(
            ["git", "init", "-b", "main", cloned], check=True, capture_output=True
        )
        subprocess.run(
            ["git", "-C", cloned, "remote", "add", "origin", "git@example/cloned"],
            check=True,
        )
        repos = {repo["name"]: repo for repo in self.manager.status("alpha")["repositories"]}
        self.assertTrue(repos["cloned"]["configured"])
        config = parse_devrc(self.devrc)
        self.assertEqual(config["repositories"]["cloned"], "git@example/cloned")
        self.assertEqual(config["workspaces"]["alpha"], ["repo", "helper", "cloned"])

    def test_status_leaves_remoteless_repository_unconfigured(self):
        fresh = self.dev / "alpha" / "sources" / "fresh"
        subprocess.run(
            ["git", "init", "-b", "main", fresh], check=True, capture_output=True
        )
        repos = {repo["name"]: repo for repo in self.manager.status("alpha")["repositories"]}
        self.assertFalse(repos["fresh"]["configured"])
        self.assertNotIn("fresh", parse_devrc(self.devrc)["repositories"])

    def test_status_adds_known_repository_to_workspace(self):
        with self.devrc.open("a", encoding="utf-8") as devrc:
            devrc.write("beta = helper\n")
        other = self.dev / "beta" / "sources" / "repo"
        subprocess.run(
            ["git", "init", "-b", "main", other], check=True, capture_output=True
        )
        self.manager.status("beta")
        config = parse_devrc(self.devrc)
        self.assertEqual(config["workspaces"]["beta"], ["helper", "repo"])
        self.assertEqual(config["repositories"]["repo"], "git@example/repo")

    def test_add_source_reports_failed_clone(self):
        # Workspace setup succeeds even when a source cannot be cloned.
        self.manager.devshell_command = "true"
        with self.assertRaisesRegex(WorkspaceError, "Could not clone gone"):
            self.manager.add_source("alpha", "gone", "git@example/gone")

    def test_add_source_accepts_present_repository(self):
        self.manager.devshell_command = "true"
        result = self.manager.add_source("alpha", "repo")
        self.assertEqual(result["message"], "Added repository repo to alpha")

    def test_rejects_unsafe_names(self):
        with self.assertRaisesRegex(WorkspaceError, "Invalid workspace"):
            self.manager.status("../alpha")
        with self.assertRaisesRegex(WorkspaceError, "Invalid repository"):
            self.manager.save_branch("alpha", "../repo")


if __name__ == "__main__":
    unittest.main()
