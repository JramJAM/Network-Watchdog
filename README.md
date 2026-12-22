# JAM Network Watchdog

## Overview

JAM Network Watchdog checks whether devices on your network are reachable. If your printer keeps disappearing, watch it alongside your router. The event history shows when each device stopped answering and when it came back. You can see whether both dropped out together.

Leave **Dry run** on to keep a record without locking your computer, closing apps or shutting down. You can also test a device once without starting the monitor.

New here? [Check the requirements](#system-requirements) and [install Watchdog](#installation). This guide covers the published Windows and Linux downloads. The screenshots use sample data.

**Used Watchdog before?** [Back up your history before opening Settings](#upgrade-or-move-watchdog). Opening Settings deletes dated events older than your saved limit, seven days by default. An existing profile may already have live actions enabled.

**Windows users** — Leave the monitor window minimized. Closing it can trigger the selected actions immediately, even if every device is online. You could lose unsaved work. [Stop monitoring safely](#stop-monitoring) or [cancel a pending shutdown](#cancel-a-pending-shutdown).

## Getting Started

1. Open **Settings**. On Windows, double-click **`settings.bat`**. On Linux, open a terminal in the extracted folder and run `./"JAM Network Watchdog"`.
2. On **Monitoring**, leave `127.0.0.1` in **Monitored hosts** and select **Test hosts**. Look for `Reply from 127.0.0.1`. This address points back to your own computer, so the test works even without a network connection.
3. Replace `127.0.0.1` with the name or IP address from your device’s network settings. Add other devices one per line. Select **Test hosts** again.
4. Check for a reply from each device. If one is missing, [check the address and connection](#a-device-fails-the-test) before relying on the monitor.

![Windows Monitoring tab with a successful reply from 127.0.0.1 under Host test results](docs/screenshots/watchdog-monitoring.png)

Each test sends a short request called a *ping*. A reply tells you the device answered. A printer can still be out of paper, or a website on a reachable server can still be down.

Choose **Cancel test** to stop a test in progress. For a one-time check, choose **Close** and discard any edits you don’t want to keep. **Test hosts** leaves automatic startup and event history unchanged.

## How to Use

### Start monitoring in dry run

1. On **Monitoring**, check your device list. The default rule responds when any one device misses five pings in a row.
2. Open **Failure response**, check **Dry run** and select **Save**. Watchdog will send real pings and record what it would do. You can leave this setting on indefinitely.
3. Start the monitor using the instructions for your system below.
4. Open **Event history** and select **Refresh**. Find the latest `Monitoring started` entry. Check the time, the words `dry run` and the number of hosts.

**Windows** — Starting the monitor normally adds a copy to Windows Startup, even in dry run. If you’ve disabled startup, Watchdog respects that choice. Double-click **`JAM Network Watchdog.bat`** once and leave the monitor minimized. You can close **Settings** separately.

**Linux** — Select **Start monitor** at the bottom of Settings. The heading changes from **Monitor stopped** to **Monitoring**. You can close Settings and return to it later. Starting automatically at sign-in is optional.

![Linux Settings after a successful test of 127.0.0.1, with Monitor stopped at the top and Start monitor at the bottom](docs/screenshots/linux-monitoring.png)

### Read the event history

Select **Event history → Refresh**. The newest entries are at the bottom. Look for `No reply from host #1` and `Reply restored from host #1`. The time between them gives you an estimate of the outage. Host and app numbers refer to the order in your lists when monitoring started.

![Event history showing a simulated outage, the actions Watchdog would take and a restored reply](docs/screenshots/watchdog-event-history.png)

In this simulated example, the device missed enough checks to trigger a response. The lines marked **Dry run** show that Watchdog would have locked the computer, closed one app and scheduled a shutdown. The device replied again before the countdown ended.

**Days to keep** starts at **7**. Enter a whole number from 1 to 9,999 and select **Save** to filter the view. Each day covers 24 hours. Watchdog shows up to 250 recent entries and removes older dated events the next time Settings opens. It keeps only the current log and one previous log, so busy systems may have fewer days of history.

### Choose which devices can trigger a response

On **Monitoring**, set **Consecutive misses per host**. Watchdog counts each device separately. One reply resets that device’s count. For example, `2/5` in the Windows monitor means two missed replies in a row with a limit of five.

Watchdog checks each device once per round, then applies the **Failure rule**.

| Failure rule | When Watchdog responds |
| --- | --- |
| **Any monitored host reaches the threshold** | At least one device reaches the limit. This is the default. |
| **All monitored hosts reach the threshold** | Every device is at the limit in the same round. |
| **Any required host reaches the threshold** | At least one device listed under **Required hosts** reaches the limit. |

Suppose your printer goes to sleep at night. To keep a record of those gaps but respond only when the router stops answering, follow these steps.

1. Enter the router and printer under **Monitored hosts**.
2. Choose **Any required host reaches the threshold**.
3. Copy just the router’s entry into **Required hosts** and select **Save**. Saving either of the other rules clears this list.

With this rule, a reply from the router clears the failure even if the printer is asleep. If you have several required devices, all of them must reply in the same round. The other two rules need replies from every monitored device in one round to clear a failure.

### Set the timing

| Setting | Default | What the monitor waits for |
| --- | --- | --- |
| **Startup grace period** | 5 seconds | Time for your network to connect before the first check |
| **Pause between hosts** | 5 seconds | Time between devices. Use 0 to check them back to back. |
| **Normal check interval** | 60 seconds | Time after a full round. Checking devices takes additional time. |
| **Countdown check interval** | 10 seconds | Time between rounds during a real or simulated shutdown countdown |
| **Shutdown delay** | 240 minutes | Four hours before shutdown. **0 means immediate shutdown in live mode.** |

The first three controls are on **Monitoring**. The last two are on **Failure response** when shutdown or power-off is selected.

### Choose what happens during an outage

Open **Failure response**. Keep **Dry run** checked while you choose. A new profile has locking and shutdown selected and an empty app list.

![Windows Failure response with Dry run on, one of two sample apps checked and a 240-minute shutdown delay](docs/screenshots/watchdog-failure-response.png)

| Action | Windows in live mode | Linux in live mode |
| --- | --- | --- |
| Lock | Locks your workstation immediately. You’ll need to unlock it. | Asks your desktop to lock the current session. |
| Close apps | Tries to force-close every matching copy without prompting you to save. | Asks eligible matching processes in your desktop session to exit. Apps can ignore the request. |
| Shut down | Schedules a forced shutdown that can close even unchecked apps. On recovery, Watchdog tries to cancel it. Check **Event history** for confirmation. | Watchdog runs its own countdown and requests power-off when it ends. Recovery cancels the countdown. Desktop permissions can prevent power-off. |

To choose apps, select **Add app** to pick a running app or enter its executable name. **Browse** lets you select files. Watchdog matches by file name across folders. On Windows include `.exe`, as in `Example Player.exe`. On Linux match the capitalization exactly. Watchdog protects shared interpreters and desktop services on Linux.

New entries start checked. Use **Edit** to change a name, **Remove** to delete an entry or **Uncheck all** to keep the list and skip closing apps. Select **Save**. A dry run can mention a checked app even if it isn’t running.

### Save changes and manage automatic startup

Choose **Save** after editing devices, timing or actions. A running monitor keeps its current settings. To apply your changes on Linux, choose **Stop monitor**, wait for **Monitor stopped**, then select **Start monitor**. On Windows, leave the monitor minimized, save your work, sign out of Windows and sign back in. Start the monitor manually if startup is off. Check the newest start entry in **Event history**.

The startup button shows what you can do next. It works separately from **Save** and leaves the current monitor alone.

- **Enable at startup** starts monitoring at your next sign-in. Windows reuses a recognized Startup copy or adds one. [Replace older copies first](#upgrade-or-move-watchdog). Linux needs a desktop that supports XDG autostart.
- **Disable at startup** prevents future automatic starts. On Windows, choose **Sign out later** if you want to keep working.
- **Check startup** means Watchdog couldn’t verify the startup setting. Check the launcher and folder permissions, then select the button to retry. Leave unfamiliar files alone.

**Restore defaults** returns the device list to `127.0.0.1`, clears required hosts and apps, enables dry run and resets history to seven days. Select **Save** to keep the reset or **Close** and discard it.

### Stop monitoring

**Windows** — Keep the monitor minimized. Closing its window can start the failure response without waiting for any missed pings.

1. [Cancel a pending shutdown](#cancel-a-pending-shutdown) if necessary. Save your work in every app.
2. Open `settings.bat`. If you see **Disable at startup**, select it and choose **Sign out later**. If you see **Enable at startup**, automatic startup is already off.
3. Sign out of Windows through the Start menu. Sign back in and check that the monitor stays closed. You can still start it manually later.

**Linux** — Open Settings, choose **Stop monitor** and confirm. Wait for **Monitor stopped**. The current check may need to finish. You can also run `./"JAM Network Watchdog" --stop` in the extracted folder and check for `Stopped` with `./"JAM Network Watchdog" --status`. Disable startup separately if you want it to stay off after sign-in.

### Cancel a pending shutdown

**Windows** — While the countdown is running, open a new **Command Prompt**, enter `shutdown.exe /a` and press **Enter**. Check the Windows response. This [Windows command](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/shutdown) can cancel a pending shutdown even if another program scheduled it. Changing Watchdog settings won’t cancel it.

Watchdog’s own timer can continue after Windows cancels the shutdown. If devices stay offline, check whether monitoring has stopped at the original deadline.

**Linux** — Select **Stop monitor** and confirm before the countdown expires. This cancels Watchdog’s own countdown. Once it sends a power-off request to the desktop, Watchdog can’t withdraw it.

### Turn on live actions

**Live actions can cause data loss.** On Windows, starting live monitoring with **Schedule a forced shutdown** selected also tries to cancel any pending Windows shutdown, even one scheduled by another program.

1. Check your dry-run history. Save your work and [stop monitoring](#stop-monitoring).
2. Open **Failure response**. Review every action, checked app and delay. Clear **Dry run** only when ready, select **Save** and confirm any prompt.
3. Start the monitor again. Look for `live` in the latest `Monitoring started` entry. On Linux, an unavailable action can prevent saving or make an existing profile start in dry run.

### Change the colors

Select the **sun or moon** to switch between light and dark. The icon shows the current mode. Matching your desktop mode resumes automatic updates. High contrast takes priority.

Select the **palette** to open **Color themes**. New installations start with **System Default**, which follows your desktop. The two extra cards below are imported examples.

![Color themes with System Default selected and two imported sample themes](docs/screenshots/theme-gallery.png)

1. Choose **Add/Remove Themes → Add from JSON**. Select one or more version 2 theme files or collections. To restore the former Windows collection, choose `app/modern-color-schemes.json` from your previous folder.
2. Select **Save changes** and choose a preview card. Watchdog saves your selection immediately. Choose **Done** or press **Esc**.
3. To remove a theme, open **Add/Remove Themes**, select it, choose **Remove selected** and save. Removing the active theme restores **System Default**. The original file stays intact.

## System Requirements

You need permission to run scripts and save files under your account. Choose devices that answer pings from your computer. Local network checks work without internet access.

- **Windows** — Windows 11 with Windows PowerShell 5.1 and .NET Framework with Windows Forms.
- **Linux** — A graphical desktop, Python 3.10 or later at `/usr/bin/python3`, PyGObject, GTK 3, iputils ping at `/usr/bin/ping` and PowerShell 7.6 for Linux with `pwsh` on your PATH.

Linux live actions require an active local graphical session with systemd-logind. Closing apps needs kernel support for PID file descriptors. Power-off requires permission without a password prompt. WSL and root sessions can’t perform live desktop actions.

## Installation

Open the [latest JAM Network Watchdog release](https://github.com/JramJAM/Network-Watchdog/releases/latest). Under **Assets**, choose the download for your system. Skip the source code archives. If you’ve used Watchdog before, [follow the upgrade steps](#upgrade-or-move-watchdog) before opening Settings.

### Windows

1. Download the **JAM Network Watchdog Windows ZIP**.
2. Right-click the ZIP and choose **Extract All**. Use a fresh folder.
3. Open the extracted **JAM Network Watchdog** folder. Keep `settings.bat`, `JAM Network Watchdog.bat` and `app` together.
4. Double-click **`settings.bat`** to open Settings. Windows may hide the `.bat` ending. The other launcher starts continuous monitoring.

### Linux

1. Download the **JAM Network Watchdog Linux TAR.GZ**.
2. Install missing dependencies. On Ubuntu, the packages include `python3`, `python3-gi`, `gir1.2-gtk-3.0` and `iputils-ping`. Install [PowerShell for Linux](https://learn.microsoft.com/en-us/powershell/scripting/install/install-powershell-on-linux) separately if needed.
3. Extract the entire archive into a new folder under your home directory. Keep the **JAM Network Watchdog** launcher beside the lowercase `app` folder.
4. Open a terminal in the folder containing the launcher and run it as your regular user.

   ```sh
   ./"JAM Network Watchdog"
   ```

Both downloads include an offline manual at `app/README.md`. For your first test, follow [Getting Started](#getting-started).

### Upgrade or move Watchdog

**Windows** — All copies under your Windows account share one profile. Extracting a new ZIP leaves the old Startup copy in place.

1. Keep any monitor minimized. [Cancel a pending shutdown](#cancel-a-pending-shutdown) if needed. Save your work and close the old **Settings** window.
2. Before opening the new Settings, paste `%LOCALAPPDATA%\NetworkWatchdog` into File Explorer’s address bar. Copy that folder to a private backup location. Verify that the backup includes `settings.json`, `watchdog-events.log` and `watchdog-events.log.1` if present. Keep the old application folder if you want its theme collection.
3. Extract the new ZIP into a fresh folder. Open its `settings.bat` and update any Settings shortcuts. Select **Disable at startup** and **Sign out later** if offered. If you see **Check startup**, resolve that warning first.
4. If monitoring was running, sign out of Windows and back in. Confirm it has stopped before moving any launchers.
5. Press **Windows+R**, enter `shell:startup` and press **Enter**. Move only confirmed older Watchdog launchers (`JAM Network Watchdog.bat` or `watchdog.bat`) to a private backup folder. Watchdog can reuse an older copy even after you disabled it.
6. Open the new Settings. Review devices and actions, check **Dry run**, set **Days to keep** on **Event history** and select **Save**. Choose **Enable at startup** if desired. Keep your backup until you’ve checked the new copy.

**Linux** — Stop monitoring and disable startup before moving the folder. Back up `~/.config/NetworkWatchdog` for settings and themes and `~/.local/share/NetworkWatchdog` for history. If you use `XDG_CONFIG_HOME` or `XDG_DATA_HOME`, look under those locations instead. Open the new copy, check your settings in dry run and enable startup again if needed.

## Troubleshooting

### A device fails the test

Wake the device and check its current IP address. Try **Test hosts** with that address. Some devices block pings even when they work normally. If Settings rejects the list, enter one name or IP address per line, remove duplicates, commas and website addresses, and include each required device in **Monitored hosts**.

### The monitor responds too soon or never responds

- For failures just after sign-in, increase **Startup grace period**. For occasional missed replies, increase **Consecutive misses per host**.
- If the **All** rule never triggers, check for `127.0.0.1` in your list. Your computer can keep answering even during a network outage.
- If the Windows monitor reopens and acts immediately, check **Event history** for `Worker exited unexpectedly`. Leave it minimized and follow [Stop monitoring](#stop-monitoring).

### History is empty or changes seem to have no effect

**Test hosts** doesn’t create history. Start the monitor and choose **Event history → Refresh**. Check **Days to keep** and the time of the latest start. [Restart the monitor after saving](#save-changes-and-manage-automatic-startup). If Windows warns about an older Startup copy, [replace it safely](#upgrade-or-move-watchdog).

If an app stayed open, check that the start entry says `live`. Compare the checked name with **Task Manager → Details** on Windows. On Linux, check capitalization and remember that an app can ignore a request to exit.

### Settings won’t open or monitoring stops with an error

- **Windows** — Extract the complete ZIP again. Check that both launchers are beside `app` and that scripts are allowed on your computer. If Settings is already open, starting it again brings that window forward.
- **Linux** — Run the launcher from a terminal. For a missing execute permission, run `chmod +x "JAM Network Watchdog"` in the extracted folder. Check the [requirements](#system-requirements), ping permissions and free space. Run `./"JAM Network Watchdog" --check` for an isolated test of your own computer.

### Watchdog can’t read saved settings

Back up your profile privately. If Watchdog shows dry-run defaults, re-enter your devices and apps, review the actions and save the repair. Watchdog keeps a recovery copy of the unreadable file. Reopen Settings to check the result. If you see **Older app groups unavailable**, choose the apps again and save the updated list.

Keep settings, logs and screenshots of your history private. They can contain device and app names.

---

This software is source-available under the [MIT License with Commons Clause v1.0](LICENSE).
