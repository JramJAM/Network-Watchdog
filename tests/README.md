# Developer checks for JAM Network Watchdog

Use a trusted development checkout on Windows 11. Run from the repository
root in a fresh Windows PowerShell 5.1 process for each test. The tests use
the built-in .NET Framework, including Windows Forms. The Git tests also
require Git for Windows. No separate build step is needed for the editor.
Windows PowerShell compiles the C# helper when loading the theme.

**Do not run the regular monitor as a test.** It can trigger live actions.
Older launchers can add a Startup copy and ignore arguments, including
`--check`. Use only the matching launcher from the reviewed checkout.

```powershell
foreach ($name in 'Smoke','Core','Monitor','WorkerLifetime','Recovery','RecoveryEditor','Startup','AppEditor','Settings','ThemeLibrary','Palette','Launch','Privacy','Sync','Package') {
    powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File ".\tests\$name.ps1"
    if ($LASTEXITCODE) { throw "$name failed." }
}
```

Each check should finish with `PASS`. Keep the desktop unlocked for the
interface checks and leave the temporary windows alone. The checks use
disposable files, loopback and simulated actions. They do not test hardware,
real network outages, system shutdown or a live update to Windows Startup.

| Check | Coverage |
| --- | --- |
| Smoke | Both launchers, PowerShell parsing, configuration, legacy app groups, dry run, simulated process matching and Windows appearance |
| Core | Defaults, host validation, grace periods, failure rules, counters, countdown expiry and recovery with simulated replies |
| Monitor | Thresholds, all three rules, interruption, recovery, countdowns, internal errors, damaged profiles, event privacy and log rotation |
| WorkerLifetime | Bounded dry-run CMD and PowerShell processes, launcher replacement and deletion across rounds, retry, simulated interruption and launch-time settings |
| Recovery | Outage thresholds, all-host recovery, repeated outages, worker state, simulated launches, failure isolation, command quoting and private log messages |
| RecoveryEditor | Checked app and command lists, editing, canceling, shared dry run, live warnings, Apply, reload and reset |
| Startup | Apply and Disable in a disposable folder and registry key, two-version upgrade, duplicate handling, rollback, legacy monitor protection and unsaved edits |
| AppEditor | Running-app picker with one test process, synthetic file choices, keyboard focus, edit, selection, Apply, reset and future app fields |
| Settings | Appearance simulations, text scaling, tab routing, saved history retention, opening cleanup, loopback and cancellation, damaged and older files, backups, unsaved edits, stale writes and canceled live actions |
| ThemeLibrary | Independent installed and personal files, catalog replacement, validation, preservation of metadata, stale writes, duplicate IDs, exports and second launch |
| Palette | Live toolbar, preview and selection, keyboard navigation, scaling, manager, exports, removal and contrast overrides |
| Launch | Actual batch entry points, one isolated loopback round without Startup, single editor, accessible Apply in a separate isolated process, reinstall, reopen and exit |
| Privacy | Staged and outgoing snapshots, identities, local values, credentials, screenshot approvals and unsafe intermediate commits in a disposable repository |
| Sync | Offline simulated GitHub metadata and two local repositories, reviewed ranges, safe fast-forwards, destination checks, divergence, tag preservation and privacy |
| Package | Temporary portable build, extraction, exact contents, comparison with the staged folder, screenshot decoding, safe defaults, moving the application and collision protection |

Extract a matching ZIP into a new, empty directory. Check that the application
folder contains exactly `JAM Network Watchdog.bat`, `settings.bat` and `app/`,
including case. The root `settings.bat` must match the checkout's
`JAM Network Watchdog Settings.bat` byte for byte and open
`app/watchdog-settings.ps1` directly. Run `Launch.ps1` with `-PortableFolder`
pointing to the extracted `JAM Network Watchdog` folder. See
[release checks](../docs/Releases.md) for the previous-version upgrade test
and reviewed-commit build.

## Linux and native Wayland

Use a fresh Linux stage or an extracted tar.gz built as described in
[the contributor guide](../CONTRIBUTING.md). With a system installation
of Linux PowerShell, run the following from the repository root. If using
the bundled runtime, put the staged `app/pwsh` directory first on PATH.

```sh
folder="$PWD/dist/linux/JAM Network Watchdog"
app="$folder/app"
export PATH="$app/pwsh:$PATH" POWERSHELL_TELEMETRY_OPTOUT=1
pwsh -NoProfile -NonInteractive -File tests/Core.ps1
pwsh -NoProfile -NonInteractive -File tests/Linux.ps1 -App "$app"
python3 -I -B tests/test_linux.py "$app" -v
GDK_BACKEND=wayland python3 -I -B tests/test_gtk.py -v
"$folder/JAM Network Watchdog" --check
GDK_BACKEND=wayland "$folder/JAM Network Watchdog" --check-ui
```

The Linux integration checks isolate the profile and XDG desktop startup,
use loopback and replace destructive operations with test doubles. Never
use `--monitor` or `--stop` as a development test. Check that the mapped
GTK display reports `GdkWaylandDisplay`. An X11 result exercises a different
backend. Neither result verifies a real login, lock or power operation.

## Refresh the manual screenshots

For the Linux picker, run the following with a new output path on an isolated X11 display.

```sh
GDK_BACKEND=x11 WATCHDOG_PICKER_CAPTURE=/tmp/linux-color-themes.png xvfb-run -a python3 -I -B tests/test_gtk.py EditorTests.test_theme_picker
```

For Windows, use an empty output directory outside the checkout. Set `$outputFolder`
to its full path and run the following command.

```powershell
powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File .\tools\Capture-Screenshots.ps1 -OutputDirectory $outputFolder
```

This captures the running editor's client area with an isolated sample
profile, a real loopback test and simulated dry-run history. Review the
images for readability, sensitive details and PNG metadata before copying
them to `docs/screenshots/`. Follow [the project instructions](../AGENTS.md)
to approve each exact path and blob. Delete the temporary captures after review.
