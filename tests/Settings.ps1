# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Launch Settings in fresh processes with isolated profiles. Never start the monitor.
param([ValidateSet('Damaged', 'Legacy')][string]$Scenario)
$ErrorActionPreference = 'Stop'
if (!$Scenario) {
    foreach ($case in 'Damaged', 'Legacy') {
        & powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File $PSCommandPath -Scenario $case
        if ($LASTEXITCODE) { throw "Settings test failed ($case)." }
    }
    return
}
# Create the probe under the same per-monitor DPI context as the editor.
# Otherwise timer callbacks can read virtualized bounds on scaled displays.
Add-Type -Name SettingsProbe -Namespace TestDpi -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern System.IntPtr SetThreadDpiAwarenessContext(System.IntPtr context);
[System.Runtime.InteropServices.DllImport("user32.dll")]
private static extern System.IntPtr SendMessage(System.IntPtr window, int message, System.IntPtr w, int[] hit);
[System.Runtime.InteropServices.DllImport("user32.dll")]
private static extern System.IntPtr SendMessage(System.IntPtr window, int message, System.IntPtr w, System.IntPtr point);
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern System.IntPtr ChildWindowFromPointEx(System.IntPtr window, long point, uint flags);
public static int WindowHit(System.IntPtr window, int x, int y) {
    var screen = new System.IntPtr((y << 16) | (x & 0xffff));
    return SendMessage(window, 0x84, System.IntPtr.Zero, screen).ToInt32();
}
public static int TabAt(System.IntPtr window, int x, int y) {
    return SendMessage(window, 0x130D, System.IntPtr.Zero, new int[] { x, y, 0 }).ToInt32();
}
"@
[void][TestDpi.SettingsProbe]::SetThreadDpiAwarenessContext([IntPtr]::new(-4))
Add-Type -AssemblyName System.Windows.Forms
$editor = Join-Path (Split-Path -Parent $PSScriptRoot) 'src\watchdog-settings.ps1'
$originalLocal = $env:LOCALAPPDATA
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$testFolderName = 'JAM-Network-Watchdog-settings-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $testFolderName
$directory = Join-Path $sandbox 'NetworkWatchdog'
$fixture = Join-Path $directory 'settings.json'
$probe = [Windows.Forms.Timer]@{ Interval = 180 }
$check = @{ Step = 'Start'; Error = $null }

function Assert-HeaderRouting([int]$x, [int]$y) {
    # Windows asks WM_NCHITTEST before a press reaches the control. A direct
    # WindowTarget call alone bypasses HTTRANSPARENT on the native tab strip.
    $screen = $tabs.PointToScreen([Drawing.Point]::new($x, $y))
    $local = $form.PointToClient($screen)
    if (!$form.ClientRectangle.Contains($local)) { return } # Scrolled out at large text sizes.
    $packed = ([long]$local.Y -shl 32) -bor $local.X
    $child = [TestDpi.SettingsProbe]::ChildWindowFromPointEx($form.Handle, $packed, 7)
    if ($child -ne $tabs.Handle) { throw 'Another control covers a tab header.' }
    $hit = [TestDpi.SettingsProbe]::WindowHit($child, $screen.X, $screen.Y)
    if ($hit -ne 1) { throw "Expected HTCLIENT at tab point ($x,$y), got $hit." }
}

function Invoke-HeaderPress([int]$x, [int]$y) {
    # Dispatch directly to this isolated control's WindowTarget. No desktop input.
    $seen = @{}
    $down = [Windows.Forms.MouseEventHandler]{ param($sender, $e) $seen.Down = $e.Location }
    $tabs.Add_MouseDown($down)
    try {
        $point = [IntPtr]::new(($y -shl 16) -bor $x)
        $msg = [Windows.Forms.Message]::Create($tabs.Handle, 0x201, [IntPtr]::new(1), $point)
        $tabs.WindowTarget.OnMessage([ref]$msg)
        $msg = [Windows.Forms.Message]::Create($tabs.Handle, 0x202, [IntPtr]::Zero, $point)
        $tabs.WindowTarget.OnMessage([ref]$msg)
    } finally { $tabs.Remove_MouseDown($down) }
    if ($seen.Down -ne [Drawing.Point]::new($x,$y)) {
        throw "Tab press at ($x,$y) reached the handler at $($seen.Down)."
    }
}

function New-TestEvent([DateTimeOffset]$time, [string]$message) {
    return $time.ToString('yyyy-MM-dd HH:mm:ss zzz', [Globalization.CultureInfo]::InvariantCulture) + '  ' + $message
}

function Test-HistoryNavigation {
    if ($eventPath -ne (Join-Path $directory 'watchdog-events.log')) { throw 'Unexpected log path.' }
    $now = [DateTimeOffset]::Now
    $expiredArchive = New-TestEvent $now.AddHours(-170) 'Expired archived event'
    $expiredCurrent = New-TestEvent $now.AddHours(-169) 'Expired current event'
    $archived = New-TestEvent $now.AddHours(-167) 'Recent archived event'
    $tabs.SelectedTab = $monitor
    foreach ($start in 0,1,2) {
        $from = $tabs.GetTabRect($start)
        $target = $tabs.GetTabRect(3)
        foreach ($x in ($target.Left + $target.Width/2),($target.Left + 2),($target.Right - 3)) {
            Invoke-HeaderPress ($from.Left + $from.Width/2) ($from.Top + $from.Height/2)
            if ($tabs.SelectedIndex -ne $start) { throw 'Could not return to the starting page.' }
            if ($start -eq 2) { [void]$recoveryApps.Focus() }
            elseif ($start -eq 1) { [void]$appList.Focus() }
            else { [void]$hostBox.Focus() }
            $sample = New-TestEvent $now.AddMinutes(-1) "Simulated event from page $start at $x"
            [IO.File]::WriteAllLines("$eventPath.1", [string[]]@($expiredArchive, $archived))
            [IO.File]::WriteAllText($eventPath, $sample)
            Invoke-HeaderPress $x ($target.Top + $target.Height/2)
            if ($tabs.SelectedTab -ne $history -or !$historyBox.Visible -or
                $historyBox.Text -cne ($archived + [Environment]::NewLine + $sample)) {
                throw "Event history did not open and reload from page $start."
            }
        }
    }
    Invoke-HeaderPress 12 $target.Top
    if ($tabs.SelectedTab -ne $history) { throw 'Empty strip space changed the selection.' }
    $refreshed = New-TestEvent $now 'Refreshed sample'
    [IO.File]::WriteAllText("$eventPath.1", $expiredArchive)
    [IO.File]::WriteAllLines($eventPath, [string[]]@($expiredCurrent, $refreshed))
    $refresh.PerformClick()
    if ($historyBox.Text -cne $refreshed) { throw 'Refresh did not show only the last seven days of events.' }
    $historyDays.Value = 8
    $refresh.PerformClick()
    if ($historyBox.Text -cne $refreshed -or ![IO.File]::Exists("$eventPath.1") -or
        [IO.File]::ReadAllLines($eventPath).Count -ne 2) { throw 'Refresh used an unsaved value or deleted events.' }
    $historyDays.Value = 7
    $tabs.SelectedTab = $monitor
}

function Test-SplitLayout {
    $first = $tabs.GetTabRect(0)
    $last = $tabs.GetTabRect(3)
    if ([Math]::Abs($first.Left - ($tabs.ClientSize.Width - $last.Right)) -gt 3 -or
        $first.Top -ne $last.Top -or $first.Left -lt 0 -or $last.Right -gt $tabs.ClientSize.Width) {
        throw 'The four settings tabs must be centered in a single row.'
    }
    foreach ($i in 3,2,1,0) {
        $r = $tabs.GetTabRect($i)
        foreach ($x in ($r.Left + $r.Width/2),($r.Left + 2),($r.Right - 3)) {
            Assert-HeaderRouting $x ($r.Top + $r.Height/2)
        }
        if ([TestDpi.SettingsProbe]::TabAt($tabs.Handle, $r.Left + $r.Width/2, $r.Top + $r.Height/2) -ne $i) {
            throw 'The native tab hit target does not match its label.'
        }
    }
    Test-HistoryNavigation
    if ($hostBox.Right -ge $requiredBox.Left -or $hostBox.Left -ne $testOutput.Left -or
        $hostBox.Right -ne $testOutput.Right -or $hostBox.Bottom -ge $testButton.Top -or
        $testButton.Bottom -ge $testOutput.Top -or $ruleBox.Bottom -ge $requiredBox.Top) {
        throw 'The host editor, test results and failure rule no longer fit the split layout.'
    }
    $previous = $requiredBox
    foreach ($field in $inputs.STARTUP_GRACE_SECONDS,$inputs.HOST_PING_DELAY,$inputs.NORMAL_INTERVAL,$inputs.MAX_FAILS) {
        if ($field.Left -ne $inputs.MAX_FAILS.Left -or $field.Right -ne $inputs.MAX_FAILS.Right -or
            $field.Left -lt $requiredBox.Left -or $field.Top -le $previous.Bottom) {
            throw 'The four timing inputs must line up below Required hosts.'
        }
        $previous = $field
    }
    # Activate each page so Windows Forms applies its current display rectangle.
    try {
        foreach ($page in $monitor,$response,$recovery,$history) {
            $tabs.SelectedTab = $page
            foreach ($control in $page.Controls) {
                if (!$page.ClientRectangle.Contains($control.Bounds)) {
                    throw "A control on $($page.Text) extends beyond the page."
                }
            }
        }
        if ($dryRun.Right -ge $appList.Left -or $lock.Right -ge $appList.Left -or $shutdown.Right -ge $appList.Left) {
            throw 'Failure actions and the app list must occupy separate columns.'
        }
    } finally { $tabs.SelectedTab = $monitor }
}

function Test-Appearance {
    $readTheme = (Get-Command Get-WindowsAppearance).ScriptBlock
    $readColor = (Get-Command Get-WindowsColor).ScriptBlock
    $simulate = @{ Contrast = $false; Scale = 1; WindowsDark = $false }
    # Scope simulations to this function. Do not change Windows settings.
    function Get-WindowsColor($role) {
        if ($role -in 'Background','Foreground') {
            if (($role -eq 'Background') -eq $simulate.WindowsDark) { return [Drawing.Color]::Black }
            return [Drawing.Color]::White
        }
        & $readColor $role
    }
    function Get-WindowsAppearance {
        $theme = & $readTheme $simulate.Contrast
        $theme.Scale = $simulate.Scale
        if (!$theme.Contrast) {
            $theme.Accent = [WatchdogAppearance.NativeTheme]::Readable($theme.Panel,$theme.Panel,$theme.Text,3)
        }
        return $theme
    }
    foreach ($dark in $false,$true) {
        $simulate.WindowsDark = $dark
        Update-WindowsAppearance
        $original = $form.BackColor
        $symbol = $modeButton.ShowSun
        $expected = if ($dark) { 'Light' } else { 'Dark' }
        if ((Get-WindowsAppearance).Dark -ne $dark -or $symbol -eq $dark -or
            $modeButton.AccessibleName -notlike 'App appearance: * (System Default)' -or
            $modeTip.GetToolTip($modeButton) -notlike "*switch to $($expected.ToLowerInvariant()) mode*Right-click*Shift-click*") {
            throw 'The initial mode or sun/moon button did not follow Windows.'
        }
        $modeButton.PerformClick()
        if ((Get-WindowsAppearance).Dark -eq $dark -or $modeButton.ShowSun -eq $symbol -or
            [IO.File]::ReadAllText($appearancePath) -ne $expected -or $form.BackColor -eq $original -or
            ($form.Controls | Where-Object Text -eq 'Follow Windows')) { throw 'Unexpected appearance after switching.' }
        foreach ($control in $apply,$hostBox,$appList,$ruleBox,$historyBox,$testButton,$recoveryApps,$recoveryCommands,$recoveryDryRun) {
            if (!$control.AccessibleName -or
                [WatchdogAppearance.NativeTheme]::Contrast($control.BackColor,$control.ForeColor) -lt 4.5) {
                throw "Control contrast or accessible name missing for $($control.AccessibleName)."
            }
        }
        if (!$tabs.AccessibleName -or [WatchdogAppearance.NativeTheme]::Contrast($tabs.Surface,$tabs.Ink) -lt 4.5 -or
            [WatchdogAppearance.NativeTheme]::Contrast($removeApp.BackColor, $removeApp.DisabledInk) -lt 4.5 -or
            [WatchdogAppearance.NativeTheme]::Contrast($tabs.Accent,$tabs.SelectedInk) -lt 4.5 -or
            $tabs.Accent -ne (Get-WindowsAppearance).Accent) { throw 'Disabled text or accent did not adapt.' }
        $modeButton.PerformClick()
        if ($form.BackColor -ne $original -or $modeButton.ShowSun -ne $symbol -or
            [IO.File]::ReadAllText($appearancePath) -ne $(if ($dark) { 'Dark' } else { 'Light' })) {
            throw 'Returning to the initial mode must keep a manual override.'
        }
        Switch-WatchdogAppearance $true
        if ([IO.File]::ReadAllText($appearancePath) -ne 'System') { throw 'Did not resume the Windows app mode.' }
    }
    Test-SplitLayout
    $bounds = $title.Bounds
    $simulate.Scale = 2
    Update-WindowsAppearance
    Test-SplitLayout
    if ($title.PreferredWidth -gt $title.Width -or [Math]::Abs($title.Width - 2 * $bounds.Width) -gt 1 -or
        $inputs.MAX_FAILS.Bottom -gt $monitor.ClientSize.Height) { throw 'Large text clipped a control.' }
    $form.AutoScrollPosition = [Drawing.Point]::new(0,9999)
    $simulate.Scale = 1
    $simulate.Contrast = $true
    Update-WindowsAppearance
    if (!$modeButton.Enabled -or $modeButton.AccessibleName -notlike "*Windows contrast theme*" -or $title.Bounds -ne $bounds -or
        $hostBox.ForeColor -ne [Drawing.SystemColors]::WindowText) { throw 'Contrast or scale update failed.' }
    $modeButton.PerformClick()
    if ((Get-WindowsAppearance).Custom -or $hostBox.ForeColor -ne [Drawing.SystemColors]::WindowText) {
        throw 'The pending choice superseded Windows contrast.'
    }
    Switch-WatchdogAppearance $true
}

function Test-RetentionWindow {
    $now = [DateTimeOffset]::Parse('2026-11-02T05:00:00Z')
    $edge = '2026-11-01 01:00:00 -04:00  Boundary'
    $old = '2026-11-01 00:59:59 -04:00  Expired'
    $new = '2026-11-01 01:00:00 -05:00  Recent'
    $future = '2026-11-02 05:00:01 +00:00  Clock ahead'
    $unknown = 'Unrecognized ' + [char]0x03A9
    $archive = "$eventPath.1"
    $other = Join-Path $directory 'unrelated.log'
    [IO.File]::WriteAllText($other, $old)
    [IO.File]::WriteAllText($archive, "$old`r`n$edge")
    [IO.File]::WriteAllText($eventPath, "$unknown`n$new`r`n$old`n$future")
    $recent = [WatchdogAppearance.EventHistory]::new($directory,$now,1,$true)
    if ($recent.Pending -or ($recent.Entries -join '|') -cne "$edge|$new" -or
        [IO.File]::ReadAllText($archive) -cne $edge -or
        [IO.File]::ReadAllText($eventPath) -cne "$unknown`n$new`r`n$future") {
        throw 'Incorrect cutoff, offsets or history persistence.'
    }
    $later = [WatchdogAppearance.EventHistory]::new($directory,$now.AddSeconds(1),1,$true)
    if ($later.Pending -or [IO.File]::Exists($archive) -or ($later.Entries -join '|') -cne "$new|$future") {
        throw 'Expired archive survived or a recent entry was lost.'
    }
    [IO.File]::WriteAllText($eventPath, "$old`r`n$new`r`n")
    $writer = [IO.File]::Open($eventPath, 'Append', 'Write', 'Read')
    try {
        $busy = [WatchdogAppearance.EventHistory]::new($directory,$now,1,$true)
        if (!$busy.Pending -or ($busy.Entries -join '|') -cne $new) { throw 'Busy log was not deferred.' }
        $bytes = [Text.Encoding]::UTF8.GetBytes($edge)
        $writer.Write($bytes, 0, $bytes.Length)
    } finally { $writer.Dispose() }
    $readOnly = [WatchdogAppearance.EventHistory]::new($directory,$now,1,$false)
    if ($readOnly.Pending -or [IO.File]::ReadAllText($eventPath) -cne "$old`r`n$new`r`n$edge" -or
        [IO.File]::ReadAllText($other) -cne $old -or (Get-ChildItem $watchdogDirectory -Filter '*.tmp')) {
        throw 'A read lost data, changed another log or left a temporary file.'
    }
    [IO.File]::WriteAllLines($eventPath, [string[]](@($new) * 300))
    $many = [WatchdogAppearance.EventHistory]::new($directory,$now,1,$true)
    if ($many.Entries.Count -ne 250 -or [IO.File]::ReadAllLines($eventPath).Count -ne 300) {
        throw 'The display limit should not discard saved entries.'
    }
}

$probe.Add_Tick({
    try {
        if ($startupOptions.Folder -ne (Join-Path $sandbox 'Startup') -or $settingsPath -ne $fixture) { throw 'Profile escaped test directory.' }
        switch ($check.Step) {
            'Start' {
                if (!$dryRun.Checked -or !$editorState.Recover) { throw 'Missing dry-run recovery.' }
                if ($historyDays.Value -ne 7) { throw 'Missing seven-day default.' }
                $expectedEvents = if ($Scenario -eq 'Damaged') { "$expiredSample|$recentSample" } else { $recentSample }
                if (([IO.File]::ReadAllLines($eventPath) -join '|') -cne $expectedEvents) {
                    throw 'Opening cleanup must respect valid saved settings and skip damaged profiles.'
                }
                if ($Scenario -eq 'Damaged') {
                    Test-Appearance
                    Update-WindowsAppearance
                    $testButton.PerformClick()
                    $testButton.PerformClick()
                    if ($timer.Enabled -or $testStatus.Text -notlike '*canceled*') { throw 'Host test did not cancel.' }
                    $check.Step = 'Ping'
                    $testButton.PerformClick()
                    return
                }
                if ($hostBox.Text -ne 'localhost' -or $appList.Items.Count) { throw 'Legacy host was lost.' }
                $check.Step = 'Repair'
            }
            'Ping' {
                if ($timer.Enabled) { return }
                if ($testStatus.Name -ne 'Complete' -or $testOutput.Text -notlike '*Reply from 127.0.0.1*') { throw 'Loopback test failed.' }
                # Supply a completed timeout before the first timer tick, without contacting a host.
                $check.Step = 'NoReply'
                $testButton.PerformClick()
                $mock = [Threading.Tasks.TaskCompletionSource[object]]::new()
                $mock.SetResult([pscustomobject]@{ Status = 'TimedOut' })
                $hostTest.Task = $mock.Task
            }
            'NoReply' {
                if ($timer.Enabled) { return }
                if ($testStatus.Name -eq 'Complete' -or $testStatus.Text -ne 'Some hosts did not reply.' -or
                    $testOutput.Text -notlike '*No reply (TimedOut)*') { throw 'A failed ping looked successful.' }
                $check.Step = 'Repair'
            }
            'Repair' {
                $tabs.SelectedTab = $history
                $historyDays.Value = 2
                $oldEvent = New-TestEvent ([DateTimeOffset]::Now.AddHours(-30)) 'Older sample'
                [IO.File]::WriteAllText($eventPath, $oldEvent)
                $check.Step = 'Recover'
                $apply.PerformClick()
                if ($oldEvent -cnotin $historyBox.Lines) { throw 'Saved range did not update the display.' }
                $historyDays.Value = 1
                $apply.PerformClick()
                if ((Read-WatchdogSettings).HISTORY_DAYS -ne 1) { throw 'An explicit one-day setting was lost.' }
                $tabs.SelectedTab = $monitor
                $tabs.SelectedTab = $history
                $refresh.PerformClick()
                if ($historyBox.Text -or [IO.File]::ReadAllText($eventPath) -cne $oldEvent) {
                    throw 'Apply, navigation or refresh removed an old event before reopening Settings.'
                }
                $tabs.SelectedTab = $monitor
                if ($check.Error) { return }
                $copies = @(Get-ChildItem -LiteralPath $directory -Filter 'settings.json.recovery-*.bak')
                if ($copies.Count -ne 1 -or [IO.File]::ReadAllText($copies[0].FullName) -cne $before -or
                    !(Read-WatchdogSettings).DRY_RUN) { throw 'Repair failed or recovery copy changed.' }
                if ($Scenario -eq 'Legacy' -and $script:watchdogExtraSettings.Future.Option -ne 7) {
                    throw 'Unknown setting did not survive migration.'
                }
                $savedText = [IO.File]::ReadAllText($fixture)
                $trialCopy = Join-Path $sandbox 'Startup\JAM Network Watchdog.bat'
                if (![IO.File]::Exists($trialCopy)) { throw 'Profile repair did not install the test launcher.' }
                [IO.File]::Delete($trialCopy)
                $inputs.MAX_FAILS.Value = 9
                $check.Step = 'Locked'
                $reader = [IO.File]::Open($fixture,'Open','Read','Read')
                try { $apply.PerformClick() } finally { $reader.Dispose() }
                if ($check.Error) { return }
                if ([IO.File]::ReadAllText($fixture) -cne $savedText -or $inputs.MAX_FAILS.Value -ne 9 -or
                    [IO.File]::Exists($trialCopy) -or
                    @(Get-ChildItem -LiteralPath $directory -Filter '*.tmp').Count) {
                    throw 'Failed write changed Startup or settings, lost edits or left temporary files.'
                }
                $check.Step = 'Retry'
                $apply.PerformClick()
                if ((Read-WatchdogSettings).MAX_FAILS -ne 9 -or ![IO.File]::Exists($trialCopy)) {
                    throw 'Apply did not recover after releasing the file.'
                }
                [IO.File]::Delete($trialCopy)
                $check.Step = 'Live'
                $dryRun.Checked = $false
                $inputs.SHUTDOWN_DELAY_MINUTES.Value = 0
                $apply.PerformClick()
                if ($check.Error) { return }
                if (!(Read-WatchdogSettings).DRY_RUN -or [IO.File]::Exists($trialCopy)) {
                    throw 'Canceling live settings changed Startup or dry run.'
                }
                $dryRun.Checked = $true
                [IO.File]::WriteAllText($fixture, 'changed elsewhere')
                $check.Step = 'Stale'
                $apply.PerformClick()
                if ($check.Error) { return }
                if ([IO.File]::ReadAllText($fixture) -cne 'changed elsewhere' -or [IO.File]::Exists($trialCopy) -or
                    @(Get-ChildItem -LiteralPath $directory -Filter '*.tmp').Count) { throw 'Stale Apply overwrote edits or left files.' }
                $check.Step = 'Unsaved'
                $close.PerformClick()
            }
            'Recover' {
                if ($details.Text -notlike '*recovery*') { throw 'Missing recovery confirmation.' }
                $accept.PerformClick()
            }
            'Locked' {
                if ($details.Text -notlike '*edits*') { throw 'Unexpected locked-file message.' }
                $dismiss.PerformClick()
            }
            'Live' {
                if ($dialog.Text -cne 'Review before applying' -or $accept.Text -cne 'Apply settings' -or
                    $details.Text -notlike '*Closing*immediately*Force shutdown immediately*cancel*') {
                    throw 'Missing live-action warning.'
                }
                $dismiss.PerformClick()
            }
            'Stale' {
                if ($details.Text -notlike '*changed*') { throw 'Missing conflict warning.' }
                $dismiss.PerformClick()
            }
            'Unsaved' {
                if ($dialog.Text -ne 'Unsaved changes') { throw 'Missing unsaved edits prompt.' }
                $check.Step = 'Resume'
                $dismiss.PerformClick()
            }
            'Resume' {
                if (!$form.Visible -or $inputs.SHUTDOWN_DELAY_MINUTES.Value -ne 0) { throw 'Lost changes after cancel.' }
                $check.Step = 'Discard'
                $close.PerformClick()
            }
            'Discard' {
                $check.Step = 'Done'
                $accept.PerformClick()
            }
            default { throw 'Unexpected dialog.' }
        }
    } catch {
        $check.Error = $_
        $probe.Stop()
        foreach ($window in @([Windows.Forms.Application]::OpenForms)) { $window.Dispose() }
    }
})

if (Test-Path -LiteralPath $sandbox) { throw 'Test directory already exists.' }
try {
    [void][IO.Directory]::CreateDirectory($directory)
    $env:LOCALAPPDATA = $sandbox
    $before = if ($Scenario -eq 'Damaged') { '{broken' } else {
        @{
            TARGETS = 'localhost'; HOST_PING_DELAY = 1; NORMAL_INTERVAL = 30; COUNTDOWN_INTERVAL = 5
            MAX_FAILS = 3; SHUTDOWN_DELAY_MINUTES = 4; CLOSE_APPS = @('SampleGroup')
            Future = @{ Option = 7 }
        } | ConvertTo-Json -Depth 5
    }
    [IO.File]::WriteAllText($fixture, $before)
    $expiredSample = New-TestEvent ([DateTimeOffset]::Now.AddDays(-8)) 'Outside default range'
    $recentSample = New-TestEvent ([DateTimeOffset]::Now.AddDays(-6)) 'Inside default range'
    [IO.File]::WriteAllLines((Join-Path $directory 'watchdog-events.log'), [string[]]@($expiredSample,$recentSample))
    $probe.Start()
    . $editor -SkipStartupCheck
    if ($check.Error) { throw $check.Error }
    if ($check.Step -ne 'Done') { throw 'Editor closed unexpectedly.' }
    Test-RetentionWindow
} finally {
    $probe.Dispose()
    $env:LOCALAPPDATA = $originalLocal
    if (Test-Path -LiteralPath $sandbox) {
        $item = Get-Item -LiteralPath $sandbox
        if ($item.FullName -ne [IO.Path]::Combine($temp,$testFolderName) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Unexpected test directory.'
        }
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Test directory remains.' }
    }
}
"PASS: Settings recovery ($Scenario), Apply safeguards and dialog behavior."
