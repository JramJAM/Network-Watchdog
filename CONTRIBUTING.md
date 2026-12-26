# Contributing to JAM Network Watchdog

## Start on Windows

Use a trusted clone on Windows 11 with Windows PowerShell 5.1 and Git for
Windows. Run the commands below from the checkout root. Windows Forms and
the .NET Framework compiler are built in. There are no packages to install.

**Keep the monitor closed during development.** Running the monitor normally
can trigger real actions. Older copies can also change Startup and ignore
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

Run [the Windows and Linux checks](tests/README.md) before submitting changes.
The repository also has a privacy guard for contributors who use Git on
Linux. For changes to that guard,
run `python3 -I -B tests/test_linux_privacy.py -v`
with Git and Python 3 on Linux or WSL.

## Shared code and Linux builds

The Windows Startup launcher must remain self-contained. Its marked MODEL,
EVENTS, PROBES, RECOVERY and MONITOR sections are the source of the Linux
engine. Edit those sections once. The Linux build extracts the same functions
into `app/engine.ps1`. Linux runs them in native PowerShell, with one process
holding the validated launch snapshot. The Windows CMD worker, its console
interruption handling and its shutdown cancellation stay on Windows.

Both Settings front ends use `src/watchdog-editor.ps1` for the page and
control definitions, validation warnings and safe profile writes. They
share the event history class, theme library and monitor settings model.
The Linux GTK controls communicate through private process pipes.
Linux startup, session and process integrations are under `src/linux/`.
See [Linux runtime notes](docs/Linux.md) for desktop requirements.

Use Linux or WSL 2 and Python 3.12 or newer to stage the launcher and
its lowercase `app/` directory. Choose a new destination for each build.

```sh
python3 -I -B tools/build_linux.py --output dist/linux
```

The default build uses a native `pwsh` on PATH. To include the runtime,
pass `--runtime` with the official PowerShell 7.7.1 linux-x64 tar.gz from
the PowerShell project. The builder checks its SHA-256 before extraction.
Use `--archive` with a fresh tar.gz path to retain executable permissions
when copying the application between machines.

## Apply and Windows Startup

**Apply** saves the validated profile and installs the current launcher for
the next sign-in, even without edits. The only Startup file it installs is
the self-contained batch file. The monitor reads settings from the current
user's private profile. Neither manual starts nor worker retries install it.
**Disable at startup** removes recognized copies without saving edits,
changing the current monitor, or signing out. A checked action in Settings
takes effect the next time the monitor starts.

Keep the installation and removal logic in `src/watchdog-startup.ps1`.
Check both filenames, protect unknown files, and keep the Startup gate
until the profile write has succeeded or the previous state is restored.
The private profile records the SHA-256 fingerprint of the launcher Apply
installed. This lets the next build identify that exact copy. Earlier
launchers are recognized by their reviewed fingerprints. If recognition
fails, leave the file in place.

Each supervisor keeps its original settings and code. Run workers from
the private session directory because CMD reads its script again on each
round. Older supervisors lack this protection. Leave their launcher in
place until they have stopped. Use the isolated Startup and WorkerLifetime
checks for this workflow. Never click Apply in a real profile during a test.

## Recovery response

Change the recovery editor in `src/watchdog-recovery.ps1`. Keep the action
schema, validation and monitor in the self-contained batch launcher. Use
the isolated Recovery and RecoveryEditor tests with synthetic paths and
commands. Never run actions from a real profile during development.

A threshold breach in a supervised round arms recovery, even if no
failure actions are enabled. An interrupted window alone cannot arm it.
The Required rule may clear a failure before every host replies. Keep
the recovery flag until a fresh round has replies from all monitored
hosts and any pending Watchdog shutdown has been canceled. Consume the
flag once, including in dry run. A new monitor starts unarmed.

Start checked applications by full path and submit checked commands to
Command Prompt without waiting for completion. Keep arguments, paths,
command text and process exceptions out of events. These entries are
plain text in the private Windows profile and temporary worker state.
Never use credentials in examples or include settings files in a build.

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
