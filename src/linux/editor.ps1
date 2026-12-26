# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# No HTTP service, command evaluation or action runner in the settings channel.
. (Join-Path $PSScriptRoot 'runtime.ps1')
. (Join-Path $PSScriptRoot 'watchdog-editor.ps1')
. (Join-Path $PSScriptRoot 'watchdog-theme-library.ps1')
. (Join-Path $PSScriptRoot 'startup.ps1')
$themeLibraryPath = Join-Path $watchdogDirectory 'themes.local.json'
$appearancePath = Join-Path $watchdogDirectory 'appearance.txt'
$editorState = @{ Revision = $null; Recover = $false; Extra = @{}; HistoryDays = 7 }
$mode = 'System'

function Read-EditorEvents([bool]$opening) {
    $gate = $null
    try {
        if ($opening) { $gate = Enter-WatchdogGate 'Events' 150 }
        $history = [WatchdogAppearance.EventHistory]::new(
            $watchdogDirectory, [DateTimeOffset]::Now, $editorState.HistoryDays, $opening)
        if ($history.Pending) { $editorState.HistoryError = $true }
        $history.Entries
    } catch { $editorState.HistoryError = $true }
    finally { if ($gate) { Exit-WatchdogGate $gate } }
}

function Open-Editor {
    Add-Type -Path (Join-Path $PSScriptRoot 'watchdog-history.cs')
    Initialize-ThemeLibrary
    if ([IO.File]::Exists($appearancePath)) {
        $choice = [IO.File]::ReadAllText($appearancePath).Trim()
        if ($choice -cin 'Light','Dark' -or $script:palettes.Contains($choice)) { $script:mode = $choice }
    }
    $status = 'Apply saves all tabs and enables Watchdog at desktop sign-in.'
    try {
        $editorState.Revision = Get-SettingsRevision
        $values = Read-WatchdogSettings
        $editorState.Recover = $script:legacyAppSelection
        $editorState.Extra = $script:watchdogExtraSettings
        if ($script:missingAppGroups) { $status = 'Older app groups unavailable. Review the dry-run settings.' }
    } catch {
        $values = ConvertTo-WatchdogSettings $watchdogDefaults
        $editorState.Recover = $true
        $status = 'Unreadable settings. Review dry-run defaults and Apply to repair with a backup.'
    }
    $editorState.HistoryDays = $values.HISTORY_DAYS
    $events = @(Read-EditorEvents (!$checkOnly -and !$editorState.Recover))
    if ($editorState.HistoryError) { $status += ' Some history could not be read or cleaned.' }
    if ($script:libraryError) { $status += ' Check the local themes file.' }
    try { $startup = $null -ne (Get-StartupText) }
    catch { $startup = $false; $status += ' Cannot verify the Startup entry. It will be preserved.' }
    $editorState.Open = $true
    return @{
        values = $values; defaults = $watchdogDefaults; numbers = $watchdogNumbers
        rules = $failureRules; tabs = $editorTabs; hints = $ruleHints
        actions = $editorActions; labels = $editorLabels; startup = $startup
        status = $status; events = $events; mode = $script:mode
        themes = @($script:palettes.psbase.Values | ForEach-Object Source)
    }
}

function Invoke-EditorRequest($request) {
    $op = $request.op
    if ($op -ceq 'probe') {
        $names = @(ConvertTo-WatchdogHosts $request.name)
        if ($names.Count -ne 1 -or ($checkOnly -and $names[0] -ne '127.0.0.1')) { throw 'Invalid probe.' }
        $result = if (Test-WatchdogReply $names[0]) { "Reply from $($names[0])." } else { 'No reply or name could not be resolved.' }
        return @{ result = $result }
    }
    if (!$editorState.Open -and $op -ceq 'open') { return Open-Editor }
    if (!$editorState.Open -or $checkOnly) { throw 'Editor unavailable.' }
    switch -CaseSensitive ($op) {
        'license' { return @{ text = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'LICENSE')) } }
        'history' {
            $editorState.HistoryError = $false
            $events = @(Read-EditorEvents $false)
            if ($editorState.HistoryError) { return @{ error = 'Could not read event history. Try refreshing.' } }
            return @{ events = $events }
        }
        'hosts' { return @{ names = @(ConvertTo-WatchdogHosts $request.text) } }
        'processes' {
            $names = @(& /usr/bin/python3 -I -B (Join-Path $PSScriptRoot 'processes.py') --list)
            if ($LASTEXITCODE) { throw 'Process picker unavailable.' }
            return @{ names = $names }
        }
        'disable' {
            Set-LinuxStartup -Disable
            return @{ startup = $false; status = 'Startup disabled. Current monitoring and edits are unchanged.' }
        }
        { $_ -cin 'validate','apply' } {
            $values = ConvertTo-WatchdogSettings $request.values
            $review = ConvertTo-Json -InputObject $values -Depth 10 -Compress
            if ($op -ceq 'validate') {
                $editorState.Review = $review
                return @{ warnings = @(Get-WatchdogWarnings $values) }
            }
            if ($editorState.Review -cne $review) { throw 'Review settings before applying.' }
            $editorState.Review = $null
            $stored = [ordered]@{}
            Merge-AdditionalFields $stored $values
            Merge-AdditionalFields $stored $editorState.Extra
            $stored.CLOSE_APPS = @(foreach ($entry in $values.CLOSE_APPS) {
                $row = [ordered]@{ Image = $entry.Image; Enabled = $entry.Enabled }
                Merge-AdditionalFields $row $script:watchdogAppExtras[$entry.Image]
                $row
            })
            Set-LinuxStartup $stored
            $editorState.Recover = $false
            $editorState.HistoryDays = $values.HISTORY_DAYS
            return @{ startup = $true; values = $values; events = @(Read-EditorEvents $false)
                      status = 'Applied for the next start. Current monitoring is unchanged.' }
        }
        'mode' {
            if ($request.mode -cnotin 'Light','Dark','System' -and !$script:palettes.Contains($request.mode)) {
                throw 'Unknown appearance.'
            }
            Write-SettingsFile $appearancePath $request.mode
            $script:mode = $request.mode
            return @{ mode = $script:mode }
        }
        { $_ -cin 'themes','import' } {
            $json = ConvertTo-Json -InputObject @{ schemaVersion = 2; themes = $request.themes } -Depth 10
            $pending = ConvertFrom-WatchdogThemeJson $json
            if ($op -ceq 'import') {
                $skipped = Import-ThemeFiles $pending $request.paths
                return @{ themes = @($pending.psbase.Values | ForEach-Object Source); skipped = $skipped }
            }
            Save-ThemeLibrary $pending
            if ($script:mode -cnotin 'Light','Dark','System' -and !$pending.Contains($script:mode)) {
                Write-SettingsFile $appearancePath 'System'
                $script:mode = 'System'
            }
            return @{ themes = @($pending.psbase.Values | ForEach-Object Source); mode = $script:mode }
        }
        default { throw 'Unknown operation.' }
    }
}

while ($null -ne ($line = [Console]::ReadLine())) {
    $request = $null
    try {
        $request = ConvertFrom-Json -InputObject $line -AsHashtable -DateKind String
        $response = Invoke-EditorRequest $request
        $json = ConvertTo-Json -InputObject $response -Depth 50 -Compress -WarningAction Stop
    } catch {
        # File and process exceptions can contain private paths or command text.
        $validationError = $_.Exception.Message
        $message = switch ($request.op) {
            { $_ -in 'hosts','validate' } { $validationError; break }
            { $_ -in 'apply','disable' } { 'Check for external edits, an unrecognized Startup entry or missing permissions. Reopen Settings and retry.'; break }
            { $_ -in 'import','themes' } { 'Check the version 2 theme files and reopen Settings if the library changed.'; break }
            default { 'Could not complete the operation. Check the installation and profile permissions.' }
        }
        $json = ConvertTo-Json -InputObject @{ error = $message } -Compress
    }
    [Console]::WriteLine($json)
}
