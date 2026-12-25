# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
param([switch]$SkipStartupCheck)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$productName = 'JAM Network Watchdog'
try {
    . (Join-Path $PSScriptRoot 'watchdog-theme.ps1')
    . (Join-Path $PSScriptRoot 'watchdog-recovery.ps1')
    $watchdogPath = Join-Path (Split-Path -Parent $PSScriptRoot) "$productName.bat"
    $launcherBytes = [IO.File]::ReadAllBytes($watchdogPath)
    $source = [Text.Encoding]::UTF8.GetString($launcherBytes)
    $config = [regex]::Match($source, '(?ms)^# BEGIN WATCHDOG CONFIGURATION\r?\n(.*?)^# END WATCHDOG CONFIGURATION\s*$')
    if (!$config.Success) { throw 'Missing settings definitions.' }
    . ([scriptblock]::Create($config.Groups[1].Value))
    $startupScript = Join-Path $PSScriptRoot 'watchdog-startup.ps1'
    # Retention is an editor preference, independent of live monitoring actions.
    $watchdogDefaults.HISTORY_DAYS = 7
    $watchdogNumbers += @{ Key = 'HISTORY_DAYS'; Label = 'Days to keep'; Min = 1; Max = 9999 }
} catch {
    if ($MyInvocation.InvocationName -eq '.') { throw }
    [void][Windows.Forms.MessageBox]::Show(
        'Settings could not start. Extract the entire ZIP again and keep both launchers and their supporting files together.',
        "$productName Settings", 'OK', 'Error')
    exit 1
}

function Get-ContentFingerprint([byte[]]$bytes) {
    $hash = [Security.Cryptography.SHA256]::Create()
    try { [Convert]::ToBase64String($hash.ComputeHash($bytes)) }
    finally { $hash.Dispose() }
}
function Get-SettingsRevision {
    try { Get-ContentFingerprint ([IO.File]::ReadAllBytes($settingsPath)) }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return '' }
}

. $startupScript

# A second launch brings the existing editor for this Windows profile to the front.
$profileKey = Get-ContentFingerprint ([Text.Encoding]::Unicode.GetBytes($watchdogDirectory.ToUpperInvariant()))
$firstEditor = $false
$activateEditor = [Threading.EventWaitHandle]::new($false, 'AutoReset',
    ('Local\NetworkWatchdog.Settings.' + $profileKey.Replace('/', '_')), [ref]$firstEditor)
if (!$firstEditor) {
    [void]$activateEditor.Set()
    $activateEditor.Dispose()
    return
}

$themeLibraryPath = Join-Path $watchdogDirectory 'themes.local.json'
Initialize-ThemeLibrary
$appearancePath = Join-Path $watchdogDirectory 'appearance.txt'
$savedMode = Get-Content -LiteralPath $appearancePath -Raw -ErrorAction SilentlyContinue
$script:preferredMode = "$savedMode".Trim()
if ($script:preferredMode -notin 'Light', 'Dark' -and !$script:palettes.Contains($script:preferredMode)) {
    $script:preferredMode = 'System'
}

function Write-SettingsFile([string]$path, [string]$content) {
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    $temporary = $path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [IO.File]::WriteAllText($temporary, $content)
        if ([IO.File]::ReadAllText($temporary) -cne $content) { throw 'The temporary file could not be verified.' }
        if ($path -eq $settingsPath) {
            $revision = Get-SettingsRevision
            if ($null -eq $editorState.Revision -or $revision -cne $editorState.Revision) {
                throw [InvalidOperationException]::new('Settings changed or could not be read. Copy any edits you need, then reopen Settings.')
            }
            if ($editorState.Recover -and $revision) {
                $backup = $path + '.recovery-' + [guid]::NewGuid().ToString('N') + '.bak'
                [IO.File]::Copy($path, $backup)
                if ((Get-ContentFingerprint ([IO.File]::ReadAllBytes($backup))) -cne $revision) {
                    throw 'Could not verify the recovery copy.'
                }
            }
            $nextRevision = Get-ContentFingerprint ([IO.File]::ReadAllBytes($temporary))
        }
        try { [IO.File]::Move($temporary, $path) }
        catch [IO.IOException] {
            if (-not [IO.File]::Exists($path) -or ($path -eq $settingsPath -and
                (!$revision -or (Get-SettingsRevision) -cne $revision))) { throw }
            [IO.File]::Replace($temporary, $path, [NullString]::Value)
        }
        if ($path -eq $settingsPath) { $editorState.Revision = $nextRevision }
    } finally { [IO.File]::Delete($temporary) }
}

$previousDpiContext = [WatchdogAppearance.NativeTheme]::SetThreadDpiAwarenessContext([IntPtr]::new(-4))
$form = [Windows.Forms.Form]@{
    Text = "$productName Settings"
    ClientSize = [Drawing.Size]::new(960, 678)
    FormBorderStyle = 'FixedDialog'
    MaximizeBox = $false
    StartPosition = 'CenterScreen'
    AutoScaleMode = 'None'
}

function Add-Label($parent, $caption, $x, $y, $width, $height) {
    $label = [WatchdogAppearance.Label]@{
        Text = $caption
        UseMnemonic = $false
        Location = [Drawing.Point]::new($x, $y)
        Size = [Drawing.Size]::new($width, $height)
    }
    $parent.Controls.Add($label)
    return $label
}
function Add-Button($parent, $caption, $x, $y, $width) {
    $button = [WatchdogAppearance.Button]@{
        Text = $caption
        AccessibleName = $caption
        AccessibleRole = 'PushButton'
        AccessibleDefaultActionDescription = 'Press'
        Location = [Drawing.Point]::new($x, $y)
        Size = [Drawing.Size]::new($width, 32)
        UseVisualStyleBackColor = $true
    }
    $parent.Controls.Add($button)
    return $button
}
function Add-TextBox($parent, $name, $x, $y, $width, $height) {
    $box = [Windows.Forms.TextBox]@{
        Multiline = $true
        ScrollBars = 'Vertical'
        Location = [Drawing.Point]::new($x, $y)
        Size = [Drawing.Size]::new($width, $height)
        AccessibleName = $name
    }
    $parent.Controls.Add($box)
    return $box
}
function Add-CheckBox($parent, $caption, $x, $y) {
    $box = [Windows.Forms.CheckBox]@{
        Text = $caption
        AccessibleName = $caption
        AccessibleRole = 'CheckButton'
        Location = [Drawing.Point]::new($x, $y)
        Size = [Drawing.Size]::new(440, 27)
    }
    $parent.Controls.Add($box)
    return $box
}
function Set-TabOrder([Windows.Forms.Control[]]$controls) {
    for ($index = 0; $index -lt $controls.Length; $index++) { $controls[$index].TabIndex = $index }
}

function Add-Section($page, $caption, $x, $y, $width = 440) {
    $label = Add-Label $page $caption $x $y $width 30
    $label.Name = 'Section'
}
function Add-Rule($parent, $x, $y, $width, $height) {
    $line = Add-Label $parent '' $x $y $width $height
    $line.Name = 'Divider'
}

$mark = Add-Label $form '' 20 11 25 28
$mark.Name = 'NetworkMark'
$title = Add-Label $form $form.Text 53 10 740 32
$title.TextAlign = 'MiddleLeft'
$modeTip = [Windows.Forms.ToolTip]::new()
$paletteButton = Add-Button $form '' 830 10 50
$paletteButton.Name = 'ThemePickerButton'
$paletteButton.Add_Click({ Show-WatchdogPalettes })
$modeButton = Add-Button $form '' 890 10 50
$modeButton.Name = 'ModeButton'
$paletteButton.Height = $modeButton.Height = 34
$modeButton.Add_Click({
    $theme = Get-WindowsAppearance
    if ($theme.Contrast) { Set-WatchdogAppearance 'System'; return }
    # Switching back to the Windows app mode also restores live system updates.
    $nextMode = if ($theme.Dark -ne $theme.WindowsDark) { 'System' }
        elseif ($theme.Dark) { 'Light' } else { 'Dark' }
    Set-WatchdogAppearance $nextMode
})
$tabs = [WatchdogAppearance.Tabs]@{
    Location = [Drawing.Point]::new(4, 54)
    Size = [Drawing.Size]::new(952, 518)
    AccessibleName = 'Settings pages'
}
$form.Controls.Add($tabs)

function Show-WatchdogLicense {
    $path = if ((Split-Path -Leaf $PSScriptRoot) -eq 'app') {
        Join-Path $PSScriptRoot 'LICENSE'
    } else { Join-Path (Split-Path -Parent $PSScriptRoot) 'LICENSE' }
    try { $text = [IO.File]::ReadAllText($path) }
    catch {
        Show-SettingsError 'Could not read LICENSE. Extract the entire ZIP again and keep the supporting files together.'
        return
    }
    $window = [WatchdogAppearance.LicenseWindow]@{
        Text = "$productName License"; StartPosition = 'CenterParent'
        ClientSize = [Drawing.Size]::new(646, 520); AutoScaleMode = 'None'
        FormBorderStyle = 'Sizable'; MinimizeBox = $false; ShowInTaskbar = $false
    }
    try {
        $heading = Add-Label $window 'License' 18 10 610 36
        $heading.Name = 'GalleryHeading'
        $details = Add-TextBox $window 'License text' 18 54 610 404
        $details.Name = 'LicenseText'
        $details.ReadOnly = $true
        $details.WordWrap = $true
        $details.Text = $text -replace '\r?\n', [Environment]::NewLine
        $details.Select(0,0)
        $dismiss = Add-Button $window 'Close' 528 472 100
        $dismiss.DialogResult = 'Cancel'
        $window.CancelButton = $dismiss
        $window.ActiveControl = $dismiss
        Set-TabOrder @($details,$dismiss)
        Initialize-DialogAppearance $window
        [void]$window.ShowDialog($form)
    } finally { $window.Dispose() }
}

$headerClick = [WatchdogAppearance.HeaderClick]::new($form, $mark, $tabs, { Show-WatchdogLicense })
$monitor = [Windows.Forms.TabPage]::new('Monitoring')
$response = [Windows.Forms.TabPage]::new('Failure response')
$recovery = [Windows.Forms.TabPage]::new('Recovery response')
$history = [Windows.Forms.TabPage]::new('Event history')
foreach ($tab in $monitor, $response, $recovery, $history) {
    $tabs.TabPages.Add($tab)
}

foreach ($page in $monitor,$response) { Add-Rule $page 472 14 1 448 }
Add-Section $monitor 'Hosts' 12 16
$hostHeading = Add-Label $monitor 'Monitored hosts' 12 56 156 25
$hostHeading.Name = 'Emphasis'
$hostHint = Add-Label $monitor 'One hostname or IP address per line.' 170 56 282 25
$hostHint.TextAlign = 'TopRight'
$hostBox = Add-TextBox $monitor 'Monitored hosts' 12 84 440 172
$hostBox.AccessibleDescription = $hostHint.Text
$testButton = Add-Button $monitor 'Test hosts' 12 270 122
$testStatus = Add-Label $monitor 'Ping the hosts entered above.' 150 270 302 32
$testStatus.TextAlign = 'MiddleLeft'
$resultHeading = Add-Label $monitor 'Host test results' 12 316 440 25
$resultHeading.Name = 'Emphasis'
$testOutput = Add-TextBox $monitor 'Host test results' 12 343 440 110
$testOutput.ReadOnly = $true
$hostBox.Name = $testOutput.Name = 'HostText'

Add-Section $monitor 'Failure rule' 492 16
$null = Add-Label $monitor 'Failure rule' 492 57 105 25
$ruleBox = [Windows.Forms.ComboBox]@{
    DropDownStyle = 'DropDownList'
    Location = [Drawing.Point]::new(602, 55)
    Size = [Drawing.Size]::new(330, 27)
    AccessibleName = 'Failure rule'
}
$ruleKeys = @($failureRules.Keys)
$ruleBox.Items.AddRange([object[]]@($failureRules.Values))
$monitor.Controls.Add($ruleBox)
$info = Add-Label $monitor '' 492 91 21 22
$info.Name = 'InfoMark'
$ruleHint = Add-Label $monitor '' 520 92 412 44
$requiredLabel = Add-Label $monitor 'Required hosts (from the monitored list)' 492 136 440 24
$requiredBox = Add-TextBox $monitor 'Required hosts' 492 162 440 78
$requiredBox.Name = 'HostText'
Add-Section $monitor 'Timing' 492 259

$inputs = @{}
$monitorY = 301
$responseY = 302
foreach ($field in $watchdogNumbers) {
    if ($field.Key -eq 'HISTORY_DAYS') { continue }
    if ($field.Key -in 'COUNTDOWN_INTERVAL', 'SHUTDOWN_DELAY_MINUTES') {
        $page = $response
        $y = $responseY
        $responseY += 40
        $x = 12
    } else {
        $page = $monitor
        $y = $monitorY
        $monitorY += 39
        $x = 492
    }
    $null = Add-Label $page $field.Label $x ($y + 2) 286 26
    $inputBox = [Windows.Forms.NumericUpDown]@{
        Minimum = $field.Min
        Maximum = $field.Max
        Location = [Drawing.Point]::new(($x + 300), $y)
        Size = [Drawing.Size]::new(140, 27)
        AccessibleName = $field.Label
    }
    $page.Controls.Add($inputBox)
    $inputs[$field.Key] = $inputBox
}

Add-Section $response 'Actions' 12 16
$dryRun = Add-CheckBox $response 'Dry run' 12 55
$null = Add-Label $response 'Log failure and recovery actions without performing them.' 32 86 420 42
$null = Add-Label $response 'These actions apply when a host check triggers a response or the monitor closes unexpectedly.' 12 133 440 50
$lock = Add-CheckBox $response 'Lock the workstation' 12 190
$shutdown = Add-CheckBox $response 'Schedule a forced shutdown' 12 226
Add-Section $response 'Shutdown timing' 12 263
$null = Add-Label $response 'In live mode, a delay of 0 minutes shuts down Windows immediately. Unsaved work may be lost.' 12 392 440 60
Add-Section $response 'Apps to force-close' 492 16
$null = Add-Label $response 'Force-close checked apps (all matching instances)' 492 57 440 25
$appList = [Windows.Forms.ListView]@{
    Location = [Drawing.Point]::new(492, 90)
    Size = [Drawing.Size]::new(440, 275)
    AccessibleName = 'Apps to force-close'
    View = 'Details'
    HeaderStyle = 'None'
    CheckBoxes = $true
    FullRowSelect = $true
    HideSelection = $false
    ShowItemToolTips = $true
}
[void]$appList.Columns.Add('Executable', -2)
$response.Controls.Add($appList)
$addApp = Add-Button $response 'Add app...' 492 379 215
$browseApps = Add-Button $response 'Browse...' 717 379 215
$editApp = Add-Button $response 'Edit...' 492 421 140
$removeApp = Add-Button $response 'Remove' 642 421 140
$uncheckApps = Add-Button $response 'Uncheck all' 792 421 140
$modeTip.SetToolTip($addApp, 'Type an .exe name or choose a running process.')
$modeTip.SetToolTip($browseApps, 'Add one or more .exe files by name.')

. Initialize-RecoveryPage

Add-Section $history 'Recent events' 12 16 920
$null = Add-Label $history 'Host, app and command numbers refer to the lists when monitoring started.' 12 57 920 24
$historyBox = Add-TextBox $history "$productName event history" 12 86 920 286
$historyBox.ReadOnly = $true
$refresh = Add-Button $history 'Refresh' 12 421 122
$historyStatus = Add-Label $history '' 150 427 550 25
$historyHint = Add-Label $history 'Apply to filter the view. Older events are deleted the next time Settings opens. One day is 24 hours.' 12 384 920 28
$historyHint.Name = 'Hint'
$daysLabel = Add-Label $history 'Days to keep' 707 427 125 25
$daysLabel.TextAlign = 'TopRight'
$daysField = $watchdogNumbers | Where-Object Key -eq 'HISTORY_DAYS'
$historyDays = [Windows.Forms.NumericUpDown]@{
    Minimum = $daysField.Min
    Maximum = $daysField.Max
    Location = [Drawing.Point]::new(842, 424)
    Size = [Drawing.Size]::new(90, 27)
    AccessibleName = $daysField.Label
    AccessibleDescription = $historyHint.Text
}
$history.Controls.Add($historyDays)
$inputs.HISTORY_DAYS = $historyDays

Add-Rule $form 0 577 960 1
$status = Add-Label $form 'Apply saves your settings and adds Watchdog to Windows Startup.' 192 581 490 48
$status.TextAlign = 'MiddleLeft'
$status.Name = $hostHint.Name = $ruleHint.Name = 'Hint'
$startupStatus = Add-Label $form '' 20 626 728 46
$startupStatus.TextAlign = 'MiddleLeft'
$startupButton = Add-Button $form 'Disable at startup' 766 633 174
$startupButton.Enabled = $false
$modeTip.SetToolTip($startupButton, 'Remove the Startup copy without stopping Watchdog or applying edits.')
$reset = Add-Button $form 'Restore defaults' 20 590 158
$apply = Add-Button $form 'Apply' 698 590 116
$apply.Name = 'Emphasis'
$apply.AccessibleDescription = 'Save and install the current Watchdog launcher for Windows sign-in. Running monitors keep their settings.'
$modeTip.SetToolTip($apply, $apply.AccessibleDescription)
$close = Add-Button $form 'Close' 828 590 112
Set-TabOrder @($paletteButton,$modeButton,$tabs,$reset,$apply,$close,$startupButton)
Set-TabOrder @($hostBox,$testButton,$testOutput,$ruleBox,$requiredBox,$inputs.STARTUP_GRACE_SECONDS,
    $inputs.HOST_PING_DELAY,$inputs.NORMAL_INTERVAL,$inputs.MAX_FAILS)
Set-TabOrder @($dryRun,$lock,$shutdown,$inputs.COUNTDOWN_INTERVAL,$inputs.SHUTDOWN_DELAY_MINUTES,
    $appList,$addApp,$browseApps,$editApp,$removeApp,$uncheckApps)
Set-TabOrder @($historyBox,$refresh,$historyDays)
$form.ActiveControl = $tabs
$form.CancelButton = $close
$close.DialogResult = 'Cancel'

function Update-RuleControls {
    $required = $ruleBox.SelectedIndex -eq [Array]::IndexOf($ruleKeys, 'Required')
    $requiredBox.Enabled = $required
    $requiredLabel.Enabled = $required
    $ruleHint.Text = if ($required) {
        'All required hosts must reply in one round to clear a failure.'
    } else {
        'All monitored hosts must reply in one round to clear a failure.'
    }
}
function Update-ShutdownControls {
    $inputs.COUNTDOWN_INTERVAL.Enabled = $shutdown.Checked
    $inputs.SHUTDOWN_DELAY_MINUTES.Enabled = $shutdown.Checked
}
function Update-AppControls {
    $editApp.Enabled = $appList.SelectedItems.Count -eq 1
    $removeApp.Enabled = $appList.SelectedItems.Count -gt 0
    $uncheckApps.Enabled = $appList.Items.Count -gt 0
    $appList.Columns[0].Width = -1
    $appList.Columns[0].Width = [Math]::Max($appList.Columns[0].Width, $appList.ClientSize.Width - 2)
}
function Add-AppItem([string]$Image, [bool]$Enabled) {
    $item = [Windows.Forms.ListViewItem]::new($Image)
    $item.Checked = $Enabled
    $item.ToolTipText = $Image
    [void]$appList.Items.Add($item)
    return $item
}
function Get-AppEntries {
    foreach ($item in $appList.Items) {
        [ordered]@{ Image = $item.Text; Enabled = $item.Checked }
    }
}
function Find-AppItem([string]$Image) {
    foreach ($item in $appList.Items) {
        if ([string]::Equals($item.Text, $Image, [StringComparison]::OrdinalIgnoreCase)) { return $item }
    }
}
function Select-AppItem($item) {
    $appList.SelectedItems.Clear()
    $item.Selected = $true
    $item.Focused = $true
    $item.EnsureVisible()
    [void]$appList.Focus()
    Update-AppControls
}
function Show-AppEditor($item) {
    $dialog = [Windows.Forms.Form]@{
        Text = $(if ($item) { 'Edit app' } else { 'Add app' })
        StartPosition = 'CenterParent'
        FormBorderStyle = 'FixedDialog'
        MaximizeBox = $false
        MinimizeBox = $false
        ClientSize = [Drawing.Size]::new(460, 175)
    }
    try {
        $null = Add-Label $dialog 'Type an .exe file name or choose a running process.' 16 15 428 24
        $nameBox = [Windows.Forms.ComboBox]@{
            Location = [Drawing.Point]::new(16, 42)
            Size = [Drawing.Size]::new(428, 27)
            AccessibleName = 'Executable file name'
            DropDownStyle = 'DropDown'
            AutoCompleteMode = 'Suggest'
            AutoCompleteSource = 'ListItems'
        }
        $dialog.Controls.Add($nameBox)
        $running = foreach ($process in (Get-Process -ErrorAction SilentlyContinue)) {
            try {
                if ($process.Id -gt 4 -and $process.ProcessName) { $process.ProcessName + '.exe' }
            } finally { $process.Dispose() }
        }
        $nameBox.Items.AddRange([object[]]@($running | Sort-Object -Unique))
        if ($item) { $nameBox.Text = $item.Text }
        $hint = Add-Label $dialog 'Use the file name shown in Task Manager under Details.' 16 77 428 42
        $confirm = Add-Button $dialog $(if ($item) { 'Apply' } else { 'Add' }) 254 127 90
        $cancel = Add-Button $dialog 'Cancel' 354 127 90
        $cancel.DialogResult = 'Cancel'
        $dialog.AcceptButton = $confirm
        $dialog.CancelButton = $cancel
        Set-TabOrder @($nameBox,$confirm,$cancel)
        $dialog.ActiveControl = $nameBox
        $confirm.Add_Click({
            $image = $nameBox.Text.Trim()
            $existing = Find-AppItem $image
            if (!(Test-WatchdogImage $image)) {
                $hint.Text = 'Enter just the .exe file name, without a path, wildcards or arguments.'
            } elseif ($existing -and $existing -ne $item) {
                $hint.Text = 'This app is already listed. Check its box to enable it.'
            } else {
                $dialog.DialogResult = 'OK'
            }
        })
        Initialize-DialogAppearance $dialog
        if ($dialog.ShowDialog($form) -eq 'OK') {
            $image = $nameBox.Text.Trim()
            if ($item) {
                $item.Text = $image
                $item.ToolTipText = $image
            } else {
                $item = Add-AppItem $image $true
            }
            Select-AppItem $item
            $status.Text = 'App list changed. Click Apply to save it.'
        }
    } catch {
        Show-SettingsError 'The app editor could not open. Try Browse to choose app files instead.'
    } finally { $dialog.Dispose() }
}
function Add-AppFiles([string[]]$names) {
    foreach ($image in $names) {
        if (!(Test-WatchdogImage $image)) {
            $status.Text = 'Choose only .exe files. No apps were added.'
            return
        }
    }
    $added = 0
    foreach ($image in $names) {
        $item = Find-AppItem $image
        if (!$item) {
            $item = Add-AppItem $image $true
            $added++
        }
    }
    if ($item) { Select-AppItem $item }
    $status.Text = "Added $added of $($names.Count). Existing entries kept their check marks. Click Apply to save."
}
$appList.Add_SelectedIndexChanged({ Update-AppControls })
$appList.Add_ItemCheck({
    if ($appList.Focused) { $status.Text = 'App selection changed. Click Apply to save it.' }
})
$addApp.Add_Click({ Show-AppEditor $null })
$editApp.Add_Click({ Show-AppEditor $appList.SelectedItems[0] })
$browseApps.Add_Click({
    $picker = [Windows.Forms.OpenFileDialog]@{
        Title = 'Add apps by file name'
        Filter = 'Applications (*.exe)|*.exe'
        Multiselect = $true
        RestoreDirectory = $true
    }
    try {
        if ($picker.ShowDialog($form) -eq 'OK') { Add-AppFiles $picker.SafeFileNames }
    } catch {
        Show-SettingsError 'Windows could not open the file picker. Use Add app to enter a file name.'
    } finally { $picker.Dispose() }
})
$removeApp.Add_Click({
    foreach ($item in @($appList.SelectedItems)) { $item.Remove() }
    Update-AppControls
    $status.Text = 'App list changed. Click Apply to save it.'
})
$uncheckApps.Add_Click({
    foreach ($item in $appList.Items) { $item.Checked = $false }
    $status.Text = 'No apps checked. Click Apply to save this selection.'
})

function Set-FormValues($values) {
    $hostBox.Lines = [string[]]($values.TARGETS -split ' ')
    $ruleBox.SelectedIndex = [Array]::IndexOf($ruleKeys, $values.FAILURE_RULE)
    $requiredBox.Lines = [string[]]($values.REQUIRED_HOSTS -split ' ')
    $dryRun.Checked = $values.DRY_RUN
    $lock.Checked = $values.LOCK_WORKSTATION
    $shutdown.Checked = $values.SCHEDULE_SHUTDOWN
    Set-RecoveryRows $recoveryApps $values.RECOVERY_APPS
    Set-RecoveryRows $recoveryCommands $values.RECOVERY_COMMANDS
    Update-RecoveryControls
    $appList.BeginUpdate()
    try {
        $appList.Items.Clear()
        foreach ($app in $values.CLOSE_APPS) {
            $item = Add-AppItem $app.Image $app.Enabled
            $item.Tag = $script:watchdogAppExtras[$app.Image]
        }
    } finally { $appList.EndUpdate() }
    Update-AppControls
    foreach ($field in $watchdogNumbers) {
        $inputs[$field.Key].Value = $values[$field.Key]
    }
    Update-RuleControls
    Update-ShutdownControls
}
function Update-EventHistory([switch]$Opening) {
    $gate = $null
    try {
        if ($Opening) { $gate = Enter-WatchdogGate 'Events' 150 }
        $result = [WatchdogAppearance.EventHistory]::new(
            $watchdogDirectory, [DateTimeOffset]::Now, $editorState.HistoryDays, $Opening.IsPresent)
        $recent = $result.Entries
        $text = $recent -join [Environment]::NewLine
        if ($historyBox.Text -cne $text) {
            $historyBox.Text = $text
            $historyBox.SelectionStart = $historyBox.TextLength
            $historyBox.ScrollToCaret()
        }
        if ($Opening -and $result.Pending) { $editorState.CleanupSkipped = $true }
        $historyStatus.Text = if ($editorState.CleanupSkipped) {
            'Cleanup incomplete. Reopen Settings to try again.'
        } elseif ($result.Pending) { 'Some events could not be read. Try Refresh.' }
        elseif ($recent.Count -eq 1) { 'Showing 1 recent event.' }
        elseif ($recent.Count) { "Showing $($recent.Count) recent events." }
        else { 'No events in the saved time range.' }
    } catch {
        if ($Opening) { $editorState.CleanupSkipped = $true }
        $historyBox.Clear()
        $historyStatus.Text = 'Could not read event history. Try refreshing.'
    } finally {
        if ($gate) { $gate.ReleaseMutex(); $gate.Dispose() }
    }
}

function Get-FormValues {
    $values = [ordered]@{
        TARGETS = $hostBox.Text
        FAILURE_RULE = $ruleKeys[$ruleBox.SelectedIndex]
        REQUIRED_HOSTS = $requiredBox.Text
        DRY_RUN = $dryRun.Checked
        LOCK_WORKSTATION = $lock.Checked
        SCHEDULE_SHUTDOWN = $shutdown.Checked
        CLOSE_APPS = @(Get-AppEntries)
        RECOVERY_APPS = @(Get-RecoveryRows $recoveryApps)
        RECOVERY_COMMANDS = @(Get-RecoveryRows $recoveryCommands)
    }
    foreach ($field in $watchdogNumbers) { $values[$field.Key] = $inputs[$field.Key].Value }
    return $values
}
function Merge-AdditionalFields($values, $additional) {
    if ($null -eq $additional) { return }
    foreach ($field in $additional.GetEnumerator()) {
        if (!$values.Contains($field.Key)) { $values[$field.Key] = $field.Value }
    }
}
function Confirm-SettingsChange($values) {
    $warnings = @()
    if ($editorState.Recover) {
        $warnings += 'The original settings will be copied to a private recovery file before replacement. Check your hosts and apps first.'
    }
    if (!$values.DRY_RUN) {
        $openCount = @($values.RECOVERY_APPS | Where-Object Enabled).Count
        $commandCount = @($values.RECOVERY_COMMANDS | Where-Object Enabled).Count
        if ($openCount -or $commandCount) {
            $warnings += "Recovery response will run once all hosts reply after an outage. Apps to open: $openCount. Commands to run: $commandCount. Apply only actions you trust."
        }
        $images = @($values.CLOSE_APPS | Where-Object Enabled | ForEach-Object Image)
        if ($values.LOCK_WORKSTATION -or $values.SCHEDULE_SHUTDOWN -or $images.Count) {
            $warnings += 'The next monitor will run live. Closing its window can trigger the following failure actions immediately. Unsaved work may be lost.'
            if ($values.LOCK_WORKSTATION) { $warnings += 'Lock the workstation.' }
            if ($values.SCHEDULE_SHUTDOWN) {
                $delay = if ($values.SHUTDOWN_DELAY_MINUTES) { "after $($values.SHUTDOWN_DELAY_MINUTES) minutes" } else { 'immediately' }
                $warnings += "Force shutdown $delay. At startup the monitor can also cancel a pending Windows shutdown."
            }
            if ($images.Count) { $warnings += "Force-close every matching instance of " + ($images -join ', ') }
        }
    }
    if (!$warnings.Count) { return $true }
    $warnings += 'Apply saves these settings and installs Watchdog for your next Windows sign-in. Current monitoring continues unchanged.'
    return Show-SettingsNotice 'Review before applying' ($warnings -join [Environment]::NewLine) 'Apply settings'
}
function Confirm-DiscardEdits {
    if ((Get-FormValues | ConvertTo-Json -Depth 5 -Compress) -ceq $editorState.Saved) { return $true }
    return Show-SettingsNotice 'Unsaved changes' 'Discard your edits? Choose Cancel to go back and use Apply to save them and enable startup.' 'Discard'
}

$ruleBox.Add_SelectedIndexChanged({ Update-RuleControls })
$shutdown.Add_CheckedChanged({ Update-ShutdownControls })
$refresh.Add_Click({ Update-EventHistory })
$tabs.Add_SelectedIndexChanged({
    if ($tabs.SelectedTab -eq $history) { Update-EventHistory }
    elseif ($tabs.SelectedTab -eq $response) { Update-AppControls }
    elseif ($tabs.SelectedTab -eq $recovery) { Update-RecoveryControls }
})
$reset.Add_Click({
    if (Confirm-DiscardEdits) {
        Set-FormValues $watchdogDefaults
        $status.Text = 'Defaults loaded. Click Apply to save them.'
    }
})
$form.Add_FormClosing({
    param($sender, $eventArgs)
    # WinForms reports None for a dialog-result button, including Escape.
    if ([string]$eventArgs.CloseReason -in 'None','UserClosing' -and !(Confirm-DiscardEdits)) {
        $eventArgs.Cancel = $true
        $sender.DialogResult = 'None'
    }
})
$apply.Add_Click({
    $startupOptions.Busy = $true
    $apply.Enabled = $startupButton.Enabled = $false
    try {
        $values = Get-FormValues
        try { $validated = ConvertTo-WatchdogSettings $values }
        catch { Show-SettingsError $_.Exception.Message; return }
        if (!(Confirm-SettingsChange $validated)) { return }
        Merge-AdditionalFields $validated $editorState.Extra
        # Row metadata follows edits and check marks, never a removed name.
        for ($i = 0; $i -lt $appList.Items.Count; $i++) {
            Merge-AdditionalFields $validated.CLOSE_APPS[$i] $appList.Items[$i].Tag
        }
        Invoke-WatchdogStartupChange -Values $validated
        $editorState.HistoryDays = $validated.HISTORY_DAYS
        if ($tabs.SelectedTab -eq $history) { Update-EventHistory }
        $editorState.Saved = $values | ConvertTo-Json -Depth 5 -Compress
        $status.Text = if ($editorState.Recover) {
            'Applied. A recovery copy is in your local NetworkWatchdog folder.'
        } else { 'Applied for the next start. Current monitoring is unchanged.' }
        $editorState.Recover = $false
    } catch {
        Show-StartupFailure $_
    } finally {
        $startupOptions.Busy = $false
        $apply.Enabled = $true
        Update-StartupButton
        Show-StartupCleanupWarning
    }
})

$hostTest = @{ Names = @(); Index = 0; Task = $null; Ping = $null }
$timer = [Windows.Forms.Timer]@{ Interval = 75 }
function Stop-HostTest($message) {
    $timer.Stop()
    if ($hostTest.Ping) { $hostTest.Ping.Dispose() }
    $hostTest.Task = $null
    $hostTest.Ping = $null
    $testButton.Text = $testButton.AccessibleName = 'Test hosts'
    $testStatus.Text = $message
}
$testButton.Add_Click({
    if ($timer.Enabled) { Stop-HostTest 'Host test canceled.'; return }
    $testStatus.Name = ''
    $hostTest.Replies = 0
    $testOutput.Clear()
    try {
        $hostTest.Names = @(ConvertTo-WatchdogHosts $hostBox.Text)
    } catch {
        $testStatus.Text = 'Check the host list.'
        $testOutput.Text = $_.Exception.Message
        return
    }
    $hostTest.Index = 0
    $testButton.Text = $testButton.AccessibleName = 'Cancel test'
    $testStatus.Text = 'Testing hosts...'
    $timer.Start()
})
$timer.Add_Tick({
    if ($hostTest.Index -ge $hostTest.Names.Count) {
        if ($hostTest.Replies -eq $hostTest.Names.Count) {
            $testStatus.Name = 'Complete'
            Stop-HostTest 'Host test complete.'
        } else { Stop-HostTest 'Some hosts did not reply.' }
        return
    }
    $name = $hostTest.Names[$hostTest.Index]
    $result = 'No reply or name could not be resolved.'
    try {
        if ($null -eq $hostTest.Task) {
            $testStatus.Text = 'Testing host {0} of {1}...' -f ($hostTest.Index + 1), $hostTest.Names.Count
            $hostTest.Elapsed = [Diagnostics.Stopwatch]::StartNew()
            $hostTest.Ping = [Net.NetworkInformation.Ping]::new()
            $hostTest.Task = $hostTest.Ping.SendPingAsync($name, 5000)
        }
        if (!$hostTest.Task.IsCompleted) {
            # DNS resolution is outside Ping's reply timeout.
            if ($hostTest.Elapsed.ElapsedMilliseconds -lt 10000) { return }
            $result = 'Timed out waiting for a reply or name resolution.'
        } else {
            $reply = $hostTest.Task.GetAwaiter().GetResult()
            $result = if ($reply.Status -eq 'Success') {
                $hostTest.Replies++
                "Reply from $($reply.Address) in $($reply.RoundtripTime) ms."
            } else {
                "No reply ($($reply.Status))."
            }
        }
    } catch {}
    if ($hostTest.Ping) { $hostTest.Ping.Dispose() }
    $hostTest.Ping = $null
    $hostTest.Task = $null
    $hostTest.Index++
    $testOutput.AppendText(('{0}  {1}' -f $name, $result) + [Environment]::NewLine)
})

$editorState = @{ Revision = $null; Recover = $false; Extra = @{} }
try {
    $editorState.Revision = Get-SettingsRevision
    Set-FormValues (Read-WatchdogSettings)
    $editorState.CanClean = $true
    $editorState.Recover = $script:legacyAppSelection
    $editorState.Extra = $script:watchdogExtraSettings
    if ($script:missingAppGroups) {
        $status.Text = 'Older app groups unavailable. Dry run is on. Choose apps again before applying.'
    } elseif ([IO.File]::Exists($settingsPath)) {
        $status.Text = 'Loaded saved settings from this Windows account. All copies share them.'
    }
} catch {
    Set-FormValues $watchdogDefaults
    $dryRun.Checked = $true
    $editorState.Recover = $true
    $status.Text = 'Saved settings could not be read. Review dry-run defaults and use Apply to repair.'
}
$editorState.HistoryDays = [int]$historyDays.Value
$editorState.Saved = Get-FormValues | ConvertTo-Json -Depth 5 -Compress
function Show-StartupFailure($failure) {
    $message = $failure.Exception.Message
    if ($message -notmatch '^(Settings changed or could not be read\.|An older monitor still needs|The launcher changed\.|Startup changed during the operation)') {
        $message = 'Could not update Startup. Your edits are still here. Check the Startup folder for unrecognized or locked files, Windows Startup apps, and local folder permissions.'
    }
    Show-SettingsError $message
}

$startupButton.Add_Click({
    $startupOptions.Busy = $true
    $apply.Enabled = $startupButton.Enabled = $false
    try {
        Invoke-WatchdogStartupChange -Disable
        $status.Text = 'Startup is off. Any running monitor and your edits are unchanged.'
    } catch {
        Show-StartupFailure $_
    } finally {
        $startupOptions.Busy = $false
        $apply.Enabled = $true
        Update-StartupButton
        Show-StartupCleanupWarning
    }
})
Update-StartupButton
$form.Add_Activated({ Update-StartupButton })

# Poll on the UI thread, including during modal dialogs, so changes also reach
# controls on inactive tabs without disturbing the editor's current values.
$appearanceTimer = [Windows.Forms.Timer]@{ Interval = 750 }
$appearanceTimer.Add_Tick({
    if ($activateEditor.WaitOne(0)) {
        if ($form.WindowState -eq 'Minimized') { $form.WindowState = 'Normal' }
        [Windows.Forms.Application]::OpenForms[([Windows.Forms.Application]::OpenForms.Count - 1)].Activate()
    }
    Update-WindowsAppearance
    if (++$startupOptions.Ticks -ge 4) {
        $startupOptions.Ticks = 0
        Update-StartupButton
    }
})
Initialize-DialogAppearance $form
$form.Add_Load({
    $appearanceTimer.Start()
    if ($editorState.CanClean) {
        $editorState.CanClean = $false
        Update-EventHistory -Opening
    }
})
try { [void]$form.ShowDialog() }
finally {
    $appearanceTimer.Dispose()
    $activateEditor.Dispose()
    $timer.Dispose()
    if ($hostTest.Ping) { $hostTest.Ping.Dispose() }
    $form.Dispose()
    $modeTip.Dispose()
    [void][WatchdogAppearance.NativeTheme]::SetThreadDpiAwarenessContext($previousDpiContext)
}
