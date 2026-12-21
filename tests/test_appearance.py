# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Run with GTK 3 and a display. No desktop settings, profiles or monitoring required."""
import json
from pathlib import Path
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src" / "linux"))
from appearance import Appearance, Gdk, GLib, Gtk, ThemeLibrary


def theme(number=1):
    roles = dict(appBackground="a", secondaryText="b", selectedBorder="c", surface="a",
                 primaryText="b", controlBorder="e", inputBackground="d", inputText="b",
                 primaryAction="c", onPrimaryAction="a", focusIndicator="b", disabledText="b",
                 selectedBackground="c", selectedForeground="a", primaryHover="c", onPrimaryHover="a",
                 primaryPressed="a", onPrimaryPressed="c")
    return {"schemaVersion": 2, "id": f"sample-{number}", "name": f"Sample {number}",
            "description": "Example colors", "appearance": "dark",
            "swatches": dict(a="#151515", b="#FFFFFF", c="#AADDFF", d="#303030", e="#BBBBBB"),
            "roles": roles}


def validate(document):
    # The shared validator is tested separately. Exercise the GTK bridge contract.
    if not isinstance(document, dict) or document.get("schemaVersion") != 2:
        raise ValueError("Invalid document")
    return document.get("themes", [document])


class LibraryTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name)
        self.library = ThemeLibrary(self.folder, validate)

    def test_batch_import_and_conflict(self):
        one = self.folder / "One theme.json"
        one.write_text(json.dumps(theme()))
        multiple = self.folder / "Other.json"
        multiple.write_text('{"schemaVersion": 1}')
        with self.assertRaises(ValueError):
            self.library.merge({}, [one, multiple])
        self.assertEqual(self.library.themes, {})
        multiple.write_text(json.dumps({"schemaVersion": 2, "themes": [theme(), theme(2)]}))
        pending, skipped = self.library.merge({}, [one, multiple])
        self.assertEqual(list(pending), ["sample-1", "sample-2"])
        self.assertEqual(skipped, 1)
        self.library.save(pending, self.library.encode(pending))
        self.assertEqual(self.library.path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(ThemeLibrary(self.folder, validate).themes, pending)
        self.assertEqual(json.loads(one.read_bytes()), theme())
        self.library.path.write_bytes(b"other changes")
        for library in self.library, ThemeLibrary(self.folder, validate):
            with self.assertRaises((OSError, ValueError)):
                library.save({}, library.encode({}))
            self.assertEqual(library.path.read_bytes(), b"other changes")


def widgets(container):
    yield container
    if isinstance(container, Gtk.Container):
        for child in container.get_children():
            yield from widgets(child)


class AppearanceTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name)
        self.errors = []
        self.window = Gtk.Window()
        self.addCleanup(self.window.destroy)
        # Keep these tests deterministic even on desktops with contrast enabled.
        desktop = patch("appearance._desktop_setting", return_value=None)
        desktop.start()
        self.addCleanup(desktop.stop)
        settings = self.window.get_settings()
        self.addCleanup(setattr, settings.props, "gtk_theme_name", settings.props.gtk_theme_name)
        settings.props.gtk_theme_name = "Adwaita"
        box = Gtk.Box()
        self.window.add(box)
        self.palette = Gtk.Button()
        self.mode = Gtk.Button()
        box.add(self.palette)
        box.add(self.mode)
        self.style = Appearance(self.window, self.palette, self.mode, self.folder, validate, self.errors.append)
        self.window.show_all()

    def test_toggle_live_contrast_and_persistence(self):
        settings = self.style.settings
        self.addCleanup(setattr, settings.props, "gtk_application_prefer_dark_theme",
                        settings.props.gtk_application_prefer_dark_theme)
        settings.props.gtk_application_prefer_dark_theme = True
        self.assertTrue(self.style.dark)
        settings.props.gtk_application_prefer_dark_theme = False
        self.assertFalse(self.style.dark)
        self.assertEqual(self.style.choice, "System")
        self.mode.clicked()
        self.assertEqual(self.style.choice, "Light" if self.style.system_dark else "Dark")
        self.assertEqual(self.style.preference.read_text(), self.style.choice)
        self.assertEqual(self.style.preference.stat().st_mode & 0o777, 0o600)
        other = Gtk.Window()
        reopened = Appearance(other, Gtk.Button(), Gtk.Button(), self.folder, validate, self.errors.append)
        self.assertEqual(reopened.choice, self.style.choice)
        other.destroy()
        self.mode.clicked()
        self.assertEqual(self.style.choice, "System")
        self.style.library.themes["sample-1"] = theme()
        self.style.select("sample-1")
        self.assertTrue(self.style.dark)
        self.assertIn("light", self.mode.get_tooltip_text())
        settings.props.gtk_theme_name = "HighContrast"
        self.assertTrue(self.style.contrast)
        self.assertEqual(self.style.providers, [])
        settings.props.gtk_theme_name = "Adwaita"
        self.assertTrue(self.style.providers)
        settings.props.gtk_theme_name = "HighContrast"
        self.mode.clicked()
        self.assertEqual(self.style.choice, "System")
        self.assertFalse(self.errors)

    def test_save_failure(self):
        with patch("appearance.write", side_effect=PermissionError):
            self.mode.clicked()
        self.assertEqual(self.style.choice, "System")
        self.assertEqual(len(self.errors), 1)
        self.assertFalse(self.style.preference.exists())

    def test_external_change_does_not_get_overwritten(self):
        self.style.preference.write_bytes(b"Light")
        self.style.select("Dark")
        self.assertEqual(self.style.preference.read_bytes(), b"Light")
        self.assertEqual(self.style.choice, "System")
        self.assertEqual(len(self.errors), 1)

    def run_picker(self, steps):
        # Exercise GTK signals on these isolated dialogs, without desktop input.
        failures = []
        steps = iter(steps)
        step = next(steps)
        attempts = 0

        def advance():
            nonlocal step, attempts
            try:
                attempts += 1
                self.assertLess(attempts, 150)
                dialogs = [w for w in Gtk.Window.list_toplevels() if isinstance(w, Gtk.Dialog) and w.get_visible()]
                dialog = next((w for w in dialogs if w.get_title() == "Add/Remove Themes"), dialogs[0])
                if step(dialog) is False:
                    return True
                step = next(steps, None)
                return step is not None
            except Exception as error:
                failures.append(error)
                for w in Gtk.Window.list_toplevels():
                    if isinstance(w, Gtk.Dialog):
                        w.response(Gtk.ResponseType.CANCEL)
                return False

        GLib.timeout_add(30, advance)
        self.palette.clicked()
        if failures:
            raise failures[0]
        self.assertIsNone(step)

    def test_cancel_during_validation(self):
        source = self.folder / "Sample.json"
        source.write_text(json.dumps(theme()))
        waiting, release, complete = threading.Event(), threading.Event(), threading.Event()

        def delayed(document):
            waiting.set()
            release.wait(5)
            complete.set()
            return validate(document)

        def start(dialog):
            next(w for w in widgets(dialog) if isinstance(w, Gtk.Button) and w.get_label() == "Add from JSON…").clicked()

        def cancel(dialog):
            if not waiting.is_set():
                return False
            dialog.response(Gtk.ResponseType.CANCEL)

        def finish(dialog):
            release.set()
            dialog.response(Gtk.ResponseType.CLOSE)

        self.style.library.validate = delayed
        with patch("appearance._files", return_value=[source]):
            self.run_picker([lambda d: d.response(Gtk.ResponseType.APPLY), start, cancel, finish])
        self.assertTrue(complete.wait(2))
        while Gtk.events_pending():
            Gtk.main_iteration()
        self.assertFalse(self.style.library.path.exists())
        self.assertFalse(self.style.library.themes)

    def test_picker_navigation_and_manager(self):
        source = self.folder / "Sample.json"
        document = {"schemaVersion": 2, "themes": [theme(n) for n in range(1, 11)]}
        source.write_text(json.dumps(document))

        def button(dialog, text):
            return next(w for w in widgets(dialog) if isinstance(w, Gtk.Button) and w.get_label() == text)

        def manage(dialog):
            dialog.response(Gtk.ResponseType.APPLY)

        def add(dialog):
            button(dialog, "Add from JSON…").clicked()

        def save(dialog):
            control = button(dialog, "Save changes")
            if not control.get_sensitive():
                return False
            control.clicked()

        def navigate(dialog):
            if dialog.get_title() != "Color themes":
                return False
            flow = self.style.gallery
            cards = [child.get_child() for child in flow.get_children()]
            self.assertEqual(len(cards), 11)
            self.assertTrue(cards[0].get_active())
            for key, index in ((Gdk.KEY_End, 10), (Gdk.KEY_Home, 0), (Gdk.KEY_Right, 1)):
                event = Gdk.Event.new(Gdk.EventType.KEY_PRESS)
                event.keyval = key
                next(card for card in cards if card.get_active()).emit("key-press-event", event)
                self.assertEqual([i for i, card in enumerate(cards) if card.get_active()], [index])
            self.assertEqual(self.style.choice, "sample-1")

        def remove(dialog):
            entries = next(w for w in widgets(dialog) if isinstance(w, Gtk.ListBox))
            entries.select_all()
            button(dialog, "Remove selected").clicked()

        def finish(dialog):
            if dialog.get_title() != "Color themes":
                return False
            dialog.response(Gtk.ResponseType.CLOSE)

        with patch("appearance._files", return_value=[source]):
            self.run_picker([manage, add, save, navigate, finish])
        self.assertEqual(self.style.preference.read_text(), "sample-1")
        self.run_picker([manage, remove, lambda dialog: dialog.response(Gtk.ResponseType.CANCEL), finish])
        self.assertEqual(len(self.style.library.themes), 10)
        self.run_picker([manage, remove, save, finish])
        self.assertEqual(self.style.preference.read_text(), "System")
        self.assertEqual(ThemeLibrary(self.folder, validate).themes, {})
        self.assertEqual(json.loads(source.read_bytes()), document)
        self.assertFalse(self.errors)


if __name__ == "__main__":
    unittest.main()
