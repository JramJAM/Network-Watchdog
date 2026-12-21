# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Run in a fresh Windows PowerShell 5.1 STA. Only a disposable registry key,
# simulated Startup folder and fake sign-out callback may reach these controls.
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
$probe = [Windows.Forms.Timer]@{ Interval = 150 }
$check = @{ Step = 'Start'; Error = $null; Calls = 0 }
$fakeSignOut = { $check.Calls++; return $check.Allow }

function Assert-Isolation {
    if (!$SkipStartupCheck -or $startupOptions.Folder -cne $simulated -or
        $startupOptions.KeyPath -cne $testKeyPath -or
        ![object]::ReferenceEquals($startupOptions.SignOut, $fakeSignOut) -or
        $settingsPath -ne (Join-Path $directory 'settings.json') -or
        [IO.Path]::GetDirectoryName($startupDisabledPath) -ne $directory) {
        throw 'Startup test requires isolated paths and a fake sign-out callback.'
    }
}

function Assert-Disabled {
    if (![IO.File]::Exists($startupDisabledPath) -or $testKey.ValueCount -ne 3 -or
        $testKey.GetValue('Other.bat') -cne 'keep') { throw 'Missing opt-out or unexpected registry change.' }
    foreach ($name in $fixtureNames) {
        $bytes = $testKey.GetValue($name)
        if ($testKey.GetValueKind($name) -ne 'Binary' -or $bytes.Length -ne 12 -or
            [BitConverter]::ToUInt32($bytes,0) -ne 3 -or [BitConverter]::ToInt64($bytes,4) -lt $fixtureStart -or
            [BitConverter]::ToInt64($bytes,4) -gt [DateTime]::UtcNow.ToFileTimeUtc()) {
            throw 'Expected a disabled Startup entry with the current UTC file time.'
        }
        $expected = if ($name -eq $fixtureNames[0]) { $source } else { $legacyText }
        if ([IO.File]::ReadAllText((Join-Path $simulated $name)) -cne $expected) {
            throw 'Disabling Startup must leave both launchers intact.'
        }
    }
}

function Assert-StartupAction([string]$action) {
    if (!$startupButton.Visible -or !$startupButton.Enabled -or
        $startupButton.Text -cne "$action at startup" -or $startupButton.AccessibleName -cne $startupButton.Text) {
        throw "Expected an accessible $action at startup button."
    }
}

function Invoke-TestEnable([switch]$Fresh) {
    Assert-Isolation
    Assert-StartupAction 'Enable'
    $callsBefore = $check.Calls
    $check.Step = 'Enabling'
    $startupButton.PerformClick()
    if ($check.Error) { throw $check.Error }
    Assert-StartupAction 'Disable'
    if ((Test-WatchdogStartupOptOut) -or $check.Calls -ne $callsBefore -or
        $testKey.GetValue('Other.bat') -cne 'keep' -or
        [IO.File]::ReadAllText($currentFile) -cne $source) { throw 'Enabling failed or had unexpected side effects.' }
    $enabled = $testKey.GetValue($fixtureNames[0])
    if ($null -ne $enabled -and ($testKey.GetValueKind($fixtureNames[0]) -ne 'Binary' -or
        $enabled.Length -ne 12 -or [BitConverter]::ToUInt32($enabled,0) -ne 2 -or
        [BitConverter]::ToInt64($enabled,4) -ne 0)) { throw 'Unexpected enabled Startup value.' }
    if ($Fresh) {
        if ([IO.File]::Exists($legacyFile)) { throw 'Enabling created a duplicate launcher.' }
    } else {
        $legacy = $testKey.GetValue($fixtureNames[1])
        if ($legacy.Length -ne 12 -or [BitConverter]::ToUInt32($legacy,0) -ne 3 -or
            [IO.File]::ReadAllText($legacyFile) -cne $legacyText) { throw 'Legacy launcher changed or was re-enabled.' }
    }
    Update-StartupButton
    Assert-StartupAction 'Disable'
}

$probe.Add_Tick({
    try {
        switch ($check.Step) {
            'Start' {
                if (!$SkipStartupCheck -or $startupOptions.Folder -or $startupOptions.KeyPath -or $startupOptions.SignOut) {
                    throw 'The editor did not start with Startup actions disconnected.'
                }
                $startupOptions.Folder = $simulated
                $startupOptions.KeyPath = $testKeyPath
                $startupOptions.SignOut = $fakeSignOut
                Assert-Isolation
                Update-StartupButton
                if ([Math]::Abs($startupButton.Right - $close.Right) -gt 1 -or $startupButton.Top -lt $close.Bottom) {
                    throw 'The Startup button must be accessible and aligned below Close.'
                }
                Invoke-TestEnable -Fresh
                # The folder changes after discovery. Recheck ownership at click time.
                $beforeConflict = $testKey.ValueCount
                [IO.File]::WriteAllText($legacyFile, 'unrelated')
                $check.Step = 'Unrelated'
                Assert-Isolation
                $startupButton.PerformClick()
                if ($check.Error) { return }
                if ($check.Step -ne 'Rejected' -or $check.Calls -or $testKey.ValueCount -ne $beforeConflict -or
                    (Test-WatchdogStartupOptOut) -or [IO.File]::ReadAllText($currentFile) -cne $source -or
                    [IO.File]::ReadAllText($legacyFile) -cne 'unrelated') { throw 'Unrelated launcher was not protected.' }
                $legacyText = $source + '# Simulated older version'
                [IO.File]::WriteAllText($legacyFile, $legacyText)
                Update-StartupButton
                Assert-StartupAction 'Disable'
                $hostBox.Text = 'localhost'
                $check.Step = 'Later'
                Assert-Isolation
                $startupButton.PerformClick()
                if ($check.Error) { return }
                if ($check.Step -ne 'Dismissed' -or $check.Calls -or $hostBox.Text -cne 'localhost' -or
                    [IO.File]::Exists($settingsPath)) { throw 'Sign out later changed edits or ended the session.' }
                Assert-Disabled
                Assert-StartupAction 'Enable'
                Update-StartupButton
                Assert-StartupAction 'Enable'
                # A locked opt-out must prevent enabling or signing out.
                $locked = [IO.File]::Open($startupDisabledPath, 'Open', 'Read', 'Read')
                try {
                    $check.Step = 'Unrelated'
                    Assert-Isolation
                    $startupButton.PerformClick()
                } finally { $locked.Dispose() }
                if ($check.Error) { return }
                if ($check.Step -ne 'Rejected' -or $check.Calls) { throw 'Enable failure was not reported safely.' }
                Assert-Disabled
                Assert-StartupAction 'Enable'
                # Windows can also disable both launchers without an application marker.
                [IO.File]::Delete($startupDisabledPath)
                Update-StartupButton
                Invoke-TestEnable
                if ($hostBox.Text -cne 'localhost' -or [IO.File]::Exists($settingsPath)) {
                    throw 'Enabling changed unsaved edits.'
                }
                $check.Step = 'Unsaved'
                Assert-Isolation
                $startupButton.PerformClick()
                if ($check.Error) { return }
                if ($check.Step -ne 'Protected' -or $check.Calls -or $hostBox.Text -cne 'localhost') {
                    throw 'Sign out now must protect unsaved edits.'
                }
                Assert-Disabled
                Invoke-TestEnable
                $hostBox.Text = '127.0.0.1'
                $check.Step = 'Now'
                Assert-Isolation
                $startupButton.PerformClick()
                if ($check.Error) { return }
                if ($check.Step -ne 'Handled' -or $check.Calls -ne 1) { throw 'Expected one failed mock sign-out.' }
                Assert-Disabled
                Invoke-TestEnable
                $check.Step = 'Success'
                $check.Allow = $true
                Assert-Isolation
                $startupButton.PerformClick()
                if ($check.Error) { return }
                if ($check.Step -ne 'Requested' -or $check.Calls -ne 2) { throw 'Expected one successful mock request.' }
                Assert-Disabled
                Assert-StartupAction 'Enable'
                # Missing files with a stale disabled record require both installation and approval.
                [IO.File]::Delete($currentFile)
                [IO.File]::Delete($legacyFile)
                Update-StartupButton
                Invoke-TestEnable -Fresh
                $check.Step = 'Done'
                $close.PerformClick()
            }
            'Unrelated' {
                if ($dialog.Text -cne $form.Text -or $dismiss.Text -cne 'OK') { throw 'Expected a Startup error.' }
                $check.Step = 'Rejected'
                $dismiss.PerformClick()
            }
            { $_ -in 'Later','Unsaved','Now','Success' } {
                Assert-Isolation
                Assert-Disabled
                if ($dialog.Text -cne 'Startup disabled' -or $dismiss.Text -cne 'Sign out later' -or
                    $accept.Text -cne 'Sign out now' -or $dialog.ActiveControl -ne $dismiss -or
                    $dialog.CancelButton -ne $dismiss -or $dialog.AcceptButton -eq $accept -or
                    $details.Text -notmatch 'save' -or $details.Text -notmatch 'until you sign out') { throw 'Unsafe sign-out prompt or default.' }
                if ($check.Step -eq 'Later') {
                    $check.Step = 'Dismissed'
                    $dismiss.PerformClick()
                } else {
                    $check.Step = switch ($check.Step) {
                        'Unsaved' { 'Edits' }
                        'Success' { 'Requested' }
                        default { 'Failed' }
                    }
                    $accept.PerformClick()
                }
            }
            'Edits' {
                if ($check.Calls -or $details.Text -notmatch 'Save your changes') { throw 'Missing edits warning.' }
                $check.Step = 'Protected'
                $dismiss.PerformClick()
            }
            'Failed' {
                if ($check.Calls -ne 1 -or $dialog.Text -cne $form.Text -or $dismiss.Text -cne 'OK' -or
                    $details.Text -notmatch 'sign out') { throw 'Missing sign-out failure message.' }
                $check.Step = 'Handled'
                $dismiss.PerformClick()
            }
            default { throw 'Unexpected dialog.' }
        }
    } catch {
        $check.Error = $_
        $probe.Stop()
        foreach ($window in @([Windows.Forms.Application]::OpenForms)) { $window.Dispose() }
    }
})

if ((Test-Path -LiteralPath $sandbox) -or (Test-Path -LiteralPath "HKCU:\$testKeyPath")) {
    throw 'Startup test location already exists.'
}
try {
    [void][IO.Directory]::CreateDirectory($simulated)
    [void][IO.Directory]::CreateDirectory($directory)
    $testKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($testKeyPath)
    $testKey.SetValue('Other.bat','keep')
    $env:LOCALAPPDATA = $sandbox
    $fixtureStart = [DateTime]::UtcNow.ToFileTimeUtc()
    $probe.Start()
    . $editor -SkipStartupCheck
    if ($check.Error) { throw $check.Error }
    if ($check.Step -ne 'Done') { throw 'Startup test interrupted.' }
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
'PASS: isolated Startup install, disable, re-enable, reload, protected launchers, unsaved edits and simulated sign-out.'
