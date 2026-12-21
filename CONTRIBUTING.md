# Contributing to JAM Network Watchdog

## Start on Windows

Use a trusted clone on Windows 11 with Windows PowerShell 5.1 and Git for
Windows. Run the commands below from the checkout root. Windows Forms and
the .NET Framework compiler are built in. There are no packages to install.

**Keep the monitor closed during development.** Running the monitor normally
can change Windows Startup and trigger real actions. Older copies can ignore
`--check`. Use the matching test scripts, even when checking a portable build.

1. Find the Settings editor and its theme in `src/`. The root
   `JAM Network Watchdog Settings.bat` starts the editor directly. It uses
   your real profile. For a disposable profile, run the launch test below.
2. Keep `JAM Network Watchdog.bat` self-contained for Startup. Its embedded
   PowerShell includes the monitor and the configuration shared with Settings.
   Preserve CRLF line endings in both batch files.
3. Test both launchers with an isolated editor, loopback and a dry run.

```powershell
powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File .\tests\Launch.ps1
```

Run [all Windows checks](tests/README.md) before submitting changes.
Run the shared rule suite on both platforms using
`powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File tests/Core.ps1`
on Windows and `pwsh -NoProfile -NonInteractive -File tests/Core.ps1` on Linux.

## Start on Linux

See [Linux setup and isolated tests](docs/Linux.md) for the native GTK
editor, PowerShell runtime, offline build and desktop integrations.
Use `/usr/bin/python3 -I -B tools/build_linux.py` from the repository root.
The builder extracts the same marked PowerShell functions Windows runs.
Change those functions at their source and run both sets of tests.
For the Linux privacy guard, run `python3 -I -B tests/test_linux_privacy.py -v`
with Git and Python 3 on Linux or WSL.

## Settings colors

The palette button sits immediately left of the sun/moon control at the top
right of Settings. **Color themes** lists System Default first, then one
card per palette with its name, appearance, description and five swatches.
Click a card or use arrow keys, Home or End to apply and save it immediately.
Done and Escape close the picker and retain the current choice.

The sun indicates the current light appearance and the moon indicates dark,
including custom palettes. The tooltip names the opposite mode. Click to
switch to that mode. The app remembers the override or resumes following
Windows when the new mode matches Windows. During high contrast, the button
clears overrides without changing the system contrast colors.

Check the resizable picker at default and enlarged text sizes. Resize from
three columns to two and one. Check that Done stays visible and arrow keys,
Home and End select and scroll to the expected card. Start with a
light palette and close with Done, then repeat with a dark palette and Escape.
Both should retain the selection and return focus to the palette button.
Before and after toggling, check the current icon, the next action and the
saved preference. Reopen to confirm that the appearance was restored.

Windows contrast themes take priority. The standalone monitor needs no
catalog.

New profiles have System Default and no custom themes. Choose **Add/Remove
Themes** to the left of **Done**. Use **Add from JSON** for one or more
version 2 theme files or collections. Each theme needs a unique lowercase
ID, a name, a light or dark appearance, five hex colors and the color roles
used by Settings. See the generated examples in `tests/Palette.ps1`.
To replace an existing ID, remove its entry before importing the replacement.

Choose **Remove selected** to remove entries, then **Save changes** to
apply the list. Cancel discards pending changes. Removing the active theme
restores System Default. Check that switching back to an empty library
works, the original files remain unchanged and reopening restores the saved
list. Keep `themes.local.json` in the NetworkWatchdog profile, outside Git
and portable builds. Run the palette and portable checks before committing.

## Build and check a portable copy

The editor compiles its theme helper at startup. To stage the current working
files and check the result, run these commands one at a time.

```powershell
powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File .\tools\Build-Portable.ps1 -TestWorkingTree -StageOnly
powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File .\tests\Launch.ps1 -PortableFolder ".\dist\windows\JAM Network Watchdog"
```

Omit `-StageOnly` to create a local ZIP in `dist/packages/`. To repeat a
build, use `-OutputDirectory` with a fresh, empty folder and adjust the test
path accordingly. Existing outputs are protected.

Watchdog keeps two separate entry points so users can open Settings safely
without starting the monitor. The portable folder has exactly three entries.

- `settings.bat` is a byte-for-byte copy of the checkout's
  `JAM Network Watchdog Settings.bat`. It opens `app/watchdog-settings.ps1`.
- `JAM Network Watchdog.bat` is the self-contained monitor for Windows Startup.
- `app/` holds the runtime files and illustrated manual.

Extract the whole ZIP into a new folder. A portable Settings shortcut should
target `JAM Network Watchdog\settings.bat` in that location. See
[release checks](docs/Releases.md) for packaging from a reviewed commit and
testing an upgrade.

## Submit a change

Use a topic branch and open a pull request against `main`. Describe the change,
the checks you ran and any gaps. Include a regression test when practical.
Use synthetic fixtures and keep personal settings, machine details, logs and
build outputs out of Git. Keep the published manual and screenshots aligned
with the released app.

The hooks in `.githooks/` support the owner's Git and privacy checks.
Maintainers updating a Windows checkout using `data/.githooks` must switch
to `git config --local core.hooksPath .githooks` before the next commit.
Keep custom hooks intact. Use your own Git identity. The owner sync commands
in [AGENTS.md](AGENTS.md) are for the maintainer's checkout.
