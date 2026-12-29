# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Exercise the Settings form in a fresh Windows PowerShell 5.1 STA.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$editor = Join-Path (Split-Path -Parent $PSScriptRoot) 'src\watchdog-settings.ps1'
$originalData = $env:LOCALAPPDATA
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ('JAM-Network-Watchdog-test-' + [guid]::NewGuid().ToString('N'))
$directory = Join-Path $sandbox 'NetworkWatchdog'
$fixture = Join-Path $directory 'settings.json'
$probe = [Windows.Forms.Timer]@{ Interval = 150 }
$test = @{ Step = 'Start'; Error = $null }
# Supply just the test process to the running-app picker.
function Get-Process { [Diagnostics.Process]::GetCurrentProcess() }
function Assert-TabOrder($window, $controls) {
    $previous = $controls[0]
    [void]$previous.Focus()
    foreach ($next in $controls[1..($controls.Count - 1)]) {
        if (!$window.SelectNextControl($previous,$true,$true,$true,$false) -or !$next.ContainsFocus) {
            throw "Unexpected tab order after $($previous.AccessibleName)."
        }
        $previous = $next
    }
}
$probe.Add_Tick({
    try {
        if ($startupOptions.Folder -ne (Join-Path $sandbox 'Startup') -or $settingsPath -ne $fixture -or !$dryRun.Checked) { throw 'Expected isolated dry run.' }
        if ($test.Step -eq 'Start') {
            if ($form.Text -cne 'JAM Network Watchdog Settings' -or $title.Text -cne 'JAM Network Watchdog Settings' -or
                $historyBox.AccessibleName -cne 'JAM Network Watchdog event history') {
                throw 'Unexpected Settings window name, heading or event history label.'
            }
            if ($title.PreferredWidth -gt $title.Width -or $title.Right -gt $modeButton.Left) {
                throw 'The application name does not fit in the Settings header.'
            }
            if ($hostBox.Text -ne '127.0.0.1' -or $requiredBox.Text -or $appList.Items.Count) {
                throw 'First run must show only loopback and no apps.'
            }
            if ($apply.AccessibleName -cne 'Apply' -or $apply.Text -cne 'Apply' -or !$apply.Enabled -or
                $startupButton.Enabled -or $startupButton.AccessibleName -cne 'Disable at startup') {
                throw 'Expected accessible Apply and unavailable Disable at startup before first use.'
            }
            Assert-TabOrder $form @($tabs,$hostBox,$testButton,$testOutput,$ruleBox,$inputs.STARTUP_GRACE_SECONDS,
                $inputs.HOST_PING_DELAY,$inputs.NORMAL_INTERVAL,$inputs.MAX_FAILS,$reset,$apply,$close)
            $tabs.SelectedTab = $history
            Assert-TabOrder $form @($tabs,$historyBox,$refresh,$historyDays,$reset)
            if ($historyDays.AccessibleName -cne 'Days to keep' -or $historyDays.Minimum -ne 1 -or
                $historyDays.Maximum -ne 9999 -or $historyDays.Value -ne 7 -or $historyDays.DecimalPlaces -ne 0) {
                throw 'Days to keep must default to seven days and support 1 through 9999.'
            }
            if ([Math]::Abs($historyDays.Right - $historyBox.Right) -gt 1 -or
                $historyDays.Left -le $historyStatus.Right -or $historyDays.Top -ge $refresh.Bottom -or
                $historyDays.Bottom -le $refresh.Top -or !$history.ClientRectangle.Contains($historyDays.Bounds)) {
                throw 'Days to keep must fit at the right end of the Refresh row.'
            }
            $tabs.SelectedTab = $monitor
            # Applying the Monitoring tab alone should preserve the unseen list.
            $example = Read-WatchdogSettings
            $example.TARGETS = 'localhost'
            $example.CLOSE_APPS = @(@{ Image = 'Example Saved.exe'; Enabled = $true })
            $script:watchdogAppExtras['Example Saved.exe'] = [ordered]@{ Future = @{ Option = 7 } }
            Set-FormValues $example
            $test.Step = 'Apply'
            $apply.PerformClick()
            if (!$startupButton.Enabled -or $startupButton.Text -cne 'Disable at startup' -or
                ![IO.File]::Exists((Join-Path $sandbox 'Startup\JAM Network Watchdog.bat'))) {
                throw 'Apply did not install the simulated Startup copy or enable its removal.'
            }
            Assert-TabOrder $form @($reset,$apply,$close,$startupButton)
            $saved = Read-WatchdogSettings
            if ($saved.TARGETS -ne 'localhost' -or $saved.CLOSE_APPS.Count -ne 1 -or
                !$saved.CLOSE_APPS[0].Enabled -or $saved.CLOSE_APPS[0].Image -cne 'Example Saved.exe') {
                throw 'Applying without visiting Failure response lost apps.'
            }
            $tabs.SelectedTab = $response
            Assert-TabOrder $form @($tabs,$dryRun,$lock,$shutdown,$inputs.COUNTDOWN_INTERVAL,$inputs.SHUTDOWN_DELAY_MINUTES,
                $appList,$addApp,$browseApps,$uncheckApps,$reset)
            if ($appList.CheckedItems.Count -ne 1 -or $appList.Columns[0].Width -lt 100) {
                throw 'Saved app is not visible and checked.'
            }
            $uncheckApps.PerformClick()
            if ($appList.CheckedItems.Count) { throw 'Uncheck all left a checked app.' }
            Add-AppFiles @('Example One.exe', 'Example Two.exe', 'EXAMPLE SAVED.EXE')
            if ($appList.Items.Count -ne 3 -or $appList.CheckedItems.Count -ne 2 -or $appList.Items[0].Checked) {
                throw 'Adding files changed a previous check mark or added a duplicate.'
            }
            $test.Step = 'Add'
            $addApp.PerformClick()
            if ($test.Error) { return }
            if (!$editApp.Enabled -or $appList.SelectedItems[0].Text -ne 'Demo [1].exe') {
                throw 'Added app was not selected.'
            }
            $appList.SelectedItems[0].Tag = [ordered]@{ Future = @{ Option = 8 } }
            $appList.SelectedItems[0].Checked = $false
            $test.Step = 'Edit'
            $editApp.PerformClick()
            if ($test.Error) { return }
            $tabs.SelectedTab = $history
            $historyDays.Value = 9999
            $test.Step = 'Apply'
            $apply.PerformClick()
            $stored = Read-WatchdogSettings
            if ($stored.HISTORY_DAYS -ne 9999 -or ([IO.File]::ReadAllText($fixture) | ConvertFrom-Json).HISTORY_DAYS -ne 9999) {
                throw 'Apply did not persist the selected history retention period.'
            }
            if ($stored.CLOSE_APPS.Count -ne 4 -or $stored.CLOSE_APPS[3].Enabled -or
                $stored.CLOSE_APPS[3].Image -cne 'Renamed.exe') { throw 'Edit or Apply failed.' }
            if ($script:watchdogAppExtras['Example Saved.exe'].Future.Option -ne 7 -or
                $script:watchdogAppExtras['Renamed.exe'].Future.Option -ne 8) { throw 'Unchecking or renaming lost app metadata.' }
            $historyDays.Value = 2
            Set-FormValues $stored
            if ($historyDays.Value -ne 9999) { throw 'Reloading saved settings lost the history retention period.' }
            $tabs.SelectedTab = $response
            if ($appList.CheckedItems.Count -ne 2) { throw 'Lost saved check marks.' }
            foreach ($row in $appList.Items) { $row.Selected = $true }
            $removeApp.PerformClick()
            if ($appList.Items.Count) { throw 'Could not remove all selected apps.' }
            Set-FormValues $stored
            $beforeReset = [IO.File]::ReadAllText($fixture)
            $reset.PerformClick()
            if ($historyDays.Value -ne 7) { throw 'Restore defaults did not reset Days to keep.' }
            if ($hostBox.Text -ne '127.0.0.1' -or $requiredBox.Text -or $appList.Items.Count -or !$dryRun.Checked) {
                throw 'Restore defaults must show loopback, no apps and dry run.'
            }
            if ([IO.File]::ReadAllText($fixture) -cne $beforeReset) { throw 'Reset changed settings before Apply.' }
            $apply.PerformClick()
            $restored = Read-WatchdogSettings
            if ($restored.HISTORY_DAYS -ne 7) { throw 'Applying restored defaults did not retain the seven-day period.' }
            if ($restored.TARGETS -ne '127.0.0.1' -or $restored.CLOSE_APPS.Count -or !$restored.DRY_RUN) {
                throw 'Could not apply safe defaults.'
            }
            $test.Step = 'Done'
            $close.PerformClick()
        } elseif ($test.Step -eq 'Add') {
            Assert-TabOrder $dialog @($nameBox,$confirm,$cancel)
            if ('powershell.exe' -notin $nameBox.Items) { throw 'Running process missing.' }
            foreach ($badName in '*.exe', 'EXAMPLE SAVED.EXE') {
                $nameBox.Text = $badName
                $confirm.PerformClick()
                if ($dialog.DialogResult -eq 'OK') { throw 'Accepted an invalid or repeated name.' }
            }
            $nameBox.Text = 'Demo [1].exe'
            $confirm.PerformClick()
        } elseif ($test.Step -eq 'Edit') {
            if ($nameBox.Text -ne 'Demo [1].exe') { throw 'Missing original name.' }
            $nameBox.Text = 'Renamed.exe'
            $confirm.PerformClick()
        } else { throw 'Unexpected dialog.' }
    } catch {
        $test.Error = $_
        $probe.Stop()
        foreach ($window in @([Windows.Forms.Application]::OpenForms)) { $window.Dispose() }
    }
})
if (Test-Path -LiteralPath $sandbox) { throw 'Test directory already exists.' }
try {
    [void][IO.Directory]::CreateDirectory($directory)
    $env:LOCALAPPDATA = $sandbox
    $probe.Start()
    . $editor -SkipStartupCheck
    if ($test.Error) { throw $test.Error }
    if ($test.Step -ne 'Done') { throw 'Editor test interrupted.' }
} finally {
    $probe.Dispose()
    $env:LOCALAPPDATA = $originalData
    $testStartup = Join-Path $sandbox 'Startup'
    [IO.File]::Delete((Join-Path $testStartup 'JAM Network Watchdog.bat'))
    if ([IO.Directory]::Exists($testStartup)) { [IO.Directory]::Delete($testStartup) }
    [IO.File]::Delete($fixture)
    [IO.File]::Delete((Join-Path $directory 'color-themes-v1.local.json'))
    [IO.File]::Delete((Join-Path $directory 'appearance-v1.local.txt'))
    if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory) }
    if ([IO.Directory]::Exists($sandbox)) { [IO.Directory]::Delete($sandbox) }
    if (Test-Path -LiteralPath $sandbox) { throw "Test directory remains at $sandbox" }
}
Write-Output 'PASS: tab order, history retention, picker, validation, edit, file selection, check marks, metadata, Apply, remove and reset.'
