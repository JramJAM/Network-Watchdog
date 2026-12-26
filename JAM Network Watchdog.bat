@echo off
rem SPDX-FileCopyrightText: 2026 JramJAM
rem SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
setlocal EnableExtensions DisableDelayedExpansion

if /i "%~1"=="supervised" goto worker
if /i "%~1"=="interrupted" goto worker
set "WATCHDOG_LAUNCHER=%~f0"
set "WATCHDOG_POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "WATCHDOG_CHECK_ONLY="
if /i "%~1"=="--check" set "WATCHDOG_CHECK_ONLY=1"
if not "%~1"=="" if not defined WATCHDOG_CHECK_ONLY (
    echo Use --check for an isolated loopback check or no argument to start monitoring.
    exit /b 2
)
REM Load this exact launcher in memory. Only the mutex owner prepares a worker.
set "WATCHDOG_BOOT=$ErrorActionPreference='Stop'; $source=[IO.File]::ReadAllText($env:WATCHDOG_LAUNCHER); $marker=[regex]::Match($source,'(?m)^:embedded_supervisor\r?\n'); if (!$marker.Success) { throw 'Missing supervisor.' }; $body=$source.Substring($marker.Index+$marker.Length); & ([scriptblock]::Create($body)) -WorkerCode $source.Substring(0,$marker.Index) -RuntimeCode $body"
if defined WATCHDOG_CHECK_ONLY (
    "%WATCHDOG_POWERSHELL%" -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "%WATCHDOG_BOOT%"
    if errorlevel 1 exit /b 1
    exit /b 0
)
start "" /min "%WATCHDOG_POWERSHELL%" -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -Command "%WATCHDOG_BOOT%"
exit /b

:worker
title JAM Network Watchdog
if not defined WATCHDOG_WORKER_DIR exit /b 70
if not defined WATCHDOG_RUNTIME exit /b 70
set "WATCHDOG_MODE=%~1"
set "WATCHDOG_POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
"%WATCHDOG_POWERSHELL%" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%WATCHDOG_RUNTIME%" -WorkerMode %WATCHDOG_MODE% -InitializeWorker
if errorlevel 1 exit /b 70

:monitor_loop
"%WATCHDOG_POWERSHELL%" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%WATCHDOG_RUNTIME%" -WorkerMode %WATCHDOG_MODE%
set "WATCHDOG_STEP_CODE=%ERRORLEVEL%"
set "WATCHDOG_MODE=supervised"
if "%WATCHDOG_STEP_CODE%"=="64" exit 64
REM Successful checks return 100 plus the number of seconds until the next check.
if %WATCHDOG_STEP_CODE% LSS 101 exit /b 70
if %WATCHDOG_STEP_CODE% GTR 100099 exit /b 70
if defined WATCHDOG_CHECK_ONLY exit 64
set /a WATCHDOG_WAIT=WATCHDOG_STEP_CODE-100
echo Next check in %WATCHDOG_WAIT% seconds.
"%SystemRoot%\System32\timeout.exe" /t %WATCHDOG_WAIT% /nobreak >nul
if errorlevel 1 exit /b 70
goto monitor_loop

:embedded_supervisor
[CmdletBinding()]
param(
    [string]$WorkerCode,
    [string]$RuntimeCode,
    [ValidateSet('supervised', 'interrupted')]
    [string]$WorkerMode,
    [switch]$InitializeWorker
)

$ErrorActionPreference = 'Stop'
$checkOnly = $env:WATCHDOG_CHECK_ONLY -eq '1'
if ($checkOnly -and !$WorkerMode) {
    $checkRoot = Join-Path ([IO.Path]::GetTempPath()) ('NetworkWatchdog-check-' + [guid]::NewGuid().ToString('N'))
    $env:WATCHDOG_CHECK_ROOT = $checkRoot
}

# BEGIN WATCHDOG CONFIGURATION
$watchdogDirectory = Join-Path $env:LOCALAPPDATA 'NetworkWatchdog'
if ($checkOnly) { $watchdogDirectory = Join-Path $env:WATCHDOG_CHECK_ROOT 'NetworkWatchdog' }
$startupDisabledPath = Join-Path $watchdogDirectory 'startup-disabled.flag'
$settingsPath = Join-Path $watchdogDirectory 'settings.json'
$eventPath = Join-Path $watchdogDirectory 'watchdog-events.log'
$legacyAppsPath = Join-Path $watchdogDirectory 'legacy-apps.json'
# BEGIN WATCHDOG MODEL
# BEGIN WATCHDOG DEFAULTS
$failureRules = [ordered]@{
    Any = 'Any monitored host reaches the threshold'
    All = 'All monitored hosts reach the threshold'
    Required = 'Any required host reaches the threshold'
}
$watchdogDefaults = [ordered]@{
    TARGETS = '127.0.0.1'
    HOST_PING_DELAY = 5
    STARTUP_GRACE_SECONDS = 5
    NORMAL_INTERVAL = 60
    COUNTDOWN_INTERVAL = 10
    SHUTDOWN_DELAY_MINUTES = 240
    MAX_FAILS = 5
    FAILURE_RULE = 'Any'
    REQUIRED_HOSTS = ''
    DRY_RUN = $true
    LOCK_WORKSTATION = $true
    SCHEDULE_SHUTDOWN = $true
    CLOSE_APPS = @()
    RECOVERY_APPS = @()
    RECOVERY_COMMANDS = @()
}
$watchdogNumbers = @(
    @{ Key = 'STARTUP_GRACE_SECONDS'; Label = 'Startup grace period (seconds)'; Min = 0; Max = 99999 }
    @{ Key = 'HOST_PING_DELAY'; Label = 'Pause between hosts (seconds)'; Min = 0; Max = 99999 }
    @{ Key = 'NORMAL_INTERVAL'; Label = 'Normal check interval (seconds)'; Min = 1; Max = 99999 }
    @{ Key = 'COUNTDOWN_INTERVAL'; Label = 'Countdown check interval (seconds)'; Min = 1; Max = 99999 }
    @{ Key = 'SHUTDOWN_DELAY_MINUTES'; Label = 'Shutdown delay (minutes)'; Min = 0; Max = 5256000 }
    @{ Key = 'MAX_FAILS'; Label = 'Consecutive misses per host'; Min = 1; Max = 2147483647 }
)

function ConvertTo-WatchdogHosts([string]$Text) {
    $names = @($Text.Trim() -split '\s+')
    if (($names -join ' ').Length -gt 2048) { throw 'The combined host list must be 2,048 characters or fewer.' }
    $seen = @{}
    foreach ($name in $names) {
        if ($name.Length -gt 254 -or
            $name -notmatch '\A[A-Za-z0-9][A-Za-z0-9.-]*\z|\A[0-9A-Fa-f.]*:[0-9A-Fa-f.:]*\z' -or
            [Uri]::CheckHostName($name) -eq 'Unknown') {
            throw 'Enter at least one valid hostname or IP address. Separate entries with spaces or new lines.'
        }
        if ($seen.ContainsKey($name)) { throw "The host '$name' is listed more than once." }
        $seen[$name] = $true
    }
    return $names
}
# END WATCHDOG DEFAULTS

function Test-WatchdogImage($Name) {
    if ($IsLinux) {
        return $Name -is [string] -and $Name -notmatch '[/\x00-\x1f]' -and
            $Name.Trim() -eq $Name -and $Name -match '[^.\s]' -and [Text.Encoding]::UTF8.GetByteCount($Name) -le 255
    }
    return $Name -is [string] -and $Name.Length -le 255 -and
        $Name.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase) -and
        $Name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -lt 0 -and
        $Name.TrimStart().Length -eq $Name.Length -and $Name.Substring(0, $Name.Length - 4) -match '[^.\s]'
}

function ConvertTo-WatchdogApps($Apps) {
    if ($Apps -isnot [array]) { throw 'The apps to close must be a list.' }
    $comparison = if ($IsLinux) { [StringComparer]::Ordinal } else { [StringComparer]::OrdinalIgnoreCase }
    $seen = [Collections.Generic.HashSet[string]]::new($comparison)
    # Old settings stored group IDs. Only a local file can supply the image names.
    if ($Apps.Count -and $Apps[0] -is [string]) {
        $groups = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($legacyAppsPath)) -ErrorAction Stop
        if ($groups -isnot [pscustomobject]) { throw 'Invalid local app groups.' }
        foreach ($key in $Apps) {
            if ($key -isnot [string] -or $key -cnotin $groups.PSObject.Properties.Name -or !$seen.Add($key)) {
                throw 'The saved app selections contain an unknown or repeated entry.'
            }
        }
        $selected = $Apps
        $Apps = @(foreach ($group in $groups.PSObject.Properties) {
            if ($group.Value -isnot [array] -or !$group.Value.Count) { throw 'Invalid local app group.' }
            foreach ($image in $group.Value) {
                [ordered]@{ Image = $image; Enabled = $group.Name -cin $selected }
            }
        })
        $seen.Clear()
    }
    foreach ($app in $Apps) {
        if (!(Test-WatchdogImage $app.Image) -or $app.Enabled -isnot [bool]) {
            if ($IsLinux) { throw 'Enter a single executable file name and a checked or unchecked state.' }
            throw 'Each app needs a valid .exe file name and a checked or unchecked state.'
        }
        if (!$seen.Add($app.Image)) { throw 'Each executable file name can appear only once.' }
        [ordered]@{ Image = $app.Image; Enabled = $app.Enabled }
    }
}

# BEGIN WATCHDOG VALIDATION
# The same data is read from JSON, the editor and the worker's per-round state.
function ConvertTo-WatchdogRecoveryEntries($Entries, [string]$Kind) {
    if ($Entries -isnot [array]) { throw 'Recovery actions must be lists.' }
    $comparison = if ($Kind -eq 'App' -and !$IsLinux) { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }
    $seen = [Collections.Generic.HashSet[string]]::new($comparison)
    foreach ($entry in $Entries) {
        if (($entry -isnot [Collections.IDictionary] -and $entry -isnot [pscustomobject]) -or
            $entry.Enabled -isnot [bool] -or $entry.Value -isnot [string] -or
            [string]::IsNullOrWhiteSpace($entry.Value) -or $entry.Value -match '[\x00\r\n]') {
            throw 'Each recovery action needs a single line and a checked or unchecked state.'
        }
        $value = $entry.Value
        if ($Kind -eq 'App' -and $IsLinux) {
            if ($value -notmatch '^/(?:[^/\x00-\x1f]+/)*[^/\x00-\x1f]+$' -or
                $value -match '/\.{1,2}(/|$)' -or [Text.Encoding]::UTF8.GetByteCount($value) -gt 4095) {
                throw 'Choose a full Linux executable path. Use Commands to run for arguments.'
            }
        } elseif ($Kind -eq 'App') {
            # Never interpret an app path as a command, shortcut or file association.
            if ($value -notmatch '^[A-Za-z]:\\(?:[^\\/:*?"<>|\x00-\x1f]+\\)*[^\\/:*?"<>|\x00-\x1f]+\.exe$' -or
                $value -match '[. ]\\' -or $value.Length -gt 32767) {
                throw 'Choose an .exe file with a full drive path. Use Commands to run for arguments.'
            }
        } elseif ($value.Length -gt 8000) {
            throw 'A recovery command must fit on one line of 8,000 characters or fewer.'
        }
        if (!$seen.Add($value.Trim())) { throw 'This recovery action is already listed.' }
        [ordered]@{ Value = $value; Enabled = $entry.Enabled }
    }
}

function ConvertTo-WatchdogSettings([Collections.IDictionary]$Values) {
    $result = [ordered]@{}
    if ($Values.TARGETS -isnot [string]) { throw 'Enter a list of hosts.' }
    $names = @(ConvertTo-WatchdogHosts $Values.TARGETS)
    $result.TARGETS = $names -join ' '
    foreach ($field in $watchdogNumbers) {
        $number = 0
        $rawValue = $Values[$field.Key]
        if ($field.Key -in 'STARTUP_GRACE_SECONDS','HISTORY_DAYS' -and -not $Values.Contains($field.Key)) {
            $rawValue = $watchdogDefaults[$field.Key]
        }
        if ($rawValue -is [array] -or -not [int]::TryParse([string]$rawValue, [ref]$number) -or
            $number -lt $field.Min -or $number -gt $field.Max) {
            throw ('{0} must be a whole number from {1} to {2}.' -f $field.Label, $field.Min, $field.Max)
        }
        $result[$field.Key] = $number
    }
    foreach ($key in 'FAILURE_RULE', 'REQUIRED_HOSTS', 'DRY_RUN', 'LOCK_WORKSTATION', 'SCHEDULE_SHUTDOWN', 'CLOSE_APPS',
        'RECOVERY_APPS', 'RECOVERY_COMMANDS') {
        $result[$key] = $watchdogDefaults[$key]
        if ($Values.Contains($key)) { $result[$key] = $Values[$key] }
    }
    if ($result.FAILURE_RULE -isnot [string] -or $result.FAILURE_RULE -cnotin $failureRules.Keys) { throw 'Choose a failure rule.' }
    if ($result.REQUIRED_HOSTS -isnot [string]) { throw 'Enter the required hosts as text.' }
    if ($result.FAILURE_RULE -eq 'Required') {
        $required = @(ConvertTo-WatchdogHosts $result.REQUIRED_HOSTS)
        foreach ($name in $required) {
            if ($name -notin $names) { throw "Required host '$name' must also be in the monitored host list." }
        }
        $result.REQUIRED_HOSTS = $required -join ' '
    } else {
        $result.REQUIRED_HOSTS = ''
    }
    foreach ($key in 'DRY_RUN', 'LOCK_WORKSTATION', 'SCHEDULE_SHUTDOWN') {
        if ($result[$key] -isnot [bool]) { throw "$key must be true or false." }
    }
    # Do not silently enable missing actions when loading an incomplete live profile.
    if (!$result.DRY_RUN -and (!$Values.Contains('LOCK_WORKSTATION') -or !$Values.Contains('SCHEDULE_SHUTDOWN'))) {
        throw 'Review the missing live actions in Settings.'
    }
    $result.CLOSE_APPS = @(ConvertTo-WatchdogApps $result.CLOSE_APPS)
    $result.RECOVERY_APPS = @(ConvertTo-WatchdogRecoveryEntries $result.RECOVERY_APPS App)
    $result.RECOVERY_COMMANDS = @(ConvertTo-WatchdogRecoveryEntries $result.RECOVERY_COMMANDS Command)
    return $result
}
# END WATCHDOG VALIDATION

function Read-WatchdogSettings {
    $script:missingAppGroups = $false
    $script:legacyAppSelection = $false
    $script:watchdogExtraSettings = [ordered]@{}
    $script:watchdogAppExtras = @{}
    if ($IsLinux) { $script:watchdogAppExtras = [hashtable]::new([StringComparer]::Ordinal) }
    if (-not [IO.File]::Exists($settingsPath)) { return ConvertTo-WatchdogSettings $watchdogDefaults }
    $json = [IO.File]::ReadAllText($settingsPath, [Text.UTF8Encoding]::new($false, $true))
    if (!$json.TrimStart().StartsWith('{')) { throw 'The settings file must contain a JSON object.' }
    # Preserve literal commands that look like dates on newer PowerShell versions.
    $jsonOptions = @{}
    if ($IsLinux) { $jsonOptions.DateKind = 'String' }
    $document = ConvertFrom-Json -InputObject $json -ErrorAction Stop @jsonOptions
    if ($document -isnot [pscustomobject]) { throw 'The settings file must contain a JSON object.' }
    $values = [ordered]@{}
    foreach ($property in $document.PSObject.Properties) {
        $values[$property.Name] = $property.Value
        if (!$watchdogDefaults.Contains($property.Name)) { $script:watchdogExtraSettings[$property.Name] = $property.Value }
    }
    # Keep the saved hosts on older installations that lack a local group map.
    $script:legacyAppSelection = $values.CLOSE_APPS -is [array] -and $values.CLOSE_APPS[0] -is [string]
    if ($script:legacyAppSelection -and ![IO.File]::Exists($legacyAppsPath)) {
        $script:missingAppGroups = $true
        $values.CLOSE_APPS = @()
        $values.DRY_RUN = $true
    }
    $validated = ConvertTo-WatchdogSettings $values
    # Preserve future editor fields separately from the worker's action data.
    if (!$script:legacyAppSelection) {
        foreach ($app in $values.CLOSE_APPS) {
            $extras = [ordered]@{}
            foreach ($field in $app.PSObject.Properties) {
                if ($field.Name -notin 'Image','Enabled') { $extras[$field.Name] = $field.Value }
            }
            if ($extras.Count) { $script:watchdogAppExtras[$app.Image] = $extras }
        }
    }
    return $validated
}

# END WATCHDOG MODEL

# Serialize appends and rotation with the Settings opening cleanup.
function Enter-WatchdogGate([string]$name, [int]$timeout) {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $gate = [Threading.Mutex]::new($false, "Global\NetworkWatchdog.$name.$sid")
    try {
        try { $entered = $gate.WaitOne($timeout) }
        catch [Threading.AbandonedMutexException] { $entered = $true }
        if (!$entered) { throw 'Watchdog is busy.' }
        return $gate
    } catch { $gate.Dispose(); throw }
}
# File.Exists also returns false on access errors. Only a missing marker means no prior opt-out.
function Test-WatchdogStartupOptOut {
    try {
        [void][IO.File]::GetAttributes($startupDisabledPath)
        return $true
    } catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return $false }
}
# END WATCHDOG CONFIGURATION

function Exit-WatchdogGate($gate) {
    $gate.ReleaseMutex()
    $gate.Dispose()
}

# BEGIN WATCHDOG EVENTS
function Write-WatchdogEvent([string]$Message, [string]$ConsoleDetail) {
    $stamp = [DateTimeOffset]::Now.ToString('yyyy-MM-dd HH:mm:ss zzz', [Globalization.CultureInfo]::InvariantCulture)
    $line = "$stamp  $Message"
    Write-Host "$line $ConsoleDetail"
    try {
        $gate = Enter-WatchdogGate 'Events' 5000
        try {
            [void][IO.Directory]::CreateDirectory($watchdogDirectory)
            $file = [IO.FileInfo]::new($eventPath)
            if ($file.Exists -and $file.Length -ge 1MB) {
                $archive = $eventPath + '.1'
                [IO.File]::Delete($archive)
                [IO.File]::Move($eventPath, $archive)
            }
            [IO.File]::AppendAllText($eventPath, $line + [Environment]::NewLine)
        } finally { Exit-WatchdogGate $gate }
    } catch {
        Write-Warning 'Could not write event history. Check local storage and account permissions.'
    }
}

function Test-WatchdogReply([string]$Name) {
    $ping = [Net.NetworkInformation.Ping]::new()
    try {
        # Include name resolution in the outer timeout.
        $task = $ping.SendPingAsync($Name, 5000)
        return $task.Wait(10000) -and $task.Result.Status -eq 'Success'
    } catch { return $false }
    finally { $ping.Dispose() }
}

# END WATCHDOG EVENTS

# BEGIN WATCHDOG PROBES
function Get-WatchdogCheck($Settings, [hashtable]$Failures, [string[]]$Names, [string[]]$RecoveryHosts) {
    $failed = [Collections.Generic.List[string]]::new()
    $recovered = $true
    $allHostsReplied = $true
    for ($index = 0; $index -lt $Names.Count; $index++) {
        if ($index -gt 0 -and $Settings.HOST_PING_DELAY -gt 0) {
            Wait-WatchdogDelay $Settings.HOST_PING_DELAY
        }
        $name = $Names[$index]
        if (Test-WatchdogReply $name) {
            if ($Failures[$name] -gt 0) { Write-WatchdogEvent "Reply restored from host #$($index + 1)." $name }
            $Failures[$name] = 0
            Write-Host "Reply from $name."
            continue
        }
        $allHostsReplied = $false
        if ($name -in $RecoveryHosts) { $recovered = $false }
        if ($Failures[$name] -eq 0) { Write-WatchdogEvent "No reply from host #$($index + 1)." $name }
        if ($Failures[$name] -lt $Settings.MAX_FAILS) { $Failures[$name]++ }
        Write-Host ('{0}: {1}/{2} consecutive misses' -f $name, $Failures[$name], $Settings.MAX_FAILS)
        if ($Failures[$name] -ge $Settings.MAX_FAILS) { $failed.Add($name) }
    }

    $triggerHosts = @($failed | Where-Object { $_ -in $RecoveryHosts })
    $triggered = if ($Settings.FAILURE_RULE -eq 'All') {
        $triggerHosts.Count -eq $Names.Count
    } else {
        $triggerHosts.Count -gt 0
    }
    return @{
        Triggered = $triggered
        TriggerHosts = $triggerHosts
        Recovered = $recovered
        AllHostsReplied = $allHostsReplied
    }
}
# END WATCHDOG PROBES

function Get-WatchdogAppMatches($Processes, [string[]]$Images, [int[]]$WatchdogIds) {
    # Match a single snapshot literally, including names containing brackets.
    $targets = [Collections.Generic.HashSet[string]]::new($Images, [StringComparer]::OrdinalIgnoreCase)
    foreach ($process in $Processes) {
        if ($process.Id -le 4 -or $process.Id -in $WatchdogIds) { continue }
        if ($targets.Contains($process.ProcessName + '.exe')) { $process }
    }
}

function Invoke-WatchdogResponse($Settings) {
    if ($Settings.LOCK_WORKSTATION) {
        if ($Settings.DRY_RUN) {
            Write-WatchdogEvent 'Dry run: would lock the workstation.'
        } else {
            if ($workerProcess.HasExited) { exit 1 }
            $code = Invoke-WatchdogCommand 'rundll32.exe' 'user32.dll,LockWorkStation'
            if ($code -eq 0) { Write-WatchdogEvent 'Requested workstation lock.' }
            else { Write-WatchdogEvent "Could not confirm the lock request (code $code)." }
        }
    }
    # A running worker may still have the previous version's IDs in state.xml.
    $appNumbers = @{}
    $position = 0
    $images = foreach ($app in (ConvertTo-WatchdogApps @($Settings.CLOSE_APPS))) {
        $position++
        if (!$app.Enabled) { continue }
        if ($Settings.DRY_RUN) {
            Write-WatchdogEvent "Dry run: would force-close app #$position." $app.Image
        } elseif (!$env:WATCHDOG_SUPERVISOR_PID -and $app.Image -eq 'powershell.exe') {
            Write-WatchdogEvent "Skipped app #$position because the older supervisor has no recorded process ID."
        } else {
            $appNumbers[$app.Image] = $position
            $app.Image
        }
    }
    if ($Settings.DRY_RUN -or !$images) { return }

    $watchdogIds = @($PID, $workerProcess.Id, [int]$env:WATCHDOG_SUPERVISOR_PID)
    $snapshot = Get-Process -ErrorAction SilentlyContinue
    try {
        foreach ($process in (Get-WatchdogAppMatches $snapshot $images $watchdogIds)) {
            $image = $process.ProcessName + '.exe'
            if ($workerProcess.HasExited) { exit 1 }
            try {
                Stop-Process -InputObject $process -Force -ErrorAction Stop
                Write-WatchdogEvent "Force-closed app #$($appNumbers[$image])." $image
            } catch {
                Write-WatchdogEvent "Could not close app #$($appNumbers[$image]). Check permissions." $image
            }
        }
    } finally {
        foreach ($process in $snapshot) { $process.Dispose() }
    }
}

# BEGIN WATCHDOG RECOVERY
function New-WatchdogRecoveryStartInfo([string]$Kind, [string]$Value) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.UseShellExecute = $false
    if ($Kind -eq 'App') {
        $info.FileName = $Value
        $info.WorkingDirectory = [IO.Path]::GetDirectoryName($Value)
    } elseif ($IsLinux) {
        $info.FileName = '/bin/sh'
        $info.ArgumentList.Add('-c')
        $info.ArgumentList.Add($Value)
        $info.WorkingDirectory = $HOME
    } else {
        # cmd /s consumes just the outer quotes. Preserve the user's inner quoting.
        $info.FileName = [IO.Path]::Combine([Environment]::SystemDirectory, 'cmd.exe')
        $info.Arguments = '/d /v:off /s /c "' + $Value + '"'
        $info.WorkingDirectory = [Environment]::SystemDirectory
        $info.CreateNoWindow = $true
    }
    foreach ($key in @($info.EnvironmentVariables.Keys)) {
        if ($key -like 'WATCHDOG_*') { $info.EnvironmentVariables.Remove($key) }
    }
    return $info
}

function Start-WatchdogRecoveryAction($Kind, $Value) {
    $info = New-WatchdogRecoveryStartInfo $Kind $Value
    $child = [Diagnostics.Process]::Start($info)
    if (!$child) { throw 'Could not start a recovery action.' }
    # Do not wait for an interactive app or a long-running command to finish.
    $child.Dispose()
}

function Invoke-WatchdogRecovery($Settings) {
    foreach ($kind in 'App','Command') {
        $position = 0
        $entries = if ($kind -eq 'App') { $Settings.RECOVERY_APPS } else { $Settings.RECOVERY_COMMANDS }
        foreach ($entry in $entries) {
            $position++
            if (!$entry.Enabled) { continue }
            $label = if ($kind -eq 'App') { "recovery app #$position" } else { "recovery command #$position" }
            if ($Settings.DRY_RUN) {
                Write-WatchdogEvent "Dry run: would start $label."
                continue
            }
            Assert-WatchdogWorker
            try {
                Start-WatchdogRecoveryAction $kind $entry.Value
                if ($kind -eq 'Command' -and $IsLinux) { Write-WatchdogEvent "Submitted $label to the shell." }
                elseif ($kind -eq 'Command') { Write-WatchdogEvent "Submitted $label to Command Prompt." }
                else { Write-WatchdogEvent "Started $label." }
            } catch {
                # Process exceptions can contain a private path or the command line.
                Write-WatchdogEvent "Could not start $label. Review Recovery response in Settings."
            }
        }
    }
}

# END WATCHDOG RECOVERY

function Invoke-WatchdogCommand([string]$FileName, [string]$Arguments) {
    if ($workerProcess.HasExited) { exit 1 }
    $path = Join-Path $env:SystemRoot ('System32\' + $FileName)
    $process = $null
    try {
        $info = [Diagnostics.ProcessStartInfo]::new($path, $Arguments)
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $process = [Diagnostics.Process]::Start($info)
        if (!$process.WaitForExit(10000)) { return 1460 }
        return $process.ExitCode
    } catch { return 1 }
    finally { if ($process) { $process.Dispose() } }
}

# Windows worker and shutdown operations used by the monitoring loop.
function Wait-WatchdogDelay([int]$Seconds) {
    if ($workerProcess.WaitForExit(1000 * $Seconds)) { exit 1 }
}

function Assert-WatchdogWorker {
    if ($workerProcess.HasExited) { exit 1 }
}

function Initialize-WatchdogShutdown {
    $startupAbortCode = Invoke-WatchdogCommand shutdown.exe '/a'
    if ($startupAbortCode -eq 0) { Write-WatchdogEvent 'Canceled a pending shutdown at startup.' }
    elseif ($startupAbortCode -ne 1116) { Write-WatchdogEvent "Startup shutdown cancellation failed (Windows code $startupAbortCode)." }
}

function Stop-WatchdogShutdown {
    $abortCode = Invoke-WatchdogCommand shutdown.exe '/a'
    if ($abortCode -eq 0) {
        Write-WatchdogEvent 'Hosts recovered. Canceled the scheduled Windows shutdown.'
    } elseif ($abortCode -eq 1116) {
        Write-WatchdogEvent 'Hosts recovered. Windows has no shutdown pending.'
    } else {
        Write-WatchdogEvent "Hosts recovered, but Windows shutdown cancellation failed (code $abortCode). Will retry."
    }
    return $abortCode -in 0, 1116
}

function Start-WatchdogShutdown($seconds, $minutes) {
    $scheduleCode = Invoke-WatchdogCommand shutdown.exe "/s /t $seconds /f"
    if ($scheduleCode -eq 0) {
        Write-WatchdogEvent "Scheduled a forced shutdown in $minutes minutes."
    } elseif ($scheduleCode -in 1115, 1190) {
        Write-WatchdogEvent 'Windows already has a pending shutdown. Check the countdown in Windows.'
    } elseif ($scheduleCode -eq 1460) {
        Write-WatchdogEvent 'Shutdown request timed out. Check Windows before retrying. The monitor will check for recovery.'
    } else {
        Write-WatchdogEvent "Could not schedule shutdown (Windows code $scheduleCode). Will retry while the outage continues."
    }
    return @{ Pending = $scheduleCode -in 0, 1115, 1190, 1460; Timed = $scheduleCode -eq 0 }
}

function Complete-WatchdogShutdown {
    Write-WatchdogEvent 'Shutdown deadline reached.'
    exit 64
}

# BEGIN WATCHDOG MONITOR
function Initialize-WatchdogWorker([string]$Mode, [hashtable]$State) {
    # The supervisor captures one validated snapshot before any worker starts.
    # Even an interrupted console or a retry must not pick up a later Apply.
    if (!$State) {
        try {
            if ($checkOnly) {
                $settings = ConvertTo-WatchdogSettings $watchdogDefaults
                $settings.STARTUP_GRACE_SECONDS = 0
            } else { $settings = Read-WatchdogSettings }
            if ($script:missingAppGroups) {
                Write-WatchdogEvent 'Older app groups unavailable. Running in dry run. Choose apps again in Settings.'
            }
        } catch {
            $settings = ConvertTo-WatchdogSettings $watchdogDefaults
            $settings.DRY_RUN = $true
            Write-WatchdogEvent 'Could not load settings. Using dry-run defaults. Open Settings to repair the saved file.'
        }
        $failures = @{}
        foreach ($name in ($settings.TARGETS -split ' ')) { $failures[$name] = 0 }
        $State = @{
            Settings = $settings
            Failures = $failures
            Responding = $false
            RecoveryPending = $false
            Countdown = $false
            Deadline = $null
            ShutdownExpired = $false
        }
    }
    if ($Mode -eq 'snapshot') { return $State }

    $settings = $State.Settings
    $names = @($settings.TARGETS -split ' ')
    $activity = if ($settings.DRY_RUN) { 'dry run' } else { 'live' }
    Write-WatchdogEvent ('Monitoring started ({0}, {1} rule, {2} consecutive misses). Host count: {3}.' -f
        $activity, $settings.FAILURE_RULE, $settings.MAX_FAILS, $names.Count) ($names -join ', ')

    if ($Mode -eq 'supervised' -and !$env:WATCHDOG_RETRY -and $settings.SCHEDULE_SHUTDOWN -and -not $settings.DRY_RUN) {
        Initialize-WatchdogShutdown
    }

    if ($Mode -eq 'supervised' -and $settings.STARTUP_GRACE_SECONDS -gt 0) {
        Write-WatchdogEvent "Startup grace period: first check in $($settings.STARTUP_GRACE_SECONDS) seconds."
        Wait-WatchdogDelay $settings.STARTUP_GRACE_SECONDS
    }

    return $State
}

function Invoke-WatchdogCheckStep([hashtable]$State, [string]$Mode) {
    $settings = $State.Settings
    $names = @($settings.TARGETS -split ' ')
    $recoveryHosts = $names
    if ($settings.FAILURE_RULE -eq 'Required') { $recoveryHosts = @($settings.REQUIRED_HOSTS -split ' ') }
    $clockRate = [Diagnostics.Stopwatch]::Frequency
    $wasMonitoringNormally = -not $State.Responding

    if ($Mode -eq 'interrupted') {
        $triggerDetail = 'Worker exited unexpectedly. Starting the failure response.'
        $check = @{ Triggered = $true; Recovered = $false; AllHostsReplied = $false }
    } else {
        $check = Get-WatchdogCheck $settings $State.Failures $names $recoveryHosts
        Assert-WatchdogWorker
        # Only a real threshold breach arms recovery. An interrupted console
        # starts the existing failure response but proves no host was down.
        if (!$checkOnly -and $check.Triggered) { $State.RecoveryPending = $true }
        $triggerDetail = 'Failure threshold reached by {0} host(s).' -f $check.TriggerHosts.Count
    }

    if ($State.Responding -and $check.Recovered) {
        if ($State.Countdown -and -not $settings.DRY_RUN) {
            $canceled = Stop-WatchdogShutdown
        } else {
            $canceled = $true
            if ($State.Countdown -and -not $State.ShutdownExpired) {
                Write-WatchdogEvent 'Dry run: hosts recovered. Would cancel the scheduled shutdown.'
            } else {
                Write-WatchdogEvent 'Hosts recovered. Resuming normal monitoring.'
            }
        }
        if ($canceled) {
            $State.Responding = $false
            $State.Countdown = $false
            $State.Deadline = $null
            $State.ShutdownExpired = $false
        }
    }

    # Required hosts can cancel a shutdown before the rest return. Keep this
    # separate from Responding until every host replies in one fresh round.
    if ($State.RecoveryPending -and !$State.Responding -and $check.AllHostsReplied -and !$checkOnly) {
        $State.RecoveryPending = $false
        Invoke-WatchdogRecovery $settings
    }

    if (-not $State.Responding -and $check.Triggered) {
        # Record intent before any live action. A failed state write after a
        # shutdown request must never start a fresh, unaware countdown.
        if (!$settings.DRY_RUN) { [IO.File]::WriteAllText($responseMarker, 'pending') }
        $State.Responding = $true
        Write-WatchdogEvent $triggerDetail
        Invoke-WatchdogResponse $settings
    }

    if ($State.Responding -and $settings.SCHEDULE_SHUTDOWN -and -not $State.Countdown) {
        $seconds = 60 * $settings.SHUTDOWN_DELAY_MINUTES
        $scheduleStarted = [Diagnostics.Stopwatch]::GetTimestamp()
        if ($settings.DRY_RUN) {
            $schedule = @{ Pending = $true; Timed = $true }
            Write-WatchdogEvent "Dry run: would schedule a forced shutdown in $($settings.SHUTDOWN_DELAY_MINUTES) minutes."
        } else {
            $schedule = Start-WatchdogShutdown $seconds $settings.SHUTDOWN_DELAY_MINUTES
        }
        if ($schedule.Pending) { $State.Countdown = $true }
        if ($schedule.Timed) { $State.Deadline = $scheduleStarted + ([long]$seconds * $clockRate) }
    }

    if ($null -ne $State.Deadline) {
        $remaining = [Math]::Ceiling(($State.Deadline - [Diagnostics.Stopwatch]::GetTimestamp()) / $clockRate)
        if ($remaining -le 0) {
            if (-not $settings.DRY_RUN) {
                Complete-WatchdogShutdown
            }
            Write-WatchdogEvent 'Dry run: shutdown deadline reached. Monitoring continues.'
            $State.ShutdownExpired = $true
            $State.Deadline = $null
        } else {
            Write-Host ('Time until {0}shutdown: {1}' -f $(if ($settings.DRY_RUN) { 'simulated ' }), [TimeSpan]::FromSeconds($remaining))
        }
    }

    if (!$checkOnly -and $wasMonitoringNormally -and $check.AllHostsReplied) {
        Clear-Host
        Write-Host 'All hosts replied.'
    }

    $interval = $settings.NORMAL_INTERVAL
    if ($State.Countdown -and -not $State.ShutdownExpired) { $interval = $settings.COUNTDOWN_INTERVAL }
    if ($null -ne $State.Deadline) { $interval = [Math]::Min($interval, [Math]::Max(0, $remaining)) }
    return [int]$interval
}
# END WATCHDOG MONITOR

function Assert-WatchdogState($State) {
    if ($State -isnot [hashtable] -or $State.Settings -isnot [Collections.IDictionary] -or
        $State.Failures -isnot [hashtable] -or $State.Responding -isnot [bool] -or
        $State.RecoveryPending -isnot [bool] -or
        $State.Countdown -isnot [bool] -or $State.ShutdownExpired -isnot [bool] -or
        ($null -ne $State.Deadline -and $State.Deadline -isnot [long]) -or
        ($State.Countdown -and !$State.Responding)) { throw 'Invalid worker state.' }
    $values = $State.Settings
    foreach ($key in $watchdogDefaults.Keys) {
        if (!$values.Contains($key)) { throw 'Incomplete worker settings.' }
    }
    foreach ($key in 'CLOSE_APPS','RECOVERY_APPS','RECOVERY_COMMANDS') {
        if ($values[$key] -isnot [Collections.IList]) { throw 'Invalid worker action list.' }
        $values[$key] = @($values[$key])
    }
    $State.Settings = ConvertTo-WatchdogSettings $values
    foreach ($name in ($State.Settings.TARGETS -split ' ')) {
        $misses = $State.Failures[$name]
        if ($misses -isnot [int] -or $misses -lt 0 -or $misses -gt $State.Settings.MAX_FAILS) {
            throw 'Invalid worker counters.'
        }
    }
}

function Test-WatchdogRetry([int]$ExitCode, [string]$Marker) {
    if ($ExitCode -ne 70) { return $false }
    if ([IO.File]::Exists($Marker)) {
        throw 'Live response interrupted. A Windows shutdown may still be pending.'
    }
    return $true
}

if ($WorkerMode) {
    $pidPath = Join-Path $env:WATCHDOG_WORKER_DIR 'worker.pid'
    $statePath = Join-Path $env:WATCHDOG_WORKER_DIR 'state.xml'
    $responseMarker = Join-Path $env:WATCHDOG_WORKER_DIR 'response.pending'

    # A worker can start before Start-Process returns its PID to the supervisor.
    for ($attempt = 0; $attempt -lt 40 -and -not [IO.File]::Exists($pidPath); $attempt++) {
        Start-Sleep -Milliseconds 50
    }
    $workerId = [int][IO.File]::ReadAllText($pidPath)
    $workerProcess = [Diagnostics.Process]::GetProcessById($workerId)
    try {
        if ($workerProcess.HasExited) { exit 1 }
        $state = Import-Clixml -LiteralPath $statePath
        Assert-WatchdogState $state
        if ($checkOnly -and (!$state.Settings.DRY_RUN -or $state.Settings.TARGETS -ne '127.0.0.1')) {
            throw 'Unexpected settings during the isolated check.'
        }
        if ($InitializeWorker) {
            $null = Initialize-WatchdogWorker $WorkerMode $state
            exit 0
        }
        $exitCode = 100 + (Invoke-WatchdogCheckStep $state $WorkerMode)
        if ($workerProcess.HasExited) { exit 1 }
        $state | Export-Clixml -LiteralPath ($statePath + '.tmp') -Depth 5
        [IO.File]::Replace(($statePath + '.tmp'), $statePath, [NullString]::Value)
        if (!$state.Responding) { [IO.File]::Delete($responseMarker) }
        exit $exitCode
    } finally {
        $workerProcess.Dispose()
    }
}

if (!$WorkerCode -or !$RuntimeCode) { throw 'The JAM Network Watchdog launcher is required.' }

$ownsMutex = $false
$mutexName = 'Local\NetworkWatchdog.Supervisor'
if ($checkOnly) { $mutexName += '.Check.' + $PID }
$mutex = [Threading.Mutex]::new($true, $mutexName, [ref]$ownsMutex)
$detached = $null

try {
    if (-not $ownsMutex) {
        return
    }
    if (!$checkOnly) {
        # Settings can now safely replace or remove the original launcher.
        $detached = [Threading.EventWaitHandle]::new($true, [Threading.EventResetMode]::ManualReset, 'Local\NetworkWatchdog.DetachedWorker')
        $gate = Enter-WatchdogGate 'Startup' 15000
        try { $initialState = Initialize-WatchdogWorker snapshot }
        finally { Exit-WatchdogGate $gate }
    } else { $initialState = Initialize-WatchdogWorker snapshot }

    Add-Type -Namespace NetworkWatchdog -Name Session -MemberDefinition @"
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        public static extern int GetSystemMetrics(int index);
"@

    # SM_SHUTTINGDOWN is set while the Windows session is ending.
    $sessionEndingMetric = 0x2000
    $mode = 'supervised'
    $cmdPath = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $env:WATCHDOG_SUPERVISOR_PID = [string]$PID
    $env:WATCHDOG_RETRY = $null
    $failures = 0
    $style = if ($checkOnly) { 'Hidden' } else { 'Minimized' }

    while ([NetworkWatchdog.Session]::GetSystemMetrics($sessionEndingMetric) -eq 0) {
        $workerDirectory = Join-Path $watchdogDirectory ('monitor-session-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($workerDirectory)
        $pidPath = Join-Path $workerDirectory 'worker.pid'
        $temporaryPidPath = $pidPath + '.tmp'
        $responseMarker = Join-Path $workerDirectory 'response.pending'
        $env:WATCHDOG_WORKER_DIR = $workerDirectory
        $env:WATCHDOG_LAUNCHER = Join-Path $workerDirectory 'worker.cmd'
        $env:WATCHDOG_RUNTIME = Join-Path $workerDirectory 'watchdog-cmd-runtime.ps1'
        $cmdLock = $runtimeLock = $null
        $worker = $null
        try {
            # CMD reopens its script between commands. Keep both scripts private
            # and read-only for this worker, independent of the Startup folder.
            [IO.File]::WriteAllText($env:WATCHDOG_LAUNCHER, $WorkerCode)
            $cmdLock = [IO.File]::OpenRead($env:WATCHDOG_LAUNCHER)
            [IO.File]::WriteAllText($env:WATCHDOG_RUNTIME, $RuntimeCode)
            $runtimeLock = [IO.File]::OpenRead($env:WATCHDOG_RUNTIME)
            $initialState | Export-Clixml -LiteralPath (Join-Path $workerDirectory 'state.xml') -Depth 5
            # Use a separate console. Expand the batch path once, including any literal percent signs in it.
            $arguments = '/d /v:off /c ""%WATCHDOG_LAUNCHER%" {0}"' -f $mode
            $worker = Start-Process -FilePath $cmdPath -ArgumentList $arguments -WindowStyle $style -PassThru
            [IO.File]::WriteAllText($temporaryPidPath, [string]$worker.Id)
            [IO.File]::Move($temporaryPidPath, $pidPath)
            $worker.WaitForExit()
            $workerExit = $worker.ExitCode
            if ($checkOnly) {
                if ($worker.ExitCode -ne 64) { throw "Check worker failed ($($worker.ExitCode))." }
                $result = Import-Clixml -LiteralPath (Join-Path $workerDirectory 'state.xml')
                if (!$result.Settings.DRY_RUN -or $result.Settings.TARGETS -ne '127.0.0.1' -or
                    $result.Failures['127.0.0.1'] -ne 0) { throw 'The loopback check failed.' }
                $checkPassed = $true
            }
            if ($worker.ExitCode -eq 64) {
                break
            }
            $retry = Test-WatchdogRetry $workerExit $responseMarker
        } finally {
            if ($worker) { $worker.Dispose() }
            if ($cmdLock) { $cmdLock.Dispose() }
            if ($runtimeLock) { $runtimeLock.Dispose() }
            try {
                [IO.File]::Delete($temporaryPidPath)
                [IO.File]::Delete($pidPath)
                [IO.File]::Delete($env:WATCHDOG_LAUNCHER)
                [IO.File]::Delete($env:WATCHDOG_RUNTIME)
                [IO.File]::Delete($responseMarker)
                [IO.File]::Delete((Join-Path $workerDirectory 'state.xml.tmp'))
                [IO.File]::Delete((Join-Path $workerDirectory 'state.xml'))
                [IO.Directory]::Delete($workerDirectory)
            } catch {
                if ($checkOnly) { throw }
                Write-WatchdogEvent 'Could not remove temporary monitor files. Check local storage permissions.'
            }
        }

        # A failed script or state write is not a deliberate window interruption.
        if ($retry) {
            $failures++
            if ($failures -ge 3) { throw 'Repeated monitor errors.' }
            Write-WatchdogEvent 'Internal monitor error. Retrying without triggering a failure response.'
            $mode = 'supervised'
            $env:WATCHDOG_RETRY = '1'
            Start-Sleep -Seconds 5
        } else {
            $failures = 0
            $mode = 'interrupted'
            $env:WATCHDOG_RETRY = $null
        }
        # Give Windows time to signal logoff and avoid rapid relaunches on a crash.
        Start-Sleep -Milliseconds 1000
    }
} catch {
    if ($checkOnly) { throw }
    $message = 'Monitoring stopped. A Windows shutdown may still be pending. Check Windows immediately. See Cancel a pending shutdown in README.md. Check script permissions and free space before restarting.'
    Write-WatchdogEvent $message
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show($message, 'JAM Network Watchdog', 'OK', 'Error')
    } catch { Write-Warning $message }
} finally {
    if ($detached) { $detached.Dispose() }
    if ($ownsMutex) {
        $mutex.ReleaseMutex()
    }
    $mutex.Dispose()
    if ($checkOnly -and [IO.Directory]::Exists($checkRoot)) {
        if ([IO.Directory]::Exists($watchdogDirectory)) {
            [IO.File]::Delete($eventPath)
            [IO.Directory]::Delete($watchdogDirectory)
        }
        [IO.Directory]::Delete($checkRoot)
    }
}
if ($checkOnly) {
    if (!$checkPassed) { throw 'No check completed.' }
    Write-Output 'PASS: isolated monitor started, checked loopback in dry run, exited and cleaned up.'
}
