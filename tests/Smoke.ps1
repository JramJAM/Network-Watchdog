# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Run in a fresh Windows PowerShell 5.1 process with -STA.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'src'
$batch = [IO.File]::ReadAllText((Join-Path $root 'JAM Network Watchdog.bat'))
$launcher = [IO.File]::ReadAllText((Join-Path $root 'JAM Network Watchdog Settings.bat'))
if ($batch -cnotmatch '(?m)^title JAM Network Watchdog\r?$' -or
    $launcher -cnotmatch '(?m)^title JAM Network Watchdog Settings\r?$') { throw 'Unexpected launcher title.' }
if (!$batch.Contains("[IO.Path]::Combine(`$startup, 'JAM Network Watchdog.bat')") -or
    !$batch.Contains("[IO.Path]::Combine(`$startup, 'watchdog.bat')") -or
    !$batch.Contains('if (-not [IO.File]::Exists($startupCopy) -and -not [IO.File]::Exists($legacyCopy))')) {
    throw 'Startup must recognize both launcher names before creating a copy.'
}
if (!$launcher.Contains('%~dp0src\watchdog-settings.ps1') -or !$launcher.Contains('%~dp0watchdog-settings.ps1') -or
    !$launcher.Contains('if /i "%~nx0"=="settings.bat" set "WATCHDOG_EDITOR=%~dp0app\watchdog-settings.ps1"')) {
    throw 'Settings launcher target changed.'
}
foreach ($file in 'watchdog-settings.ps1', 'watchdog-recovery.ps1', 'watchdog-theme.ps1', 'watchdog-palettes.ps1', 'watchdog-theme-library.ps1') {
    [void][scriptblock]::Create([IO.File]::ReadAllText((Join-Path $src $file)))
}
$marker = [regex]::Match($batch, '(?m)^:embedded_supervisor\r?\n')
if (!$marker.Success) { throw 'Missing embedded supervisor.' }
$supervisor = [scriptblock]::Create($batch.Substring($marker.Index + $marker.Length))
$config = [regex]::Match($batch, '(?ms)^# BEGIN WATCHDOG CONFIGURATION\r?\n(.*?)^# END WATCHDOG CONFIGURATION\s*$')
if (!$config.Success) { throw 'Missing settings definitions.' }

$originalData = $env:LOCALAPPDATA
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ('JAM-Network-Watchdog-test-' + [guid]::NewGuid().ToString('N'))
$directory = Join-Path $sandbox 'NetworkWatchdog'
$fixture = Join-Path $directory 'settings.json'
$legacyFixture = Join-Path $directory 'legacy-apps.json'
$oldTargets = Join-Path $directory 'default-targets.txt'
try {
    [void][IO.Directory]::CreateDirectory($directory)
    $env:LOCALAPPDATA = $sandbox
    # A leftover defaults file must never change fresh settings or enable live actions.
    [IO.File]::WriteAllText($oldTargets, 'example.invalid')
    # Load the same configuration block as the editor, never the supervisor loop.
    . ([scriptblock]::Create($config.Groups[1].Value))
    if ($settingsPath -ne $fixture -or $legacyAppsPath -ne $legacyFixture) { throw 'Settings path escaped the sandbox.' }
    $settings = Read-WatchdogSettings
    if (!$settings.DRY_RUN -or $settings.TARGETS -ne '127.0.0.1' -or $settings.REQUIRED_HOSTS -or
        $settings.CLOSE_APPS -isnot [array] -or $settings.CLOSE_APPS.Count) { throw 'Unexpected first-run settings.' }
    $settings.TARGETS = '127.0.0.1 localhost'
    $settings.FAILURE_RULE = 'Required'
    $settings.REQUIRED_HOSTS = 'localhost'
    function Read-TestSettings($entries) {
        $settings.CLOSE_APPS = $entries
        [IO.File]::WriteAllText($fixture, ($settings | ConvertTo-Json -Depth 4))
        return Read-WatchdogSettings
    }
    $loaded = Read-TestSettings $settings.CLOSE_APPS
    if (!$loaded.DRY_RUN -or $loaded.REQUIRED_HOSTS -ne 'localhost' -or
        $loaded.TARGETS -ne $settings.TARGETS) { throw 'Settings round trip failed.' }
    if ($loaded.CLOSE_APPS.Count) { throw 'Unexpected default app selection.' }
    $loaded.REQUIRED_HOSTS = 'unlisted.invalid'
    $rejected = $false
    try { [void](ConvertTo-WatchdogSettings $loaded) } catch { $rejected = $true }
    if (!$rejected) { throw 'Accepted a required host outside the monitored list.' }

    $settings.DRY_RUN = $false
    $unmapped = Read-TestSettings @('GroupOne')
    $settings.DRY_RUN = $true
    if (!$script:missingAppGroups -or !$unmapped.DRY_RUN -or $unmapped.CLOSE_APPS.Count -or
        $unmapped.TARGETS -ne $settings.TARGETS) { throw 'Missing local app groups did not fail safely.' }
    $groups = [ordered]@{ GroupOne = @('Example One.exe', 'Example Helper.exe'); GroupTwo = @('Example Two.exe') }
    [IO.File]::WriteAllText($legacyAppsPath, ($groups | ConvertTo-Json))
    $legacy = Read-TestSettings @('GroupOne')
    $selected = @($legacy.CLOSE_APPS | Where-Object Enabled | ForEach-Object Image)
    if ($script:missingAppGroups -or $legacy.CLOSE_APPS.Count -ne 3 -or
        ($selected -join ',') -cne 'Example One.exe,Example Helper.exe') { throw 'Local app group selection changed.' }
    $empty = Read-TestSettings @()
    if ($empty.CLOSE_APPS -isnot [array] -or $empty.CLOSE_APPS.Count) { throw 'Empty app list changed.' }
    $image = "Sample $([char]0x03A9) [1].exe"
    $apps = @(@{ Image = $image; Enabled = $true })
    $one = Read-TestSettings $apps
    if ($one.CLOSE_APPS -isnot [array] -or $one.CLOSE_APPS.Count -ne 1 -or
        $one.CLOSE_APPS[0].Image -cne $image) { throw 'Single app name changed.' }
    $apps += @(1..125 | ForEach-Object { @{ Image = "Test App $_.exe"; Enabled = ($_ % 2 -eq 0) } })
    $many = Read-TestSettings $apps
    if ($many.CLOSE_APPS.Count -ne $apps.Count) { throw 'Long list lost apps.' }

    # Exercise matching on synthetic processes. Keep the actual response in dry run.
    foreach ($functionName in 'Get-WatchdogAppMatches', 'Invoke-WatchdogResponse') {
        $definition = $supervisor.Ast.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
        }, $false)
        if (!$definition) { throw "Missing function $functionName." }
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    $snapshot = @(
        @{ Id = 10; ProcessName = 'Example [1]' }
        @{ Id = 11; ProcessName = 'example [1]' }
        @{ Id = 12; ProcessName = 'Example 1' }
        @{ Id = 13; ProcessName = 'Example [1] Helper' }
        @{ Id = 14; ProcessName = 'cmd' }
        @{ Id = 15; ProcessName = 'powershell' }
        @{ Id = 16; ProcessName = 'powershell' }
        @{ Id = 17; ProcessName = 'cmd' }
    )
    $ids = @(14, 15, 16)
    $matched = @(Get-WatchdogAppMatches $snapshot 'EXAMPLE [1].EXE' $ids)
    if (($matched.Id -join ',') -ne '10,11') { throw 'App matching must be literal and case-insensitive.' }
    $matched = @(Get-WatchdogAppMatches $snapshot @('cmd.exe', 'powershell.exe') $ids)
    if (($matched.Id -join ',') -ne '17') { throw 'JAM Network Watchdog processes must be excluded.' }
    function Invoke-WatchdogCommand { throw 'Unexpected system command.' }
    function Get-Process { throw 'Unexpected process enumeration.' }
    function Start-Process { throw 'Unexpected process launch.' }
    function Stop-Process { throw 'Unexpected process termination.' }
    $events = [Collections.Generic.List[string]]::new()
    function Write-WatchdogEvent([string]$Message) { $events.Add($Message) }
    $many.LOCK_WORKSTATION = $false
    $many.SCHEDULE_SHUTDOWN = $false
    $state = [Management.Automation.PSSerializer]::Deserialize([Management.Automation.PSSerializer]::Serialize($many, 5))
    if ($state.DRY_RUN -ne $true) { throw 'Expected dry run.' }
    Invoke-WatchdogResponse $state
    $expected = for ($index = 0; $index -lt $apps.Count; $index++) {
        if ($apps[$index].Enabled) { "Dry run: would force-close app #$($index + 1)." }
    }
    if (($events -join "`n") -cne ($expected -join "`n")) { throw 'Dry run did not match the enabled apps.' }
    $events.Clear()
    $state.CLOSE_APPS = @()
    Invoke-WatchdogResponse $state
    if ($events.Count) { throw 'Empty app list triggered an action.' }
    $state.CLOSE_APPS = @('GroupOne')
    Invoke-WatchdogResponse $state
    if ($events.Count -ne 2) { throw 'Legacy worker state lost local app selections.' }

    function Assert-RejectedApps($entries) {
        try { $null = Read-TestSettings $entries } catch { return }
        throw "Accepted invalid apps: $($entries | ConvertTo-Json -Compress)"
    }
    Assert-RejectedApps 'GroupOne'
    Assert-RejectedApps @('GroupOne', 'GroupOne')
    Assert-RejectedApps @('Unknown')
    Assert-RejectedApps @(@{ Image = 'Sample.exe'; Enabled = $true }, @{ Image = 'SAMPLE.EXE'; Enabled = $false })
    Assert-RejectedApps @(@{ Image = 'Sample.exe'; Enabled = 'false' })
    foreach ($invalid in '', '.exe', '*.exe', 'a?.exe', 'C:\Sample.exe', 'app" /F ".exe', "bad`nname.exe") {
        Assert-RejectedApps @(@{ Image = $invalid; Enabled = $true })
    }

    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $script:preferredMode = 'System'
    . (Join-Path $src 'watchdog-theme.ps1')
    $appearance = Get-WindowsAppearance
    if (!$appearance.Family -or $appearance.Scale -le 0) { throw 'Windows appearance unavailable.' }
} finally {
    $env:LOCALAPPDATA = $originalData
    [IO.File]::Delete($fixture)
    [IO.File]::Delete($legacyFixture)
    [IO.File]::Delete($oldTargets)
    if ([IO.Directory]::Exists($directory)) { [IO.Directory]::Delete($directory) }
    if ([IO.Directory]::Exists($sandbox)) { [IO.Directory]::Delete($sandbox) }
    if (Test-Path -LiteralPath $sandbox) { throw "Test directory remains at $sandbox" }
}
Write-Output 'PASS: launchers, script parsing, isolated settings, app selection, dry run, validation and Windows appearance.'
