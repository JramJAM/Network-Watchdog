# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:RUNNER_TEMP 'portable'
New-Item -ItemType Directory -Path $root | Out-Null
$previous = Join-Path $env:RUNNER_TEMP 'previous.zip'
# Package.ps1 authenticates this historical writer before loading any functions.
Invoke-WebRequest -UseBasicParsing -OutFile $previous -Uri 'https://github.com/JramJAM/Network-Watchdog/releases/download/20261226/JAM.Network.Watchdog-Windows-20261226.zip'

function Invoke-IsolatedTest([string]$Name, [string[]]$Options = @()) {
    Write-Host "::group::$Name"
    & powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File ".\tests\$Name.ps1" @Options
    if ($LASTEXITCODE) { throw "$Name failed" }
    Write-Host '::endgroup::'
}
foreach ($test in 'Smoke','Core','Monitor','WorkerLifetime','Recovery','RecoveryEditor','Startup',
                  'AppEditor','Settings','ThemeLibrary','Palette','Header','Launch','Privacy','Sync') {
    Invoke-IsolatedTest $test
}
$options = @('-PreviousZip', $previous, '-Launch')
$build = @{ OutputDirectory = $root }
if ($env:GITHUB_REF_TYPE -eq 'tag' -and $env:GITHUB_EVENT_NAME -eq 'push') {
    $options += @('-ReviewedCommit', $env:GITHUB_SHA)
    $build.ReviewedCommit = $env:GITHUB_SHA
} else {
    $build.TestWorkingTree = $true
}
Invoke-IsolatedTest Package $options
$result = & .\tools\Build-Portable.ps1 @build
Expand-Archive -LiteralPath $result.Path -DestinationPath "$root\extracted"
Invoke-IsolatedTest Launch @('-PortableFolder', "$root\extracted\JAM Network Watchdog")
Write-Host "Windows SHA256 $($result.SHA256)"
