# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""Choose executables by exact, case-sensitive file name."""
from pathlib import Path

from gi.repository import Gtk
import actions


class AppList(Gtk.Box):
    def __init__(self, editor):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        self.editor = editor
        self.model = Gtk.ListStore(bool, str, object)
        self.view = Gtk.TreeView(model=self.model)
        self.view.get_accessible().set_name("Apps to close")
        toggle = Gtk.CellRendererToggle()
        toggle.connect("toggled", self.toggle)
        self.view.append_column(Gtk.TreeViewColumn("Close", toggle, active=0))
        self.view.append_column(Gtk.TreeViewColumn("Executable name", Gtk.CellRendererText(), text=1))
        self.view.connect("row-activated", lambda *_: self.edit(True))
        self.selection = self.view.get_selection()
        scroller = Gtk.ScrolledWindow(min_content_height=110, shadow_type=Gtk.ShadowType.IN)
        scroller.add(self.view)
        self.pack_start(scroller, True, True, 0)
        buttons = Gtk.Box(spacing=6)
        self.pack_start(buttons, False, False, 0)
        for text, callback in (("Add app…", lambda: self.edit(False)), ("Browse…", self.browse),
                               ("Edit…", lambda: self.edit(True)), ("Remove", self.remove),
                               ("Uncheck all", self.clear_checks)):
            button = Gtk.Button(label=text)
            button.connect("clicked", lambda _, f=callback: f())
            buttons.add(button)
            if text in ("Edit…", "Remove"):
                button.set_sensitive(False)
                self.selection.connect("changed", lambda sel, b=button:
                                       b.set_sensitive(sel.count_selected_rows() > 0))

    def load(self, entries):
        self.model.clear()
        for app in entries:
            self.model.append((app["Enabled"], app["Image"], app))

    def values(self):
        return [dict(row[2], Enabled=row[0], Image=row[1]) for row in self.model]

    def toggle(self, _, path):
        self.model[path][0] = not self.model[path][0]

    def remove(self):
        _, selected = self.selection.get_selected()
        if selected:
            self.model.remove(selected)

    def clear_checks(self):
        for row in self.model:
            row[0] = False

    def update_names(self, names, selected=None):
        current = {row[1] for row in self.model}
        if selected:
            current.remove(self.model[selected][1])
        if not names or len(set(names)) != len(names) or current.intersection(names):
            self.editor.report("Choose a different name for each app.")
            return False
        if not all(actions.allowed_name(name) for name in names):
            self.editor.report("Use a file name without a path. Desktop services and shared interpreters are protected.")
            return False
        if selected:
            self.model[selected][1] = names[0]
        else:
            for name in names:
                self.model.append((True, name, {}))
        return True

    def edit(self, editing):
        selected = self.selection.get_selected()[1] if editing else None
        if editing and not selected:
            return
        dialog = Gtk.Dialog(title="Edit app" if editing else "Add app", transient_for=self.editor, modal=True)
        dialog.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Apply" if editing else "Add", Gtk.ResponseType.OK)
        dialog.set_default_response(Gtk.ResponseType.OK)
        box = dialog.get_content_area()
        box.set_border_width(16)
        box.set_spacing(8)
        box.add(Gtk.Label(label="Type an executable name or choose a running app."))
        combo = Gtk.ComboBoxText.new_with_entry()
        entry = combo.get_child()
        entry.get_accessible().set_name("Executable name")
        entry.set_activates_default(True)
        if selected:
            entry.set_text(self.model[selected][1])
        box.add(combo)
        dialog.show_all()
        self.editor.background(actions.running_apps, lambda names:
                               [combo.append_text(name) for name in names] if dialog.get_visible() else None)
        while dialog.run() == Gtk.ResponseType.OK:
            if self.update_names([entry.get_text()], selected):
                break
        dialog.destroy()

    def browse(self):
        dialog = Gtk.FileChooserDialog(title="Choose executables", transient_for=self.editor,
                                       action=Gtk.FileChooserAction.OPEN)
        dialog.set_select_multiple(True)
        dialog.add_buttons("Cancel", Gtk.ResponseType.CANCEL, "Add", Gtk.ResponseType.OK)
        if dialog.run() == Gtk.ResponseType.OK:
            files = [Path(name).resolve() for name in dialog.get_filenames()]
            self.update_names([file.name for file in files])
        dialog.destroy()
