# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
#requires -Version 7.5
# Source the staged code without starting a monitor. Replace platform boundaries
# before constructing synthetic live settings. No network or external actions.
param([Parameter(Mandatory)][string]$App)
$ErrorActionPreference = 'Stop'
if (!$IsLinux) { throw 'Run with Linux PowerShell.' }
$env:XDG_CONFIG_HOME = [IO.Directory]::CreateTempSubdirectory('jam-watchdog-').FullName
$env:WATCHDOG_CHECK_ONLY = $null
$env:WATCHDOG_RETRY = $null
try {
    . (Join-Path $App 'runtime.ps1')
    . (Join-Path $App 'actions.ps1')
    if ($watchdogDirectory -cne (Join-Path $env:XDG_CONFIG_HOME 'NetworkWatchdog')) { throw 'Unexpected profile.' }
    $responseMarker = Join-Path $watchdogDirectory 'response.pending'
    $events = [Collections.Generic.List[string]]::new()
    $calls = [Collections.Generic.List[string]]::new()
    function Test-WatchdogReply($name) { return $name -in $answers }
    function Invoke-SessionAction($action) { $calls.Add($action); return $false }
    function Close-LinuxApp($image) { $calls.Add('Close'); return 0 }
    function Start-WatchdogRecoveryAction($kind,$value) {
        $calls.Add($kind)
        if ($kind -eq 'App') { throw 'Private synthetic error' }
    }
    function Clear-Host {}
    function Write-Host {}
    function Wait-WatchdogDelay {}
    function Assert-WatchdogWorker {}
    $env:WATCHDOG_TEST_MARKER = 'test'
    $info = New-WatchdogRecoveryStartInfo Command 'printf "%s" "test text"'
    if ($info.FileName -cne '/bin/sh' -or $info.ArgumentList.Count -ne 2 -or
        $info.ArgumentList[1] -cne 'printf "%s" "test text"' -or $info.Environment.ContainsKey('WATCHDOG_TEST_MARKER')) {
        throw 'Command quoting or environment changed.'
    }
    $defaults = Read-WatchdogSettings
    if (!$defaults.DRY_RUN -or $defaults.TARGETS -ne '127.0.0.1' -or $defaults.CLOSE_APPS.Count -or
        $defaults.REQUIRED_HOSTS -or $defaults.RECOVERY_APPS.Count -or $defaults.RECOVERY_COMMANDS.Count) {
        throw 'Unsafe Linux defaults.'
    }
    $defaults.TARGETS = 'one.invalid two.invalid'
    $defaults.REQUIRED_HOSTS = 'one.invalid'
    $defaults.FAILURE_RULE = 'Required'
    $defaults.MAX_FAILS = 1
    $defaults.CLOSE_APPS = @(@{ Image = 'Sample [1]'; Enabled = $true },@{ Image = 'sample [1]'; Enabled = $false })
    $defaults.RECOVERY_APPS = @(@{ Value = '/mock/Example app'; Enabled = $true })
    $defaults.RECOVERY_COMMANDS = @(@{ Value = 'example command'; Enabled = $true })
    foreach ($dry in $true,$false) {
        $defaults.DRY_RUN = $dry
        [IO.File]::WriteAllText($settingsPath, (ConvertTo-Json -InputObject $defaults -Depth 10))
        $state = Initialize-WatchdogWorker supervised
        if ($state.Settings.DRY_RUN -ne $dry) { throw 'Settings did not load.' }
        $answers = @()
        $interval = Invoke-WatchdogCheckStep $state supervised
        if (!$state.Countdown -or !$state.RecoveryPending -or $interval -ne 10) { throw 'Outage not armed.' }
        $answers = @('one.invalid')
        $null = Invoke-WatchdogCheckStep $state supervised
        if ($state.Responding -or !$state.RecoveryPending -or $state.Countdown) { throw 'Partial recovery failed.' }
        $answers += 'two.invalid'
        $null = Invoke-WatchdogCheckStep $state supervised
        $null = Invoke-WatchdogCheckStep $state supervised
        if ($state.RecoveryPending -or ($dry -and $calls.Count)) { throw 'Dry run or single-use recovery failed.' }
    }
    if (($calls -join ',') -cne 'Lock,Close,App,Command') { throw 'Unexpected action sequence.' }
    $state.Settings.SHUTDOWN_DELAY_MINUTES = 0
    $answers = @()
    $null = Invoke-WatchdogCheckStep $state supervised
    if (!$state.ShutdownExpired -or $calls[-1] -ne 'PowerOff') { throw 'Simulated deadline failed.' }
    $log = [IO.File]::ReadAllText($eventPath)
    if ($log -match 'Private synthetic|example command|mock/|\.invalid|sample \[' -or $log -notmatch 'Submitted recovery command #1') {
        throw 'Event privacy or recovery isolation failed.'
    }
    foreach ($invalid in 'relative', '/bad/../value', '/bad/','C:\Example\sample.exe') {
        $rejected = $false
        try { $null = ConvertTo-WatchdogRecoveryEntries @(@{ Value = $invalid; Enabled = $true }) App }
        catch { $rejected = $true }
        if (!$rejected) { throw 'Accepted invalid Linux recovery path.' }
    }
    'PASS: Linux dry run, shared outage rules, recovery, commands, simulated actions and event privacy.'
} finally {
    if ($env:XDG_CONFIG_HOME -match '^/tmp/jam-watchdog-[a-zA-Z0-9]+$') {
        [IO.Directory]::Delete($env:XDG_CONFIG_HOME, $true)
    }
}
