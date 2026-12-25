// SPDX-FileCopyrightText: 2026 JramJAM
// SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Collections.Generic;
using System.IO;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace WatchdogAppearance {
    public sealed class EventHistory {
        private readonly Queue<string> recent = new Queue<string>(250);
        public string[] Entries { get { return recent.ToArray(); } }
        public bool Pending { get; private set; }

        public EventHistory(string directory, DateTimeOffset now, int days, bool cleanup) {
            if (days < 1 || days > 9999) throw new ArgumentOutOfRangeException("days");
            if (!Directory.Exists(directory)) return;
            CheckPath(directory);
            string path = Path.Combine(directory, "watchdog-events.log");
            foreach (string file in new[] { path + ".1", path }) {
                try {
                    CheckPath(file);
                    Filter(file, now.AddDays(-days), now, cleanup);
                } catch (FileNotFoundException) { }
                  catch (IOException) { Pending = true; }
                  catch (UnauthorizedAccessException) { Pending = true; }
            }
        }

        private static void CheckPath(string path) {
            if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Unexpected history link.");
        }

        private void Filter(string file, DateTimeOffset cutoff, DateTimeOffset now, bool cleanup) {
            byte[] data;
            using (var input = File.Open(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var reader = new BinaryReader(input)) {
                // Both normal files rotate at 1 MiB. Never rewrite an oversized partial read.
                const int limit = 2 * 1024 * 1024;
                if (input.Length > limit) {
                    input.Seek(-limit, SeekOrigin.End);
                    if (cleanup) Pending = true;
                    cleanup = false;
                }
                data = reader.ReadBytes((int)(input.Length - input.Position));
            }
            byte[] original = data;
            int start = data.Length >= 3 && data[0] == 239 && data[1] == 187 && data[2] == 191 ? 3 : 0;
            int kept = start;
            // Preserve the original bytes of unrecognized lines, including line endings.
            for (int pos = start; pos < data.Length;) {
                int lf = Array.IndexOf(data, (byte)10, pos);
                int next = lf < 0 ? data.Length : lf + 1;
                int length = next - pos;
                DateTimeOffset stamp;
                if (length >= 28 && data[pos + 26] == 32 && data[pos + 27] == 32 &&
                    DateTimeOffset.TryParseExact(Encoding.ASCII.GetString(data, pos, 26),
                        "yyyy-MM-dd HH:mm:ss zzz", CultureInfo.InvariantCulture, DateTimeStyles.None, out stamp)) {
                    if (stamp < cutoff) { pos = next; continue; }
                    if (stamp <= now) {
                        if (recent.Count == 250) recent.Dequeue();
                        recent.Enqueue(Encoding.UTF8.GetString(data, pos, length).TrimEnd('\r','\n'));
                    }
                }
                if (cleanup && kept != pos) {
                    if (data == original) data = (byte[])original.Clone();
                    Buffer.BlockCopy(original, pos, data, kept, length);
                }
                kept += length;
                pos = next;
            }
            if (!cleanup || kept == data.Length) return;

            // Cooperating writers use the mutex. Also reject any change or
            // an open writer from a legacy copy before committing the replacement.
            string temp = file + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                if (kept > start) {
                    using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                        output.Write(data, 0, kept);
                        output.Flush(true);
                    }
                }
                using (var guard = File.Open(file, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
                using (var reader = new BinaryReader(guard)) {
                    if (guard.Length != original.Length || !original.SequenceEqual(reader.ReadBytes(original.Length))) { Pending = true; return; }
                    if (kept == start) File.Delete(file);
                    else File.Replace(temp, file, null);
                }
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }

    // WinForms on .NET Framework has no application color-mode API.
    public static class NativeTheme {
        [DllImport("user32.dll")]
        public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll")]
        public static extern uint GetDpiForWindow(IntPtr window);
        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
        [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)]
        private static extern int SetWindowTheme(IntPtr hwnd, string application, string classes);
        [DllImport("uxtheme.dll", EntryPoint = "#135")]
        private static extern int SetPreferredAppMode(int mode);
        [DllImport("uxtheme.dll", EntryPoint = "#136")]
        private static extern void FlushMenuThemes();

        [DllImport("uxtheme.dll", EntryPoint = "#96", CharSet = CharSet.Unicode)]
        private static extern int GetImmersiveColorTypeFromName(string name);
        [DllImport("uxtheme.dll", EntryPoint = "#98")]
        private static extern int GetImmersiveUserColorSetPreference(bool forceCheck, bool reserved);
        [DllImport("uxtheme.dll", EntryPoint = "#95")]
        private static extern uint GetImmersiveColorFromColorSetEx(int set, int type, bool ignoreHighContrast, int cacheMode);

        public static Color ReadDarkSurface(string name, Color fallback) {
            try {
                int type = GetImmersiveColorTypeFromName(name);
                if (type < 0) return fallback;
                int set = GetImmersiveUserColorSetPreference(false, false);
                uint abgr = GetImmersiveColorFromColorSetEx(set, type, true, 0);
                // Missing resources can return transparent or sentinel magenta.
                if ((abgr >> 24) != 255 || abgr == 0xffff00ff) return fallback;
                return Color.FromArgb((byte)abgr, (byte)(abgr >> 8), (byte)(abgr >> 16));
            } catch (EntryPointNotFoundException) { return fallback; }
        }

        public static void Menus(bool highContrast, bool followWindows, bool dark) {
            // Optional UXTheme exports on 1903+. The setting is process-local.
            if (Environment.OSVersion.Version.Build < 18362) return;
            try {
                SetPreferredAppMode(highContrast ? 0 : (followWindows ? 1 : (dark ? 2 : 3)));
                FlushMenuThemes();
            } catch (EntryPointNotFoundException) { }
        }

        public static void Frame(Form form, bool dark, bool effects) {
            int mode = dark ? 1 : 0;
            DwmSetWindowAttribute(form.Handle, 20, ref mode, sizeof(int));
            // System backdrop on supported Windows 11 builds. DWM owns composition.
            int backdrop = effects ? 2 : 1;
            DwmSetWindowAttribute(form.Handle, 38, ref backdrop, sizeof(int));
        }

        public static void Child(Control control, bool dark) {
            string theme = dark ? (control is ComboBox ? "DarkMode_CFD" : "DarkMode_Explorer") : null;
            SetWindowTheme(control.Handle, theme, null);
        }

        public static Color Tint(Color surface, Color ink, int percent) {
            int rest = 100 - percent;
            return Color.FromArgb((surface.R * rest + ink.R * percent) / 100,
                (surface.G * rest + ink.G * percent) / 100,
                (surface.B * rest + ink.B * percent) / 100);
        }

        private static double Linear(byte channel) {
            double value = channel / 255d;
            return value <= .04045 ? value / 12.92 : Math.Pow((value + .055) / 1.055, 2.4);
        }

        private static double Luminance(Color color) {
            return .2126 * Linear(color.R) + .7152 * Linear(color.G) + .0722 * Linear(color.B);
        }

        public static double Contrast(Color a, Color b) {
            double x = Luminance(a) + .05, y = Luminance(b) + .05;
            return Math.Max(x, y) / Math.Min(x, y);
        }

        public static Color Readable(Color surface, Color color, Color ink, double minimum) {
            for (int percent = 0; percent < 100; percent += 5) {
                Color candidate = Tint(color, ink, percent);
                if (Contrast(surface, candidate) >= minimum) return candidate;
            }
            return ink;
        }
    }

    // Observe the form's existing client area without adding a child window.
    public sealed class HeaderClick : IMessageFilter {
        [DllImport("user32.dll")]
        private static extern short GetKeyState(Keys key);
        private readonly Form owner;
        private readonly Action open;
        private Rectangle target, drag;
        private bool pending;

        public HeaderClick(Form owner, Action open) {
            this.owner = owner;
            this.open = open;
            owner.MouseDown += Press;
            owner.MouseMove += delegate(object sender, MouseEventArgs e) {
                // A final move can arrive with the left button already up.
                if (!target.IsEmpty && (!Inside(e.Location) ||
                    (Control.MouseButtons & ~MouseButtons.Left) != MouseButtons.None)) Cancel();
            };
            owner.MouseUp += Release;
            owner.MouseCaptureChanged += delegate { if (!owner.Capture) Cancel(); };
            owner.Deactivate += delegate { Cancel(); };
            owner.Leave += delegate { Cancel(); };
            Application.AddMessageFilter(this);
            owner.Disposed += delegate { Application.RemoveMessageFilter(this); };
        }

        public Rectangle Bounds {
            get {
                int side = (int)Math.Round(8 * NativeTheme.GetDpiForWindow(owner.Handle) / 96.0);
                return new Rectangle(0, 0, side, side);
            }
        }

        private static bool ShiftOnly() {
            return Control.ModifierKeys == Keys.Shift &&
                GetKeyState(Keys.LWin) >= 0 && GetKeyState(Keys.RWin) >= 0;
        }

        private void Press(object sender, MouseEventArgs e) {
            if (!target.IsEmpty) { Cancel(); return; }
            if (pending || e.Button != MouseButtons.Left || Control.MouseButtons != MouseButtons.Left ||
                !owner.Capture || !owner.ContainsFocus || !ShiftOnly() || !Bounds.Contains(e.Location)) return;
            target = Bounds;
            var size = SystemInformation.DragSize;
            // Use the same movement tolerance on either side of the press.
            int dx = size.Width / 2, dy = size.Height / 2;
            drag = new Rectangle(e.X - dx, e.Y - dy, 2 * dx + 1, 2 * dy + 1);
        }

        private bool Inside(Point p) {
            return owner.Capture && owner.ContainsFocus && ShiftOnly() &&
                target == Bounds && target.Contains(p) && drag.Contains(p);
        }

        // A scrolled child can cover the client origin. Route only the matching
        // press to the form so WinForms owns capture for the rest of the click.
        public bool PreFilterMessage(ref Message m) {
            const int LeftDown = 0x201;
            if (target.IsEmpty) {
                if (m.Msg != LeftDown || pending || !owner.IsHandleCreated || m.HWnd == owner.Handle ||
                    !owner.Enabled || !owner.ContainsFocus || !ShiftOnly() || Control.MouseButtons != MouseButtons.Left)
                    return false;
                var child = Control.FromHandle(m.HWnd);
                if (child == null || child.FindForm() != owner) return false;
                var local = new Point(unchecked((int)m.LParam.ToInt64()));
                var point = owner.PointToClient(child.PointToScreen(local));
                if (!Bounds.Contains(point)) return false;
                var press = Message.Create(owner.Handle, LeftDown, m.WParam, (IntPtr)((point.Y << 16) | point.X));
                owner.WindowTarget.OnMessage(ref press);
                return true;
            }
            // Observe modifier transitions before a focused editor can consume them.
            const int KeyDown = 0x100, KeyUp = 0x101, SysKeyDown = 0x104, SysKeyUp = 0x105;
            const int Wheel = 0x20a, HorizontalWheel = 0x20e;
            if (m.Msg == KeyDown && (Keys)m.WParam.ToInt32() == Keys.ShiftKey && ShiftOnly()) return false;
            if (m.Msg == KeyDown || m.Msg == KeyUp || m.Msg == SysKeyDown || m.Msg == SysKeyUp ||
                m.Msg == Wheel || m.Msg == HorizontalWheel) Cancel();
            return false;
        }

        private void Cancel() {
            target = Rectangle.Empty;
        }

        private void Release(object sender, MouseEventArgs e) {
            if (target.IsEmpty) return;
            bool valid = e.Button == MouseButtons.Left && Control.MouseButtons == MouseButtons.None && Inside(e.Location);
            Cancel();
            if (!valid) return;
            // Let WinForms finish releasing mouse capture before entering a modal loop.
            pending = true;
            owner.BeginInvoke(new Action(delegate {
                try {
                    if (!owner.IsDisposed && owner.Enabled && owner.ContainsFocus) open();
                } finally { pending = false; }
            }));
        }
    }

    // Preserve the original layout for each DPI/text-scale transition. Repeated
    // relative scaling rounds the same controls over and over and clips labels.
    public sealed class DialogLayout : IDisposable {
        private readonly Size size;
        private readonly Dictionary<Control, Rectangle> bounds = new Dictionary<Control, Rectangle>();
        private Font body, heading, section, emphasis, mono, hint;
        private int lastDpi;
        private bool compact;
        private float lastScale;
        private Rectangle lastWork;

        public DialogLayout(Form form) {
            size = form.ClientSize;
            Capture(form);
        }

        private void Capture(Control parent) {
            foreach (Control child in parent.Controls) {
                if (!(child is TabPage)) bounds.Add(child, child.Bounds);
                if (child is TabControl || child is TabPage) Capture(child);
            }
        }

        public void Fit(Form form, string family, float textScale, Control title) {
            int dpi = (int)NativeTheme.GetDpiForWindow(form.Handle);
            float scale = textScale * dpi / 96f;
            var work = Screen.FromControl(form).WorkingArea;
            bool rescale = body == null || lastDpi != dpi || lastScale != textScale || body.Name != family;
            var picker = form as ThemePicker;
            bool empty = picker != null && picker.Controls["ThemeList"].Controls.Count == 1;
            if (!rescale && work == lastWork && compact == empty) return;
            compact = empty;
            lastWork = work;
            form.AutoScrollPosition = Point.Empty;
            form.AutoScrollMinSize = Size.Empty;
            form.AutoScroll = false;
            var logical = compact ? new Size(640, 190) : size;
            var desired = new Size((int)Math.Ceiling(logical.Width * scale), (int)Math.Ceiling(logical.Height * scale));
            int maxWidth = Math.Max(1, work.Width - form.Width + form.ClientSize.Width);
            int maxHeight = Math.Max(1, work.Height - form.Height + form.ClientSize.Height);
            int scrollWidth = desired.Height > maxHeight ? SystemInformation.VerticalScrollBarWidth : 0;
            int scrollHeight = desired.Width > maxWidth ? SystemInformation.HorizontalScrollBarHeight : 0;
            form.SuspendLayout();
            try {
                if (rescale) {
                    // Use physical pixels so the PowerShell host's startup DPI
                    // does not determine text size on a different display.
                    Font oldBody = body, oldHeading = heading, oldSection = section, oldEmphasis = emphasis, oldMono = mono, oldHint = hint;
                    body = new Font(family, (title == null ? 10f : 11f) * scale * 96 / 72, GraphicsUnit.Pixel);
                    form.Font = body;
                    if (form.Controls.ContainsKey("GalleryHeading")) {
                        heading = new Font(family, 23f * scale, FontStyle.Bold, GraphicsUnit.Pixel);
                        form.Controls["GalleryHeading"].Font = heading;
                    }
                    if (title != null) {
                        heading = new Font(family, 19f * scale, FontStyle.Bold, GraphicsUnit.Pixel);
                        section = new Font(family, 18f * scale, FontStyle.Bold, GraphicsUnit.Pixel);
                        emphasis = new Font(body, FontStyle.Bold);
                        hint = new Font(family, 10f * scale * 96 / 72, GraphicsUnit.Pixel);
                        mono = new Font("Consolas", 15f * scale, GraphicsUnit.Pixel);
                        title.Font = heading;
                    }
                    if (oldBody != null) oldBody.Dispose();
                    if (oldHeading != null) oldHeading.Dispose();
                    foreach (var pair in bounds) {
                        switch (pair.Key.Name) {
                            case "Section": pair.Key.Font = section; break;
                            case "Emphasis": pair.Key.Font = emphasis; break;
                            case "Hint": pair.Key.Font = hint; break;
                            case "HostText": pair.Key.Font = mono; break;
                        }
                        var tabs = pair.Key as Tabs;
                        if (tabs != null) tabs.ItemSize = new Size((int)(166 * scale), (int)(36 * scale));
                        Rectangle r = pair.Value;
                        pair.Key.Bounds = Rectangle.Round(new RectangleF(r.X * scale, r.Y * scale, r.Width * scale, r.Height * scale));
                    }
                    if (oldSection != null) oldSection.Dispose();
                    if (oldEmphasis != null) oldEmphasis.Dispose();
                    if (oldHint != null) oldHint.Dispose();
                    if (oldMono != null) oldMono.Dispose();
                    lastDpi = dpi;
                    lastScale = textScale;
                }
                if (form is LicenseWindow) {
                    form.MinimumSize = Size.Empty;
                    form.ClientSize = new Size(Math.Min(desired.Width, maxWidth), Math.Min(desired.Height, maxHeight));
                    form.MinimumSize = new Size(Math.Min(form.Width, (int)(380 * scale)),
                        Math.Min(form.Height, (int)(300 * scale)));
                } else if (picker != null) {
                    if (compact && maxWidth < 640*scale) desired.Height = (int)(300*scale);
                    picker.MinimumSize = Size.Empty;
                    picker.ClientSize = new Size(Math.Min(desired.Width, maxWidth), Math.Min(desired.Height, maxHeight));
                    picker.MinimumSize = new Size(Math.Min(picker.Width, (int)((compact ? 580 : 336)*scale) + work.Width - maxWidth),
                        Math.Min(picker.Height, (int)(300*scale) + work.Height - maxHeight));
                    picker.Arrange();
                } else {
                    form.ClientSize = new Size(Math.Min(desired.Width + scrollWidth, maxWidth),
                        Math.Min(desired.Height + scrollHeight, maxHeight));
                    if (scrollHeight != 0 || scrollWidth != 0) {
                        form.AutoScroll = true;
                        form.AutoScrollMinSize = desired;
                    }
                }
                form.Left = Math.Max(work.Left, Math.Min(form.Left, work.Right - form.Width));
                form.Top = Math.Max(work.Top, Math.Min(form.Top, work.Bottom - form.Height));
            } finally { form.ResumeLayout(); }
            if (form.AutoScroll) form.AutoScrollPosition = Point.Empty;
        }

        public void Dispose() {
            if (body != null) body.Dispose();
            if (heading != null) heading.Dispose();
            if (section != null) section.Dispose();
            if (emphasis != null) emphasis.Dispose();
            if (hint != null) hint.Dispose();
            if (mono != null) mono.Dispose();
        }
    }

    public sealed class LicenseWindow : Form {
        protected override void OnLoad(EventArgs e) {
            base.OnLoad(e);
            // The appearance handler has now fitted the window to the owner's DPI.
            CenterToParent();
        }

        protected override void OnLayout(LayoutEventArgs e) {
            base.OnLayout(e);
            if (CancelButton == null || Disposing) return;
            float scale = Font.Size / (40f / 3);
            Func<int, int> px = v => (int)Math.Round(v * scale);
            int w = ClientSize.Width, h = ClientSize.Height;
            Controls["GalleryHeading"].SetBounds(px(18), px(10), w - px(36), px(36));
            Controls["LicenseText"].SetBounds(px(18), px(54), w - px(36), Math.Max(1, h - px(116)));
            ((Control)CancelButton).SetBounds(w - px(118), h - px(48), px(100), px(34));
        }
    }

    // Keep the heading and both actions outside the scrolling options.
    public sealed class ThemePicker : Form {
        protected override void OnResize(EventArgs e) {
            base.OnResize(e);
            Arrange();
        }

        public void Arrange() {
            var list = Controls["ThemeList"] as ThemeList;
            if (list == null || !Controls.ContainsKey("DoneTheme")) return;
            float scale = Font.Size / (40f / 3);
            Func<int, int> px = v => (int)Math.Round(v * scale);
            int w = ClientSize.Width, h = ClientSize.Height;
            bool narrow = w < px(520);
            int x = px(narrow ? 12 : 24);
            bool stack = w < px(570);
            int top = px(narrow ? 79 : 60), footer = px(stack ? 94 : 58);
            Controls["GalleryHeading"].SetBounds(x, px(narrow ? 6 : 14), px(160), px(34));
            int start = narrow ? x : x + px(164);
            Controls["GalleryHint"].SetBounds(start, px(narrow ? 38 : 15), w - start - x, px(34));
            list.SetBounds(x, top, w - x - px(8), Math.Max(1, h - top - footer));
            int manageLeft = w - x - px(280);
            Controls["GalleryNotice"].SetBounds(x, h - footer, stack ? w - 2*x : manageLeft - x - px(12),
                stack ? px(36) : footer);
            Controls["ManageThemes"].SetBounds(manageLeft, h - px(48), px(180), px(36));
            Controls["DoneTheme"].SetBounds(w - x - px(90), h - px(48), px(90), px(36));
        }
    }

    // Native radio buttons provide one tab stop, checked state and an accessible
    // action for every card. Grid navigation follows the current column count.
    public sealed class ThemeList : Panel {
        public Color Edge { get; set; }
        public Color Card { get; set; }
        public Color Muted { get; set; }
        public Color Outline { get; set; }
        public int Columns { get; private set; }
        public event EventHandler SelectedIndexChanged;
        private int selected = -1;
        private string prefix = "";
        private int lastKey;
        private bool arranging;

        public ThemeList() {
            AutoScroll = true;
            TabStop = false;
            DoubleBuffered = true;
            AccessibleRole = AccessibleRole.Grouping;
        }

        public int SelectedIndex {
            get { return selected; }
            set {
                if (value == selected || value < -1 || value >= Controls.Count) return;
                selected = value;
                foreach (ThemeCard card in Controls) {
                    card.Checked = card.TabIndex == selected;
                    card.TabStop = card.TabIndex == Math.Max(0, selected);
                }
                if (value >= 0 && IsHandleCreated) ScrollControlIntoView(Controls[value]);
                if (SelectedIndexChanged != null) SelectedIndexChanged(this, EventArgs.Empty);
            }
        }

        public void AddOption(string name, Color[] swatches, string kind, string description,
                              System.Collections.IDictionary roles) {
            int index = Controls.Count;
            var card = new ThemeCard(swatches, kind, description, roles) {
                Text = name, AccessibleName = name, AccessibleDescription = kind + ". " + description,
                TabIndex = index, TabStop = index == 0, AutoCheck = false, Cursor = Cursors.Hand
            };
            card.Click += delegate { Choose(index); };
            Controls.Add(card);
        }

        protected override void OnSizeChanged(EventArgs e) {
            base.OnSizeChanged(e);
            Reflow();
        }

        protected override void OnFontChanged(EventArgs e) {
            base.OnFontChanged(e);
            Reflow();
        }

        public void ClearOptions() {
            selected = -1;
            prefix = "";
            AutoScrollPosition = Point.Empty;
            while (Controls.Count > 0) Controls[Controls.Count-1].Dispose();
        }

        public void Reflow() {
            if (arranging || Controls.Count == 0 || Width < 1) return;
            arranging = true;
            SuspendLayout();
            try {
                AutoScrollPosition = Point.Empty;
                float scale = Font.Size / (40f / 3);
                Func<int, int> px = v => (int)Math.Round(v * scale);
                int gap = px(14), width = Math.Max(1, Width - SystemInformation.VerticalScrollBarWidth - px(9));
                Columns = Math.Max(1, Math.Min(3, (width + gap) / px(300)));
                int cell = (width + gap) / Columns;
                int systemHeight = px(width < px(480) ? 78 : 50);
                Controls[0].SetBounds(0, 0, width, systemHeight);
                int top = systemHeight + gap;
                for (int first = 1; first < Controls.Count; first += Columns) {
                    int count = Math.Min(Columns, Controls.Count - first);
                    int height = 0;
                    for (int i = 0; i < count; i++)
                        height = Math.Max(height, ((ThemeCard)Controls[first+i]).CardHeight(cell-gap));
                    for (int i = 0; i < count; i++) {
                        int w = i == Columns-1 ? width - i*cell : cell-gap;
                        Controls[first+i].SetBounds(i*cell, top, w, height);
                    }
                    top += height + gap;
                }
                AutoScrollMinSize = new Size(width, top-gap);
            } finally { ResumeLayout(true); PerformLayout(); arranging = false; }
            if (selected >= 0 && IsHandleCreated) ScrollControlIntoView(Controls[selected]);
        }

        internal bool Navigate(int current, Keys key) {
            int last = Controls.Count - 1, next;
            int step = Math.Max(1, Columns);
            int page = step * Math.Max(1, ClientSize.Height / Math.Max(1, Controls[last].Height));
            switch (key) {
                case Keys.Home: next = 0; break;
                case Keys.End: next = last; break;
                case Keys.Left: next = current-1; break;
                case Keys.Right: next = current+1; break;
                case Keys.Up: next = current-step; break;
                case Keys.Down: next = current == 0 ? 1 : current+step; break;
                case Keys.PageUp: next = current-page; break;
                case Keys.PageDown: next = current+page; break;
                default: return false;
            }
            Choose(Math.Min(last, Math.Max(0, next)));
            return true;
        }

        private void Choose(int index) {
            Controls[index].Focus();
            SelectedIndex = index;
        }

        internal void Search(int current, char letter) {
            int now = Environment.TickCount;
            if (unchecked(now-lastKey) > 1000) prefix = "";
            lastKey = now;
            prefix += letter;
            for (int n = 0; n <= Controls.Count; n++) {
                int index = (current + n) % Controls.Count;
                if ((n > 0 || prefix.Length > 1) &&
                    Controls[index].Text.StartsWith(prefix, StringComparison.CurrentCultureIgnoreCase)) {
                    Choose(index);
                    return;
                }
            }
            prefix = "";
        }
    }

    public sealed class ThemeCard : RadioButton {
        private readonly Color[] swatches;
        private readonly string kind, description;
        private readonly System.Collections.IDictionary roles;
        private bool hover;
        private ThemeList Gallery { get { return (ThemeList)Parent; } }
        private float ScaleFactor { get { return Font.Size / (40f / 3); } }
        private int Px(int v) { return (int)Math.Round(ScaleFactor*v); }
        private const TextFormatFlags Line = TextFormatFlags.SingleLine | TextFormatFlags.VerticalCenter |
            TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding | TextFormatFlags.EndEllipsis;
        private const TextFormatFlags Wrap = TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding;

        public ThemeCard(Color[] colors, string appearance, string detail, System.Collections.IDictionary palette) {
            swatches = colors;
            kind = appearance;
            description = detail;
            roles = palette;
            AutoSize = false;
            SetStyle(ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        }

        // RadioButton can fire Click when it receives focus. In a manual
        // light/dark mode, focusing System Default must not apply it.
        private bool entering;
        protected override void OnEnter(EventArgs e) {
            entering = true;
            try { base.OnEnter(e); }
            finally { entering = false; }
        }

        protected override void OnClick(EventArgs e) {
            if (!entering) base.OnClick(e);
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData) {
            return Gallery.Navigate(TabIndex, keyData) || base.ProcessCmdKey(ref msg, keyData);
        }

        protected override void OnKeyPress(KeyPressEventArgs e) {
            if (Char.IsLetterOrDigit(e.KeyChar)) {
                Gallery.Search(TabIndex, e.KeyChar);
                e.Handled = true;
            }
            base.OnKeyPress(e);
        }

        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); hover = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = false; Invalidate(); }

        private int PreviewHeight(int width) { return Math.Min(Px(158), (int)Math.Round((width-Px(24)) * .4)); }
        internal int CardHeight(int width) {
            int textHeight = TextRenderer.MeasureText(description, Font,
                new Size(Math.Max(1,width-Px(26)), Int32.MaxValue), Wrap).Height;
            return PreviewHeight(width) + Px(84) + Math.Max(Px(38), textHeight);
        }

        private static void Round(Graphics g, Rectangle rect, int radius, Color fill, Color edge, float width) {
            int d = radius * 2;
            using (var path = new System.Drawing.Drawing2D.GraphicsPath()) {
                path.AddArc(rect.Left, rect.Top, d, d, 180, 90);
                path.AddArc(rect.Right - d, rect.Top, d, d, 270, 90);
                path.AddArc(rect.Right - d, rect.Bottom - d, d, d, 0, 90);
                path.AddArc(rect.Left, rect.Bottom - d, d, d, 90, 90);
                path.CloseFigure();
                using (var brush = new SolidBrush(fill)) g.FillPath(brush, path);
                using (var pen = new Pen(edge, width)) g.DrawPath(pen, path);
            }
        }

        protected override void OnPaint(PaintEventArgs e) {
            var gallery = Gallery;
            Graphics g = e.Graphics;
            g.Clear(gallery.BackColor);
            if (Width < Px(120) || Height < Px(36)) return;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            int x = Px(12);
            Rectangle r = Rectangle.Inflate(ClientRectangle, -Px(2), -Px(2));
            Color ink = gallery.ForeColor, muted = gallery.Muted;
            Round(g, r, Px(12), gallery.Card, Checked || hover ? gallery.Edge : gallery.Outline,
                  ScaleFactor * (Checked ? 2.6f : hover ? 1.6f : 1f));
            int y = Height / 2;
            using (var bold = new Font(Font.FontFamily, 14.6f * ScaleFactor, FontStyle.Bold, GraphicsUnit.Pixel)) {
                if (swatches == null) {
                    using (var pen = new Pen(ink, ScaleFactor*1.5f)) {
                        g.DrawRectangle(pen, Px(18), y-Px(9), Px(17), Px(12));
                        g.DrawLine(pen, Px(26), y+Px(3), Px(26), y+Px(7));
                        g.DrawLine(pen, Px(21), y+Px(7), Px(31), y+Px(7));
                    }
                    bool stack = Width < Px(480);
                    TextRenderer.DrawText(g, Text, bold, new Rectangle(Px(47), stack ? Px(7) : 0,
                        Px(122), stack ? Px(22) : Height), ink, Line);
                    int left = Px(stack ? 47 : 170);
                    TextRenderer.DrawText(g, description, Font, new Rectangle(left, stack ? Px(30) : 0,
                        Width-left-Px(42), stack ? Px(44) : Height), muted, stack ? Wrap : Line);
                } else {
                    int w = Width-2*x, h = PreviewHeight(Width);
                    if (!SystemInformation.HighContrast) {
                        DrawPreview(g, new Rectangle(x, x, w, h));
                        for (int i=0; i<5; i++) {
                            int a = (w+Px(3))*i/5, b = (w+Px(3))*(i+1)/5;
                            Round(g, new Rectangle(x+a, x+h+Px(10), b-a-Px(3), Px(14)), Px(3), swatches[i],
                                NativeTheme.Tint(gallery.Card, ink, 45), ScaleFactor*.8f);
                        }
                    }
                    y = x+h+Px(44);
                    int badge = Px(kind == "Light" ? 39 : 37);
                    int measured = TextRenderer.MeasureText(g, Text, bold, new Size(Int32.MaxValue, Int32.MaxValue),
                        TextFormatFlags.SingleLine | TextFormatFlags.NoPadding).Width;
                    int title = Math.Min(Width-x-badge-Px(53), measured + Px(2));
                    TextRenderer.DrawText(g, Text, bold, new Rectangle(x,y-Px(12),title,Px(24)), ink, Line);
                    Rectangle tag = new Rectangle(x+title+Px(8), y-Px(10), badge, Px(20));
                    Round(g, tag, Px(4), gallery.BackColor, gallery.Outline, ScaleFactor);
                    using (var small = new Font(Font.FontFamily, 12*ScaleFactor, GraphicsUnit.Pixel))
                        TextRenderer.DrawText(g, kind, small, tag, NativeTheme.Readable(gallery.BackColor, muted, ink, 4.5),
                            Line | TextFormatFlags.HorizontalCenter);
                    TextRenderer.DrawText(g, description, Font,
                        new Rectangle(x,y+Px(14),w,Height-y-Px(18)), muted, Wrap);
                }
            }
            int cx = Width-Px(24), radius = Px(10);
            var circle = new Rectangle(cx-radius,y-radius,2*radius,2*radius);
            using (var pen = new Pen(Checked ? gallery.Edge : muted, ScaleFactor*1.25f))
                g.DrawEllipse(pen, circle);
            if (Checked) {
                using (var brush = new SolidBrush(gallery.Edge)) g.FillEllipse(brush, circle);
                using (var pen = new Pen(gallery.Card, ScaleFactor*2)) {
                    g.DrawLines(pen, new [] { new Point(cx-Px(6), y), new Point(cx-Px(2),y+Px(4)), new Point(cx+Px(6),y-Px(5)) });
                }
            }
            if (Focused && ShowFocusCues)
                ControlPaint.DrawFocusRectangle(g, Rectangle.Inflate(r,-Px(5),-Px(5)), ink, gallery.Card);
        }

        // A small, static Monitoring page. No host, application or log is read from the profile.
        private void DrawPreview(Graphics g, Rectangle frame) {
            float unit = frame.Height / 116f;
            Func<int,int> u = n => (int)Math.Round(n*unit);
            int x = frame.X, y = frame.Y, w = frame.Width, mid = x+w/2;
            Color surface = (Color)roles["surface"], ink = (Color)roles["primaryText"];
            Color action = (Color)roles["primaryAction"], onAction = (Color)roles["onPrimaryAction"];
            Color field = (Color)roles["inputBackground"], input = (Color)roles["inputText"];
            Color edge = (Color)roles["controlBorder"];
            Color accent = NativeTheme.Readable(surface, action, ink, 4.5);
            Round(g, frame, u(6), surface, edge, unit);
            using (var strong = new Font(Font.FontFamily, 11.5f*unit, FontStyle.Bold, GraphicsUnit.Pixel))
            using (var label = new Font(Font.FontFamily, 10*unit, FontStyle.Bold, GraphicsUnit.Pixel))
            using (var small = new Font(Font.FontFamily, 10*unit, GraphicsUnit.Pixel))
            using (var pen = new Pen(accent, 1.2f*unit)) {
                // Network tree and title.
                g.DrawRectangle(pen,x+u(12),y+u(6),u(5),u(4));
                g.DrawLine(pen,x+u(14),y+u(10),x+u(14),y+u(13));
                g.DrawLine(pen,x+u(10),y+u(13),x+u(19),y+u(13));
                g.DrawRectangle(pen,x+u(8),y+u(14),u(5),u(4));
                g.DrawRectangle(pen,x+u(16),y+u(14),u(5),u(4));
                TextRenderer.DrawText(g,"JAM Network Watchdog",strong,new Rectangle(x+u(26),y+u(2),w-u(78),u(19)),ink,Line);
                for (int i=0; i<5; i++)
                    using (var b = new SolidBrush(swatches[i]))
                        g.FillEllipse(b, frame.Right-u(44-i*7),y+u(9),u(6),u(6));

                string[] tabs = { "Monitoring", "Failure", "Recovery", "History" };
                var center = Line | TextFormatFlags.HorizontalCenter;
                int tabWidth = (w-u(16))/tabs.Length;
                for (int i=0; i<tabs.Length; i++) {
                    Rectangle tab = new Rectangle(x+u(8)+i*tabWidth,y+u(23),tabWidth,u(18));
                    Round(g,tab,u(3),i==0 ? action : surface,accent,unit);
                    TextRenderer.DrawText(g,tabs[i],label,tab,i==0 ? onAction : accent,center);
                }
                int left = x+u(8), right = mid+u(7), col = w/2-u(15);
                TextRenderer.DrawText(g,"Hosts",strong,new Rectangle(left,y+u(43),col,u(17)),accent,Line);
                TextRenderer.DrawText(g,"Failure rule",strong,new Rectangle(right,y+u(43),col,u(17)),accent,Line);
                Round(g,new Rectangle(left,y+u(61),col,u(27)),u(3),field,edge,unit);
                TextRenderer.DrawText(g,"router.example",small,new Rectangle(left+u(5),y+u(62),col-u(8),u(12)),input,Line);
                TextRenderer.DrawText(g,"printer.example",small,new Rectangle(left+u(5),y+u(74),col-u(8),u(12)),input,Line);
                Rectangle test = new Rectangle(left,y+u(92),u(62),u(17));
                Round(g,test,u(3),surface,accent,unit);
                TextRenderer.DrawText(g,"Test hosts",label,test,accent,center);
                TextRenderer.DrawText(g,"2 replies",small,new Rectangle(test.Right+u(6),test.Y,col-u(68),test.Height),ink,Line);
                Round(g,new Rectangle(right,y+u(61),col,u(20)),u(3),field,edge,unit);
                TextRenderer.DrawText(g,"Any monitored host",small,new Rectangle(right+u(5),y+u(61),col-u(21),u(20)),input,Line);
                pen.Color = input;
                int arrow = right+col-u(9);
                g.DrawLines(pen,new []{new Point(arrow-u(3),y+u(69)),new Point(arrow,y+u(72)),new Point(arrow+u(3),y+u(69))});
                TextRenderer.DrawText(g,"Misses per host",small,new Rectangle(right,y+u(89),col-u(36),u(20)),ink,Line);
                Rectangle value = new Rectangle(right+col-u(32),y+u(89),u(32),u(20));
                Round(g,value,u(3),field,edge,unit);
                TextRenderer.DrawText(g,"5",label,value,input,center);
            }
        }
    }

    // The stock flat button paints disabled text black even on a dark surface.
    // Keep native keyboard, click and automation behavior, including contrast mode.
    public class Button : System.Windows.Forms.Button {
        public Color DisabledInk { get; set; }
        public Color FocusInk { get; set; }
        public Color HoverInk { get; set; }
        public Color PressedInk { get; set; }
        public bool ShowSun { get; set; }

        private static void DrawMode(Graphics g, Rectangle area, Color ink, bool sun)
        {
            var state = g.Save();
            try
            {
                float size = Math.Min(area.Height, area.Width) * 0.56F;
                g.TranslateTransform((area.Width - size) / 2, (area.Height - size) / 2);
                g.ScaleTransform(size / 24, size / 24);
                g.SmoothingMode = SmoothingMode.AntiAlias;
                using (var pen = new Pen(ink, 2) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round })
                {
                    if (sun)
                    {
                        g.DrawEllipse(pen, 8, 8, 8, 8);
                        g.TranslateTransform(12, 12);
                        for (int i = 0; i < 4; i++)
                        {
                            g.DrawLine(pen, 0, -8, 0, -10);
                            g.DrawLine(pen, -6, -6, -7.07F, -7.07F);
                            g.RotateTransform(90);
                        }
                    }
                    else
                    {
                        // Two circular arcs join (21,12.8) and (11.2,3) in the 24-unit icon.
                        using (var crescent = new GraphicsPath())
                        {
                            crescent.AddArc(3.04F, 2.96F, 18, 18, 5.36F, 259.28F);
                            crescent.AddArc(9.8F, 0.2F, 14, 14, -143.13F, -163.74F);
                            crescent.CloseFigure();
                            g.DrawPath(pen, crescent);
                        }
                    }
                }
            }
            finally { g.Restore(state); }
        }

        private static void DrawPalette(Graphics g, Rectangle area, Color ink) {
            var state = g.Save();
            try {
                float size = Math.Min(area.Height, area.Width) * 0.56f;
                g.TranslateTransform((area.Width - size) / 2, (area.Height - size) / 2);
                g.ScaleTransform(size / 24, size / 24);
                g.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;
                using (var path = new System.Drawing.Drawing2D.GraphicsPath())
                using (var pen = new Pen(ink, 1.8f))
                using (var brush = new SolidBrush(ink)) {
                    path.AddBezier(12, 2, 6, 2, 2, 6, 2, 12);
                    path.AddBezier(2, 12, 2, 18, 7, 22, 12, 22);
                    path.AddBezier(12, 22, 15, 22, 15, 20, 14, 18);
                    path.AddBezier(14, 18, 13, 16, 14, 15, 16, 15);
                    path.AddLine(16, 15, 18, 15);
                    path.AddBezier(18, 15, 21, 15, 22, 13, 22, 11);
                    path.AddBezier(22, 11, 22, 6, 17, 2, 12, 2);
                    path.CloseFigure();
                    g.DrawPath(pen, path);
                    foreach (var center in new[] { new PointF(6.5f, 12), new PointF(9, 7.5f),
                                                  new PointF(14, 6.8f), new PointF(18, 10) })
                        g.FillEllipse(brush, center.X - 1.6f, center.Y - 1.6f, 3.2f, 3.2f);
                }
            } finally { g.Restore(state); }
        }

        protected override void OnPaint(PaintEventArgs e) {
            if (FlatStyle == FlatStyle.System) { base.OnPaint(e); return; }
            var area = ClientRectangle;
            bool hot = Enabled && area.Contains(PointToClient(Cursor.Position));
            var surface = hot ? (Capture ? FlatAppearance.MouseDownBackColor : FlatAppearance.MouseOverBackColor) : BackColor;
            e.Graphics.Clear(surface);
            ControlPaint.DrawBorder(e.Graphics, area, FlatAppearance.BorderColor, ButtonBorderStyle.Solid);
            Color stateInk = Capture ? PressedInk : HoverInk;
            Color ink = !Enabled ? DisabledInk : hot && !stateInk.IsEmpty ? stateInk : ForeColor;
            if (Name == "ThemePickerButton") DrawPalette(e.Graphics, area, ink);
            else if (Name == "ModeButton") DrawMode(e.Graphics, area, ink, ShowSun);
            else TextRenderer.DrawText(e.Graphics, Text, Font, area, ink,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            if (Focused && ShowFocusCues)
                ControlPaint.DrawBorder(e.Graphics, Rectangle.Inflate(area, -3, -3), hot ? ink : FocusInk, ButtonBorderStyle.Solid);
        }
    }

    // The Framework disabled-label renderer embosses text against a light face.
    public class Label : System.Windows.Forms.Label {
        public Color DisabledInk { get; set; }
        public Color DetailInk { get; set; }

        private void DrawMark(Graphics g) {
            float size = Name == "Complete" ? Height * .7f : Math.Min(Height, Width);
            var state = g.Save();
            g.TranslateTransform(0, (Height - size) / 2);
            g.ScaleTransform(size / 24, size / 24);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var pen = new Pen(DetailInk, 1.7f)) {
                if (Name == "NetworkMark") {
                    g.DrawRectangle(pen, 9, 2, 6, 5);
                    g.DrawLine(pen, 12, 7, 12, 12);
                    g.DrawLine(pen, 4, 12, 20, 12);
                    foreach (int x in new[] {4, 12, 20}) {
                        g.DrawLine(pen, x, 12, x, 17);
                        g.DrawRectangle(pen, x - 2.5f, 17, 5, 4);
                    }
                } else {
                    g.DrawEllipse(pen, 2, 2, 20, 20);
                    if (Name == "InfoMark") {
                        g.DrawLine(pen, 12, 7, 12, 9);
                        g.DrawLine(pen, 12, 11, 12, 17);
                    } else {
                        g.DrawLines(pen, new[] {new Point(6, 12), new Point(10, 16), new Point(18, 8)});
                    }
                }
            }
            g.Restore(state);
        }

        protected override void OnPaint(PaintEventArgs e) {
            if (Name == "Section") {
                var flags = TextFormatFlags.VerticalCenter | TextFormatFlags.NoPadding | TextFormatFlags.SingleLine;
                TextRenderer.DrawText(e.Graphics, Text, Font, ClientRectangle, ForeColor, flags);
                int end = TextRenderer.MeasureText(e.Graphics, Text, Font, ClientSize, flags).Width;
                using (var pen = new Pen(ForeColor))
                    e.Graphics.DrawLine(pen, end + Height / 3, Height / 2, Width, Height / 2);
                return;
            }
            if (Name == "InfoMark" || Name == "NetworkMark" || Name == "Complete") {
                DrawMark(e.Graphics);
                if (Name == "Complete")
                    TextRenderer.DrawText(e.Graphics, Text, Font, new Rectangle(Height, 0, Width - Height, Height),
                        ForeColor, TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
                return;
            }
            if (Enabled || DisabledInk.IsEmpty) {
                base.OnPaint(e);
                return;
            }
            TextRenderer.DrawText(e.Graphics, Text, Font, ClientRectangle, DisabledInk,
                TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
        }
    }

    // Retain native tab navigation, hit testing and accessibility. The framework
    // otherwise paints the unused portion of the tab strip with a light brush.
    public class Tabs : TabControl {
        [DllImport("user32.dll")]
        private static extern IntPtr SendMessage(IntPtr window, int message, IntPtr wParam, IntPtr lParam);
        [DllImport("gdi32.dll")]
        private static extern bool DeleteObject(IntPtr obj);
        private IntPtr headerFont;
        public Color Surface { get; set; }
        public Color Ink { get; set; }
        public Color Accent { get; set; }
        public Color SelectedInk { get; set; }
        public Color Edge { get; set; }
        public Tabs() {
            SizeMode = TabSizeMode.Fixed;
            // The native strip is left-aligned. Let WinForms deliver unmodified
            // client points and select from the same bounds we paint.
            SetStyle(ControlStyles.UserMouse | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);
        }
        // UserPaint suppresses the framework's normal WM_SETFONT path. The native
        // control still needs this font to size the tab hit targets and page area.
        private void SizeHeaders() {
            IntPtr next = Font.ToHfont();
            SendMessage(Handle, 0x0030, next, new IntPtr(1));
            if (headerFont != IntPtr.Zero) DeleteObject(headerFont);
            headerFont = next;
            if (SelectedTab != null) SelectedTab.Bounds = DisplayRectangle;
            Invalidate();
        }
        protected override void OnHandleCreated(EventArgs e) {
            base.OnHandleCreated(e);
            SizeHeaders();
        }
        protected override void OnFontChanged(EventArgs e) {
            base.OnFontChanged(e);
            if (IsHandleCreated) SizeHeaders();
        }
        protected override void Dispose(bool disposing) {
            base.Dispose(disposing);
            if (headerFont != IntPtr.Zero) {
                DeleteObject(headerFont);
                headerFont = IntPtr.Zero;
            }
        }
        private int HeaderAt(Point point) {
            for (int i = 0; i < TabCount; i++)
                if (GetTabRect(i).Contains(point)) return i;
            return -1;
        }
        protected override void OnMouseDown(MouseEventArgs e) {
            if (e.Button == MouseButtons.Left) {
                int index = HeaderAt(e.Location);
                if (index >= 0 && Focus()) SelectedIndex = index;
            }
            base.OnMouseDown(e);
        }

        // Report the centered bounds and hit targets to accessibility clients.
        private int Offset {
            get { return Math.Max(0, (ClientSize.Width - ItemSize.Width * TabCount) / 2 - 2); }
        }
        protected override void WndProc(ref Message m) {
            const int WindowHitTest = 0x84, Client = 1, GetItemRect = 0x130A, HitTest = 0x130D;
            // The native strip treats the space beyond its left-aligned items as
            // transparent. Claim the painted headers before Windows routes input.
            if (m.Msg == WindowHitTest) {
                var screen = new Point(unchecked((int)m.LParam.ToInt64()));
                if (HeaderAt(PointToClient(screen)) >= 0) {
                    m.Result = new IntPtr(Client);
                    return;
                }
            }
            if (m.Msg == HitTest && m.LParam != IntPtr.Zero) {
                var point = new Point(Marshal.ReadInt32(m.LParam), Marshal.ReadInt32(m.LParam, 4));
                int index = HeaderAt(point);
                const int Nowhere = 1, OnItemLabel = 4;
                Marshal.WriteInt32(m.LParam, 8, index < 0 ? Nowhere : OnItemLabel);
                m.Result = new IntPtr(index);
                return;
            }
            base.WndProc(ref m);
            if (m.Msg == GetItemRect && m.Result != IntPtr.Zero && m.LParam != IntPtr.Zero) {
                Marshal.WriteInt32(m.LParam, Marshal.ReadInt32(m.LParam) + Offset);
                Marshal.WriteInt32(m.LParam, 8, Marshal.ReadInt32(m.LParam, 8) + Offset);
            }
        }
        protected override void OnPaint(PaintEventArgs e) {
            e.Graphics.Clear(Surface);
            using (var fill = new SolidBrush(Accent))
            using (var bold = new Font(Font, FontStyle.Bold))
            using (var edge = new Pen(Edge)) {
                for (int i = 0; i < TabCount; i++) {
                    Rectangle r = GetTabRect(i);
                    bool selected = i == SelectedIndex;
                    if (selected) e.Graphics.FillRectangle(fill, r);
                    e.Graphics.DrawRectangle(edge, r.Left, r.Top, r.Width - (i == TabCount - 1 ? 1 : 0), r.Height - 1);
                    TextRenderer.DrawText(e.Graphics, TabPages[i].Text, selected ? bold : Font, r, selected ? SelectedInk : Ink,
                        TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
                    if (selected && Focused && ShowFocusCues)
                        ControlPaint.DrawBorder(e.Graphics, Rectangle.Inflate(r, -3, -3), SelectedInk, ButtonBorderStyle.Dotted);
                }
            }
        }
        protected override void OnSelectedIndexChanged(EventArgs e) {
            base.OnSelectedIndexChanged(e);
            Invalidate();
        }
    }
}
