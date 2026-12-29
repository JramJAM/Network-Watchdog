# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
if (!('WatchdogAppearance.ThemeCollection' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'watchdog-theme-file.cs')
}

function Update-ThemeViews {
    $script:palettes = [Collections.Specialized.OrderedDictionary]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $script:themeCollection.Views()) {
        $roles = @{}
        $swatches = @{}
        foreach ($key in 's1','s2','s3','s4','s5') {
            $swatches[$key] = [Drawing.ColorTranslator]::FromHtml($item.swatches[$key])
        }
        foreach ($role in [WatchdogAppearance.ThemeCollection]::Roles) {
            $roles[$role] = $swatches[$item.roles[$role]]
        }
        $script:palettes['theme:' + $item.id] = @{
            Name = $item.name; Description = $item.description; Dark = $item.appearance -ceq 'dark'
            Swatches = [Drawing.Color[]]$swatches['s1','s2','s3','s4','s5']; Roles = $roles
            Partner = $item.partnerKey; ScrimOpacity = $item.scrimOpacity; Source = $item
        }
    }
}

function Initialize-ThemeLibrary([switch]$ReadOnly) {
    # The v1 paths are the migration boundary. Never read old custom palettes or
    # modify themes.local.json and appearance.txt (also used by older copies).
    $script:themeLibraryPath = Join-Path $watchdogDirectory 'color-themes-v1.local.json'
    $script:appearancePath = Join-Path $watchdogDirectory 'appearance-v1.local.txt'
    $base = if ((Split-Path -Leaf $PSScriptRoot) -ceq 'src') { Split-Path -Parent $PSScriptRoot } else { $PSScriptRoot }
    $bundled = Join-Path $base 'assets/JAM Themes.json'
    $script:palettes = [ordered]@{}
    $script:themeCollection = $null
    $script:libraryError = $false
    $script:libraryWarning = ''
    $script:preferredMode = 'System'
    try {
        $script:themeCollection = [WatchdogAppearance.ThemeCollection]::new($themeLibraryPath, $bundled, $ReadOnly.IsPresent)
        Update-ThemeViews
        $script:libraryWarning = [string]$script:themeCollection.Warning
    } catch {
        $script:libraryError = $true
        $script:libraryWarning = 'Cannot load color themes. Check the bundled and local JSON files and reopen Settings.'
    }
    try {
        $choice = 'System'
        if ([IO.File]::Exists($appearancePath)) {
            $choice = [IO.File]::ReadAllText($appearancePath)
        } elseif (!$ReadOnly) {
            $legacy = Join-Path $watchdogDirectory 'appearance.txt'
            if ([IO.File]::Exists($legacy)) {
                $old = [IO.File]::ReadAllText($legacy).Trim()
                if ($old -cin 'Light','Dark') { $choice = $old }
            }
            if (!$script:libraryError) { Write-SettingsFile $appearancePath $choice }
        }
        if ($choice -cin 'Light','Dark','System') { $script:preferredMode = $choice }
        elseif ($script:palettes.Contains($choice)) { $script:preferredMode = 'theme:' + $script:palettes[$choice].Source.id }
        elseif (!$script:libraryError) { $script:libraryWarning = 'The selected color theme is unavailable. Using System Default.' }
    } catch {
        if (!$script:libraryError) { $script:libraryWarning = 'Cannot read or save the appearance preference.' }
    }
}

function Write-ThemePreference([string]$key) {
    if ($script:palettes.Contains($key)) { $key = 'theme:' + $script:palettes[$key].Source.id }
    elseif ($key -cnotin 'Light','Dark','System') { throw 'Unknown appearance.' }
    $script:preferredMode = $key
    try {
        Write-SettingsFile $appearancePath $key
        if (!$script:libraryError) { $script:libraryWarning = [string]$script:themeCollection.Warning }
    } catch {
        if (!$script:libraryError) { $script:libraryWarning = 'Could not remember the appearance. It applies only to this session.' }
    }
}

function Import-ThemeFiles([string[]]$paths) {
    if ($script:libraryError) { throw 'Theme library unavailable.' }
    $message = $script:themeCollection.Import($paths)
    Update-ThemeViews
    return $message
}

function Remove-Theme([string]$key) {
    if ($script:libraryError -or !$script:palettes.Contains($key)) { throw 'Unknown theme.' }
    $script:themeCollection.Remove($script:palettes[$key].Source.id)
    Update-ThemeViews
    if ([StringComparer]::OrdinalIgnoreCase.Equals($script:preferredMode, $key)) {
        Write-ThemePreference 'System'
        return 'Theme removed. System Default selected.'
    }
    return 'Theme removed.'
}

function Export-ThemeFile([string]$path, [string]$key, [string]$kind) {
    if ($script:libraryError -or ($kind -cne 'all' -and !$script:palettes.Contains($key))) { throw 'Unknown theme.' }
    $script:themeCollection.Export($path, $script:palettes[$key].Source.id, $kind)
    if ($kind -ceq 'separate') { return 'Exported light and dark as two JSON files.' }
    return 'Exported themes.'
}
