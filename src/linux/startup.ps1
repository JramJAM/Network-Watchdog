# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# One per-user XDG entry. Only replace the exact entry generated here or the
# bytes recorded on the last successful Apply (for upgrades and moved folders).
$startupPath = Join-Path $config 'autostart/io.github.JramJAM.NetworkWatchdog.desktop'

function Get-DesktopEntry {
    if ($launcher -match '[\x00-\x1f]') { throw 'Unsupported installation path.' }
    # Exec quoting is decoded after desktop string escapes. No shell is involved.
    $quoted = ($launcher -creplace '(["$\x60\\])', '\$1').Replace('\','\\').Replace('%','%%')
    return @(
        '[Desktop Entry]'
        'Type=Application'
        'Name=JAM Network Watchdog'
        ('Exec="' + $quoted + '" --monitor')
        'Terminal=false'
        ''
    ) -join [char]10
}

function Get-StartupText {
    $entry = [IO.FileInfo]::new($startupPath)
    if ($entry.LinkTarget -or [IO.Directory]::Exists($startupPath)) { throw 'Unrecognized Startup file.' }
    try { $bytes = [IO.File]::ReadAllBytes($startupPath) }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return $null }
    $content = [Text.Encoding]::UTF8.GetString($bytes)
    if ($content -cne (Get-DesktopEntry) -and
        ((Get-ContentFingerprint $bytes) -cne $editorState.Extra.XDG_STARTUP_SHA256 -or
         $editorState.Revision -cne (Get-SettingsRevision))) {
        throw 'Unrecognized Startup file.'
    }
    return $content
}

function Set-LinuxStartup($values, [switch]$Disable) {
    if ($checkOnly) { throw 'Startup disabled for isolated checks.' }
    $gate = Enter-WatchdogGate 'Startup' 5000
    try {
        $before = Get-StartupText
        if ($Disable) {
            if ($null -ne $before) { [IO.File]::Delete($startupPath) }
            return
        }
        if ($null -eq $editorState.Revision -or $editorState.Revision -cne (Get-SettingsRevision)) {
            throw 'Settings changed. Reopen Settings.'
        }
        $desktop = Get-DesktopEntry
        $values.XDG_STARTUP_SHA256 = Get-ContentFingerprint ([Text.Encoding]::UTF8.GetBytes($desktop))
        $json = ConvertTo-Json -InputObject $values -Depth 50 -WarningAction Stop
        if ($before -cne $desktop) {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($startupPath))
            $temp = $startupPath + '.' + [guid]::NewGuid().ToString('N')
            try {
                [IO.File]::WriteAllText($temp, $desktop)
                if (![object]::Equals($before,(Get-StartupText))) { throw 'Startup changed.' }
                [IO.File]::Move($temp, $startupPath, ($null -ne $before))
            } finally { [IO.File]::Delete($temp) }
        }
        try { Write-SettingsFile $settingsPath $json }
        catch {
            if ($before -cne $desktop -and (Get-StartupText) -ceq $desktop) {
                if ($null -eq $before) { [IO.File]::Delete($startupPath) }
                else { Write-SettingsFile $startupPath $before }
            }
            throw
        }
        $editorState.Extra.XDG_STARTUP_SHA256 = $values.XDG_STARTUP_SHA256
    } finally { Exit-WatchdogGate $gate }
}
