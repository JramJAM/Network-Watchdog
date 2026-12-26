# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""GTK controls for Watchdog. Validation and persistence belong to the shared model."""

from contextlib import contextmanager
from pathlib import Path
import re

import gi

gi.require_version('Gtk', '3.0')
gi.require_version('Gdk', '3.0')
from gi.repository import Gdk, GLib, Gtk, Pango


def column(spacing=10, margin=0):
    return Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=spacing, margin=margin)


def row(*children):
    box = Gtk.Box(spacing=8)
    for child in children:
        box.add(child)
    return box


def label(text='', heading=False):
    item = Gtk.Label(label=text, xalign=0, wrap=True, wrap_mode=Pango.WrapMode.WORD_CHAR)
    if heading:
        item.set_markup('<b>' + GLib.markup_escape_text(text) + '</b>')
    return item


def button(text, callback, tooltip=None):
    control = Gtk.Button(label=text)
    if tooltip:
        control.set_tooltip_text(tooltip)
        control.get_accessible().set_name(tooltip)
    control.connect('clicked', lambda _: callback())
    return control


def scroll(widget, height=120):
    pane = Gtk.ScrolledWindow(vexpand=True, hexpand=True, min_content_height=height,
                              shadow_type=Gtk.ShadowType.IN)
    pane.add(widget)
    return pane


def text_view(title, editable=False):
    view = Gtk.TextView(editable=editable, accepts_tab=False, wrap_mode=Gtk.WrapMode.WORD_CHAR,
                        left_margin=8, right_margin=8, top_margin=7, bottom_margin=7,
                        monospace=True)
    view.get_accessible().set_name(title)
    return view


@contextmanager
def dialog(parent, title, width, height=-1):
    window = Gtk.Dialog(title=title, transient_for=parent, modal=True, destroy_with_parent=True)
    window.set_default_size(width, height)
    content = column(margin=14)
    window.get_content_area().add(content)
    try:
        yield window, content
    finally:
        window.destroy()


def notice(parent, title, message, confirm=None):
    with dialog(parent, title, 470) as (window, content):
        note = label(message)
        note.set_selectable(True)
        pane = scroll(note, 44)
        pane.set_propagate_natural_height(True)
        pane.set_max_content_height(360)
        pane.set_shadow_type(Gtk.ShadowType.NONE)
        content.add(pane)
        window.add_button('Cancel' if confirm else 'Close', Gtk.ResponseType.CANCEL)
        if confirm:
            window.add_button(confirm, Gtk.ResponseType.OK)
        window.set_default_response(Gtk.ResponseType.CANCEL)
        window.show_all()
        return window.run() == Gtk.ResponseType.OK


def choose_files(parent, title, multiple=True, themes=False):
    picker = Gtk.FileChooserNative.new(title, parent, Gtk.FileChooserAction.OPEN, 'Open', 'Cancel')
    picker.set_select_multiple(multiple)
    picker.set_local_only(True)
    if themes:
        pattern = Gtk.FileFilter()
        pattern.set_name('JSON theme files')
        pattern.add_pattern('*.[jJ][sS][oO][nN]')
        picker.add_filter(pattern)
    try:
        return picker.get_filenames() if picker.run() == Gtk.ResponseType.ACCEPT else []
    finally:
        picker.destroy()


class ActionList(Gtk.Box):
    """One editor for executable names, executable paths and command lines."""

    def __init__(self, owner, spec):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        self.owner = owner
        self.key = spec['Key']
        self.field = spec['Field']
        title = spec['Label']
        self.close_app = self.key == 'CLOSE_APPS'
        self.command = self.key == 'RECOVERY_COMMANDS'
        if self.close_app:
            self.hint = 'Choose a running app or type its exact executable name. All matching instances you own may be closed.'
        elif self.command:
            self.hint = 'Enter one trusted /bin/sh command per entry. Commands are saved as plain text. Keep passwords and tokens out.'
        else:
            self.hint = 'Use the full path of an executable. To pass arguments, add a command instead.'
        self.add(label(title, True))
        self.add(label(self.hint))
        self.model = Gtk.ListStore(bool, str, object)
        self.view = Gtk.TreeView(model=self.model, headers_visible=False, tooltip_column=1)
        self.view.get_accessible().set_name(title)
        toggle = Gtk.CellRendererToggle()
        toggle.connect('toggled', self.toggle)
        self.view.append_column(Gtk.TreeViewColumn('Enabled', toggle, active=0))
        cell = Gtk.CellRendererText(ellipsize=Pango.EllipsizeMode.END)
        self.view.append_column(Gtk.TreeViewColumn(title, cell, text=1))
        self.view.connect('row-activated', lambda *_: self.edit_selected())
        self.selection = self.view.get_selection()
        self.selection.set_mode(Gtk.SelectionMode.MULTIPLE)
        self.add(scroll(self.view, 175))
        self.edit = button('Edit…', self.edit_selected, 'Edit selected entry')
        self.remove = button('Remove', self.remove_selected, 'Remove selected entries')
        self.uncheck = button('Uncheck all', self.uncheck_all)
        self.new = button('Add command…' if self.command else 'Add app…', self.editor)
        add_row = row(self.new)
        if not self.command:
            add_row.add(button('Browse…', self.browse, 'Choose one or more files'))
        self.add(add_row)
        controls = row(self.edit, self.remove)
        if self.close_app:
            controls.add(self.uncheck)
        self.add(controls)
        self.selection.connect('changed', self.update)
        self.update()

    def update(self, *_):
        selected = self.selection.count_selected_rows()
        self.edit.set_sensitive(selected == 1)
        self.remove.set_sensitive(selected > 0)
        self.uncheck.set_sensitive(any(entry[0] for entry in self.model))

    def load(self, items):
        self.model.clear()
        for item in items:
            self.model.append([item['Enabled'], item[self.field], item])
        self.update()

    def values(self):
        # Preserve unknown per-row fields when an existing entry is edited.
        return [{**item, 'Enabled': checked, self.field: text} for checked, text, item in self.model]

    def toggle(self, _, path):
        self.model[path][0] = not self.model[path][0]
        self.update()
        self.owner.status.set_text('Selection changed. Choose Apply to save it.')

    def uncheck_all(self):
        for item in self.model:
            item[0] = False
        self.update()
        self.owner.status.set_text('All entries unchecked. Choose Apply to save this selection.')

    def indices(self):
        return [path.get_indices()[0] for path in self.selection.get_selected_rows()[1]]

    def remove_selected(self):
        for index in reversed(self.indices()):
            del self.model[index]
        self.update()
        self.owner.status.set_text('Entries removed. Choose Apply to save your changes.')

    def edit_selected(self):
        selected = self.indices()
        if len(selected) == 1:
            self.editor(selected[0])

    def replace(self, texts, index=None):
        items = self.values()
        if index is None:
            seen = {item[self.field] for item in items}
            for text in texts:
                if text not in seen:
                    items.append({self.field: text, 'Enabled': True})
                    seen.add(text)
            if len(items) == len(self.model):
                raise ValueError('These entries are already in the list.')
            index = len(items) - 1
        else:
            items[index][self.field] = texts[0]
        proposal = {**self.owner.defaults, self.key: items}
        self.owner.request('validate', values=proposal)
        self.load(items)
        self.view.set_cursor(Gtk.TreePath.new_from_indices([index]))
        self.view.grab_focus()
        self.owner.status.set_text('List updated. Choose Apply to save your changes.')

    def browse(self):
        files = choose_files(self.owner, 'Choose applications')
        if files:
            try:
                self.replace([Path(path).name if self.close_app else path for path in files])
            except ValueError as exc:
                notice(self.owner, 'No applications added', str(exc))

    def editor(self, index=None):
        action = 'Add' if index is None else 'Update'
        kind = 'command' if self.command else 'app'
        with dialog(self.owner, f'{action} {kind}', 510) as (window, content):
            content.add(label(self.hint))
            if self.close_app:
                combo = Gtk.ComboBoxText.new_with_entry()
                try:
                    for name in self.owner.request('processes')['names']:
                        combo.append_text(name)
                except ValueError:
                    content.add(label('Running apps are unavailable. Type the name instead.'))
                entry = combo.get_child()
                content.add(combo)
            else:
                entry = Gtk.Entry()
                content.add(entry)
                if not self.command:
                    def select_file():
                        files = choose_files(window, 'Choose application', multiple=False)
                        if files:
                            entry.set_text(files[0])
                    content.add(button('Browse…', select_file))
            entry.get_accessible().set_name(kind.capitalize())
            entry.set_activates_default(True)
            if index is not None:
                entry.set_text(self.model[index][1])
            window.add_button('Cancel', Gtk.ResponseType.CANCEL)
            window.add_button(action, Gtk.ResponseType.OK)
            window.set_default_response(Gtk.ResponseType.OK)
            window.show_all()
            entry.grab_focus()
            while window.run() == Gtk.ResponseType.OK:
                try:
                    self.replace([entry.get_text()], index)
                    break
                except ValueError as exc:
                    notice(window, 'Check your entry', str(exc))
                    entry.grab_focus()


def theme_css(theme):
    # Never insert a theme's raw strings in CSS. Only role colors are needed.
    colors = {key.lower(): value for key, value in theme['swatches'].items()}
    roles = {key.lower(): colors[value.lower()] for key, value in theme['roles'].items()}
    if not all(re.fullmatch(r'#[0-9a-fA-F]{6}', value) for value in colors.values()):
        raise ValueError('Invalid theme colors.')
    return """
    window, dialog, viewport, notebook > stack {{
        background-color: {appbackground}; color: {primarytext};
    }}
    notebook > header, button, menu, popover {{
        background-image: none; background-color: {surface};
        color: {primarytext}; border-color: {controlborder}; text-shadow: none;
    }}
    entry, textview, text, treeview.view, spinbutton, list, list row {{
        background-color: {inputbackground}; color: {inputtext}; border-color: {controlborder};
    }}
    button.suggested-action {{ background-color: {primaryaction}; color: {onprimaryaction}; }}
    button:hover {{ background-color: {primaryhover}; color: {onprimaryhover}; }}
    button:active {{ background-color: {primarypressed}; color: {onprimarypressed}; }}
    tab:checked, selection, treeview.view:selected, list row:selected, flowboxchild:selected {{
        background-color: {selectedbackground}; color: {selectedforeground}; border-color: {selectedborder};
    }}
    *:disabled {{ color: {disabledtext}; }}
    *:focus {{ outline-color: {focusindicator}; }}
    """.format(**roles).encode()


class Appearance:
    """Install style providers in this GTK process only, preserving desktop preferences."""

    def __init__(self, owner, model):
        self.owner = owner
        self.themes = model['themes']
        self.mode = model['mode']
        self.palette = button('Themes', self.picker, 'Color themes')
        icon = 'applications-graphics-symbolic'
        if Gtk.IconTheme.get_default().has_icon(icon):
            self.palette.set_image(Gtk.Image.new_from_icon_name(icon, Gtk.IconSize.BUTTON))
            self.palette.set_always_show_image(True)
        self.toggle = button('', self.switch)
        self.settings = Gtk.Settings.get_default()
        self.signals = [self.settings.connect('notify::' + key, self.update)
                        for key in ('gtk-theme-name', 'gtk-application-prefer-dark-theme')]
        self.providers = []
        self.update()

    def clear(self):
        for provider in self.providers:
            Gtk.StyleContext.remove_provider_for_screen(self.owner.get_screen(), provider)
        self.providers.clear()

    def close(self):
        self.clear()
        for signal in self.signals:
            self.settings.disconnect(signal)

    def update(self, *_):
        self.clear()
        name = self.settings.props.gtk_theme_name.lower()
        self.contrast = 'highcontrast' in name.replace('-', '')
        self.system_dark = bool(self.settings.props.gtk_application_prefer_dark_theme
                                or 'dark' in name or 'inverse' in name)
        theme = next((item for item in self.themes if item['id'] == self.mode), None)
        self.dark = self.system_dark
        if not self.contrast and self.mode != 'System':
            self.dark = theme['appearance'].lower() == 'dark' if theme else self.mode == 'Dark'
            if self.dark != self.system_dark:
                self.providers.append(Gtk.CssProvider.get_named('Adwaita', 'dark' if self.dark else None))
            if theme:
                provider = Gtk.CssProvider()
                provider.load_from_data(theme_css(theme))
                self.providers.append(provider)
        for index, provider in enumerate(self.providers):
            Gtk.StyleContext.add_provider_for_screen(
                self.owner.get_screen(), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + index)
        self.toggle.set_label('☾' if self.dark else '☀')
        tip = 'Switch to light mode' if self.dark else 'Switch to dark mode'
        if self.contrast:
            tip = 'Clear overrides and use system contrast colors'
        self.toggle.set_tooltip_text(tip)
        self.toggle.get_accessible().set_name(tip)

    def switch(self):
        mode = 'Light' if self.dark else 'Dark'
        if self.contrast or self.dark != self.system_dark:
            mode = 'System'
        self.select(self.owner, mode)

    def select(self, parent, mode):
        try:
            self.mode = self.owner.request('mode', mode=mode)['mode']
            self.update()
        except ValueError as exc:
            notice(parent, 'Cannot change colors', str(exc))

    def picker(self):
        with dialog(self.owner, 'Color themes', 790, 440) as (window, content):
            content.add(label('Select a theme to use it immediately.'))
            gallery = Gtk.FlowBox(homogeneous=True, min_children_per_line=1,
                                  max_children_per_line=3, row_spacing=8, column_spacing=8,
                                  valign=Gtk.Align.START, selection_mode=Gtk.SelectionMode.SINGLE)
            gallery.get_accessible().set_name('Color themes')
            pane = scroll(gallery)
            gallery.set_vadjustment(pane.get_vadjustment())
            content.add(pane)
            window.add_button('Add/Remove Themes', 1)
            window.add_button('Done', Gtk.ResponseType.CLOSE)

            def activate(_, child):
                self.select(window, child.theme_id)

            def key_pressed(box, event):
                # Use the actual row width so keyboard navigation also works
                # when larger text or window resizing changes the column count.
                children = box.get_children()
                first_row = children[0].get_allocation().y
                width = sum(child.get_allocation().y == first_row for child in children)
                focused = box.get_focus_child() or children[0]
                index = focused.get_index()
                direction = -1 if box.get_direction() == Gtk.TextDirection.RTL else 1
                targets = {Gdk.KEY_Left: index - direction, Gdk.KEY_Right: index + direction,
                           Gdk.KEY_Up: index - width, Gdk.KEY_Down: index + width,
                           Gdk.KEY_Home: 0, Gdk.KEY_End: len(children) - 1}
                if event.keyval not in targets:
                    return False
                child = children[max(0, min(len(children) - 1, targets[event.keyval]))]
                child.grab_focus()
                box.select_child(child)
                position = child.get_allocation()
                pane.get_vadjustment().clamp_page(position.y, position.y + position.height)
                activate(box, child)
                return True

            gallery.connect('child-activated', activate)
            gallery.connect('key-press-event', key_pressed)
            while True:
                for child in gallery.get_children():
                    gallery.remove(child)
                default = dict(id='System', name='System Default', appearance='Automatic',
                               description='Follow the desktop theme.', swatches={})
                selected = None
                for item in [default, *self.themes]:
                    card = column(6, 9)
                    title = label(item['name'], True)
                    title.set_width_chars(18)
                    title.set_max_width_chars(24)
                    card.add(title)
                    colors = Gtk.Label(xalign=0)
                    colors.set_markup(' '.join(f'<span background="{value}">     </span>'
                                               for value in item['swatches'].values()
                                               if re.fullmatch(r'#[0-9a-fA-F]{6}', value)))
                    card.add(colors)
                    card.add(label(item['appearance'].title()))
                    description = label(item['description'])
                    description.set_max_width_chars(24)
                    description.set_lines(4)
                    description.set_ellipsize(Pango.EllipsizeMode.END)
                    card.add(description)
                    child = Gtk.FlowBoxChild()
                    child.theme_id = item['id']
                    child.add(card)
                    child.get_accessible().set_name(item['name'])
                    child.set_tooltip_text(item['description'])
                    gallery.add(child)
                    if self.mode == child.theme_id:
                        selected = child
                window.show_all()
                if selected:
                    gallery.select_child(selected)
                    selected.grab_focus()
                if window.run() != 1:
                    break
                self.manage(window)
        self.palette.grab_focus()

    def manage(self, parent):
        pending = list(self.themes)
        with dialog(parent, 'Add/Remove Themes', 520, 390) as (window, content):
            content.add(label('Choose version 2 JSON files. Removing a theme keeps its original file.'))
            entries = Gtk.ListBox(selection_mode=Gtk.SelectionMode.MULTIPLE)
            entries.get_accessible().set_name('My themes')
            content.add(scroll(entries))
            status = label()
            window.add_button('Cancel', Gtk.ResponseType.CANCEL)
            save = window.add_button('Save changes', Gtk.ResponseType.OK)

            def render():
                for child in entries.get_children():
                    entries.remove(child)
                for item in pending:
                    entry = label(f"{item['name']}  ·  {item['appearance'].title()}  ·  {item['id']}")
                    entry.set_margin_start(8)
                    entries.add(entry)
                entries.show_all()
                remove.set_sensitive(False)
                save.set_sensitive(pending != self.themes)
                if self.mode not in ('System', 'Light', 'Dark') and not any(
                        item['id'] == self.mode for item in pending):
                    status.set_text('Saving will restore System Default.')
                else:
                    status.set_text('Select themes to remove.' if pending else 'No custom themes.')

            def add_files():
                paths = choose_files(window, 'Add themes or collections', themes=True)
                if paths:
                    try:
                        result = self.owner.request('import', paths=paths, themes=pending)
                        count = len(result['themes']) - len(pending)
                        pending[:] = result['themes']
                        render()
                        status.set_text(f"Added {count}. Skipped {result['skipped']} duplicate IDs.")
                    except ValueError as exc:
                        status.set_text(str(exc))

            def remove_selected():
                for index in sorted((item.get_index() for item in entries.get_selected_rows()), reverse=True):
                    del pending[index]
                render()

            remove = button('Remove selected', remove_selected)
            entries.connect('selected-rows-changed', lambda box: remove.set_sensitive(bool(box.get_selected_rows())))
            content.add(row(button('Add from JSON…', add_files), remove))
            content.add(status)
            render()
            window.show_all()
            while window.run() == Gtk.ResponseType.OK:
                try:
                    result = self.owner.request('themes', themes=pending)
                    self.themes, self.mode = result['themes'], result['mode']
                    self.update()
                    break
                except ValueError as exc:
                    status.set_text(str(exc))
