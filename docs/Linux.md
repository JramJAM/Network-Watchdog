# JAM Network Watchdog on Linux

## Running the development build

Use a regular desktop account. Open **JAM Network Watchdog** to edit
Settings. The launcher needs Python 3 with PyGObject and GTK 3, Linux
PowerShell 7.5 or later (included in the x64 runtime build) and permission
to ping. Install iputils-ping when needed. Wayland and X11 use the same
GTK interface. Desktop startup requires an XDG autostart implementation.

Test hosts on the Monitoring tab first. Keep **Dry run** checked until
you have verified the event history. **Apply** saves the settings and
enables startup on desktop sign-in. **Disable at startup** removes just
the recognized entry, preserving your edits. Apply again after moving the
folder. A monitor keeps its launch settings until you stop and restart it.

Run these commands from the application folder in separate terminals.

```sh
"./JAM Network Watchdog" --monitor
"./JAM Network Watchdog" --stop
```

The first command monitors in the foreground. The second requests a stop,
including during a countdown. Allow the current probe to finish. A terminal
exit stops the foreground monitor. The Linux monitor has no separate Windows
console worker and no action on closing Settings. For an isolated one-round
loopback check, run `"./JAM Network Watchdog" --check`.

## Responses and permissions

The same failure rules, timing, consecutive miss counters and recovery
criteria apply on both desktops. A required-host recovery can cancel the
countdown early. Recovery actions run once when **all** monitored hosts
reply in the same round following an outage.

- The lock request needs logind and desktop support for session locking.
- Watchdog owns the Linux countdown. A zero delay requests power off
  immediately. At expiry it asks systemd to power off without a password
  prompt. Permission checks and inhibitors still apply. Stopping Watchdog
  before expiry cancels its timer. It leaves unrelated shutdowns alone.
- Force-close matches exact, case-sensitive executable file names under
  your user account. It requires Linux pidfds and readable process details.
  It excludes its own process chain. This can lose unsaved work.
- Recovery apps use full executable paths. Commands use `/bin/sh -c`.
  Only add actions you trust. Keep secrets out of commands.

The private profile, themes and event history are under
`$XDG_CONFIG_HOME/NetworkWatchdog` (normally `~/.config/NetworkWatchdog`).
Back it up before upgrades. Opening Settings removes old events according
to the saved retention period. The startup file is
`autostart/io.github.JramJAM.NetworkWatchdog.desktop` under the same
configuration root. Live lock, sign-in and power operations depend on
the actual Linux desktop and its policies. A WSLg window alone does not
provide a full desktop session.
