# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Native GTK settings. Only an explicit Start action launches monitoring."""
import subprocess
import threading

import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gio, GLib, Gtk

import actions
import probe
from appearance import Appearance
from apps import AppList
from profiles import LAUNCHER, Profile, exclusive, monitoring, read, request_stop, shared, validate_themes

TITLE = "JAM Network Watchdog"
APP_ID = "io.github.JramJAM.NetworkWatchdog"


def label(text, style=None):
    view = Gtk.Label(label=text, xalign=0, wrap=True, max_width_chars=70)
    if style:
        view.get_style_context().add_class(style)
    return view


def button(text, clicked):
    view = Gtk.Button.new_with_mnemonic(text)
    view.connect("clicked", lambda _: clicked())
    return view


def scrolled(widget, height):
    container = Gtk.ScrolledWindow(min_content_height=height, shadow_type=Gtk.ShadowType.IN)
    container.add(widget)
    return container


def set_text(view, text):
    view.get_buffer().set_text(text)


def get_text(view):
    buf = view.get_buffer()
    return buf.get_text(*buf.get_bounds(), True)


class Editor(Gtk.ApplicationWindow):
    def __init__(self, app, profile):
        super().__init__(application=app, title=TITLE + " Settings")
        self.profile = profile
        self.dead = self.saving = False
        self.test_cancel = None
        self.child = None
        self.fields = {}
        self.set_default_size(800, 680)
        self.connect("delete-event", self.before_close)
        self.connect("destroy", self.destroyed)
        header = Gtk.HeaderBar(title=TITLE, show_close_button=True)
        self.set_titlebar(header)
        mode, palette = Gtk.Button(), Gtk.Button()
        header.pack_end(mode)
        header.pack_end(palette)
        self.header = header
        self.style = Appearance(self, palette, mode, profile.config, validate_themes, self.report)

        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=12, border_width=14)
        self.add(root)
        self.tabs = Gtk.Notebook()
        root.pack_start(self.tabs, True, True, 0)
        self.monitor_page()
        self.response_page()
        self.history_page()
        self.tabs.connect("switch-page", self.switch_page)
        self.status = label("Changes apply at the next monitor start.", "dim-label")
        root.pack_start(self.status, False, False, 0)
        footer = Gtk.Box(spacing=8)
        self.startup = button("Check startup", self.change_startup)
        self.start = button("Start monitor", self.change_monitor)
        self.reset = button("Restore defaults", self.defaults)
        self.save_button = button("_Save", self.save)
        self.save_button.get_style_context().add_class("suggested-action")
        for widget in (self.startup, self.start, self.reset):
            footer.add(widget)
        footer.pack_end(self.save_button, False, False, 0)
        footer.pack_end(button("_Close", self.close), False, False, 0)
        root.pack_start(footer, False, False, 0)
        self.footer = footer
        self.fill(profile.saved)
        self.baseline = self.values()
        self.update_startup()
        self.sync_monitor()
        self.timer = GLib.timeout_add_seconds(2, self.sync_monitor)
        self.refresh(True)
        if profile.damaged:
            self.status.set_text("Unreadable settings. Safe defaults shown. Save to keep a recovery copy and repair.")
        self.background(actions.capabilities, self.show_capabilities)

    def background(self, task, success, failure=None):
        def done(result, error):
            if not self.dead:
                if error:
                    (failure or self.report)(error)
                else:
                    success(result)
            return False

        def work():
            try:
                result = task()
            except ValueError as exc:
                GLib.idle_add(done, None, str(exc))
            except (OSError, subprocess.SubprocessError):
                GLib.idle_add(done, None, "Could not complete the operation. Check permissions and try again.")
            else:
                GLib.idle_add(done, result, None)
        threading.Thread(target=work, daemon=True).start()

    def ask(self, text, confirm=None):
        dialog = Gtk.MessageDialog(transient_for=self, modal=True, text=text,
                                   message_type=Gtk.MessageType.WARNING if confirm else Gtk.MessageType.ERROR)
        if confirm:
            dialog.add_buttons("Cancel", Gtk.ResponseType.CANCEL, confirm, Gtk.ResponseType.YES)
            dialog.set_default_response(Gtk.ResponseType.CANCEL)
        else:
            dialog.add_button("Close", Gtk.ResponseType.CLOSE)
        result = dialog.run()
        dialog.destroy()
        return result == Gtk.ResponseType.YES

    def report(self, text):
        self.ask(text)

    def page(self, name):
        panel = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10, border_width=16)
        area = Gtk.ScrolledWindow()
        area.add(panel)
        self.tabs.append_page(area, Gtk.Label(label=name))
        return panel

    def numbers(self, panel, keys):
        grid = Gtk.Grid(column_spacing=18, row_spacing=6)
        panel.pack_start(grid, False, False, 0)
        metadata = {field["Key"]: field for field in self.profile.schema["numbers"]}
        for index, key in enumerate(keys):
            spec = metadata[key]
            widget = Gtk.SpinButton.new_with_range(spec["Min"], spec["Max"], 1)
            widget.set_numeric(True)
            widget.set_width_chars(10)
            widget.get_accessible().set_name(spec["Label"])
            self.fields[key] = widget
            title = label(spec["Label"])
            title.set_hexpand(True)
            title.set_mnemonic_widget(widget)
            grid.attach(title, 0, index, 1, 1)
            grid.attach(widget, 1, index, 1, 1)

    def monitor_page(self):
        page = self.page("Monitoring")
        grid = Gtk.Grid(column_spacing=12, row_spacing=6, column_homogeneous=True)
        page.pack_start(grid, False, False, 0)
        for col, (key, title) in enumerate([("TARGETS", "Monitored hosts"), ("REQUIRED_HOSTS", "Required hosts")]):
            field = Gtk.TextView(accepts_tab=False, wrap_mode=Gtk.WrapMode.CHAR, left_margin=8, top_margin=6)
            field.get_accessible().set_name(title)
            self.fields[key] = field
            grid.attach(label(title), col, 0, 1, 1)
            grid.attach(scrolled(field, 82), col, 1, 1, 1)
        self.test_button = button("_Test hosts", self.test_hosts)
        row = Gtk.Box(spacing=12)
        row.add(self.test_button)
        row.add(label("Separate names or IP addresses with spaces or new lines.", "dim-label"))
        page.pack_start(row, False, False, 0)
        self.results = Gtk.TextView(editable=False, cursor_visible=False, wrap_mode=Gtk.WrapMode.CHAR,
                                    left_margin=8, top_margin=6)
        self.results.get_accessible().set_name("Host test results")
        set_text(self.results, "Test results will appear here. Testing hosts does not start the monitor.")
        page.pack_start(scrolled(self.results, 52), True, True, 0)
        row = Gtk.Box(spacing=16)
        row.add(label("Failure rule"))
        rule = Gtk.ComboBoxText()
        rule.get_accessible().set_name("Failure rule")
        for key, text in self.profile.schema["rules"].items():
            rule.append(key, text)
        rule.connect("changed", self.update_options)
        row.pack_start(rule, True, True, 0)
        self.fields["FAILURE_RULE"] = rule
        page.pack_start(row, False, False, 0)
        self.numbers(page, ["MAX_FAILS", "STARTUP_GRACE_SECONDS", "HOST_PING_DELAY", "NORMAL_INTERVAL"])

    def response_page(self):
        page = self.page("Failure response")
        for key, title in (("DRY_RUN", "Dry run — record what would happen without taking action"),
                           ("LOCK_WORKSTATION", "Lock the desktop session"),
                           ("SCHEDULE_SHUTDOWN", "Power off after a countdown")):
            widget = Gtk.CheckButton(label=title)
            self.fields[key] = widget
            page.pack_start(widget, False, False, 0)
        self.fields["SCHEDULE_SHUTDOWN"].connect("toggled", self.update_options)
        self.numbers(page, ["SHUTDOWN_DELAY_MINUTES", "COUNTDOWN_INTERVAL"])
        page.pack_start(label("Zero minutes requests immediate power-off. Recovery cancels a pending countdown.",
                              "dim-label"), False, False, 0)
        page.pack_start(label("Ask checked apps to close"), False, False, 0)
        self.apps = AppList(self)
        page.pack_start(self.apps, True, True, 0)
        self.capability = label("Checking desktop support…", "dim-label")
        page.pack_start(self.capability, False, False, 0)

    def show_capabilities(self, caps):
        missing = [title for key, title in (("lock", "lock"), ("apps", "close apps"), ("shutdown", "power off"))
                   if not caps[key]]
        self.capability.set_text("Unavailable in this session — " + ", ".join(missing) + ". Use dry run."
                                 if missing else "Live actions can close apps and lose unsaved work.")

    def update_options(self, *_):
        fields = self.fields
        fields["REQUIRED_HOSTS"].set_sensitive(fields["FAILURE_RULE"].get_active_id() == "Required")
        for key in ("SHUTDOWN_DELAY_MINUTES", "COUNTDOWN_INTERVAL"):
            fields[key].set_sensitive(fields["SCHEDULE_SHUTDOWN"].get_active())

    def history_page(self):
        page = self.page("Event history")
        self.history = Gtk.TextView(editable=False, cursor_visible=False, wrap_mode=Gtk.WrapMode.WORD_CHAR,
                                    left_margin=10, right_margin=10, top_margin=10, bottom_margin=10)
        self.history.get_accessible().set_name("Recent events")
        page.pack_start(scrolled(self.history, 200), True, True, 0)
        row = Gtk.Box(spacing=12)
        row.add(button("_Refresh", self.refresh))
        row.add(label("Up to 250 recent events, newest at the bottom.", "dim-label"))
        page.pack_start(row, False, False, 0)
        self.numbers(page, ["HISTORY_DAYS"])
        page.pack_start(label("Saving filters the view. Opening Settings removes older dated entries. "
                              "One day is 24 hours.", "dim-label"), False, False, 0)

    def switch_page(self, _, page, index):
        if index == 2:
            self.refresh()

    def refresh(self, opening=False):
        try:
            set_text(self.history, self.profile.history(opening) or "No events in the saved time range.")
            self.history.scroll_to_iter(self.history.get_buffer().get_end_iter(), 0, False, 0, 0)
        except (OSError, ValueError):
            self.status.set_text("Could not read or trim history. Check permissions and refresh.")

    def fill(self, data):
        for key, widget in self.fields.items():
            value = data[key]
            if isinstance(widget, Gtk.CheckButton):
                widget.set_active(value)
            elif isinstance(widget, Gtk.SpinButton):
                widget.set_value(value)
            elif isinstance(widget, Gtk.ComboBoxText):
                widget.set_active_id(value)
            else:
                set_text(widget, "\n".join(value.split()))
        self.apps.load(data["CLOSE_APPS"])
        self.update_options()

    def values(self):
        result = dict(self.profile.saved)
        for key, widget in self.fields.items():
            if isinstance(widget, Gtk.CheckButton):
                result[key] = widget.get_active()
            elif isinstance(widget, Gtk.SpinButton):
                result[key] = widget.get_value_as_int()
            elif isinstance(widget, Gtk.ComboBoxText):
                result[key] = widget.get_active_id()
            else:
                result[key] = get_text(widget)
        result["CLOSE_APPS"] = self.apps.values()
        return result

    def defaults(self):
        if self.ask("Replace the current edits with dry-run defaults? Save to keep the change.", "Restore"):
            self.fill(self.profile.schema["defaults"])

    def test_hosts(self):
        if self.test_cancel:
            self.test_cancel.set()
            self.test_button.set_sensitive(False)
            self.status.set_text("Canceling the host test…")
            return
        self.test_cancel = cancel = threading.Event()
        targets = get_text(self.fields["TARGETS"])
        self.test_button.set_label("Cancel test")
        self.status.set_text("Testing hosts…")
        set_text(self.results, "")

        def work():
            lines = []
            for host in shared("hosts", targets)["names"]:
                if cancel.is_set():
                    break
                try:
                    lines.append(("Reply from " if probe.reply(host) else "No reply from ") + host)
                except OSError:
                    lines.append("Could not test " + host + ". Check the name and ping permissions.")
                GLib.idle_add(self.show_results, cancel, "\n".join(lines))
            return "Test canceled." if cancel.is_set() else "Host test finished."

        def finish(message):
            self.test_cancel = None
            self.test_button.set_label("_Test hosts")
            self.test_button.set_sensitive(True)
            self.status.set_text(message)
        self.background(work, finish, finish)

    def show_results(self, cancel, text):
        if not self.dead and not cancel.is_set():
            set_text(self.results, text)

    def busy(self, saving):
        self.saving = saving
        self.footer.set_sensitive(not saving)
        self.tabs.set_sensitive(not saving)

    def save(self):
        if self.saving:
            return
        values = self.values()
        self.busy(True)
        self.status.set_text("Checking settings…")

        def validate():
            data = self.profile.validate(values)
            if not data["DRY_RUN"]:
                caps = actions.capabilities()
                if ((data["LOCK_WORKSTATION"] and not caps["lock"]) or
                        (data["SCHEDULE_SHUTDOWN"] and not caps["shutdown"]) or
                        (any(row["Enabled"] for row in data["CLOSE_APPS"]) and not caps["apps"])):
                    raise ValueError("A selected action is unavailable. Use dry run or uncheck it.")
            return data

        def failed(message):
            self.busy(False)
            self.status.set_text("Settings were not saved.")
            self.report(message)

        def commit(data):
            self.busy(False)
            if self.profile.damaged and not self.ask("Back up the unreadable file and save these settings?", "Repair"):
                self.status.set_text("The original file is unchanged.")
                return
            if not data["DRY_RUN"] and not self.ask(self.warning(data), "Save live settings"):
                self.status.set_text("Live settings were not saved.")
                return
            try:
                self.profile.save(data)
            except OSError:
                failed("Settings changed or could not be written. Check permissions and reopen before retrying.")
                return
            self.fill(data)
            self.baseline = self.values()
            self.refresh()
            self.status.set_text("Saved. Restart the monitor to apply these settings.")
        self.background(validate, commit, failed)

    @staticmethod
    def warning(settings):
        selected = []
        if settings["LOCK_WORKSTATION"]:
            selected.append("lock the session")
        count = sum(row["Enabled"] for row in settings["CLOSE_APPS"])
        if count:
            selected.append(f"ask all eligible copies of {count} checked apps to close")
        if settings["SCHEDULE_SHUTDOWN"]:
            selected.append(f"request power-off after {settings['SHUTDOWN_DELAY_MINUTES']} minutes")
        if not selected:
            return "Dry run is off. No actions are selected."
        return "A failure can " + ", ".join(selected) + ". Unsaved work may be lost."

    def update_startup(self):
        try:
            self.auto = actions.startup_state(LAUNCHER)
            self.startup.set_label("Disable at startup" if self.auto else "Enable at startup")
        except (OSError, ValueError):
            self.auto = None
            self.startup.set_label("Check startup")
            self.status.set_text("Check the autostart directory for a different or modified Watchdog entry.")

    def change_startup(self):
        if self.auto is None:
            self.update_startup()
            return
        enable = not self.auto
        if enable and not self.ask("Automatically start monitoring at desktop sign-in with the saved settings?",
                                   "Enable at startup"):
            return
        try:
            actions.set_startup(LAUNCHER, enable)
            self.status.set_text("Startup updated. Any running monitor is unchanged.")
        except (ValueError, OSError):
            self.report("Could not update Startup. Check the folder and launcher permissions.")
        self.update_startup()

    def sync_monitor(self):
        if self.child and self.child.poll() is not None:
            if self.child.returncode:
                self.status.set_text("The monitor stopped with an error. Check Event history.")
            self.child = None
        try:
            self.running = monitoring(self.profile.data)
            self.start.set_sensitive(self.running or not self.child)
            self.start.set_label("Stop monitor" if self.running else "Start monitor")
            self.header.set_subtitle("Monitoring" if self.running else "Monitor stopped")
        except OSError:
            self.start.set_sensitive(False)
            self.header.set_subtitle("Monitor state unavailable")
        return True

    def change_monitor(self):
        try:
            if self.running:
                if self.ask("Stop monitoring and cancel any Watchdog countdown?", "Stop monitor"):
                    request_stop(self.profile.data)
                    self.status.set_text("Stop requested. Waiting for the current check to finish.")
            elif self.profile.damaged or self.baseline != self.values():
                self.report("Save or discard your changes before starting the monitor.")
            elif self.profile.saved["DRY_RUN"] or self.ask(self.warning(self.profile.saved), "Start live monitor"):
                if read(self.profile.path) != self.profile.original:
                    self.report("Settings changed. Reopen before starting the monitor.")
                    return
                self.child = subprocess.Popen([LAUNCHER, "--monitor"], start_new_session=True,
                                              stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                              stderr=subprocess.DEVNULL)
                self.start.set_sensitive(False)
                self.status.set_text("Starting the monitor. Check Event history for the active settings.")
        except OSError:
            self.report("Could not change monitoring. Check the launcher and folder permissions.")

    def before_close(self, *_):
        return self.saving or (self.values() != self.baseline and not self.ask("Discard unsaved edits?", "Discard"))

    def destroyed(self, *_):
        self.dead = True
        GLib.source_remove(self.timer)
        if self.test_cancel:
            self.test_cancel.set()


def run():
    app = Gtk.Application(application_id=APP_ID)
    lock = None
    failed = False

    def activate(application):
        nonlocal lock, failed
        if application.get_active_window():
            application.get_active_window().present()
            return
        try:
            profile = Profile()
            lock = exclusive(profile.config / "editor.lock")
            lock.__enter__()
            Editor(application, profile).show_all()
        except (OSError, ValueError):
            failed = True
            dialog = Gtk.MessageDialog(text="Could not open Settings. Check for another editor, profile "
                                       "permissions and PowerShell 7.6.", buttons=Gtk.ButtonsType.CLOSE,
                                       message_type=Gtk.MessageType.ERROR)
            dialog.run()
            dialog.destroy()
            application.quit()

    app.connect("activate", activate)
    quit_action = Gio.SimpleAction.new("quit", None)
    quit_action.connect("activate", lambda *_: app.get_active_window() and app.get_active_window().close())
    app.add_action(quit_action)
    app.set_accels_for_action("app.quit", ["<Primary>q"])
    try:
        status = app.run([])
        return 1 if failed else status
    finally:
        if lock:
            lock.__exit__(None, None, None)
