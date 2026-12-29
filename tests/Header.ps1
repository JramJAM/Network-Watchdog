# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
param([string]$PortableFolder)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$editor = if ($PortableFolder) { Join-Path $PortableFolder 'app\watchdog-settings.ps1' }
    else { Join-Path $root 'src\watchdog-settings.ps1' }
$expectedText = [IO.File]::ReadAllText((Join-Path $root 'LICENSE'))
Add-Type -AssemblyName System.Windows.Forms
# Only the test thread's keyboard state changes. Dispatch directly to its own window.
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;
public static class HeaderProbe {
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern bool GetKeyboardState(byte[] state);
    [DllImport("user32.dll")] static extern bool SetKeyboardState(byte[] state);
    public static void Mouse(Form form, int msg, Point point, Keys modifier, Keys extra) {
        var saved = new byte[256];
        var state = new byte[256];
        if (!GetKeyboardState(saved)) throw new InvalidOperationException();
        state[(int)modifier] = state[(int)extra] = 128;
        if (msg == 0x201 || msg == 0x200) state[1] = 128;
        if (msg == 0x204) state[2] = 128;
        int flags = (state[1] >> 7) | (state[2] >> 6) | (state[16] >> 5) | (state[17] >> 4);
        var m = Message.Create(form.Handle, msg, (IntPtr)flags, (IntPtr)((point.Y << 16) | point.X));
        if (!SetKeyboardState(state)) throw new InvalidOperationException();
        try { form.WindowTarget.OnMessage(ref m); }
        finally { SetKeyboardState(saved); }
    }
}
"@
[void][HeaderProbe]::SetThreadDpiAwarenessContext([IntPtr]::new(-4))
$probe = [Windows.Forms.Timer]@{ Interval = 150 }
$trial = @{ Step = 0; Error = $null; Waits = 0 }
function Send-Mouse($msg,$point,$key='ShiftKey',$extra='None') {
    [HeaderProbe]::Mouse($form,$msg,$point,$key,$extra)
}
function Test-Header {
    foreach ($factor in 1,1.25,1.5,2,1) {
        $form.Tag.Fit($form,$form.Font.Name,$factor,$title)
        $form.AutoScrollPosition = [Drawing.Point]::Empty
        $area = $headerClick.Bounds
        $scale = [WatchdogAppearance.NativeTheme]::GetDpiForWindow($form.Handle) / 96
        if ($area.Width -ne [Math]::Round(8 * $scale) -or $area.Height -ne $area.Width -or
            $area.Location -ne [Drawing.Point]::Empty) { throw 'Unexpected header bounds.' }
    }
    $script:inside = [Drawing.Point]::new($area.Left + 1,$area.Top + 1)
    $outside = [Drawing.Point]::new($area.Right,$inside.Y)
    if ($form.GetChildAtPoint($inside)) { throw 'A control covers the header.' }
    Send-Mouse 0x201 $inside None
    Send-Mouse 0x202 $inside None
    Send-Mouse 0x204 $inside
    Send-Mouse 0x205 $inside
    foreach ($extra in 'ControlKey','Menu','LWin') {
        Send-Mouse 0x201 $inside ShiftKey $extra
        Send-Mouse 0x202 $inside
    }
    Send-Mouse 0x201 $outside
    Send-Mouse 0x202 $inside
    foreach ($case in 'Outside','Return','Drag','KeyUp','KeyDown','Capture','Deactivate','NoShift') {
        Send-Mouse 0x201 $inside
        if (!$form.Capture) { throw 'Missing form capture.' }
        switch ($case) {
            'Return' { Send-Mouse 0x200 $outside; Send-Mouse 0x200 $inside }
            'Drag' { Send-Mouse 0x200 ([Drawing.Point]::new($area.Right-1,$inside.Y)) }
            'KeyUp' { $m = [Windows.Forms.Message]::Create($tabs.Handle,0x101,[IntPtr]16,[IntPtr]::Zero); [void][Windows.Forms.Application]::FilterMessage([ref]$m) }
            'KeyDown' { $m = [Windows.Forms.Message]::Create($tabs.Handle,0x100,[IntPtr]17,[IntPtr]::Zero); [void][Windows.Forms.Application]::FilterMessage([ref]$m) }
            'Capture' { $form.Capture = $false; $form.Capture = $true }
            'Deactivate' { $m = [Windows.Forms.Message]::Create($form.Handle,6,[IntPtr]::Zero,[IntPtr]::Zero); $form.WindowTarget.OnMessage([ref]$m); $form.Activate() }
        }
        if ($case -eq 'Outside') { Send-Mouse 0x202 $outside }
        elseif ($case -eq 'NoShift') { Send-Mouse 0x202 $inside None }
        else { Send-Mouse 0x202 $inside }
    }
}

$probe.Add_Tick({
    try {
        $popups = @($form.OwnedForms)
        # The license gesture requires focus and opens a dialog via BeginInvoke.
        # Give the window manager time to restore focus after the previous modal
        # closes and to process the queued callback on slower package launches.
        if ((!$popups.Count -and !$form.ContainsFocus) -or
            ($trial.Step -gt 0 -and !($trial.Step % 2) -and !$popups.Count)) {
            if (++$trial.Waits -gt 40) { throw "Timed out waiting for header focus or dialog at step $($trial.Step)." }
            if (!$form.ContainsFocus -and $form.Enabled) { $form.Activate() }
            return
        }
        $trial.Waits = 0
        if ($trial.Step -eq 0) {
            Test-Header
        } elseif ($trial.Step % 2) {
            if ($popups.Count -or $form.Capture) { throw 'Unexpected dialog or capture.' }
            if ($trial.Step -eq 7) { $probe.Stop(); $form.Close(); return }
            Send-Mouse 0x201 $inside
            Send-Mouse 0x202 $inside
        } else {
            if ($popups.Count -ne 1) { throw "Expected one dialog at step $($trial.Step)." }
            $popup = $popups[0]
            $box = $popup.Controls['LicenseText']
            if (!$popup.Modal -or $popup.Owner -ne $form -or $popup.Text -cne 'JAM Network Watchdog License' -or
                [Math]::Abs($popup.Left + $popup.Right - $form.Left - $form.Right) -gt 1 -or
                [Math]::Abs($popup.Top + $popup.Bottom - $form.Top - $form.Bottom) -gt 1 -or
                $popup.FormBorderStyle -ne 'Sizable' -or !$box.ReadOnly -or !$box.WordWrap -or
                $box.ScrollBars -ne 'Vertical' -or $box.SelectionStart -or $box.GetCharIndexFromPosition([Drawing.Point]::new(2,2)) -or
                $box.Text.Replace([string][char]13,'') -cne $expectedText.Replace([string][char]13,'')) {
                throw 'Unexpected license window or text.'
            }
            $box.Select(0,7)
            if ($box.SelectedText -cne $expectedText.Substring(0,7)) { throw 'Cannot select text.' }
            $popup.Size = $popup.MinimumSize
            if (!$popup.ClientRectangle.Contains($popup.CancelButton.Bounds) -or
                $box.Bottom -gt $popup.CancelButton.Top -or $box.Height -lt 40) { throw 'Resize clipped content.' }
            switch ($trial.Step) {
                2 { $popup.CancelButton.PerformClick() }
                4 {
                    $m = [Windows.Forms.Message]::Create($box.Handle,0x100,[IntPtr]27,[IntPtr]::Zero)
                    if (!$box.PreProcessMessage([ref]$m)) { throw 'Escape was ignored.' }
                }
                6 { $popup.Close() }
            }
        }
        $trial.Step++
    } catch {
        $trial.Error = $_
        $probe.Stop()
        foreach ($child in @($form.OwnedForms)) { $child.Close() }
        $form.Close()
    }
})
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name = 'JAM-Watchdog-header-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $name
$original = $env:LOCALAPPDATA
if (Test-Path -LiteralPath $sandbox) { throw 'Test folder exists.' }
try {
    $env:LOCALAPPDATA = $sandbox
    $probe.Start()
    . $editor -SkipStartupCheck
    if ($trial.Error) { throw $trial.Error }
    if ($trial.Step -ne 7) { throw 'Unexpected exit.' }
} finally {
    $probe.Dispose()
    $env:LOCALAPPDATA = $original
    if (Test-Path -LiteralPath $sandbox) {
        $item = Get-Item -LiteralPath $sandbox -Force
        if ($item.FullName -ne [IO.Path]::Combine($temp,$name) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Unexpected test folder.'
        }
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
    }
}
'PASS: header geometry, input routing, dialog text, resizing and dismissal.'
