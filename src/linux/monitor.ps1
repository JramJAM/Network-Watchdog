# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
[CmdletBinding(DefaultParameterSetName='Help')]
param(
    [Parameter(Mandatory,ParameterSetName='Monitor')][switch]$Monitor,
    [Parameter(Mandatory,ParameterSetName='Check')][switch]$Check,
    [Parameter(Mandatory,ParameterSetName='Stop')][switch]$Stop
)
if ($PSCmdlet.ParameterSetName -eq 'Help') { exit 2 }
if ($Check.IsPresent -ne ($env:WATCHDOG_CHECK_ONLY -eq '1')) { exit 2 }
. (Join-Path $PSScriptRoot 'runtime.ps1')
. (Join-Path $PSScriptRoot 'actions.ps1')
$stopFile = Join-Path $watchdogDirectory 'stop.request'
$responseMarker = Join-Path $watchdogDirectory 'response.pending'

function Assert-WatchdogWorker {
    if ([IO.File]::Exists($stopFile)) {
        Write-WatchdogEvent 'Monitoring stopped. Any Watchdog countdown has ended.'
        exit 0
    }
}
function Wait-WatchdogDelay([int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i++) {
        Assert-WatchdogWorker
        Start-Sleep -Seconds 1
    }
}
# A login task has no console. Do not clear an interactive user's terminal.
function Clear-Host {}

if ($Stop) {
    [IO.File]::WriteAllText($stopFile, 'stop')
    return
}
try { $owner = Enter-WatchdogGate 'Monitor' 0 }
catch { throw 'Another monitor is active or the profile is unavailable.' }
try {
    [IO.File]::Delete($stopFile)
    $gate = Enter-WatchdogGate 'Startup' 5000
    try { $snapshot = Initialize-WatchdogWorker snapshot }
    finally { Exit-WatchdogGate $gate }
    if ($Check -and (!$snapshot.Settings.DRY_RUN -or $snapshot.Settings.TARGETS -ne '127.0.0.1')) {
        throw 'Unsafe check defaults.'
    }
    if (!$Check -and !(Test-WatchdogReply '127.0.0.1')) {
        Write-WatchdogEvent 'Loopback unavailable. Check ping permissions before starting the monitor.'
        exit 1
    }
    $state = Initialize-WatchdogWorker supervised $snapshot
    do {
        Assert-WatchdogWorker
        $interval = Invoke-WatchdogCheckStep $state supervised
        if (!$state.Responding) { [IO.File]::Delete($responseMarker) }
        if ($Check) {
            if ($state.Failures['127.0.0.1'] -ne 0) { throw 'Loopback failed.' }
            'PASS: isolated Linux loopback check.'
            break
        }
        Wait-WatchdogDelay $interval
    } while ($true)
} finally {
    [IO.File]::Delete($responseMarker)
    Exit-WatchdogGate $owner
}
