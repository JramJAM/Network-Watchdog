# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Linux adapter checks. All sessions, apps and action requests are simulated."""
from contextlib import redirect_stderr, redirect_stdout
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from gi.repository import GLib

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src" / "linux"))
import actions


class Startup(unittest.TestCase):
    def setUp(self):
        space = tempfile.TemporaryDirectory()
        self.addCleanup(space.cleanup)
        self.root = Path(space.name)
        env = patch.dict(os.environ, {"HOME": space.name, "XDG_CONFIG_HOME": ""})
        env.start()
        self.addCleanup(env.stop)
        self.launcher = self.root / "Fête 100% \"$`\\ test"
        self.launcher.touch(mode=0o700)
        self.folder = self.root / ".config" / "autostart"
        self.entry = self.folder / "jam-network-watchdog.desktop"

    def test_round_trip_with_special_characters(self):
        self.assertFalse(actions.startup_state(self.launcher))
        self.assertFalse(self.folder.exists())
        actions.set_startup(self.launcher, True)
        actions.set_startup(self.launcher, True)
        self.assertEqual(list(self.folder.iterdir()), [self.entry])
        self.assertTrue(actions.startup_state(self.launcher))
        keyfile = GLib.KeyFile()
        keyfile.load_from_file(str(self.entry), GLib.KeyFileFlags.NONE)
        command = keyfile.get_string("Desktop Entry", "Exec")
        ok, args = GLib.shell_parse_argv(command)
        self.assertTrue(ok)
        self.assertEqual(args, [str(self.launcher).replace("%", "%%"), "--monitor"])
        self.launcher.unlink()
        actions.set_startup(self.launcher, False)
        actions.set_startup(self.launcher, False)
        self.assertFalse(list(self.folder.iterdir()))

    def test_xdg_override_and_unsafe_paths(self):
        with patch.dict(os.environ, XDG_CONFIG_HOME=str(self.root / "Config")):
            actions.set_startup(self.launcher, True)
            self.assertTrue((self.root / "Config" / "autostart" / self.entry.name).is_file())
            self.assertFalse(self.folder.exists())
        with patch.dict(os.environ, XDG_CONFIG_HOME="relative"):
            with self.assertRaises(ValueError):
                actions.set_startup(self.launcher, True)
        for bad in ("line\nExec=other", "bad=name", "missing"):
            with self.assertRaises(ValueError):
                actions.set_startup(self.root / bad, True)
        self.launcher.chmod(0o600)
        with self.assertRaises(ValueError):
            actions.set_startup(self.launcher, True)
        self.assertFalse(self.folder.exists())

    def test_foreign_changed_and_linked_entries_untouched(self):
        actions.set_startup(self.launcher, True)
        original = self.entry.read_bytes()
        other = self.root / "other"
        other.write_bytes(original)
        for value in (original + b"Hidden=true\n", b"unrelated"):
            self.entry.write_bytes(value)
            for enabled in (True, False):
                with self.assertRaises(OSError):
                    actions.set_startup(self.launcher, enabled)
                self.assertEqual(self.entry.read_bytes(), value)
        self.entry.unlink()
        self.entry.symlink_to(other)
        with self.assertRaises(OSError):
            actions.set_startup(self.launcher, False)
        self.assertTrue(self.entry.is_symlink())
        self.entry.unlink()
        os.link(other, self.entry)
        with self.assertRaises(OSError):
            actions.set_startup(self.launcher, False)
        self.assertEqual(other.read_bytes(), original)
        self.entry.unlink()
        self.folder.rmdir()
        self.folder.symlink_to(self.root)
        with self.assertRaises(ValueError):
            actions.set_startup(self.launcher, True)
        self.assertFalse((self.root / self.entry.name).exists())

    def test_failed_write_does_not_publish_partial_file(self):
        with patch.object(os, "fsync", side_effect=OSError):
            with self.assertRaises(OSError):
                actions.set_startup(self.launcher, True)
        self.assertFalse(list(self.folder.iterdir()))

    def test_competing_startup_entry_survives(self):
        with patch.object(os, "fsync", side_effect=lambda fd: self.entry.write_bytes(b"other")):
            with self.assertRaises(FileExistsError):
                actions.set_startup(self.launcher, True)
        self.assertEqual(self.entry.read_bytes(), b"other")
        self.assertEqual(list(self.folder.iterdir()), [self.entry])


class Desktop(unittest.TestCase):
    def mocked(self, target):
        self.addCleanup(target.stop)
        return target.start()

    def setUp(self):
        self.mocked(patch.dict(os.environ, {"XDG_SESSION_ID": "4", "DISPLAY": ":8"}, clear=True))
        self.mocked(patch.object(os, "uname")).return_value.release = "linux"
        self.uid = self.mocked(patch.object(os, "getuid", return_value=1234))
        self.mocked(patch.object(os, "geteuid", return_value=1234))
        self.bus = self.mocked(patch.object(actions.Gio, "bus_get_sync")).return_value
        self.bus.call_sync.side_effect = self.reply
        self.pidfd = self.mocked(patch.object(os, "pidfd_open", return_value=98765))
        self.send = self.mocked(patch.object(actions.signal, "pidfd_send_signal"))
        real_close = os.close
        self.close = self.mocked(patch.object(os, "close", side_effect=lambda fd: (
            None if fd == 98765 else real_close(fd))))
        self.session = dict(Id="4", User=(1234, "/users/synthetic"), Type="wayland",
                            Class="user", Active=True, Remote=False, Scope="session-4.scope",
                            Leader=99, CanLock=True)
        self.power = "yes"
        self.calls = []

    def reply(self, service, path, interface, method, args, reply_type, flags, timeout, cancel):
        self.assertEqual(service, "org.freedesktop.login1")
        self.assertEqual(flags, actions.Gio.DBusCallFlags.NO_AUTO_START)
        self.assertTrue(0 < timeout <= 5000)
        self.calls.append((method, args.unpack() if args else ()))
        if method == "GetAll":
            self.assertEqual(interface, "org.freedesktop.DBus.Properties")
            self.assertEqual(args.unpack(), ("org.freedesktop.login1.Session",))
            types = {"User": "(uo)", "Leader": "u", "CanLock": "b", "Active": "b", "Remote": "b"}
            values = {k: GLib.Variant(types.get(k, "s"), v) for k, v in self.session.items()}
            return GLib.Variant("(a{sv})", (values,))
        self.assertEqual(interface, "org.freedesktop.login1.Manager")
        if method == "GetSession":
            return GLib.Variant("(o)", ("/session/synthetic",))
        if method == "CanPowerOff":
            return GLib.Variant("(s)", (self.power,))
        self.assertIn(method, ("LockSession", "PowerOff"))
        return GLib.Variant("()", ())

    def invoke(self, command, stdin=""):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err), patch.object(sys, "stdin", io.StringIO(stdin)):
            result = actions.main([command])
        self.assertEqual(err.getvalue(), "")
        return result, out.getvalue().strip()

    def test_capabilities_are_read_only_and_accept_only_noninteractive_poweroff(self):
        code, output = self.invoke("capabilities")
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(output), dict(lock=True, shutdown=True, apps=True))
        self.assertEqual([call[0] for call in self.calls], ["GetSession", "GetAll", "CanPowerOff"])
        self.send.assert_not_called()
        self.session["CanLock"] = False
        self.assertEqual(self.invoke("lock"), (1, ""))
        for value in ("challenge", "no", "na", "inhibited", "unknown"):
            self.power = value
            self.assertFalse(actions.capabilities()["shutdown"])
            self.assertEqual(self.invoke("shutdown"), (1, ""))
        self.assertFalse(any(call[0] in ("LockSession", "PowerOff") for call in self.calls))

    def test_accepted_requests_and_denied_bus(self):
        self.assertEqual(self.invoke("lock"), (0, ""))
        self.assertEqual(self.calls[-1], ("LockSession", ("4",)))
        self.assertEqual(self.invoke("shutdown"), (0, ""))
        self.assertEqual(self.calls[-1], ("PowerOff", (False,)))
        self.bus.call_sync.side_effect = GLib.Error("denied")
        self.assertEqual(self.invoke("shutdown"), (1, ""))
        self.assertEqual(self.invoke("lock"), (1, ""))
        self.assertFalse(any(actions.capabilities().values()))

    def test_user_manager_uses_active_login_when_session_id_is_unset(self):
        os.environ.pop("XDG_SESSION_ID")
        self.assertTrue(actions.capabilities()["lock"])
        self.assertEqual(self.bus.call_sync.call_args_list[0].args[1],
                         "/org/freedesktop/login1/session/auto")
        self.assertEqual(self.invoke("lock"), (0, ""))
        self.assertEqual(self.calls[-1], ("LockSession", ("4",)))

    def test_refuse_wsl_root_missing_or_different_session(self):
        with patch.dict(os.environ, WSL_DISTRO_NAME="synthetic"):
            self.assertFalse(any(actions.capabilities().values()))
            self.assertEqual(self.invoke("apps", '["sample"]'), (0, "[-1]"))
        with patch.dict(os.environ, DISPLAY=""):
            self.assertFalse(any(actions.capabilities().values()))
        self.uid.return_value = 0
        self.assertFalse(any(actions.capabilities().values()))
        self.uid.return_value = 1234
        self.bus.call_sync.assert_not_called()
        for values in (dict(Remote=True), dict(Active=False), dict(Type="tty"),
                       dict(Class="greeter"), dict(User=(9999, "/other")), dict(Id="5")):
            with patch.dict(self.session, values):
                self.assertFalse(any(actions.capabilities().values()))
                self.assertEqual(self.invoke("lock"), (1, ""))
                self.assertEqual(self.invoke("shutdown"), (1, ""))
                self.assertEqual(actions.running_apps(), [])
        self.send.assert_not_called()

    def test_simulated_user_processes(self):
        # The synthetic /proc is built with the test user's actual file owner.
        space = tempfile.TemporaryDirectory()
        self.addCleanup(space.cleanup)
        root = Path(space.name)
        owner = root.stat().st_uid
        self.mocked(patch.object(actions, "_PROC", root))
        self.mocked(patch.object(os, "getpid", return_value=12))
        self.mocked(patch.object(actions, "_session", return_value=self.session))
        self.uid.return_value = owner

        def process(pid, name, group="session-4.scope", env=b""):
            directory = root / str(pid)
            directory.mkdir()
            (directory / "exe").symlink_to(root / name)
            (directory / "status").write_text(f"PPid:\t{11 if pid == 12 else 1}\n")
            (directory / "cgroup").write_text("0::/user.slice/" + group + "\n")
            (directory / "environ").write_bytes(env)

        for pid in (1, 11, 12, 99):
            process(pid, "reserved")
        process(20, "sample")
        process(21, "sample")
        process(22, "SAMPLE")
        process(23, "systemd")
        process(24, "session", "session-5.scope")
        process(25, "service", "app.slice/app-test.service")
        process(26, "desktop", "app.slice/app-test.scope", b"DISPLAY=:8\0")
        process(27, "other", "app.slice/app-test.scope", b"XDG_SESSION_ID=5\0DISPLAY=:8\0")
        process(28, "python3.10")
        self.assertEqual(actions.running_apps(), ["SAMPLE", "desktop", "sample"])
        self.send.assert_not_called()
        self.assertEqual(self.invoke("apps", '["sample","Sample","systemd","../path","sample"]'),
                         (0, "[2, 0, -1, -1, 2]"))
        self.assertEqual(self.send.call_count, 2)
        self.send.assert_called_with(98765, actions.signal.SIGTERM)
        self.send.side_effect = PermissionError
        self.assertEqual(self.invoke("apps", '["desktop"]'), (0, "[-1]"))
        self.uid.return_value = owner + 1
        self.assertEqual(actions.running_apps(), [])

    def test_revalidate_after_open_and_no_pid_fallback(self):
        with patch.object(actions, "_processes", return_value=[(Path("30"), "sample")]), \
                patch.object(actions, "_candidate", return_value="other"):
            self.assertEqual(self.invoke("apps", '["sample"]'), (0, "[0]"))
        self.close.assert_called_with(98765)
        self.pidfd.side_effect = OSError
        self.assertFalse(actions.capabilities()["apps"])
        self.assertEqual(self.invoke("apps", '["sample"]'), (0, "[-1]"))
        for bad in ("{", "{}", '"sample"', '["sample",1]'):
            self.assertEqual(self.invoke("apps", bad), (1, ""))
        self.send.assert_not_called()


if __name__ == "__main__":
    unittest.main()
