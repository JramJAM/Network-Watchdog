# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Inspect Git objects, never execute staged code or print private matches.
param([string]$Range)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

function Read-Git {
    $output = & git --no-replace-objects @args 2>$null
    if ($LASTEXITCODE) { throw 'Git read failed.' }
    return $output
}

function Get-LocalValues {
    $directory = Join-Path $env:LOCALAPPDATA 'NetworkWatchdog'
    $path = Join-Path $directory 'settings.json'
    if ([IO.File]::Exists($path)) {
        $settings = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
        if ($settings -isnot [pscustomobject] -or $settings.TARGETS -isnot [string]) {
            throw 'Invalid local settings.'
        }
        ($settings.TARGETS + ' ' + $settings.REQUIRED_HOSTS) -split '\s+'
        foreach ($app in $settings.CLOSE_APPS) {
            if ($app -is [string]) { $app }
            elseif ($app.Image -is [string]) { $app.Image }
            else { throw 'Invalid local app.' }
        }
    }
    $path = Join-Path $directory 'default-targets.txt'
    if ([IO.File]::Exists($path)) { [IO.File]::ReadAllText($path) -split '\s+' }
    $path = Join-Path $directory 'legacy-apps.json'
    if ([IO.File]::Exists($path)) {
        $groups = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
        if ($groups -isnot [pscustomobject]) { throw 'Invalid local groups.' }
        foreach ($group in $groups.PSObject.Properties) {
            $group.Name
            $group.Value
        }
    }
}

function Block([string]$reason) {
    [Console]::Error.WriteLine("JAM Network Watchdog privacy check blocked Git. $reason")
    exit 1
}

function Check-Text([string]$text) {
    if ($text.IndexOf([char]0) -ge 0 -or $text.IndexOf([char]0xfffd) -ge 0) {
        Block 'Cannot check binary or unreadable text.'
    }
    if ($privatePattern -and $text -match $privatePattern) {
        Block 'Found a local host or app value. Review the snapshot and commit message privately.'
    }
    if ($text -match '"(TARGETS|REQUIRED_HOSTS|CLOSE_APPS)"\s*:') {
        Block 'Found a copy of JAM Network Watchdog settings.'
    }
    if ($text -match '\b(?:10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])|192\.168|169\.254)\.\d{1,3}\.\d{1,3}\b' -or
        $text -match '\b(?:f[cd][a-f0-9]{2}|fe[89ab][a-f0-9]):[a-f0-9:]*:' -or
        $text -match '[a-z]:[\\/]+Users[\\/]+') {
        Block 'Found a private network address or Windows user path.'
    }
    if ($text -match 'gh[pousr]_[a-z0-9]{20,}|github_pat_[a-z0-9_]{20,}|AKIA[A-Z0-9]{16}|-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----' -or
        $text -match 'https?://[^\s/@]+@') {
        Block 'Found a possible credential.'
    }
}

try {
    $patterns = @(Get-LocalValues | ForEach-Object {
        $_
        if ($_ -match '\.exe$') { $_ -replace '\.exe$', '' }
    } | Where-Object { $_ -and $_ -notin '127.0.0.1', 'localhost', '::1' } |
        Sort-Object -Unique | ForEach-Object { [regex]::Escape($_) })
    if ($patterns.Count) { $privatePattern = $patterns -join '|' }
    $identity = 'JramJAM <49222146+JramJAM@users.noreply.github.com>'

    if ($Range) {
        if ($Range -notmatch '^([a-f0-9]{40}\.\.)?[a-f0-9]{40}$') { throw 'Invalid revision range.' }
        $revisions = Read-Git rev-list $Range
    } else {
        foreach ($person in 'GIT_AUTHOR_IDENT', 'GIT_COMMITTER_IDENT') {
            if (!(Read-Git var $person).StartsWith("$identity ", [StringComparison]::Ordinal)) {
                Block 'Use the project GitHub login and noreply address.'
            }
        }
        $revisions = Read-Git write-tree
    }
    # Only the two reviewed historical files may use the old launcher name.
    # Both still pass through the same content and safe-default checks below.
    $historicalLaunchers = @(
        'ec128bffdfdd0beb1a28be5a9d4ace3b3a55a32c'
        '410e317a89baa2a77e28ee64f255a1c59d3fbbfa'
    )
    # Pin each visually reviewed, metadata-checked screenshot to its exact
    # Git path and blob. Keep prior pairs so older snapshots remain checkable.
    $reviewedScreenshots = @(
        # Reviewed PNGs
        'docs/screenshots/windows-color-themes.png e08b73a0dcaae7c7d31cfc0800f4690bb75d4832'
        'docs/screenshots/linux-color-themes.png 0285f63e5b364751e5b406597f66645374adac84'
        'docs/screenshots/linux-color-themes.png 26521db8367985303e6a3f39aea99ed38b7107ba'
        'docs/screenshots/windows-color-themes.png 6b4b4fc9cb23018337916275c8fba2a517e74ec2'
        'docs/screenshots/linux-monitoring.png 7f6700f18a3db2cad5bf9bb124e995c4ba4a492e'
        'docs/screenshots/windows-color-themes.png da26f9fef272fc2ac4668aed8133cfc0dd37e85d'
        'docs/screenshots/windows-event-history.png c912d2d70204a401f00e6019bf8ea4254bad2e6c'
        'docs/screenshots/windows-failure-response.png 6a525db78c9485fd40c1e79802eef918ef5927b6'
        'docs/screenshots/windows-monitoring.png 7424973ce2d3f0fc1c2387965c5674b1c4d1e291'
        'docs/screenshots/windows-recovery-response.png 1ef4c97da6d2dee341b6139b524742f05ceba2ed'
        'docs/screenshots/windows-color-themes.png 852299486869e90d8655310f5c6b7a2cdb8faafb'
        'docs/screenshots/windows-event-history.png 4dc20d180469a4c81fe4a72212309114cc5168a5'
        'docs/screenshots/windows-failure-response.png 3e4b7d93bb48d04afe4d83fe39c217676bd9a951'
        'docs/screenshots/windows-monitoring.png 494b2bc8d9b217d929ff3c829a959c4c809d2d30'
        'docs/screenshots/windows-recovery-response.png 9ba9789800a18f9ad1d7cfadfbcab12373865271'
        'docs/screenshots/linux-monitoring.png 53c6748b329c3bfa2fbedbc2ff25481a151b8dcb'
        'docs/screenshots/theme-gallery.png bee650cfa937551ba8546284cbfaac2a9d3e58d8'
        'docs/screenshots/watchdog-monitoring.png eea74f86f07e0f76ab843d27278383e628214c4c'
        'docs/screenshots/watchdog-failure-response.png b337616c56bef6e7f8adcdb82b33d090c96c0936'
        'docs/screenshots/watchdog-event-history.png e4d4ead96651311c6f6431ea39a7a7bc764c7582'
        'docs/screenshots/watchdog-themes.png 01c1c1130cfd697f75811e9f86f86fb32ed385ef'
        'docs/screenshots/settings-event-history.png 092308482a6859122f2cacb02ac9e78d3786c30c'
        'docs/screenshots/settings-failure-response.png 84cbdee856077315b639caca369cb4d1589669be'
        'docs/screenshots/settings-monitoring.png 08b507b2812263be1313294b5bc20750d2dcf2cb'
        'docs/screenshots/event-history.png 5fd347350ad9e99a8b3ff9feb6d422ac7a1418f2'
        'docs/screenshots/failure-response.png c77e1ad965f1597d61cd0f769ed586f2dfb7e0cf'
        'docs/screenshots/monitoring.png c4ee102b9c0ab34a63cdc0b646f2a17b537c9ac9'
    )
    $checked = @{}
    foreach ($revision in $revisions) {
        if ($Range) {
            $commit = (Read-Git cat-file commit $revision) -join "`n"
            Check-Text $commit
            $headers = ($commit -split "`n`n", 2)[0]
            foreach ($role in 'author', 'committer') {
                if ($headers -cnotmatch ('(?m)^' + $role + ' ' + [regex]::Escape($identity) + ' \d+ [+-]\d{4}$')) {
                    Block 'Outgoing commits must use the project GitHub login and noreply address.'
                }
            }
        }
        $launcher = $null
        foreach ($entry in (Read-Git -c core.quotepath=false ls-tree -r $revision)) {
            if ($entry -notmatch '^100(?:644|755) blob ([a-f0-9]+)\t(.+)$') { throw 'Unexpected tree entry.' }
            $id = $Matches[1]
            $path = $Matches[2]
            if ($path.StartsWith('"') -or $path -match '(^|/)(\.env(?:\.|$)|(?:credentials|secrets)(?:\.|$)|id_(?:rsa|ed25519)|[^/]+\.(?:key|pem|p12|pfx|p8|ppk|local|zip|7z|rar|tar|gz|exe|dll|bak|tmp|mdmp|dmp)(?:\.|$))') {
                Block 'Remove credentials, local files, archives or unsupported paths from Git.'
            }
            if ($path -match '(^|/)((NetworkWatchdog|monitor-session-)[^/]*/|((settings|legacy-apps)\.json|default-targets\.txt|appearance\.txt|state\.xml|response\.pending|(worker|session)\.pid|watchdog-(cmd-runtime|runtime|supervisor)\.ps1|[^/]+\.log)(\.|$))') {
                Block 'Remove local settings, runtime files or logs from Git.'
            }
            Check-Text $path
            if ($path -match '\.png$') {
                if ($path -cnotmatch '^docs/screenshots/[^/]+\.png$' -or "$path $id" -cnotin $reviewedScreenshots) {
                    Block 'Review the screenshot and its metadata before approving the exact path and Git blob.'
                }
                continue
            }
            if ($path -ieq 'watchdog.bat') {
                if (!$Range -or $path -cne 'watchdog.bat' -or $id -notin $historicalLaunchers) {
                    Block 'Only reviewed historical commits may use the old launcher name.'
                }
                if ($launcher) { Block 'Multiple launchers.' }
                $launcher = $id
            } elseif ($path -ceq 'JAM Network Watchdog.bat') {
                if ($launcher) { Block 'Multiple launchers.' }
                $launcher = $id
            }
            if (!$checked.ContainsKey($id)) {
                $text = (Read-Git cat-file blob $id) -join "`n"
                Check-Text $text
                $checked[$id] = $text
            }
        }
        if (!$launcher) { Block 'Missing launcher.' }
        $config = [regex]::Match($checked[$launcher], '(?ms)^# BEGIN WATCHDOG CONFIGURATION$(.*?)^# END WATCHDOG CONFIGURATION$').Groups[1].Value
        if ($config -match '[^''"\s]\.exe[''"]' -or $config -match '\$watchdogDefaults\.(TARGETS|REQUIRED_HOSTS|CLOSE_APPS|DRY_RUN)\s*=') {
            Block 'The shared configuration cannot embed app names or override safe defaults.'
        }
        $defaults = [regex]::Match($config, '(?ms)^\$watchdogDefaults = \[ordered\]@\{(.*?)^\}').Groups[1].Value
        foreach ($line in "TARGETS = '127.0.0.1'", "REQUIRED_HOSTS = ''", 'CLOSE_APPS = @()', 'DRY_RUN = $true') {
            if ($defaults -cnotmatch ('(?m)^\s*' + [regex]::Escape($line) + '\s*$')) {
                Block 'The launcher must default to loopback, no required hosts, no apps and dry run.'
            }
        }
    }
} catch {
    Block 'Could not verify local settings or Git objects. Check the profile files and repository.'
}
