# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
"""GTK controls for Watchdog. Validation and persistence belong to the shared model."""

from contextlib import contextmanager
from pathlib import Path
import re

import gi

gi.require_version('Gtk', '3.0')
gi.require_version('Gdk', '3.0')
gi.require_version('GdkPixbuf', '2.0')
from gi.repository import Atk, Gdk, GdkPixbuf, Gio, GLib, Gtk, Pango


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


def add_shade(window, overlay):
    window.shade = Gtk.Box(no_show_all=True)
    window.shade.get_style_context().add_class('modal-shade')
    overlay.add_overlay(window.shade)
    overlay.set_overlay_pass_through(window.shade, True)


@contextmanager
def dimmed(parent):
    shade = getattr(parent, 'shade', None)
    if shade:
        shade.show()
    try:
        yield
    finally:
        if shade:
            shade.hide()


@contextmanager
def dialog(parent, title, width, height=-1):
    window = Gtk.Dialog(title=title, transient_for=parent, modal=True, destroy_with_parent=True)
    window.set_default_size(width, height)
    content = column(margin=14)
    overlay = Gtk.Overlay(vexpand=True)
    window.get_content_area().add(overlay)
    overlay.add(content)
    add_shade(window, overlay)
    try:
        with dimmed(parent):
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
        with dimmed(parent):
            return picker.get_filenames() if picker.run() == Gtk.ResponseType.ACCEPT else []
    finally:
        picker.destroy()


def export_path(parent, suggested):
    picker = Gtk.FileChooserNative.new('Export themes', parent, Gtk.FileChooserAction.SAVE,
                                       'Export', 'Cancel')
    picker.set_local_only(True)
    name = re.sub(r'[\x00-\x1f<>:"/\\|?*]', '_', suggested).strip(' .')[:50] or 'Theme'
    picker.set_current_name(name + '.json')
    try:
        with dimmed(parent):
            if picker.run() == Gtk.ResponseType.ACCEPT:
                path = picker.get_filename()
                return path if path.lower().endswith('.json') else path + '.json'
    finally:
        picker.destroy()


def export_folder(parent):
    picker = Gtk.FileChooserNative.new('Export light and dark separately', parent,
                                       Gtk.FileChooserAction.SELECT_FOLDER, 'Export', 'Cancel')
    picker.set_local_only(True)
    try:
        with dimmed(parent):
            if picker.run() == Gtk.ResponseType.ACCEPT:
                return picker.get_filename()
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


def theme_colors(theme):
    # Only the five validated swatches enter CSS and the fixed Watchdog sample.
    # Ignore extension data, even if it resembles another role or swatch.
    colors = {key: theme['swatches'][key] for key in ('s1', 's2', 's3', 's4', 's5')}
    if not all(re.fullmatch(r'#[0-9a-fA-F]{6}', value) for value in colors.values()):
        raise ValueError('Invalid theme colors.')
    return {**{role: colors[key] for role, key in theme['roles'].items()
               if isinstance(key, str) and key in colors}, **colors}


def luminance(hex_color):
    def channel(index):
        value = int(hex_color[index:index + 2], 16) / 255
        return value / 12.92 if value <= .04045 else ((value + .055) / 1.055) ** 2.4

    return .2126 * channel(1) + .7152 * channel(3) + .0722 * channel(5)


def theme_css(theme):
    colors = theme_colors(theme)

    def ink(foreground, background, threshold=4.5):
        fg, bg = (luminance(colors[key]) + .05 for key in (foreground, background))
        if max(fg, bg) / min(fg, bg) >= threshold:
            return colors[foreground]
        return '#000000' if bg / .05 >= 4.5 else '#FFFFFF'

    def pair(bg, fg):
        return f'background: {colors[bg]}; color: {ink(fg, bg)};'

    selected = ink('selectedBorder', 'surface', 3)
    opacity = float(theme.get('scrimOpacity', .48))
    return f"""
    window, window.background, headerbar, viewport, notebook > stack {{
        {pair('appBackground', 'primaryText')} text-shadow: none;
    }}
    dialog.background, menu, popover, menuitem {{ {pair('elevatedSurface', 'primaryText')} }}
    .modal-shade {{ background: {colors['modalScrim']}; opacity: {opacity:.8f}; }}
    separator {{ background: {colors['decorativeBorder']}; }}
    notebook > header, notebook > header tab {{ {pair('navigationBackground', 'navigationText')} }}
    button, check {{
        {pair('secondaryAction', 'onSecondaryAction')}
        border-color: {colors['controlBorder']}; text-shadow: none; box-shadow: none; -gtk-icon-shadow: none;
    }}
    button:hover, treeview.view:hover {{ {pair('alternateSurface', 'primaryText')} border-color: {selected}; }}
    button.suggested-action {{ {pair('primaryAction', 'onPrimaryAction')} }}
    button.suggested-action:hover {{ {pair('primaryHover', 'onPrimaryHover')} }}
    button:active, button.suggested-action:active {{ {pair('primaryPressed', 'onPrimaryPressed')} }}
    entry, textview, textview text, treeview.view, spinbutton {{
        {pair('inputBackground', 'inputText')} caret-color: {ink('inputText', 'inputBackground')};
        border-color: {colors['inputBorder']};
    }}
    button:checked, check:checked, notebook > header tab:checked, menuitem:hover,
    selection, textview text selection, treeview.view:selected {{
        {pair('selectedBackground', 'selectedForeground')} border-color: {colors['selectedBorder']};
    }}
    button:disabled, check:disabled, textview text:disabled, spinbutton:disabled {{
        {pair('surface', 'disabledText')}
    }}
    label:disabled {{ color: {ink('disabledText', 'appBackground')}; }}
    *:focus {{ outline: 2px solid {ink('focusIndicator', 'appBackground', 3)}; outline-offset: -3px; }}
    notebook:focus tab:checked {{ outline-color: {ink('navigationFocus', 'selectedBackground', 3)}; }}
    scrollbar, scrollbar trough {{ background: {colors['surface']}; }}
    scrollbar slider {{ background: {ink('graphicAccent', 'surface', 3)}; }}
    button.palette-card, .palette-item {{
        {pair('surface', 'primaryText')} border-color: {colors['decorativeBorder']};
    }}
    button.palette-card:hover {{ border-color: {selected}; }}
    button.palette-card:checked {{
        {pair('surface', 'primaryText')} border-color: {selected}; box-shadow: inset 0 0 0 1px {selected};
    }}
    button.palette-card:focus {{ outline-color: {ink('focusIndicator', 'surface', 3)}; }}
    button.palette-card:checked .palette-check {{
        background: {ink('primaryText', 'surface')}; color: {colors['surface']};
    }}
    """.encode()


PICKER_CSS = b"""
.palette-title { font-size: 145%; font-weight: bold; }
.palette-name { font-size: 110%; font-weight: bold; }
.palette-check { min-width: 22px; min-height: 22px; border-radius: 11px; font-weight: bold; }
button.palette-card, .palette-item { padding: 10px; border-radius: 10px; }
button.palette-card:focus { outline-width: 2px; outline-offset: -4px; }
button.palette-variant { padding: 2px 7px; min-height: 22px; border-radius: 7px; }
"""

FADE_CSS = b"""
window, dialog, headerbar, viewport, notebook > stack, notebook > header, tab, button, entry, spinbutton,
textview text, treeview, check, .palette-check, .palette-item, .modal-shade, separator,
scrollbar, scrollbar trough, scrollbar slider {
    transition-property: color, background-color, background-image, border-color, box-shadow;
    transition-duration: 200ms; transition-timing-function: ease-out;
}
"""


def sample(theme):
    # Mirror the Windows Monitoring miniature using only fixed examples and
    # validated colors from the displayed variant, never the active profile.
    colors = theme_colors(theme)
    swatches = [colors[f's{i}'] for i in range(1, 6)]
    action = luminance(colors['primaryAction']) + .05
    surface = luminance(colors['surface']) + .05
    colors['accent'] = (colors['primaryAction'] if max(action, surface) / min(action, surface) >= 4.5
                        else colors['primaryText'])
    svg = """<svg xmlns="http://www.w3.org/2000/svg" width="288" height="140"
        font-family="sans-serif" font-size="10" fill="{primaryText}">
    <rect x=".5" y=".5" width="287" height="115" rx="6" fill="{surface}" stroke="{controlBorder}"/>
    <path d="M12 6h5v4h-5z M14.5 10v3 M10 14v-1h9v1 M8 14h5v4H8z M16 14h5v4h-5z"
          fill="none" stroke="{accent}" stroke-width="1.2"/>
    <text x="26" y="16" font-size="11.5" font-weight="bold">JAM Network Watchdog</text>
    <g fill="{surface}" stroke="{accent}">
      <rect x="8" y="23" width="68" height="18" rx="3" fill="{primaryAction}"/>
      <rect x="76" y="23" width="68" height="18" rx="3"/>
      <rect x="144" y="23" width="68" height="18" rx="3"/>
      <rect x="212" y="23" width="68" height="18" rx="3"/>
      <rect x="8" y="92" width="62" height="17" rx="3"/>
    </g>
    <g fill="{accent}" font-weight="bold" text-anchor="middle">
      <text x="42" y="35.5" fill="{onPrimaryAction}">Monitoring</text>
      <text x="110" y="35.5">Failure</text>
      <text x="178" y="35.5">Recovery</text>
      <text x="246" y="35.5">History</text>
      <text x="39" y="104">Test hosts</text>
    </g>
    <g fill="{accent}" font-size="11.5" font-weight="bold">
      <text x="8" y="56">Hosts</text>
      <text x="151" y="56">Failure rule</text>
    </g>
    <g fill="{inputBackground}" stroke="{controlBorder}">
      <rect x="8" y="61" width="129" height="27" rx="3"/>
      <rect x="151" y="61" width="129" height="20" rx="3"/>
      <rect x="248" y="89" width="32" height="20" rx="3"/>
    </g>
    <g fill="{inputText}">
      <text x="13" y="72">router.example</text>
      <text x="13" y="84">printer.example</text>
      <text x="156" y="75">Any monitored host</text>
      <path d="M268 69l3 3 3-3" stroke="{inputText}" fill="none"/>
      <text x="264" y="103" font-weight="bold" text-anchor="middle">5</text>
    </g>
    <text x="76" y="104">2 replies</text>
    <text x="151" y="103">Misses per host</text>
    """.format(**colors)
    for i, color in enumerate(swatches):
        svg += f'<circle cx="{247 + i * 7}" cy="12" r="3" fill="{color}"/>'
    for i, color in enumerate(swatches):
        svg += (f'<rect x="{i * 58 + .5}" y="125.5" width="54" height="14" rx="3" '
                f'fill="{color}" stroke="#858c99" stroke-opacity=".65"/>')
    try:
        loader = GdkPixbuf.PixbufLoader.new_with_type('svg')
        loader.write((svg + '</svg>').encode())
        loader.close()
        return Gtk.Image.new_from_pixbuf(loader.get_pixbuf())
    except GLib.Error:
        # Minimal GTK installations can lack an SVG decoder.
        fallback = Gtk.Label()
        fallback.set_markup(' '.join(f'<span background="{color}">      </span>' for color in swatches))
        return fallback


def theme_key(item):
    return 'theme:' + item['id'] if item else 'System'


def title_for(item):
    return f"{item['name']} ({item['appearance'].title()})" if item else 'System Default (Automatic)'


def caption(text='', style=None):
    widget = Gtk.Label(label=text, xalign=0, ellipsize=Pango.EllipsizeMode.END, hexpand=True)
    if style:
        widget.get_style_context().add_class(style)
    return widget


def feedback(widget, message):
    widget.set_text(' '.join(message.splitlines()))
    widget.set_tooltip_text(message)


def set_icon(control, dark):
    icon = 'weather-clear-night-symbolic' if dark else 'weather-clear-symbolic'
    image = (Gtk.Image.new_from_icon_name(icon, Gtk.IconSize.BUTTON)
             if Gtk.IconTheme.get_default().has_icon(icon) else Gtk.Label(label='☾' if dark else '☀'))
    control.set_image(image)
    control.set_always_show_image(True)


class Appearance:
    """Install style providers in this GTK process only, preserving desktop preferences."""

    def __init__(self, owner, model):
        self.owner = owner
        self.themes = model['themes']
        self.mode = model['mode']
        self.warning = model.get('libraryWarning') or ''
        self.open_picker = self.fade = None
        self.palette = button('', self.picker, 'Color themes')
        icon = 'applications-graphics-symbolic'
        if Gtk.IconTheme.get_default().has_icon(icon):
            self.palette.set_image(Gtk.Image.new_from_icon_name(icon, Gtk.IconSize.BUTTON))
            self.palette.set_always_show_image(True)
        else:
            self.palette.set_label('Themes')
        self.toggle = button('', self.switch)
        self.toggle.connect('button-press-event', self.gesture)
        self.settings = Gtk.Settings.get_default()
        self.signals = [self.settings.connect('notify::' + key, self.update)
                        for key in ('gtk-theme-name', 'gtk-application-prefer-dark-theme', 'gtk-enable-animations')]
        self.desktop = None
        schemas = Gio.SettingsSchemaSource.get_default()
        schema = schemas.lookup('org.gnome.desktop.interface', True) if schemas else None
        if schema and schema.has_key('color-scheme'):
            self.desktop = Gio.Settings.new_full(schema, None, None)
            self.desktop_signal = self.desktop.connect('changed::color-scheme', self.update)
        self.providers = []
        self.style = self.install(PICKER_CSS, 600)
        self.update()

    def install(self, css, priority):
        provider = Gtk.CssProvider()
        provider.load_from_data(css)
        Gtk.StyleContext.add_provider_for_screen(self.owner.get_screen(), provider, priority)
        return provider

    def remove(self, provider):
        Gtk.StyleContext.remove_provider_for_screen(self.owner.get_screen(), provider)

    def clear(self):
        for provider in self.providers:
            self.remove(provider)
        self.providers.clear()

    def close(self):
        self.end_fade()
        self.clear()
        self.remove(self.style)
        for signal in self.signals:
            self.settings.disconnect(signal)
        if self.desktop:
            self.desktop.disconnect(self.desktop_signal)

    def end_fade(self):
        if self.fade:
            self.remove(self.fade)
            GLib.source_remove(self.timer)
            self.fade = None

    def update(self, *_, animate=False):
        self.clear()
        name = self.settings.props.gtk_theme_name.lower()
        self.contrast = 'highcontrast' in name.replace('-', '')
        if self.contrast or not self.settings.props.gtk_enable_animations:
            self.end_fade()
        elif animate and self.toggle.get_mapped():
            self.end_fade()
            self.fade = self.install(FADE_CSS, 600)
            self.timer = GLib.timeout_add(200, self.end_fade)

        self.by_key = {theme_key(item): item for item in self.themes}
        current = self.by_key.get(self.mode)
        partner = self.by_key.get(current.get('partnerKey')) if current else None
        base_dark = bool(self.settings.props.gtk_application_prefer_dark_theme
                         or 'dark' in name or 'inverse' in name)
        known, background = Gtk.Label().get_style_context().lookup_color('theme_base_color')
        if known and not base_dark and name != 'adwaita':
            base_dark = .299 * background.red + .587 * background.green + .114 * background.blue < .5
        scheme = self.desktop.get_string('color-scheme') if self.desktop else None
        self.dark = base_dark
        if not self.contrast:
            if current:
                self.dark = current['appearance'] == 'dark'
            elif self.mode in ('Light', 'Dark'):
                self.dark = self.mode == 'Dark'
            elif scheme in ('prefer-dark', 'prefer-light'):
                self.dark = scheme == 'prefer-dark'
            if self.dark != base_dark:
                provider = Gtk.CssProvider.get_named('Adwaita', 'dark' if self.dark else None)
                Gtk.StyleContext.add_provider_for_screen(self.owner.get_screen(), provider, 401)
                self.providers.append(provider)
            if current:
                self.providers.append(self.install(theme_css(current), 599))

        self.selection = ('System Default' if self.mode == 'System' else self.mode + ' mode')
        if current:
            self.selection = title_for(current) if partner else current['name']
        set_icon(self.toggle, self.dark)
        source = 'system high contrast' if self.contrast else (
            current['name'] if current else 'System Default' if self.mode == 'System' else 'app preference')
        state = f"{'Dark' if self.dark else 'Light'} mode ({source})"
        target = title_for(partner) if partner else 'light mode' if self.dark else 'dark mode'
        tip = f'{state}. Click to switch to {target}. Right-click or Shift-click to restore System Default.'
        if self.contrast:
            tip += ' High contrast takes priority.'
        self.toggle.set_tooltip_text(tip)
        self.toggle.get_accessible().set_name('App appearance, ' + state)
        if self.open_picker:
            self.open_picker.update()

    def gesture(self, _, event):
        if event.button == 3 or (event.button == 1 and event.state & Gdk.ModifierType.SHIFT_MASK):
            self.select(self.owner, 'System')
            return True
        return False

    def switch(self):
        current = self.by_key.get(self.mode)
        partner = current.get('partnerKey') if current else None
        mode = partner if partner in self.by_key else 'Light' if self.dark else 'Dark'
        self.select(self.owner, mode)

    def accept(self, result):
        old = self.mode
        self.mode = result['mode']
        self.themes = result.get('themes', self.themes)
        self.warning = result.get('libraryWarning') or ''
        self.update(animate=self.mode != old)

    def select(self, parent, mode):
        try:
            self.accept(self.owner.request('mode', mode=mode))
        except ValueError as exc:
            notice(parent, 'Cannot change colors', str(exc))
            self.update()

    def picker(self):
        # Reload both files without reopening Settings or discarding edits on any tab.
        try:
            self.accept(self.owner.request('themes'))
        except ValueError as exc:
            notice(self.owner, 'Cannot refresh color themes', str(exc))
            return
        with dialog(self.owner, 'Color themes', 1040, 680) as (window, content):
            self.open_picker = PalettePicker(self, window, content)
            try:
                window.run()
            finally:
                self.open_picker = None
        self.palette.grab_focus()

    def manage(self, parent):
        with dialog(parent, 'Add/remove themes', 575, 520) as (window, content):
            content.add(caption('Your themes', 'palette-title'))
            hint = label('Imports go to User Themes.json. A personal theme takes priority over '
                         'an installed theme with the same ID. Removing a theme edits its file.')
            hint.set_width_chars(35)
            content.add(hint)
            entries = column(6)
            entries.get_accessible().set_name('Installed and personal themes')
            status = label()
            status.set_width_chars(30)
            status.set_lines(3)
            status.set_ellipsize(Pango.EllipsizeMode.END)
            status.get_accessible().set_role(Atk.Role.STATUSBAR)
            feedback(status, self.warning)

            def request(op, **args):
                try:
                    result = self.owner.request(op, **args)
                    if op != 'export':
                        self.accept(result)
                        render()
                    feedback(status, result['message'])
                except ValueError as exc:
                    feedback(status, str(exc))
                add.grab_focus()

            def add_files():
                paths = choose_files(window, 'Add themes', themes=True)
                if paths:
                    request('import', paths=paths)

            def owner_file(theme):
                return 'User Themes.json' if theme['personal'] else 'JAM Themes.json'

            def remove(theme):
                detail = f"{theme['id']}\nThis removes the theme from {owner_file(theme)}."
                if self.mode == theme_key(theme):
                    detail += ' Watchdog will use System Default.'
                if notice(window, f'Remove {title_for(theme)}?', detail, 'Remove'):
                    request('remove', key=theme_key(theme))

            def export(theme, kind):
                name = theme['name'] if theme else 'JAM Themes'
                if kind == 'single' and theme.get('partnerKey'):
                    name += ' ' + theme['appearance'].title()
                path = export_folder(window) if kind == 'separate' else export_path(window, name)
                if path:
                    request('export', path=path, key=theme_key(theme), kind=kind)

            def export_control(theme, description):
                if not theme.get('partnerKey'):
                    return button('Export…', lambda: export(theme, 'single'), 'Export theme…\n' + description)
                control = Gtk.MenuButton(label='Export…')
                control.get_accessible().set_name('Export ' + description)
                menu = Gtk.Menu()
                for text, kind in [('Export theme…', 'single'),
                                   ('Export light and dark together…', 'linked'),
                                   ('Export light and dark separately…', 'separate')]:
                    choice = Gtk.MenuItem(label=text)
                    choice.connect('activate', lambda _, scope=kind: export(theme, scope))
                    menu.append(choice)
                menu.show_all()
                control.set_popup(menu)
                return control

            def render():
                for child in entries.get_children():
                    child.destroy()
                if not self.themes:
                    entries.add(label('No themes added yet.'))
                for theme in self.themes:
                    title = column(3)
                    title.add(caption(' '.join(theme['name'].splitlines()), 'palette-name'))
                    title.add(caption(f"{theme['appearance'].title()} · {' '.join(theme['id'].splitlines())}"))
                    description = f"{title_for(theme)}\n{theme['id']}\n{owner_file(theme)}"
                    title.set_tooltip_text(description)
                    item = row(title)
                    item.get_style_context().add_class('palette-item')
                    item.add(export_control(theme, description))
                    item.add(button('Remove…', lambda t=theme: remove(t), 'Remove ' + description))
                    entries.add(item)
                entries.show_all()

            add = button('Add themes…', add_files)
            add.get_style_context().add_class('suggested-action')
            content.add(row(add, button('Export whole collection…', lambda: export(None, 'all'))))
            content.add(scroll(entries, 70))
            content.add(status)
            window.add_button('Close', Gtk.ResponseType.CLOSE)
            render()
            window.show_all()
            add.grab_focus()
            window.run()


class PaletteCard:
    """Sibling controls keep preview gestures independent of applying a theme."""

    def __init__(self, picker, index, current=None, partner=None):
        self.picker, self.index = picker, index
        self.current, self.partner = current, partner
        self.button = Gtk.ToggleButton()
        self.button.get_style_context().add_class('palette-card')
        self.button.connect('clicked', self.apply)
        self.marking = False
        self.cell = self.button
        self.preview = self.image = None
        self.content = column(6)
        self.button.add(self.content)
        self.name = caption(style='palette-name')
        self.check = Gtk.Label()
        self.check.get_style_context().add_class('palette-check')
        title = row(self.name, self.check)
        self.content.add(title)
        self.description = caption()
        if current:
            self.content.add(self.description)
            if partner:
                self.cell = Gtk.Overlay()
                self.cell.add(self.button)
                self.preview = button('', self.flip)
                self.preview.get_style_context().add_class('palette-variant')
                controls = row(self.preview)
                controls.set_halign(Gtk.Align.END)
                controls.set_valign(Gtk.Align.START)
                controls.set_margin_end(11)
                self.cell.add_overlay(controls)
                # Reserve the preview button's measured width and height in the
                # title row without intercepting clicks elsewhere on the card.
                slot = Gtk.Box()
                title.add(slot)
                size = Gtk.SizeGroup(mode=Gtk.SizeGroupMode.BOTH)
                size.add_widget(slot)
                size.add_widget(self.preview)
                self.cell.connect('size-allocate', self.position_preview, title, controls)
            else:
                title.pack_start(Gtk.Label(label=current['appearance'].title()), False, False, 0)
                title.reorder_child(self.check, -1)
        else:
            icon = Gtk.Image.new_from_icon_name('video-display-symbolic', Gtk.IconSize.BUTTON)
            title.add(icon)
            title.reorder_child(icon, 0)
            self.name.set_hexpand(False)
            self.name.set_ellipsize(Pango.EllipsizeMode.NONE)
            title.add(self.description)
            title.reorder_child(self.check, -1)
        self.render()

    def position_preview(self, _, allocation, title, controls):
        top = title.get_allocation().y - self.button.get_allocation().y
        if top != controls.get_margin_top():
            controls.set_margin_top(max(0, top))

    def apply(self, *_):
        if not self.marking:
            self.picker.appearance.select(self.picker.window, theme_key(self.current))

    def flip(self):
        self.current, self.partner = self.partner, self.current
        self.render()
        self.picker.position()

    def render(self):
        theme = self.current
        name = theme['name'] if theme else 'System Default'
        description = theme.get('description', '') if theme else 'Follow desktop colors and appearance.'
        self.name.set_text(' '.join(name.splitlines()))
        self.description.set_text(' '.join(description.splitlines()))
        tip = title_for(theme) + ('\n' + description if description else '')
        self.button.set_tooltip_text(tip)
        self.button.get_accessible().set_name(tip)
        if theme:
            if self.image:
                self.image.destroy()
            self.image = sample(theme)
            self.image.set_no_show_all(True)
            self.content.add(self.image)
            self.content.reorder_child(self.image, 0)
            if self.preview:
                self.preview.set_label(theme['appearance'].title())
                set_icon(self.preview, theme['appearance'] == 'dark')
                tip = f'Preview {title_for(self.partner)}. Select the card to apply it.'
                self.preview.set_tooltip_text(tip)
                self.preview.get_accessible().set_name(tip)
        self.mark()

    def mark(self):
        appearance = self.picker.appearance
        selected = appearance.mode == theme_key(self.current)
        self.check.set_text('✓' if selected else '')
        self.marking = True
        self.button.set_active(selected)
        self.marking = False
        if self.image:
            self.image.set_visible(not appearance.contrast)


class PalettePicker:
    def __init__(self, appearance, window, content):
        self.appearance, self.window = appearance, window
        self.catalog = self.dark = None
        self.cards = []
        self.columns = 1
        self.hint = caption()
        self.status = caption()
        self.status.get_accessible().set_role(Atk.Role.STATUSBAR)
        self.heading = row(label('Color themes', True), self.hint)
        self.heading.get_children()[0].get_style_context().add_class('palette-title')
        content.add(self.heading)
        self.grid = Gtk.Grid(column_homogeneous=True, column_spacing=14, row_spacing=14,
                             valign=Gtk.Align.START, margin=5)
        self.grid.get_accessible().set_name('Color themes')
        self.pane = scroll(self.grid, 90)
        self.pane.set_shadow_type(Gtk.ShadowType.NONE)
        # Let the window shrink before changing the grid's column count.
        self.pane.set_policy(Gtk.PolicyType.EXTERNAL, Gtk.PolicyType.AUTOMATIC)
        content.add(self.pane)
        self.manage = button('Add/remove themes', self.show_manager)
        self.done = button('Done', lambda: window.response(Gtk.ResponseType.CLOSE))
        self.done.get_style_context().add_class('suggested-action')
        self.done.set_size_request(84, -1)
        commands = row(self.manage, self.done)
        commands.set_halign(Gtk.Align.END)
        self.footer = row(self.status, commands)
        content.add(self.footer)
        window.connect('key-press-event', self.key)
        window.connect('size-allocate', self.arrange)
        self.grid.connect('size-allocate', self.reveal)
        window.connect('focus', self.tab)
        self.update()
        window.show_all()
        selected = next((card for card in self.cards if card.button.get_active()), self.cards[0])
        selected.button.grab_focus()

    def show_manager(self):
        self.appearance.manage(self.window)
        self.manage.grab_focus()

    def update(self):
        app = self.appearance
        if self.catalog is not app.themes:
            if self.catalog is None or (not self.catalog and app.themes):
                monitor = self.window.get_display().get_monitor_at_window(app.owner.get_window())
                area = monitor.get_workarea()
                width, height = (1040, 680) if app.themes else (660, 238)
                self.window.resize(min(width, int(area.width * .95)), min(height, int(area.height * .9)))
            self.catalog = app.themes
            previews = {theme_key(c.current) for c in self.cards if c.partner and self.dark == app.dark}
            for card in self.cards:
                card.cell.destroy()
            self.cards = [PaletteCard(self, 0)]
            seen = set()
            for index, item in enumerate(app.themes):
                if theme_key(item) in seen:
                    continue
                partner = app.by_key.get(item.get('partnerKey'))
                if partner:
                    seen.add(theme_key(partner))
                    if theme_key(partner) in previews or (theme_key(item) not in previews
                                                        and (item['appearance'] == 'dark') != app.dark):
                        item, partner = partner, item
                self.cards.append(PaletteCard(self, index + 1, item, partner))
            for index, card in enumerate(self.cards):
                self.grid.attach(card.cell, 0, index, 1, 1)
            hint = 'Choose a theme to apply it immediately.'
            if not app.themes:
                hint = 'Use Add/remove themes to import a JSON theme or collection.'
            elif any(card.preview for card in self.cards):
                hint = 'Use the sun or moon to preview. Select a card to apply it.'
            feedback(self.hint, hint)
            self.grid.show_all()
        else:
            for card in self.cards:
                if card.partner and self.dark != app.dark and (card.current['appearance'] == 'dark') != app.dark:
                    card.current, card.partner = card.partner, card.current
                    card.render()
                else:
                    card.mark()
        self.dark = app.dark
        self.position()
        contrast = ' High contrast takes priority.' if app.contrast else ''
        feedback(self.status, app.warning or app.selection + ' selected.' + contrast)

    def position(self):
        self.cards.sort(key=lambda c: (c.current is not None, c.current['name'].casefold() if c.current else '', c.index))
        for i, card in enumerate(self.cards):
            if i == 0:
                self.grid.child_set_property(card.cell, 'width', self.columns)
            else:
                self.grid.child_set_property(card.cell, 'left-attach', (i - 1) % self.columns)
                self.grid.child_set_property(card.cell, 'top-attach', 1 + (i - 1) // self.columns)

    def arrange(self, _, allocation):
        em = self.grid.create_pango_layout('M').get_pixel_size()[0]
        narrow = allocation.width < max(540, em * 46)
        for box in (self.heading, self.footer):
            box.set_orientation(Gtk.Orientation.VERTICAL if narrow else Gtk.Orientation.HORIZONTAL)
        # Each sample is 288 logical pixels wide, with card padding, the
        # inter-card gap and a gutter for non-overlay scrollbars.
        columns = max(1, min(3, (allocation.width - 44) // max(325, 20 * em)))
        if columns != self.columns:
            self.columns = columns
            self.position()

    def reveal(self, *_):
        focus = self.window.get_focus()
        for card in self.cards:
            if focus and focus in (card.button, card.preview):
                bounds = card.cell.get_allocation()
                self.pane.get_vadjustment().clamp_page(bounds.y, bounds.y + bounds.height)
                break

    def tab(self, _, direction):
        # GTK 3 normally visits overlays before their underlying buttons.
        # Always follow the visible card order, then its own preview control.
        if direction not in (Gtk.DirectionType.TAB_FORWARD, Gtk.DirectionType.TAB_BACKWARD):
            return False
        targets = [control for card in self.cards for control in (card.button, card.preview) if control]
        targets.extend((self.manage, self.done))
        if direction == Gtk.DirectionType.TAB_BACKWARD:
            targets.reverse()
        focus = self.window.get_focus()
        index = targets.index(focus) + 1 if focus in targets else 0
        targets[index % len(targets)].grab_focus()
        self.reveal()
        return True

    def key(self, _, event):
        if event.keyval == Gdk.KEY_Escape:
            self.window.response(Gtk.ResponseType.CLOSE)
            return True
        index = next((i for i, c in enumerate(self.cards) if c.button == self.window.get_focus()), None)
        if index is None:
            return False
        last = len(self.cards) - 1
        down = index if (index - 1) // self.columns == (last - 1) // self.columns else index + self.columns
        direction = -1 if self.grid.get_direction() == Gtk.TextDirection.RTL else 1
        targets = {Gdk.KEY_Left: index - direction, Gdk.KEY_Right: index + direction,
                   Gdk.KEY_Up: index - self.columns, Gdk.KEY_Down: down if index else 1,
                   Gdk.KEY_Home: 0, Gdk.KEY_End: last, Gdk.KEY_space: index,
                   Gdk.KEY_Return: index, Gdk.KEY_KP_Enter: index}
        if event.keyval not in targets:
            return False
        card = self.cards[max(0, min(last, targets[event.keyval]))]
        card.button.grab_focus()
        card.apply()
        self.reveal()
        return True
