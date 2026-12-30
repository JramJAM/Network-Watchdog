# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Exercise the real GTK controls with only an in-memory model, never a monitor."""

import json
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


def bundled_themes():
    source = Path(__file__).resolve().parents[1] / 'assets' / 'JAM Themes.json'
    themes = json.loads(source.read_text(encoding='utf-8'))['themes']
    for theme in themes:
        theme['partnerKey'] = 'theme:' + theme['pairedThemeId']
        theme['personal'] = False
    return themes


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
                startup=False, events=[], status='Ready', themes=bundled_themes(), mode='System',
                libraryWarning='')


class FakeBridge:
    def __init__(self):
        self.calls = []
        self.closed = False
        self.block = threading.Event()
        self.block.set()
        self.model = fixture()
        self.exports = []

    def request(self, op, **args):
        self.calls.append(op)
        if op in ('open', 'themes'):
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
            self.model['mode'] = args['mode']
            return args
        if op == 'processes':
            return dict(names=['sample'])
        if op == 'import':
            item = dict(self.model['themes'][0], id='example', partnerKey=None, name='Night & day', personal=True)
            self.model['themes'] = [*self.model['themes'], item]
            return dict(self.model, message='Added 1 theme.')
        if op == 'remove':
            self.model['themes'] = [theme for theme in self.model['themes']
                                    if 'theme:' + theme['id'] != args['key']]
            if self.model['mode'] == args['key']:
                self.model['mode'] = 'System'
            return dict(self.model, message='Removed 1 theme.')
        if op == 'export':
            self.exports.append(args)
            return dict(self.model, message='Exported.')
        raise AssertionError('Unexpected operation')

    def close(self):
        self.closed = True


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

    def run_dialog(self, launch, verify):
        def run():
            window = next(w for w in Gtk.Window.list_toplevels() if isinstance(w, Gtk.Dialog)
                          and w.get_mapped() and w.get_transient_for() == parent)
            try:
                verify(window)
            except Exception:
                self.errors.append(sys.exc_info())
            finally:
                window.response(Gtk.ResponseType.CLOSE)
            return False

        parent = self.window.appearance.open_picker
        parent = parent.window if parent else self.window
        GLib.idle_add(run)
        launch()
        if self.errors:
            raise self.errors.pop(0)[1]

    def test_theme_toolbar(self):
        app = self.window.appearance
        settings = Gtk.Settings.get_default()
        self.addCleanup(setattr, settings.props, 'gtk_enable_animations', settings.props.gtk_enable_animations)
        settings.props.gtk_enable_animations = False
        first = 'Light' if app.dark else 'Dark'
        app.toggle.clicked()
        self.assertEqual(app.mode, first)
        self.assertIsNone(app.fade)
        app.toggle.clicked()
        self.assertEqual(app.mode, 'Dark' if first == 'Light' else 'Light')
        self.assertIn('Right-click', app.toggle.get_tooltip_text())
        for mouse_button in (3, 1):
            event = Gdk.Event.new(Gdk.EventType.BUTTON_PRESS)
            event.button = mouse_button
            event.state = Gdk.ModifierType.SHIFT_MASK if mouse_button == 1 else 0
            app.toggle.emit('button-press-event', event)
            self.assertEqual(app.mode, 'System')
            app.toggle.clicked()
        self.assertNotIn('apply', self.backend.calls)

    def test_empty_library_and_warning(self):
        app = self.window.appearance
        self.backend.model.update(mode='System', themes=[], libraryWarning='Check the library.')

        def empty(window):
            picker = app.open_picker
            self.assertEqual(len(picker.cards), 1)
            self.assertEqual(window.get_focus(), picker.cards[0].button)
            self.assertTrue(picker.cards[0].button.get_active())
            self.assertIn('Add/remove themes', picker.hint.get_text())
            self.assertEqual(picker.status.get_text(), 'Check the library.')

        self.run_dialog(app.palette.clicked, empty)
        self.assertNotIn('mode', self.backend.calls)

    def test_picker_refreshes_active_colors_and_selection(self):
        app = self.window.appearance
        self.window.inputs['MAX_FAILS'].set_value(88)
        original = app.themes[0]
        selected = 'theme:' + original['id']
        app.select(self.window, selected)
        replacement = dict(original, name='Revised', partnerKey=None, personal=True)
        replacement['swatches'] = dict(original['swatches'])
        replacement['swatches'][original['roles']['primaryText']] = '#102030'
        self.backend.model['themes'] = [replacement]

        def revised(window):
            cards = app.open_picker.cards
            self.assertEqual(len(cards), 2)
            self.assertEqual(cards[1].current['name'], 'Revised')
            self.assertTrue(cards[1].button.get_active())
            self.assertIsNone(cards[1].preview)
            self.assertEqual(app.mode, selected)

            def color_changed():
                rgb = window.get_style_context().get_color(window.get_state_flags())
                return tuple(round(c * 255) for c in (rgb.red, rgb.green, rgb.blue)) == (16, 32, 48)

            until(color_changed)

        self.run_dialog(app.palette.clicked, revised)
        self.backend.model.update(mode='System', themes=[])
        self.run_dialog(app.palette.clicked, lambda _: self.assertEqual(app.mode, 'System'))
        self.assertEqual(self.backend.calls.count('themes'), 2)
        self.assertEqual(self.backend.calls.count('mode'), 1)
        self.assertEqual(self.window.values()['MAX_FAILS'], 88)
        self.assertNotIn('apply', self.backend.calls)

    def test_theme_picker(self):
        app = self.window.appearance
        self.window.inputs['MAX_FAILS'].set_value(88)
        settings = Gtk.Settings.get_default()
        prior = settings.props.gtk_theme_name
        self.addCleanup(setattr, settings.props, 'gtk_theme_name', prior)
        settings.props.gtk_theme_name = 'Adwaita'

        def choose(window):
            picker = app.open_picker
            window.resize(1024, 680)
            until(lambda: picker.columns == 3 and picker.cards[0].cell.get_allocated_width() > 800)
            self.assertEqual(len(picker.cards), 14)
            self.assertTrue(picker.cards[0].button.get_active())
            self.assertEqual(window.get_focus(), picker.cards[0].button)
            names = [c.current['name'] for c in picker.cards[1:]]
            self.assertEqual(names, sorted(names))
            self.assertTrue(all(c.partner for c in picker.cards[1:]))
            settings.props.gtk_theme_name = 'Adwaita-dark'
            self.assertTrue(all(c.current['appearance'] == 'dark' for c in picker.cards[1:]))
            settings.props.gtk_theme_name = 'Adwaita'
            self.assertTrue(all(c.current['appearance'] == 'light' for c in picker.cards[1:]))
            card = picker.cards[1]
            card.button.grab_focus()
            window.child_focus(Gtk.DirectionType.TAB_FORWARD)
            self.assertEqual(window.get_focus(), card.preview)
            picker.cards[-1].preview.grab_focus()
            window.child_focus(Gtk.DirectionType.TAB_FORWARD)
            self.assertEqual(window.get_focus(), picker.manage)
            window.child_focus(Gtk.DirectionType.TAB_BACKWARD)
            self.assertEqual(window.get_focus(), picker.cards[-1].preview)
            card.preview.grab_focus()
            card.preview.clicked()
            self.assertEqual(card.current['appearance'], 'dark')
            self.assertEqual(app.mode, 'System')
            self.assertNotIn('mode', self.backend.calls)
            app.update()
            self.assertEqual(card.current['appearance'], 'dark')
            card.button.grab_focus()
            event = Gdk.Event.new(Gdk.EventType.KEY_PRESS)

            def press(key):
                event.keyval = key
                self.assertTrue(window.emit('key-press-event', event))

            press(Gdk.KEY_Return)
            self.assertTrue(app.dark and card.button.get_active())
            self.assertTrue(all(c.current['appearance'] == 'dark' for c in picker.cards[1:]))
            self.assertIn('Apple (Dark)', picker.status.get_text())
            applied = app.mode
            card.preview.clicked()
            self.assertFalse(card.button.get_active())
            self.assertEqual(app.mode, applied)
            self.assertIn('Apple (Dark)', picker.status.get_text())
            card.preview.clicked()
            self.assertTrue(card.button.get_active())
            until(lambda: app.fade is None)
            def foreground(target):
                color = target.get_style_context().get_color(target.get_state_flags())
                return '#%02X%02X%02X' % tuple(round(v * 255) for v in (color.red, color.green, color.blue))

            expected = card.current['swatches'][card.current['roles']['primaryText']]
            until(lambda: all(foreground(w) == expected for w in (self.window, window, card.button)))
            capture = os.getenv('WATCHDOG_PICKER_CAPTURE')
            if capture:
                # Run under Xvfb. Only the real picker, with bundled themes and
                # a disposable in-memory Settings profile, is captured.
                self.assertEqual(window.get_display().__gtype__.name, 'GdkX11Display')
                picker.pane.get_vadjustment().set_value(0)
                for item in picker.cards:
                    item.button.set_has_tooltip(False)
                    if item.preview:
                        item.preview.set_has_tooltip(False)
                end = time.monotonic() + .4
                until(lambda: time.monotonic() > end)
                image = Gdk.pixbuf_get_from_window(window.get_window(), 0, 0, *window.get_size())
                with open(capture, 'xb') as output:
                    output.write(image.save_to_bufferv('png', [], [])[1])
            press(Gdk.KEY_Right)
            self.assertEqual(window.get_focus(), picker.cards[2].button)
            press(Gdk.KEY_Down)
            target = picker.cards[5].button
            self.assertEqual(window.get_focus(), target)
            window.resize(720, 560)
            until(lambda: picker.columns == 2)
            window.resize(420, 530)
            until(lambda: picker.columns == 1)
            self.assertEqual(window.get_focus(), target)
            press(Gdk.KEY_End)
            self.assertTrue(picker.cards[-1].button.get_active())
            press(Gdk.KEY_Home)
            self.assertEqual(app.mode, 'System')
            press(Gdk.KEY_Down)
            self.assertTrue(card.button.get_active())
            card.preview.clicked()
            press(Gdk.KEY_space)
            self.assertEqual(app.mode, applied)
            press(Gdk.KEY_Escape)

        self.run_dialog(app.palette.clicked, choose)
        self.assertEqual(self.window.get_focus(), app.palette)
        self.assertIn('Apple (Light)', app.toggle.get_tooltip_text())
        app.toggle.clicked()
        self.assertFalse(app.dark)
        self.assertIn('Apple (Dark)', app.toggle.get_tooltip_text())
        app.toggle.clicked()
        self.assertTrue(app.dark)
        persisted = app.mode
        settings.props.gtk_theme_name = 'HighContrast'
        self.assertTrue(app.contrast)
        self.assertFalse(app.providers)
        self.assertIsNone(app.fade)
        settings.props.gtk_theme_name = 'Adwaita'
        self.assertEqual(app.mode, persisted)
        self.assertTrue(app.dark)

        def reopen(window):
            self.assertEqual(window.get_focus(), app.open_picker.cards[1].button)
            self.assertTrue(all(c.current['appearance'] == 'dark' for c in app.open_picker.cards[1:]))

        self.run_dialog(app.palette.clicked, reopen)
        self.assertEqual(self.window.values()['MAX_FAILS'], 88)
        self.assertNotIn('apply', self.backend.calls)

    def test_manager_and_unpaired(self):
        app = self.window.appearance
        app.select(self.window, 'Light')
        app.themes[0]['name'] = 'Alpha'
        app.themes[1]['name'] = 'Zulu'

        def manager(window):
            with patch('widgets.choose_files', return_value=['example.json']):
                find(window, Gtk.Button, 'Add themes…').clicked()
            self.assertEqual(len(app.themes), 27)
            menu = find(window, Gtk.MenuButton).get_popup()
            with patch('widgets.export_path', return_value='new.json'), \
                    patch('widgets.export_folder', return_value='new-folder'):
                for caption in ('Export theme…', 'Export light and dark together…',
                                'Export light and dark separately…'):
                    find(menu, Gtk.MenuItem, caption).activate()
                find(window, Gtk.Button, 'Export whole collection…').clicked()
                rows = find(window, Gtk.ScrolledWindow).get_child().get_child()
                find(rows.get_children()[-1], Gtk.Button, 'Export…').clicked()
            self.assertEqual([op['kind'] for op in self.backend.exports],
                             ['single', 'linked', 'separate', 'all', 'single'])
            self.assertEqual(self.backend.exports[2], dict(kind='separate', path='new-folder',
                                                         key='theme:' + app.themes[0]['id']))
            self.assertEqual(self.backend.exports[-1]['key'], 'theme:example')
            with patch('widgets.export_folder', return_value=None):
                find(menu, Gtk.MenuItem, 'Export light and dark separately…').activate()
            self.assertEqual(len(self.backend.exports), 5)

        def picker(window):
            gallery = app.open_picker
            renamed = gallery.cards[1]
            renamed.preview.grab_focus()
            renamed.preview.clicked()
            self.assertIs(renamed, gallery.cards[-1])
            self.assertEqual(window.get_focus(), renamed.preview)
            self.run_dialog(gallery.manage.clicked, manager)
            self.assertEqual(window.get_focus(), gallery.manage)
            self.assertEqual(gallery.cards[-1].current['name'], 'Zulu')
            fixed = next(c for c in gallery.cards[1:] if c.current['id'] == 'example')
            self.assertIsNone(fixed.preview)
            fixed.button.clicked()
            self.assertEqual(app.mode, 'theme:example')

        self.run_dialog(app.palette.clicked, picker)
        app.toggle.clicked()
        self.assertEqual(app.mode, 'Dark')
        app.select(self.window, 'theme:example')

        def remove(window):
            rows = find(window, Gtk.ScrolledWindow).get_child().get_child()
            target = find(rows.get_children()[-1], Gtk.Button, 'Remove…')
            with patch('widgets.notice', return_value=False) as confirm:
                find(rows.get_children()[0], Gtk.Button, 'Remove…').clicked()
                self.assertIn('JAM Themes.json', confirm.call_args.args[2])
                target.clicked()
                self.assertIn('User Themes.json', confirm.call_args.args[2])
            self.assertEqual(app.mode, 'theme:example')
            with patch('widgets.notice', return_value=True):
                target.clicked()
            self.assertEqual(app.mode, 'System')
            self.assertEqual(len(app.themes), 26)

        self.run_dialog(lambda: app.manage(self.window), remove)

    def test_license_dialog(self):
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
