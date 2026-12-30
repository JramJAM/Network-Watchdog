# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
if (!('WatchdogAppearance.ThemeCollection' -as [type])) {
    $compiler = @{}
    if ($IsLinux) { $compiler.CompilerOptions = '/define:WATCHDOG_UNIX' }
    Add-Type -Path (Join-Path $PSScriptRoot 'watchdog-theme-file.cs') @compiler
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

function Initialize-ThemeLibrary([switch]$ReadOnly, [string]$BundledPath) {
    # Combined libraries from earlier versions are intentionally left untouched.
    $script:themeLibraryPath = Join-Path $watchdogDirectory 'User Themes.json'
    $script:appearancePath = Join-Path $watchdogDirectory 'appearance-v1.local.txt'
    if (!$BundledPath) {
        $base = if ((Split-Path -Leaf $PSScriptRoot) -ceq 'src') { Split-Path -Parent $PSScriptRoot } else { $PSScriptRoot }
        $BundledPath = Join-Path $base 'assets/JAM Themes.json'
    }
    $script:palettes = [ordered]@{}
    $script:themeCollection = $null
    $script:libraryError = $false
    $script:libraryWarning = ''
    $script:preferredMode = 'System'
    try {
        $script:themeCollection = [WatchdogAppearance.ThemeCollection]::new($themeLibraryPath, $BundledPath, $ReadOnly.IsPresent)
        Update-ThemeViews
        $script:libraryWarning = [string]$script:themeCollection.Warning
    } catch {
        $script:libraryError = $true
        $script:libraryWarning = 'Cannot load color themes. Check the bundled and local JSON files and reopen Settings.'
    }
    try {
        $choice = 'System'
        if ($script:sessionAppearancePath -ceq $appearancePath) {
            $choice = $script:sessionAppearance
            $script:libraryWarning += ' Appearance applies only to this session.'
        } elseif ([IO.File]::Exists($appearancePath)) {
            $choice = [IO.File]::ReadAllText($appearancePath)
        }
        if ($choice -cin 'Light','Dark','System') { $script:preferredMode = $choice }
        elseif ($script:palettes.Contains($choice)) { $script:preferredMode = 'theme:' + $script:palettes[$choice].Source.id }
        elseif (!$script:libraryError) { $script:libraryWarning = ($script:libraryWarning + ' The selected theme is unavailable. Using System Default.').Trim() }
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
        $script:sessionAppearancePath = $null
        if (!$script:libraryError) { $script:libraryWarning = [string]$script:themeCollection.Warning }
    } catch {
        $script:sessionAppearancePath = $appearancePath
        $script:sessionAppearance = $key
        if (!$script:libraryError) { $script:libraryWarning = 'Could not remember the appearance. It applies only to this session.' }
    }
}

function Import-ThemeFiles([string[]]$paths) {
    if ($script:libraryError) { throw 'Theme library unavailable.' }
    $message = $script:themeCollection.Import($paths)
    Update-ThemeViews
    if ($script:palettes.Contains($script:preferredMode)) {
        $script:preferredMode = 'theme:' + $script:palettes[$script:preferredMode].Source.id
    }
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
