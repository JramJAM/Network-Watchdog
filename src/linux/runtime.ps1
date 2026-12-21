# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Native PowerShell 7 host for the portable definitions from the Startup launcher.
param([ValidateSet('schema','validate','hosts','themes','monitor','check')][string]$Operation)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. (Join-Path $PSScriptRoot 'shared.ps1')
$shutdownAction = 'power-off'

function ConvertTo-WatchdogApps($Apps) {
    if ($Apps -isnot [array]) { throw 'The apps to close must be a list.' }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($app in $Apps) {
        $image = $app.Image
        if ($image -isnot [string] -or !$image -or $image -cne $image.Trim() -or
            $image -match '[/\p{C}]' -or $image -in '.', '..' -or
            [Text.Encoding]::UTF8.GetByteCount($image) -gt 255 -or $app.Enabled -isnot [bool]) {
            throw 'Enter an executable file name without a directory and choose its checked state.'
        }
        if (!$seen.Add($image)) { throw 'Each executable name can appear only once.' }
        [ordered]@{ Image = $image; Enabled = $app.Enabled }
    }
}

function Read-WatchdogSettings {
    if ($null -eq $document) { return ConvertTo-WatchdogSettings $watchdogDefaults }
    $settings = ConvertTo-WatchdogSettings $document
    if (!$settings.DRY_RUN) {
        $capabilities = & /usr/bin/python3 -I -B $actions capabilities | ConvertFrom-Json
        if ($LASTEXITCODE -or ($settings.LOCK_WORKSTATION -and !$capabilities.lock) -or
            ($settings.SCHEDULE_SHUTDOWN -and !$capabilities.shutdown) -or
            (($settings.CLOSE_APPS | Where-Object Enabled) -and !$capabilities.apps)) {
            Write-WatchdogEvent 'Selected live actions unavailable in this session. Using dry run.'
            $settings.DRY_RUN = $true
        }
    }
    return $settings
}

function Enter-WatchdogGate($name, $timeout) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        try {
            return [IO.File]::Open((Join-Path $watchdogDirectory "$name.lock"),
                [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
        } catch [IO.IOException] {
            if ($timer.ElapsedMilliseconds -ge $timeout) { throw }
            Start-Sleep -Milliseconds 50
        }
    }
}
function Exit-WatchdogGate($gate) { $gate.Dispose() }

function Assert-WatchdogWorker {
    if ($parentProcess.HasExited -or [IO.File]::Exists($stopPath)) {
        Write-WatchdogEvent 'Monitoring stopped. Any Watchdog countdown was discarded.'
        exit 0
    }
}
function Wait-WatchdogDelay([int]$Seconds) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        Assert-WatchdogWorker
        $ms = 1000 * $Seconds - $timer.ElapsedMilliseconds
        if ($ms -gt 0) { Start-Sleep -Milliseconds ([Math]::Min(1000L, $ms)) }
    } while ($ms -gt 0)
}

function Test-WatchdogReply([string]$Name) {
    Assert-WatchdogWorker
    $Name | & /usr/bin/python3 -I -B (Join-Path $PSScriptRoot 'probe.py')
    if ($LASTEXITCODE -notin 0,1) { throw 'Probe unavailable.' }
    return $LASTEXITCODE -eq 0
}

function Invoke-WatchdogResponse($Settings) {
    if ($Settings.LOCK_WORKSTATION) {
        if ($Settings.DRY_RUN) { Write-WatchdogEvent 'Dry run: would lock the session.' }
        else {
            Assert-WatchdogWorker
            & /usr/bin/python3 -I -B $actions lock
            if ($LASTEXITCODE) { Write-WatchdogEvent 'Could not request the session lock.' }
            else { Write-WatchdogEvent 'Requested session lock.' }
        }
    }
    $position = 0
    $positions = @()
    $images = @()
    foreach ($app in $Settings.CLOSE_APPS) {
        $position++
        if (!$app.Enabled) { continue }
        if ($Settings.DRY_RUN) { Write-WatchdogEvent "Dry run: would request closing app #$position." }
        else {
            $positions += $position
            $images += $app.Image
        }
    }
    if (!$images.Count) { return }
    Assert-WatchdogWorker
    $counts = ConvertTo-Json -InputObject $images -Compress |
        & /usr/bin/python3 -I -B $actions apps | ConvertFrom-Json -NoEnumerate
    if ($LASTEXITCODE -or $counts.Count -ne $images.Count) {
        Write-WatchdogEvent 'Could not verify app close requests.'
        return
    }
    for ($i = 0; $i -lt $counts.Count; $i++) {
        if ($counts[$i] -lt 0) { Write-WatchdogEvent "Could not close app #$($positions[$i])." }
        else { Write-WatchdogEvent "App #$($positions[$i]): $($counts[$i]) close request(s) sent." }
    }
}

# A Linux countdown belongs only to this process. Never cancel another
# administrator's scheduled shutdown, including at monitor startup.
function Initialize-WatchdogShutdown {}
function Start-WatchdogShutdown($seconds, $minutes) {
    Write-WatchdogEvent "Started a Watchdog power-off countdown of $minutes minutes."
    return @{ Pending = $true; Timed = $true }
}
function Stop-WatchdogShutdown {
    Write-WatchdogEvent 'Hosts recovered. Canceled the Watchdog countdown.'
    return $true
}
function Complete-WatchdogShutdown {
    Assert-WatchdogWorker
    & /usr/bin/python3 -I -B $actions shutdown
    if ($LASTEXITCODE) {
        Write-WatchdogEvent 'Power-off request failed or was denied. Monitoring stopped.'
        exit 1
    }
    Write-WatchdogEvent 'Power-off requested. Monitoring stopped.'
    exit 0
}
function Clear-Host {} # Preserve terminal scrollback. Autostart may have no terminal.

function Start-LinuxMonitor {
    $state = Initialize-WatchdogWorker supervised
    while ($true) {
        $delay = Invoke-WatchdogCheckStep $state supervised
        if ($checkOnly) {
            if (!$state.Settings.DRY_RUN -or $state.Failures['127.0.0.1'] -ne 0) {
                throw 'Loopback did not reply.'
            }
            Write-Host 'PASS: isolated Linux dry-run loopback check.'
            return
        }
        if (!$state.Responding) { [IO.File]::Delete($responseMarker) }
        Write-Host "Next check in $delay seconds."
        Wait-WatchdogDelay $delay
    }
}

try {
    $text = [Console]::In.ReadToEnd()
    if ($Operation -in 'monitor','check') {
        $checkOnly = $Operation -eq 'check'
        $watchdogDirectory = $env:JAM_WATCHDOG_DATA
        $parentProcess = [Diagnostics.Process]::GetProcessById([int]$env:JAM_WATCHDOG_PARENT)
        $eventPath = Join-Path $watchdogDirectory 'watchdog-events.log'
        $responseMarker = Join-Path $watchdogDirectory 'response.pending'
        $stopPath = Join-Path $watchdogDirectory 'stop.flag'
        $actions = Join-Path $PSScriptRoot 'actions.py'
        $document = ConvertFrom-Json -InputObject $text -AsHashtable -DateKind String -NoEnumerate
        Start-LinuxMonitor
    } else {
        $result = switch ($Operation) {
            schema {
                $values = ConvertFrom-Json -InputObject $text -AsHashtable -DateKind String -NoEnumerate
                $saved = $null
                if ($values -is [Collections.IDictionary]) {
                    try { $saved = ConvertTo-WatchdogSettings $values } catch { $saved = $null }
                }
                @{ defaults = $watchdogDefaults; rules = $failureRules; numbers = $watchdogNumbers; saved = $saved }
            }
            validate {
                $values = ConvertFrom-Json -InputObject $text -AsHashtable -DateKind String -NoEnumerate
                if ($values -isnot [Collections.IDictionary]) { throw 'Expected a settings object.' }
                ConvertTo-WatchdogSettings $values
            }
            hosts { @{ names = @(ConvertTo-WatchdogHosts $text) } }
            themes {
                $themes = ConvertFrom-WatchdogThemeJson $text
                @{ themes = @($themes.psbase.Values | ForEach-Object { $_.Source }) }
            }
        }
        ConvertTo-Json -InputObject $result -Depth 15 -Compress
    }
} catch {
    if ($Operation -in 'monitor','check') {
        if ($eventPath) { Write-WatchdogEvent 'Monitor error. Check ping permissions, names and storage. No automatic response to internal errors.' }
        [Console]::Error.WriteLine('Watchdog stopped. Check ping permissions, names and storage.')
    } else {
        # Only validation diagnostics travel back to the local editor.
        ConvertTo-Json -InputObject @{ error = $_.Exception.Message } -Compress
    }
    exit 1
}
