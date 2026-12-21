# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Build in isolation and exercise the staged GTK editor and PowerShell bridge."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
import build_linux


def until(predicate):
    deadline = time.monotonic() + 30
    while not predicate():
        if time.monotonic() > deadline:
            raise AssertionError("Timed out waiting for GTK")
        if Gtk.events_pending():
            Gtk.main_iteration_do(False)
        time.sleep(.01)


class LinuxTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        global editor, profiles, Gtk, GLib
        tmp = tempfile.TemporaryDirectory(prefix="jam-wd-build-")
        cls.addClassCleanup(tmp.cleanup)
        folder = Path(tmp.name)
        original = build_linux.build(folder)
        try:
            build_linux.build(folder)
        except FileExistsError:
            pass
        else:
            raise AssertionError("Builder replaced an existing output")
        cls.staged = original.rename(folder / "Portable copy ü")
        sys.path.insert(0, str(cls.staged / "app"))
        import editor
        import profiles
        from gi.repository import Gtk, GLib
        cls.app = Gtk.Application(application_id=editor.APP_ID + ".IsolatedTests")
        cls.app.register()

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="jam-wd-profile-")
        self.addCleanup(tmp.cleanup)
        self.temp = Path(tmp.name)
        env = patch.dict(os.environ, XDG_CONFIG_HOME=str(self.temp / "config"),
                         XDG_DATA_HOME=str(self.temp / "data"), XDG_CACHE_HOME=str(self.temp / "cache"),
                         GSETTINGS_BACKEND="memory", POWERSHELL_TELEMETRY_OPTOUT="1",
                         POWERSHELL_UPDATECHECK="Off")
        env.start()
        self.addCleanup(env.stop)

    def test_relocated_distribution_and_safe_check(self):
        self.assertEqual({entry.name for entry in self.staged.iterdir()}, {build_linux.PRODUCT, "app"})
        files = {entry.name for entry in profiles.APP.iterdir()}
        self.assertEqual(files, {*build_linux.MODULES, "shared.ps1", "LICENSE", "README.md", "docs"})
        manual = (profiles.APP / "README.md").read_text()
        self.assertEqual(manual, (ROOT / "README.md").read_text())
        images = list((profiles.APP / "docs/screenshots").glob("*.png"))
        self.assertTrue(images)
        for image in images:
            self.assertIn("docs/screenshots/" + image.name, manual)
            self.assertEqual(image.read_bytes(), (ROOT / "docs/screenshots" / image.name).read_bytes())
        self.assertTrue(os.access(profiles.LAUNCHER, os.X_OK))
        for path in [profiles.LAUNCHER, *profiles.APP.iterdir()]:
            if path.is_file():
                self.assertNotIn(b"\r", path.read_bytes())
        result = subprocess.run([profiles.LAUNCHER, "--check"], capture_output=True, timeout=40)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(b"PASS:", result.stdout)
        self.assertFalse((self.temp / "config/NetworkWatchdog").exists())
        self.assertFalse((self.temp / "data/NetworkWatchdog").exists())

    def test_application_entry(self):
        # Always create a new session bus. The quit action cannot reach the user's editor.
        result = subprocess.run(["dbus-run-session", "--", "/usr/bin/python3", "-I", "-B",
                                 __file__, "--launch", str(profiles.LAUNCHER)],
                                env=dict(os.environ, NO_AT_BRIDGE="1"), capture_output=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn(b"Traceback", result.stderr)
        self.assertFalse((self.temp / "config/autostart").exists())

    def test_settings_ui(self):
        profile = profiles.Profile()
        errors = []
        with patch.object(editor.actions, "capabilities", return_value=dict(lock=False, apps=False, shutdown=False)):
            window = editor.Editor(self.app, profile)
            self.addCleanup(window.destroy)
            window.report = errors.append
            window.show_all()
            self.assertEqual(window.tabs.get_n_pages(), 3)
            window.test_button.clicked()
            until(lambda: window.test_cancel is None)
            self.assertIn("Reply from 127.0.0.1", editor.get_text(window.results))
            window.test_button.clicked()
            window.test_button.clicked()
            until(lambda: window.test_cancel is None)
            self.assertIn("canceled", window.status.get_text())
            window.fields["FAILURE_RULE"].set_active_id("Required")
            self.assertTrue(window.fields["REQUIRED_HOSTS"].get_sensitive())
            editor.set_text(window.fields["REQUIRED_HOSTS"], "127.0.0.1")
            window.tabs.set_current_page(1)
            self.assertTrue(window.apps.update_names(["Sample Player", "sample-player"]))
            window.apps.toggle(None, "0")
            window.apps.selection.select_path(1)
            window.apps.remove()
            window.fields["SCHEDULE_SHUTDOWN"].set_active(False)
            self.assertFalse(window.fields["COUNTDOWN_INTERVAL"].get_sensitive())
            window.tabs.set_current_page(2)
            window.fields["HISTORY_DAYS"].set_value(3)
            window.save_button.clicked()
            until(lambda: not window.saving)
            self.assertEqual(errors, [])
            loaded = profiles.Profile()
            self.assertEqual(loaded.saved["CLOSE_APPS"], [dict(Image="Sample Player", Enabled=False)])
            self.assertEqual(loaded.saved["HISTORY_DAYS"], 3)
            self.assertEqual(loaded.saved["REQUIRED_HOSTS"], "127.0.0.1")
            self.assertTrue(loaded.saved["DRY_RUN"])
            self.assertFalse(loaded.damaged)
            self.assertFalse(window.before_close())
            window.fields["DRY_RUN"].set_active(False)
            window.save()
            until(lambda: not window.saving)
            self.assertIn("unavailable", errors.pop())
            self.assertTrue(profile.saved["DRY_RUN"])
            self.assertFalse((self.temp / "config/autostart").exists())

    def test_safeguards_and_history(self):
        p = profiles.Profile()
        self.assertEqual(p.saved["TARGETS"], "127.0.0.1")
        self.assertEqual(p.saved["CLOSE_APPS"], [])
        with self.assertRaises(ValueError):
            p.validate(dict(p.saved, FAILURE_RULE="Required", REQUIRED_HOSTS="outside.invalid"))
        future = dict(p.saved, Future=42, CLOSE_APPS=[dict(Enabled=False, Image="Sample", New="field")])
        p.save(p.validate(future))
        self.assertEqual(profiles.Profile().saved, future)
        self.assertEqual(p.path.stat().st_mode & 0o777, 0o600)
        p.path.write_bytes(b"{broken")
        with self.assertRaises(OSError):
            p.save(p.saved)
        p = profiles.Profile()
        self.assertTrue(p.damaged and p.saved["DRY_RUN"])
        events = p.data / "watchdog-events.log"
        old = "2000-01-02 00:00:00 +00:00  Expired\n"
        events.write_text(old + "unknown line\n")
        self.assertEqual(p.history(True), "unknown line\n")
        self.assertIn(old, events.read_text())
        p.save(p.saved)
        self.assertEqual(next(p.config.glob("*.bak")).read_bytes(), b"{broken")
        p.history()
        self.assertIn(old, events.read_text())
        p.history(True)
        self.assertEqual(events.read_text(), "unknown line\n")
        events.write_text("one\n" * 270)
        self.assertEqual(p.history().count("\n"), 250)
        with profiles.exclusive(p.data / "monitor.lock"):
            self.assertTrue(profiles.monitoring(p.data))
            profiles.request_stop(p.data)
            self.assertTrue((p.data / "stop.flag").exists())
        self.assertFalse(profiles.monitoring(p.data))

    def test_theme_bridge_and_probe_errors(self):
        with self.assertRaises(ValueError):
            profiles.validate_themes(dict(schemaVersion=1))
        self.assertEqual(profiles.validate_themes(dict(schemaVersion=2, themes=[])), [])
        with patch.object(editor.probe.subprocess, "run") as run:
            run.return_value.returncode = 1
            self.assertFalse(editor.probe.reply("host.invalid"))
            run.return_value.returncode = 2
            run.return_value.stderr = b"connect: Network is unreachable"
            self.assertFalse(editor.probe.reply("host.invalid"))
            run.return_value.stderr = b"socket: Operation not permitted"
            with self.assertRaises(OSError):
                editor.probe.reply("host.invalid")

    def test_worker_with_fake_adapters(self):
        # Copy only the core and host. No real system or network adapter is available.
        runtime = self.temp / "worker"
        runtime.mkdir()
        for name in ("runtime.ps1", "shared.ps1"):
            shutil.copyfile(profiles.APP / name, runtime / name)
        (runtime / "probe.py").write_text(
            "from pathlib import Path\nimport sys\n"
            "p = Path(__file__).parent / 'rounds'\n"
            "n = int(p.read_text()) if p.exists() else 0\n"
            "p.write_text(str(n+1))\n"
            "if n == 3: (p.parent / 'stop.flag').touch()\n"
            "sys.exit(int(n < 2))\n")
        (runtime / "actions.py").write_text(
            "from pathlib import Path\nimport sys, json\n"
            "with (Path(__file__).parent / 'calls').open('a') as out: print(sys.argv[1],file=out)\n"
            "if sys.argv[1]=='capabilities': print(json.dumps(dict(apps=True,lock=True,shutdown=True)))\n"
            "if sys.argv[1]=='apps': print(json.dumps([1]*len(json.load(sys.stdin))))\n")
        data = dict(profiles.Profile().saved, STARTUP_GRACE_SECONDS=0, MAX_FAILS=1, NORMAL_INTERVAL=1,
                    COUNTDOWN_INTERVAL=1, CLOSE_APPS=[dict(Enabled=True, Image="Sample")], DRY_RUN=False)
        with patch.object(profiles, "APP", runtime):
            cmd = profiles.command("monitor")
            env = dict(os.environ, JAM_WATCHDOG_DATA=str(runtime), JAM_WATCHDOG_PARENT=str(os.getpid()))
            output = subprocess.run(cmd, input=json.dumps(data).encode(), capture_output=True, env=env, timeout=30)
        self.assertEqual(output.returncode, 0, output.stderr)
        self.assertEqual((runtime / "calls").read_text().splitlines(), ["capabilities", "lock", "apps"])
        events = (runtime / "watchdog-events.log").read_text()
        self.assertIn("Canceled the Watchdog countdown", events)
        self.assertNotIn("Sample", events)
        self.assertNotIn("127.0.0.1", events)
        # Exercise immediate expiry against the same inert action script.
        (runtime / "rounds").unlink()
        (runtime / "stop.flag").unlink()
        (runtime / "calls").unlink()
        data.update(SHUTDOWN_DELAY_MINUTES=0)
        output = subprocess.run(cmd, input=json.dumps(data).encode(), capture_output=True, env=env, timeout=30)
        self.assertEqual(output.returncode, 0, output.stderr)
        self.assertEqual((runtime / "calls").read_text().splitlines(),
                         ["capabilities", "lock", "apps", "shutdown"])


def launch_isolated(launcher):
    app_id = "io.github.JramJAM.NetworkWatchdog"
    with subprocess.Popen([launcher]) as process:
        for _ in range(100):
            actions = subprocess.run(["gapplication", "list-actions", app_id], capture_output=True, timeout=20)
            if b"quit" in actions.stdout:
                break
            if process.poll() is not None:
                raise RuntimeError("Early launch failure")
            time.sleep(.15)
        subprocess.run([launcher], check=True, timeout=20)
        subprocess.run(["gapplication", "action", app_id, "quit"], check=True, timeout=20)
        if process.wait(timeout=15) != 0:
            raise RuntimeError("Editor did not exit cleanly")


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--launch":
        launch_isolated(sys.argv[2])
    else:
        unittest.main()
