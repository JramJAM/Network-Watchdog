# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Run the launcher bootstrap with a bounded simulation, never the normal monitor.
# Keep the real CMD loop, PowerShell processes, state exchange and supervisor retries.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$batch = [IO.File]::ReadAllText((Join-Path $root 'JAM Network Watchdog.bat'))
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$id = [guid]::NewGuid().ToString('N')
$name = "JAM-Watchdog-lifetime-$id"
$eventName = "Local\NetworkWatchdog.DetachedWorker.$id"
$sandbox = Join-Path $temp $name
$profileFolder = Join-Path $sandbox 'NetworkWatchdog'
$launcher = Join-Path $sandbox 'Startup\JAM Network Watchdog.bat'
if (Test-Path -LiteralPath $sandbox) { throw 'Unexpected existing test directory.' }
if ($batch -match 'Install-WatchdogStartupCopy|GetFolderPath\([^)]*Startup|\\Start Menu\\Programs\\Startup') {
    throw 'A monitor with Startup installation code cannot run in this test.'
}
$boot = [regex]::Match($batch, '(?m)^set "WATCHDOG_BOOT=(.+)"\r?$').Groups[1].Value
if (!$boot.Contains('-WorkerCode') -or !$boot.Contains('-RuntimeCode')) { throw 'Unsupported bootstrap.' }

function Replace-TestFragment([string]$target, [string]$replacement) {
    if (!$target -or $script:batch.IndexOf($target) -lt 0 -or
        $script:batch.IndexOf($target) -ne $script:batch.LastIndexOf($target)) {
        throw 'The monitor changed. Review the simulation before running it.'
    }
    $script:batch = $script:batch.Replace($target, $replacement)
}
# Stub all probes and system actions before creating any executable test file.
$code = [scriptblock]::Create(($batch -split '(?m)^:embedded_supervisor\r?\n',2)[1])
foreach ($functionName in 'Test-WatchdogReply','Invoke-WatchdogCommand','Invoke-WatchdogResponse','Start-WatchdogRecoveryAction') {
    $definition = $code.Ast.Find({
        param($node)
        $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
    }, $false)
    $stub = switch ($functionName) {
        'Test-WatchdogReply' { 'return $true' }
        'Invoke-WatchdogResponse' { 'if (!$Settings.DRY_RUN) { throw "Unexpected live response." }' }
        default { 'throw "Unexpected system action."' }
    }
    Replace-TestFragment $definition.Extent.Text ("function " + $functionName + '($Settings) { ' + $stub + ' }')
}
Replace-TestFragment 'Local\NetworkWatchdog.Supervisor' "Local\NetworkWatchdog.Supervisor.$id"
Replace-TestFragment 'Local\NetworkWatchdog.DetachedWorker' $eventName
Replace-TestFragment 'Global\NetworkWatchdog.$name.$sid' ('Local\NetworkWatchdog.' + $id + '.$name.$sid')
Replace-TestFragment "'Minimized'" "'Hidden'"
Replace-TestFragment '$message = ''Monitoring stopped.' 'throw; $message = ''Monitoring stopped.'
Replace-TestFragment '$workerDirectory = Join-Path' @'
        if (++$workerCount -gt 3) { throw 'Unexpected additional CMD worker.' }
        $workerDirectory = Join-Path
'@
# Exit 70 imitates an internal error. A separate CMD exit of 1 imitates
# interruption of the window, without closing any window or killing a process.
Replace-TestFragment 'if "%WATCHDOG_STEP_CODE%"=="64" exit 64' @'
if "%WATCHDOG_STEP_CODE%"=="65" exit 1
if "%WATCHDOG_STEP_CODE%"=="64" exit 64
'@
Replace-TestFragment 'exit $exitCode' @'
        if ($env:LOCALAPPDATA -ne $env:WATCHDOG_TEST_ROOT -or
            $env:WATCHDOG_LAUNCHER -ne (Join-Path $env:WATCHDOG_WORKER_DIR 'worker.cmd') -or
            $workerProcess.ProcessName -ne 'cmd' -or $PID -eq $env:WATCHDOG_SUPERVISOR_PID -or
            !$state.Settings.DRY_RUN -or $state.Settings.MAX_FAILS -ne 5 -or
            $state.Settings.TARGETS -ne '127.0.0.1' -or $state.Settings.RECOVERY_COMMANDS.Count -ne 1) {
            throw 'Worker escaped the test profile or lost its launch-time settings.'
        }
        $event = [Threading.EventWaitHandle]::OpenExisting($env:WATCHDOG_TEST_EVENT)
        $event.Dispose()
        $proof = Join-Path $env:WATCHDOG_TEST_ROOT 'rounds.txt'
        $original = Join-Path $env:WATCHDOG_TEST_ROOT 'Startup\JAM Network Watchdog.bat'
        $session = Split-Path -Leaf $env:WATCHDOG_WORKER_DIR
        [IO.File]::AppendAllText($proof, "$session $workerId $WorkerMode $($state.Responding)" + [Environment]::NewLine)
        $round = [IO.File]::ReadAllLines($proof).Count
        if ($round -eq 1) {
            [IO.File]::WriteAllText(($original + '.new'), '@exit /b 70')
            [IO.File]::Replace(($original + '.new'), $original, [NullString]::Value)
            $updated = Read-WatchdogSettings
            $updated.MAX_FAILS = 99
            $updated.RECOVERY_COMMANDS = @()
            [IO.File]::WriteAllText($settingsPath, ($updated | ConvertTo-Json -Depth 5))
        }
        if ($round -eq 3) { [IO.File]::Delete($original) }
        if ($round -eq 5) { exit 70 }
        if ($round -eq 7) { exit 65 }
        if ($round -ge 10) { exit 64 }
        exit $exitCode
'@
[void][scriptblock]::Create(($batch -split '(?m)^:embedded_supervisor\r?\n',2)[1])
$previous = @{ LOCALAPPDATA = $env:LOCALAPPDATA }
foreach ($item in Get-ChildItem Env:WATCHDOG_*) { $previous[$item.Name] = $item.Value }
try {
    [void][IO.Directory]::CreateDirectory($profileFolder)
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $launcher))
    $env:LOCALAPPDATA = $env:WATCHDOG_TEST_ROOT = $sandbox
    $env:WATCHDOG_TEST_EVENT = $eventName
    $env:WATCHDOG_LAUNCHER = $launcher
    $env:WATCHDOG_CHECK_ONLY = $null
    $checkOnly = $false
    $config = [regex]::Match($batch, '(?ms)^# BEGIN WATCHDOG CONFIGURATION\r?\n(.*?)^# END WATCHDOG CONFIGURATION')
    . ([scriptblock]::Create($config.Groups[1].Value))
    if ($settingsPath -ne (Join-Path $profileFolder 'settings.json')) { throw 'Unsafe test settings path.' }
    $settings = ConvertTo-WatchdogSettings $watchdogDefaults
    $settings.TARGETS = '127.0.0.1'
    $settings.DRY_RUN = $true
    $settings.SCHEDULE_SHUTDOWN = $settings.LOCK_WORKSTATION = $false
    $settings.STARTUP_GRACE_SECONDS = 0
    $settings.NORMAL_INTERVAL = 1
    $settings.RECOVERY_COMMANDS = @(@{ Enabled = $false; Value = 'echo example' })
    [IO.File]::WriteAllText($settingsPath, ($settings | ConvertTo-Json -Depth 5))
    [IO.File]::WriteAllText($launcher, ($batch -replace '\r?\n', "`r`n"))
    & ([scriptblock]::Create($boot))

    $event = $null
    if ([Threading.EventWaitHandle]::TryOpenExisting($eventName, [ref]$event)) {
        $event.Dispose()
        throw 'The supervisor left a detached-worker marker behind.'
    }
    $rounds = [IO.File]::ReadAllLines((Join-Path $sandbox 'rounds.txt'))
    if ($rounds.Count -ne 10) { throw 'Expected ten rounds.' }
    $previousWorker = ''
    foreach ($round in 1..10) {
        $session, $cmdId, $mode, $responding = $rounds[$round - 1] -split ' '
        $worker = "$session $cmdId"
        if (($worker -ne $previousWorker) -ne ($round -in 1,6,8)) { throw "Unexpected worker at round $round." }
        if (($mode -eq 'interrupted') -ne ($round -eq 8) -or [bool]::Parse($responding) -ne ($round -eq 8)) {
            throw "Unexpected interruption or failure response at round $round."
        }
        $previousWorker = $worker
    }
    if ([IO.File]::Exists($launcher) -or (Read-WatchdogSettings).MAX_FAILS -ne 99 -or
        [IO.Directory]::GetDirectories($profileFolder, 'monitor-session-*').Count) {
        throw 'A worker restored Startup, reverted a profile or left a session behind.'
    }
} finally {
    foreach ($item in Get-ChildItem Env:WATCHDOG_*) { [Environment]::SetEnvironmentVariable($item.Name, $null) }
    foreach ($key in $previous.Keys) { [Environment]::SetEnvironmentVariable($key, $previous[$key]) }
    if (Test-Path -LiteralPath $sandbox) {
        $folder = Get-Item -LiteralPath $sandbox -Force
        if ($folder.FullName -ne [IO.Path]::Combine($temp, $name) -or
            ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected test directory.' }
        Remove-Item -LiteralPath $folder.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Lifetime test directory remains.' }
    }
}
'PASS: ten isolated CMD/PowerShell rounds, launcher replacement, deletion, stable settings, retry and simulated interruption.'
