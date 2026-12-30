# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# No editor, monitoring or Startup. Only a disposable copy of the asset is writable.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent $PSScriptRoot
$asset = Join-Path $root 'assets/JAM Themes.json'
$bundle = ConvertFrom-Json ([IO.File]::ReadAllText($asset))
$watchdogDefaults = @{}
$watchdogNumbers = @()
$failureRules = @{}
. (Join-Path $root 'src/watchdog-editor.ps1')
. (Join-Path $root 'src/watchdog-theme-library.ps1')
$sandbox = Join-Path ([IO.Path]::GetTempPath()) ('JAM-Watchdog-palettes-' + [guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $sandbox) { throw 'Unexpected test directory.' }
$watchdogDirectory = Join-Path $sandbox 'profile'
$jam = Join-Path $sandbox 'JAM Themes.json'
$personal = Join-Path $watchdogDirectory 'User Themes.json'

function Assert-Rejected([scriptblock]$operation) {
    try { $null = & $operation } catch { return }
    throw "Expected the operation to fail: $operation"
}

function Open-TestLibrary([int]$count, [string]$choice = 'System') {
    Initialize-ThemeLibrary -BundledPath $jam
    if ($libraryError -or $themeLibraryPath -cne $personal -or $preferredMode -cne $choice -or $palettes.Count -ne $count) {
        throw "Expected $count themes and $choice. Got $($palettes.Count) and $preferredMode. $libraryWarning"
    }
    $previous = ''
    foreach ($view in $palettes.psbase.Values) {
        if ($previous -gt $view.Name) { throw 'The combined list must be alphabetical.' }
        $previous = $view.Name
    }
}

function Read-TestCollection([string]$path, [int]$count) {
    $raw = [IO.File]::ReadAllText($path)
    $doc = ConvertFrom-Json $raw
    if ($doc.themes -isnot [array] -or $doc.themes.Count -ne $count -or
        $doc.PSObject.Properties.Name -cnotcontains 'Source' -or $doc.Source -cne 'https://github.com/JramJAM' -or
        [regex]::Matches($raw, '"Source"\s*:\s*"https://github.com/JramJAM"').Count -ne 1 -or
        $raw.Contains('jamDefaultThemes') -or $raw.Contains('sourceOrder') -or $raw.Contains('"hover"')) {
        throw "Expected $count themes with one writer attribution and no internal markers in $path."
    }
    return $doc
}

function New-TestTheme([string]$id, [string]$name, [string]$mode = 'light', [string]$partner = '') {
    $sample = $bundle.themes | Where-Object appearance -CEQ $mode | Select-Object -First 1
    $item = ConvertFrom-Json (ConvertTo-Json $sample -Depth 10)
    $item.id = $id
    $item.name = $name
    if ($partner) { $item.pairedThemeId = $partner }
    else { $item.PSObject.Properties.Remove('pairedThemeId') }
    return $item
}

try {
    [void][IO.Directory]::CreateDirectory($watchdogDirectory)
    [IO.File]::Copy($asset, $jam)
    $legacy = Join-Path $watchdogDirectory 'themes.local.json'
    $combined = Join-Path $watchdogDirectory 'color-themes-v1.local.json'
    $oldTheme = New-TestTheme 'old' 'Previous import'
    $oldJson = ConvertTo-Json @{themes=@($oldTheme);jamDefaultThemes=@('former')} -Depth 10
    [IO.File]::WriteAllText($legacy, $oldJson)
    [IO.File]::WriteAllText($combined, $oldJson)
    [IO.File]::WriteAllText((Join-Path $watchdogDirectory 'appearance-v1.local.txt'), 'theme:old')
    Open-TestLibrary $bundle.themes.Count
    foreach ($item in $bundle.themes) {
        $view = $palettes["theme:$($item.id)"]
        if ($view.Partner -cne "theme:$($item.pairedThemeId)" -or $view.Dark -eq $palettes[$view.Partner].Dark -or
            $view.Roles.Count -ne 40 -or $view.Roles.primaryText -ne [Drawing.ColorTranslator]::FromHtml($item.swatches.($item.roles.primaryText))) {
            throw 'Bundled pairing or role resolution changed.'
        }
    }
    Write-ThemePreference 'System'
    Open-TestLibrary $bundle.themes.Count
    if ($libraryWarning -or (Import-ThemeFiles $jam) -notlike 'Skipped*' -or [IO.File]::Exists($personal)) {
        throw 'Loading or importing unchanged defaults created a personal collection.'
    }

    # An editable, unsorted catalog and two import files with three personal themes.
    $defaults = @(10..1 | ForEach-Object { New-TestTheme "default-$_" ('Group {0:d2}' -f $_) })
    $original = ConvertTo-Json @{themes=$defaults; catalog='installed'; Source='replace'} -Depth 10
    [IO.File]::WriteAllText($jam, $original)
    Open-TestLibrary 10
    $single = Join-Path $sandbox 'import.json'
    $invalid = Join-Path $sandbox 'bad.json'
    $item = New-TestTheme 'System' 'Group 05' 'light' 'Opaque ID'
    $item.PSObject.Properties.Remove('scrimOpacity')
    $item | Add-Member NoteProperty sourceOrder 2
    $item | Add-Member NoteProperty treatments @{hover='legacy';scrimOpacity=0;future='retained'}
    $json = ConvertTo-Json $item -Compress -Depth 10
    [IO.File]::WriteAllText($single, $json)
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
    if ([IO.File]::Exists($personal) -or $palettes.Count -ne 10) { throw 'Partial first import.' }
    $second = New-TestTheme 'Opaque ID' 'Group 05' 'dark' 'sYsTeM'
    $third = New-TestTheme 'third' 'Alpha'
    $incoming = Join-Path $sandbox 'collection.json'
    [IO.File]::WriteAllText($incoming, (ConvertTo-Json @{themes=@($second,$third); extra='not local'} -Depth 10))
    $firstWindow = [WatchdogAppearance.ThemeCollection]::new($personal, $jam, $false)
    $result = Import-ThemeFiles @($single,$incoming,$single)
    Assert-Rejected { $firstWindow.Import([string[]]@($single)) }
    $doc = Read-TestCollection $personal 3
    if ($result -notlike 'Added 3 themes.*Skipped 1*' -or $palettes['theme:System'].ScrimOpacity -ne 0 -or
        $palettes['theme:System'].Partner -cne 'theme:Opaque ID' -or $doc.extra -or $doc.catalog -or
        [IO.File]::ReadAllText($jam) -cne $original -or [IO.File]::ReadAllText($single) -cne $json) {
        throw 'Import, duplicate, ownership or pairing error.'
    }
    Write-ThemePreference 'theme:Opaque ID'
    Open-TestLibrary 13 'theme:Opaque ID'
    $userJson = [IO.File]::ReadAllText($personal)
    $null = Remove-Theme 'theme:default-1'
    $null = Remove-Theme 'theme:default-2'
    Open-TestLibrary 11 'theme:Opaque ID'
    $doc = Read-TestCollection $jam 8
    if ($doc.catalog -cne 'installed' -or $palettes.Contains('theme:default-1') -or $palettes.Contains('theme:default-2')) {
        throw 'Deleted defaults returned or catalog metadata was lost.'
    }
    $replacement = @(1..4 | ForEach-Object { New-TestTheme "new-$_" "New $_" })
    [IO.File]::WriteAllText($jam, (ConvertTo-Json @{themes=$replacement} -Depth 10))
    Open-TestLibrary 7 'theme:Opaque ID'
    if ($palettes.Contains('theme:default-3') -or !$palettes.Contains('theme:new-4')) { throw 'Catalog replacement failed.' }
    $replacement[0].name = 'Updated'
    $replacement[0].swatches.s1 = '#102030'
    [IO.File]::WriteAllText($jam, (ConvertTo-Json @{themes=$replacement} -Depth 10))
    Open-TestLibrary 7 'theme:Opaque ID'
    if ($palettes['theme:new-1'].Name -cne 'Updated' -or $palettes['theme:new-1'].Swatches[0] -ne [Drawing.ColorTranslator]::FromHtml('#102030')) {
        throw 'An edited default retained its previous name or color.'
    }
    [IO.File]::WriteAllText($jam, $original)
    Open-TestLibrary 13 'theme:Opaque ID'
    if (!$palettes.Contains('theme:default-1') -or !$palettes.Contains('theme:default-2') -or
        [IO.File]::ReadAllText($personal) -cne $userJson) { throw 'Restoring defaults failed or modified personal data.' }

    # An intervening personal edit must not be overwritten by the current window.
    $edited = $userJson.Insert(1, '"extra":{"Source":"local","huge":1234567890123456789012345},')
    [IO.File]::WriteAllText($personal, $edited)
    Assert-Rejected { Remove-Theme 'theme:third' }
    if (!$palettes.Contains('theme:third') -or [IO.File]::ReadAllText($personal) -cne $edited) { throw 'Lost external edit.' }
    Open-TestLibrary 13 'theme:Opaque ID'
    $otherWindow = [WatchdogAppearance.ThemeCollection]::new($personal, $jam, $false)
    $override = Join-Path $sandbox 'override.json'
    $custom = New-TestTheme 'DEFAULT-4' 'Personal override'
    [IO.File]::WriteAllText($override, (ConvertTo-Json $custom -Depth 10))
    $null = $otherWindow.Import([string[]]@($override))
    Assert-Rejected { Remove-Theme 'theme:default-4' }
    Open-TestLibrary 13 'theme:Opaque ID'
    $custom.id = 'default-4'
    [IO.File]::WriteAllText($override, (ConvertTo-Json $custom -Depth 10))
    if ($palettes['theme:default-4'].Name -cne 'Personal override' -or (Import-ThemeFiles $override) -notlike 'Skipped*') {
        throw 'Personal ID did not take precedence case-insensitively.'
    }
    $null = Remove-Theme 'theme:default-4'
    if ($palettes['theme:default-4'].Name -cne 'Group 04' -or [IO.File]::ReadAllText($jam) -cne $original) {
        throw 'Deleting a personal override changed the installed theme.'
    }
    [IO.File]::WriteAllText($jam, $original + ' ')
    Assert-Rejected { Remove-Theme 'theme:default-4' }
    if ([IO.File]::ReadAllText($jam) -cne ($original + ' ')) { throw 'Overwrote a changed default file.' }
    Open-TestLibrary 13 'theme:Opaque ID'
    foreach ($file in $jam,$personal) {
        $content = [IO.File]::ReadAllText($file)
        $attributes = [IO.File]::GetAttributes($file)
        try {
            [IO.File]::SetAttributes($file, $attributes -bor [IO.FileAttributes]::ReadOnly)
            if ($file -eq $jam) { Assert-Rejected { Remove-Theme 'theme:default-4' } }
            else { Assert-Rejected { Remove-Theme 'theme:third' } }
            if ([IO.File]::ReadAllText($file) -cne $content -or $palettes.Count -ne 13) { throw 'Read-only edit succeeded.' }
        } finally { [IO.File]::SetAttributes($file, $attributes) }
    }

    # Move one half to the installed catalog, then export a cross-source pair.
    $null = Remove-Theme 'theme:System'
    if ($palettes['theme:Opaque ID'].Partner) { throw 'A missing partner still appears paired.' }
    [IO.File]::WriteAllText($jam, ('{"catalog":"installed","themes":[' + $json + ']}'))
    Open-TestLibrary 3 'theme:Opaque ID'
    if ($palettes['theme:Opaque ID'].Partner -cne 'theme:System') { throw 'Cross-source pair missing.' }
    foreach ($kind in 'single','linked','all') {
        $path = Join-Path $sandbox "$kind.json"
        $null = Export-ThemeFile $path 'theme:Opaque ID' $kind
        Assert-Rejected { Export-ThemeFile $path 'theme:Opaque ID' $kind }
        $output = Read-TestCollection $path (@{single=1;linked=2;all=3}[$kind])
        if ($output.extra.Source -cne 'local' -or ![IO.File]::ReadAllText($path).Contains('1234567890123456789012345') -or
            ($kind -eq 'single' -and $output.catalog) -or ($kind -ne 'single' -and $output.catalog -cne 'installed')) {
            throw 'Export lost metadata or included another file owner.'
        }
        if ($kind -eq 'linked' -and ($output.themes[0].id -cne 'System' -or
            $output.themes[0].treatments.future -cne 'retained' -or $output.themes[1].appearance -cne 'dark')) {
            throw 'Linked export lost variant order or legacy metadata.'
        }
    }
    $null = Export-ThemeFile $sandbox 'theme:Opaque ID' 'separate'
    $light = Read-TestCollection (Join-Path $sandbox 'Group 05 Light.json') 1
    $dark = Read-TestCollection (Join-Path $sandbox 'Group 05 Dark.json') 1
    if ($light.themes[0].pairedThemeId -cne 'Opaque ID' -or $dark.themes[0].pairedThemeId -cne 'sYsTeM' -or
        $light.catalog -cne 'installed' -or $light.extra -or $dark.extra.Source -cne 'local' -or $dark.catalog) {
        throw 'Split export mixed the two source documents or lost the reciprocal links.'
    }
    Assert-Rejected { Export-ThemeFile $sandbox 'theme:System' 'separate' }
    $null = Remove-Theme $preferredMode
    Open-TestLibrary 2
    $null = Import-ThemeFiles (Join-Path $sandbox 'single.json')
    if (!$palettes['theme:System'].Partner) { throw 'Reimport lost the reciprocal link.' }

    $brokenLinks = Join-Path $sandbox 'links.json'
    $one = New-TestTheme 'one' 'One' 'light' 'two'
    $two = New-TestTheme 'two' 'Two' 'light' 'one'
    $three = New-TestTheme 'three' 'Three' 'dark' 'one'
    [IO.File]::WriteAllText($brokenLinks, (ConvertTo-Json @{themes=@($one,$two,$three)} -Depth 10))
    $null = Import-ThemeFiles $brokenLinks
    foreach ($key in 'theme:one','theme:two','theme:three') {
        if ($palettes[$key].Partner) { throw 'Invalid links hid an independent theme.' }
        Assert-Rejected { Export-ThemeFile $sandbox $key 'separate' }
    }
    foreach ($key in @($palettes.psbase.Keys)) { $null = Remove-Theme $key }
    Open-TestLibrary 0
    $null = Read-TestCollection $jam 0
    $null = Read-TestCollection $personal 0

    # Missing and damaged sources must not disable or contaminate the other file.
    [IO.File]::Delete($personal)
    [IO.File]::Delete($jam)
    Open-TestLibrary 0
    foreach ($mode in 'Light','Dark','System') {
        Write-ThemePreference $mode
        Open-TestLibrary 0 $mode
    }
    Assert-Rejected { Export-ThemeFile $jam 'System' 'all' }
    Assert-Rejected { Export-ThemeFile $personal 'System' 'all' }
    if ([IO.File]::Exists($jam) -or [IO.File]::Exists($personal)) { throw 'Regenerated missing files.' }
    $null = Import-ThemeFiles $single
    Write-ThemePreference 'theme:System'
    Open-TestLibrary 1 'theme:System'
    if ([IO.File]::Exists($jam)) { throw 'Personal import regenerated defaults.' }
    [IO.File]::WriteAllText($jam, '{invalid')
    Open-TestLibrary 1 'theme:System'
    if (!$libraryWarning) { throw 'Missing warning for invalid defaults.' }
    $null = Import-ThemeFiles $incoming
    Open-TestLibrary 3 'theme:System'
    if ([IO.File]::ReadAllText($jam) -cne '{invalid') { throw 'Import overwrote damaged defaults.' }
    [IO.File]::WriteAllText($jam, '{"themes":[]}')
    Open-TestLibrary 3 'theme:System'
    [IO.File]::WriteAllText($personal, '{invalid')
    [IO.File]::WriteAllText($jam, $original)
    Open-TestLibrary 10
    if (!$themeCollection.Warning) { throw 'Missing warning for invalid personal file.' }
    Assert-Rejected { Import-ThemeFiles $single }
    $null = Remove-Theme 'theme:default-1'
    $null = Read-TestCollection $jam 9
    if ([IO.File]::ReadAllText($personal) -cne '{invalid') { throw 'Overwrote damaged personal file.' }
    Write-ThemePreference 'theme:default-2'
    [IO.File]::Delete($jam)
    Open-TestLibrary 0
    if ([IO.File]::ReadAllText($legacy) -cne $oldJson -or [IO.File]::ReadAllText($combined) -cne $oldJson) {
        throw 'Obsolete collections were modified.'
    }
    'PASS: independent catalogs, replacement, validation, conflicts, pairs, ownership, selection and exports.'
} finally {
    if ($sandbox -eq [IO.Path]::GetFullPath($sandbox) -and (Test-Path -LiteralPath $sandbox) -and
        !((Get-Item -LiteralPath $sandbox -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Remove-Item -LiteralPath $sandbox -Recurse -Force
    }
}
