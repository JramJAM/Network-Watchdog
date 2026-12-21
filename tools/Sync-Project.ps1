# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Run from the project root before a task. Supply both reviewed commit IDs
# after testing to publish only that exact range. Never stage files here.
param([string]$ReviewedBase, [string]$ReviewedHead)
$ErrorActionPreference = 'Stop'
$publish = $PSBoundParameters.Count -gt 0
$repo = 'JramJAM/Network-Watchdog'

function Read-Git {
    $output = & git @args 2>$null
    if ($LASTEXITCODE) { throw "Git $($args[0]) failed. Check locally before retrying." }
    $output
}

function Assert-Checkout {
    $root = Split-Path -Parent $PSScriptRoot
    if ((Get-Location).Path -ne $root -or (Read-Git rev-parse --show-toplevel).Replace('/', '\') -ne $root -or
        (Read-Git symbolic-ref --short HEAD) -cne 'main' -or
        (Read-Git rev-parse --abbrev-ref '@{upstream}') -cne 'origin/main') {
        throw 'Expected the project root and main tracking origin/main.'
    }
    $allowed = @("https://github.com/$repo.git", "https://github.com/$repo", "git@github.com:$repo.git")
    $fetch = @(Read-Git remote get-url --all origin)
    $push = @(Read-Git remote get-url --push --all origin)
    if ($fetch.Count -ne 1 -or $push.Count -ne 1 -or $fetch[0] -cnotin $allowed -or $push[0] -cnotin $allowed) {
        throw 'Sync stopped. Check both origin URLs.'
    }
    if ((Read-Git config --get core.hooksPath) -cne '.githooks') { throw 'Review and enable the project hooks.' }
    foreach ($hook in 'pre-commit', 'pre-push', 'check-privacy.ps1') {
        if (!(Test-Path -LiteralPath ".githooks/$hook" -PathType Leaf)) { throw 'Missing privacy hook.' }
    }
    foreach ($state in 'MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REVERT_HEAD', 'rebase-merge', 'rebase-apply', 'sequencer', 'BISECT_START') {
        if (Test-Path -LiteralPath (Read-Git rev-parse --git-path $state)) { throw 'Git operation in progress.' }
    }
}

function Assert-Destination {
    & gh auth status --hostname github.com 2>$null | Out-Null
    if ($LASTEXITCODE) { throw 'Check GitHub authentication.' }
    $login = & gh api --hostname github.com user --jq .login 2>$null
    if ($LASTEXITCODE -or $login -cne 'JramJAM') { throw 'Check the active GitHub account.' }
    $info = & gh api --hostname github.com "repos/$repo" 2>$null | ConvertFrom-Json
    if ($LASTEXITCODE -or $info.id -ne 1493947919 -or $info.full_name -cne $repo -or
        $info.owner.type -cne 'User' -or $info.owner.login -cne 'JramJAM' -or
        $info.visibility -isnot [string] -or $info.visibility -cnotin 'public', 'private' -or
        ![object]::Equals($info.private, ($info.visibility -ceq 'private')) -or
        $info.fork -ne $false -or
        $info.archived -ne $false -or $info.default_branch -cne 'main') {
        throw 'GitHub did not confirm the project or its visibility.'
    }
}

function Assert-Clean {
    if (Read-Git status --porcelain --untracked-files=all) { throw 'Local changes preserved. Sync paused.' }
    if (Read-Git ls-files -ci --exclude-standard) { throw 'Review tracked files that match ignore rules.' }
}

function Update-LinkedBranch {
    # Do not let broad fetch refspecs, automatic tag following or prune
    # preferences import other branches or change local recovery tags.
    Read-Git fetch --quiet --no-tags --no-prune --no-recurse-submodules --refmap= origin refs/heads/main:refs/remotes/origin/main
}

function Assert-Synced([string]$Expected) {
    $remote = Read-Git ls-remote --exit-code origin refs/heads/main
    if ($remote -cne "$Expected`trefs/heads/main" -or (Read-Git rev-parse HEAD) -cne $Expected -or
        (Read-Git rev-parse origin/main) -cne $Expected) { throw 'Main changed. Fetch and review again.' }
    "Verified local main, origin/main and GitHub at $Expected."
}

if ($publish -and ($ReviewedBase -cnotmatch '^[0-9a-f]{40}$' -or $ReviewedHead -cnotmatch '^[0-9a-f]{40}$')) {
    throw 'Supply both full reviewed commit IDs.'
}
Assert-Checkout
Assert-Destination
Update-LinkedBranch
$head = Read-Git rev-parse HEAD
$base = Read-Git rev-parse origin/main
$ahead, $behind = (Read-Git rev-list --left-right --count 'HEAD...@{upstream}') -split '\s+'
if ([int]$ahead -and [int]$behind) { throw 'Diverged branches. No merge or push attempted.' }
if ($publish -and ($head -cne $ReviewedHead -or $base -cne $ReviewedBase)) {
    throw 'The reviewed range changed. Check all outgoing commits again.'
}

if ([int]$behind) {
    Assert-Clean
    Read-Git merge --quiet --ff-only --no-overwrite-ignore $base
    Assert-Checkout
    Assert-Synced $base
} elseif (![int]$ahead) {
    Assert-Synced $head
} elseif (!$publish) {
    "$ahead local commit(s) pending review. Base $base, tip $head. No push attempted."
} else {
    Assert-Clean
    $range = "$base..$head"
    if (Read-Git rev-list --merges $range) { throw 'Review merge history separately before publishing.' }
    Read-Git diff --check $range | Out-Null
    & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .githooks/check-privacy.ps1 -Range $range
    if ($LASTEXITCODE) { throw 'Outgoing privacy check failed. Commits stay local.' }
    Assert-Checkout
    Assert-Destination
    Assert-Clean
    if ((Read-Git rev-parse HEAD) -cne $head -or
        (Read-Git ls-remote --exit-code origin refs/heads/main) -cne "$base`trefs/heads/main") {
        throw 'Local or remote main changed. Review before retrying.'
    }
    # Pin the reviewed object even if another tool moves HEAD during the push.
    Read-Git push --quiet --no-follow-tags --recurse-submodules=no origin "$($head):refs/heads/main"
    Update-LinkedBranch
    Assert-Synced $head
}
