# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Exercise the portable guard without launching either program."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
GUARD = ROOT / "tools" / "linux_privacy.py"
LAUNCHER = "JAM Network Watchdog.bat"


class Privacy(unittest.TestCase):
    def setUp(self):
        space = tempfile.TemporaryDirectory()
        self.addCleanup(space.cleanup)
        self.root = Path(space.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_") and k != "LOCALAPPDATA"}
        self.env.update(XDG_CONFIG_HOME=space.name, XDG_DATA_HOME=space.name,
                        GIT_CONFIG_GLOBAL=str(self.root / "empty"), GIT_CONFIG_NOSYSTEM="1")
        self.git("init", "-b", "main")
        self.git("config", "user.name", "JramJAM")
        self.git("config", "user.email", "49222146+JramJAM@users.noreply.github.com")
        (self.repo / LAUNCHER).write_bytes((ROOT / LAUNCHER).read_bytes())
        self.git("add", LAUNCHER)
        self.git("commit", "-m", "Start fixture")

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.repo, env=self.env,
                                       stderr=subprocess.PIPE).decode().strip()

    def check(self, allowed, *options):
        result = subprocess.run([sys.executable, "-I", "-B", GUARD, *(options or ["--staged"])],
                                cwd=self.repo, env=self.env, capture_output=True)
        self.assertEqual(allowed, result.returncode == 0)
        self.assertNotIn(b"fixture-node", result.stderr + result.stdout)

    def test_profile_and_paths(self):
        self.check(True)
        profile = self.root / "NetworkWatchdog"
        profile.mkdir()
        local = profile / "settings.json"
        local.write_text(json.dumps(dict(TARGETS="fixture-node.invalid", CLOSE_APPS=["fixture-window.exe"])))
        for text in ("fixture-node.invalid", "fixture-window", ".".join(("192", "168", "3", "4")),
                     "ghp_" + "a" * 36, "/" + "home/user/file", json.dumps(dict(TARGETS="example"))):
            (self.repo / "notes").write_text(text)
            self.git("add", "notes")
            self.check(False)
        (self.repo / "notes").write_text("ordinary")
        self.git("add", "notes")
        self.check(True)
        local.write_text("{")
        self.check(False)

    def test_defaults_and_images(self):
        image = self.repo / "new.png"
        image.write_bytes(b"image")
        self.git("add", image.name)
        self.check(False)
        self.git("restore", "--staged", image.name)
        path = self.repo / LAUNCHER
        path.write_bytes(path.read_bytes().replace(b"DRY_RUN = $true", b"DRY_RUN = $false"))
        self.git("add", LAUNCHER)
        self.check(False)

    def test_intermediate_commit(self):
        base = self.git("rev-parse", "HEAD")
        (self.repo / "settings.json").write_text("{}")
        self.git("add", "settings.json")
        self.git("commit", "-m", "Add settings")
        self.git("rm", "settings.json")
        self.git("commit", "-m", "Remove settings")
        self.check(True)
        self.check(False, "--range", base + "..HEAD")


if __name__ == "__main__":
    unittest.main()
