# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Session and power requests use logind/systemd, never synthetic input or sudo.
function Invoke-SessionAction([ValidateSet('Lock','PowerOff')]$action) {
    if ($checkOnly) { throw 'Live actions are unavailable in a check.' }
    $program, $arguments = if ($action -eq 'Lock') {
        '/usr/bin/loginctl', '--no-ask-password lock-session'
    } else { '/usr/bin/systemctl', '--no-ask-password poweroff' }
    $info = [Diagnostics.ProcessStartInfo]::new($program, $arguments)
    $info.UseShellExecute = $false
    $process = $null
    try {
        $process = [Diagnostics.Process]::Start($info)
        return $process.WaitForExit(10000) -and $process.ExitCode -eq 0
    } catch { return $false }
    finally { if ($process) { $process.Dispose() } }
}

function Close-LinuxApp($image) {
    if ($checkOnly) { throw 'Live actions are unavailable in a check.' }
    (ConvertTo-Json -InputObject $image -Compress) |
        & /usr/bin/python3 -I -B (Join-Path $PSScriptRoot 'processes.py') --close 2>$null
    return $LASTEXITCODE
}

function Invoke-WatchdogResponse($Settings) {
    if ($Settings.LOCK_WORKSTATION) {
        Assert-WatchdogWorker
        if ($Settings.DRY_RUN) { Write-WatchdogEvent 'Dry run: would lock the workstation.' }
        elseif (Invoke-SessionAction Lock) { Write-WatchdogEvent 'Requested workstation lock.' }
        else { Write-WatchdogEvent 'Could not request a lock. Check desktop lock and logind support.' }
    }
    $index = 0
    foreach ($entry in $Settings.CLOSE_APPS) {
        $index++
        if (!$entry.Enabled) { continue }
        Assert-WatchdogWorker
        if ($Settings.DRY_RUN) { Write-WatchdogEvent "Dry run: would force-close app #$index." }
        else {
            switch (Close-LinuxApp $entry.Image) {
                0 { Write-WatchdogEvent "Force-closed app #$index." }
                3 { Write-WatchdogEvent "No matching instance of app #$index." }
                default { Write-WatchdogEvent "Could not close all instances of app #$index." }
            }
        }
    }
}

# Hold our own monotonic countdown. Never cancel another program's shutdown.
function Initialize-WatchdogShutdown {}
function Start-WatchdogShutdown($seconds, $minutes) {
    Write-WatchdogEvent "Started a Watchdog power-off countdown of $minutes minutes."
    return @{ Pending = $true; Timed = $true }
}
function Stop-WatchdogShutdown {
    Write-WatchdogEvent 'Hosts recovered. Canceled the Watchdog power-off countdown.'
    return $true
}
function Complete-WatchdogShutdown {
    Assert-WatchdogWorker
    if (Invoke-SessionAction PowerOff) {
        Write-WatchdogEvent 'Shutdown deadline reached. Power off requested.'
        exit 0
    }
    Write-WatchdogEvent 'Could not confirm power off. Check system permissions. Monitoring continues.'
    $State.ShutdownExpired = $true
    $State.Deadline = $null
}
