# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Exercise the Git checks in an isolated repository, without running either launcher.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$guard = Join-Path $root '.githooks\check-privacy.ps1'
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name = 'JAM-Network-Watchdog-privacy-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $name
$repo = Join-Path $sandbox 'repo'
$local = Join-Path $sandbox 'profile'
$savedLocal = $env:LOCALAPPDATA
$savedGit = @(Get-ChildItem Env:GIT_*)
$token = [guid]::NewGuid().ToString('N')
$target = "node-$token.test"
$image = "fixture-$token.exe"
$groupName = "Group$token"
$lan = 192, 168, 42, 99 -join '.'

function Invoke-FixtureGit {
    $output = & git -C $repo @args
    if ($LASTEXITCODE -ne 0) { throw "Fixture Git command failed ($($args[0]))." }
    $output
}

function Assert-PrivacyCheck([string]$Case, [bool]$Allow, [string]$Range) {
    $extra = @()
    if ($Range) { $extra = @('-Range', $Range) }
    # Capture both streams even when the guard reports a rejection on stderr.
    $ErrorActionPreference = 'Continue'
    $output = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $guard @extra 2>&1
    $code = $LASTEXITCODE
    $message = $output -join "`n"
    if ($message.Contains($token) -or $message.Contains($lan)) { throw "Guard revealed a private value ($Case)." }
    if (($code -eq 0) -ne $Allow) { throw "Unexpected guard result ($Case, exit $code)." }
}

function Assert-BlockedDocumentation([string]$Case, [string]$Text) {
    [IO.File]::WriteAllText($docs, $Text)
    Invoke-FixtureGit add -- README.md
    Assert-PrivacyCheck $Case $false
}

if (Test-Path -LiteralPath $sandbox) { throw 'Privacy test directory already exists.' }
try {
    foreach ($entry in $savedGit) { [Environment]::SetEnvironmentVariable($entry.Name, $null) }
    $env:GIT_CONFIG_NOSYSTEM = '1'
    $env:GIT_CONFIG_GLOBAL = Join-Path $sandbox 'empty.gitconfig'
    $env:GIT_CEILING_DIRECTORIES = $sandbox
    $env:LOCALAPPDATA = $local
    $profileDir = [IO.Directory]::CreateDirectory((Join-Path $local 'NetworkWatchdog'))
    $settings = @{
        TARGETS = "127.0.0.1 $target"
        REQUIRED_HOSTS = $target
        CLOSE_APPS = @(@{ Image = $image; Enabled = $true })
    } | ConvertTo-Json -Depth 4
    $settingsFile = Join-Path $profileDir.FullName 'settings.json'
    [IO.File]::WriteAllText($settingsFile, $settings)
    $groupImage = "older-$token.exe"
    $groups = @{ $groupName = @($groupImage) } | ConvertTo-Json
    [IO.File]::WriteAllText((Join-Path $profileDir.FullName 'legacy-apps.json'), $groups)

    $empty = [IO.Directory]::CreateDirectory((Join-Path $sandbox 'empty'))
    [void][IO.Directory]::CreateDirectory((Join-Path $repo 'tests'))
    Invoke-FixtureGit init -q "--template=$($empty.FullName)"
    Invoke-FixtureGit config --local core.hooksPath $empty.FullName
    Invoke-FixtureGit config --local user.name 'JramJAM'
    Invoke-FixtureGit config --local user.email '49222146+JramJAM@users.noreply.github.com'
    $batch = Join-Path $repo 'JAM Network Watchdog.bat'
    $docs = Join-Path $repo 'README.md'
    $test = Join-Path $repo 'tests\Fixture.ps1'
    Copy-Item -LiteralPath (Join-Path $root '.gitignore') -Destination $repo
    Copy-Item -LiteralPath (Join-Path $root 'JAM Network Watchdog.bat') -Destination $batch
    $clean = [IO.File]::ReadAllText($batch)
    Push-Location -LiteralPath $repo
    try {
        Invoke-FixtureGit add -- .gitignore 'JAM Network Watchdog.bat'
        Assert-PrivacyCheck 'clean index' $true
        Invoke-FixtureGit commit -qm 'Clean fixture'
        $start = Invoke-FixtureGit rev-parse HEAD
        [IO.File]::WriteAllText($docs, 'Fixture documentation')
        Invoke-FixtureGit add -- README.md
        Invoke-FixtureGit commit -qm 'Add clean documentation'
        $base = Invoke-FixtureGit rev-parse HEAD
        Assert-PrivacyCheck 'clean range' $true "$start..$base"

        Invoke-FixtureGit commit --allow-empty "--author=JramJAM <author-$token@example.invalid>" -qm 'Clean message'
        $badAuthor = Invoke-FixtureGit rev-parse HEAD
        Assert-PrivacyCheck 'private author email with clean message' $false "$base..$badAuthor"
        $base = $badAuthor

        Copy-Item -LiteralPath $batch -Destination (Join-Path $repo 'watchdog.bat')
        Invoke-FixtureGit add -- watchdog.bat
        Assert-PrivacyCheck 'extra legacy launcher in index' $false
        Invoke-FixtureGit rm -q --cached -- 'JAM Network Watchdog.bat'
        Assert-PrivacyCheck 'legacy name in index' $false
        Invoke-FixtureGit commit -qm 'Simulate an unreviewed launcher using the old name'
        $legacy = Invoke-FixtureGit rev-parse HEAD
        Assert-PrivacyCheck 'unreviewed legacy launcher in history' $false "$base..$legacy"
        Invoke-FixtureGit rm -q -- watchdog.bat
        Invoke-FixtureGit add -- 'JAM Network Watchdog.bat'
        Invoke-FixtureGit commit -qm 'Restore current launcher name'
        $base = Invoke-FixtureGit rev-parse HEAD

        [IO.File]::WriteAllText($docs, $target)
        Invoke-FixtureGit add -- README.md
        [IO.File]::WriteAllText($docs, 'Fixture documentation')
        Assert-PrivacyCheck 'host only in index' $false
        Invoke-FixtureGit commit -qm 'Simulate accidental disclosure'
        Invoke-FixtureGit add -- README.md
        Invoke-FixtureGit commit -qm 'Remove fixture host'
        $end = Invoke-FixtureGit rev-parse HEAD
        Assert-PrivacyCheck 'removed host in intermediate commit' $false "$base..$end"
        Invoke-FixtureGit commit --allow-empty -qm "Test message with $target"
        $messageCommit = Invoke-FixtureGit rev-parse HEAD
        Assert-PrivacyCheck 'host in message' $false "$end..$messageCommit"

        Assert-BlockedDocumentation 'host inside a longer name' "prefix_$target"
        Assert-BlockedDocumentation 'saved process without extension' ([IO.Path]::GetFileNameWithoutExtension($image))
        Assert-BlockedDocumentation 'older group identifier' $groupName
        Assert-BlockedDocumentation 'synthetic credential' ('gh' + 'p_' + $token + 'abcd')
        Assert-BlockedDocumentation 'credential in URL' ('https://' + $token + '@example.invalid')
        Assert-BlockedDocumentation 'private network address' $lan
        Assert-BlockedDocumentation 'private IPv6 address' ('fd' + '00::1')
        Assert-BlockedDocumentation 'escaped user profile' ('C:' + '\\Users\\' + $token)
        [IO.File]::WriteAllBytes($docs, [byte[]](65, 0, 66))
        Invoke-FixtureGit add -- README.md
        Assert-PrivacyCheck 'binary data in text file' $false
        [IO.File]::WriteAllText($docs, 'Fixture documentation')
        Invoke-FixtureGit add -- README.md
        Assert-PrivacyCheck 'restored documentation' $true

        # Simulate approval only in a disposable copy of the guard. Reusing
        # either the image bytes or the destination alone must be insufficient.
        $screens = [IO.Directory]::CreateDirectory((Join-Path $repo 'docs\screenshots'))
        $relative = 'docs/screenshots/test.png'
        $imagePath = Join-Path $repo $relative
        Add-Type -AssemblyName System.Drawing
        $bitmap = [Drawing.Bitmap]::new(1,1)
        try { $bitmap.Save($imagePath, [Drawing.Imaging.ImageFormat]::Png) }
        finally { $bitmap.Dispose() }
        Invoke-FixtureGit add -- $relative
        Assert-PrivacyCheck 'unreviewed image' $false
        $blob = Invoke-FixtureGit rev-parse ":$relative"
        $originalGuard = $guard
        $guard = Join-Path $sandbox 'fixture-guard.ps1'
        $fixture = [IO.File]::ReadAllText($originalGuard).Replace('# Reviewed PNGs', "'$relative $blob'")
        [IO.File]::WriteAllText($guard, $fixture)
        Assert-PrivacyCheck 'reviewed path and blob' $true
        Copy-Item -LiteralPath $imagePath -Destination (Join-Path $screens.FullName 'other.png')
        Invoke-FixtureGit add -- docs/screenshots/other.png
        Assert-PrivacyCheck 'reviewed image in wrong location' $false
        Invoke-FixtureGit rm -q --cached -- docs/screenshots/other.png
        [IO.File]::AppendAllText($imagePath, $token)
        Invoke-FixtureGit add -- $relative
        Assert-PrivacyCheck 'changed image at approved path' $false
        Invoke-FixtureGit rm -q --cached -- $relative
        $guard = $originalGuard

        foreach ($path in 'NetworkWatchdogSaved/data.json', 'monitor-session-sample/status.txt',
            'appearance.txt.old', 'settings.json.recovery-example.bak', 'session.pid', 'worker.pid.tmp',
            'state.xml.previous', 'watchdog-cmd-runtime.ps1', 'session.log.1', 'fixture.zip', 'crash.dmp') {
            if ((Invoke-FixtureGit check-ignore -- $path) -cne $path) { throw 'Missing ignore rule.' }
        }
        $session = [IO.Directory]::CreateDirectory((Join-Path $repo 'monitor-session-sample'))
        [IO.File]::WriteAllText((Join-Path $session.FullName 'status.txt'), 'sample')
        Invoke-FixtureGit add -f -- monitor-session-sample/status.txt
        Assert-PrivacyCheck 'force-added session folder' $false
        Invoke-FixtureGit rm -q --cached -- monitor-session-sample/status.txt

        [IO.File]::WriteAllText($test, "# $image")
        Invoke-FixtureGit add -- tests/Fixture.ps1
        Assert-PrivacyCheck 'process in test' $false
        [IO.File]::WriteAllText($test, "# $groupImage")
        Invoke-FixtureGit add -- tests/Fixture.ps1
        Assert-PrivacyCheck 'older local process in test' $false
        Invoke-FixtureGit rm -q --cached -- tests/Fixture.ps1
        [IO.File]::WriteAllText((Join-Path $repo 'settings.json'), '{}')
        Invoke-FixtureGit add -f -- settings.json
        Assert-PrivacyCheck 'force-added settings' $false
        Invoke-FixtureGit rm -q --cached -- settings.json
        [IO.File]::WriteAllText((Join-Path $repo '.env'), 'EXAMPLE=one')
        Invoke-FixtureGit add -f -- .env
        Assert-PrivacyCheck 'force-added environment file' $false
        Invoke-FixtureGit rm -q --cached -- .env
        Assert-PrivacyCheck 'clean index after removals' $true

        [IO.File]::WriteAllText($settingsFile, ('{"broken":"' + $token + '" ]'))
        Assert-PrivacyCheck 'malformed local settings' $false
        [IO.File]::WriteAllText($settingsFile, $settings)
        Assert-PrivacyCheck 'valid local settings restored' $true

        $unsafe = $clean.Replace('CLOSE_APPS = @()', 'CLOSE_APPS = @($selected)')
        if ($unsafe -eq $clean) { throw 'Cannot find the empty app list fixture.' }
        [IO.File]::WriteAllText($batch, $unsafe)
        Invoke-FixtureGit add -- 'JAM Network Watchdog.bat'
        Assert-PrivacyCheck 'nonempty defaults unrelated to local settings' $false
    } finally {
        Pop-Location
    }
} finally {
    $env:LOCALAPPDATA = $savedLocal
    foreach ($key in 'GIT_CONFIG_NOSYSTEM', 'GIT_CONFIG_GLOBAL', 'GIT_CEILING_DIRECTORIES') {
        [Environment]::SetEnvironmentVariable($key, $null)
    }
    foreach ($entry in $savedGit) { [Environment]::SetEnvironmentVariable($entry.Name, $entry.Value) }
    if (Test-Path -LiteralPath $sandbox) {
        $item = Get-Item -LiteralPath $sandbox -Force
        if ($item.FullName -ne [IO.Path]::Combine($temp, $name) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Refusing to remove an unexpected test directory.'
        }
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw "Privacy test directory remains at $sandbox" }
    }
}
Write-Output 'PASS: clean snapshots, identities, hosts, apps, settings, credentials, screenshot approvals, runtime files, defaults, intermediate commits and redaction.'
