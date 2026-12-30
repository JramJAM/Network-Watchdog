# JAM Network Watchdog

## Overview

JAM Network Watchdog checks whether devices answer a short network request called a *ping*. For example, monitor your printer and router together. If the printer stops answering, the event history can tell you whether the router dropped out at the same time.

Use **Dry run** to record outages and recoveries without taking action. When you’re ready, Watchdog can close apps or schedule a shutdown during an outage, then open apps or run commands when every device is back.

Watchdog runs on **Windows 11** and **64-bit Linux desktops**. [Download and extract Watchdog](#installation) before following the steps below. The screenshots use sample data.

> **Upgrading?** [Back up your profile before opening Settings](#upgrade-or-move-watchdog). Each time Settings opens, it removes dated events older than your saved limit. The default is seven days. Existing profiles can have live actions enabled.
>
> **On Windows, leave the monitor window minimized.** Closing it can immediately trigger failure actions, even when every device is online. On either system, you can close the separate Settings window safely. See [Stop monitoring](#stop-monitoring) and [Cancel a pending shutdown](#cancel-a-pending-shutdown).

## Getting Started

1. Open the extracted **JAM Network Watchdog** folder. On Windows, double-click **`settings.bat`**. On Linux, open a terminal in this folder and run `"./JAM Network Watchdog"` to open Settings.
2. On **Monitoring**, leave `127.0.0.1` in **Monitored hosts** and select **Test hosts**. Look for `Reply from 127.0.0.1`. This address points to your own computer, so you can try it offline.
3. Replace that address with the name or IP address from your device’s network settings. Enter one device per line. Select **Test hosts** again.
4. Check for a reply from each device. If a reply is missing, [check the address and connection](#a-device-fails-the-test).

![Monitoring with a successful test of 127.0.0.1, the default failure rule and timing controls](docs/screenshots/windows-monitoring.png)

On Linux, the same test shows the reply below the host list. Keep the terminal open while using Settings.

![Linux Settings showing the successful local test, timing controls and startup turned off](docs/screenshots/linux-monitoring.png)

A reply means the device answered the ping. A printer can still be out of paper, and a website on a reachable server can still be down.

**Test hosts** runs a one-time check. It doesn’t start monitoring, trigger actions, add events or change automatic startup. Choose **Cancel test** to stop. To finish without saving, select **Close** and discard your edits.

## How to Use

### Start monitoring in dry run

1. On **Failure response**, check **Dry run**. This setting covers both failure and recovery actions.
2. Select **Apply**. It saves all four tabs and enables automatic monitoring the next time you sign in to your desktop. **For manual starts only, select Disable at startup after Apply.**
3. To start now on Windows, double-click **`JAM Network Watchdog.bat`** once and leave its window minimized. On Linux, open another terminal in the application folder, run `"./JAM Network Watchdog" --monitor` and leave that terminal open. If automatic startup is on, you can instead wait for your next sign-in.
4. In Settings, open **Event history** and select **Refresh**. Check the newest `Monitoring started` entry for the time, `dry run` and the number of hosts.

You can keep using dry run indefinitely. Watchdog sends real pings and records what it would do.

### Apply changes and manage startup

| What you want | What to do |
| --- | --- |
| Save your settings and start at sign-in | Select **Apply**. This also works without edits, including after you disabled startup. |
| Save your settings but start manually | Select **Apply**, then **Disable at startup**. Repeat this after each Apply. |
| Remove automatic startup only | Select **Disable at startup**. It removes recognized startup entries and leaves your edits alone. |
| Reset your choices | Select **Restore defaults**. Review the changes, then select **Apply** to keep them or **Close** to discard them. |

**Apply** doesn’t start a monitor immediately. **Disable at startup** doesn’t stop one or sign you out. Starting this version manually leaves Startup alone.

A running monitor keeps its original settings. On Windows, save your work, leave the monitor minimized, sign out and sign back in. Start it manually if you disabled startup. On Linux, [stop the monitor](#stop-monitoring) and run `"./JAM Network Watchdog" --monitor` again. Check the newest start entry in **Event history**.

Windows keeps a copy of the monitor in your Startup folder. Linux creates an entry that points to the extracted launcher. Keep the Linux folder in place and select **Apply** again if you move it.

### Choose which devices can trigger a response

On **Monitoring**, choose **Consecutive misses per host**. The default is five. Watchdog counts each device separately, and one reply resets that device’s count. It checks each device once per round.

| Failure rule | When Watchdog responds |
| --- | --- |
| **Any monitored host reaches the threshold** | At least one device reaches the limit. This is the default. |
| **All monitored hosts reach the threshold** | Every device is at the limit in the same round. |
| **Any required host reaches the threshold** | At least one device in **Required hosts** reaches the limit. |

For example, if your printer sleeps at night, enter both the router and printer under **Monitored hosts**. Choose the required-host rule and copy only the router’s entry into **Required hosts**. Watchdog will log missed printer replies but respond only to a router outage. Applying either other rule clears the required list.

With the required-host rule, the failure clears when all required devices reply in one round. With the other rules, every monitored device must reply. **Recovery response** always waits for every monitored device, including the printer.

### Set the timing

| Setting | Default | What the monitor waits for |
| --- | --- | --- |
| Startup grace period | 5 seconds | Time for the network to connect before the first check |
| Pause between hosts | 5 seconds | Time between devices. Choose 0 to check them back to back. |
| Normal check interval | 60 seconds | Time after a full round. Checking devices takes additional time. |
| Countdown check interval | 10 seconds | Time between rounds during a real or simulated shutdown countdown |
| Shutdown delay | 240 minutes | Four hours before shutdown. **0 means immediate shutdown in live mode.** |

The first three controls are on **Monitoring**. The last two are on **Failure response** when shutdown is selected.

### Choose what happens during an outage

Open **Failure response**. A new profile has **Dry run**, locking and shutdown checked. Its app list is empty.

![Failure response with Dry run on, one sample app checked and a four-hour shutdown delay](docs/screenshots/windows-failure-response.png)

- **Lock the workstation** asks your desktop to lock your session. You’ll have to unlock it yourself.
- **Schedule a forced shutdown** can close every app and lose unsaved work. Watchdog tries to cancel the shutdown when the failure clears. On Linux, Watchdog runs its own countdown and requests power off when it expires. Check **Event history** for confirmation.
- **Apps to force-close** attempts to close matching instances without a save prompt. **Add app** lets you choose a running app or type an executable name. **Browse** lets you select files. Watchdog matches the name across folders. On Linux, capitalization matters and only your own processes are eligible.

New entries start checked. Choose **Edit**, **Remove** or **Uncheck all** to change the list. To respond only when devices recover, clear both failure checkboxes and uncheck every app in this list.

### Open apps or run commands after recovery

Open **Recovery response**. Both lists start empty. You can use either list, both or neither.

1. On Windows, choose **Add apps** to select one or more `.exe` files. On Linux, use **Add app** or **Browse** to choose executable files. Watchdog opens each checked app by its full path.
2. Choose **Add command** for each trusted command. Use Command Prompt syntax on Windows and shell syntax on Linux. Use one line per entry. Use full paths and quote paths with spaces. To pass arguments to an app, put the command and its arguments here.
3. Use **Edit** or **Remove** to change entries. Uncheck an entry to keep it without running it.
4. Leave **Dry run (both responses)** checked for your first trial. Select **Apply** and review the history after a real outage and recovery.

![Recovery response with one checked app, one unchecked app, one sample command and a Startup copy installed by Apply](docs/screenshots/windows-recovery-response.png)

Watchdog runs checked actions **once per confirmed outage**, on the first round when every monitored host replies and any pending Watchdog shutdown has been canceled. Devices can come back at different times. Recovery works even when all failure actions are off. A healthy start, **Test hosts**, partial replies and later healthy rounds won’t launch anything.

Watchdog starts apps and submits commands to `cmd.exe` on Windows or `/bin/sh` on Linux without waiting for them to finish. A failed launch doesn’t block the other entries. A submitted command can still fail. Check the program’s own results if needed.

**Keep passwords and tokens out of commands.** Watchdog stores them as plain text in your local profile. The event history uses list numbers instead of command text.

### Read the event history

Select **Event history → Refresh**. The newest entries are at the bottom. Compare `No reply from host #1` and `Reply restored from host #1` to estimate the outage length. Host, app and command numbers refer to the lists when the monitor started.

![A simulated outage and recovery in dry run, with seven days of history selected and Disable at startup greyed out after removal](docs/screenshots/windows-event-history.png)

This example shows a simulated shutdown cancellation followed by one recovery app and one command. In dry run, no actions actually ran.

**Days to keep** accepts 1 to 9,999 days and defaults to 7. Each day covers 24 hours. **Apply** filters the view and enables startup. Select **Disable at startup** again if you prefer manual starts. Watchdog deletes expired dated entries the next time Settings opens. Refreshing the list doesn’t delete them. You can see up to 250 recent entries. Watchdog keeps the current log and one previous log, so busy systems can have fewer days available.

### Turn on live actions

**Live actions can cause data loss.** On Windows, starting live monitoring with **Schedule a forced shutdown** checked also tries to cancel any pending Windows shutdown, even one scheduled by another program. Linux leaves other programs’ shutdown requests alone.

1. Review your dry-run history. Review the checkboxes, apps, commands and shutdown delay on both response tabs.
2. Clear **Dry run** only when ready. Select **Apply**, read the warning and confirm. If you prefer manual starts, select **Disable at startup**.
3. Start the monitor with the new settings. If an old session is running, [switch to the applied settings](#apply-changes-and-manage-startup). Look for `live` in the newest start entry.

### Stop monitoring

**Linux** — In a second terminal in the application folder, run `"./JAM Network Watchdog" --stop`. Allow the current check to finish and refresh **Event history** to confirm the stop. To prevent a restart at your next sign-in, choose **Disable at startup** in Settings.

**Windows** — Follow these steps to avoid triggering failure actions.

1. Leave the monitor minimized. [Cancel a pending shutdown](#cancel-a-pending-shutdown) if necessary and save your work in every app.
2. Open **`settings.bat`** and choose **Disable at startup**. If the status confirms there is no Startup copy, you can skip this step. For an older running version, follow the [upgrade steps](#upgrade-or-move-watchdog).
3. Sign out of Windows through the Start menu. Sign back in and check that the monitor stays closed. You can start it manually later.

### Cancel a pending shutdown

**Linux** — [Stop monitoring](#stop-monitoring) before the countdown expires. Once Watchdog sends the power-off request, it can’t withdraw it. A zero-minute delay leaves no time to cancel.

**Windows** — During the countdown, open a new **Command Prompt**, enter `shutdown.exe /a` and press **Enter**. Check the Windows response. This [Windows command](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/shutdown) can cancel a shutdown scheduled by any program. Changing Watchdog settings won’t cancel it.

Watchdog’s own timer can continue after Windows cancels the shutdown. If devices stay offline, check the monitor at the original deadline.

### Change the colors

Open **Color themes** with the palette button beside the sun or moon in Settings. **System Default** comes first, followed by your themes in alphabetical order. Each card shows a miniature of the Monitoring tab with sample devices. The download includes 13 themes, each with light and dark versions.

1. Click the **sun or moon on a card** to preview its other version. Only that card changes.
2. Click the card to use the version you see. The check mark and the text at the bottom identify your choice. If you preview the other version again, the check mark disappears until you return to the selected version.
3. Select **Done** or press **Esc**. Watchdog remembers your choice immediately. You can change colors without applying any edits to your monitoring settings.

![Windows theme cards showing the Monitoring tab with sample hosts and a failure rule in each color scheme](docs/screenshots/windows-color-themes.png)

The **sun or moon at the top of Settings** switches between the two versions of your selected theme. If the theme has no partner, or you’re using desktop colors, this button switches to the opposite light or dark mode. **Right-click or Shift-click** it to follow the desktop again. You can also select **System Default** in the picker. High contrast takes priority while it’s on.

![Linux Color themes with Apple dark selected and the other cards showing dark previews](docs/screenshots/linux-color-themes.png)

With the keyboard, use **Tab** to reach a preview button and **Space** to switch the preview. With a card focused, use the arrow keys, **Home** or **End** to select a card. **Enter** or **Space** applies the displayed version.

### Add, export or remove themes

Open **Color themes → Add/remove themes**. You can manage the light and dark versions separately.

- **Add themes** lets you choose one or more JSON files from JAM Theme Builder. Add a single theme or a collection. Watchdog skips unchanged installed themes and IDs already in your personal file. A changed version of an installed theme can become a personal override.
- **Export** saves a copy for use in another app. On Windows, choose **This theme** or **Linked pair** for a paired theme. On Linux, choose **Export light and dark together** to include both versions. To save every theme, choose **Export all** on Windows or **Export whole collection** on Linux. Use a new filename ending in `.json`.
- To share the two versions as individual files, open **Export** on a linked theme and choose **Export light and dark separately**. Choose a folder where neither filename exists. For example, Apple creates **Apple Light.json** and **Apple Dark.json**. Import both to restore the pair.
- **Remove** shows which file will change. Confirm to delete that version from the file. If you remove the active version, Settings returns to **System Default**. A remaining partner can still be used on its own.

### Where your themes are saved

Watchdog reads two files when Settings starts and whenever you reopen **Color themes**.

- **Installed themes** are in `app/assets/JAM Themes.json` in the extracted folder. Removing an installed theme edits this file for anyone using that copy. A new download supplies a complete replacement set of defaults. To restore the original set, copy this file from a fresh extraction after backing up any edits.
- **Personal themes** are in `User Themes.json` in [your settings folder](#upgrade-or-move-watchdog). Watchdog creates it when you first add a new theme. Replacing or removing the installed file leaves your personal themes alone.

Themes can share a name. When both files contain the same ID, even with different capitalization, the personal version wins. Remove that override to see the installed version again. Linked partners can come from different files.

Older combined libraries stay on disk and are ignored. To bring back a favorite, import its original JSON file.

## System Requirements

Choose devices that answer pings from your computer. Local checks work without internet access.

- **Windows 11** needs Windows PowerShell 5.1 and .NET Framework with Windows Forms. Your account needs permission to run scripts and write to its local profile and Windows Startup folder.
- **Linux** needs an x86-64 desktop with glibc, Wayland or X11, Python 3.10 or newer at `/usr/bin/python3`, GTK 3 with Python bindings and permission to ping. The Linux download includes PowerShell. On Ubuntu, the desktop packages are `python3`, `python3-gi`, `gir1.2-gtk-3.0` and `iputils-ping`.
- Linux startup needs XDG autostart. Locking and power off require desktop support, systemd and permission to act without a password prompt. Closing apps requires Linux process file descriptors. A graphical window in WSL alone doesn’t provide a full desktop sign-in session.

## Installation

Open the [latest GitHub release](https://github.com/JramJAM/Network-Watchdog/releases/latest). Under **Assets**, choose the download for your system. The source archives are for developers.

- **JAM Network Watchdog for Windows (.zip)** — Right-click the ZIP and choose **Extract All**. Extract into a fresh folder. Keep **`settings.bat`**, **`JAM Network Watchdog.bat`** and the lowercase **`app`** folder together. Windows may hide the `.bat` ending.
- **JAM Network Watchdog for Linux (.tar.gz)** — Use your Linux archive manager to extract the whole archive into a fresh folder in your home directory. Keep **`JAM Network Watchdog`** beside **`app`**. Use your regular desktop account.

For a new installation, follow [Getting Started](#getting-started). If you’ve used Watchdog before, follow the upgrade instructions first.

The offline manual is in `app/README.md`. The license is in `app/LICENSE`.

### Upgrade or move Watchdog

**Linux** — Your settings are normally in `~/.config/NetworkWatchdog`. If you use a custom configuration folder, look under `$XDG_CONFIG_HOME/NetworkWatchdog`.

1. In the old copy, stop monitoring and choose **Disable at startup** if available. Older versions have a **Stop monitor** button. Wait for the old monitor to stop and close Settings. The new launcher controls only the new monitor.
2. Back up your settings folder and any older history in `~/.local/share/NetworkWatchdog` or `$XDG_DATA_HOME/NetworkWatchdog` privately. New history lives beside the settings. To carry over old events, copy `watchdog-events.log` and `watchdog-events.log.1` if present into the settings folder before opening the new copy. Never overwrite an existing log.
3. Extract the new archive separately. Open Settings from the new folder, review all four tabs and check **Dry run**. Select **Apply** to save and set up startup. Choose **Disable at startup** afterward for manual starts. Keep the old folder and backup until you’ve verified the new copy.

**Windows** — All copies under your account share a profile. Extracting the ZIP leaves Startup unchanged.

1. Leave any running monitor minimized. [Cancel a pending shutdown](#cancel-a-pending-shutdown) if needed. Save your work and close the old Settings window.
2. **Before opening the new Settings**, enter `%LOCALAPPDATA%\NetworkWatchdog` in File Explorer’s address bar. Copy that folder to a private backup location. Keep `settings.json`, `watchdog-events.log` and `watchdog-events.log.1` if present. Opening Settings removes dated events beyond the saved limit.
3. If an older monitor is running, temporarily turn off its entry under [Windows Settings → Apps → Startup](https://support.microsoft.com/en-us/windows/experience/startup-boot/configure-startup-applications-in-windows). Save your work, sign out and sign back in. Check that the old monitor has stopped. Older versions can still need their original batch file while running.
4. Extract this ZIP into a new folder, update your Settings shortcuts and open the new **`settings.bat`**. Check your hosts, both response tabs, **Dry run** and **Days to keep**.
5. Select **Apply**. Watchdog replaces recognized older copies, including `watchdog.bat`, with one current Startup launcher. If you prefer manual starts, choose **Disable at startup** afterward. Keep your backup until you’ve checked the new copy.

## Troubleshooting

### A device fails the test

Wake the device and check its IP address. Some devices block pings even when working normally. Enter one name or IP address per line, remove duplicates, commas and website addresses, and include each required device in **Monitored hosts**.

### The monitor responds too soon or never responds

Increase **Startup grace period** if devices need time to connect. Increase **Consecutive misses per host** for occasional missed replies. With the **All** rule, remove `127.0.0.1` from your list after testing. Your own computer can answer even during an outage.

If history shows `Worker exited unexpectedly`, leave the monitor minimized and follow [Stop monitoring](#stop-monitoring).

### History is empty or an action didn’t run

**Test hosts** doesn’t create history. Start the monitor and select **Event history → Refresh**. Check the latest start time, **Days to keep** and whether the monitor is in `dry run` or `live` mode. A running monitor keeps its original settings.

For an app that stayed open, compare the checked name with **Task Manager → Details** on Windows or the exact executable name on Linux. For recovery, check that all devices replied in one round after a confirmed outage. Verify the checked file paths and commands.

### A theme is missing or won’t load

Close and reopen **Color themes** to pick up changes from another window. If the selected theme is missing, Watchdog uses **System Default**. You can still use standard light and dark modes and import personal themes without the installed file.

Check [where the two files are saved](#where-your-themes-are-saved). Each must be valid JSON up to 16 MiB. Back up a damaged file before repairing or replacing it. Watchdog can use the other file independently. For additions or removals, check that you can write to the relevant file and folder.

### Apply or Disable at startup fails

If Watchdog reports an older running monitor, follow the [upgrade steps](#upgrade-or-move-watchdog). On Windows, check the Startup folder with **Windows+R** and `shell:startup`. On Linux, check your desktop’s startup entries and the `autostart` folder under `~/.config` or `$XDG_CONFIG_HOME`. Leave unfamiliar files alone. Back up any customized launcher privately before moving it, and wait until the old monitor has stopped. Check folder permissions, free space and startup preferences before trying again.

### Settings won’t open or can’t read the profile

Extract the whole download again. On Windows, check that both launchers are beside `app` and scripts are allowed. On Linux, check the [desktop packages](#system-requirements), then open a terminal in the application folder and run `"./JAM Network Watchdog"` to see any errors. If permission is denied, use a Linux folder that allows programs to run and check the execute permissions of the launcher and `app/pwsh/pwsh`.

Back up your profile privately. If Watchdog shows dry-run defaults after a read error, review the devices and actions, then select **Apply** to repair the profile. Watchdog keeps a recovery copy of the unreadable file. If you see **Older app groups unavailable**, choose your apps again before applying.

Keep settings, logs and screenshots private. They can reveal device names, app paths and commands.

---

This software is source-available under the [MIT License with Commons Clause v1.0](LICENSE).
