# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Exercise Recovery response in an isolated Windows PowerShell 5.1 STA.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$editor = Join-Path (Split-Path -Parent $PSScriptRoot) 'src\watchdog-settings.ps1'
$originalData = $env:LOCALAPPDATA
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ('JAM-Network-Watchdog-test-' + [guid]::NewGuid().ToString('N'))
$directory = Join-Path $sandbox 'NetworkWatchdog'
$fixture = Join-Path $directory 'settings.json'
$sampleApps = @('Sample One.exe','Sample Two.exe','Edited [1].exe') | ForEach-Object { Join-Path $sandbox $_ }
$sampleCommands = @('echo "Sample one"',('echo Sample two ' + ('x' * 400)),'echo "Edited & ready"')
$probe = [Windows.Forms.Timer]@{ Interval = 150 }
$trial = @{ Step = 'Start'; Error = $null; Files = @() }

function Test-RecoveryConfirmation {
    $review = @{ Message = '' }
    function Show-SettingsNotice($caption,$message,$action) {
        if ($caption -cne 'Review before applying' -or $action -cne 'Apply settings') { throw 'Wrong live recovery confirmation.' }
        $review.Message = $message
        return $false
    }
    $values = ConvertTo-WatchdogSettings (Get-FormValues)
    $values.DRY_RUN = $values.SCHEDULE_SHUTDOWN = $values.LOCK_WORKSTATION = $false
    if ((Confirm-SettingsChange $values) -or
        $review.Message -notlike '*Recovery response*Apps to open: 1*Commands to run: 1*' -or
        $review.Message -match 'echo|Sample|\.exe') { throw 'Expected a private, cancelable live recovery warning.' }
}

function Select-RecoveryRow($list, $index) {
    $list.SelectedItems.Clear()
    $list.Items[$index].Selected = $true
}

function Invoke-RecoveryEditor($button, $original, $replacement, [switch]$Cancel) {
    $trial.Original = $original
    $trial.Replacement = $replacement
    $trial.Cancel = $Cancel.IsPresent
    $trial.Step = 'Editor'
    $button.PerformClick()
    if ($trial.Error) { throw $trial.Error }
    if ($trial.Step -ne 'Return') { throw 'Recovery editor did not open.' }
}

$probe.Add_Tick({
    try {
        if ($startupOptions.Folder -ne (Join-Path $sandbox 'Startup') -or $settingsPath -ne $fixture) { throw 'Expected isolated Settings profile.' }
        if ($trial.Step -eq 'Editor') {
            $window = [Windows.Forms.Application]::OpenForms['RecoveryEditor']
            $field = $window.Controls.Find('RecoveryValue',$true)[0]
            $ok = $window.Controls.Find('ConfirmRecovery',$true)[0]
            if (!$field.AccessibleName -or $field.Text -cne $trial.Original -or !$ok -or !$window.CancelButton) {
                throw 'Unexpected editor value or inaccessible dialog controls.'
            }
            $field.Text = $trial.Replacement
            $trial.Step = 'Return'
            if ($trial.Cancel) { $window.CancelButton.PerformClick() } else { $ok.PerformClick() }
            return
        }
        if ($trial.Step -eq 'Discard' -and $dialog.Text -eq 'Unsaved changes') {
            $trial.Step = 'Return'
            $dismiss.PerformClick()
            return
        }
        if ($trial.Step -ne 'Start') { throw 'Unexpected Settings dialog.' }
        $trial.Step = 'Return'
        if ($tabs.TabPages[2] -ne $recovery -or $recovery.Text -cne 'Recovery response') {
            throw 'Recovery response must follow Failure response.'
        }
        $tabs.SelectedTab = $recovery
        foreach ($list in $recoveryApps,$recoveryCommands) {
            if (!$list.Visible -or !$list.AccessibleName -or !$list.TabStop -or !$list.CheckBoxes -or $list.Items.Count) {
                throw 'Expected empty, keyboard-accessible recovery lists.'
            }
        }
        if (!$recoveryDryRun.Checked -or !$dryRun.Checked) { throw 'Expected dry run by default.' }
        $recoveryDryRun.Checked = $false
        if ($dryRun.Checked) { throw 'Recovery dry run did not update Failure response.' }
        $dryRun.Checked = $true
        if (!$recoveryDryRun.Checked) { throw 'Failure dry run did not update Recovery response.' }

        # Replace only the native picker, leaving the actual button handlers in place.
        function script:Get-RecoveryAppFiles { $trial.Files }
        $addRecoveryApp.PerformClick()
        if ($recoveryApps.Items.Count) { throw 'Canceled file selection added an app.' }
        $trial.Files = $sampleApps[0..1]
        $addRecoveryApp.PerformClick()
        if ($recoveryApps.Items.Count -ne 2 -or $recoveryApps.CheckedItems.Count -ne 2) {
            throw 'Multiple file selection did not add both apps.'
        }
        $addRecoveryApp.PerformClick()
        if ($recoveryApps.Items.Count -ne 2) { throw 'Duplicate recovery apps were added.' }
        Select-RecoveryRow $recoveryApps 0
        $recoveryApps.Items[0].Checked = $false
        Invoke-RecoveryEditor $editRecoveryApp $sampleApps[0] $sampleApps[2] -Cancel
        Invoke-RecoveryEditor $editRecoveryApp $sampleApps[0] $sampleApps[2]
        Invoke-RecoveryEditor $addRecoveryCommand '' $sampleCommands[0] -Cancel
        if ($recoveryCommands.Items.Count) { throw 'Cancel added a command.' }
        foreach ($sample in $sampleCommands[0..1]) { Invoke-RecoveryEditor $addRecoveryCommand '' $sample }
        if ($recoveryCommands.Items.Count -ne 2 -or $recoveryCommands.CheckedItems.Count -ne 2) {
            throw 'Adding two commands did not enable both.'
        }
        Select-RecoveryRow $recoveryCommands 0
        $recoveryCommands.Items[0].Checked = $false
        Invoke-RecoveryEditor $editRecoveryCommand $sampleCommands[0] $sampleCommands[2]
        Test-RecoveryConfirmation
        $tabs.SelectedTab = $monitor
        $apply.PerformClick()
        $stored = Read-WatchdogSettings
        if (!$stored.DRY_RUN -or $stored.RECOVERY_APPS.Count -ne 2 -or $stored.RECOVERY_COMMANDS.Count -ne 2 -or
            $stored.RECOVERY_APPS[0].Value -cne $sampleApps[2] -or $stored.RECOVERY_APPS[1].Value -cne $sampleApps[1] -or
            $stored.RECOVERY_COMMANDS[0].Value -cne $sampleCommands[2] -or $stored.RECOVERY_COMMANDS[1].Value -cne $sampleCommands[1]) {
            throw 'Apply from Monitoring lost recovery edits.'
        }
        $before = [IO.File]::ReadAllText($fixture)
        $tabs.SelectedTab = $recovery
        $reset.PerformClick()
        if ($recoveryApps.Items.Count -or $recoveryCommands.Items.Count -or [IO.File]::ReadAllText($fixture) -cne $before) {
            throw 'Restore defaults must clear both lists without writing them.'
        }
        Set-FormValues $stored
        foreach ($list in $recoveryApps,$recoveryCommands) {
            if ($list.Items.Count -ne 2 -or $list.Items[0].Checked -or !$list.Items[1].Checked) {
                throw 'Editing, applying or reloading changed enabled states.'
            }
        }
        if ($recoveryApps.Items[0].Text -cne $sampleApps[2] -or $recoveryCommands.Items[0].Text -cne $sampleCommands[2]) {
            throw 'Reloaded recovery entries did not show the full edited values.'
        }
        $recoveryCommands.Items[1].Checked = $false
        $trial.Step = 'Discard'
        $reset.PerformClick()
        if ($trial.Step -ne 'Return' -or $recoveryCommands.Items.Count -ne 2 -or $recoveryCommands.Items[1].Checked) {
            throw 'Unsaved recovery check marks were not protected.'
        }
        Select-RecoveryRow $recoveryApps 1
        $removeRecoveryApp.PerformClick()
        Select-RecoveryRow $recoveryCommands 1
        $removeRecoveryCommand.PerformClick()
        $apply.PerformClick()
        $remaining = Read-WatchdogSettings
        if ($remaining.RECOVERY_APPS.Count -ne 1 -or $remaining.RECOVERY_COMMANDS.Count -ne 1 -or
            $remaining.RECOVERY_APPS[0].Value -cne $sampleApps[2] -or $remaining.RECOVERY_APPS[0].Enabled -or
            $remaining.RECOVERY_COMMANDS[0].Value -cne $sampleCommands[2] -or $remaining.RECOVERY_COMMANDS[0].Enabled) {
            throw 'Removal did not preserve just the disabled entries.'
        }
        $reset.PerformClick()
        $apply.PerformClick()
        $restored = Read-WatchdogSettings
        if ($restored.RECOVERY_APPS.Count -or $restored.RECOVERY_COMMANDS.Count) { throw 'Recovery defaults did not persist.' }
        $trial.Step = 'Done'
        $close.PerformClick()
    } catch {
        $trial.Error = $_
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
    if ($trial.Error) { throw $trial.Error }
    if ($trial.Step -ne 'Done') { throw 'Recovery editor test interrupted.' }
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
}
Write-Output 'PASS: recovery lists, shared dry run, add, cancel, edit, Apply, reload, unsaved edits, remove and reset.'
