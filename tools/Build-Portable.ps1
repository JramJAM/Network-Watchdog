# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Build locally. This script never tags, uploads, or replaces an existing file.
[CmdletBinding(DefaultParameterSetName = 'Release')]
param(
    [string]$OutputDirectory,
    [switch]$StageOnly,
    [Parameter(Mandatory, ParameterSetName = 'Release')]
    [ValidatePattern('^[0-9a-f]{40}$')][string]$ReviewedCommit,
    [Parameter(Mandatory, ParameterSetName = 'Test')][switch]$TestWorkingTree
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$root = Split-Path -Parent $PSScriptRoot
$product = 'JAM Network Watchdog'
$today = [DateTime]::Today
$date = $today.ToString('yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture)
if (!$PSBoundParameters.ContainsKey('OutputDirectory')) {
    $subfolder = if ($StageOnly) { 'dist\windows' } else { 'dist\packages' }
    $OutputDirectory = Join-Path $root $subfolder
    [void][IO.Directory]::CreateDirectory($OutputDirectory)
}
$output = Get-Item -LiteralPath $OutputDirectory -Force
if ($output -isnot [IO.DirectoryInfo]) { throw 'Choose an existing output directory.' }
$leaf = if ($StageOnly) { $product } else { "$product-Windows-$date.zip" }
$target = Join-Path $output.FullName $leaf
if (Test-Path -LiteralPath $target) { throw 'The destination already exists. Choose another directory.' }

# Only runtime inputs and the manual's actual images belong in a distribution.
$files = [ordered]@{
    "$product.bat" = "$product.bat"
    "$product Settings.bat" = 'settings.bat'
    'src/watchdog-editor.ps1' = 'app/watchdog-editor.ps1'
    'src/watchdog-history.cs' = 'app/watchdog-history.cs'
    'src/watchdog-settings.ps1' = 'app/watchdog-settings.ps1'
    'src/watchdog-recovery.ps1' = 'app/watchdog-recovery.ps1'
    'src/watchdog-startup.ps1' = 'app/watchdog-startup.ps1'
    'src/watchdog-theme.ps1' = 'app/watchdog-theme.ps1'
    'src/watchdog-theme.cs' = 'app/watchdog-theme.cs'
    'src/watchdog-palettes.ps1' = 'app/watchdog-palettes.ps1'
    'src/watchdog-theme-library.ps1' = 'app/watchdog-theme-library.ps1'
    'src/watchdog-theme-file.cs' = 'app/watchdog-theme-file.cs'
    'assets/JAM Themes.json' = 'app/assets/JAM Themes.json'
    'LICENSE' = 'app/LICENSE'
    'README.md' = 'app/README.md'
}
$name = 'JAM-Watchdog-build-' + [guid]::NewGuid().ToString('N')
$work = Join-Path $output.FullName $name
if (Test-Path -LiteralPath $work) { throw 'Build workspace already exists.' }
try {
    [void][IO.Directory]::CreateDirectory($work)
    if ($TestWorkingTree) {
        $source = $root
    } else {
        $head = & git --no-replace-objects -C $root rev-parse HEAD
        if ($LASTEXITCODE -or $head -cne $ReviewedCommit) { throw 'Expected the full reviewed HEAD commit ID.' }
        $changes = & git --no-optional-locks -C $root status --porcelain -uall
        if ($LASTEXITCODE -or $changes) { throw 'Use a clean checkout to build a release.' }
        Push-Location -LiteralPath $root
        try {
            & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .githooks/check-privacy.ps1 -Range $ReviewedCommit
            if ($LASTEXITCODE) { throw 'Privacy review failed. No release package was created.' }
        } finally { Pop-Location }
        # Read the pinned revision even if the working tree changes during the build.
        $source = Join-Path $work 'source'
        $archive = Join-Path $work 'reviewed.zip'
        $inputs = @($files.Keys) + 'docs/screenshots'
        & git --no-replace-objects -C $root archive --format=zip "--output=$archive" $ReviewedCommit -- @inputs
        if ($LASTEXITCODE) { throw 'Could not export the reviewed package files.' }
        [IO.Compression.ZipFile]::ExtractToDirectory($archive, $source)
    }
    $manual = [IO.File]::ReadAllText((Join-Path $source 'README.md'))
    $images = [regex]::Matches($manual, '!\[[^\]\r\n]*\]\(([^)\r\n]+)\)')
    if (!$images.Count) { throw 'The manual is missing its screenshots.' }
    foreach ($image in $images) {
        $path = $image.Groups[1].Value
        if ($path -cnotmatch '^docs/screenshots/[A-Za-z0-9_-]+\.png$') { throw 'Unexpected manual image path.' }
        $files[$path] = "app/$path"
    }
    $temporary = Join-Path $work 'portable.zip'
    $zip = [IO.Compression.ZipFile]::Open($temporary, 'Create')
    try {
        foreach ($entry in $files.GetEnumerator()) {
            $file = Get-Item -LiteralPath (Join-Path $source $entry.Key) -Force
            if (!$file.Length -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw "Expected a nonempty regular file for $($entry.Key)."
            }
            $item = $zip.CreateEntry("$product/$($entry.Value)")
            $item.LastWriteTime = [DateTimeOffset]::new($today)
            $writer = $item.Open()
            try {
                $reader = $file.OpenRead()
                try { $reader.CopyTo($writer) } finally { $reader.Dispose() }
            } finally { $writer.Dispose() }
        }
    } finally { $zip.Dispose() }
    if ($StageOnly) {
        # Use the same manifest and bytes as the ZIP. Publish the complete folder in one move.
        $staging = Join-Path $work 'staging'
        [IO.Compression.ZipFile]::ExtractToDirectory($temporary, $staging)
        [IO.Directory]::Move((Join-Path $staging $product), $target)
        return [pscustomobject]@{ Path = $target; Commit = $ReviewedCommit; TestOnly = [bool]$TestWorkingTree }
    }
    $hash = (Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash
    [IO.File]::Move($temporary, $target)
    [pscustomobject]@{ Path = $target; SHA256 = $hash; Commit = $ReviewedCommit; TestOnly = [bool]$TestWorkingTree }
} finally {
    if (Test-Path -LiteralPath $work) {
        $folder = Get-Item -LiteralPath $work -Force
        if ($folder.FullName -ne [IO.Path]::Combine($output.FullName, $name) -or
            ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected build workspace.' }
        Remove-Item -LiteralPath $folder.FullName -Recurse -Force
        if (Test-Path -LiteralPath $work) { throw 'Build workspace remains.' }
    }
}
