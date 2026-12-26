# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Exercise the real GTK controls with only an in-memory model, never a monitor."""

import os
from pathlib import Path
import sys
import tempfile
import threading
import time
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import warnings


def setUpModule():
    global Gdk, GLib, Gtk, Settings, text, main
    if not sys.platform.startswith('linux'):
        raise unittest.SkipTest('Native Linux GTK check')
    profile = tempfile.TemporaryDirectory(prefix='watchdog-gtk-')
    unittest.addModuleCleanup(profile.cleanup)
    env = patch.dict(os.environ, HOME=profile.name, XDG_DATA_HOME=profile.name + '/data',
                     XDG_CONFIG_HOME=profile.name + '/config', XDG_CACHE_HOME=profile.name + '/cache',
                     GSETTINGS_BACKEND='memory', NO_AT_BRIDGE='1')
    env.start()
    unittest.addModuleCleanup(env.stop)
    # Older PyGObject releases inspect Python's deprecated asyncio policy
    # on every event-loop iteration. Keep warnings from our own code visible.
    warning_scope = warnings.catch_warnings()
    warning_scope.__enter__()
    unittest.addModuleCleanup(warning_scope.__exit__, None, None, None)
    warnings.filterwarnings('ignore', category=DeprecationWarning, module=r'^gi\.events$')
    path = str(Path(__file__).resolve().parents[1] / 'src' / 'linux')
    sys.path.insert(0, path)
    unittest.addModuleCleanup(sys.path.remove, path)
    from settings import Gdk, GLib, Gtk, Settings, text, main
    display = Gdk.Display.get_default()
    if display is None:
        raise AssertionError('GTK tests require a display.')
    backend = display.__gtype__.name
    print('GTK test backend', backend, flush=True)
    if os.getenv('GDK_BACKEND') == 'wayland' and backend != 'GdkWaylandDisplay':
        raise AssertionError('Native Wayland required.')


def fixture():
    values = dict(TARGETS='127.0.0.1', REQUIRED_HOSTS='', FAILURE_RULE='Any',
                  DRY_RUN=True, LOCK_WORKSTATION=True, SCHEDULE_SHUTDOWN=True,
                  MAX_FAILS=5, COUNTDOWN_INTERVAL=10, HISTORY_DAYS=7,
                  CLOSE_APPS=[], RECOVERY_APPS=[], RECOVERY_COMMANDS=[])
    rules = dict(Any='Any monitored host reaches the threshold', All='All monitored hosts',
                 Required='Any required host')
    fields = [('MAX_FAILS', 0), ('COUNTDOWN_INTERVAL', 1), ('HISTORY_DAYS', 3)]
    actions = [('CLOSE_APPS', 'Image'), ('RECOVERY_APPS', 'Value'), ('RECOVERY_COMMANDS', 'Value')]
    return dict(values=values, defaults=values.copy(), rules=rules, hints=rules,
                numbers=[dict(Key=key, Page=page, Min=1, Max=9999, Label=key) for key, page in fields],
                actions=[dict(Key=key, Label=key, Field=field) for key, field in actions],
                labels=dict(DRY_RUN='Dry run', LOCK_WORKSTATION='Lock', SCHEDULE_SHUTDOWN='Shutdown'),
                tabs=['Monitoring', 'Failure response', 'Recovery response', 'Event history'],
                startup=False, events=[], status='Ready', themes=[], mode='System')


class FakeBridge:
    def __init__(self):
        self.calls = []
        self.closed = False
        self.block = threading.Event()
        self.block.set()
        self.model = fixture()

    def request(self, op, **args):
        self.calls.append(op)
        if op == 'open':
            return self.model
        if op == 'validate':
            return dict(warnings=[] if args['values']['DRY_RUN'] else ['Review live changes.'])
        if op == 'apply':
            return dict(values=args['values'], startup=True, status='Applied', events=[])
        if op == 'disable':
            return dict(startup=False, status='Removed')
        if op == 'history':
            return dict(events=['Sample event'])
        if op == 'hosts':
            return dict(names=args['text'].split())
        if op == 'probe':
            self.block.wait(timeout=3)
            return dict(result='Reply from loopback')
        if op == 'license':
            return dict(text='Sample license')
        if op == 'mode':
            return args
        if op == 'processes':
            return dict(names=['sample'])
        if op == 'import':
            return dict(themes=[sample_theme()], skipped=0)
        if op == 'themes':
            return dict(themes=args['themes'], mode='System')
        raise AssertionError('Unexpected operation')

    def close(self):
        self.closed = True


def sample_theme():
    roles = ('appBackground primaryText selectedBackground selectedForeground selectedBorder '
             'focusIndicator surface controlBorder inputBackground inputText primaryAction '
             'onPrimaryAction primaryHover onPrimaryHover primaryPressed onPrimaryPressed '
             'secondaryText disabledText').split()
    return dict(id='example', name='Night & day', appearance='dark', description='Sample',
                swatches=dict(a='#102030', b='#ffffff', c='#304050', d='#ffddaa', e='#ddeeff'),
                roles={name: 'b' if 'text' in name.lower() else 'a' for name in roles})


def until(done):
    end = time.monotonic() + 5
    while time.monotonic() < end:
        GLib.MainContext.default().iteration(False)
        if done():
            return
        time.sleep(0.003)
    raise AssertionError('Timed out waiting for the GTK main loop.')


def find(widget, kind, caption=None):
    if isinstance(widget, kind) and (caption is None or widget.get_label() == caption):
        return widget
    if isinstance(widget, Gtk.Container):
        for child in widget.get_children():
            found = find(child, kind, caption)
            if found:
                return found
    return None


def active_dialog():
    return next(item for item in Gtk.Window.list_toplevels() if isinstance(item, Gtk.Dialog) and item.get_mapped())


class EditorTests(unittest.TestCase):
    def setUp(self):
        self.errors = []
        hook = patch.object(sys, 'excepthook', lambda *info: self.errors.append(info))
        hook.start()
        self.addCleanup(hook.stop)
        self.backend = FakeBridge()
        self.probe = FakeBridge()
        self.window = Settings(None, self.backend, lambda: self.probe, self.backend.model)
        self.window.show_all()
        until(self.window.get_mapped)

    def tearDown(self):
        self.window.destroy()
        if self.errors:
            raise self.errors[0][1]

    def test_resizing(self):
        window = self.window
        self.assertGreaterEqual(window.startup.get_width_chars(), 12)
        self.assertGreaterEqual(window.status.get_width_chars(), 12)
        corner = find(window, Gtk.EventBox)
        self.assertEqual((corner.get_allocated_width(), corner.get_allocated_height()), (8, 8))
        position = corner.translate_coordinates(window.get_child(), 0, 0)
        self.assertEqual(tuple(position), (0, 0))
        columns = window.groups['CLOSE_APPS'].get_parent()
        window.tabs.set_current_page(1)
        window.resize(610, 540)
        until(lambda: columns.get_orientation() == Gtk.Orientation.VERTICAL)
        window.resize(1060, 710)
        until(lambda: columns.get_orientation() == Gtk.Orientation.HORIZONTAL)

    def test_apply_startup_history_discard(self):
        window = self.window
        self.assertEqual(window.tabs.get_n_pages(), 4)
        self.assertFalse(window.required.is_sensitive())
        window.rule.set_active_id('Required')
        self.assertTrue(window.required.is_sensitive())
        window.required.get_buffer().set_text('127.0.0.1')
        window.checks['SCHEDULE_SHUTDOWN'].clicked()
        self.assertFalse(window.inputs['COUNTDOWN_INTERVAL'].is_sensitive())
        window.tabs.set_current_page(2)
        find(window, Gtk.CheckButton, 'Dry run (both responses)').clicked()
        self.assertFalse(window.values()['DRY_RUN'])
        with patch('settings.notice', return_value=False):
            window.apply_button.clicked()
            self.assertNotIn('apply', self.backend.calls)
            self.assertFalse(window.discard())
        with patch('settings.notice', return_value=True):
            window.apply_button.clicked()
        self.assertTrue(window.disable_button.get_sensitive())
        window.inputs['MAX_FAILS'].set_value(99)
        window.disable_button.clicked()
        self.assertEqual(window.values()['MAX_FAILS'], 99)
        self.assertFalse(window.disable_button.get_sensitive())
        window.tabs.set_current_page(3)
        self.assertEqual(text(window.events), 'Sample event')
        with patch('settings.notice', return_value=True):
            window.reset_button.clicked()
        self.assertEqual(window.values(), window.defaults)

    def test_actions(self):
        for key, value in [('CLOSE_APPS', 'sample'), ('RECOVERY_APPS', '/sample/app'),
                           ('RECOVERY_COMMANDS', 'sample')]:
            group = self.window.groups[key]

            def enter():
                window = active_dialog()
                find(window, Gtk.Entry).set_text(value)
                window.response(Gtk.ResponseType.OK)
                return False

            GLib.idle_add(enter)
            group.new.clicked()
            self.assertTrue(group.values()[0]['Enabled'])
            group.view.get_column(0).get_cells()[0].emit('toggled', '0')
            group.replace([value + '2'], 0)
            self.assertFalse(group.values()[0]['Enabled'])
            group.remove.clicked()
            self.assertFalse(group.values())
        self.assertNotIn('apply', self.backend.calls)

    def test_probe_and_cancel(self):
        self.window.test_button.clicked()
        until(lambda: self.window.current_test is None)
        self.assertIn('Reply from', text(self.window.results))
        self.assertTrue(self.probe.closed)
        self.probe = FakeBridge()
        self.probe.block.clear()
        self.window.hosts.get_buffer().set_text('127.0.0.1\n::1')
        self.window.test_button.clicked()
        until(lambda: 'probe' in self.probe.calls)
        self.window.test_button.clicked()
        self.probe.block.set()
        until(lambda: self.probe.closed)
        self.assertEqual(self.probe.calls.count('probe'), 1)
        self.assertEqual(text(self.window.results), '')
        self.assertNotIn('apply', self.backend.calls)

    def test_theme_and_license_dialogs(self):
        appearance = self.window.appearance
        appearance.toggle.clicked()
        self.assertNotEqual(appearance.mode, 'System')
        appearance.toggle.clicked()
        self.assertEqual(appearance.mode, 'System')

        def add():
            window = active_dialog()
            find(window, Gtk.Button, 'Add from JSON…').clicked()
            window.response(Gtk.ResponseType.OK)
            return False

        with patch('widgets.choose_files', return_value=['example.json']):
            GLib.idle_add(add)
            appearance.manage(self.window)
        self.assertEqual(len(appearance.themes), 1)

        selections = []

        def choose():
            window = active_dialog()
            gallery = find(window, Gtk.FlowBox)
            gallery.emit('child-activated', gallery.get_child_at_index(1))
            event = Gdk.Event.new(Gdk.EventType.KEY_PRESS)
            for event.keyval in (Gdk.KEY_Home, Gdk.KEY_End):
                gallery.emit('key-press-event', event)
                selections.append(appearance.mode)
            window.response(Gtk.ResponseType.CLOSE)
            return False

        GLib.idle_add(choose)
        appearance.palette.clicked()
        self.assertEqual(selections, ['System', 'example'])
        self.assertEqual(appearance.mode, 'example')

        def remove():
            window = active_dialog()
            find(window, Gtk.ListBox).select_all()
            find(window, Gtk.Button, 'Remove selected').clicked()
            window.response(Gtk.ResponseType.OK)
            return False

        GLib.idle_add(remove)
        appearance.manage(self.window)
        self.assertFalse(appearance.themes)
        self.assertEqual(appearance.mode, 'System')
        corner = find(self.window, Gtk.EventBox)
        event = Gdk.Event.new(Gdk.EventType.BUTTON_PRESS)
        event.button = 1
        event.state = Gdk.ModifierType.SHIFT_MASK
        GLib.idle_add(lambda: active_dialog().response(Gtk.ResponseType.CLOSE))
        corner.emit('button-press-event', event)
        self.assertIn('license', self.backend.calls)


class LauncherTests(unittest.TestCase):
    def test_check_ui_has_no_side_effects(self):
        backend = FakeBridge()
        with patch.dict(sys.modules, bridge=SimpleNamespace(Bridge=lambda: backend)), \
                patch.dict(os.environ, WATCHDOG_CHECK_ONLY='1'), \
                patch.object(sys, 'argv', ['settings.py', '--check-ui']):
            self.assertEqual(main(), 0)
            self.assertEqual(backend.calls, ['open'])
            self.assertTrue(backend.closed)


if __name__ == '__main__':
    unittest.main(warnings='once')
