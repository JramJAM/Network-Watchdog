# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Run the same portable rule and state-machine tests on Windows PowerShell
# and Linux pwsh. No monitor, files, commands or actual probes are started.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$source = [IO.File]::ReadAllText((Join-Path $root 'JAM Network Watchdog.bat'))
foreach ($section in 'DEFAULTS','VALIDATION','PROBES','MONITOR') {
    $block = [regex]::Match($source, "(?ms)^# BEGIN PORTABLE $section\r?\n(.*?)^# END PORTABLE $section\r?$")
    if (!$block.Success) { throw "Missing $section" }
    . ([scriptblock]::Create($block.Groups[1].Value))
}
function Write-WatchdogEvent($message) { $events.Add($message) }
function Assert-WatchdogWorker {}
function Clear-Host {}
function Wait-WatchdogDelay($seconds) { $waits.Add($seconds) }
function Test-WatchdogReply($name) { return $name -in $answers }
function ConvertTo-WatchdogApps($apps) { if ($apps.Count) { throw 'Unexpected app.' } }
function Read-WatchdogSettings { ConvertTo-WatchdogSettings $profileData }
function Invoke-WatchdogResponse($settings) {
    if (!$settings.DRY_RUN) { throw 'Expected dry run.' }
    $events.Add('Respond')
}

$checkOnly = $false
$events = [Collections.Generic.List[string]]::new()
$waits = [Collections.Generic.List[int]]::new()
$profileData = ConvertTo-WatchdogSettings $watchdogDefaults
if (!$profileData.DRY_RUN -or $profileData.TARGETS -ne '127.0.0.1' -or $profileData.CLOSE_APPS.Count -or
    $profileData.REQUIRED_HOSTS) { throw 'Unsafe defaults.' }
$first = 'one.invalid'
$second = 'two.invalid'
$profileData.TARGETS = "$first $second"
$profileData.REQUIRED_HOSTS = $second
$profileData.MAX_FAILS = 2
foreach ($rule in 'Any','All','Required') {
    $profileData.FAILURE_RULE = $rule
    $events.Clear()
    $waits.Clear()
    $state = Initialize-WatchdogWorker supervised
    if ($waits.Count -ne 1 -or $waits[0] -ne $profileData.STARTUP_GRACE_SECONDS) { throw 'Grace period lost.' }
    $answers = @($second)
    $delay = Invoke-WatchdogCheckStep $state supervised
    if ($delay -ne 60 -or $state.Responding -or $waits[1] -ne $profileData.HOST_PING_DELAY) { throw 'Early failure.' }
    $null = Invoke-WatchdogCheckStep $state supervised
    if ($state.Responding -ne ($rule -eq 'Any')) { throw "Incorrect $rule trigger." }
    $answers = @()
    $null = Invoke-WatchdogCheckStep $state supervised
    $delay = Invoke-WatchdogCheckStep $state supervised
    if ($delay -ne 10 -or !$state.Countdown -or $state.Failures[$first] -ne 2) { throw 'Missing countdown or cap.' }
    $deadline = $state.Deadline
    $answers = @($second)
    $null = Invoke-WatchdogCheckStep $state supervised
    if ($state.Responding -ne ($rule -ne 'Required')) { throw "Incorrect $rule recovery." }
    if ($state.Countdown -and $state.Deadline -ne $deadline) { throw 'Countdown reset.' }
    $answers = @($first,$second)
    $delay = Invoke-WatchdogCheckStep $state supervised
    if ($delay -ne 60 -or $state.Responding -or $state.Failures[$first] -or $state.Deadline -or
        @($events | Where-Object { $_ -eq 'Respond' }).Count -ne 1) { throw 'Incorrect reset or repeated response.' }
}
$profileData.SHUTDOWN_DELAY_MINUTES = 0
$state = Initialize-WatchdogWorker interrupted
$null = Invoke-WatchdogCheckStep $state interrupted
if (!$state.ShutdownExpired -or $state.Deadline) { throw 'Immediate dry-run expiration failed.' }
foreach ($invalid in "$first $first", '-bad', '', "https://$first", ('x' * 256)) {
    $rejected = $false
    try { $null = ConvertTo-WatchdogHosts $invalid } catch { $rejected = $true }
    if (!$rejected) { throw 'Accepted invalid host.' }
}
'PASS: shared defaults, validation, grace, counters, Any/All/Required, single response, recovery and expiry.'
