#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
set -euo pipefail
tmp=$(mktemp -d)
export PATH="/usr/bin:$PATH"
curl -fsSL --retry 3 https://github.com/rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_linux_amd64.tar.gz -o "$tmp/lint"
echo "8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8  $tmp/lint" | sha256sum -c -
tar xzf "$tmp/lint" -C "$tmp" actionlint
"$tmp/actionlint"
python3 -I -B tests/test_linux_privacy.py -v
python3 -I -B tests/test_release.py -v
if [[ "$GITHUB_EVENT_NAME" == schedule ]]; then
    for pin in PowerShell/PowerShell:v7.7.1 rhysd/actionlint:v1.7.12; do
        repo=${pin%:*}
        latest=$(curl -fsSL --retry 3 "https://api.github.com/repos/$repo/releases/latest" | jq -er .tag_name)
        if [[ "$latest" != "${pin#*:}" ]]; then
            echo "::warning::Review the pinned $repo download and checksum for $latest"
        fi
    done
fi
# Scan the snapshot independently of PR and merge commit author identities.
GIT_AUTHOR_NAME=JramJAM GIT_COMMITTER_NAME=JramJAM \
GIT_AUTHOR_EMAIL=49222146+JramJAM@users.noreply.github.com \
GIT_COMMITTER_EMAIL=49222146+JramJAM@users.noreply.github.com \
  python3 -I -B tools/linux_privacy.py --staged
python3 -I -m compileall -q src tests tools
git diff --exit-code
mkdir "$tmp/source"
git archive HEAD | tar -xf - -C "$tmp/source"
curl -fsSL --retry 3 https://github.com/PowerShell/PowerShell/releases/download/v7.7.1/powershell-7.7.1-linux-x64.tar.gz -o "$tmp/runtime"
archive="$RUNNER_TEMP/linux.tar.gz"
python3 -I -B "$tmp/source/tools/build_linux.py" --runtime "$tmp/runtime" --output "$tmp/stage" --archive "$archive"
sha256sum "$archive"
mkdir "$tmp/extracted"
tar xzf "$archive" -C "$tmp/extracted"
diff -qr --no-dereference "$tmp/stage" "$tmp/extracted"
folder="$tmp/extracted/JAM Network Watchdog"
app="$folder/app"
launcher="$folder/JAM Network Watchdog"
test -x "$launcher" && test -x "$app/pwsh/pwsh" || exit 1
test -s "$app/pwsh/ThirdPartyNotices.txt"
export PATH="$app/pwsh:$PATH"
pwsh -NoProfile -NonInteractive -File tests/Core.ps1
pwsh -NoProfile -NonInteractive -File tests/Linux.ps1 -App "$app"
curl -fsSL --retry 3 https://github.com/JramJAM/Network-Watchdog/releases/download/20261226/JAM.Network.Watchdog-Linux-20261226.tar.gz -o "$tmp/prior"
echo "1c7f9392dbf5118be3497f2ccccc1e4fac9a3d9c922ff6e84eaf80eed40aeb24  $tmp/prior" | sha256sum -c -
mkdir "$tmp/prior-app"
tar xzf "$tmp/prior" -C "$tmp/prior-app"
WATCHDOG_PRIOR_APP="$tmp/prior-app/JAM Network Watchdog/app" python3 -I -B tests/test_linux.py "$app" -v
"$launcher" --check
export XDG_RUNTIME_DIR="$tmp/desktop" GSETTINGS_BACKEND=memory
mkdir -m 700 "$XDG_RUNTIME_DIR"
GDK_BACKEND=x11 xvfb-run -a python3 -I -B tests/test_gtk.py -v
GDK_BACKEND=x11 xvfb-run -a "$launcher" --check-ui
export WAYLAND_DISPLAY=watchdog GDK_BACKEND=wayland
weston --backend=headless-backend.so --socket=watchdog --idle-time=0 --no-config &
pid=$!
trap 'kill "$pid" || true' EXIT
for i in {1..100}; do
    if [[ -S "$XDG_RUNTIME_DIR/watchdog" ]]; then break; fi
    sleep .1
done
python3 -I -B tests/test_gtk.py -v
"$launcher" --check-ui
