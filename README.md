# JAM Network Watchdog

[**Download for Windows 11**](https://github.com/JramJAM/Network-Watchdog/releases/latest) · [First check](#getting-started) · [Stop monitoring](#stop-monitoring) · [Cancel a pending shutdown](#cancel-a-pending-shutdown) · [Troubleshooting](#troubleshooting)

> [!IMPORTANT]
> **Upgrading? Back up your history before opening Settings.** Copy `%LOCALAPPDATA%\NetworkWatchdog` to a private folder outside the application. Opening Settings removes dated events older than **7 days** unless you already saved another period. [Follow the upgrade steps](#upgrade-from-an-older-copy) to replace an older Startup copy safely.

## Overview

JAM Network Watchdog records when devices on your network stop responding and when they come back. You can track both a router and a printer, for example, and have Watchdog take action only if the router stops responding.

**Open `settings.bat` first.** On the **Monitoring** tab, **Test hosts** sends a short request called a *ping* to each device. You can try it once and close Settings without starting the monitor or changing Windows Startup.

![Monitoring tab showing a successful ping to this PC and the default limit of five consecutive misses](docs/screenshots/watchdog-monitoring.png)

> [!WARNING]
> **Keep the monitor window open and minimized.** Closing it can trigger the selected actions immediately, even if every device is online. In live mode, Watchdog can lock your PC, force-close apps and shut down Windows. You could lose unsaved work. Follow the [steps to stop monitoring](#stop-monitoring) when you're done.

## System Requirements

- Windows 11 with Windows PowerShell 5.1 and .NET Framework with Windows Forms. Windows normally includes both.
- Permission to run batch files and PowerShell scripts and save files in your Windows account.
- A device that answers pings from your PC. Local network checks work without internet access.

## Installation

1. Open the [latest release on GitHub](https://github.com/JramJAM/Network-Watchdog/releases/latest).
2. Under **Assets**, download the **JAM Network Watchdog** Windows ZIP. Skip the **Source code** links.
3. In File Explorer, right-click the ZIP and choose **Extract All**. Extract into a new location. Open the `JAM Network Watchdog` folder and keep `JAM Network Watchdog.bat`, `settings.bat` and `app` together. This guide is also in `app\README.md`.
4. For a new installation, double-click **`settings.bat`**. Windows may hide the `.bat` ending. If you've used Watchdog before, follow the steps below first.

### Upgrade from an older copy

All copies under your Windows account share settings. An existing profile can already have live actions enabled. Extracting the ZIP leaves your Windows Startup copy in place.

1. Save your work. Leave any running monitor minimized. [Cancel a pending shutdown](#cancel-a-pending-shutdown) if necessary. Save any edits and close the old **Settings** window.
2. Before opening the new Settings, paste `%LOCALAPPDATA%\NetworkWatchdog` into File Explorer's address bar. If the folder exists, copy it to a private backup location. Verify that the copy includes `settings.json`, `watchdog-events.log` and `watchdog-events.log.1` if present. You can read the copied logs in Notepad. Increasing the retention period later cannot bring back deleted entries.
3. Open the new `settings.bat`. Update any shortcut to point to this file. If you see **Disable at startup**, select it and choose **Sign out later**. If you see **Enable at startup**, automatic startup is already off. If you see **Check startup**, resolve the warning before continuing.
4. If a monitor is running, save your work and sign out of Windows. Sign back in and confirm the monitor is no longer running. **Never move a launcher's files while the monitor is running.**
5. Press **Windows + R**, enter `shell:startup` and press **Enter**. Move only confirmed older Watchdog launchers (`JAM Network Watchdog.bat` or `watchdog.bat`) to a private backup folder. Even a disabled copy can be reused if you enable startup again.
6. In the new Settings, review your hosts and actions. Check **Dry run**, choose **Days to keep** on **Event history** and select **Save**. If you want monitoring at sign-in, select **Enable at startup**. Keep the old folder and backup until you've verified the new copy.

## Getting Started

### Test a device once

1. On **Monitoring**, enter `127.0.0.1` under **Monitored hosts**. Select **Test hosts** and look for `Reply from 127.0.0.1`. This checks only your own PC.
2. Replace that address with the name or IP address of a device you want to check. You can find it in the device's network settings. Enter one device per line.
3. Select **Test hosts** again. A reply means the device answered the ping. A website or other service on that device could still be down.

For a one-time check, select **Close**. If prompted, choose whether to discard unsaved edits. Select **Cancel test** to stop a test in progress. To keep checking, continue below.

### Start continuous monitoring

> [!IMPORTANT]
> The first manual start normally adds a **Windows Startup** copy, even in **Dry run**. Watchdog preserves existing copies and respects **Disable at startup**. You can [change automatic startup](#change-automatic-startup) separately.

1. On **Monitoring**, keep the devices you want to check. The default rule responds after any one device misses five pings in a row.
2. Open **Failure response**. Check **Dry run** and select **Save**. In this mode, Watchdog sends real pings and records what it would do. It won't lock your PC, close apps, schedule a shutdown or cancel one.
3. Double-click **JAM Network Watchdog.bat** once. The monitor starts minimized. Leave it running and use the [safe stopping steps](#stop-monitoring) when you're done.
4. In Settings, open **Event history** and select **Refresh**. Find the newest `Monitoring started` entry. Check the time, the words `dry run` and the host count.

If you only want to record outages, you can leave **Dry run** on indefinitely.

## How to Use

### Read the event history

Select **Event history** → **Refresh** to see up to 250 recent entries, newest at the bottom. Compare the times beside `No reply from` and `Reply restored from` to estimate how long a device was unreachable.

**Days to keep** defaults to **7**. Enter a whole number from 1 to 9,999 and select **Save** to change the view. Each day is a rolling 24 hours. Opening Settings removes older dated entries once, using your saved period. Saving, changing tabs and refreshing do not delete entries. The monitor also limits file size by keeping the current log and one previous log, so a busy monitor may retain fewer days.

New log entries use host and app numbers in the order they appeared when monitoring started. The monitor window still shows names. Older entries may contain names too.

This example shows a simulated outage and recovery. The entries marked `Dry run` show which actions Watchdog would have taken.

![Event history showing a simulated loss of replies, a dry-run shutdown countdown and recovery](docs/screenshots/watchdog-event-history.png)

The monitor window shows individual replies and countdowns. A count of `2/5` means two missed replies in a row out of five. Minimize the window after checking it.

### Choose which devices can trigger a response

On **Monitoring**, set **Consecutive misses per host**. Watchdog counts misses separately for each device. A reply resets that device's count to zero. After checking every device once, Watchdog applies your **Failure rule**.

| Failure rule | When Watchdog responds |
| --- | --- |
| **Any monitored host reaches the threshold** | One or more devices reach the limit. This is the default. |
| **All monitored hosts reach the threshold** | Every device is at the limit in the same round. |
| **Any required host reaches the threshold** | A device in **Required hosts** reaches the limit. |

To monitor a printer but respond only to a router outage, enter your router and printer under **Monitored hosts**. Choose **Any required host reaches the threshold** and copy just the router's entry into **Required hosts**. Watchdog will record missed replies from the printer without starting a response for it. Saving a different rule clears the required list.

A failure clears when all monitored devices reply in the same round. With the required-host rule, only the required devices need to reply in that round.

### Choose the actions

Open **Failure response** and keep **Dry run** checked while you choose. On a new profile, the lock and shutdown options are checked and the app list is empty. The two apps shown here are examples.

![Failure response with Dry run enabled, one sample app checked and a four-hour shutdown delay](docs/screenshots/watchdog-failure-response.png)

| Option | What happens in live mode |
| --- | --- |
| **Lock the workstation** | Windows locks immediately. You'll need to unlock it yourself. |
| **Force-close checked apps** | Watchdog tries to close every running copy with a checked file name, regardless of folder. You won't be prompted to save. |
| **Schedule a forced shutdown** | Windows starts a countdown. Shutdown can close all remaining apps, including unchecked ones. If the devices recover in time, Watchdog tries to cancel the shutdown. Check **Event history** for confirmation. |

### Choose which apps to close

1. Select **Add app...** to pick a running app or type its file name, such as `Example Player.exe`. You can also use **Browse...** to select one or more `.exe` files.
2. New entries start checked. Use **Edit...** or **Remove** to change the list. **Uncheck all** keeps the names and skips force-closing them.
3. Check only the apps you want Watchdog to close, then select **Save**. A dry run can list a checked app even when it isn't running.

### Adjust the timing

| Tab | Setting | Default | What it controls |
| --- | --- | --- | --- |
| Monitoring | Startup grace period | 5 seconds | Time for the network to connect before the first check. |
| Monitoring | Pause between hosts | 5 seconds | Wait between devices. Use 0 to check them back to back. |
| Monitoring | Normal check interval | 60 seconds | Wait after a full round. Slow replies add to the total time. |
| Failure response | Countdown check interval | 10 seconds | Wait between rounds during a real or simulated shutdown countdown. |
| Failure response | Shutdown delay | 240 minutes (4 hours) | Time before shutdown. **0 means immediate shutdown in live mode.** |

The last two settings are available when **Schedule a forced shutdown** is checked.

### Save and apply changes

**Save** stores monitoring and response changes for the next monitor start. Starting a second copy won't update a running monitor. To restart it, save your work, leave the monitor open, sign out of Windows and sign back in. Check the latest start entry in **Event history**. If monitoring didn't start automatically, run **JAM Network Watchdog.bat** once.

- **Restore defaults** turns on **Dry run**, sets the host list to `127.0.0.1` and clears the required hosts and apps. It also resets **Days to keep** to 7. Select **Close** to discard the reset or **Save** to replace your saved settings.
- Watchdog keeps settings and event history in `%LOCALAPPDATA%\NetworkWatchdog`. Keep this folder and any screenshots of your history private. They can contain device and app names.

### Change the appearance

Select the **palette** at the top right to open **Color themes**. Choose **System Default** to follow Windows or pick one of 22 built-in themes. Selecting a card saves it immediately. **Done** or **Esc** closes the picker.

![Color themes with System Default selected and a sample of light and dark choices](docs/screenshots/watchdog-themes.png)

The adjacent **sun** shows light mode and the **moon** shows dark mode. Select it to switch modes. Switching back to the current Windows appearance resumes automatic updates. These changes apply only to Watchdog. Windows contrast themes take priority.

### Change automatic startup

Use the bottom-right button in Settings. Changes apply immediately to future Windows sign-ins without requiring **Save**. Neither choice starts or stops monitoring in your current session.

- **Enable at startup** makes Watchdog start when you next sign in. It reuses a recognized Startup copy or installs one if missing. If you have an older copy, [upgrade it first](#upgrade-from-an-older-copy).
- **Disable at startup** prevents future automatic starts. Choose **Sign out later** to stay signed in. You can still start the monitor manually without turning automatic startup back on.
- If the button says **Check startup**, [open your Windows Startup folder](https://support.microsoft.com/en-us/windows/experience/startup-boot/configure-startup-applications-in-windows) and check the files and permissions. Leave unfamiliar files alone. Select **Check startup** to retry.

### Enable live actions

With **Schedule a forced shutdown** enabled, starting live monitoring also tries to cancel any pending Windows shutdown, including one scheduled by another program.

1. Review your dry-run results, save your work and [stop monitoring](#stop-monitoring).
2. Open **`settings.bat`** → **Failure response**. Review every checked action, app and delay. Clear **Dry run** only when you're ready, then select **Save**.
3. Start **JAM Network Watchdog.bat**. Check the latest `Monitoring started` entry for `live`.

### Stop monitoring

**Leave the monitor window open and minimized.** Closing the window can trigger your failure response. Disabling startup alone leaves the current monitor running until you sign out.

1. [Cancel a pending shutdown](#cancel-a-pending-shutdown) if needed. Save your work in every app, including Settings.
2. Open `settings.bat`. Select **Disable at startup**. If **Enable at startup** is already shown, skip to signing out through the Windows Start menu.
3. **Sign out later** is the default. Choose it to finish your work first. **Sign out now** asks Windows to close your session, including other apps. If you have unsaved edits in Settings, save them before signing out.
4. Sign out through Windows if you chose to wait. Sign back in and check that the monitor stays closed.

### Cancel a pending shutdown

While the countdown is still running, open a new **Command Prompt**, type `shutdown.exe /a` and press **Enter**. Check the Windows response. This [Windows command](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/shutdown) affects any pending shutdown on the PC. Saving settings won't cancel one.

Watchdog's own countdown can continue after Windows cancels the shutdown. If the devices stay offline, check whether monitoring has stopped at the original deadline.

## Troubleshooting

| Problem | What to try |
| --- | --- |
| Settings won't open | Extract the whole ZIP again. Keep both launchers beside `app`. If Settings is already open, launching it again brings that window forward. On a managed PC, check whether scripts are allowed. |
| A device shows **No reply** | Wake it and test its current IP address. Some devices block pings even when they're working. |
| Settings rejects the list | Use one name or IP address per line. Remove duplicates, commas and web addresses. Include each required device in **Monitored hosts**. |
| Failures happen just after sign-in | Increase **Startup grace period** or allow more consecutive misses. |
| The **All** rule never triggers | Remove `127.0.0.1` from the list. Your own PC can keep answering during a network outage. |
| Event history is empty | **Test hosts** doesn't create history. Check that the monitor is running and select **Refresh**. |
| A change has no effect | [Restart after saving](#save-and-apply-changes). If Settings warns about an older Startup copy, [replace the old copy safely](#upgrade-from-an-older-copy). If another copy changed your settings, keep a record of unsaved edits and reopen Settings. |
| The monitor reopened and took action | Look for `Worker exited unexpectedly` in **Event history**. Closing the monitor can restart it with the latest saved settings and skip the wait for missed replies. |
| **Saved settings could not be read** | Watchdog shows dry-run defaults. Saving a repair creates a local recovery copy. Keep a private backup of `settings.json` too. Re-enter your devices and apps, review the actions, save and reopen Settings to verify them. |
| **Older app groups unavailable** | Watchdog switches to dry run. Choose the apps again, check your hosts and save the updated list. |
| An app stayed open | Check for `live` in the latest start entry. Compare the checked file name with **Task Manager** → **Details** and look for errors in **Event history**. |

## License

Copyright (C) 2026 JramJAM

JAM Network Watchdog is source-available under [MIT + Commons Clause](LICENSE). The MIT License is subject to the Commons Clause v1.0.

You can use the software personally or within a business, study and modify the source, and freely share original or modified copies, including forks and derivative works. Include the copyright, MIT permission notice and Commons Clause notice with copies or substantial portions of the software.

You may not sell the software as defined by the [Commons Clause](https://commonsclause.com/). This includes charging others for a product or service whose value comes entirely or substantially from the software's functionality. The software comes without warranty.

Earlier versions remain subject to the terms under which you received them.

The portable ZIP includes the license in `app/LICENSE`. The two batch files and the PowerShell and C# files in `app/` are the source code that runs the application. For the complete project, including build scripts and tests, open the [releases page](https://github.com/JramJAM/Network-Watchdog/releases) and select **Source code (zip)** under the release that matches your download.
