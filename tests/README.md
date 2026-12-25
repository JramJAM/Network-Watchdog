# Developer checks for JAM Network Watchdog

Use a trusted development checkout on Windows 11. Run from the repository
root in a fresh Windows PowerShell 5.1 process for each test. The tests use
the built-in .NET Framework, including Windows Forms. The Git tests also
require Git for Windows. No separate build step is needed for the editor.
Windows PowerShell compiles the C# helper when loading the theme.

**Do not run the regular monitor as a test.** It can add a Startup copy
and trigger live actions. Older launchers can ignore arguments, including
`--check`. Use only the matching launcher from the reviewed checkout.

```powershell
foreach ($name in 'Smoke','Core','Monitor','Recovery','RecoveryEditor','Startup','AppEditor','Settings','Palette','Launch','Privacy','Sync','Package') {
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
| Monitor | Simulated Startup in a private test folder, thresholds, all three rules, interruption, recovery, countdowns, internal errors, damaged profiles, event privacy and log rotation |
| Recovery | Outage thresholds, all-host recovery, repeated outages, worker state, simulated launches, failure isolation, command quoting and private log messages |
| RecoveryEditor | Checked app and command lists, editing, canceling, shared dry run, live warnings, save, reload and reset |
| Startup | Enable and disable startup in a disposable folder and registry key, protect unrelated files, preserve manual launches and unsaved edits, simulate sign-out without ending a Windows session |
| AppEditor | Running-app picker with one test process, synthetic file choices, keyboard focus, edit, selection, save, reset and future app fields |
| Settings | Appearance simulations, text scaling, tab routing, saved history retention, opening cleanup, loopback and cancellation, damaged and older files, backups, unsaved edits, stale writes and canceled live actions |
| Palette | Generated themes, toolbar and footer layout, single and collection imports, cancellation, removal, saved preferences, damaged files and contrast overrides |
| Launch | Actual batch entry points, one isolated loopback round without Startup, single editor, accessible Save, reopen and exit |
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

## Refresh the manual screenshots

Use an empty output directory outside the checkout. Set `$outputFolder`
to its full path and run the following command.

```powershell
powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File .\tools\Capture-Screenshots.ps1 -OutputDirectory $outputFolder
```

This captures the running editor's client area with an isolated sample
profile, a real loopback test and simulated dry-run history. Review the
images for readability, sensitive details and PNG metadata before copying
them to `docs/screenshots/`. Follow [the project instructions](../AGENTS.md)
to approve each exact path and blob. Delete the temporary captures after review.
