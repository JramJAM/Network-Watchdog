# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Exercise both entry points of this checkout or its freshly extracted package.
param([string]$PortableFolder)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -ReferencedAssemblies Accessibility -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using Accessibility;
public static class WatchdogAccessible {
    // A Windows input indicator can be the process's first visible window.
    // Match both the caption and our test PID for automation and dismissal.
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string type, string title);
    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr hwnd, out int pid);
    [DllImport("user32.dll")]
    static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")]
    static extern bool PostMessage(IntPtr hwnd, int msg, IntPtr w, IntPtr l);
    public static IntPtr Editor(int expected, bool close) {
        IntPtr hwnd = IntPtr.Zero;
        while ((hwnd = FindWindowEx(IntPtr.Zero, hwnd, null, "JAM Network Watchdog Settings")) != IntPtr.Zero) {
            int pid;
            GetWindowThreadProcessId(hwnd, out pid);
            if (pid != expected || !IsWindowVisible(hwnd)) continue;
            if (close) PostMessage(hwnd, 0x10, IntPtr.Zero, IntPtr.Zero);
            break;
        }
        return hwnd;
    }
    [DllImport("oleacc.dll")]
    private static extern int AccessibleObjectFromWindow(IntPtr hwnd, uint id, ref Guid iid,
        [MarshalAs(UnmanagedType.Interface)] out IAccessible client);
    public static void CheckApply(IntPtr hwnd, bool invoke) {
        Guid iid = typeof(IAccessible).GUID;
        IAccessible client;
        Marshal.ThrowExceptionForHR(AccessibleObjectFromWindow(hwnd, 0xfffffffc, ref iid, out client));
        try {
            if (client.get_accName(0) != "Apply" || (int)client.get_accRole(0) != 43)
                throw new InvalidOperationException("Missing accessible Apply button.");
            if (invoke) client.accDoDefaultAction(0);
        } finally { Marshal.ReleaseComObject(client); }
    }
}
'@
$root = Split-Path -Parent $PSScriptRoot
$product = 'JAM Network Watchdog'
$folder = if ($PortableFolder) { (Get-Item -LiteralPath $PortableFolder).FullName } else { $root }
$scripts = Join-Path $folder $(if ($PortableFolder) { 'app' } else { 'src' })
$editor = Join-Path $scripts 'watchdog-settings.ps1'
$launcher = Join-Path $folder $(if ($PortableFolder) { 'settings.bat' } else { "$product Settings.bat" })
$monitor = Join-Path $folder "$product.bat"
foreach ($shared in 'watchdog-editor.ps1','watchdog-history.cs') {
    if ([IO.File]::ReadAllText((Join-Path $scripts $shared)) -cne
        [IO.File]::ReadAllText((Join-Path $root "src\$shared"))) {
        throw 'The test package has a different shared editor or history model.'
    }
}
$text = [IO.File]::ReadAllText($monitor)
if (!$text.Contains('if /i "%~1"=="--check" set "WATCHDOG_CHECK_ONLY=1"') -or
    !$text.Contains('if (!$checkOnly)') -or
    $text -cne [IO.File]::ReadAllText((Join-Path $root "$product.bat")) -or
    [IO.File]::ReadAllText($editor) -cne [IO.File]::ReadAllText((Join-Path $root 'src\watchdog-settings.ps1')) -or
    [IO.File]::ReadAllText((Join-Path $scripts 'watchdog-theme.cs')) -cne
        [IO.File]::ReadAllText((Join-Path $root 'src\watchdog-theme.cs')) -or
    [IO.File]::ReadAllText((Join-Path $scripts 'watchdog-startup.ps1')) -cne
        [IO.File]::ReadAllText((Join-Path $root 'src\watchdog-startup.ps1')) -or
    [IO.File]::ReadAllText($launcher) -cne [IO.File]::ReadAllText((Join-Path $root "$product Settings.bat"))) {
    throw 'Use this reviewed checkout or its matching package only. Older launchers start real monitoring.'
}
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name = 'JAM-Watchdog-launch-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $name
$startupCopy = Join-Path $sandbox "Startup\$product.bat"
$original = $env:LOCALAPPDATA
$envBefore = $env:WATCHDOG_TEST_LAUNCHER

function Open-TestEditor {
    $env:WATCHDOG_TEST_LAUNCHER = $launcher
    $argsLine = '/d /v:off /c ""%WATCHDOG_TEST_LAUNCHER%""'
    $shell = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -WindowStyle Hidden -PassThru -ArgumentList $argsLine
    try {
        if (!$shell.WaitForExit(8000) -or $shell.ExitCode -ne 0) { throw 'Settings launcher failed.' }
        $child = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' AND ParentProcessId=$($shell.Id)" |
            Where-Object { $_.CommandLine.EndsWith(('"' + $editor + '"'), [StringComparison]::OrdinalIgnoreCase) }
        if (@($child).Count -ne 1) { throw 'Could not verify the Settings child process.' }
        $candidate = [Diagnostics.Process]::GetProcessById($child.ProcessId)
        # Retain a handle while the short-lived second instance is still alive.
        [void]$candidate.Handle
        $candidate
    } finally { $shell.Dispose() }
}
function Wait-TestEditor($process) {
    # Framework compilation and desktop activation can be queued on busy hosts.
    for ($i=0; $i -lt 600; $i++) {
        $process.Refresh()
        if ($process.HasExited) { break }
        $handle = [WatchdogAccessible]::Editor($process.Id, $false)
        if ($handle -ne [IntPtr]::Zero) {
            return [Windows.Automation.AutomationElement]::FromHandle($handle)
        }
        Start-Sleep -Milliseconds 150
    }
    throw 'The Settings window did not open.'
}
function Get-TestApply($window, $process) {
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, 'Apply')
    $button = $window.FindFirst([Windows.Automation.TreeScope]::Descendants, $condition)
    if (!$button -or !$button.Current.IsEnabled -or $button.Current.ProcessId -ne $process.Id) {
        throw 'The test editor has no accessible Apply button.'
    }
    if ($button.Current.ControlType -ne [Windows.Automation.ControlType]::Button) {
        [WatchdogAccessible]::CheckApply([IntPtr]::new($button.Current.NativeWindowHandle), $false)
    }
    return $button
}
# A real Settings batch launch can see the real Startup folder. Never invoke Apply on that window.
$isolatedArguments = '-NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File "' + $editor + '" -SkipStartupCheck'
function Open-IsolatedEditor {
    if ($env:LOCALAPPDATA -cne $sandbox) { throw 'Expected a disposable editor profile.' }
    # Suppress only the console. SW_HIDE can hide the WinForms window too.
    $info = [Diagnostics.ProcessStartInfo]@{
        FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        Arguments = $isolatedArguments
        UseShellExecute = $false
        CreateNoWindow = $true
    }
    [Diagnostics.Process]::Start($info)
}
function Invoke-IsolatedApply($window, $process) {
    $button = Get-TestApply $window $process
    $child = Get-CimInstance Win32_Process -Filter "Name='powershell.exe' AND ProcessId=$($process.Id) AND ParentProcessId=$PID"
    if (!$child -or !$child.CommandLine.TrimEnd().EndsWith($isolatedArguments, [StringComparison]::OrdinalIgnoreCase) -or
        $process.HasExited -or $env:LOCALAPPDATA -cne $sandbox) { throw 'Refusing to invoke Apply outside the isolated editor.' }
    # Some Framework clients expose only a native handle for WinForms.
    # Verify and invoke the accessible push button through MSAA there.
    $invoke = $null
    if ($button.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern, [ref]$invoke)) {
        $invoke.Invoke()
    } else { [WatchdogAccessible]::CheckApply([IntPtr]::new($button.Current.NativeWindowHandle), $true) }
    for ($i=0; $i -lt 50 -and ![IO.File]::Exists($startupCopy); $i++) { Start-Sleep -Milliseconds 100 }
    if ([IO.File]::ReadAllText($startupCopy) -cne $text) { throw 'Apply did not install the current isolated launcher.' }
}
function Close-TestEditor($process) {
    if (!$process) { return }
    try {
        if (!$process.HasExited) {
            # A slow launch can time out before a window exists. Retain this
            # exact process handle and wait for its editor before requesting exit.
            for ($i=0; $i -lt 300 -and !$process.HasExited; $i++) {
                if ([WatchdogAccessible]::Editor($process.Id, $true) -ne [IntPtr]::Zero) { break }
                [void]$process.WaitForExit(100)
            }
            if (!$process.WaitForExit(30000)) { throw 'The test editor did not close.' }
        }
    } finally { $process.Dispose() }
}
if (Test-Path -LiteralPath $sandbox) { throw 'Unexpected existing test directory.' }
try {
    [void][IO.Directory]::CreateDirectory($sandbox)
    $env:LOCALAPPDATA = $sandbox
    $fixture = Join-Path $sandbox 'NetworkWatchdog\settings.json'
    $result = & $monitor --check
    if ($LASTEXITCODE -or $result -notlike 'PASS:*') { throw 'The isolated monitor failed.' }
    if (Test-Path -LiteralPath $fixture) { throw 'Monitor check changed the profile.' }
    $first = Open-TestEditor
    try {
        $window = Wait-TestEditor $first
        [void](Get-TestApply $window $first)
        $events = Join-Path $sandbox 'NetworkWatchdog\watchdog-events.log'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $events))
        $expired = '2000-01-01 00:00:00 +00:00  Old sample'
        [IO.File]::WriteAllText($events, $expired)
        $second = Open-TestEditor
        try {
            if (!$second.WaitForExit(90000) -or $second.ExitCode -ne 0 -or $first.HasExited) {
                throw "The duplicate editor did not hand off. Exit code $($second.ExitCode), first closed $($first.HasExited)."
            }
        } finally { Close-TestEditor $second }
        if ([IO.File]::ReadAllText($events) -cne $expired -or [IO.File]::Exists($fixture)) {
            throw 'Duplicate launch repeated cleanup or wrote settings.'
        }
    } finally { Close-TestEditor $first }
    $isolated = Open-IsolatedEditor
    try {
        $window = Wait-TestEditor $isolated
        [IO.File]::WriteAllText($events, $expired)
        Invoke-IsolatedApply $window $isolated
        for ($i=0; $i -lt 50 -and ![IO.File]::Exists($fixture); $i++) { Start-Sleep -Milliseconds 100 }
        $stored = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($fixture))
        if ($stored.HISTORY_DAYS -ne 7 -or !$stored.DRY_RUN -or $stored.TARGETS -ne '127.0.0.1' -or $stored.CLOSE_APPS.Count -or
            $stored.RECOVERY_APPS -isnot [array] -or $stored.RECOVERY_APPS.Count -or
            $stored.RECOVERY_COMMANDS -isnot [array] -or $stored.RECOVERY_COMMANDS.Count) {
            throw 'Unexpected clean profile.'
        }
    } finally { Close-TestEditor $isolated }
    # The next opening must use the saved duration, not the default.
    $stored.HISTORY_DAYS = 3
    # Round-trip singleton lists from both response tabs through a new Settings process in dry run.
    $appPath = Join-Path $sandbox 'Sample app.exe'
    $stored.CLOSE_APPS = @(@{ Image = 'Example failure.exe'; Enabled = $true })
    $stored.RECOVERY_APPS = @(@{ Value = $appPath; Enabled = $false })
    $stored.RECOVERY_COMMANDS = @(@{ Value = 'echo "Recovery fixture"'; Enabled = $true })
    [IO.File]::WriteAllText($fixture, ($stored | ConvertTo-Json -Depth 5 -Compress))
    if ([IO.File]::ReadAllText($events) -cne $expired) { throw 'Apply repeated cleanup.' }
    $format = 'yyyy-MM-dd HH:mm:ss zzz'
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $old = [DateTimeOffset]::Now.AddDays(-4).ToString($format,$culture) + '  Expired'
    $keep = [DateTimeOffset]::Now.AddDays(-2).ToString($format,$culture) + '  Retained'
    [IO.File]::WriteAllLines($events, [string[]]@($old,$keep))
    # Removing the simulated copy must allow Apply to reinstall it without any edits.
    [IO.File]::Delete($startupCopy)
    $reopened = Open-IsolatedEditor
    try {
        $window = Wait-TestEditor $reopened
        $loaded = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,
            'Loaded saved settings from this Windows account. All copies share them.')
        if (!$window.FindFirst([Windows.Automation.TreeScope]::Descendants, $loaded)) { throw 'Profile did not reopen.' }
        $before = [IO.File]::ReadAllText($fixture)
        Invoke-IsolatedApply $window $reopened
        for ($i=0; $i -lt 50 -and [IO.File]::ReadAllText($fixture) -ceq $before; $i++) { Start-Sleep -Milliseconds 100 }
        $updated = [IO.File]::ReadAllText($fixture)
        $again = ConvertFrom-Json -InputObject $updated
        if ($updated -ceq $before -or !$again.DRY_RUN -or $again.HISTORY_DAYS -ne 3 -or
            $again.CLOSE_APPS.Count -ne 1 -or !$again.CLOSE_APPS[0].Enabled -or
            $again.CLOSE_APPS[0].Image -cne 'Example failure.exe' -or $again.RECOVERY_APPS.Count -ne 1 -or
            $again.RECOVERY_APPS[0].Value -cne $appPath -or $again.RECOVERY_APPS[0].Enabled -or
            $again.RECOVERY_COMMANDS.Count -ne 1 -or !$again.RECOVERY_COMMANDS[0].Enabled -or
            $again.RECOVERY_COMMANDS[0].Value -cne 'echo "Recovery fixture"') { throw 'Reopening lost applied settings.' }
        if (([IO.File]::ReadAllLines($events) -join '|') -cne $keep) {
            throw 'Reopened Settings did not clean the saved three-day range.'
        }
    } finally { Close-TestEditor $reopened }
} finally {
    $env:LOCALAPPDATA = $original
    $env:WATCHDOG_TEST_LAUNCHER = $envBefore
    if (Test-Path -LiteralPath $sandbox) {
        $item = Get-Item -LiteralPath $sandbox -Force
        if ($item.FullName -ne [IO.Path]::Combine($temp,$name) -or
            ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected launch directory.' }
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Launch test directory remains.' }
    }
}
'PASS: both batch entry points, loopback check, editor handoff, isolated Apply, Startup install, both responses, reopen and exit.'
$options = if ($PortableFolder) { @('-PortableFolder', $folder) } else { @() }
& powershell.exe -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Header.ps1') @options
if ($LASTEXITCODE) { throw 'Header check failed.' }
