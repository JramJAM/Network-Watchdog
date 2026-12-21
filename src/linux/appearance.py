# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""GTK appearance controls. The shared Watchdog validator owns the theme format."""
import json
from pathlib import Path
import threading

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, Gio, GLib, Gtk, Pango

from profiles import exclusive, read, unique_object, write


class ThemeLibrary:
    def __init__(self, folder, validate):
        self.path = folder / "themes.local.json"
        self.validate = validate
        self.themes = {}
        self.error = False
        try:
            self.snapshot = read(self.path)
            if self.snapshot is not None:
                for item in validate(json.loads(self.snapshot, object_pairs_hook=unique_object)):
                    self.themes[item["id"]] = item
        except (OSError, ValueError, RecursionError):
            self.error = True

    def merge(self, pending, paths):
        result = pending.copy()
        skipped = 0
        for path in paths:
            source = Path(path)
            if not source.is_file() or source.stat().st_size > 8 << 20:
                raise ValueError("Expected a regular JSON file up to 8 MiB.")
            items = self.validate(json.loads(source.read_bytes(), object_pairs_hook=unique_object))
            if not items:
                raise ValueError("Empty collection")
            for item in items:
                if item["id"] in result:
                    skipped += 1
                else:
                    result[item["id"]] = item
        return result, skipped

    def encode(self, pending):
        document = {"schemaVersion": 2, "themes": list(pending.values())}
        self.validate(document)
        return json.dumps(document, ensure_ascii=False).encode()

    def save(self, pending, data):
        if self.error:
            raise ValueError("The theme library is unreadable.")
        with exclusive(self.path.parent / "save.lock"):
            write(self.path, data, self.snapshot)
        self.snapshot, self.themes = data, pending


def _palette_css(item):
    # Swatch names and role references in the shared format are case insensitive.
    colors = {name.casefold(): value for name, value in item["swatches"].items()}
    roles = {name.casefold(): colors[value.casefold()] for name, value in item["roles"].items()}
    css = """
    window, dialog, headerbar, notebook > header, stack, viewport, frame, list, row, button {
        background: %(surface)s; color: %(primarytext)s; border-color: %(controlborder)s;
    }
    flowbox { background: %(appbackground)s; }
    button, label, entry { text-shadow: none; }
    label, button image { color: inherit; }
    label.dim-label { color: %(secondarytext)s; opacity: 1; }
    entry, spinbutton, textview, text, treeview {
        background: %(inputbackground)s; color: %(inputtext)s; border-color: %(controlborder)s;
    }
    button.suggested-action { background: %(primaryaction)s; color: %(onprimaryaction)s; }
    button:hover { background: %(primaryhover)s; color: %(onprimaryhover)s; }
    button:active { background: %(primarypressed)s; color: %(onprimarypressed)s; }
    button:checked, selection, row:selected, treeview:selected, tab:checked {
        background: %(selectedbackground)s; color: %(selectedforeground)s; border-color: %(selectedborder)s;
    }
    *:disabled { color: %(disabledtext)s; }
    *:focus { outline-color: %(focusindicator)s; border-color: %(focusindicator)s; }
    """
    provider = Gtk.CssProvider()
    provider.load_from_data((css % roles).encode())
    return provider


def _desktop_setting(schema, key):
    source = Gio.SettingsSchemaSource.get_default()
    definition = source and source.lookup(schema, True)
    if definition and definition.has_key(key):
        return Gio.Settings.new_full(definition, None, None)
    return None


def _icon(button, name, description):
    button.set_image(Gtk.Image.new_from_icon_name(name, Gtk.IconSize.BUTTON))
    button.set_always_show_image(True)
    button.set_tooltip_text(description)
    button.get_accessible().set_name(description)


class Appearance:
    def __init__(self, window, palette_button, mode_button, config_dir, validate_themes, report):
        self.window, self.palette, self.mode = window, palette_button, mode_button
        self.report = report
        self.library = ThemeLibrary(config_dir, validate_themes)
        self.preference = config_dir / "appearance.txt"
        self.choice = "System"
        self.saved = None
        try:
            self.saved = read(self.preference)
            value = (self.saved or b"").decode("utf-8-sig").strip()
            if value in ("Light", "Dark") or value in self.library.themes:
                self.choice = value
        except (OSError, UnicodeError):
            report("Could not read appearance.txt. Using System Default.")

        self.settings = window.get_settings()
        self.scheme = _desktop_setting("org.gnome.desktop.interface", "color-scheme")
        self.accessibility = _desktop_setting("org.gnome.desktop.a11y.interface", "high-contrast")
        self.listeners = []
        self.providers = []
        self.gallery = None
        for source, signal in ((self.settings, "notify::gtk-theme-name"),
                               (self.settings, "notify::gtk-application-prefer-dark-theme"),
                               (self.scheme, "changed::color-scheme"),
                               (self.accessibility, "changed::high-contrast")):
            if source is not None:
                self.listeners.append((source, source.connect(signal, self.refresh)))
        window.connect("destroy", self._cleanup)
        _icon(self.palette, "preferences-color-symbolic", "Color themes")
        self.palette.connect("clicked", self._picker)
        self.mode.connect("clicked", self._toggle)
        self.refresh()

    def _clear(self):
        for provider in self.providers:
            Gtk.StyleContext.remove_provider_for_screen(self.window.get_screen(), provider)
        self.providers.clear()

    def _cleanup(self, *_):
        for source, hook in self.listeners:
            source.disconnect(hook)
        self._clear()

    def _apply(self, provider):
        priority = Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + len(self.providers)
        Gtk.StyleContext.add_provider_for_screen(self.window.get_screen(), provider, priority)
        self.providers.append(provider)

    def refresh(self, *_):
        # Probe the unmodified GTK theme, even when a local override was active.
        self._clear()
        name = self.settings.props.gtk_theme_name
        contrast = "highcontrast" in name.lower().replace("-", "")
        self.contrast = contrast or bool(self.accessibility and self.accessibility.get_boolean("high-contrast"))
        found, color = Gtk.StyleContext().lookup_color("theme_bg_color")
        native_dark = (color.red + color.green + color.blue < 1.5) if found else "dark" in name.lower()
        # Some desktops announce a dark variant without installing its GTK 3 files.
        prefer_dark = native_dark or self.settings.props.gtk_application_prefer_dark_theme or name.lower().endswith("-dark")
        scheme = self.scheme.get_string("color-scheme") if self.scheme else "default"
        self.system_dark = {"prefer-dark": True, "prefer-light": False}.get(scheme, prefer_dark)
        self.dark = self.system_dark
        if self.contrast:
            self.dark = native_dark if contrast else False
            if not contrast:
                self._apply(Gtk.CssProvider.get_named("HighContrast", None))
            action = "Use System Default. High contrast is active."
        else:
            item = self.library.themes.get(self.choice)
            if item:
                self.dark = item["appearance"].lower() == "dark"
            elif self.choice != "System":
                self.dark = self.choice == "Dark"
            if self.dark != native_dark:
                self._apply(Gtk.CssProvider.get_named("Adwaita", "dark" if self.dark else None))
            if item:
                self._apply(_palette_css(item))
            action = "Switch to light mode" if self.dark else "Switch to dark mode"
        _icon(self.mode, "weather-clear-night-symbolic" if self.dark else "weather-clear-symbolic", action)
        if self.gallery:
            self.gallery.set_sensitive(not self.contrast)

    def select(self, choice):
        if self.contrast and choice != "System":
            return
        if choice not in ("System", "Dark", "Light") and choice not in self.library.themes:
            return
        try:
            with exclusive(self.preference.parent / "save.lock"):
                write(self.preference, choice.encode(), self.saved)
        except OSError:
            self.report("Could not save the appearance. Check folder permissions or reopen Settings if the file changed.")
            return
        self.saved = choice.encode()
        self.choice = choice
        self.refresh()

    def _toggle(self, *_):
        if self.contrast or self.dark != self.system_dark:
            self.select("System")
        else:
            self.select("Light" if self.dark else "Dark")

    def _picker(self, *_):
        dialog = Gtk.Dialog(title="Color themes", transient_for=self.window, modal=True, destroy_with_parent=True)
        dialog.set_default_size(840, 520)
        box = dialog.get_content_area()
        box.set_border_width(12)
        box.set_spacing(10)
        hint = Gtk.Label(xalign=0, wrap=True)
        box.pack_start(hint, False, False, 0)
        scroll = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER)
        box.pack_start(scroll, True, True, 0)
        flow = self.gallery = Gtk.FlowBox(homogeneous=True, min_children_per_line=1, max_children_per_line=3,
                                          valign=Gtk.Align.START, selection_mode=Gtk.SelectionMode.NONE,
                                          row_spacing=6, column_spacing=6)
        flow.get_accessible().set_name("Color themes")
        scroll.add(flow)
        manage = dialog.add_button("Add/Remove Themes", Gtk.ResponseType.APPLY)
        dialog.add_button("Done", Gtk.ResponseType.CLOSE).get_style_context().add_class("suggested-action")
        cards = {}

        def mark():
            for key, card in cards.items():
                with card.handler_block(card.choice_hook):
                    card.set_active(self.choice == key)
                card.indicator.set_opacity(1 if self.choice == key else 0)
                card.set_can_focus(key == (self.choice if self.choice in cards else "System"))
            if self.library.error:
                hint.set_text("Cannot load themes. See Add/Remove Themes.")
            elif not self.library.themes:
                hint.set_text("Use Add/Remove Themes to import a JSON file.")
            else:
                hint.set_text("Choose a theme to apply it immediately.")
            if self.choice not in cards:
                hint.set_text(f"Manual {self.choice.lower()} mode is active. " + hint.get_text())

        def choose(card, key):
            if key != self.choice:
                self.select(key)
            mark()
            card.grab_focus()

        def navigate(card, event):
            children = flow.get_children()
            columns = sum(c.get_allocation().y == children[0].get_allocation().y for c in children)
            i = card.get_parent().get_index()
            target = {Gdk.KEY_Left: i - 1, Gdk.KEY_Right: i + 1, Gdk.KEY_Up: i - columns,
                      Gdk.KEY_Down: i + columns, Gdk.KEY_Home: 0, Gdk.KEY_End: len(cards) - 1}.get(event.keyval)
            if target is None:
                return False
            if 0 <= target < len(cards):
                children[target].get_child().clicked()
            return True

        def populate():
            for child in flow.get_children():
                child.destroy()
            cards.clear()
            for key, item in [("System", None), *self.library.themes.items()]:
                card = cards[key] = _card(item)
                card.choice_hook = card.connect("clicked", choose, key)
                card.connect("key-press-event", navigate)
                flow.add(card)
                card.get_parent().set_can_focus(False)
            flow.set_sensitive(not self.contrast)
            mark()
            dialog.show_all()
            cards.get(self.choice, cards["System"]).grab_focus()

        populate()
        while dialog.run() == Gtk.ResponseType.APPLY:
            if _manage(dialog, self.library, self.choice):
                if self.choice not in ("System", "Light", "Dark") and self.choice not in self.library.themes:
                    self.choice = "System"
                    self.select("System")
                self.refresh()
                populate()
            manage.grab_focus()
        self.gallery = None
        dialog.destroy()
        self.palette.grab_focus()


def _card(theme):
    name = theme["name"] if theme else "System Default"
    kind = theme["appearance"].capitalize() if theme else "Automatic"
    detail = theme["description"] if theme else "Follow desktop colors."
    card = Gtk.ToggleButton()
    card.get_accessible().set_name(f"{name}, {kind}. {detail}")
    card.set_tooltip_text(f"{name} · {kind}\n{detail}")
    body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, margin=8, spacing=5)
    card.add(body)
    line = Gtk.Box(spacing=6)
    title = Gtk.Label(xalign=0, max_width_chars=20, ellipsize=Pango.EllipsizeMode.END)
    title.set_markup(f"<b>{GLib.markup_escape_text(name)}</b>")
    line.pack_start(title, True, True, 0)
    card.indicator = Gtk.Label(label="✓")
    line.add(card.indicator)
    body.add(line)
    for text in (kind, detail):
        body.add(Gtk.Label(label=text, xalign=0, width_chars=23, max_width_chars=25,
                           single_line_mode=True, ellipsize=Pango.EllipsizeMode.END))
    if theme:
        swatches = Gtk.Box(homogeneous=True, spacing=2)
        for color in theme["swatches"].values():
            sample = Gtk.Box(height_request=24)
            provider = Gtk.CssProvider()
            css = f"* {{background: {color}; border: 1px solid alpha(currentColor, .4); border-radius: 4px;}}"
            provider.load_from_data(css.encode())
            sample.get_style_context().add_provider(provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 2)
            swatches.add(sample)
        body.add(swatches)
    return card


def _files(owner):
    chooser = Gtk.FileChooserDialog(title="Add themes or collections", transient_for=owner,
                                    action=Gtk.FileChooserAction.OPEN, select_multiple=True)
    chooser.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Add", Gtk.ResponseType.OK)
    files = Gtk.FileFilter()
    files.set_name("JSON theme files")
    files.add_pattern("*.[jJ][sS][oO][nN]")
    chooser.add_filter(files)
    try:
        return chooser.get_filenames() if chooser.run() == Gtk.ResponseType.OK else []
    finally:
        chooser.destroy()


def _manage(owner, library, choice):
    dialog = Gtk.Dialog(title="Add/Remove Themes", transient_for=owner, modal=True, destroy_with_parent=True)
    dialog.set_default_size(560, 380)
    box = dialog.get_content_area()
    box.set_border_width(12)
    box.set_spacing(10)
    box.pack_start(Gtk.Label(label="Removing a theme keeps its original JSON file.", xalign=0), False, False, 0)
    scroll = Gtk.ScrolledWindow()
    entries = Gtk.ListBox(selection_mode=Gtk.SelectionMode.MULTIPLE)
    entries.get_accessible().set_name("My themes")
    scroll.add(entries)
    box.pack_start(scroll, True, True, 0)
    tools = Gtk.Box(spacing=8)
    add, remove = Gtk.Button(label="Add from JSON…"), Gtk.Button(label="Remove selected")
    tools.add(add)
    tools.add(remove)
    box.pack_start(tools, False, False, 0)
    status = Gtk.Label(xalign=0, wrap=True, max_width_chars=50)
    box.pack_start(status, False, False, 0)
    cancel = dialog.add_button("Cancel", Gtk.ResponseType.CANCEL)
    save = dialog.add_button("Save changes", Gtk.ResponseType.APPLY)
    save.get_style_context().add_class("suggested-action")
    pending = library.themes.copy()
    closed = False

    def changed():
        return list(pending.items()) != list(library.themes.items())

    def populate():
        for row in entries.get_children():
            row.destroy()
        for key, item in pending.items():
            description = f"{item['name']}  ({item['appearance'].capitalize()})  ·  {key}"
            entries.add(Gtk.Label(label=description, xalign=0, margin=7))
        entries.show_all()
        remove.set_sensitive(False)
        if library.error:
            add.set_sensitive(False)
            status.set_text("Repair or move themes.local.json in the Watchdog settings folder and reopen Settings.")
        elif choice in library.themes and choice not in pending:
            status.set_text("Saving will switch the active theme to System Default.")
        elif pending:
            status.set_text("Use Ctrl or Shift to select several themes.")
        else:
            status.set_text("No custom themes. Choose Add from JSON to get started.")
        save.set_sensitive(changed())

    def discard(*_):
        keys = list(pending)
        for row in entries.get_selected_rows():
            del pending[keys[row.get_index()]]
        populate()
        entries.grab_focus()

    def validate(paths=None):
        # The shared validator may need to start a process. Keep Cancel responsive
        # and defer writes until validation completes with the dialog still open.
        tools.set_sensitive(False)
        save.set_sensitive(False)
        status.set_text("Checking themes…")

        def complete(result):
            nonlocal pending
            if closed:
                return
            tools.set_sensitive(True)
            save.set_sensitive(changed())
            if result is None:
                status.set_text("Nothing changed. Use version 2 JSON files up to 8 MiB with five colors and valid roles.")
            elif paths:
                before = len(pending)
                pending, skipped = result
                populate()
                text = f"Added {len(pending) - before}."
                if skipped:
                    text += f" Skipped {skipped} duplicate IDs. Remove a theme first to replace it."
                status.set_text(text)
            else:
                try:
                    library.save(pending, result)
                except (OSError, ValueError):
                    status.set_text("Could not save. Check permissions and reopen Settings if the theme file changed.")
                    return
                dialog.response(Gtk.ResponseType.OK)

        def work():
            try:
                result = library.merge(pending, paths) if paths else library.encode(pending)
            except (OSError, ValueError, RecursionError):
                result = None
            GLib.idle_add(complete, result)

        threading.Thread(target=work, daemon=True).start()

    def add_files(*_):
        paths = _files(dialog)
        if paths:
            validate(paths)

    entries.connect("selected-rows-changed", lambda *_: remove.set_sensitive(bool(entries.get_selected_rows())))
    add.connect("clicked", add_files)
    remove.connect("clicked", discard)
    populate()
    dialog.show_all()
    (cancel if library.error else entries if pending else add).grab_focus()
    while (response := dialog.run()) == Gtk.ResponseType.APPLY:
        validate()
    closed = True
    dialog.destroy()
    return response == Gtk.ResponseType.OK
