# JAM Network Watchdog on Linux

## Build and run

Use a local graphical session and a regular user account. The Linux runtime
needs Python 3.10 or later at `/usr/bin/python3`, PyGObject, GTK 3,
iputils ping at `/usr/bin/ping` and native PowerShell 7.6 (`pwsh` on PATH).
On Ubuntu the corresponding distribution packages include `python3`,
`python3-gi`, `gir1.2-gtk-3.0` and `iputils-ping`. Install PowerShell
from [Microsoft's Linux distribution](https://github.com/PowerShell/PowerShell/releases).
For an isolated user-local runtime the launcher also recognizes an extracted
PowerShell 7.6.11 at `~/.local/share/jam-watchdog-runtime/powershell-7.6.11/pwsh`.
Give the executable permission to run. No Windows runtime or online account
is needed. Monitoring works on a local network without internet access.

From the repository root on Linux, stage a fresh folder and run a safe check.

```sh
/usr/bin/python3 -I -B tools/build_linux.py
cd 'dist/linux/JAM Network Watchdog'
./'JAM Network Watchdog' --check
```

Pass `--output DIRECTORY` to the builder to use another empty destination.
Move the whole resulting folder together, keeping the executable and lowercase
`app/`. From this folder run `./'JAM Network Watchdog'` for Settings.
Opening Settings performs history cleanup for the saved retention period.
Use the isolated tests below during development.

## Settings and monitoring

1. On **Monitoring**, start with the loopback address and **Test hosts**.
   Enter a space or line break between names or addresses. Each reply resets
   that host's miss count. Choose **Any**, **All** or **Required**. For
   Required, enter a subset of the monitored hosts. Recovery requires replies
   from all hosts in the same round, or all required hosts for that rule.
2. Review the startup grace period, pause between hosts and normal interval.
   On **Failure response**, keep **Dry run** on. Choose actions and the
   shutdown delay and countdown interval. Save, then **Start monitor**.
   Open **Event history** and refresh to check that the expected mode started.
   Use **Stop monitor** before restarting to apply saved changes. Closing
   Settings leaves monitoring alone. **Enable at startup** registers the
   current launcher with the desktop's XDG autostart facility. Disable it
   before moving the folder. It is opt-in and independent of manual starts.
3. To run in a terminal, append `--monitor` to the launcher command. It
   reads saved settings and prints replies and countdowns. Use `--status`
   or `--stop` from another terminal in the same account. A stop request can
   wait for the current probe. No second monitor starts while one holds
   the profile lock. Internal probe errors stop the monitor safely. Check
   the host name, ping permissions and event history before restarting.
4. The palette button opens System Default and your imported themes. Add or
   remove version 2 JSON themes or collections with **Add/Remove Themes**.
   The adjacent sun or moon changes Watchdog alone. Returning to the current
   desktop mode resumes automatic changes. High contrast takes priority.

**Review live actions before clearing Dry run. Unsaved work can be lost.**
Live actions require an active, local graphical login with systemd-logind.
An unsupported selection blocks a new live save and falls back to dry run
when starting an existing profile. WSL and root cannot invoke these actions.

- Lock requests go to the active login session. Desktop support determines
  whether it actually locks.
- **Add app** lists eligible processes or accepts an executable file name.
  **Browse** accepts several files. Matching is literal and case sensitive
  across folders. Checked names request termination (SIGTERM) of eligible
  instances owned by the user in this session. The kernel must support PID
  file descriptors. Shared interpreters, desktop infrastructure and
  unverified sessions are excluded. Apps can decline to exit.
- A countdown runs inside Watchdog. A recovered round or stopping Watchdog
  cancels it. At expiry Watchdog asks logind to power off without prompting.
  Zero minutes requests power-off immediately. Permissions and inhibitors
  can prevent the request. Watchdog never cancels another shutdown. Closing
  a terminal or losing a worker is not treated as evidence of an outage.

Linux keeps settings, recovery copies, themes and appearance in
`$XDG_CONFIG_HOME/NetworkWatchdog` (default `~/.config/NetworkWatchdog`).
History and worker files use `$XDG_DATA_HOME/NetworkWatchdog` (default
`~/.local/share/NetworkWatchdog`). Keep these folders private. Invalid
settings fall back to loopback and dry run. Repair in Settings to preserve
a recovery copy. Saving filters history. Opening Settings removes dated
events older than the saved number of rolling 24-hour days (default seven).
The monitor rotates a 1 MiB log and keeps one previous file.

## Shared implementation and isolated checks

The Windows batch file remains the self-contained source of truth. Named
portable sections contain defaults, field limits, host and profile validation,
per-host counters, triggers, recovery, countdown decisions, event writing
and rotation. The Linux builder extracts these sections and the Settings
retention and theme definitions verbatim into `app/shared.ps1`. Edit those
sections in their original files. Linux-specific code in `src/linux/` supplies
the GTK window, process and session actions, ping and profile storage.

From the checkout root, use a disposable session bus for the GTK launcher
test. The tests isolate profiles and simulate desktop actions.

```sh
/usr/bin/python3 -I -B tests/test_actions.py -v
/usr/bin/python3 -I -B tests/test_appearance.py -v
dbus-run-session -- /usr/bin/python3 -I -B tests/test_linux.py -v
```

For the shared rule suite use `pwsh -NoProfile -NonInteractive -File tests/Core.ps1`
on Linux or Windows PowerShell 5.1 with the same arguments on Windows.
For Windows-only regression checks see the checkout's tests guide.
