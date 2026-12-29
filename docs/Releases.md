# Preparing a JAM Network Watchdog release

Work at the root of the verified `JramJAM/Network-Watchdog` checkout on
`main`. Follow [the project instructions](../AGENTS.md) for GitHub Actions
eligibility. Only push a release tag on an explicit release request. Use
the tag-triggered workflow when it can build, verify and publish both
packages at no cost. Otherwise publish from Windows, building the Linux
archive in WSL 2 or a local Linux VM. Both packages must use the same
reviewed commit and pass the checks below before publication.

Local Windows packaging needs Windows 11, Windows PowerShell 5.1, the
built-in .NET Framework and Git for Windows (tested with 2.56.1). The app
uses the Windows PowerShell compiler for its Windows Forms helper at
startup. See [the Linux guide](Linux.md) for desktop prerequisites.

For local development, see [the contributor guide](../CONTRIBUTING.md).
The builder defaults to `dist/packages/` for a ZIP or `dist/windows/` with
`-StageOnly` for a runnable copy. Both modes refuse to overwrite a destination.
Use `-OutputDirectory` with an existing empty directory to keep builds separate.

## Check the candidate

Run [the application tests](../tests/README.md) and the package test below.
Use a fresh Windows PowerShell process. The test builds a disposable ZIP,
checks its contents, extracts and moves it, reads the clean defaults, checks
that a second build cannot overwrite the first and removes its workspace.
Apply runs only against a simulated Startup folder.

```powershell
powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File .\tests\Package.ps1 -Launch
```

To check compatibility with the original published version, add
`-PreviousZip <path-to-JAM-Network-Watchdog-12122026.zip>` using the
[original Windows ZIP](https://github.com/JramJAM/Network-Watchdog/releases/tag/12122026).
The test verifies the archive checksum before loading its settings writer,
saves an isolated profile, then checks the new reader and the saved files.
For later releases also test an upgrade from the latest distinct published
Windows ZIP. Check its layout and checksum before adapting the fixture.
The test also accepts the verified 20261219, 20261221 and 20261224 Windows
ZIPs, plus the 20261226 Windows ZIP. It checks saved history retention,
preserves the old collection separately, verifies the new theme library
and checks a disabled recovery command from the two latest versions.

Publish both packages together. For each requested release, review the public
manual and screenshots before choosing the reviewed commit. Explain how to
extract the entire ZIP into a new folder and point Settings shortcuts to the new
`JAM Network Watchdog\settings.bat`. Keep the old folder until the user has
verified the shared settings. Explain that Apply saves the profile and
installs or updates Startup. Disable at startup removes the launcher and
leaves a running monitor alone. Extracting a ZIP leaves Startup unchanged.
Keep the safe stopping steps for older monitors that still need their
original file. Closing a running monitor window can trigger live actions.

## Build from a reviewed commit

1. Use a clean checkout. Review the complete release history and all package
   inputs for private data, distribution rights and required notices. Inspect
   each screenshot and its metadata. A manual image must use the relative
   path `docs/screenshots/name.png` with letters, digits, hyphens or underscores.
2. Verify the reviewed commit ID against the intended GitHub branch. In
   Windows PowerShell, set `$reviewed` to that full ID and `$outputFolder`
   to an existing empty directory outside the checkout. Run these commands.

   ```powershell
   powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File .\tests\Package.ps1 -ReviewedCommit $reviewed -Launch
   powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .\tools\Build-Portable.ps1 -ReviewedCommit $reviewed -OutputDirectory $outputFolder
   ```

3. Record the SHA-256 digest. Inspect the ZIP and the extracted files, including
   hidden entries. The ZIP is named `JAM Network Watchdog-Windows-YYYYMMDD.zip` using
   the local date. Its sole directory, `JAM Network Watchdog/`, has exactly
   three entries with this case, `JAM Network Watchdog.bat`, `settings.bat`
   and `app/`. Verify that `settings.bat` matches the reviewed
   `JAM Network Watchdog Settings.bat` byte for byte and opens
   `app/watchdog-settings.ps1` directly. Check `app/` for the six PowerShell
   scripts (including `watchdog-recovery.ps1`, `watchdog-startup.ps1` and
   `watchdog-theme-library.ps1`), C# helper, `LICENSE`, `README.md` and
   referenced screenshots. Exclude all theme catalogs and user profile files.
   The `-TestWorkingTree` build option is for local tests only.
4. Extract that exact ZIP outside the checkout. Test clean startup and a
   side-by-side upgrade using disposable profiles. Check settings, recovery,
   event history, screenshots and both launchers before and after moving the
   extracted directory. Use the monitor's `--check` mode only after verifying
   that the candidate supports it. Older monitors can start real monitoring
   even with an unrecognized argument. Never run a live monitor during tests.
   Keep personal settings and any Startup copies untouched.
5. Export the reviewed tree with Git and unpack it in a fresh Linux directory
   on the eligible runner or in the local fallback environment.
   From that export, use `python3 -I -B tools/build_linux.py --runtime "$runtime" --output "$stage" --archive "$archive"`.
   Supply the official x64 PowerShell archive pinned in the builder, a new
   staging path and a new `JAM Network Watchdog-Linux-YYYYMMDD.tar.gz` path.
   Verify the digest and compare a fresh extraction against the stage.
   Check the executable launcher beside lowercase `app/`, executable
   `app/pwsh/pwsh`, runtime notices, manual, images and license. Run the
   Linux checks on the extracted app under native Wayland and X11.
   Use a disposable profile to verify an upgrade from the last Linux
   archive, including both old log files as described in the manual.

## GitHub Actions

CI runs on main pushes, pull requests to main and a weekly schedule. For a
development build, choose **Actions → CI → Run workflow**. The logs show
package hashes. Packages stay on the temporary runners. Use the local build
steps above for a development copy. Dependabot reviews action pins weekly.
Review scheduled warnings for new PowerShell or actionlint releases and
update the download URL and verified checksum together.

Only this public repository can start jobs. Each job requires the repository
ID, name, public visibility and explicit false private flag. Missing metadata
skips execution. Use standard hosted runners only, without Actions artifacts
or caches. If visibility changes, cancel pending runs before the change and
avoid rerunning old events with stale payloads.

For an explicitly authorized new release, wait for green CI on the reviewed
main tip and complete the manual checks above before pushing the owner's
new eight-digit date tag. The Release workflow tests Windows, stages its ZIP
in a draft, then tests Linux and verifies both downloads before publication.
It verifies the published downloads again. A failed job may leave a draft
or a published release needing inspection. Never retry blindly. Existing
dates, same-day replacements and recovery use the procedure below.
The automated upgrade fixtures are pinned to the verified Windows 20261224
and Linux 20261226 packages. Review and refresh these fixtures when the
profile format changes and check the most recent upgrade separately.

## Publication and recovery

Publication needs an explicit release request. Use the same local
`YYYYMMDD` for title and tag. Check both tag references, their target and
the GitHub release before making any change. Preserve legacy and backup tags.
Stop on ambiguous or orphan tags unless verified recovery records establish
the exact interrupted attempt.

For a verified same-day update, keep the release URL and tag name. First
retain the old tag objects, targets, release metadata, notes and asset details
with a private, checksum-verified copy of the old download. Recheck all of
them immediately before replacement. Use an update conditional on the exact
old tag, respect protections, replace only the superseded distribution and
preserve unrelated assets. Stop on failure or a concurrent change. Restore
only this attempt's changes when safe and authorized, verify the result and
retain recovery materials until resolved.

Compare the candidate to the previous distinct published release for the
notes, including earlier changes that day. Include verified upgrade steps,
the exact downloadable filename, prerequisites, extraction instructions and
the paths to `app/README.md` and `app/LICENSE`. Link to the source tree at the exact
release tag and verify that both GitHub source archives include the license.
Check the public URL, title, tag target, notes,
asset names and downloaded digests against both tested packages. Confirm that unrelated
assets are intact. Clean up temporary downloads and staging areas and verify
cleanup after successful publication or recovery.
