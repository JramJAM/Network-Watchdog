# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Run in a fresh Windows PowerShell 5.1 process. All Git traffic is local.
$ErrorActionPreference = 'Stop'
$source = Split-Path -Parent $PSScriptRoot
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name = 'JAM-Network-Watchdog-sync-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $name
$repo = Join-Path $sandbox 'checkout'
$bare = Join-Path $sandbox 'origin.git'
$savedLocal = $env:LOCALAPPDATA
$savedGit = @(Get-ChildItem Env:GIT_*)
$fixtureId = 1493947919
$extraDestination = $false
$fixtureVisibility = 'private'
$fixturePrivate = $true

function Invoke-FixtureGit {
    $result = & git.exe @args
    if ($LASTEXITCODE) { throw "Fixture Git command failed ($($args[0]))." }
    $result
}

# Simulate GitHub metadata. Real Git traffic stays in the temporary directory.
function Invoke-SyncTestGit {
    if ($args[0] -eq 'remote' -and $args[1] -eq 'get-url') {
        $global:LASTEXITCODE = 0
        if ($extraDestination -and '--push' -in $args) { 'https://example.invalid/other.git' }
        return 'https://github.com/JramJAM/Network-Watchdog.git'
    }
    & git.exe @args
}

function Invoke-SyncTestGitHub {
    $global:LASTEXITCODE = 0
    if ($args[0] -eq 'auth' -and $args[1] -eq 'status') { return }
    if ($args[0] -eq 'api' -and 'user' -in $args) { return 'JramJAM' }
    if ($args[0] -ne 'api' -or 'repos/JramJAM/Network-Watchdog' -notin $args) {
        throw 'Unexpected GitHub command in test.'
    }
    @{
        id = $fixtureId; full_name = 'JramJAM/Network-Watchdog'
        owner = @{ type = 'User'; login = 'JramJAM' }
        visibility = $fixtureVisibility; private = $fixturePrivate; fork = $false
        default_branch = 'main'; archived = $false
    } | ConvertTo-Json -Compress
}

function Assert-Sync($Case, $Allow, $LocalTip, $RemoteTip, $Review = @{}) {
    Set-Alias -Scope Local -Name git -Value Invoke-SyncTestGit
    Set-Alias -Scope Local -Name gh -Value Invoke-SyncTestGitHub
    $ok = $true
    try { & .\tools\Sync-Project.ps1 @Review *> $null } catch { $ok = $false }
    if ($ok -ne $Allow -or
        (Invoke-FixtureGit rev-parse HEAD) -ne $LocalTip -or
        (Invoke-FixtureGit -C $bare rev-parse refs/heads/main) -ne $RemoteTip) {
        throw "Unexpected sync result ($Case)."
    }
}

function Add-RemoteCommit($Parent) {
    $tip = Invoke-FixtureGit -C $bare commit-tree "$Parent^{tree}" -p $Parent -m 'Remote change'
    Invoke-FixtureGit -C $bare update-ref refs/heads/main $tip $Parent
    $tip
}

if (Test-Path -LiteralPath $sandbox) { throw 'Sync test directory already exists.' }
try {
    foreach ($entry in $savedGit) { [Environment]::SetEnvironmentVariable($entry.Name, $null) }
    $env:GIT_CONFIG_NOSYSTEM = '1'
    $env:GIT_CONFIG_GLOBAL = Join-Path $sandbox 'empty.gitconfig'
    $env:GIT_CEILING_DIRECTORIES = $sandbox
    $env:GIT_ALLOW_PROTOCOL = 'file'
    $env:LOCALAPPDATA = Join-Path $sandbox 'profile'
    $empty = [IO.Directory]::CreateDirectory((Join-Path $sandbox 'empty'))
    Invoke-FixtureGit init -q --bare -b main "--template=$($empty.FullName)" $bare
    Invoke-FixtureGit init -q -b main "--template=$($empty.FullName)" $repo
    foreach ($path in $repo, $bare) {
        Invoke-FixtureGit -C $path config user.name JramJAM
        Invoke-FixtureGit -C $path config user.email '49222146+JramJAM@users.noreply.github.com'
    }
    [void][IO.Directory]::CreateDirectory((Join-Path $repo 'tools'))
    $hooks = [IO.Directory]::CreateDirectory((Join-Path $repo '.githooks'))
    foreach ($file in '.gitignore', 'JAM Network Watchdog.bat', 'tools\Sync-Project.ps1', '.githooks\check-privacy.ps1') {
        Copy-Item -LiteralPath (Join-Path $source $file) -Destination (Join-Path $repo $file)
    }
    [IO.File]::WriteAllText((Join-Path $hooks.FullName 'pre-commit'), "#!/bin/sh`nexit 0`n")
    $check = '[ "$1" = origin ] && [ "$2" = ../origin.git ] || exit 1'
    [IO.File]::WriteAllText((Join-Path $hooks.FullName 'pre-push'), "#!/bin/sh`n$check`n")
    Push-Location -LiteralPath $repo
    try {
        Invoke-FixtureGit config core.hooksPath .githooks
        Invoke-FixtureGit config pull.ff only
        Invoke-FixtureGit config push.default simple
        Invoke-FixtureGit remote add origin ../origin.git
        Invoke-FixtureGit add -- .gitignore 'JAM Network Watchdog.bat' .githooks tools
        Invoke-FixtureGit commit -qm 'Initial fixture'
        Invoke-FixtureGit push -qu origin main
        $start = Invoke-FixtureGit rev-parse HEAD
        Assert-Sync 'up to date' $true $start $start
        $base = Add-RemoteCommit $start
        Invoke-FixtureGit -C $bare branch unrelated $base
        Invoke-FixtureGit -C $bare tag upstream-only $base
        Invoke-FixtureGit tag -a local-only -m 'Local fixture tag'
        Invoke-FixtureGit config fetch.prune true
        Invoke-FixtureGit config fetch.pruneTags true
        $draft = Join-Path $repo 'README.md'
        [IO.File]::WriteAllText($draft, 'Unsaved fixture')
        Assert-Sync 'dirty before pull' $false $start $base
        if ([IO.File]::ReadAllText($draft) -ne 'Unsaved fixture') { throw 'Local work changed.' }
        [IO.File]::Delete($draft)
        Assert-Sync 'fast-forward' $true $base $base
        if ((Invoke-FixtureGit tag --list) -cne 'local-only' -or
            (Invoke-FixtureGit rev-parse 'local-only^{}') -cne $start -or
            (Invoke-FixtureGit branch -r --list origin/unrelated)) {
            throw 'Fetch changed tags or imported an unrelated branch.'
        }

        Invoke-FixtureGit commit -qm 'First local change' --allow-empty
        $first = Invoke-FixtureGit rev-parse HEAD
        Invoke-FixtureGit commit -qm 'Second local change' --allow-empty
        $tip = Invoke-FixtureGit rev-parse HEAD
        $review = @{ ReviewedBase = $base; ReviewedHead = $tip }
        Assert-Sync 'ahead without review stays local' $true $tip $base
        $fixtureVisibility = 'public'
        Assert-Sync 'public visibility with private flag' $false $tip $base $review
        $fixturePrivate = $false
        Assert-Sync 'public repository' $true $tip $base
        $fixtureVisibility = 'internal'
        Assert-Sync 'unknown visibility' $false $tip $base $review
        $fixtureVisibility = 'private'
        Assert-Sync 'unexpected private flag' $false $tip $base $review
        $fixturePrivate = $true
        $fixtureId = 1
        Assert-Sync 'wrong repository ID' $false $tip $base $review
        $fixtureId = 1493947919
        $extraDestination = $true
        Assert-Sync 'additional push destination' $false $tip $base $review
        $extraDestination = $false
        Invoke-FixtureGit config core.hooksPath $empty.FullName
        Assert-Sync 'inactive privacy hooks' $false $tip $base $review
        Invoke-FixtureGit config core.hooksPath .githooks
        Assert-Sync 'stale review' $false $tip $base @{ ReviewedBase = $base; ReviewedHead = $first }
        Assert-Sync 'unreviewed parent' $false $tip $base @{ ReviewedBase = $first; ReviewedHead = $tip }
        [IO.File]::WriteAllText($draft, 'Unsaved fixture')
        Assert-Sync 'dirty checkout' $false $tip $base $review
        if ([IO.File]::ReadAllText($draft) -ne 'Unsaved fixture') { throw 'Local work changed.' }
        [IO.File]::Delete($draft)
        Invoke-FixtureGit config push.followTags true
        Assert-Sync 'complete reviewed range' $true $tip $tip $review
        if ((Invoke-FixtureGit -C $bare tag --list) -cne 'upstream-only' -or
            (Invoke-FixtureGit tag --list) -cne 'local-only') { throw 'Sync changed a tag.' }

        [IO.File]::WriteAllText((Join-Path $repo 'settings.json'), '{}')
        Invoke-FixtureGit add -f -- settings.json
        Invoke-FixtureGit commit -qm 'Force-add a forbidden fixture'
        Invoke-FixtureGit rm -q -- settings.json
        Invoke-FixtureGit commit -qm 'Remove forbidden fixture'
        $local = Invoke-FixtureGit rev-parse HEAD
        Assert-Sync 'private intermediate commit' $false $local $tip @{ ReviewedBase = $tip; ReviewedHead = $local }
        $remote = Add-RemoteCommit $tip
        Assert-Sync 'divergence' $false $local $remote
    } finally {
        Pop-Location
    }
} finally {
    $env:LOCALAPPDATA = $savedLocal
    foreach ($key in 'GIT_CONFIG_NOSYSTEM', 'GIT_CONFIG_GLOBAL', 'GIT_CEILING_DIRECTORIES', 'GIT_ALLOW_PROTOCOL') {
        [Environment]::SetEnvironmentVariable($key, $null)
    }
    foreach ($entry in $savedGit) { [Environment]::SetEnvironmentVariable($entry.Name, $entry.Value) }
    if (Test-Path -LiteralPath $sandbox) {
        $item = Get-Item -LiteralPath $sandbox -Force
        if ($item.FullName -ne [IO.Path]::Combine($temp, $name) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Refusing to remove an unexpected test directory.'
        }
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Sync test directory remains.' }
    }
}
Write-Output 'PASS: isolated sync, fast-forward, exact reviewed range, local work, privacy and divergence.'
