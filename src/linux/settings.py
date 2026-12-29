# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Linux Settings frontend. The monitor is never started by this process."""

import os
import sys
import threading

import gi

gi.require_version('Gtk', '3.0')
gi.require_version('Gdk', '3.0')
from gi.repository import Gdk, Gio, GLib, GObject, Gtk

from widgets import ActionList, Appearance, add_shade, button, column, dialog, label, notice, row, scroll, text_view


TITLE = 'JAM Network Watchdog Settings'


def text(view):
    buffer = view.get_buffer()
    return buffer.get_text(*buffer.get_bounds(), True)


def split(left, right):
    """Stack the columns when the desktop or font size leaves too little space."""
    columns = row(left, right)
    columns.set_spacing(24)
    columns.set_homogeneous(True)

    def resize(box, allocation):
        width = box.create_pango_layout('M' * 34).get_pixel_size()[0]
        single = allocation.width < max(760, 2 * width + box.get_spacing())
        box.set_orientation(Gtk.Orientation.VERTICAL if single else Gtk.Orientation.HORIZONTAL)
        box.set_homogeneous(not single)

    columns.connect('size-allocate', resize)
    return columns


class Settings(Gtk.ApplicationWindow):
    def __init__(self, app, bridge, probe_factory, model):
        super().__init__(application=app, title=TITLE, icon_name='network-wired')
        self.request = bridge.request
        self.probe_factory = probe_factory
        self.current_test = None
        self.defaults = model['defaults']
        self.set_default_size(976, 706)
        self.appearance = Appearance(self, model)
        self.connect('destroy', self.cleanup)
        self.connect('delete-event', lambda *_: not self.discard())
        self.connect('key-press-event', self.key_press)
        overlay = Gtk.Overlay()
        self.add(overlay)
        body = column(12, 15)
        overlay.add(body)
        corner = Gtk.EventBox(visible_window=False, above_child=True, halign=Gtk.Align.START,
                              valign=Gtk.Align.START, width_request=8, height_request=8)
        corner.add_events(Gdk.EventMask.BUTTON_PRESS_MASK)
        corner.connect('button-press-event', self.license)
        overlay.add_overlay(corner)
        add_shade(self, overlay)
        title = label(TITLE, True)
        title.set_hexpand(True)
        mark = Gtk.Image.new_from_icon_name('network-wired-symbolic', Gtk.IconSize.LARGE_TOOLBAR)
        body.add(row(mark, title, self.appearance.palette, self.appearance.toggle))
        self.tabs = Gtk.Notebook(scrollable=True, vexpand=True)
        body.add(self.tabs)
        pages = []
        for name in model['tabs']:
            page = column(12, 16)
            pane = scroll(page, 205)
            pane.set_shadow_type(Gtk.ShadowType.NONE)
            self.tabs.append_page(pane, Gtk.Label(label=name))
            pages.append(page)

        self.inputs = {}
        self.checks = {key: Gtk.CheckButton(label=caption) for key, caption in model['labels'].items()}
        self.groups = {item['Key']: ActionList(self, item) for item in model['actions']}
        self.monitoring(pages[0], model)
        self.failure(pages[1], model)
        self.recovery(pages[2])
        self.history(pages[3], model)
        self.tabs.connect('switch-page', self.change_page)

        self.status = label()
        self.status.set_hexpand(True)
        self.apply_button = button('Apply', self.apply,
                                   'Save all tabs and enable automatic startup at the next sign-in')
        self.apply_button.get_style_context().add_class('suggested-action')
        self.reset_button = button('Restore defaults', self.restore)
        self.disable_button = button('Disable at startup', self.disable,
                                     'Remove automatic startup without saving edits or stopping the monitor')
        self.startup = label()
        self.startup.set_hexpand(True)
        # Give wrapping labels a useful width before the first configure.
        # Otherwise GTK can request a footer hundreds of pixels tall.
        for message in (self.startup, self.status):
            message.set_width_chars(18)
        body.add(row(self.startup, self.disable_button))
        body.add(Gtk.Separator())
        body.add(row(self.reset_button, self.status, self.apply_button, button('Close', self.close)))
        self.accept(model)

    def key_press(self, _, event):
        if event.keyval == Gdk.KEY_Escape:
            self.close()
            return True
        return False

    def license(self, _, event):
        if event.button != 1 or not event.state & Gdk.ModifierType.SHIFT_MASK:
            return False
        try:
            source = self.request('license')['text']
        except ValueError as exc:
            notice(self, 'License unavailable', str(exc))
            return True
        with dialog(self, 'JAM Network Watchdog License', 650, 520) as (window, content):
            view = text_view('License text')
            view.get_buffer().set_text(source)
            content.add(scroll(view))
            window.add_button('Close', Gtk.ResponseType.CLOSE)
            window.show_all()
            window.run()
        return True

    def numbers(self, model, page):
        grid = Gtk.Grid(row_spacing=6, column_spacing=10)
        fields = (field for field in model['numbers'] if field['Page'] == page)
        for index, spec in enumerate(fields):
            title = label(spec['Label'])
            title.set_hexpand(True)
            control = Gtk.SpinButton.new_with_range(spec['Min'], spec['Max'], 1)
            control.set_numeric(True)
            control.set_width_chars(len(str(spec['Max'])))
            control.get_accessible().set_name(spec['Label'])
            title.set_mnemonic_widget(control)
            grid.attach(title, 0, index, 1, 1)
            grid.attach(control, 1, index, 1, 1)
            self.inputs[spec['Key']] = control
        return grid

    def monitoring(self, page, model):
        left, right = column(), column()
        page.add(split(left, right))
        left.add(label('Monitored hosts', True))
        left.add(label('Enter one hostname or IP address per line.'))
        self.hosts = text_view('Monitored hosts', True)
        left.add(scroll(self.hosts, 124))
        self.test_button = button('Test hosts', self.test_hosts)
        self.test_status = label('Run a one-time ping test.')
        left.add(row(self.test_button, self.test_status))
        left.add(label('Host test results', True))
        self.results = text_view('Host test results')
        left.add(scroll(self.results, 95))
        right.add(label('Failure rule', True))
        self.rule = Gtk.ComboBoxText()
        self.rule.get_accessible().set_name('Failure rule')
        for key, caption in model['rules'].items():
            self.rule.append(key, caption)
        right.add(self.rule)
        hint = label()
        right.add(hint)
        required = column(6)
        required.add(label('Required hosts from the monitored list'))
        self.required = text_view('Required hosts', True)
        required.add(scroll(self.required, 60))
        right.add(required)

        def update_rule(combo):
            key = combo.get_active_id()
            hint.set_text(model['hints'][key])
            required.set_sensitive(key == 'Required')

        self.rule.connect('changed', update_rule)
        right.add(label('Timing', True))
        right.add(self.numbers(model, 0))

    def failure(self, page, model):
        left = column()
        page.add(split(left, self.groups['CLOSE_APPS']))
        left.add(label('Actions', True))
        left.add(self.checks['DRY_RUN'])
        left.add(label('Dry run logs failure and recovery actions without performing them.'))
        left.add(label('Watchdog runs checked actions when the failure rule reaches its threshold.'))
        left.add(self.checks['LOCK_WORKSTATION'])
        shutdown = self.checks['SCHEDULE_SHUTDOWN']
        left.add(shutdown)
        timing = column()
        timing.add(label('Shutdown timing', True))
        timing.add(self.numbers(model, 1))
        timing.add(label('In live mode, a delay of zero requests an immediate shutdown. '
                         'You may lose unsaved work.'))
        left.add(timing)
        shutdown.bind_property('active', timing, 'sensitive', GObject.BindingFlags.SYNC_CREATE)

    def recovery(self, page):
        dry = Gtk.CheckButton(label='Dry run (both responses)')
        self.checks['DRY_RUN'].bind_property('active', dry, 'active',
            GObject.BindingFlags.SYNC_CREATE | GObject.BindingFlags.BIDIRECTIONAL)
        title = label('When all hosts recover', True)
        title.set_hexpand(True)
        page.add(row(title, dry))
        page.add(label('After a confirmed outage, checked actions run once when every monitored host '
                       'replies in the same round. Dry run only logs these actions.'))
        page.add(split(self.groups['RECOVERY_APPS'], self.groups['RECOVERY_COMMANDS']))

    def history(self, page, model):
        page.add(label('Recent events', True))
        page.add(label('Host, app and command numbers refer to the lists when monitoring started.'))
        self.events = text_view('Event history')
        page.add(scroll(self.events, 170))
        page.add(label('Apply to filter the view. Older entries are deleted the next time Settings opens. '
                       'Each day covers 24 hours.'))
        self.event_status = label()
        self.event_status.set_hexpand(True)
        page.add(row(button('Refresh', self.refresh), self.event_status, self.numbers(model, 3)))

    def change_page(self, _, page, index):
        if index == 3:
            self.refresh()

    def refresh(self):
        try:
            self.display_events(self.request('history')['events'])
        except ValueError as exc:
            self.event_status.set_text(str(exc))

    def display_events(self, entries):
        buffer = self.events.get_buffer()
        buffer.set_text('\n'.join(entries))
        buffer.place_cursor(buffer.get_end_iter())
        self.events.scroll_mark_onscreen(buffer.get_insert())
        self.event_status.set_text(f'{len(entries)} recent events' if entries else 'No recent events.')

    def load(self, values):
        self.hosts.get_buffer().set_text('\n'.join(values['TARGETS'].split()))
        self.required.get_buffer().set_text('\n'.join(values['REQUIRED_HOSTS'].split()))
        self.rule.set_active_id(values['FAILURE_RULE'])
        for key, field in self.checks.items():
            field.set_active(values[key])
        for key, field in self.inputs.items():
            field.set_value(values[key])
        for key, group in self.groups.items():
            group.load(values[key])

    def values(self):
        values = dict(TARGETS=' '.join(text(self.hosts).split()),
                      REQUIRED_HOSTS=' '.join(text(self.required).split()),
                      FAILURE_RULE=self.rule.get_active_id())
        values.update((key, field.get_active()) for key, field in self.checks.items())
        for key, field in self.inputs.items():
            field.update()
            values[key] = field.get_value_as_int()
        values.update((key, group.values()) for key, group in self.groups.items())
        return values

    def discard(self):
        return self.values() == self.saved or notice(
            self, 'Unsaved changes', 'Discard your edits? Choose Cancel to go back and save them.', 'Discard')

    def restore(self):
        if self.discard():
            self.load(self.defaults)
            self.status.set_text('Defaults loaded. Choose Apply to save them.')

    def accept(self, result):
        self.load(result['values'])
        self.saved = self.values()
        self.show_status(result)
        self.display_events(result['events'])

    def show_status(self, result):
        self.status.set_text(result['status'])
        self.disable_button.set_sensitive(result['startup'])
        state = 'On' if result['startup'] else 'Off'
        self.startup.set_text(f'Start at sign-in · {state}     Apply saves all tabs and enables startup.')

    def disable(self):
        try:
            self.show_status(self.request('disable'))
        except ValueError as exc:
            notice(self, 'Cannot disable startup', str(exc))

    def apply(self):
        values = self.values()
        try:
            warnings = self.request('validate', values=values)['warnings']
            if warnings and not notice(self, 'Review before applying', '\n\n'.join(warnings), 'Apply settings'):
                return
            self.accept(self.request('apply', values=values))
        except ValueError as exc:
            notice(self, 'Cannot apply settings', str(exc))

    def test_hosts(self):
        if self.current_test:
            self.current_test.set()
            self.current_test = None
            self.test_button.set_label('Test hosts')
            self.test_status.set_text('Host test canceled.')
            return
        self.results.get_buffer().set_text('')
        try:
            names = self.request('hosts', text=text(self.hosts))['names']
        except ValueError as exc:
            self.test_status.set_text('Check the host list.')
            self.results.get_buffer().set_text(str(exc))
            return
        self.test_button.set_label('Cancel test')
        self.test_status.set_text('Testing hosts…')
        self.current_test = threading.Event()
        threading.Thread(target=self.probe, args=(self.current_test, names), daemon=True).start()

    def probe(self, canceled, names):
        # Only this thread touches the test bridge. Cancel discards a late
        # reply and prevents any further probe, even if another test starts.
        bridge = None
        try:
            bridge = self.probe_factory()
            complete = True
            for index, name in enumerate(names, 1):
                if canceled.is_set():
                    return
                result = bridge.request('probe', name=name)['result']
                complete &= result.startswith('Reply from ')
                GLib.idle_add(self.test_update, canceled, f'Tested {index} of {len(names)}',
                              f'{name}  {result}\n')
            message = 'Host test complete.' if complete else 'Some hosts did not reply.'
        except ValueError as exc:
            message = str(exc)
        finally:
            if bridge is not None:
                bridge.close()
        GLib.idle_add(self.test_update, canceled, message)

    def test_update(self, task, message, line=None):
        if self.current_test is not task:
            return False
        self.test_status.set_text(message)
        if line is None:
            self.current_test = None
            self.test_button.set_label('Test hosts')
        else:
            buffer = self.results.get_buffer()
            buffer.insert(buffer.get_end_iter(), line)
            self.results.scroll_mark_onscreen(buffer.get_insert())
        return False

    def cleanup(self, *_):
        if self.current_test:
            self.current_test.set()
            self.current_test = None
        self.appearance.close()


def main():
    check = sys.argv[1:] == ['--check-ui']
    if sys.argv[1:] and (not check or os.getenv('WATCHDOG_CHECK_ONLY') != '1'):
        return 2
    if not Gtk.init_check()[0]:
        print('Settings requires a graphical desktop.', file=sys.stderr)
        return 1
    from bridge import Bridge
    flags = Gio.ApplicationFlags.NON_UNIQUE if check else Gio.ApplicationFlags.FLAGS_NONE
    app = Gtk.Application(application_id='io.github.JramJAM.NetworkWatchdog.Settings', flags=flags)
    bridge = None
    # A secondary instance hands activation to the primary without calling
    # activate() here. That handoff should also return success.
    result = int(check)

    def mapped(window):
        nonlocal result
        if window.get_mapped() and window.tabs.get_n_pages() == 4:
            print('Settings mapped on', window.get_display().__gtype__.name)
            result = 0
        window.destroy()
        return False

    def activate(application):
        nonlocal bridge, result
        window = application.get_active_window()
        if window:
            window.present()
            return
        result = 1
        try:
            bridge = Bridge()
            model = bridge.request('open')
            window = Settings(application, bridge, Bridge, model)
            if check:
                window.set_sensitive(False)
                GLib.timeout_add(200, mapped, window)
            window.show_all()
            if not check:
                result = 0
        except ValueError as exc:
            if check:
                print('Settings check failed.', file=sys.stderr)
            else:
                notice(None, 'Cannot open Settings', str(exc))
            application.quit()

    app.connect('activate', activate)
    try:
        return app.run([sys.argv[0]]) or result
    finally:
        if bridge is not None:
            bridge.close()


if __name__ == '__main__':
    sys.exit(main())
