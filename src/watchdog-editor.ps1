# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# One editor model for native Windows Forms and GTK controls.
$watchdogDefaults.HISTORY_DAYS = 7
$watchdogNumbers += @{ Key = 'HISTORY_DAYS'; Label = 'Days to keep'; Min = 1; Max = 9999 }
foreach ($field in $watchdogNumbers) {
    $field.Page = if ($field.Key -eq 'HISTORY_DAYS') { 3 }
        elseif ($field.Key -in 'COUNTDOWN_INTERVAL','SHUTDOWN_DELAY_MINUTES') { 1 }
        else { 0 }
}
$editorTabs = @('Monitoring','Failure response','Recovery response','Event history')
$editorLabels = @{
    DRY_RUN = 'Dry run'
    LOCK_WORKSTATION = 'Lock the workstation'
    SCHEDULE_SHUTDOWN = 'Schedule a forced shutdown'
}
$editorActions = @(
    @{ Key = 'CLOSE_APPS'; Label = 'Apps to force-close'; Field = 'Image' }
    @{ Key = 'RECOVERY_APPS'; Label = 'Apps to open'; Field = 'Value' }
    @{ Key = 'RECOVERY_COMMANDS'; Label = 'Commands to run'; Field = 'Value' }
)
$ruleHints = @{}
foreach ($rule in $failureRules.Keys) {
    $ruleHints[$rule] = if ($rule -eq 'Required') {
        'All required hosts must reply in one round to clear a failure.'
    } else {
        'All monitored hosts must reply in one round to clear a failure.'
    }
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

function Merge-AdditionalFields($values, $additional) {
    if ($null -eq $additional) { return }
    foreach ($field in $additional.GetEnumerator()) {
        if (!$values.Contains($field.Key)) { $values[$field.Key] = $field.Value }
    }
}

function Get-WatchdogWarnings($values) {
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
            if ($IsLinux) {
                $warnings += 'The next monitor will run live. Unsaved work may be lost.'
            } else {
                $warnings += 'The next monitor will run live. Closing its window can trigger the following failure actions immediately. Unsaved work may be lost.'
            }
            if ($values.LOCK_WORKSTATION) { $warnings += 'Lock the workstation.' }
            if ($values.SCHEDULE_SHUTDOWN) {
                $delay = if ($values.SHUTDOWN_DELAY_MINUTES) { "after $($values.SHUTDOWN_DELAY_MINUTES) minutes" } else { 'immediately' }
                if ($IsLinux) { $warnings += "Request power off $delay. Stop Watchdog to cancel its countdown." }
                else { $warnings += "Force shutdown $delay. At startup the monitor can also cancel a pending Windows shutdown." }
            }
            if ($images.Count) { $warnings += "Force-close every matching instance of " + ($images -join ', ') }
        }
    }
    if (!$warnings.Count) { return }
    if ($IsLinux) { $warnings += 'Apply saves and enables desktop startup. Current monitoring continues unchanged.' }
    else { $warnings += 'Apply saves these settings and installs Watchdog for your next Windows sign-in. Current monitoring continues unchanged.' }
    return $warnings
}
