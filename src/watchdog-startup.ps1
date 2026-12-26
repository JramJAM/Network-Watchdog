# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Apply is the only installer. The launcher reads its settings from the private
# profile at startup. Neither action changes the running monitor's session files.
$startupOptions = @{ Folder = $null; KeyPath = $null; Busy = $false }
if ($SkipStartupCheck) {
    # Isolated editor tests never fall back to a Windows Startup path or key.
    if ($env:LOCALAPPDATA -ne [Environment]::GetFolderPath('LocalApplicationData')) {
        $startupOptions.Folder = Join-Path $env:LOCALAPPDATA 'Startup'
    }
} else {
    $startupOptions.Folder = [Environment]::GetFolderPath('Startup', 'DoNotVerify')
    $startupOptions.KeyPath = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\StartupFolder'
}
$startupName = "$productName.bat"
$launcherRevision = Get-ContentFingerprint $launcherBytes
# SHA-256 of exact CRLF launchers in project history, newest first. A known
# filename, product name or marker in an unrelated batch file is insufficient.
$knownLaunchers = @(
    $launcherRevision
    'cWdwh3iWMkaI/4TTF8NaStiXkbCqA/D9B1gTMcLRWYw=' # a2889c5
    'Pz+z4u3RROfH76vo6THWHNrmSua+wbxmdiel3s0gZxc=' # 4ecf1b2
    '/rg47tpSWKIY1iVNLL2vtvj3XMDXh3DtZ5OHoAgzQ0k=' # c44329d
    '9Gt6VXmS4bk2wkGiX1RKhlTqzUz+49pwIpbpBGTP33E=' # 4137ebc
    'GXo0FwLRAxWnNNAGL3XAVUXQa9LXJU9zOrCDdRbI7OM=' # 7d35c89
    'ecUprh8+dmMuv2yu+bNW3ruvMVeyF7BH+4T7+y+50yU=' # 9a08088
    'zuARXQ1ihvnSBqGDv0HgAYFZfqx0VOsYygUF0xWvMJo=' # 2538fb6
    'B5Ko9ntiqeNxf2VE4kXYceoVh6Ky8hzWuso4zziHmQo=' # a8ccc05
    'iw5hqUXTxfEOPVO228z9wTU6ZoOg1JCAJKYY61YMyB0=' # 108ddbb
    'nWMUHMJKhS6oiOvG47Ei65FyrSHf8+f6aBU+bShgPTQ=' # 078b795
)

function Get-StartupRevision([string]$path) {
    try { $attributes = [IO.File]::GetAttributes($path) }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return '' }
    if (($attributes -band [IO.FileAttributes]'Directory, ReparsePoint') -or
        [IO.FileInfo]::new($path).Length -gt 1MB) { throw 'Unexpected Startup item.' }
    Get-ContentFingerprint ([IO.File]::ReadAllBytes($path))
}

function Get-WatchdogStartupCopies {
    $folder = $startupOptions.Folder
    if (!$folder -or ![IO.Path]::IsPathRooted($folder)) { throw 'Startup is unavailable.' }
    try { $attributes = [IO.File]::GetAttributes($folder) }
    catch [IO.DirectoryNotFoundException], [IO.FileNotFoundException] { return }
    if (!($attributes -band [IO.FileAttributes]::Directory) -or
        ($attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected Startup folder.' }
    foreach ($name in $startupName,'watchdog.bat') {
        $path = [IO.Path]::Combine($folder, $name)
        $revision = Get-StartupRevision $path
        if (!$revision) { continue }
        if ($revision -cnotin $knownLaunchers) {
            # A subsequent build knows the exact launcher this profile applied,
            # even if it never shipped in a release. Do not trust a name alone.
            $receipt = $editorState.Extra.STARTUP_LAUNCHER_SHA256
            if ($receipt -isnot [string] -or $revision -cne $receipt -or
                (Get-SettingsRevision) -cne $editorState.Revision) { throw 'Unrecognized Startup launcher.' }
            $text = [IO.File]::ReadAllText($path)
            foreach ($token in ':embedded_supervisor', 'Local\NetworkWatchdog.Supervisor',
                ':monitor_loop', 'WATCHDOG_WORKER_DIR', '# BEGIN WATCHDOG CONFIGURATION') {
                if (!$text.Contains($token)) { throw 'Unrecognized Startup launcher.' }
            }
        }
        [pscustomobject]@{ Name = $name; Path = $path; Revision = $revision }
    }
}

function Test-LegacyMonitorRunning {
    if ($SkipStartupCheck) { return $false }
    # Old CMD workers read their original .bat again after every wait. Only
    # supervisors with a private worker copy advertise the detached event.
    $mutex = $detached = $null
    try {
        if ([Threading.Mutex]::TryOpenExisting('Local\NetworkWatchdog.Supervisor', [ref]$mutex) -and
            ![Threading.EventWaitHandle]::TryOpenExisting('Local\NetworkWatchdog.DetachedWorker', [ref]$detached)) {
            return $true
        }
    } finally {
        if ($detached) { $detached.Dispose() }
        if ($mutex) { $mutex.Dispose() }
    }
    # Startup is per account, even across disconnected Windows sessions.
    # Look only for the two legacy supervisor invocations, never worker data.
    $sessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId
    $filter = "Name='powershell.exe' AND SessionId <> $sessionId AND " +
        "(CommandLine LIKE '%-WatchdogPath%WATCHDOG_LAUNCHER%' OR CommandLine LIKE '%watchdog-cmd-runtime.ps1%watchdog.bat%')"
    foreach ($process in Get-CimInstance -ClassName Win32_Process -Filter $filter -Property ProcessId -ErrorAction Stop) {
        $owner = Invoke-CimMethod -InputObject $process -MethodName GetOwnerSid -ErrorAction Stop
        if ($owner.ReturnValue -ne 0) { throw 'Cannot verify an older monitor.' }
        if ($owner.Sid -eq [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) { return $true }
    }
    return $false
}

# Explorer may retain a disabled preference even after a launcher was removed.
# Touch only a recognized, disabled value for the exact name Apply installs.
function Get-StartupApproval {
    if (!$startupOptions.KeyPath) { return }
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($startupOptions.KeyPath)
    if (!$key) { return }
    try {
        $value = $key.GetValue($startupName, $null, 'DoNotExpandEnvironmentNames')
        if ($null -eq $value) { return }
        if ($key.GetValueKind($startupName) -ne 'Binary' -or $value.Length -ne 12 -or
            [BitConverter]::ToUInt32($value, 0) -notin 2,3,6) { throw 'Unknown Windows startup state.' }
        if ([BitConverter]::ToUInt32($value, 0) -eq 3) { return ,$value }
    } finally { $key.Dispose() }
}

function Set-StartupApproval([byte[]]$expected, [byte[]]$replacement) {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($startupOptions.KeyPath, $true)
    try {
        if (!$key -or $key.GetValueKind($startupName) -ne 'Binary' -or
            [Convert]::ToBase64String($key.GetValue($startupName)) -cne [Convert]::ToBase64String($expected)) {
            throw 'Windows startup preference changed.'
        }
        $key.SetValue($startupName, $replacement, 'Binary')
    } finally { if ($key) { $key.Dispose() } }
}

function Invoke-WatchdogStartupChange([Collections.IDictionary]$Values, [switch]$Disable) {
    $gate = Enter-WatchdogGate 'Startup' 5000
    $moved = @()
    $installed = $changedApproval = $createdMarker = $false
    $temporary = $null
    $cleanup = $true
    try {
        $before = @(Get-WatchdogStartupCopies)
        if ($Disable -and !$before.Count) { return }
        if ($before.Count -and (Test-LegacyMonitorRunning)) {
            throw [InvalidOperationException]::new('An older monitor still needs its launcher. Leave its window open. Try again when that monitor is no longer running.')
        }
        $target = [IO.Path]::Combine($startupOptions.Folder, $startupName)
        $suffix = '.' + [guid]::NewGuid().ToString('N') + '.tmp'
        $optOut = Test-WatchdogStartupOptOut
        if ($optOut -and ((Get-StartupRevision $startupDisabledPath) -cne (Get-ContentFingerprint @()))) {
            throw 'Unexpected startup preference.'
        }
        # A rename can succeed on a read-only file that cannot then be
        # deleted. Refuse that operation before touching the original.
        foreach ($copy in $before) {
            if ([IO.File]::GetAttributes($copy.Path) -band [IO.FileAttributes]::ReadOnly) { throw 'Read-only launcher.' }
        }
        if (!$Disable) {
            if ($optOut -and ([IO.File]::GetAttributes($startupDisabledPath) -band [IO.FileAttributes]::ReadOnly)) {
                throw 'Read-only startup preference.'
            }
            if (!$Values -or $null -eq $editorState.Revision -or (Get-SettingsRevision) -cne $editorState.Revision) {
                throw [InvalidOperationException]::new('Settings changed or could not be read. Copy any edits you need, then reopen Settings.')
            }
            $Values['STARTUP_LAUNCHER_SHA256'] = $launcherRevision
            $settingsJson = $Values | ConvertTo-Json -Depth 100
            $disabledValue = Get-StartupApproval
            [void][IO.Directory]::CreateDirectory($startupOptions.Folder)
            $stagingPath = $target + $suffix + '.new'
            if ((Get-StartupRevision $watchdogPath) -cne $launcherRevision) {
                throw [InvalidOperationException]::new('The launcher changed. Reopen Settings to apply the new version.')
            }
            # Do not inherit read-only flags from a read-only application folder.
            $writer = [IO.File]::Open($stagingPath, 'CreateNew', 'Write')
            $temporary = $stagingPath
            try { $writer.Write($launcherBytes, 0, $launcherBytes.Length) } finally { $writer.Dispose() }
            if ((Get-StartupRevision $temporary) -cne $launcherRevision) {
                throw 'The staged launcher could not be verified.'
            }
        } elseif (!$optOut) {
            # Older manual launchers honor this marker. Current ones never install themselves.
            [void][IO.Directory]::CreateDirectory($watchdogDirectory)
            [IO.File]::Open($startupDisabledPath, 'CreateNew', 'Write').Dispose()
            $createdMarker = $true
        }

        # Rename on the same volume to retain the originals for rollback. Never
        # overwrite a concurrently added file. Check the actual moved bytes too.
        foreach ($copy in $before) {
            $backup = $copy.Path + $suffix
            [IO.File]::Move($copy.Path, $backup)
            $moved += @{ Path = $copy.Path; Backup = $backup; Revision = $copy.Revision }
            if ((Get-StartupRevision $backup) -cne $copy.Revision) { throw 'Startup changed.' }
        }
        if (!$Disable) {
            if ($optOut) {
                $backup = $startupDisabledPath + $suffix
                [IO.File]::Move($startupDisabledPath, $backup)
                $empty = Get-ContentFingerprint @()
                $moved += @{ Path = $startupDisabledPath; Backup = $backup; Revision = $empty }
                if ((Get-StartupRevision $backup) -cne $empty) { throw 'Startup preference changed.' }
            }
            [IO.File]::Move($temporary, $target)
            $installed = $true
            $temporary = $null
            if ($disabledValue) {
                $approved = [byte[]]::new(12)
                $approved[0] = 2
                Set-StartupApproval $disabledValue $approved
                $changedApproval = $true
            }
        }
        $after = @(Get-WatchdogStartupCopies)
        if ($Disable) {
            if ($after.Count -or !(Test-WatchdogStartupOptOut)) { throw 'Could not verify removal.' }
        } else {
            if ($after.Count -ne 1 -or $after[0].Name -cne $startupName -or $after[0].Revision -cne $launcherRevision -or
                (Test-WatchdogStartupOptOut) -or (Get-StartupApproval)) { throw 'Could not verify Startup.' }
            # Last fallible commit step. Rechecks the editor revision and creates
            # a private repair backup if needed. New supervisors wait on our gate.
            Write-SettingsFile $settingsPath $settingsJson
            $editorState.Extra['STARTUP_LAUNCHER_SHA256'] = $launcherRevision
        }
    } catch {
        $failure = $_
        $cleanup = $false
        $restored = $true
        if ($changedApproval) {
            try { Set-StartupApproval $approved $disabledValue } catch { $restored = $false }
        }
        if ($installed) {
            try {
                if ((Get-StartupRevision $target) -cne $launcherRevision) { throw 'Startup changed.' }
                [IO.File]::Delete($target)
            } catch { $restored = $false }
        }
        foreach ($item in $moved) {
            try { [IO.File]::Move($item.Backup, $item.Path) } catch { $restored = $false }
        }
        if ($createdMarker) {
            try {
                if ((Get-StartupRevision $startupDisabledPath) -cne (Get-ContentFingerprint @())) { throw 'Preference changed.' }
                [IO.File]::Delete($startupDisabledPath)
            } catch { $restored = $false }
        }
        if (!$restored) {
            throw [InvalidOperationException]::new('Startup changed during the operation and could not be fully restored. Check the Startup folder for backup files and Windows Startup apps before retrying.')
        }
        throw $failure
    } finally {
        try {
            if ($temporary -and [IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
            if ($cleanup) {
                foreach ($item in $moved) {
                    if ((Get-StartupRevision $item.Backup) -cne $item.Revision) { throw 'Backup changed.' }
                    [IO.File]::Delete($item.Backup)
                }
            }
        } catch {
            $startupOptions.CleanupWarning = $true
        } finally { $gate.ReleaseMutex(); $gate.Dispose() }
    }
}

function Update-StartupButton {
    if ($startupOptions.Busy) { return }
    $copies = @()
    try {
        $copies = @(Get-WatchdogStartupCopies)
        $startupButton.Enabled = $copies.Count -gt 0
        $hint = if (!$copies.Count) {
            'No Startup copy. Apply saves your settings and adds Watchdog at Windows sign-in.'
        } elseif ($copies.Count -gt 1) {
            'Two Watchdog copies in Startup. Apply combines them. Disable removes both.'
        } elseif ($copies[0].Revision -cne $launcherRevision -or $copies[0].Name -ne $startupName) {
            'Older Startup copy found. Apply updates it for the next sign-in. Current monitoring continues.'
        } elseif (Get-StartupApproval) {
            'Windows has disabled this copy. Apply enables it. Disable at startup removes it.'
        } else {
            'Apply updates the Startup copy. Disable removes it. Current monitoring continues.'
        }
    } catch {
        $hint = 'Cannot verify Startup. Check for an unrecognized file or restricted folder access.'
        # A malformed Windows approval record does not prevent removing a known copy.
        $startupButton.Enabled = $copies.Count -gt 0
    }
    $startupStatus.Text = $hint
    $startupButton.AccessibleDescription = $hint
}

function Show-StartupCleanupWarning {
    if ($startupOptions.CleanupWarning) {
        $startupOptions.CleanupWarning = $false
        Show-SettingsError 'A temporary file could not be removed. Check the Startup and local Watchdog folders for leftover backup files.'
    }
}
