# Preparing a JAM Network Watchdog release

Work at the root of the verified `JramJAM/Network-Watchdog` checkout on
`main`. Follow [the project instructions](../AGENTS.md). Packaging is local
and needs Windows 11, Windows PowerShell 5.1, the built-in .NET Framework
and Git for Windows (tested with 2.56.1). The app uses the Windows PowerShell
compiler for its Windows Forms helper at startup. There is no separate
compilation step or third-party runtime to bundle.

For local development, see [the contributor guide](../CONTRIBUTING.md).
The builder defaults to `dist/packages/` for a ZIP or `dist/windows/` with
`-StageOnly` for a runnable copy. Both modes refuse to overwrite a destination.
Use `-OutputDirectory` with an existing empty directory to keep builds separate.

## Check the candidate

Run [the application tests](../tests/README.md) and the package test below.
Use a fresh Windows PowerShell process. The test builds a disposable ZIP,
checks its contents, extracts and moves it, reads the clean defaults, checks
that a second build cannot overwrite the first and removes its workspace.
It never installs a Startup copy.

```powershell
powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File .\tests\Package.ps1 -Launch
```

To check compatibility with the original published version, add
`-PreviousZip <path-to-JAM-Network-Watchdog-12122026.zip>` using the
[original Windows ZIP](https://github.com/JramJAM/Network-Watchdog/releases/tag/12122026).
The test verifies the archive checksum before loading its settings writer,
saves an isolated profile, then checks the new reader and the saved files.
For later releases also test an upgrade from the latest distinct published
ZIP. Check the actual layout and checksum before adapting the fixture.

For each requested release, review the public manual and screenshots
before choosing the reviewed commit. Explain how to extract the entire ZIP
into a new folder and point existing Settings shortcuts to the new
`JAM Network Watchdog\settings.bat`. Keep the old folder until the user has
verified the shared settings. Retain the safe stopping steps for older
Startup copies. Closing a running monitor window can trigger live actions,
and extracting a new version leaves existing Startup copies in place.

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
   hidden entries. The ZIP is named `JAM Network Watchdog-YYYYMMDD.zip` using
   the local date. Its sole directory, `JAM Network Watchdog/`, has exactly
   three entries with this case, `JAM Network Watchdog.bat`, `settings.bat`
   and `app/`. Verify that `settings.bat` matches the reviewed
   `JAM Network Watchdog Settings.bat` byte for byte and opens
   `app/watchdog-settings.ps1` directly. Check `app/` for the four PowerShell
   scripts (including `watchdog-theme-library.ps1`), C# helper, `LICENSE`, `README.md` and
   referenced screenshots. Exclude all theme catalogs and user profile files.
   The `-TestWorkingTree` build option is for local tests only.
4. Extract that exact ZIP outside the checkout. Test clean startup and a
   side-by-side upgrade using disposable profiles. Check settings, recovery,
   event history, screenshots and both launchers before and after moving the
   extracted directory. Use the monitor's `--check` mode only after verifying
   that the candidate supports it. Older monitors can start real monitoring
   even with an unrecognized argument. Never run a live monitor during tests.
   Keep personal settings and any Startup copies untouched.

## Build both downloads

The Windows builder produces an intermediate ZIP. Include `-Windows-`
before the date for publication. The upgrade test also accepts the verified
20261219 ZIP and checks importing its former collection and keeping retention.

On Linux, stage the same reviewed commit with `tools/build_linux.py` in
an empty directory. Include only the executable and `app/` at the root of
`JAM Network Watchdog/`. The offline manual, license and all referenced
screenshots belong inside `app/`. From the staging parent create the
archive with `tar --owner=0 --group=0 --numeric-owner -czf "JAM Network Watchdog-Linux-YYYYMMDD.tar.gz" "JAM Network Watchdog"`.
Verify executable permissions, the exact file list and SHA-256, then
extract in a fresh location and run the isolated [Linux checks](Linux.md).
Publish both assets together and verify the filenames GitHub stores.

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
asset name and uploaded digest against the tested ZIP. Confirm that unrelated
assets are intact. Clean up temporary downloads and staging areas and verify
cleanup after successful publication or recovery.
