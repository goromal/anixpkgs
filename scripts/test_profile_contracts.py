#!/usr/bin/env python3
"""Profile behavior contracts, including negative service and schema checks.

Run with the repository's NIXOS_VERSION channel. Package defaults resolve to
this checkout during the suite; dependencies.nix is restored exactly afterward.
"""

import contextlib
import io
import json
import os
import subprocess
import sys
import threading
import time
import unittest
from concurrent.futures import Future, ThreadPoolExecutor

from smoke_test_profiles import (
    NIXOS_DIR,
    NIXOS_STATE,
    REPO_ROOT,
    _LocalBuildPatch,
    eval_config,
)


COMMON = {
    "agent_ui",
    "anix-upgrade-ui",
    "metricsNode",
    "nginx",
    "orchestrator_ui",
    "orchestratord",
    "rankserver",
    "stampserver",
}
PERSONAL = COMMON | {"folio-backend", "homeVpnNode", "sunset", "sunshine"}
ATS = COMMON | {
    "assistant_ui",
    "authui",
    "budget_ui",
    "disciple",
    "folio-backend",
    "intake_ui",
    "la-quiz-web",
    "mailNode",
    "mail_ui",
    "navidrome-ats",
    "notes-wiki",
    "plexNode",
    "tacticald",
    "tasks_ui",
    "tester",
    "vdlserver",
    "vikunja-ats",
    "z-pages",
}
JETPACK = COMMON | {"brom", "comfyui", "launchpad", "vdlserver"}


def fixture(profile, extra=""):
    return f"""
    {{ lib, ... }}: {{
      imports = [ {NIXOS_DIR}/profiles/{profile}.nix ];
      machines.base.nixosState = "{NIXOS_STATE}";
      networking.hostName = "profile-test";
      fileSystems."/" = {{ device = "none"; fsType = "tmpfs"; }};
      boot.loader.systemd-boot.enable = lib.mkForce false;
      {extra}
    }}
    """


# Each NixOS evaluation peaks at a few GB, so at most PROFILE_TEST_JOBS run at
# once however many tests are in flight.
EVAL_SLOTS = threading.BoundedSemaphore(int(os.environ.get("PROFILE_TEST_JOBS", "3")))


def _bounded_run(*args, **kwargs):
    with EVAL_SLOTS:
        return subprocess.run(*args, **kwargs)


def evaluate(configuration):
    return _bounded_run(
        [
            "nix",
            "eval",
            "--impure",
            "--json",
            "--expr",
            f"import {REPO_ROOT}/scripts/profile_snapshot.nix "
            f"{{ configuration = {configuration}; }}",
        ],
        env={
            **os.environ,
            "NIXPKGS_ALLOW_UNFREE": "1",
            "NIXPKGS_ALLOW_INSECURE": "1",
            "NIXPKGS_ALLOW_UNSUPPORTED_SYSTEM": "1",
        },
        capture_output=True,
        text=True,
        timeout=300,
    )


def evaluate_flake(machine):
    return _bounded_run(
        [
            "nix",
            "eval",
            "--impure",
            "--json",
            "--expr",
            f'import {REPO_ROOT}/scripts/profile_snapshot.nix '
            f'{{ evaluated = (builtins.getFlake "{REPO_ROOT}").nixosConfigurations.{machine}; }}',
        ],
        env={
            **os.environ,
            "NIXPKGS_ALLOW_UNFREE": "1",
            "NIXPKGS_ALLOW_INSECURE": "1",
            "NIXPKGS_ALLOW_UNSUPPORTED_SYSTEM": "1",
        },
        capture_output=True,
        text=True,
        timeout=300,
    )


class ProfileContracts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        patch = _LocalBuildPatch()
        patch.__enter__()
        cls.addClassCleanup(patch.__exit__, None, None, None)
        cls.snapshots = {}
        cls.snapshots_lock = threading.Lock()

    def _memoized(self, key, run):
        """Evaluate once per key, even when tests run concurrently."""
        with self.snapshots_lock:
            future = self.snapshots.get(key)
            owner = future is None
            if owner:
                future = self.snapshots[key] = Future()
        if owner:
            try:
                future.set_result(run())
            except BaseException as error:
                future.set_exception(error)
        result = future.result()
        self.assertEqual(result.returncode, 0, result.stderr[-6000:])
        snapshot = json.loads(result.stdout)
        self.assertEqual(snapshot["failedAssertions"], [])
        return snapshot

    def prefetch(self, *snapshots):
        """Start memoized evaluations concurrently; callers assert on them later."""
        with ThreadPoolExecutor(len(snapshots)) as pool:
            for snapshot in snapshots:
                pool.submit(snapshot)

    def snapshot(self, configuration):
        return self._memoized(configuration, lambda: evaluate(configuration))

    def flake_snapshot(self, machine):
        return self._memoized(f"flake:{machine}", lambda: evaluate_flake(machine))

    def rejected(self, configuration, message):
        result = evaluate(configuration)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn(message, result.stderr)

    def test_profile_service_sets(self):
        for profile, expected in [
            ("workstation", set()),
            ("personal", PERSONAL),
            ("ats", ATS),
        ]:
            with self.subTest(profile=profile):
                snapshot = self.snapshot(fixture(profile))
                self.assertEqual(set(snapshot["enabledServices"]), expected)

    def test_concrete_machine_service_sets(self):
        machines = [
            ("personal-inspiron", PERSONAL),
            ("personal-panasonic", PERSONAL),
            ("personal-dell", PERSONAL | {"launchpad", "comfyui", "ollama"}),
            ("ats-alderlake", ATS),
            ("ats-pi", ATS),
        ]
        flake_machines = ["jetson-orin-nx", "jetson-orin-agx"]
        self.prefetch(
            *(
                lambda name=name: self.snapshot(f"{NIXOS_DIR}/configurations/{name}.nix")
                for name, _ in machines
            ),
            *(lambda machine=machine: self.flake_snapshot(machine) for machine in flake_machines),
        )
        for name, expected in machines:
            with self.subTest(machine=name):
                snapshot = self.snapshot(f"{NIXOS_DIR}/configurations/{name}.nix")
                self.assertEqual(set(snapshot["enabledServices"]), expected)
                self.assertEqual(
                    snapshot["jobs"].count("launchpad-sync"),
                    1 if "launchpad" in expected else 0,
                )

        for machine in flake_machines:
            with self.subTest(machine=machine):
                snapshot = self.flake_snapshot(machine)
                self.assertEqual(set(snapshot["enabledServices"]), JETPACK)
                self.assertEqual(snapshot["jobs"].count("launchpad-sync"), 1)
                self.assertIn("vdlserver", snapshot["units"])
                self.assertIn("/videodl/", snapshot["routes"][f"{machine}.local"])

    def test_workstation_has_agents_without_web_server(self):
        snapshot = self.snapshot(fixture("workstation"))
        self.assertEqual(snapshot["frameworks"], ["claude"])
        self.assertTrue(snapshot["claudePlugins"])
        self.assertNotIn("agent-ui", snapshot["units"])
        self.assertNotIn("agent-ui-terminal", snapshot["units"])
        self.assertNotIn("nginx", snapshot["units"])
        self.assertFalse({80, 443} & set(snapshot["tcpPorts"]))
        self.assertFalse(any(snapshot["routes"].values()))
        self.assertEqual(snapshot["webServices"], [])

    def test_agent_ui_brings_its_dependencies(self):
        snapshot = self.snapshot(
            fixture(
                "workstation",
                """
          machines.features.agentUi.enable = lib.mkForce true;
          machines.features.development.enable = lib.mkForce false;
        """,
            )
        )
        self.assertEqual(set(snapshot["enabledServices"]), {"agent_ui", "nginx"})
        self.assertTrue(
            {"agent-ui", "agent-ui-terminal", "nginx"} <= set(snapshot["units"])
        )
        self.assertTrue({80, 443} <= set(snapshot["tcpPorts"]))
        self.assertIn("/agents/", snapshot["routes"]["profile-test.local"])

    def test_disabled_orchestrator_has_no_jobs_or_timers(self):
        snapshot = self.snapshot(
            fixture(
                "personal",
                """
          machines.features.orchestrator.enable = lib.mkForce false;
        """,
            )
        )
        self.assertTrue(snapshot["jobs"])
        for name in snapshot["jobs"] + [
            "weekly-orchestratord-restart",
            "orchestratord",
            "orchestrator-blacklist-migrate",
        ]:
            self.assertNotIn(name, snapshot["units"])
            self.assertNotIn(name, snapshot["timers"])
        self.assertNotIn("orchestrator_ui", snapshot["enabledServices"])
        self.assertFalse(
            any("/var/lib/orchestrator/blacklist.d" in rule for rule in snapshot["tmpfiles"])
        )
        for name in snapshot["jobs"]:
            self.assertNotIn(f"{name} Logs", snapshot["jobPanels"])

    def test_orchestrator_blacklist_is_host_local(self):
        snapshot = self.snapshot(fixture("personal"))
        self.assertIn(
            "d /var/lib/orchestrator/blacklist.d 0775 andrew dev -",
            snapshot["tmpfiles"],
        )
        self.assertFalse(any("/configs/" in rule for rule in snapshot["tmpfiles"]))
        self.assertIn("orchestrator-blacklist-migrate", snapshot["units"])

    def test_determinate_preserves_mutable_netrc(self):
        snapshot = self.snapshot(fixture("workstation"))
        determinate = json.loads(snapshot["determinateConfig"])
        self.assertEqual(
            determinate["authentication"]["additionalNetrcSources"],
            ["/etc/nix/netrc"],
        )
        self.assertIn("f /etc/nix/netrc 0600 root root -", snapshot["tmpfiles"])

    def test_gpu_support_does_not_start_applications(self):
        snapshot = self.snapshot(
            fixture(
                "workstation",
                """
          machines.features.gpu.enable = lib.mkForce true;
          services.xserver.videoDrivers = [ "nvidia" ];
          hardware.nvidia.open = false;
        """,
            )
        )
        self.assertTrue(snapshot["cuda"])
        self.assertEqual(snapshot["enabledServices"], [])
        self.assertFalse(
            {"launchpad", "comfyui", "cozy", "nginx"} & set(snapshot["units"])
        )

    def test_applications_can_be_selected_independently(self):
        for feature, service in [
            ("notebooks", "launchpad"),
            ("imageGeneration", "comfyui"),
        ]:
            with self.subTest(feature=feature):
                snapshot = self.snapshot(
                    fixture(
                        "workstation",
                        f"""
                  machines.features.{feature}.enable = lib.mkForce true;
                """,
                    )
                )
                self.assertEqual(set(snapshot["enabledServices"]), {service, "nginx"})

    def test_ats_can_disable_file_servers(self):
        snapshot = self.snapshot(
            fixture(
                "ats",
                """
          machines.features.fileServers.enable = lib.mkForce false;
        """,
            )
        )
        self.assertEqual(
            set(snapshot["enabledServices"]), ATS - {"rankserver", "stampserver"}
        )
        self.assertFalse({"rankserver", "stampserver"} & set(snapshot["units"]))

    def test_recreation_does_not_require_game_streaming(self):
        snapshot = self.snapshot(
            fixture(
                "personal",
                """
          machines.features.gameStreaming.enable = lib.mkForce false;
        """,
            )
        )
        self.assertTrue(snapshot["features"]["recreation"])
        self.assertEqual(
            set(snapshot["enabledServices"]), PERSONAL - {"sunshine", "sunset"}
        )

    def test_folio_roles_and_structured_ports(self):
        hub = self.snapshot(fixture("ats"))
        spoke = self.snapshot(fixture("personal"))
        self.assertTrue(hub["folioHub"])
        self.assertFalse(hub["folioDesktop"])
        self.assertFalse(spoke["folioHub"])
        self.assertTrue(spoke["folioDesktop"])
        for snapshot in [hub, spoke]:
            for service in snapshot["webServices"]:
                if service["path"] == "#":
                    self.assertIsInstance(service["port"], int)

    def test_app_state_gates_units_and_backups(self):
        ats = self.snapshot(fixture("ats"))
        self.assertEqual(
            set(ats["appState"]),
            {"authui", "disciple", "folio", "gmail", "goromail", "la-quiz-web", "navidrome", "tacticald", "tester", "vikunja", "wiki"},
        )
        for name, entry in ats["appState"].items():
            self.assertEqual(
                ats["restoreRequiredBy"][f"anix-state-restore-{name}"], entry["units"], name
            )
            self.assertIn(entry["backupJobName"], ats["jobs"])
        backups = {
            job["execStartPre"]: job for job in ats["jobScripts"] if "anix-state" in str(job)
        }
        self.assertEqual(len(backups), len(ats["appState"]))
        self.assertTrue(all("anix-state snapshot" in pre for pre in backups))
        self.assertIn({"dir": "configs"}, ats["freshnessTargets"])
        self.assertIn({"dir": "data", "subdir": "tester"}, ats["freshnessTargets"])
        self.assertIn({"dir": "wiki"}, ats["freshnessTargets"])
        self.assertNotIn({"dir": "data", "subdir": "gmail", "sqlite": []}, ats["drillTargets"])
        self.assertIn({"dir": "data", "subdir": "vikunja", "sqlite": ["vikunja.db"]}, ats["drillTargets"])
        self.assertLessEqual({"backup_freshness", "restore_drill"}, set(ats["bitdChecks"]))

        spoke = self.snapshot(fixture("personal"))
        self.assertEqual(set(spoke["appState"]), {"budgets", "folio"})
        self.assertEqual(spoke["appState"]["folio"]["subdir"], "folio/profile-test")
        self.assertEqual(spoke["appState"]["folio"]["liveDir"], "/var/lib/folio")

        # Restores still guard a machine whose orchestrator (and so its
        # backups) is off, but nothing reports on backups that cannot run.
        offline = self.snapshot(
            fixture("personal", "machines.features.orchestrator.enable = lib.mkForce false;")
        )
        self.assertIn("anix-state-restore-folio", offline["units"])
        self.assertNotIn("folio-backup", offline["units"])
        self.assertNotIn("backup_freshness", offline["bitdChecks"])

        workstation = self.snapshot(fixture("workstation"))
        self.assertEqual(workstation["appState"], {})
        self.assertEqual(workstation["restoreRequiredBy"], {})

    def test_cloud_directories_are_compared(self):
        ats = self.snapshot(fixture("ats"))
        names = {"sync_configs", "sync_secrets", "sync_data", "sync_wiki"}
        self.assertEqual(set(ats["syncChecks"]), names)
        self.assertLessEqual(names | {"home_coverage"}, set(ats["bitdChecks"]))
        # Each machine edits and pushes only its own list.
        self.assertRegex(ats["homeCoverage"]["ignore_file"], r"/configs/home-coverage/[^/]+/ignore\.txt$")

        partial = self.snapshot(
            fixture(
                "workstation",
                """machines.base.cloudDirs = lib.mkForce [ {
                  name = "data"; cloudname = "box:data"; dirname = "data";
                  syncCheck = false; syncCheckSubdirs = [ "3D/scans" ];
                } ];""",
            )
        )
        self.assertEqual(set(partial["syncChecks"]), {"sync_data_3D_scans"})
        check = partial["syncChecks"]["sync_data_3D_scans"]
        self.assertEqual(check["remote"], "box:data/3D/scans")
        self.assertTrue(check["local"].endswith("/data/3D/scans"))
        self.assertEqual(check["rcrsync_args"], "data 3D/scans")

    def test_agent_ui_requires_a_framework(self):
        result = evaluate(
            fixture(
                "workstation",
                """
          machines.features.agentUi.enable = lib.mkForce true;
          machines.features.agents.frameworks = lib.mkForce [];
        """,
            )
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(
            "Agent UI requires",
            "\n".join(json.loads(result.stdout)["failedAssertions"]),
        )

    def test_misspelled_job_field_is_rejected(self):
        self.rejected(
            fixture(
                "workstation",
                """
          machines.features.orchestrator.jobs = [{
            name = "probe"; jobShellScript = "/unused";
            timerCfg.OnCalendar = "daily";
            logTag = [ "typo" ];
          }];
        """,
            ),
            "logTag",
        )

    def test_missing_feature_choice_is_rejected(self):
        self.rejected(
            f"""
          {{ lib, ... }}: {{
            imports = [ {NIXOS_DIR}/pc-base.nix ];
            machines.base = {{ nixosState = "{NIXOS_STATE}"; machineType = "x86_linux"; cloudDirs = []; }};
            machines.features = (lib.mapAttrs (_: _: {{ enable = false; }})
              (builtins.removeAttrs (import {NIXOS_DIR}/features/catalog.nix) [ "agentUi" ]))
              // {{ agents.frameworks = []; }};
          }}
        """,
            "machines.features.agentUi.enable",
        )

    def test_false_assertions_are_reported(self):
        configuration = fixture(
            "workstation",
            """
          assertions = [{ assertion = false; message = "profile-contract-probe"; }];
        """,
        )
        result = evaluate(configuration)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(
            "profile-contract-probe", json.loads(result.stdout)["failedAssertions"]
        )
        with contextlib.redirect_stdout(io.StringIO()):
            ok, _ = eval_config(configuration, "intentional failure")
        self.assertFalse(ok)


def run_concurrently():
    """Run every test method at once on threads; the work is in nix subprocesses.

    EVAL_SLOTS bounds the concurrent evaluations. Results print in test order
    once all have finished.
    """
    tests = list(unittest.defaultTestLoader.loadTestsFromTestCase(ProfileContracts))

    def run(test):
        result = unittest.TestResult()
        start = time.monotonic()
        test(result)
        result.elapsed = time.monotonic() - start
        return result

    ProfileContracts.setUpClass()
    try:
        with ThreadPoolExecutor(len(tests)) as pool:
            results = list(pool.map(run, tests))
    finally:
        ProfileContracts.doClassCleanups()

    problems = []
    for test, result in zip(tests, results):
        failed = result.failures + result.errors
        print(f"{test.id()} ... {'FAIL' if failed else 'ok'} ({result.elapsed:.1f}s)")
        problems.extend(failed)
    for test, trace in problems:
        print(f"\n{'=' * 70}\nFAIL: {test}\n{'-' * 70}\n{trace}")
    print(f"\nRan {len(tests)} tests: {'FAILED' if problems else 'OK'}")
    return not problems


if __name__ == "__main__":
    sys.exit(0 if run_concurrently() else 1)
