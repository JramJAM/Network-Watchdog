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
    [DllImport("oleacc.dll")]
    private static extern int AccessibleObjectFromWindow(IntPtr hwnd, uint id, ref Guid iid,
        [MarshalAs(UnmanagedType.Interface)] out IAccessible client);
    public static void InvokeSave(IntPtr hwnd) {
        Guid iid = typeof(IAccessible).GUID;
        IAccessible client;
        Marshal.ThrowExceptionForHR(AccessibleObjectFromWindow(hwnd, 0xfffffffc, ref iid, out client));
        try {
            if (client.get_accName(0) != "Save" || (int)client.get_accRole(0) != 43)
                throw new InvalidOperationException("Missing accessible Save button.");
            client.accDoDefaultAction(0);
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
$text = [IO.File]::ReadAllText($monitor)
if (!$text.Contains('if /i "%~1"=="--check" set "WATCHDOG_CHECK_ONLY=1"') -or
    !$text.Contains('if (!$checkOnly)') -or
    $text -cne [IO.File]::ReadAllText((Join-Path $root "$product.bat")) -or
    [IO.File]::ReadAllText($launcher) -cne [IO.File]::ReadAllText((Join-Path $root "$product Settings.bat"))) {
    throw 'Use this reviewed checkout or its matching package only. Older launchers start real monitoring.'
}
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$name = 'JAM-Watchdog-launch-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $name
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
    for ($i=0; $i -lt 100; $i++) {
        $process.Refresh()
        if ($process.HasExited) { break }
        if ($process.MainWindowTitle -eq "$product Settings") {
            return [Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
        }
        Start-Sleep -Milliseconds 150
    }
    throw 'The Settings window did not open.'
}
function Invoke-TestSave($window) {
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, 'Save')
    $saveControl = $window.FindFirst([Windows.Automation.TreeScope]::Descendants, $condition)
    # Some Framework clients expose only a native handle for WinForms.
    # Verify and invoke the accessible push button through MSAA there.
    $invoke = $null
    if ($saveControl.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern, [ref]$invoke)) {
        $invoke.Invoke()
    } else { [WatchdogAccessible]::InvokeSave([IntPtr]::new($saveControl.Current.NativeWindowHandle)) }
}
function Close-TestEditor($process) {
    if (!$process) { return }
    try {
        if (!$process.HasExited) {
            [void]$process.CloseMainWindow()
            if (!$process.WaitForExit(8000)) { throw 'The test editor did not close.' }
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
        $events = Join-Path $sandbox 'NetworkWatchdog\watchdog-events.log'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $events))
        $expired = '2000-01-01 00:00:00 +00:00  Old sample'
        [IO.File]::WriteAllText($events, $expired)
        $second = Open-TestEditor
        try {
            if (!$second.WaitForExit(10000) -or $second.ExitCode -ne 0 -or $first.HasExited) {
                throw "The duplicate editor did not hand off. Exit code $($second.ExitCode), first closed $($first.HasExited)."
            }
        } finally { Close-TestEditor $second }
        Invoke-TestSave $window
        for ($i=0; $i -lt 50 -and ![IO.File]::Exists($fixture); $i++) { Start-Sleep -Milliseconds 100 }
        $stored = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($fixture))
        if ($stored.HISTORY_DAYS -ne 7 -or !$stored.DRY_RUN -or $stored.TARGETS -ne '127.0.0.1' -or $stored.CLOSE_APPS.Count -or
            $stored.RECOVERY_APPS -isnot [array] -or $stored.RECOVERY_APPS.Count -or
            $stored.RECOVERY_COMMANDS -isnot [array] -or $stored.RECOVERY_COMMANDS.Count) {
            throw 'Unexpected clean profile.'
        }
    } finally { Close-TestEditor $first }
    # The next opening must use the saved duration, not the default.
    $stored.HISTORY_DAYS = 3
    # Round-trip singleton lists through a new Settings process in dry run.
    $appPath = Join-Path $sandbox 'Sample app.exe'
    $stored.RECOVERY_APPS = @(@{ Value = $appPath; Enabled = $false })
    $stored.RECOVERY_COMMANDS = @(@{ Value = 'echo "Recovery fixture"'; Enabled = $true })
    [IO.File]::WriteAllText($fixture, ($stored | ConvertTo-Json -Depth 5 -Compress))
    if ([IO.File]::ReadAllText($events) -cne $expired) { throw 'Duplicate launch or Save repeated cleanup.' }
    $format = 'yyyy-MM-dd HH:mm:ss zzz'
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $old = [DateTimeOffset]::Now.AddDays(-4).ToString($format,$culture) + '  Expired'
    $keep = [DateTimeOffset]::Now.AddDays(-2).ToString($format,$culture) + '  Retained'
    [IO.File]::WriteAllLines($events, [string[]]@($old,$keep))
    $reopened = Open-TestEditor
    try {
        $window = Wait-TestEditor $reopened
        $loaded = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,
            'Loaded saved settings from this Windows account. All copies share them.')
        if (!$window.FindFirst([Windows.Automation.TreeScope]::Descendants, $loaded)) { throw 'Profile did not reopen.' }
        $before = [IO.File]::ReadAllText($fixture)
        Invoke-TestSave $window
        for ($i=0; $i -lt 50 -and [IO.File]::ReadAllText($fixture) -ceq $before; $i++) { Start-Sleep -Milliseconds 100 }
        $updated = [IO.File]::ReadAllText($fixture)
        $again = ConvertFrom-Json -InputObject $updated
        if ($updated -ceq $before -or !$again.DRY_RUN -or $again.RECOVERY_APPS.Count -ne 1 -or
            $again.RECOVERY_APPS[0].Value -cne $appPath -or $again.RECOVERY_APPS[0].Enabled -or
            $again.RECOVERY_COMMANDS.Count -ne 1 -or !$again.RECOVERY_COMMANDS[0].Enabled -or
            $again.RECOVERY_COMMANDS[0].Value -cne 'echo "Recovery fixture"') { throw 'Reopening lost recovery settings.' }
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
'PASS: both batch entry points, loopback check, editor handoff, accessible save, recovery actions, reopen and exit.'
