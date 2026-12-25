# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Run in a fresh Windows PowerShell 5.1 STA with a disposable profile and key.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$root = Split-Path -Parent $PSScriptRoot
$editor = Join-Path $root 'src\watchdog-settings.ps1'
$originalLocal = $env:LOCALAPPDATA
$fixtureId = [guid]::NewGuid().ToString('N')
$sandbox = Join-Path ([IO.Path]::GetTempPath()) "JAM-Watchdog-test-$fixtureId"
$directory = Join-Path $sandbox 'NetworkWatchdog'
$simulated = Join-Path $sandbox 'Startup'
$testKeyPath = "Software\JAM-Watchdog-test-$fixtureId"
$testKey = $null
$fixtureNames = @('JAM Network Watchdog.bat','watchdog.bat')
$currentFile = Join-Path $simulated $fixtureNames[0]
$legacyFile = Join-Path $simulated $fixtureNames[1]
$otherFile = Join-Path $simulated 'Other.bat'
$probe = [Windows.Forms.Timer]@{ Interval = 150 }
$check = @{ Done = $false; Error = $null; Errors = 0; Notices = 0; Legacy = $false }

function Assert-Isolation {
    if (!$SkipStartupCheck -or $startupOptions.Folder -cne $simulated -or
        $startupOptions.KeyPath -cne $testKeyPath -or
        $settingsPath -ne (Join-Path $directory 'settings.json') -or
        $startupDisabledPath -ne (Join-Path $directory 'startup-disabled.flag') -or
        $watchdogPath -ne (Join-Path $root $fixtureNames[0])) {
        throw 'Startup test requires isolated paths and the matching project launcher.'
    }
}

function Assert-StartupButton([bool]$enabled) {
    if (!$startupButton.Visible -or $startupButton.Enabled -ne $enabled -or
        $startupButton.Text -cne 'Disable at startup' -or
        $startupButton.AccessibleName -cne $startupButton.Text -or !$startupButton.AccessibleDescription) {
        throw "Expected an accessible Disable at startup button with Enabled=$enabled."
    }
}

function Set-TestApproval([string]$name, [int]$state) {
    $bytes = [byte[]]::new(12)
    [BitConverter]::GetBytes($state).CopyTo($bytes,0)
    if ($state -eq 3) { [BitConverter]::GetBytes([DateTime]::UtcNow.ToFileTimeUtc()).CopyTo($bytes,4) }
    $testKey.SetValue($name,$bytes,'Binary')
}

function Get-TestSnapshot {
    # Include temporary files, the opt-out, editor state and all test approvals.
    foreach ($folder in $directory,$simulated) {
        if ([IO.Directory]::Exists($folder)) {
            foreach ($file in ([IO.Directory]::GetFiles($folder) | Sort-Object)) {
                $file
                Get-ContentFingerprint ([IO.File]::ReadAllBytes($file))
            }
        }
    }
    foreach ($name in ($testKey.GetValueNames() | Sort-Object)) {
        $name
        $testKey.GetValueKind($name)
        $testKey.GetValue($name) -join ','
    }
    $editorState.Saved
    $editorState.Revision
    Get-FormValues | ConvertTo-Json -Depth 5 -Compress
}

function Invoke-TestClick($button, [switch]$ExpectError) {
    Assert-Isolation
    if (!$button.Enabled) { throw "Unexpected disabled button: $($button.Text)." }
    $before = $check.Errors
    if ($ExpectError) { $snapshot = @(Get-TestSnapshot) -join '|' }
    $button.PerformClick()
    if ($check.Notices) { throw 'Unexpected confirmation or session prompt.' }
    if ($check.Errors -ne ($before + [int]$ExpectError.IsPresent)) {
        throw "Unexpected error count on $($button.Text)."
    }
    if ($ExpectError -and $snapshot -cne (@(Get-TestSnapshot) -join '|')) {
        throw "A failed $($button.Text) changed files, registry values, saved state or edits."
    }
}

function Assert-Applied {
    Assert-StartupButton $true
    if ((Test-WatchdogStartupOptOut) -or [IO.File]::Exists($legacyFile) -or
        (Get-ContentFingerprint ([IO.File]::ReadAllBytes($currentFile))) -cne
        (Get-ContentFingerprint ([IO.File]::ReadAllBytes($watchdogPath)))) {
        throw 'Apply must install exactly the current launcher and remove the legacy copy and opt-out.'
    }
    $record = $testKey.GetValue($fixtureNames[0])
    if ($null -ne $record -and ($testKey.GetValueKind($fixtureNames[0]) -ne 'Binary' -or
        $record.Length -ne 12 -or [BitConverter]::ToUInt32($record,0) -notin 2,6)) {
        throw 'Windows would still disable the current Startup launcher.'
    }
    $savedValues = Read-WatchdogSettings
    if (!$savedValues.DRY_RUN -or $savedValues.TARGETS -cne $hostBox.Text -or
        $savedValues.CLOSE_APPS[0].Image -cne 'Sample.exe' -or !$savedValues.CLOSE_APPS[0].Enabled -or
        $savedValues.RECOVERY_APPS[0].Value -cne $sampleApp -or $savedValues.RECOVERY_APPS[0].Enabled -or
        $savedValues.RECOVERY_COMMANDS[0].Value -cne 'echo Sample' -or !$savedValues.RECOVERY_COMMANDS[0].Enabled) {
        throw 'The next monitor would not read all applied settings.'
    }
}

function Invoke-TestDisable {
    Assert-StartupButton $true
    $settingsBefore = Get-SettingsRevision
    $edits = Get-FormValues | ConvertTo-Json -Depth 5 -Compress
    $saved = $editorState.Saved
    Invoke-TestClick $startupButton
    Assert-StartupButton $false
    if (![IO.File]::Exists($startupDisabledPath) -or [IO.File]::Exists($currentFile) -or
        [IO.File]::Exists($legacyFile) -or (Get-SettingsRevision) -cne $settingsBefore -or
        $saved -cne $editorState.Saved -or $edits -cne (Get-FormValues | ConvertTo-Json -Depth 5 -Compress)) {
        throw 'Disable must delete only Watchdog launchers, preserve current edits and saved settings, and prevent registration.'
    }
    Update-StartupButton
    Assert-StartupButton $false
}

function Test-NextBuild {
    # Simulate a different launcher, without adding the applied build to its
    # static list. Load the receipt from disk, just like a fresh Settings process.
    Assert-Isolation
    $installedBytes = [IO.File]::ReadAllBytes($currentFile)
    $previous = Get-ContentFingerprint $installedBytes
    $watchdogPath = Join-Path $sandbox 'Later build.bat'
    [IO.File]::WriteAllText($watchdogPath, $source + "# Simulated next build")
    $launcherBytes = [IO.File]::ReadAllBytes($watchdogPath)
    . (Join-Path $root 'src\watchdog-startup.ps1')
    $startupOptions.KeyPath = $testKeyPath
    if ($startupOptions.Folder -ne $simulated -or $launcherRevision -eq $previous) { throw 'Unsafe upgrade fixture.' }
    $knownLaunchers = @($launcherRevision)
    $values = Read-WatchdogSettings
    $editorState = @{ Extra = $script:watchdogExtraSettings; Revision = Get-SettingsRevision; Recover = $false }
    if (@(Get-WatchdogStartupCopies).Count -ne 1) { throw 'Upgrade did not recognize the installed launcher.' }
    [IO.File]::AppendAllText($currentFile,'# Local edits')
    $modified = Get-StartupRevision $currentFile
    foreach ($disable in $true,$false) {
        $blocked = $false
        try { Invoke-WatchdogStartupChange -Values $values -Disable:$disable } catch { $blocked = $true }
        if (!$blocked -or (Get-StartupRevision $currentFile) -cne $modified -or
            (Get-SettingsRevision) -cne $editorState.Revision) { throw 'Upgrade touched an edited file.' }
    }
    [IO.File]::WriteAllBytes($currentFile, $installedBytes)
    Invoke-WatchdogStartupChange -Disable
    if ([IO.File]::Exists($currentFile)) { throw 'Later build did not remove the prior copy.' }
    [IO.File]::WriteAllBytes($currentFile, $installedBytes)
    [IO.File]::SetAttributes($watchdogPath, [IO.FileAttributes]::ReadOnly)
    try { Invoke-WatchdogStartupChange -Values $values }
    finally { [IO.File]::SetAttributes($watchdogPath, [IO.FileAttributes]::Normal) }
    $null = Read-WatchdogSettings
    if ((Get-StartupRevision $currentFile) -cne $launcherRevision -or
        $script:watchdogExtraSettings.STARTUP_LAUNCHER_SHA256 -cne $launcherRevision) {
        throw 'Upgrade did not replace the prior copy and refresh the receipt.'
    }
    Invoke-WatchdogStartupChange -Disable
}

$probe.Add_Tick({
    $probe.Stop()
    try {
        if (!$SkipStartupCheck -or $startupOptions.Folder -cne $simulated -or $startupOptions.KeyPath) {
            throw 'The editor did not start with isolated Startup actions.'
        }
        $startupOptions.KeyPath = $testKeyPath
        Assert-Isolation
        function script:Show-SettingsError([string]$message) { if ($message) { $check.Errors++ } }
        function script:Show-SettingsNotice { $check.Notices++; return $false }
        function script:Test-LegacyMonitorRunning { return $check.Legacy }

        Update-StartupButton
        Assert-StartupButton $false
        if (!$apply.Visible -or $apply.Text -cne 'Apply' -or $apply.AccessibleName -cne 'Apply' -or
            [Math]::Abs($startupButton.Right - $close.Right) -gt 1 -or $startupButton.Top -lt $close.Bottom) {
            throw 'Expected accessible Apply and a Startup action aligned below Close.'
        }

        # No file or folder exists. Validate before installing anything.
        $hostBox.Clear()
        Invoke-TestClick $apply -ExpectError
        if ([IO.Directory]::Exists($simulated)) { throw 'Invalid settings created a Startup folder.' }
        $hostBox.Text = 'localhost'
        $sampleApp = Join-Path $sandbox 'Sample recovery.exe'
        [void](Add-AppItem 'Sample.exe' $true)
        Add-RecoveryRow $recoveryApps $sampleApp $false
        Add-RecoveryRow $recoveryCommands 'echo Sample' $true
        Invoke-TestClick $apply
        Assert-Applied
        [IO.File]::WriteAllText($otherFile,'keep')

        $originalAttributes = [IO.File]::GetAttributes($currentFile)
        [IO.File]::SetAttributes($currentFile, $originalAttributes -bor [IO.FileAttributes]::ReadOnly)
        try {
            Invoke-TestClick $startupButton -ExpectError
            Invoke-TestClick $apply -ExpectError
        } finally { [IO.File]::SetAttributes($currentFile, $originalAttributes) }
        # Simulate a change after discovery. Both handlers must verify ownership again.
        [IO.File]::WriteAllText($legacyFile,'unrelated')
        $previousHint = $startupStatus.Text
        Invoke-TestClick $startupButton -ExpectError
        Assert-StartupButton $false
        if (!$startupStatus.Visible -or !$startupStatus.Text -or $startupStatus.Text -ceq $previousHint) {
            throw 'Missing unsafe Startup warning.'
        }
        Invoke-TestClick $apply -ExpectError
        [IO.File]::Delete($legacyFile)
        Update-StartupButton
        Assert-StartupButton $true

        # An old supervisor may still read one of these files between rounds.
        [IO.File]::Copy($watchdogPath,$legacyFile)
        $check.Legacy = $true
        $hostBox.Text = '127.0.0.1'
        Invoke-TestClick $startupButton -ExpectError
        Invoke-TestClick $apply -ExpectError
        $check.Legacy = $false
        Update-StartupButton

        # A held duplicate must not cause partial deletion or save pending edits.
        $held = [IO.File]::Open($legacyFile,'Open','Read','Read')
        try {
            Invoke-TestClick $startupButton -ExpectError
            Invoke-TestClick $apply -ExpectError
        } finally { $held.Dispose() }
        Update-StartupButton
        Invoke-TestDisable

        # Even an absent launcher can have a stale Windows approval record.
        Set-TestApproval $fixtureNames[0] 3
        $held = [IO.File]::Open($startupDisabledPath,'Open','Read','Read')
        try { Invoke-TestClick $apply -ExpectError } finally { $held.Dispose() }
        $held = [IO.File]::Open($settingsPath,'Open','Read','Read')
        try { Invoke-TestClick $apply -ExpectError } finally { $held.Dispose() }
        Invoke-TestClick $apply
        Assert-Applied

        # Windows-disabled files are still removable. Apply also works without edits.
        Set-TestApproval $fixtureNames[0] 3
        Update-StartupButton
        Invoke-TestDisable
        Invoke-TestClick $apply
        Assert-Applied
        # Reapplying must try to replace even an identical copy, not just save the profile.
        $held = [IO.File]::Open($currentFile,'Open','Read','Read')
        try { Invoke-TestClick $apply -ExpectError } finally { $held.Dispose() }
        [IO.File]::Move($currentFile,$legacyFile)
        Set-TestApproval $fixtureNames[1] 3
        Update-StartupButton
        Assert-StartupButton $true
        Invoke-TestClick $apply
        Assert-Applied
        [IO.File]::Copy($watchdogPath,$legacyFile)
        Set-TestApproval $fixtureNames[0] 2
        Invoke-TestClick $apply
        Assert-Applied

        # External removal and replacement must be reflected by refresh.
        Set-TestApproval $fixtureNames[0] 3
        [IO.File]::Delete($currentFile)
        Update-StartupButton
        Assert-StartupButton $false
        [IO.File]::WriteAllText($currentFile,'unrelated')
        Update-StartupButton
        Assert-StartupButton $false
        Invoke-TestClick $apply -ExpectError
        [IO.File]::Delete($currentFile)
        [IO.File]::Copy($watchdogPath,$legacyFile)
        Update-StartupButton
        Invoke-TestDisable

        Invoke-TestClick $apply
        Assert-Applied
        Test-NextBuild
        if ($testKey.GetValue('Other.bat') -cne 'keep' -or [IO.File]::ReadAllText($otherFile) -cne 'keep' -or
            [IO.Directory]::GetFileSystemEntries($simulated).Length -ne 1) {
            throw 'Startup left temporary files or changed unrelated data.'
        }
        $close.PerformClick()
        if ($check.Notices) { throw 'Applied settings still have a pending edits prompt.' }
        $check.Done = $true
    } catch {
        $check.Error = $_
        foreach ($window in @([Windows.Forms.Application]::OpenForms)) { $window.Dispose() }
    }
})

if ((Test-Path -LiteralPath $sandbox) -or (Test-Path -LiteralPath "HKCU:\$testKeyPath")) {
    throw 'Startup test location already exists.'
}
try {
    [void][IO.Directory]::CreateDirectory($directory)
    $testKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($testKeyPath)
    $testKey.SetValue('Other.bat','keep')
    $env:LOCALAPPDATA = $sandbox
    $probe.Start()
    . $editor -SkipStartupCheck
    if ($check.Error) { throw $check.Error }
    if (!$check.Done) { throw 'Startup test interrupted.' }
} finally {
    $probe.Dispose()
    $env:LOCALAPPDATA = $originalLocal
    if ($testKey) {
        $testKey.Dispose()
        if ($testKeyPath -cne "Software\JAM-Watchdog-test-$fixtureId") { throw 'Unexpected test key.' }
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($testKeyPath)
        if (Test-Path -LiteralPath "HKCU:\$testKeyPath") { throw 'Test key remains.' }
    }
    if (Test-Path -LiteralPath $sandbox) {
        $item = Get-Item -LiteralPath $sandbox
        if ($item.FullName -ne [IO.Path]::Combine([IO.Path]::GetTempPath(),"JAM-Watchdog-test-$fixtureId") -or
            ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected test folder.' }
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Test folder remains.' }
    }
}
'PASS: isolated Apply, duplicate removal, disable, unsaved edits, Windows approvals, two-version upgrade, legacy guard and rollback.'
