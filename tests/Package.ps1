# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Offline ZIP checks. -Launch also runs the UI and isolated monitor check.
param([string]$PreviousZip, [string]$ReviewedCommit, [switch]$Launch)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem, System.Drawing
$build = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools\Build-Portable.ps1'
$product = 'JAM Network Watchdog'
$release20261224 = 'ba9b5b8790e8220ffa9778691a8440818770e0542e5f8537dd83fde702f397a2'
$release20261226 = '049911c081143dad889963041e7dd5e8016bcd76abcc79e9bc122d8869c11e47'
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name = 'JAM-Watchdog-package-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $name
$savedLocal = $env:LOCALAPPDATA
$fixture = Join-Path $sandbox 'profile\NetworkWatchdog\settings.json'

function Test-PackagedLaunch([string]$folder) {
    $test = Join-Path $PSScriptRoot 'Launch.ps1'
    & powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File $test -PortableFolder $folder
    if ($LASTEXITCODE) { throw 'Packaged entry point verification failed.' }
}

function Get-ConfigurationBlock([string]$Folder) {
    $batch = [IO.File]::ReadAllText((Join-Path $Folder "$product.bat"))
    $block = [regex]::Match($batch, '(?ms)^# BEGIN WATCHDOG CONFIGURATION\r?\n(.*?)^# END WATCHDOG CONFIGURATION\s*$')
    if (!$block.Success) { throw 'Missing configuration in the packaged launcher.' }
    [scriptblock]::Create($block.Groups[1].Value)
}

function Write-PreviousProfile {
    # Only execute reviewed functions from the exact historical asset.
    $original = '2bc3d49eddc94490c35b75578f56c1e54a3415ddb1db00e423adb3b089d44a11'
    $release20261219 = '22ad87fb650070e98003756c5d272fb05ff2a8a7c179b8c2f6676eddec4684c4'
    $release20261221 = '5542e14971bd82944e63d01765af96590cb2f216ca8656a764bc132489ea7c83'
    $old = Join-Path $sandbox 'previous'
    $copy = Join-Path $sandbox 'previous.zip'
    Copy-Item -LiteralPath $PreviousZip -Destination $copy
    $checksum = (Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash
    if ($checksum -notin $original, $release20261219, $release20261221, $release20261224, $release20261226) { throw 'Unrecognized previous Watchdog ZIP.' }
    $usesAppFolder = $checksum -ne $original
    [IO.Compression.ZipFile]::ExtractToDirectory($copy, $old)
    if ($usesAppFolder) { $old = Join-Path $old $product }
    . (Get-ConfigurationBlock $old)
    if ($settingsPath -ne $fixture) { throw 'Unexpected previous profile path.' }
    $relative = if ($usesAppFolder) { 'app/watchdog-settings.ps1' } else { 'data/watchdog-settings.ps1' }
    if ($checksum -eq $release20261226) { $relative = 'app/watchdog-editor.ps1' }
    $text = [IO.File]::ReadAllText((Join-Path $old $relative))
    $ast = ([scriptblock]::Create($text)).Ast
    $functions = @('Write-SettingsFile')
    if ($usesAppFolder) {
        $functions += @('Get-ContentFingerprint','Get-SettingsRevision')
        $editorState = @{ Revision = ''; Recover = $false }
    }
    if ($checksum -eq $release20261219) {
        $catalog = Join-Path $old 'app/modern-color-schemes.json'
        # Keep the former catalog out of the active library, just as on upgrade.
        [void][IO.Directory]::CreateDirectory($watchdogDirectory)
        [IO.File]::Copy($catalog, (Join-Path $watchdogDirectory 'themes.local.json'))
    }
    foreach ($name in $functions) {
        $function = $ast.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $false)
        if (!$function) { throw 'Missing previous settings function.' }
        . ([scriptblock]::Create($function.Extent.Text))
    }
    $values = Read-WatchdogSettings
    $values.TARGETS = '127.0.0.1 localhost'
    $values.FAILURE_RULE = 'Required'
    $values.REQUIRED_HOSTS = 'localhost'
    $values.MAX_FAILS = 7
    $values.LOCK_WORKSTATION = $false
    $values.SCHEDULE_SHUTDOWN = $false
    $values.CLOSE_APPS = @(@{ Image = "Sample $([char]0x03A9).exe"; Enabled = $false })
    if ($checksum -in $release20261224,$release20261226) {
        $values.RECOVERY_COMMANDS = @(@{ Value = 'echo Sample'; Enabled = $false })
    }
    if ($usesAppFolder) {
        $watchdogDefaults.HISTORY_DAYS = 7
        $watchdogNumbers += @{ Key = 'HISTORY_DAYS'; Label = 'Days to keep'; Min = 1; Max = 9999 }
        $values.HISTORY_DAYS = 3
    }
    Write-SettingsFile $settingsPath ((ConvertTo-WatchdogSettings $values) | ConvertTo-Json -Depth 4)
    Write-SettingsFile $eventPath 'Sample event'
    Write-SettingsFile (Join-Path $watchdogDirectory 'appearance.txt') 'System'
    if (!(Read-WatchdogSettings).DRY_RUN) { throw 'Expected an isolated dry run.' }
}

function Assert-PortableRoot([string]$folder) {
    $items = @(Get-ChildItem -LiteralPath $folder -Force)
    if ((Compare-Object @("$product.bat", 'settings.bat', 'app') $items.Name -CaseSensitive) -or
        !(Test-Path -LiteralPath (Join-Path $folder 'app') -PathType Container) -or
        (Test-Path -LiteralPath (Join-Path $folder "app/$product Settings.bat"))) {
        throw 'Expected only JAM Network Watchdog.bat, settings.bat and app/ at the portable root.'
    }
}

function Assert-PackageContents($Archive, $Destination) {
    $expected = @("$product.bat", 'settings.bat', 'app/LICENSE', 'app/README.md',
        'app/watchdog-editor.ps1', 'app/watchdog-history.cs',
        'app/watchdog-settings.ps1', 'app/watchdog-recovery.ps1', 'app/watchdog-startup.ps1', 'app/watchdog-theme.cs', 'app/watchdog-theme.ps1',
        'app/watchdog-palettes.ps1', 'app/watchdog-theme-library.ps1',
        'app/watchdog-theme-file.cs', 'app/assets/JAM Themes.json')
    [IO.Compression.ZipFile]::ExtractToDirectory($Archive, $Destination)
    $folder = Join-Path $Destination $product
    $app = Join-Path $folder 'app'
    $manual = [IO.File]::ReadAllText((Join-Path $app 'README.md'))
    $root = Split-Path -Parent $PSScriptRoot
    foreach ($entry in $expected) {
        $inputPath = switch ($entry) {
            'settings.bat' { "$product Settings.bat" }
            'app/assets/JAM Themes.json' { 'assets/JAM Themes.json' }
            'app/LICENSE' { 'LICENSE' }
            'app/README.md' { 'README.md' }
            default { $entry -replace '^app/', 'src/' }
        }
        $original = Get-FileHash -LiteralPath (Join-Path $root $inputPath)
        if ((Get-FileHash -LiteralPath (Join-Path $folder $entry)).Hash -ne $original.Hash) {
            throw "The packaged file differs from the original: $entry"
        }
    }
    $images = [regex]::Matches($manual, '!\[[^\]\r\n]*\]\((docs/screenshots/[A-Za-z0-9_-]+\.png)\)')
    if (!$images.Count) { throw 'The extracted manual needs local screenshots.' }
    foreach ($reference in $images) {
        $path = $reference.Groups[1].Value
        if ("app/$path" -cnotin $expected) { $expected += "app/$path" }
        $image = [Drawing.Image]::FromFile((Join-Path $app $path))
        try {
            if ($image.RawFormat.Guid -ne [Drawing.Imaging.ImageFormat]::Png.Guid) { throw 'Invalid screenshot.' }
        } finally { $image.Dispose() }
    }
    $zip = [IO.Compression.ZipFile]::OpenRead($Archive)
    try {
        $actual = @($zip.Entries | ForEach-Object FullName)
        $manifest = @($expected | ForEach-Object { "$product/$_" })
        if (Compare-Object $manifest $actual -CaseSensitive) { throw 'The ZIP contains missing or extra entries.' }
    } finally { $zip.Dispose() }
    Assert-PortableRoot $folder
    foreach ($file in 'watchdog-settings.ps1', 'watchdog-theme.ps1', 'watchdog-palettes.ps1', 'watchdog-theme-library.ps1') {
        [void][scriptblock]::Create([IO.File]::ReadAllText((Join-Path $app $file)))
    }
}

if (Test-Path -LiteralPath $sandbox) { throw 'Package test directory already exists.' }
try {
    [void][IO.Directory]::CreateDirectory($sandbox)
    $env:LOCALAPPDATA = Join-Path $sandbox 'profile'
    $options = @{ OutputDirectory = $sandbox }
    if ($ReviewedCommit) { $options.ReviewedCommit = $ReviewedCommit } else { $options.TestWorkingTree = $true }
    $result = & $build @options
    $date = [DateTime]::Today.ToString('yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture)
    if ((Split-Path -Leaf $result.Path) -cne "$product-Windows-$date.zip") { throw 'Incorrect ZIP filename.' }
    $blocked = $false
    try { & $build @options } catch { $blocked = $_.Exception.Message -like 'The destination already exists*' }
    if (!$blocked -or (Get-FileHash -LiteralPath $result.Path).Hash -ne $result.SHA256) {
        throw 'The package must be protected from overwrites.'
    }
    $clean = Join-Path $sandbox 'clean'
    Assert-PackageContents $result.Path $clean
    $staged = & $build @options -StageOnly
    $blocked = $false
    try { & $build @options -StageOnly } catch { $blocked = $_.Exception.Message -like 'The destination already exists*' }
    if (!$blocked -or $staged.Path -cne (Join-Path $sandbox $product)) { throw 'Unexpected staging destination or overwrite.' }
    Assert-PortableRoot $staged.Path
    $extracted = Join-Path $clean $product
    function Get-Manifest([string]$base) {
        Get-ChildItem -LiteralPath $base -Recurse -Force -File | ForEach-Object {
            $_.FullName.Substring($base.Length) + ' ' + (Get-FileHash -LiteralPath $_.FullName).Hash
        }
    }
    if (Compare-Object (Get-Manifest $extracted) (Get-Manifest $staged.Path) -CaseSensitive) {
        throw 'Staged files differ from the extracted ZIP.'
    }
    if ($Launch) { Test-PackagedLaunch $extracted }
    . (Get-ConfigurationBlock (Join-Path $clean $product))
    if ($settingsPath -ne $fixture) { throw 'Unexpected profile path.' }
    $fresh = Read-WatchdogSettings
    if (!$fresh.DRY_RUN -or $fresh.TARGETS -ne '127.0.0.1' -or $fresh.REQUIRED_HOSTS -or $fresh.CLOSE_APPS.Count -or
        $fresh.RECOVERY_APPS.Count -or $fresh.RECOVERY_COMMANDS.Count) {
        throw 'Unsafe packaged defaults.'
    }
    $moved = Join-Path $sandbox "moved $([char]0x03A9) & folder"
    $source = Get-Item -LiteralPath (Join-Path $clean $product)
    if ($source.FullName -ne [IO.Path]::Combine($sandbox, 'clean', $product) -or
        ($source.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        [IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($moved)) -ne $sandbox) {
        throw 'Unexpected portability test directory.'
    }
    Move-Item -LiteralPath $source.FullName -Destination $moved
    if ($Launch) { Test-PackagedLaunch $moved }
    . (Get-ConfigurationBlock $moved)
    if ($settingsPath -ne $fixture -or !(Read-WatchdogSettings).DRY_RUN) { throw 'Moved copy lost its clean defaults.' }
    # Exercise the moved runtime and its own editable asset, away from the checkout.
    . (Join-Path $moved 'app/watchdog-theme-library.ps1')
    $installed = Join-Path $moved 'app/assets/JAM Themes.json'
    $catalog = [IO.File]::ReadAllBytes($installed)
    $count = (ConvertFrom-Json ([Text.Encoding]::UTF8.GetString($catalog))).themes.Count
    Initialize-ThemeLibrary
    if ($libraryError -or $palettes.Count -ne $count -or [IO.File]::Exists($themeLibraryPath)) {
        throw 'The moved app must use its installed collection directly.'
    }
    $null = Remove-Theme @($palettes.psbase.Keys)[0]
    Initialize-ThemeLibrary
    if ($palettes.Count -ne $count - 1 -or [IO.File]::Exists($themeLibraryPath)) { throw 'Unexpected removal target.' }
    [IO.File]::Delete($installed)
    Initialize-ThemeLibrary
    if ($palettes.Count -or [IO.File]::Exists($installed)) { throw 'Unexpected fallback collection.' }
    [IO.File]::WriteAllBytes($installed, $catalog)
    Initialize-ThemeLibrary
    if ($palettes.Count -ne $count) { throw 'Replacing the asset did not restore defaults.' }
    if ($PreviousZip) {
        Write-PreviousProfile
        $legacy = Join-Path $watchdogDirectory 'themes.local.json'
        if (![IO.File]::Exists($legacy)) {
            [IO.File]::WriteAllText($legacy, '{"schemaVersion":2,"themes":[]}')
        }
        $before = Get-FileHash -LiteralPath $settingsPath, $eventPath, $legacy, (Join-Path $watchdogDirectory 'appearance.txt')
        . (Join-Path $moved 'app/watchdog-editor.ps1')
        Initialize-ThemeLibrary
        if ($libraryError -or $palettes.Count -ne $count -or $preferredMode -cne 'System') {
            throw 'Moved Settings did not read JAM Themes on upgrade.'
        }
        . (Get-ConfigurationBlock $moved)
        $watchdogDefaults.HISTORY_DAYS = 7
        $watchdogNumbers += @{ Key = 'HISTORY_DAYS'; Label = 'Days to keep'; Min = 1; Max = 9999 }
        $loaded = Read-WatchdogSettings
        $expectedDays = if (Test-Path -LiteralPath (Join-Path $sandbox "previous/$product/app/watchdog-settings.ps1")) { 3 } else { 7 }
        if ($loaded.RECOVERY_APPS.Count) { throw 'Unexpected recovery apps.' }
        if ((Get-FileHash -LiteralPath $PreviousZip).Hash -in $release20261224,$release20261226) {
            if ($loaded.RECOVERY_COMMANDS.Count -ne 1 -or $loaded.RECOVERY_COMMANDS[0].Enabled -or
                $loaded.RECOVERY_COMMANDS[0].Value -cne 'echo Sample') { throw 'Previous recovery command changed.' }
        } elseif ($loaded.RECOVERY_COMMANDS.Count) { throw 'Unexpected recovery commands.' }
        if ($loaded.HISTORY_DAYS -ne $expectedDays) { throw 'Unexpected retention period.' }
        if (!$loaded.DRY_RUN -or $loaded.TARGETS -ne '127.0.0.1 localhost' -or $loaded.FAILURE_RULE -ne 'Required' -or
            $loaded.REQUIRED_HOSTS -ne 'localhost' -or $loaded.MAX_FAILS -ne 7 -or $loaded.LOCK_WORKSTATION -or
            $loaded.SCHEDULE_SHUTDOWN -or $loaded.CLOSE_APPS.Count -ne 1 -or $loaded.CLOSE_APPS[0].Enabled -or
            $loaded.CLOSE_APPS[0].Image -cne "Sample $([char]0x03A9).exe") { throw 'Previous settings changed.' }
        foreach ($file in $before) {
            if ((Get-FileHash -LiteralPath $file.Path).Hash -ne $file.Hash) { throw 'Upgrade modified a profile file.' }
        }
        'PASS: verified prior ZIP, previous settings writer, moved reader and preserved files.'
    }
    "PASS: $product-Windows-$date.zip, exact layout, images, defaults, collision protection. SHA256 $($result.SHA256)"
} finally {
    $env:LOCALAPPDATA = $savedLocal
    if (Test-Path -LiteralPath $sandbox) {
        $folder = Get-Item -LiteralPath $sandbox -Force
        if ($folder.FullName -ne [IO.Path]::Combine($temp, $name) -or
            ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected package test directory.' }
        Remove-Item -LiteralPath $folder.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Package test directory remains.' }
    }
}
