# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# No editor window, monitoring, or Startup. All files belong to a disposable profile.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $PSScriptRoot
$asset = Join-Path $root 'assets/JAM Themes.json'
$expected = 'df238752347d2ee49eba945cb3367971075f4983d7bc2478371c96f78cb1cc0f'
if ((Get-FileHash -LiteralPath $asset).Hash -ne $expected) { throw 'Unexpected JAM Themes asset.' }
$bundle = ConvertFrom-Json ([IO.File]::ReadAllText($asset))
$watchdogDefaults = @{}
$watchdogNumbers = @()
$failureRules = @{}
. (Join-Path $root 'src/watchdog-editor.ps1')
. (Join-Path $root 'src/watchdog-theme-library.ps1')
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ('JAM-Watchdog-palettes-' + [guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $sandbox) { throw 'Unexpected test directory.' }
$watchdogDirectory = Join-Path $sandbox 'profile'
function Assert-Defaults {
    if ($libraryError -or $libraryWarning -or $preferredMode -cne 'System' -or $palettes.Count -ne 26) {
        throw 'Expected System Default and 26 bundled variants.'
    }
    $keys = @($palettes.psbase.Keys)
    for ($i = 0; $i -lt 26; $i++) {
        $item = $bundle.themes[$i]
        $view = $palettes[$keys[$i]]
        if ($keys[$i] -cne "theme:$($item.id)" -or $view.Partner -cne "theme:$($item.pairedThemeId)" -or
            $view.Dark -eq $palettes[$view.Partner].Dark -or $view.Roles.Count -ne 40 -or
            $view.Roles.primaryText -ne [Drawing.ColorTranslator]::FromHtml($item.swatches.($item.roles.primaryText))) {
            throw 'Bundle order, pairing or role resolution changed.'
        }
    }
}
function Assert-Rejected([scriptblock]$operation) {
    try { $null = & $operation } catch { return }
    throw 'Expected the operation to fail.'
}
try {
    Initialize-ThemeLibrary
    Assert-Defaults
    $watchdogDirectory = Join-Path $sandbox 'upgrade'
    [void][IO.Directory]::CreateDirectory($watchdogDirectory)
    $legacy = Join-Path $watchdogDirectory 'themes.local.json'
    $choice = Join-Path $watchdogDirectory 'appearance.txt'
    $item = $bundle.themes[0]
    $item.id = 'legacy'
    $item.name = 'Previous import'
    [IO.File]::WriteAllText($legacy, (ConvertTo-Json @{schemaVersion=2;themes=@($item)} -Depth 10))
    [IO.File]::WriteAllText($choice, 'legacy')
    $old = (Get-FileHash $legacy).Hash
    $bundle = ConvertFrom-Json ([IO.File]::ReadAllText($asset))
    Initialize-ThemeLibrary
    Assert-Defaults
    $fallback = [WatchdogAppearance.ThemeCollection]::new($themeLibraryPath, (Join-Path $sandbox 'missing.json'), $true)
    if (!$fallback.Warning -or @($fallback.Views()).Count -ne 26) { throw 'Missing bundle hid a valid personal library.' }
    $missing = @($palettes.psbase.Keys)[0]
    $other = $palettes[$missing].Partner
    $null = Remove-Theme $missing
    if ($palettes[$other].Partner) { throw 'A missing partner still appears paired.' }

    $original = [IO.File]::ReadAllText($themeLibraryPath)
    [IO.File]::WriteAllText($themeLibraryPath, $original.Insert(1, '"extra":{"Source":"local","huge":1234567890123456789012345},'))
    Assert-Rejected { Remove-Theme $other }
    if (!$palettes.Contains($other)) { throw 'Conflict changed in-memory data.' }
    Initialize-ThemeLibrary
    $single = Join-Path $sandbox 'import.json'
    $invalid = Join-Path $sandbox 'bad.json'
    $item.id = 'System'
    $item.pairedThemeId = 'Opaque ID'
    $item.PSObject.Properties.Remove('scrimOpacity')
    $item | Add-Member NoteProperty sourceOrder 2
    $item | Add-Member NoteProperty treatments @{hover='legacy';scrimOpacity=0;future='retained'}
    $json = ConvertTo-Json $item -Compress -Depth 10
    [IO.File]::WriteAllText($single, $json)
    $before = (Get-FileHash $themeLibraryPath).Hash
    $bad = @(
        $json.Insert(1, '"id":"duplicate",')
        $json.Insert(1, '"schemaVersion":"2",')
        $json.Insert(1, '"scrimOpacity":1.0000000000000000001,')
        $json.Insert(1, '"scrimOpacity":-1e-400,')
        $json.Insert(1, '"future":"\uD800",')
        $json.Replace('"primaryText"', '"PrimaryText"')
        $json.Replace('"s1"', '"s6"')
        ('{"themes":[' + $json + ',' + $json.Replace('System','SYSTEM') + ']}')
    )
    foreach ($badFile in $bad) {
        [IO.File]::WriteAllText($invalid, $badFile)
        Assert-Rejected { Import-ThemeFiles @($single,$invalid) }
    }
    if ((Get-FileHash $themeLibraryPath).Hash -ne $before) { throw 'Partial import.' }
    $second = $bundle.themes[1]
    $second.id = 'Opaque ID'
    $second.pairedThemeId = 'sYsTeM'
    $second.name = 'Different name'
    $incoming = Join-Path $sandbox 'collection.json'
    [IO.File]::WriteAllText($incoming, (ConvertTo-Json @{ themes=@($second); extra='not local' } -Depth 10))
    $result = Import-ThemeFiles @($single,$incoming,$single)
    if ($result -notlike 'Added 2 themes.*Skipped 1*' -or $palettes['theme:System'].ScrimOpacity -ne 0 -or
        $palettes['theme:System'].Partner -cne 'theme:Opaque ID') { throw 'Import, duplicate or pairing error.' }
    Write-ThemePreference 'theme:Opaque ID'
    Initialize-ThemeLibrary
    if ($preferredMode -cne 'theme:Opaque ID' -or $palettes.Count -ne 27 -or $palettes.Contains($missing) -or
        [IO.File]::ReadAllText($choice) -cne 'legacy' -or (Get-FileHash $legacy).Hash -ne $old -or
        [IO.File]::ReadAllText($single) -cne $json) { throw 'Upgrade or second launch lost changes.' }
    foreach ($kind in 'single','linked','all') {
        $path = Join-Path $sandbox "$kind.json"
        $null = Export-ThemeFile $path 'theme:Opaque ID' $kind
        Assert-Rejected { Export-ThemeFile $path 'theme:Opaque ID' $kind }
        $raw = [IO.File]::ReadAllText($path)
        $output = ConvertFrom-Json $raw
        $count = @{single=1;linked=2;all=27}[$kind]
        if ($output.themes.Count -ne $count -or $output.Source -cne 'https://github.com/JramJAM' -or
            $output.extra.Source -cne 'local' -or !$raw.Contains('1234567890123456789012345') -or
            $raw.Contains('jamDefaultThemes') -or $raw.Contains('sourceOrder') -or $raw.Contains('"hover"')) {
            throw 'Export lost metadata or contains private markers.'
        }
        if ($kind -eq 'linked' -and ($output.themes[0].id -cne 'System' -or
            $output.themes[0].treatments.future -cne 'retained' -or $output.themes[1].appearance -cne 'dark')) {
            throw 'Linked export lost variant order or legacy metadata.'
        }
    }
    $null = Export-ThemeFile $sandbox 'theme:Opaque ID' 'separate'
    foreach ($name in 'Previous import.json','Different name.json') {
        $variant = ConvertFrom-Json ([IO.File]::ReadAllText((Join-Path $sandbox $name)))
        if ($variant.themes.Count -ne 1 -or !$variant.themes[0].pairedThemeId -or
            $variant.Source -cne 'https://github.com/JramJAM') { throw 'Separate export lost links or writer.' }
    }
    Assert-Rejected { Export-ThemeFile $sandbox 'theme:System' 'separate' }
    $brokenLinks = Join-Path $sandbox 'links.json'
    $one,$two,$third = $bundle.themes[2,4,5]
    $one.id = 'one'
    $two.id = 'two'
    $third.id = 'three'
    $one.pairedThemeId = 'two'
    $two.pairedThemeId = 'one'
    $third.pairedThemeId = 'one'
    [IO.File]::WriteAllText($brokenLinks, (ConvertTo-Json @{themes=@($one,$two,$third)} -Depth 10))
    $null = Import-ThemeFiles $brokenLinks
    foreach ($key in 'theme:one','theme:two','theme:three') {
        if ($palettes[$key].Partner) { throw 'Invalid links hid an independent theme.' }
        Assert-Rejected { Export-ThemeFile $sandbox $key 'separate' }
    }
    $null = Remove-Theme $preferredMode
    Initialize-ThemeLibrary
    if ($preferredMode -cne 'System' -or $palettes['theme:System'].Partner) { throw 'Removal did not restore System Default.' }
    $null = Import-ThemeFiles (Join-Path $sandbox 'single.json')
    if (!$palettes['theme:System'].Partner) { throw 'Separate import lost the reciprocal link.' }
    foreach ($key in @($palettes.psbase.Keys)) { $null = Remove-Theme $key }
    Initialize-ThemeLibrary
    if ($palettes.Count -or $libraryError) { throw 'Empty library was repopulated.' }
    [IO.File]::WriteAllText($themeLibraryPath, '{invalid')
    Initialize-ThemeLibrary
    Assert-Rejected { Import-ThemeFiles $single }
    if (!$libraryError -or [IO.File]::ReadAllText($themeLibraryPath) -cne '{invalid') { throw 'Damaged file not protected.' }
    'PASS: exact asset, migration, second launch, pairs, roles, validation, conflicts, removal and exports.'
} finally {
    if ($sandbox -eq [IO.Path]::GetFullPath($sandbox) -and (Test-Path -LiteralPath $sandbox) -and
        !((Get-Item -LiteralPath $sandbox -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $sandbox -Recurse -Force
    }
}
