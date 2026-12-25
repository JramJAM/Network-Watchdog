# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Capture only this process's Settings client area, never the desktop.
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SettingsCapture {
    [DllImport("user32.dll")]
    public static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);
}
'@
$root = Split-Path -Parent $PSScriptRoot
$editor = Join-Path $root 'src\watchdog-settings.ps1'
$outputFolder = Get-Item -LiteralPath $OutputDirectory
if (!$outputFolder.PSIsContainer -or (Get-ChildItem -LiteralPath $outputFolder.FullName -Force)) {
    throw 'Choose an empty output directory. Review each capture before adding it to the manual.'
}
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$sandboxName = 'JAM-Watchdog-capture-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $sandboxName
$original = $env:LOCALAPPDATA
$capture = @{ Step = 0; Error = $null; Ticks = 0 }
$probe = [Windows.Forms.Timer]@{ Interval = 350 }
function Save-SettingsView([string]$file) {
    if ($form.HorizontalScroll.Visible -or $form.VerticalScroll.Visible) { throw 'Use a screen large enough for the whole form.' }
    $form.Refresh()
    $bitmap = [Drawing.Bitmap]::new($form.ClientSize.Width, $form.ClientSize.Height)
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try {
            $dc = $graphics.GetHdc()
            try {
                if (![SettingsCapture]::PrintWindow($form.Handle, $dc, 3)) { throw 'Cannot capture this window.' }
            } finally { $graphics.ReleaseHdc($dc) }
        } finally { $graphics.Dispose() }
        $bitmap.Save((Join-Path $outputFolder.FullName $file), [Drawing.Imaging.ImageFormat]::Png)
    } finally { $bitmap.Dispose() }
}
$probe.Add_Tick({
    try {
        $capture.Ticks++
        if ($capture.Ticks -gt 50 -or $watchdogDirectory -ne (Join-Path $sandbox 'NetworkWatchdog') -or
            !$dryRun.Checked -or $hostBox.Text -ne '127.0.0.1') { throw 'Unexpected capture state.' }
        switch ($capture.Step) {
            0 { $testButton.PerformClick() }
            1 {
                if ($timer.Enabled) { return }
                if ($testOutput.Text -notmatch 'Reply from 127\.0\.0\.1') { throw 'Loopback check failed.' }
                Save-SettingsView 'windows-monitoring.png'
                $tabs.SelectedTab = $response
            }
            2 {
                Save-SettingsView 'windows-failure-response.png'
                $tabs.SelectedTab = $recovery
            }
            3 {
                if (!$SkipStartupCheck -or $startupOptions.KeyPath -or
                    $startupOptions.Folder -ne (Join-Path $sandbox 'Startup')) { throw 'Unsafe Startup path.' }
                $apply.PerformClick()
                if (!$startupButton.Enabled) { throw 'Isolated Apply failed.' }
                Save-SettingsView 'windows-recovery-response.png'
                $tabs.SelectedTab = $history
            }
            4 {
                $startupButton.PerformClick()
                if ($startupButton.Enabled) { throw 'Isolated Disable failed.' }
                Save-SettingsView 'windows-event-history.png'
                $probe.Stop()
                # The capture timer predates the editor's per-monitor DPI context.
                $priorContext = [WatchdogAppearance.NativeTheme]::SetThreadDpiAwarenessContext([IntPtr]::new(-4))
                $galleryTimer = [Windows.Forms.Timer]@{ Interval = 400 }
                $capture.Resized = $false
                $galleryTimer.Add_Tick({
                    $tickContext = [WatchdogAppearance.NativeTheme]::SetThreadDpiAwarenessContext([IntPtr]::new(-4))
                    $popup = [Windows.Forms.Application]::OpenForms['ThemePicker']
                    try {
                        if (!$popup) { throw 'Missing gallery.' }
                        $form = $popup
                        if (!$capture.Resized) {
                            $scale = $popup.Font.Size / (40 / 3)
                            $popup.ClientSize = [Drawing.Size]::new([int](760*$scale), [int](440*$scale))
                            $capture.Resized = $true
                            return
                        }
                        $galleryTimer.Stop()
                        if (!$popup.ClientRectangle.Contains($popup.Controls['DoneTheme'].Bounds)) {
                            throw 'Theme picker footer missing.'
                        }
                        Save-SettingsView 'windows-color-themes.png'
                    } catch { $capture.Error = $_; $galleryTimer.Stop() }
                    finally {
                        [void][WatchdogAppearance.NativeTheme]::SetThreadDpiAwarenessContext($tickContext)
                        if (!$galleryTimer.Enabled -and $popup) { $popup.Close() }
                    }
                })
                try { $galleryTimer.Start(); $paletteButton.PerformClick() }
                finally {
                    $galleryTimer.Dispose()
                    [void][WatchdogAppearance.NativeTheme]::SetThreadDpiAwarenessContext($priorContext)
                }
                $close.PerformClick()
            }
        }
        $capture.Step++
    } catch {
        $capture.Error = $_
        $probe.Stop()
        $form.Dispose()
    }
})
if (Test-Path -LiteralPath $sandbox) { throw 'Unexpected capture directory.' }
try {
    $env:LOCALAPPDATA = $sandbox
    $batch = [IO.File]::ReadAllText((Join-Path $root 'JAM Network Watchdog.bat'))
    $block = [regex]::Match($batch, '(?ms)^# BEGIN WATCHDOG CONFIGURATION\r?\n(.*?)^# END WATCHDOG CONFIGURATION')
    . ([scriptblock]::Create($block.Groups[1].Value))
    if ($watchdogDirectory -ne (Join-Path $sandbox 'NetworkWatchdog')) { throw 'Unsafe profile path.' }
    [void][IO.Directory]::CreateDirectory($watchdogDirectory)
    [IO.File]::WriteAllText((Join-Path $watchdogDirectory 'appearance.txt'), 'Dark')
    # Show a small synthetic theme collection in the private gallery.
    $samples = @(foreach ($kind in 'light','dark') {
        $colors = if ($kind -eq 'light') { @('#FBF8EE','#24353E','#006452','#E5F4EF','#53756B') }
            else { @('#162236','#F3F6FC','#99CEFF','#263C59','#A3B9CE') }
        [ordered]@{
            schemaVersion = 2; id = "example-$kind"; name = "Example $kind"
            description = 'Imported sample theme.'; appearance = $kind
            swatches = [ordered]@{ bg=$colors[0]; fg=$colors[1]; action=$colors[2]; field=$colors[3]; border=$colors[4] }
            roles = @{
                appBackground='bg'; surface='bg'; primaryText='fg'; secondaryText='fg'; selectedBorder='action'
                controlBorder='border'; inputBackground='field'; inputText='fg'; primaryAction='action'; onPrimaryAction='bg'
                focusIndicator='action'; disabledText='fg'; selectedBackground='action'; selectedForeground='bg'
                primaryHover='action'; onPrimaryHover='bg'; primaryPressed='bg'; onPrimaryPressed='action'
            }
        }
    })
    [IO.File]::WriteAllText((Join-Path $watchdogDirectory 'themes.local.json'),
        (ConvertTo-Json -InputObject @{schemaVersion=2; themes=$samples} -Depth 6))
    $example = Read-WatchdogSettings
    $example.CLOSE_APPS = @(@{ Image = 'Example Player.exe'; Enabled = $true }, @{ Image = 'Example Editor.exe'; Enabled = $false })
    $example.RECOVERY_APPS = @(
        @{ Value = 'C:\Tools\Status Board.exe'; Enabled = $true }
        @{ Value = 'C:\Tools\Connection Report.exe'; Enabled = $false }
    )
    $example.RECOVERY_COMMANDS = @(@{ Value = 'echo All hosts are back online'; Enabled = $true })
    [IO.File]::WriteAllText($settingsPath, ($example | ConvertTo-Json -Depth 4))
    # Generate the history through the real event writer with simulated replies.
    $code = [scriptblock]::Create(($batch -split '(?m)^:embedded_supervisor\r?\n',2)[1])
    foreach ($functionName in 'Initialize-WatchdogWorker','Write-WatchdogEvent','Get-WatchdogCheck',
        'Invoke-WatchdogCheckStep','Invoke-WatchdogResponse','Invoke-WatchdogRecovery','Exit-WatchdogGate','Assert-WatchdogWorker') {
        $definition = $code.Ast.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
        }, $false)
        . ([scriptblock]::Create($definition.Extent.Text))
    }
    function Test-WatchdogReply { $replyReceived }
    function Start-WatchdogRecoveryAction { throw 'Unexpected recovery launch.' }
    function Invoke-WatchdogCommand { throw 'Unexpected command.' }
    function Start-Process { throw 'Unexpected process launch.' }
    function Stop-Process { throw 'Unexpected process operation.' }
    $workerProcess = @{ HasExited = $false }
    $state = Initialize-WatchdogWorker interrupted
    if (!$state.Settings.DRY_RUN) { throw 'Dry run required.' }
    $replyReceived = $false
    for ($i = 0; $i -lt $example.MAX_FAILS; $i++) { $null = Invoke-WatchdogCheckStep $state supervised }
    $replyReceived = $true
    $null = Invoke-WatchdogCheckStep $state supervised
    $probe.Start()
    . $editor -SkipStartupCheck
    if ($capture.Error) { throw $capture.Error }
    if ($capture.Step -ne 5) { throw 'Capture interrupted.' }
} finally {
    $env:LOCALAPPDATA = $original
    $probe.Dispose()
    if (Test-Path -LiteralPath $sandbox) {
        $folder = Get-Item -LiteralPath $sandbox -Force
        if ($folder.FullName -ne [IO.Path]::Combine($temp, $sandboxName) -or
            ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected capture directory.' }
        Remove-Item -LiteralPath $folder.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Capture directory remains.' }
    }
}
