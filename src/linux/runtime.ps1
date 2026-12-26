# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
#requires -Version 7.5
$ErrorActionPreference = 'Stop'
if (!$IsLinux) { throw 'Native Linux PowerShell is required.' }
$checkOnly = $env:WATCHDOG_CHECK_ONLY -eq '1'
$config = $env:XDG_CONFIG_HOME
if (!$config -or ![IO.Path]::IsPathFullyQualified($config)) { $config = Join-Path $HOME '.config' }
$watchdogDirectory = Join-Path $config 'NetworkWatchdog'
$settingsPath = Join-Path $watchdogDirectory 'settings.json'
$eventPath = Join-Path $watchdogDirectory 'watchdog-events.log'
$legacyAppsPath = Join-Path $watchdogDirectory 'legacy-apps.json'
$launcher = Join-Path (Split-Path -Parent $PSScriptRoot) 'JAM Network Watchdog'
[void][IO.Directory]::CreateDirectory($watchdogDirectory)
if ([IO.DirectoryInfo]::new($watchdogDirectory).LinkTarget) { throw 'Unexpected profile link.' }
foreach ($path in $settingsPath,$eventPath,"$eventPath.1",$legacyAppsPath) {
    if ([IO.FileInfo]::new($path).LinkTarget) { throw 'Unexpected profile file link.' }
}

# FileShare.None uses an advisory flock on Linux, released on process exit.
function Enter-WatchdogGate([string]$name, [int]$timeout) {
    $path = Join-Path $watchdogDirectory "$name.lock"
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        try { return [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None') }
        catch [IO.IOException] {
            if ($timer.ElapsedMilliseconds -ge $timeout) { throw 'Watchdog is busy.' }
            Start-Sleep -Milliseconds 30
        }
    } while ($true)
}

function Exit-WatchdogGate($gate) { $gate.Dispose() }

# Generated from the reviewed, marked PowerShell blocks of the Startup launcher.
. (Join-Path $PSScriptRoot 'engine.ps1')
