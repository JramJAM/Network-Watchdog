# JAM Network Watchdog

## Overview

JAM Network Watchdog checks whether devices answer a short network request called a *ping*. For example, monitor your printer and router together. If the printer stops answering, the event history can tell you whether the router dropped out at the same time.

Use **Dry run** to record outages and recoveries without taking action. When you’re ready, Watchdog can close apps or schedule a shutdown during an outage, then open apps or run commands when every device is back.

This release is for **Windows 11**. New users can [download and extract Watchdog](#installation) before following the steps below. The screenshots use sample data.

> **Upgrading?** [Back up your profile before opening Settings](#upgrade-or-move-watchdog). Each time Settings opens, it removes dated events older than your saved limit. The default is seven days. Existing profiles can have live actions enabled.
>
> **Leave the monitor window minimized.** Closing it can immediately trigger failure actions, even when every device is online. You can close the separate Settings window safely. See [Stop monitoring](#stop-monitoring) and [Cancel a pending shutdown](#cancel-a-pending-shutdown).

## Getting Started

1. Double-click **`settings.bat`** in the extracted folder.
2. On **Monitoring**, leave `127.0.0.1` in **Monitored hosts** and select **Test hosts**. Look for `Reply from 127.0.0.1`. This address points to your own computer, so you can try it offline.
3. Replace that address with the name or IP address from your device’s network settings. Enter one device per line. Select **Test hosts** again.
4. Check for a reply from each device. If a reply is missing, [check the address and connection](#a-device-fails-the-test).

![Monitoring with a successful test of 127.0.0.1, the default failure rule and timing controls](docs/screenshots/windows-monitoring.png)

A reply means the device answered the ping. A printer can still be out of paper, and a website on a reachable server can still be down.

**Test hosts** runs a one-time check. It doesn’t start monitoring, trigger actions, add events or change automatic startup. Choose **Cancel test** to stop. To finish without saving, select **Close** and discard your edits.

## How to Use

### Start monitoring in dry run

1. On **Failure response**, check **Dry run**. This setting covers both failure and recovery actions.
2. Select **Apply**. It saves all four tabs and adds or updates the copy that runs when you sign in to Windows. **For manual starts only, select Disable at startup after Apply.**
3. To start monitoring now, double-click **`JAM Network Watchdog.bat`** once. Leave its window minimized. If you kept automatic startup on, you can instead wait for your next sign-in.
4. In Settings, open **Event history** and select **Refresh**. Check the newest `Monitoring started` entry for the time, `dry run` and the number of hosts.

You can keep using dry run indefinitely. Watchdog sends real pings and records what it would do.

### Apply changes and manage startup

| What you want | What to do |
| --- | --- |
| Save your settings and start at sign-in | Select **Apply**. This also works without edits, including after you disabled startup. |
| Save your settings but start manually | Select **Apply**, then **Disable at startup**. Repeat this after each Apply. |
| Remove automatic startup only | Select **Disable at startup**. It removes recognized Startup copies, leaves your edits alone and turns grey when the copy is gone. |
| Reset your choices | Select **Restore defaults**. Review the changes, then select **Apply** to keep them or **Close** to discard them. |

**Apply** doesn’t start a monitor immediately. **Disable at startup** doesn’t stop one or sign you out. Starting this version manually leaves Startup alone.

A running monitor keeps its original settings. To switch to newly applied settings, save your work, leave the monitor minimized, sign out of Windows and sign back in. Start it manually if you disabled startup. Check the latest start entry in **Event history**.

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

- **Lock the workstation** locks your Windows session. You’ll have to unlock it yourself.
- **Schedule a forced shutdown** can close every app and lose unsaved work. Watchdog tries to cancel the shutdown when the failure clears. Check **Event history** for confirmation.
- **Apps to force-close** attempts to close all matching instances without a save prompt. **Add app** lets you choose a running app or type an executable name. **Browse** lets you select files. Watchdog matches the name, such as `Example Player.exe`, across folders.

New entries start checked. Choose **Edit**, **Remove** or **Uncheck all** to change the list. To respond only when devices recover, clear both failure checkboxes and uncheck every app in this list.

### Open apps or run commands after recovery

Open **Recovery response**. Both lists start empty. You can use either list, both or neither.

1. Choose **Add apps** to select one or more `.exe` files. Watchdog opens each checked app by its full path.
2. Choose **Add command** for each trusted Command Prompt command. Use one line per entry. Use full paths and quote paths with spaces. To pass arguments to an app, put the command and its arguments here.
3. Use **Edit** or **Remove** to change entries. Uncheck an entry to keep it without running it.
4. Leave **Dry run (both responses)** checked for your first trial. Select **Apply** and review the history after a real outage and recovery.

![Recovery response with one checked app, one unchecked app, one sample command and a Startup copy installed by Apply](docs/screenshots/windows-recovery-response.png)

Watchdog runs checked actions **once per confirmed outage**, on the first round when every monitored host replies and any pending Watchdog shutdown has been canceled. Devices can come back at different times. Recovery works even when all failure actions are off. A healthy start, **Test hosts**, partial replies and later healthy rounds won’t launch anything.

Watchdog starts apps and submits commands to `cmd.exe` without waiting for them to finish. A failed launch doesn’t block the other entries. A submitted command can still fail. Check the program’s own results if needed.

**Keep passwords and tokens out of commands.** Watchdog stores them as plain text in your local profile. The event history uses list numbers instead of command text.

### Read the event history

Select **Event history → Refresh**. The newest entries are at the bottom. Compare `No reply from host #1` and `Reply restored from host #1` to estimate the outage length. Host, app and command numbers refer to the lists when the monitor started.

![A simulated outage and recovery in dry run, with seven days of history selected and Disable at startup greyed out after removal](docs/screenshots/windows-event-history.png)

This example shows a simulated shutdown cancellation followed by one recovery app and one command. In dry run, no actions actually ran.

**Days to keep** accepts 1 to 9,999 days and defaults to 7. Each day covers 24 hours. **Apply** filters the view and enables startup. Select **Disable at startup** again if you prefer manual starts. Watchdog deletes expired dated entries the next time Settings opens. Refreshing the list doesn’t delete them. You can see up to 250 recent entries. Watchdog keeps the current log and one previous log, so busy systems can have fewer days available.

### Turn on live actions

**Live actions can cause data loss.** Starting live monitoring with **Schedule a forced shutdown** checked also tries to cancel any pending Windows shutdown, even one scheduled by another program.

1. Review your dry-run history. Review the checkboxes, apps, commands and shutdown delay on both response tabs.
2. Clear **Dry run** only when ready. Select **Apply**, read the warning and confirm. If you prefer manual starts, select **Disable at startup**.
3. Start the monitor with the new settings. If an old session is running, [switch to the applied settings](#apply-changes-and-manage-startup). Look for `live` in the newest start entry.

### Stop monitoring

1. Leave the monitor minimized. [Cancel a pending shutdown](#cancel-a-pending-shutdown) if necessary and save your work in every app.
2. Open **`settings.bat`** and choose **Disable at startup**. If the status confirms there is no Startup copy, you can skip this step. For an older running version, follow the [upgrade steps](#upgrade-or-move-watchdog).
3. Sign out of Windows through the Start menu. Sign back in and check that the monitor stays closed. You can start it manually later.

### Cancel a pending shutdown

During the countdown, open a new **Command Prompt**, enter `shutdown.exe /a` and press **Enter**. Check the Windows response. This [Windows command](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/shutdown) can cancel a shutdown scheduled by any program. Changing Watchdog settings won’t cancel it.

Watchdog’s own timer can continue after Windows cancels the shutdown. If devices stay offline, check the monitor at the original deadline.

### Change the colors

The **sun or moon** shows the current mode. Select it to switch between light and dark. Matching the Windows app mode resumes automatic updates. High contrast takes priority.

Select the **palette** to open **Color themes**. **System Default** follows Windows. The two cards shown here are imported examples.

![Color themes in dark mode with System Default, two imported examples and the Add/Remove Themes button](docs/screenshots/windows-color-themes.png)

1. Select **Add/Remove Themes → Add from JSON**. Choose version 2 theme files or collections. If an older copy has `app/modern-color-schemes.json`, you can import that collection.
2. Select **Save changes** and choose a preview card. Watchdog remembers your choice immediately. Select **Done** or press **Esc**.
3. To remove a theme, open **Add/Remove Themes**, select it, choose **Remove selected** and save the change. Removing the active theme restores **System Default**. The original file stays intact.

## System Requirements

Use Windows 11 with Windows PowerShell 5.1 and .NET Framework with Windows Forms. Your account needs permission to run scripts and write to its local profile and Windows Startup folder. Choose devices that answer pings from your computer. Local checks work without internet access.

## Installation

1. Open the [latest GitHub release](https://github.com/JramJAM/Network-Watchdog/releases/latest). Under **Assets**, choose the **JAM Network Watchdog ZIP for Windows**. The source archives are for developers.
2. Right-click the downloaded ZIP and choose **Extract All**. Extract into a fresh folder.
3. Open **JAM Network Watchdog**. Keep **`settings.bat`**, **`JAM Network Watchdog.bat`** and the lowercase **`app`** folder together. Windows may hide the `.bat` ending.
4. For a new installation, open **`settings.bat`** and follow [Getting Started](#getting-started). If you’ve used Watchdog before, follow the upgrade instructions first.

The offline manual is in `app/README.md`. The license is in `app/LICENSE`.

### Upgrade or move Watchdog

All copies under your Windows account share a profile. Extracting the ZIP leaves Startup unchanged.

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

For an app that stayed open, compare the checked name with **Task Manager → Details**. For recovery, check that all devices replied in one round after a confirmed outage. Verify the checked file paths and commands.

### Apply or Disable at startup fails

If Watchdog reports an older running monitor, follow the [upgrade steps](#upgrade-or-move-watchdog). If it cannot verify a file, check the Startup folder with **Windows+R** and `shell:startup`. Leave unfamiliar files alone. Back up any customized launcher privately before moving it, and wait until the old monitor has stopped. Check folder permissions, free space and Windows startup preferences before trying again.

### Settings won’t open or can’t read the profile

Extract the entire ZIP again. Check that both launchers are beside `app` and that scripts are allowed. If Settings is already open, launching it again brings that window forward.

Back up your profile privately. If Watchdog shows dry-run defaults after a read error, review the devices and actions, then select **Apply** to repair the profile. Watchdog keeps a recovery copy of the unreadable file. If you see **Older app groups unavailable**, choose your apps again before applying.

Keep settings, logs and screenshots private. They can reveal device names, app paths and commands.

---

This software is source-available under the [MIT License with Commons Clause v1.0](LICENSE).
