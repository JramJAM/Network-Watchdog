# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Load only named functions. No live monitor, real Startup folder or external host.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$WatchdogPath = Join-Path $root 'JAM Network Watchdog.bat'
$batch = [IO.File]::ReadAllText($WatchdogPath)
$body = ($batch -split '(?m)^:embedded_supervisor\r?\n', 2)[1]
$code = [scriptblock]::Create($body)
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name = 'JAM-Watchdog-monitor-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $name
$original = $env:LOCALAPPDATA
if (Test-Path -LiteralPath $sandbox) { throw 'Unexpected existing sandbox.' }
try {
    $env:LOCALAPPDATA = $sandbox
    $configuration = [regex]::Match($body, '(?ms)^# BEGIN WATCHDOG CONFIGURATION\r?\n(.*?)^# END WATCHDOG CONFIGURATION')
    . ([scriptblock]::Create($configuration.Groups[1].Value))
    if ($watchdogDirectory -ne (Join-Path $sandbox 'NetworkWatchdog')) { throw 'Unsafe test path.' }
    [void][IO.Directory]::CreateDirectory($watchdogDirectory)
    foreach ($functionName in 'Write-WatchdogEvent','Get-WatchdogCheck','Initialize-WatchdogWorker',
        'Invoke-WatchdogCheckStep','Invoke-WatchdogResponse','Invoke-WatchdogRecovery','Install-WatchdogStartupCopy','Test-WatchdogRetry',
        'Assert-WatchdogState','Wait-WatchdogDelay','Assert-WatchdogWorker','Exit-WatchdogGate',
        'Initialize-WatchdogShutdown','Start-WatchdogShutdown','Stop-WatchdogShutdown','Complete-WatchdogShutdown') {
        $definition = $code.Ast.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
        }, $false)
        if (!$definition) { throw "Missing $functionName." }
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    function Start-Process { throw 'Unexpected external command.' }
    function Stop-Process { throw 'Unexpected process operation.' }
    function Get-Process { throw 'Unexpected process match.' }
    function Clear-Host {}
    function Test-WatchdogReply([string]$Name) { return $Name -in $answers }
    $workerProcess = @{ HasExited = $false }
    # Check the command wrapper with an inert process before replacing it.
    $runner = $code.Ast.Find({
        param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-WatchdogCommand'
    }, $false)
    . ([scriptblock]::Create($runner.Extent.Text))
    if ((Invoke-WatchdogCommand 'cmd.exe' '/d /c exit 23') -ne 23) { throw 'Lost a command exit code.' }
    function Invoke-WatchdogCommand($file, $arguments) {
        if (!$simulateWindows -or $file -ne 'shutdown.exe') { throw 'Unexpected Windows action.' }
        $requests.Add($arguments)
        return $replyCode
    }
    $requests = [Collections.Generic.List[string]]::new()
    $answers = @()
    $simulateWindows = $false
    $checkOnly = $false
    $responseMarker = Join-Path $watchdogDirectory 'response.pending'
    $startup = Join-Path $sandbox 'simulated'
    [void][IO.Directory]::CreateDirectory($startup)
    $legacy = Join-Path $startup 'watchdog.bat'
    $current = Join-Path $startup 'JAM Network Watchdog.bat'
    [IO.File]::WriteAllText($legacy, 'older copy')
    Install-WatchdogStartupCopy $startup
    if ([IO.File]::Exists($current) -or [IO.File]::ReadAllText($legacy) -ne 'older copy') { throw 'Overwrote legacy file.' }
    [IO.File]::Delete($legacy)
    Install-WatchdogStartupCopy $startup
    if ([IO.File]::ReadAllText($current) -cne $batch) { throw 'Incomplete launcher copy.' }
    [IO.File]::WriteAllText($current, 'user copy')
    Install-WatchdogStartupCopy $startup
    if ([IO.File]::ReadAllText($current) -ne 'user copy') { throw 'Replaced existing file.' }

    [IO.File]::Delete($current)
    if ($startupDisabledPath -ne (Join-Path $watchdogDirectory 'startup-disabled.flag')) { throw 'Unsafe opt-out path.' }
    [IO.File]::WriteAllText($startupDisabledPath, '')
    Install-WatchdogStartupCopy $startup
    Install-WatchdogStartupCopy $startup
    if ([IO.File]::Exists($current)) { throw 'Manual launch restored disabled Startup.' }

    $settings = Read-WatchdogSettings
    $settings.STARTUP_GRACE_SECONDS = 0
    $settings.HOST_PING_DELAY = 0
    $settings.TARGETS = 'first.invalid second.invalid'
    $settings.MAX_FAILS = 2
    $settings.CLOSE_APPS = @(@{ Image = 'Sample File.exe'; Enabled = $true })
    $settings.NextVersion = @{ Remember = 'example' }
    function New-SimulatedWorker {
        [IO.File]::WriteAllText($settingsPath, ($settings | ConvertTo-Json -Depth 5))
        Initialize-WatchdogWorker 'supervised'
    }
    foreach ($rule in 'Any', 'All', 'Required') {
        $settings.FAILURE_RULE = $rule
        $settings.REQUIRED_HOSTS = 'second.invalid'
        $state = New-SimulatedWorker
        if ($script:watchdogExtraSettings.NextVersion.Remember -ne 'example') { throw 'Lost newer settings.' }
        $answers = @('second.invalid')
        if ((Invoke-WatchdogCheckStep $state supervised) -ne 60 -or $state.Responding) { throw 'Early response.' }
        $null = Invoke-WatchdogCheckStep $state supervised
        if ($state.Responding -ne ($rule -eq 'Any')) { throw "Wrong $rule threshold." }
        $answers = @()
        $null = Invoke-WatchdogCheckStep $state supervised
        if ((Invoke-WatchdogCheckStep $state supervised) -ne 10 -or !$state.Countdown) { throw 'Missing countdown.' }
        $deadline = $state.Deadline
        $roundTrip = [Management.Automation.PSSerializer]::Deserialize([Management.Automation.PSSerializer]::Serialize($state,5))
        Assert-WatchdogState $roundTrip
        $roundTrip.Settings.Remove('DRY_RUN')
        $rejected = $false
        try { Assert-WatchdogState $roundTrip } catch { $rejected = $true }
        if (!$rejected) { throw 'Accepted a corrupt worker state.' }
        $answers = @('second.invalid')
        $null = Invoke-WatchdogCheckStep $state supervised
        if ($state.Responding -ne ($rule -ne 'Required')) { throw "Wrong $rule recovery." }
        if ($state.Countdown -and $state.Deadline -ne $deadline) { throw 'Countdown restarted.' }
        $answers = @('first.invalid', 'second.invalid')
        if ((Invoke-WatchdogCheckStep $state supervised) -ne 60 -or $state.Responding -or
            $state.Countdown -or $state.Failures['first.invalid']) { throw 'Failed to recover.' }
    }
    $settings.SHUTDOWN_DELAY_MINUTES = 0
    $state = New-SimulatedWorker
    if ((Invoke-WatchdogCheckStep $state interrupted) -ne 60 -or !$state.ShutdownExpired) { throw 'Dry-run deadline failed.' }
    $events = [IO.File]::ReadAllText($eventPath)
    if ($events -match 'invalid|Sample File|\.exe' -or $events -notmatch 'host #1' -or
        ([regex]::Matches($events, 'would force-close app #1')).Count -ne 4) { throw 'Unsafe or repeated event.' }
    # Test timeout and recovery return codes with a stub, without executing any command.
    $simulateWindows = $true
    $state.Settings.LOCK_WORKSTATION = $false
    $state.Settings.CLOSE_APPS = @()
    $state.Settings.DRY_RUN = $false
    $state.Countdown = $state.ShutdownExpired = $false
    $state.Responding = $false
    $answers = @()
    $replyCode = 1460
    if (!(Test-WatchdogRetry 70 $responseMarker)) { throw 'Unnecessary retry block.' }
    $null = Invoke-WatchdogCheckStep $state interrupted
    $blocked = $false
    try { $null = Test-WatchdogRetry 70 $responseMarker } catch { $blocked = $_.Exception.Message -like '*pending*' }
    if (!$blocked -or (Test-WatchdogRetry 1 $responseMarker)) { throw 'Incorrect live response retry protection.' }
    $null = Invoke-WatchdogCheckStep $state supervised
    if ($requests.Count -ne 1) { throw 'Repeated an uncertain shutdown request.' }
    $answers = @('second.invalid')
    $replyCode = 5
    $null = Invoke-WatchdogCheckStep $state supervised
    if (!$state.Countdown) { throw 'Lost pending shutdown after cancellation error.' }
    $replyCode = 1116
    $null = Invoke-WatchdogCheckStep $state supervised
    if ($state.Countdown -or $requests.Count -ne 3 -or $requests[2] -ne '/a') { throw 'Failed cancellation retry.' }
    $simulateWindows = $false

    foreach ($field in 'TARGETS','NORMAL_INTERVAL','FAILURE_RULE','REQUIRED_HOSTS','MAX_FAILS') {
        $invalid = ConvertTo-WatchdogSettings $settings
        $invalid[$field] = @($invalid[$field])
        $rejected = $false
        try { [void](ConvertTo-WatchdogSettings $invalid) } catch { $rejected = $true }
        if (!$rejected) { throw "Accepted an array for $field." }
    }
    $invalid = ConvertTo-WatchdogSettings $settings
    $invalid.DRY_RUN = $false
    $invalid.Remove('SCHEDULE_SHUTDOWN')
    $rejected = $false
    try { [void](ConvertTo-WatchdogSettings $invalid) } catch { $rejected = $true }
    if (!$rejected) { throw 'Incomplete profile enabled a live action.' }
    [IO.File]::WriteAllText($settingsPath, '{broken.invalid')
    $fallback = Initialize-WatchdogWorker 'interrupted'
    if (!$fallback.Settings.DRY_RUN -or $fallback.Settings.TARGETS -ne '127.0.0.1' -or
        [IO.File]::ReadAllText($settingsPath) -ne '{broken.invalid' -or
        [IO.File]::ReadAllText($eventPath).Contains('broken.invalid')) { throw 'Unsafe damaged profile handling.' }
    $expired = '2000-01-01 00:00:00 +00:00  Expired'
    [IO.File]::WriteAllLines($eventPath, [string[]]@($expired))
    Write-WatchdogEvent 'Append without retention cleanup'
    if ([IO.File]::ReadAllLines($eventPath)[0] -cne $expired) { throw 'Monitor applied age-based cleanup.' }
    foreach ($iteration in 1,2) {
        [IO.File]::WriteAllBytes($eventPath, [byte[]]::new(1MB))
        Write-WatchdogEvent 'Rotation test'
        if ((Get-Item -LiteralPath ($eventPath + '.1')).Length -ne 1MB -or
            (Get-Item -LiteralPath $eventPath).Length -gt 128) { throw 'Log rotation failed.' }
    }
} finally {
    $env:LOCALAPPDATA = $original
    if (Test-Path -LiteralPath $sandbox) {
        $folder = Get-Item -LiteralPath $sandbox -Force
        if ($folder.FullName -ne [IO.Path]::Combine($temp, $name) -or
            ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected test directory.' }
        Remove-Item -LiteralPath $folder.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Monitor test directory remains.' }
    }
}
'PASS: simulated Startup, rules, recovery, interruption, timeout, cancellation, log privacy, rotation and damaged profiles.'
