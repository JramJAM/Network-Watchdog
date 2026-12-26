# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# This page edits data only. The monitor starts actions after a confirmed recovery.
function New-RecoveryList($caption, $description, $x) {
    Add-Section $recovery $caption $x 109
    $null = Add-Label $recovery $description $x 149 440 48
    $list = [Windows.Forms.ListView]@{
        Location = [Drawing.Point]::new($x, 204)
        Size = [Drawing.Size]::new(440, 202)
        AccessibleName = $caption
        AccessibleDescription = $description
        View = 'Details'
        HeaderStyle = 'None'
        CheckBoxes = $true
        FullRowSelect = $true
        HideSelection = $false
    }
    [void]$list.Columns.Add($caption, -2)
    $recovery.Controls.Add($list)
    $list.Add_ItemCheck({
        if ($this.Focused) { $status.Text = 'Recovery selection changed. Click Apply to save it.' }
    })
    return $list
}

function Update-RecoveryControls {
    $editRecoveryApp.Enabled = $recoveryApps.SelectedItems.Count -eq 1
    $removeRecoveryApp.Enabled = $recoveryApps.SelectedItems.Count -gt 0
    $editRecoveryCommand.Enabled = $recoveryCommands.SelectedItems.Count -eq 1
    $removeRecoveryCommand.Enabled = $recoveryCommands.SelectedItems.Count -gt 0
    foreach ($list in $recoveryApps,$recoveryCommands) {
        $list.Columns[0].Width = -1
        $list.Columns[0].Width = [Math]::Max($list.Columns[0].Width, $list.ClientSize.Width - 2)
    }
}

function Add-RecoveryRow($list, [string]$text, [bool]$enabled) {
    $row = [Windows.Forms.ListViewItem]::new($text)
    $row.Checked = $enabled
    [void]$list.Items.Add($row)
}

function Set-RecoveryRows($list, $entries) {
    $list.BeginUpdate()
    try {
        $list.Items.Clear()
        foreach ($entry in $entries) { Add-RecoveryRow $list $entry.Value $entry.Enabled }
    } finally { $list.EndUpdate() }
}

function Get-RecoveryRows($list) {
    foreach ($row in $list.Items) {
        [ordered]@{ Value = $row.Text; Enabled = $row.Checked }
    }
}

function Get-RecoveryAppFiles([switch]$Single) {
    $picker = [Windows.Forms.OpenFileDialog]@{
        Title = 'Choose apps to open on recovery'
        Filter = 'Applications (*.exe)|*.exe'
        Multiselect = !$Single
        RestoreDirectory = $true
        CheckFileExists = $true
    }
    try {
        if ($picker.ShowDialog([Windows.Forms.Form]::ActiveForm) -eq 'OK') { $picker.FileNames }
    } finally { $picker.Dispose() }
}

function Add-RecoveryApps {
    $files = @(Get-RecoveryAppFiles)
    if (!$files.Count) { return }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($row in $recoveryApps.Items) { [void]$seen.Add($row.Text) }
    $added = 0
    foreach ($file in $files) {
        try {
            $null = ConvertTo-WatchdogRecoveryEntries @(@{ Value = $file; Enabled = $true }) App
        } catch { continue }
        if (!$seen.Add($file)) { continue }
        Add-RecoveryRow $recoveryApps $file $true
        $added++
    }
    Update-RecoveryControls
    $status.Text = if ($added -eq $files.Count) { 'Recovery apps added. Click Apply to save.' }
        else { "Added $added of $($files.Count) apps. Skipped duplicates or invalid paths. Click Apply to save." }
}

function Show-RecoveryEditor($list, $item) {
    $isApp = $list -eq $recoveryApps
    $kind = if ($isApp) { 'App' } else { 'Command' }
    $action = if ($item) { 'Update' } else { 'Add' }
    $caption = if ($isApp) { 'Full path to the .exe file' } else { 'Command Prompt command' }
    $dialog = [Windows.Forms.Form]@{
        Name = 'RecoveryEditor'
        Text = "$action recovery " + $kind.ToLowerInvariant()
        StartPosition = 'CenterParent'
        FormBorderStyle = 'FixedDialog'
        MaximizeBox = $false
        MinimizeBox = $false
        ClientSize = [Drawing.Size]::new(580, 246)
        AutoScaleMode = 'None'
    }
    try {
        $null = Add-Label $dialog $caption 16 16 548 24
        $field = Add-TextBox $dialog $caption 16 44 548 76
        $field.Name = 'RecoveryValue'
        if ($item) { $field.Text = $item.Text }
        $hint = if ($isApp) { 'Use a full drive path without quotes. To pass arguments, add a command instead.' }
            else { 'Enter one trusted command for cmd.exe. Use full paths and quote paths with spaces. Commands are saved as plain text. Never include passwords or tokens.' }
        $null = Add-Label $dialog $hint 16 129 548 60
        $buttons = @($field)
        if ($isApp) {
            $browse = Add-Button $dialog 'Browse...' 16 198 110
            $browse.Add_Click({
                $file = Get-RecoveryAppFiles -Single
                if ($file) { $field.Text = $file }
            })
            $buttons += $browse
        }
        $confirm = Add-Button $dialog $action 334 198 110
        $confirm.Name = 'ConfirmRecovery'
        $cancel = Add-Button $dialog 'Cancel' 454 198 110
        $cancel.DialogResult = 'Cancel'
        $dialog.AcceptButton = $confirm
        $dialog.CancelButton = $cancel
        $dialog.ActiveControl = $field
        Set-TabOrder ($buttons + @($confirm,$cancel))
        $confirm.Add_Click({
            $proposed = @(foreach ($row in $list.Items) {
                if ($row -ne $item) { @{ Value = $row.Text; Enabled = $row.Checked } }
            })
            $proposed += @{ Value = $field.Text; Enabled = $true }
            try { $null = ConvertTo-WatchdogRecoveryEntries $proposed $kind }
            catch {
                Show-SettingsError $_.Exception.Message
                [void]$field.Focus()
                return
            }
            $dialog.DialogResult = 'OK'
        })
        Initialize-DialogAppearance $dialog
        if ($dialog.ShowDialog($form) -ne 'OK') { return }
        if ($item) { $item.Text = $field.Text }
        else {
            Add-RecoveryRow $list $field.Text $true
            $item = $list.Items[$list.Items.Count - 1]
        }
        Update-RecoveryControls
        $item.EnsureVisible()
        $status.Text = 'Recovery action changed. Click Apply to save it.'
    } finally { $dialog.Dispose() }
}

function Remove-RecoveryRows($list) {
    foreach ($item in @($list.SelectedItems)) { $item.Remove() }
    Update-RecoveryControls
    $status.Text = 'Recovery actions removed. Click Apply to save the change.'
}

# Dot-source this function in Settings so the controls share the editor scope.
function Initialize-RecoveryPage {
    Add-Section $recovery 'When all hosts recover' 12 16 614
    $recoveryDryRun = Add-CheckBox $recovery 'Dry run (both responses)' 680 16
    $recoveryDryRun.Width = 252
    $recoveryDryRun.Add_CheckedChanged({ $dryRun.Checked = $recoveryDryRun.Checked })
    $dryRun.Add_CheckedChanged({ $recoveryDryRun.Checked = $dryRun.Checked })
    $null = Add-Label $recovery 'After a confirmed outage, checked actions run once when every monitored host replies in the same round. Dry run only logs the actions.' 12 56 920 48
    Add-Rule $recovery 472 108 1 354
    $recoveryApps = New-RecoveryList $editorActions[1].Label 'Choose one or more .exe files. Uncheck an app to keep it in the list without opening it.' 12
    $recoveryCommands = New-RecoveryList $editorActions[2].Label 'Add trusted Command Prompt commands, one per entry. Commands are saved as plain text.' 492
    $addRecoveryApp = Add-Button $recovery 'Add apps...' 12 421 160
    $editRecoveryApp = Add-Button $recovery 'Edit...' 182 421 130
    $removeRecoveryApp = Add-Button $recovery 'Remove' 322 421 130
    $addRecoveryCommand = Add-Button $recovery 'Add command...' 492 421 160
    $editRecoveryCommand = Add-Button $recovery 'Edit...' 662 421 130
    $removeRecoveryCommand = Add-Button $recovery 'Remove' 802 421 130
    $editRecoveryApp.AccessibleName = 'Edit recovery app'
    $editRecoveryCommand.AccessibleName = 'Edit recovery command'
    $removeRecoveryApp.AccessibleName = 'Remove selected recovery apps'
    $removeRecoveryCommand.AccessibleName = 'Remove selected recovery commands'
    $addRecoveryApp.Add_Click({ Add-RecoveryApps })
    $addRecoveryCommand.Add_Click({ Show-RecoveryEditor $recoveryCommands $null })
    $editRecoveryApp.Add_Click({ Show-RecoveryEditor $recoveryApps $recoveryApps.SelectedItems[0] })
    $editRecoveryCommand.Add_Click({ Show-RecoveryEditor $recoveryCommands $recoveryCommands.SelectedItems[0] })
    $removeRecoveryApp.Add_Click({ Remove-RecoveryRows $recoveryApps })
    $removeRecoveryCommand.Add_Click({ Remove-RecoveryRows $recoveryCommands })
    $recoveryApps.Add_SelectedIndexChanged({ Update-RecoveryControls })
    $recoveryCommands.Add_SelectedIndexChanged({ Update-RecoveryControls })
    Set-TabOrder @($recoveryDryRun,$recoveryApps,$addRecoveryApp,$editRecoveryApp,$removeRecoveryApp,
        $recoveryCommands,$addRecoveryCommand,$editRecoveryCommand,$removeRecoveryCommand)
}
