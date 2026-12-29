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

        [DllImport("user32.dll")]
        private static extern bool ShowScrollBar(IntPtr window, int bar, bool visible);

        // Setting a dark native theme after a DPI change can resurrect a stale
        // horizontal bar even when WinForms reports no horizontal overflow.
        public static void FitWidth(Panel panel) {
            if (panel.IsHandleCreated && panel.DisplayRectangle.Width <= panel.ClientSize.Width)
                ShowScrollBar(panel.Handle, 0, false);
        }

        public static void Child(Control control, bool dark) {
            string theme = dark ? (control is ComboBox ? "DarkMode_CFD" : "DarkMode_Explorer") : null;
            SetWindowTheme(control.Handle, theme, null);
            if (control is ThemeList || control.Name == "MyThemes") FitWidth((Panel)control);
        }

        public static void Caption(Form form, Color border, Color background, Color ink) {
            int attribute = 34;
            foreach (Color color in new[] { border, background, ink }) {
                int value = color.IsEmpty ? -1 : ColorTranslator.ToWin32(color);
                DwmSetWindowAttribute(form.Handle, attribute++, ref value, sizeof(int));
            }
        }

        // Only the live UI receives contrast corrections. The JSON and miniature
        // keep the author's colors, including deliberately monochrome samples.
        public static Color Ink(Color fill, Color ink, Color[] swatches, double minimum) {
            if (Contrast(fill, ink) >= minimum) return ink;
            Color best = swatches.OrderByDescending(c => Contrast(fill, c)).First();
            if (Contrast(fill, best) >= minimum) return best;
            return Contrast(fill, Color.Black) > Contrast(fill, Color.White) ? Color.Black : Color.White;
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

    // An input-transparent child keeps the owner's native controls, bounds,
    // keyboard focus and tab order intact. No desktop pixels or files are used.
    internal sealed class WindowLayer : Control {
        [DllImport("user32.dll")]
        private static extern bool SetLayeredWindowAttributes(IntPtr window, uint key, byte alpha, uint flags);
        [DllImport("user32.dll")]
        private static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);

        [DllImport("user32.dll")]
        private static extern bool SystemParametersInfo(uint action, uint value, out int enabled, uint flags);
        public static bool CanAnimate {
            get {
                int enabled;
                return !SystemInformation.HighContrast && SystemParametersInfo(0x1042, 0, out enabled, 0) && enabled != 0;
            }
        }

        private readonly Timer timer = new Timer { Interval = 16 };
        private Bitmap previous;
        private int start;
        protected override CreateParams CreateParams {
            get {
                var p = base.CreateParams;
                p.ExStyle |= 0x80000 | 0x20 | 0x8000000; // Layered, transparent, no activation
                return p;
            }
        }

        private WindowLayer() {
            TabStop = false;
            SetStyle(ControlStyles.Selectable, false);
            Enabled = false;
            Visible = false;
        }

        private bool ShowOver(Form owner, double opacity) {
            Bounds = owner.ClientRectangle;
            owner.Controls.Add(this);
            BringToFront();
            if (!SetLayeredWindowAttributes(Handle, 0, (byte)Math.Round(opacity*255), 2)) return false;
            Visible = true;
            Refresh();
            return true;
        }

        public static WindowLayer Dim(Form owner, Color color, double opacity) {
            var layer = new WindowLayer { BackColor = color };
            if (layer.ShowOver(owner, opacity)) return layer;
            layer.Dispose();
            return null;
        }

        // Cache only the preceding client frame, in memory until the 200 ms
        // transition ends. A failed snapshot simply skips the transition.
        public static WindowLayer CaptureFrame(Form owner) {
            if (!owner.Visible || owner.ClientSize.Width < 1 || owner.ClientSize.Height < 1) return null;
            var layer = new WindowLayer();
            try {
                layer.previous = new Bitmap(owner.ClientSize.Width, owner.ClientSize.Height,
                    System.Drawing.Imaging.PixelFormat.Format32bppRgb);
                bool ok;
                using (var g = Graphics.FromImage(layer.previous)) {
                    IntPtr dc = g.GetHdc();
                    try { ok = PrintWindow(owner.Handle, dc, 3); }
                    finally { g.ReleaseHdc(dc); }
                }
                if (ok && layer.ShowOver(owner, 1)) return layer;
            } catch (ExternalException) {
            } catch (OutOfMemoryException) { }
            layer.Dispose();
            return null;
        }

        public void Fade() {
            start = Environment.TickCount;
            timer.Tick += delegate {
                double remaining = 1 - unchecked(Environment.TickCount-start) / 200.0;
                if (remaining <= 0 || !CanAnimate)
                    Dispose();
                else SetLayeredWindowAttributes(Handle, 0, (byte)(255*remaining*remaining), 2);
            };
            timer.Start();
        }

        protected override void OnPaint(PaintEventArgs e) {
            if (previous == null) e.Graphics.Clear(BackColor);
            else e.Graphics.DrawImageUnscaled(previous, 0, 0);
        }

        protected override void Dispose(bool disposing) {
            if (disposing) {
                timer.Dispose();
                if (previous != null) previous.Dispose();
                previous = null;
            }
            base.Dispose(disposing);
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
        private WindowLayer scrim, fade;
        private string appliedMode;
        private bool wasContrast;
        public bool IsDimmed { get { return scrim != null && !scrim.IsDisposed; } }

        public void BeginAppearance(Form window, string key, bool contrast) {
            if (fade != null) fade.Dispose();
            fade = appliedMode != null && key != appliedMode && !contrast && !wasContrast &&
                WindowLayer.CanAnimate ?
                WindowLayer.CaptureFrame(window) : null;
            appliedMode = key;
            wasContrast = contrast;
        }

        public void EndAppearance(Form window, Color color, double opacity) {
            if (scrim != null) scrim.Dispose();
            scrim = window.Owner != null && opacity > 0 ? WindowLayer.Dim(window.Owner, color, opacity) : null;
            if (fade != null) fade.Fade();
        }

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
            var manager = form as ThemeManager;
            bool empty = picker != null && picker.Controls["ThemeList"].Controls.Count == 1;
            if (!rescale && work == lastWork && compact == empty) return;
            compact = empty;
            lastWork = work;
            form.AutoScrollPosition = Point.Empty;
            form.AutoScrollMinSize = Size.Empty;
            form.AutoScroll = false;
            var logical = compact ? new Size(640, 270) : size;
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
                } else if (manager != null) {
                    manager.MinimumSize = Size.Empty;
                    manager.ClientSize = new Size(Math.Min(desired.Width, maxWidth), Math.Min(desired.Height, maxHeight));
                    manager.MinimumSize = new Size(Math.Min(manager.Width, (int)(340*scale) + work.Width - maxWidth),
                        Math.Min(manager.Height, (int)(445*scale) + work.Height - maxHeight));
                    manager.Arrange();
                } else if (picker != null) {
                    if (compact && maxWidth < 640*scale) desired.Height = (int)(300*scale);
                    picker.MinimumSize = Size.Empty;
                    picker.ClientSize = new Size(Math.Min(desired.Width, maxWidth), Math.Min(desired.Height, maxHeight));
                    picker.MinimumSize = new Size(Math.Min(picker.Width, (int)(320*scale) + work.Width - maxWidth),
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
            if (scrim != null) scrim.Dispose();
            if (fade != null) fade.Dispose();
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
            if (Controls["GalleryWarning"].Text.Length > 0) {
                int lines = px(narrow ? 55 : 36);
                Controls["GalleryWarning"].SetBounds(x, top, w-2*x, lines);
                top += lines;
            } else Controls["GalleryWarning"].Height = 0;
            list.SetBounds(x, top, w - x - px(8), Math.Max(1, h - top - footer));
            int manageLeft = w - x - px(280);
            Controls["GalleryNotice"].SetBounds(x, h - footer, stack ? w - 2*x : manageLeft - x - px(12),
                stack ? px(36) : footer);
            Controls["ManageThemes"].SetBounds(manageLeft, h - px(48), px(180), px(36));
            Controls["DoneTheme"].SetBounds(w - x - px(90), h - px(48), px(90), px(36));
        }
    }

    public sealed class ThemeManager : Form {
        public bool Confirming { get; set; }
        public bool Exporting { get; set; }

        protected override void OnResize(EventArgs e) {
            base.OnResize(e);
            Arrange();
        }

        public void Arrange() {
            if (!Controls.ContainsKey("Dismiss")) return;
            float scale = Font.Size / (40f / 3);
            Func<int, int> px = v => (int)Math.Round(v * scale);
            int x = px(18), w = ClientSize.Width, h = ClientSize.Height;
            int rowTop = px(w < px(470) ? 166 : 146);
            Controls["GalleryHeading"].SetBounds(x,px(10),w-2*x,px(36));
            Controls["Explanation"].SetBounds(x,px(50),w-2*x,rowTop-px(102));
            Controls["AddThemes"].SetBounds(x,rowTop-px(44),px(128),px(34));
            Controls["ExportAll"].SetBounds(x+px(138),rowTop-px(44),px(124),px(34));
            Controls["Dismiss"].SetBounds(w-x-px(88),h-px(46),px(88),px(34));
            int bottom = h-px(52);
            bool pending = Confirming || Exporting;
            var status = Controls["ThemeStatus"];
            int statusHeight = pending ? px(64) : status.Text.Length == 0 ? 0 : px(58);
            int buttonTop = bottom-px(Exporting ? 80 : 40);
            Controls["ExportSeparate"].SetBounds(w-x-px(288),buttonTop+px(40),px(288),px(34));
            Controls["CancelAction"].SetBounds(w-x-px(Exporting ? 288 : 180),buttonTop,px(78),px(34));
            Controls["RemoveTheme"].SetBounds(w-x-px(94),buttonTop,px(94),px(34));
            Controls["ExportSingle"].SetBounds(w-x-px(202),buttonTop,px(96),px(34));
            Controls["ExportLinked"].SetBounds(w-x-px(98),buttonTop,px(98),px(34));
            if (pending) bottom = buttonTop;
            status.SetBounds(x,bottom-statusHeight,w-2*x,statusHeight);
            var rows = (Panel)Controls["MyThemes"];
            rows.SuspendLayout();
            try {
                int old = -rows.AutoScrollPosition.Y;
                rows.AutoScrollPosition = Point.Empty;
                rows.SetBounds(x,rowTop,w-2*x,Math.Max(1,bottom-statusHeight-rowTop-px(4)));
                int width = rows.Width-SystemInformation.VerticalScrollBarWidth-px(5);
                bool stack = width < px(380);
                int height = px(stack ? 98 : 62);
                int y = 0;
                foreach (Control row in rows.Controls) {
                    row.SetBounds(0,y,width,height);
                    int labelWidth = width-px(stack ? 22 : 208);
                    row.Controls["Title"].SetBounds(px(10),px(8),labelWidth,px(22));
                    row.Controls["Identifier"].SetBounds(px(10),px(30),labelWidth,px(22));
                    row.Controls["RequestExport"].SetBounds(width-px(190),height-px(stack ? 42 : 47),px(86),px(32));
                    row.Controls["RequestRemoval"].SetBounds(width-px(96),height-px(stack ? 42 : 47),px(86),px(32));
                    y += height + px(6);
                }
                rows.AutoScrollMinSize = new Size(0, y);
                rows.AutoScrollPosition = new Point(0,old);
            } finally { rows.ResumeLayout(true); }
            NativeTheme.FitWidth(rows);
        }
    }

    // Preview state belongs to one open picker, independent of the saved preference.
    public sealed class ThemeOption {
        public readonly string Key, Name, Description, Mode;
        public readonly Color[] Swatches;
        public readonly System.Collections.IDictionary Roles;
        public ThemeOption(string key, string name, string description, string mode, Color[] swatches,
                           System.Collections.IDictionary roles) {
            Key = key; Name = name; Description = description; Mode = mode; Swatches = swatches; Roles = roles;
        }
    }

    public sealed class ThemeList : Panel {
        public Color Edge { get; set; }
        public Color Card { get; set; }
        public Color Muted { get; set; }
        public Color Outline { get; set; }
        public int Columns { get; private set; }
        public int SelectedIndex { get; private set; }
        public event EventHandler Apply;
        private string selected, prefix = "";
        private bool dark, arranging;
        private int lastKey;
        private readonly ToolTip tips = new ToolTip();

        public ThemeList() {
            AutoScroll = true;
            TabStop = false;
            DoubleBuffered = true;
            AccessibleRole = AccessibleRole.Grouping;
        }

        protected override void Dispose(bool disposing) {
            if (disposing) tips.Dispose();
            base.Dispose(disposing);
        }

        // A management operation may replace the collection while previews are open.
        public void Populate(ThemeOption[] options, string[] partners, bool appDark, string key) {
            var overrides = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            if (dark == appDark)
                foreach (ThemeCard card in Controls)
                    if (card.Alternate != null && card.Current.Mode != (appDark ? "Dark" : "Light"))
                        overrides.Add(card.Current.Key);
            var byKey = options.ToDictionary(o => o.Key, StringComparer.OrdinalIgnoreCase);
            var shown = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            prefix = "";
            dark = appDark;
            selected = key;
            tips.RemoveAll();
            SuspendLayout();
            try {
                while (Controls.Count > 0) Controls[Controls.Count-1].Dispose();
                for (int i = 0; i < options.Length; i++) {
                    var current = options[i];
                    if (!shown.Add(current.Key)) continue;
                    ThemeOption alternate = null;
                    if (!String.IsNullOrEmpty(partners[i]) && byKey.TryGetValue(partners[i], out alternate)) {
                        shown.Add(alternate.Key);
                        if ((current.Mode == "Dark") != dark) {
                            var temp = current; current = alternate; alternate = temp;
                        }
                        if (overrides.Contains(alternate.Key)) {
                            var temp = current; current = alternate; alternate = temp;
                        }
                    }
                    var card = new ThemeCard(current, alternate, i, tips);
                    card.Click += delegate { Choose(card.TabIndex); };
                    Controls.Add(card);
                }
                SortCards();
            } finally { ResumeLayout(true); }
            Reflow();
        }

        public void FollowMode(bool appDark, string key) {
            selected = key;
            if (dark != appDark) {
                dark = appDark;
                foreach (ThemeCard card in Controls)
                    if (card.Alternate != null && (card.Current.Mode == "Dark") != dark) card.Swap();
                SortCards();
                Reflow();
            } else CheckSelection();
        }

        private void CheckSelection() {
            SelectedIndex = -1;
            foreach (ThemeCard card in Controls) {
                card.Checked = String.Equals(card.Current.Key, selected, StringComparison.OrdinalIgnoreCase);
                if (card.Checked) SelectedIndex = card.TabIndex;
            }
        }

        private void SortCards() {
            var sorted = Controls.Cast<ThemeCard>().OrderBy(c => c.LibraryIndex != 0)
                .ThenBy(c => c.Text, StringComparer.CurrentCultureIgnoreCase).ThenBy(c => c.LibraryIndex).ToArray();
            for (int i = 0; i < sorted.Length; i++) {
                sorted[i].TabIndex = i;
                if (Controls[i] != sorted[i]) Controls.SetChildIndex(sorted[i], i);
            }
            CheckSelection();
        }

        internal void Preview(ThemeCard card) {
            card.Swap();
            SortCards();
            Reflow();
            ScrollControlIntoView(card);
        }

        protected override void OnSizeChanged(EventArgs e) {
            base.OnSizeChanged(e);
            Reflow();
        }

        protected override void OnFontChanged(EventArgs e) {
            base.OnFontChanged(e);
            Reflow();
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
                AutoScrollMinSize = new Size(0, top-gap);
            } finally { ResumeLayout(true); PerformLayout(); NativeTheme.FitWidth(this); arranging = false; }
            if (IsHandleCreated) {
                var focused = Controls.Cast<Control>().FirstOrDefault(c => c.ContainsFocus);
                if (focused != null) ScrollControlIntoView(focused);
                else if (SelectedIndex >= 0) ScrollControlIntoView(Controls[SelectedIndex]);
            }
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
                case Keys.Down:
                    next = current == 0 ? 1 : (current-1)/step == (last-1)/step ? current : current+step;
                    break;
                case Keys.Enter: case Keys.Space: next = current; break;
                case Keys.PageUp: next = current-page; break;
                case Keys.PageDown: next = current+page; break;
                default: return false;
            }
            Choose(Math.Min(last, Math.Max(0, next)));
            return true;
        }

        private void Choose(int index) {
            var card = (ThemeCard)Controls[index];
            card.Focus();
            if (Apply != null) Apply(card, EventArgs.Empty);
            if (!card.IsDisposed) ScrollControlIntoView(card);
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
        public readonly int LibraryIndex;
        public ThemeOption Current { get; private set; }
        public ThemeOption Alternate { get; private set; }
        public Button Toggle { get; private set; }
        private readonly ToolTip tips;
        private Color[] swatches { get { return Current.Swatches; } }
        private string kind { get { return Current.Mode; } }
        private string description { get { return Current.Description; } }
        private Color Role(string role) { return (Color)Current.Roles[role]; }
        private bool hover;
        private ThemeList Gallery { get { return (ThemeList)Parent; } }
        private float ScaleFactor { get { return Font.Size / (40f / 3); } }
        private int Px(int v) { return (int)Math.Round(ScaleFactor*v); }
        private const TextFormatFlags Line = TextFormatFlags.SingleLine | TextFormatFlags.VerticalCenter |
            TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding | TextFormatFlags.EndEllipsis;
        private const TextFormatFlags Wrap = TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding;

        public ThemeCard(ThemeOption current, ThemeOption alternate, int index, ToolTip toolTips) {
            AutoSize = AutoCheck = false;
            TabStop = true;
            Cursor = Cursors.Hand;
            SetStyle(ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
            LibraryIndex = index;
            tips = toolTips;
            Current = current;
            Alternate = alternate;
            if (alternate != null) {
                Toggle = new Button { Name = "PreviewMode", TabStop = true, FlatStyle = FlatStyle.Flat };
                Toggle.Click += delegate { Gallery.Preview(this); };
                Controls.Add(Toggle);
            }
            Render();
        }

        internal void Swap() {
            var old = Current;
            Current = Alternate;
            Alternate = old;
            Render();
        }

        private void Render() {
            Text = Current.Name;
            AccessibleName = kind.Length == 0 ? Text : Text + ", " + kind;
            AccessibleDescription = description;
            tips.SetToolTip(this, AccessibleName + (String.IsNullOrEmpty(description) ? "" : "\n" + description));
            if (Toggle != null) {
                Toggle.Text = kind;
                Toggle.ShowSun = kind == "Light";
                Toggle.AccessibleName = "Preview " + Alternate.Name + " (" + Alternate.Mode + "). Select the card to apply it.";
                tips.SetToolTip(Toggle, Toggle.AccessibleName);
                Toggle.Invalidate();
            }
            Invalidate();
        }

        protected override void OnLayout(LayoutEventArgs e) {
            base.OnLayout(e);
            if (Toggle != null)
                Toggle.SetBounds(Width-Px(122), PreviewHeight(Width)+Px(42), Px(78), Px(28));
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
            // Commands from the nested preview button bubble through this
            // radio button. Space and Enter there must only change the sample.
            if (Toggle != null && msg.HWnd == Toggle.Handle) {
                if (keyData != Keys.Space && keyData != Keys.Enter) return base.ProcessCmdKey(ref msg, keyData);
                Toggle.PerformClick();
                return true;
            }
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

        private int PreviewHeight(int width) { return Math.Max(1,(int)Math.Round((width-Px(24)) * 116 / 288.0)); }
        internal int CardHeight(int width) {
            int textHeight = TextRenderer.MeasureText(description, Font,
                new Size(Math.Max(1,width-Px(26)), Int32.MaxValue), Wrap).Height;
            return PreviewHeight(width) + Px(86) + Math.Min(Px(38), Math.Max(Px(19), textHeight));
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
                    {
                        DrawPreview(g, new Rectangle(x, x, w, h));
                        for (int i=0; i<5; i++) {
                            int a = (w+Px(3))*i/5, b = (w+Px(3))*(i+1)/5;
                            Round(g, new Rectangle(x+a, x+h+Px(10), b-a-Px(3), Px(14)), Px(3), swatches[i],
                                NativeTheme.Tint(gallery.Card, ink, 45), ScaleFactor*.8f);
                        }
                    }
                    y = x+h+Px(44);
                    int badge = Toggle != null ? Px(78) : Px(kind == "Light" ? 39 : 37);
                    int measured = TextRenderer.MeasureText(g, Text, bold, new Size(Int32.MaxValue, Int32.MaxValue),
                        TextFormatFlags.SingleLine | TextFormatFlags.NoPadding).Width;
                    int title = Math.Min(Width-x-badge-Px(53), measured + Px(2));
                    TextRenderer.DrawText(g, Text, bold, new Rectangle(x,y-Px(12),title,Px(24)), ink, Line);
                    if (Toggle == null) {
                        Rectangle tag = new Rectangle(x+title+Px(8), y-Px(10), badge, Px(20));
                        Round(g, tag, Px(4), gallery.BackColor, gallery.Outline, ScaleFactor);
                        using (var small = new Font(Font.FontFamily, 12*ScaleFactor, GraphicsUnit.Pixel))
                            TextRenderer.DrawText(g, kind, small, tag, NativeTheme.Readable(gallery.BackColor, muted, ink, 4.5),
                                Line | TextFormatFlags.HorizontalCenter);
                    }
                    TextRenderer.DrawText(g, description, Font,
                        new Rectangle(x,y+Px(14),w,Height-y-Px(18)), muted, Wrap | TextFormatFlags.EndEllipsis);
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

        // Fixed gallery sample. Only raw palette values enter the illustration.
        private void DrawPreview(Graphics g, Rectangle frame) {
            float unit = frame.Height / 116f;
            Func<int,int> u = n => (int)Math.Round(n*unit);
            Func<int,int,int,int,Rectangle> rect = (x,y,w,h) =>
                new Rectangle(frame.X+u(x), frame.Y+u(y), u(w), u(h));
            using (var bold = new Font(Font.FontFamily, 12*unit, FontStyle.Bold, GraphicsUnit.Pixel))
            using (var small = new Font(Font.FontFamily, 10*unit, GraphicsUnit.Pixel)) {
                Round(g,frame,u(6),Role("appBackground"),Role("controlBorder"),unit);
                Round(g,rect(1,1,72,114),u(5),Role("navigationBackground"),Role("navigationBackground"),unit);
                var center = Line | TextFormatFlags.HorizontalCenter;
                Color nav = Role("navigationText");
                TextRenderer.DrawText(g,"Gallery",bold,rect(9,6,60,18),nav,Line);
                TextRenderer.DrawText(g,"Library",small,rect(10,32,58,16),nav,Line);
                Round(g,rect(5,54,63,20),u(3),Role("selectedBackground"),Role("selectedBackground"),unit);
                TextRenderer.DrawText(g,"Albums",small,rect(10,54,55,20),Role("selectedForeground"),Line);
                TextRenderer.DrawText(g,"Favorites",small,rect(10,80,58,16),nav,Line);
                TextRenderer.DrawText(g,"Edit album",bold,rect(81,5,124,18),Role("primaryText"),Line);
                Round(g,rect(219,5,60,18),u(8),Role("successBackground"),Role("successBackground"),unit);
                TextRenderer.DrawText(g,"\u2713  Synced",small,rect(219,5,60,18),Role("successForeground"),center);
                Round(g,rect(80,28,200,82),u(4),Role("surface"),Role("decorativeBorder"),unit);
                DrawLandscape(g, rect(85,33,89,72));
                TextRenderer.DrawText(g,"Album name",small,rect(181,35,94,14),Role("secondaryText"),Line);
                Round(g,rect(181,52,94,20),u(3),Role("inputBackground"),Role("inputBorder"),unit);
                TextRenderer.DrawText(g,"Weekend away",small,rect(185,52,87,20),Role("inputText"),Line);
                Round(g,rect(186,81,46,20),u(3),Role("secondaryAction"),Role("controlBorder"),unit);
                TextRenderer.DrawText(g,"Cancel",small,rect(186,81,46,20),Role("onSecondaryAction"),center);
                Round(g,rect(236,81,39,20),u(3),Role("primaryAction"),Role("primaryAction"),unit);
                TextRenderer.DrawText(g,"Save",small,rect(236,81,39,20),Role("onPrimaryAction"),center);
            }
        }

        private void DrawLandscape(Graphics g, Rectangle frame) {
            var state = g.Save();
            g.SetClip(frame);
            g.TranslateTransform(frame.Left, frame.Top);
            g.ScaleTransform(frame.Width / 90f, frame.Height / 72f);
            var sky = new Rectangle(0,0,90,50);
            var lake = new Rectangle(0,49,90,24);
            using (var dusk = new LinearGradientBrush(sky,Role("alternateSurface"),swatches[3],90f))
            using (var water = new LinearGradientBrush(lake,swatches[3],swatches[4],90f))
            using (var brush = new SolidBrush(Role("graphicAccent"))) {
                g.FillRectangle(dusk, sky);
                g.FillEllipse(brush, 51,11,21,21);
                brush.Color = swatches[4];
                g.FillPolygon(brush,new[] {new Point(0,42),new Point(23,28),new Point(48,38),
                    new Point(73,22),new Point(87,32),new Point(90,29),new Point(90,51),new Point(0,51)});
                brush.Color = swatches[1];
                g.FillPolygon(brush,new[] {new Point(0,36),new Point(12,33),new Point(32,13),
                    new Point(47,32),new Point(55,29),new Point(84,51),new Point(0,51)});
                brush.Color = Role("primaryText");
                g.FillPolygon(brush,new[] {new Point(19,26),new Point(32,13),new Point(45,30),
                    new Point(36,24),new Point(32,28),new Point(30,21)});
                g.FillRectangle(water, lake);
                var random = new Random(1945);
                for (int i=0; i<80; i++) {
                    brush.Color = i < 12 ? Role("graphicAccent") : Color.FromArgb(100, swatches[0]);
                    g.FillRectangle(brush, i < 12 ? random.Next(56,63) : random.Next(90), random.Next(50,72), random.Next(1,9), 1);
                }
                brush.Color = swatches[1];
                for (int i=0; i<28; i++) {
                    int x = i%2 == 0 ? i : 90-i, y = 68 + i/4;
                    g.FillPolygon(brush,new[] {new Point(x-5,y),new Point(x,y-random.Next(9,22)),new Point(x+5,y)});
                }
            }
            g.Restore(state);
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
            else if (Name == "PreviewMode") {
                DrawMode(e.Graphics, new Rectangle(0, 0, Height, Height), ink, ShowSun);
                TextRenderer.DrawText(e.Graphics, Text, Font, new Rectangle(Height,0,Width-Height,Height), ink,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine);
            }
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
            if (Name == "Title" || Name == "Identifier") {
                using (var font = Name == "Title" ? new Font(Font, FontStyle.Bold) :
                    new Font(Font.FontFamily, Font.Size*.9f, GraphicsUnit.Pixel))
                    TextRenderer.DrawText(e.Graphics, Text, font, ClientRectangle, Enabled ? ForeColor : DisabledInk,
                        TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding | TextFormatFlags.SingleLine |
                        TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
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
