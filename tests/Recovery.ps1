# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Load the real state machine, never the probe, process launcher or Windows actions.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$batch = [IO.File]::ReadAllText((Join-Path $root 'JAM Network Watchdog.bat'))
$body = ($batch -split '(?m)^:embedded_supervisor\r?\n', 2)[1]
$code = [scriptblock]::Create($body)
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name = 'JAM-Watchdog-recovery-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $name
$original = $env:LOCALAPPDATA
if (Test-Path -LiteralPath $sandbox) { throw 'Unexpected existing sandbox.' }
try {
    $env:LOCALAPPDATA = $sandbox
    $checkOnly = $false
    $configuration = [regex]::Match($body, '(?ms)^# BEGIN WATCHDOG CONFIGURATION\r?\n(.*?)^# END WATCHDOG CONFIGURATION')
    . ([scriptblock]::Create($configuration.Groups[1].Value))
    if ($watchdogDirectory -ne (Join-Path $sandbox 'NetworkWatchdog') -or
        $settingsPath -ne (Join-Path $watchdogDirectory 'settings.json')) { throw 'Unsafe test path.' }
    [void][IO.Directory]::CreateDirectory($watchdogDirectory)
    $responseMarker = Join-Path $watchdogDirectory 'response.pending'
    foreach ($functionName in 'Get-WatchdogCheck','Initialize-WatchdogWorker','Assert-WatchdogState',
        'Invoke-WatchdogCheckStep','Invoke-WatchdogRecovery','New-WatchdogRecoveryStartInfo') {
        $definition = $code.Ast.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
        }, $false)
        if (!$definition) { throw "Missing $functionName." }
        . ([scriptblock]::Create($definition.Extent.Text))
    }

    $events = [Collections.Generic.List[string]]::new()
    $actions = [Collections.Generic.List[string]]::new()
    function Write-WatchdogEvent($Message, $ConsoleDetail) { $events.Add("$Message $ConsoleDetail") }
    function Write-Host { $events.Add(($args -join ' ')) }
    function Clear-Host {}
    function Assert-WatchdogWorker {}
    function Invoke-WatchdogResponse {}
    function Initialize-WatchdogShutdown {}
    function Start-WatchdogShutdown { return @{ Pending = $true; Timed = $false } }
    function Stop-WatchdogShutdown { return $canCancel }
    function Test-WatchdogReply($Name) { return $Name -in $answers }
    function Start-WatchdogRecoveryAction($Kind, $Value) {
        $actions.Add("$Kind=$Value")
        if ($Value -in $reject) { throw "Synthetic launch failure for $Value" }
    }
    function New-RecoveryWorker {
        [IO.File]::WriteAllText($settingsPath, ($profileValues | ConvertTo-Json -Depth 5))
        Initialize-WatchdogWorker supervised
    }
    function Invoke-Round([string[]]$Answers, [string]$Mode = 'supervised') {
        $delay = Invoke-WatchdogCheckStep $state $Mode
        if ($delay -isnot [int] -or $delay -lt 1) { throw 'Unexpected monitor result.' }
        # Each poll runs in a new worker process and must restore the pending transition.
        $xml = [Management.Automation.PSSerializer]::Serialize($state, 5)
        $script:state = [Management.Automation.PSSerializer]::Deserialize($xml)
        Assert-WatchdogState $script:state
    }
    function Assert-Rejected($Key, $Entries) {
        $candidate = ConvertTo-WatchdogSettings $profileValues
        $candidate[$Key] = $Entries
        try { [void](ConvertTo-WatchdogSettings $candidate) } catch { return }
        throw "Accepted invalid $Key."
    }

    $profileValues = Read-WatchdogSettings
    foreach ($key in 'RECOVERY_APPS','RECOVERY_COMMANDS') {
        if ($profileValues[$key] -isnot [array] -or $profileValues[$key].Count) { throw 'Unsafe fresh settings.' }
        $profileValues.Remove($key)
    }
    $profileValues.STARTUP_GRACE_SECONDS = $profileValues.HOST_PING_DELAY = 0
    $profileValues.MAX_FAILS = 2
    $profileValues.DRY_RUN = $profileValues.SCHEDULE_SHUTDOWN = $profileValues.LOCK_WORKSTATION = $false
    $both = @('first.invalid','second.invalid')
    $profileValues.TARGETS = $both -join ' '
    $legacy = New-RecoveryWorker
    if ($legacy.Settings.DRY_RUN -or $legacy.Settings.RECOVERY_APPS.Count -or
        $legacy.Settings.RECOVERY_COMMANDS.Count) { throw 'Changed an older live profile.' }

    $app = Join-Path $sandbox 'Fixture One.exe'
    $other = Join-Path $sandbox 'Fixture Two.exe'
    $command = 'echo "Fixture data"'
    $next = 'echo FixtureNext'
    # Inspect the launch descriptors without ever starting a process.
    $oldMarker = $env:WATCHDOG_RECOVERY_TEST
    try {
        $env:WATCHDOG_RECOVERY_TEST = 'fixture'
        $appInfo = New-WatchdogRecoveryStartInfo App $app
        $quoted = '"' + $app + '" "Fixture argument"'
        $commandInfo = New-WatchdogRecoveryStartInfo Command $quoted
        foreach ($info in $appInfo, $commandInfo) {
            if ($info.UseShellExecute -or $info.EnvironmentVariables.ContainsKey('WATCHDOG_RECOVERY_TEST') -or
                $info.EnvironmentVariables['LOCALAPPDATA'] -ne $sandbox) { throw 'Wrong child environment.' }
        }
        if ($appInfo.FileName -cne $app -or $appInfo.Arguments -or
            $appInfo.WorkingDirectory -ne $sandbox) { throw 'Changed a literal app path.' }
        if ($commandInfo.FileName -ne (Join-Path ([Environment]::SystemDirectory) 'cmd.exe') -or
            $commandInfo.Arguments -cne ('/d /v:off /s /c "' + $quoted + '"') -or
            !$commandInfo.CreateNoWindow) { throw 'Incorrect command quoting or invocation.' }
    } finally { $env:WATCHDOG_RECOVERY_TEST = $oldMarker }
    Assert-Rejected RECOVERY_APPS @(@{ Value = 'relative.exe'; Enabled = $true })
    Assert-Rejected RECOVERY_APPS @(@{ Value = "$app.txt"; Enabled = $true })
    Assert-Rejected RECOVERY_APPS @(@{ Value = $app; Enabled = $true }, @{ Value = $app.ToUpperInvariant(); Enabled = $false })
    Assert-Rejected RECOVERY_COMMANDS @(@{ Value = $command; Enabled = $true }, @{ Value = $command; Enabled = $true })
    Assert-Rejected RECOVERY_COMMANDS @(@{ Value = "$command`r`n$next"; Enabled = $true })
    Assert-Rejected RECOVERY_COMMANDS @(@{ Value = ' '; Enabled = $true })
    Assert-Rejected RECOVERY_COMMANDS @(@{ Value = ('x' * 8001); Enabled = $true })
    Assert-Rejected RECOVERY_COMMANDS @(@{ Value = $command; Enabled = 'false' })
    Assert-Rejected RECOVERY_COMMANDS @{ Value = $command; Enabled = $true }
    $profileValues.RECOVERY_APPS = @(@{ Value = $app; Enabled = $true },
        @{ Value = (Join-Path $sandbox 'Fixture Off.exe'); Enabled = $false }, @{ Value = $other; Enabled = $true })
    $profileValues.RECOVERY_COMMANDS = @(@{ Value = $command; Enabled = $true },
        @{ Value = 'echo FixtureOff'; Enabled = $false }, @{ Value = $next; Enabled = $true })
    $expected = "App=$app|App=$other|Command=$command|Command=$next"
    $reject = @($app, $command)
    foreach ($rule in 'Any','All','Required') {
        $actions.Clear()
        $profileValues.FAILURE_RULE = $rule
        $profileValues.REQUIRED_HOSTS = $both[1]
        $state = New-RecoveryWorker
        Invoke-Round $both
        Invoke-Round @()
        Invoke-Round $both
        Invoke-Round @($both[1])
        Invoke-Round @($both[1])
        if ($state.RecoveryPending -ne ($rule -eq 'Any')) { throw "Wrong $rule arming threshold." }
        Invoke-Round @()
        Invoke-Round @()
        Invoke-Round @($both[1])
        if (!$state.RecoveryPending -or $state.Responding -ne ($rule -ne 'Required')) { throw "Lost $rule transition." }
        Invoke-Round @($both[0])
        if ($actions.Count -or !$state.RecoveryPending) { throw 'Used stale or partial replies.' }
        Invoke-Round $both
        Invoke-Round $both
        if ($state.RecoveryPending -or ($actions -join '|') -cne $expected) { throw "Wrong $rule recovery actions." }
        Invoke-Round @()
        Invoke-Round @()
        Invoke-Round $both
        if (($actions -join '|') -cne "$expected|$expected") { throw 'Did not rearm on a second outage.' }
    }
    if (!($events -match 'could not start recovery app') -or !($events -match 'could not start recovery command')) {
        throw 'Did not report individual launch failures.'
    }

    $actions.Clear()
    $reject = @()
    $state = New-RecoveryWorker
    Invoke-Round @() interrupted
    Invoke-Round $both
    Invoke-Round @()
    Invoke-Round @()
    $checkOnly = $true
    Invoke-Round $both
    $checkOnly = $false
    $state = New-RecoveryWorker
    Invoke-Round $both
    if ($actions.Count) { throw 'Interruption, manual check or fresh worker ran recovery actions.' }

    $profileValues.DRY_RUN = $true
    $state = New-RecoveryWorker
    Invoke-Round @()
    Invoke-Round @()
    Invoke-Round $both
    if ($actions.Count -or $state.RecoveryPending -or !($events -match 'would .*app') -or
        !($events -match 'would .*command')) { throw 'Expected simulated recovery actions only.' }
    $profileValues.DRY_RUN = $false
    $profileValues.SCHEDULE_SHUTDOWN = $true
    foreach ($choice in 'App','Command','Neither') {
        $actions.Clear()
        $profileValues.RECOVERY_APPS[0].Enabled = $choice -eq 'App'
        $profileValues.RECOVERY_COMMANDS[0].Enabled = $choice -eq 'Command'
        $profileValues.RECOVERY_APPS[2].Enabled = $profileValues.RECOVERY_COMMANDS[2].Enabled = $false
        $state = New-RecoveryWorker
        Invoke-Round @()
        Invoke-Round @()
        $canCancel = $false
        Invoke-Round $both
        if ($actions.Count -or !$state.Countdown) { throw 'Launched before shutdown cancellation.' }
        $canCancel = $true
        Invoke-Round $both
        $wanted = switch ($choice) { App { "App=$app" } Command { "Command=$command" } Neither { '' } }
        if ($state.Countdown -or ($actions -join '|') -cne $wanted) { throw "Wrong $choice selection." }
    }
    if ($events -match 'Fixture|\.exe|echo |Synthetic launch') { throw 'Exposed private recovery details.' }
} finally {
    $env:LOCALAPPDATA = $original
    if (Test-Path -LiteralPath $sandbox) {
        $folder = Get-Item -LiteralPath $sandbox -Force
        if ($folder.FullName -ne [IO.Path]::Combine($temp, $name) -or
            ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected test directory.' }
        Remove-Item -LiteralPath $folder.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Recovery test directory remains.' }
    }
}
'PASS: recovery settings, confirmed outages, fresh replies, action selection, retries, dry run and privacy.'
