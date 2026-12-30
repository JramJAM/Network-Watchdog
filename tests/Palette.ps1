# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Open only Settings, with a private profile and no Startup check.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$root = Split-Path -Parent $PSScriptRoot
$editor = Join-Path $root 'src\watchdog-settings.ps1'
$catalog = [IO.File]::ReadAllText((Join-Path $root 'assets\JAM Themes.json')) | ConvertFrom-Json

function Assert-ThemeSelection($id) {
    $saved = if ([IO.File]::Exists($appearancePath)) { [IO.File]::ReadAllText($appearancePath) } else { 'System' }
    if ($script:preferredMode -cne $id -or $saved -cne $id) {
        throw 'Theme selection and saved preference differ.'
    }
}

function Invoke-CardKey($card, [Windows.Forms.Keys]$key) {
    # Route WM_KEYDOWN only through this dialog. No desktop input is generated.
    $message = [Windows.Forms.Message]::Create($card.Handle, 0x100, [intptr][int]$key, [intptr]::Zero)
    if (!$card.PreProcessMessage([ref]$message)) { throw "The picker did not handle $key." }
}

function Test-GalleryLayout($popup, $gallery, $cards, $done) {
    $area = [Windows.Forms.Screen]::FromControl($popup).WorkingArea
    if ($popup.Width -gt $area.Width -or $popup.Height -gt $area.Height -or
        !$popup.ClientRectangle.Contains($done.Bounds) -or $gallery.Bottom -gt $done.Top) {
        throw 'The picker or its Done button does not fit the work area.'
    }
    $scale = $popup.Font.Size / (40.0 / 3)
    $initialSize = $popup.ClientSize
    foreach ($columns in 3,2,1) {
        $width = [int](@(0,460,740,1040)[$columns] * $scale)
        if ($width -gt $initialSize.Width) { continue }
        $popup.ClientSize = [Drawing.Size]::new($width, [Math]::Min($initialSize.Height, [int](640 * $scale)))
        if ($gallery.Columns -ne $columns -or $gallery.HorizontalScroll.Visible -or
            !$popup.ClientRectangle.Contains($done.Bounds) -or $gallery.Bottom -gt $done.Top) {
            throw "Expected $columns columns in the gallery and a visible footer at width $width."
        }
        $manage = $popup.Controls['ManageThemes']
        if (!$popup.ClientRectangle.Contains($manage.Bounds) -or $manage.Right -gt $done.Left -or
            $manage.Top -ne $done.Top -or $manage.Top -lt $gallery.Bottom -or
            $manage.Bounds.IntersectsWith($popup.Controls['GalleryNotice'].Bounds) -or
            $manage.TabIndex -ge $done.TabIndex -or $manage.AccessibleName -cne 'Add/remove themes') {
            throw 'The theme manager must stay immediately left of Done.'
        }
        if ($cards[0].Bottom -gt $cards[1].Top -or $cards[0].Left -ne $cards[1].Left -or
            [Math]::Abs($cards[0].Right - $cards[$columns].Right) -gt 3) {
            throw 'System Default should span its own row.'
        }
        for ($i = 1; $i -lt $cards.Count; $i++) {
            $card = $cards[$i]
            if ($card.Left -lt 0 -or $card.Right -gt $gallery.ClientSize.Width -or
                ($i -gt $columns -and $card.Top -lt $cards[$i - $columns].Bottom) -or
                (($i - 1) % $columns -and ($card.Left -lt $cards[$i - 1].Right -or $card.Top -ne $cards[$i - 1].Top))) {
                throw "Clipped or overlapping theme card $i in $columns columns."
            }
        }
    }
    $popup.ClientSize = $initialSize
}

function Invoke-ModalCheck($button,$name,$operation) {
    $dialogProbe = [Windows.Forms.Timer]@{ Interval = 180 }
    $result = @{ Done = $false; Error = $null }
    $dialogProbe.Add_Tick({
        $dialogProbe.Stop()
        $popup = [Windows.Forms.Application]::OpenForms[$name]
        try {
            if (!$popup) { throw "Missing $name." }
            & $operation
            $result.Done = $true
        } catch { $result.Error = $_ }
        finally { if ($popup -and $popup.Visible) { $popup.Close() } }
    })
    try {
        $dialogProbe.Start()
        $button.PerformClick()
        if ($result.Error) { throw $result.Error }
        if (!$result.Done) { throw "Did not open $name." }
    } finally { $dialogProbe.Dispose() }
}

function Test-ThemeManager($picker) {
    # Drive the actual dialogs, replacing only the native file selectors.
    $transfer = @{ Source = (Join-Path $sandbox 'incoming.json') }
    function Select-ThemeFiles { $transfer.Source }
    function Select-ThemeDestination { $transfer.Output }
    $pair = $catalog.themes[0],$catalog.themes[1]
    $pair[0].name = 'Alpha custom'
    $pair[1].name = 'Zulu custom'
    $pair[0].id = $pair[1].pairedThemeId = 'first'
    $pair[1].id = $pair[0].pairedThemeId = 'second'
    [IO.File]::WriteAllText($transfer.Source,(@{ themes = $pair } | ConvertTo-Json -Depth 8))
    $original = [IO.File]::ReadAllText($transfer.Source)
    $gallery = $picker.Controls['ThemeList']
    $previewKey = $gallery.Controls[2].Current.Key
    $gallery.Controls[2].Toggle.PerformClick()
    $selected = $script:preferredMode
    Invoke-ModalCheck $picker.Controls['ManageThemes'] 'ThemeManager' {
        $rows = $popup.Controls['MyThemes']
        $addButton = $popup.Controls['AddThemes']
        $message = $popup.Controls['ThemeStatus']
        if (!$rows.AccessibleName -or !$addButton.Enabled -or $rows.Controls.Count -ne 26) { throw 'Expected 26 variants.' }
        $addButton.PerformClick()
        if ($rows.Controls.Count -ne 28 -or $message.Text -notmatch 'Added 2') { throw 'Adding two themes failed.' }
        $addButton.PerformClick()
        if ($rows.Controls.Count -ne 28 -or $message.Text -notmatch 'Skipped 2') { throw 'Did not skip duplicates.' }
        foreach ($kind in 'single','linked','all','separate') {
            $transfer.Output = Join-Path $sandbox "$kind.json"
            if ($kind -eq 'separate') {
                $transfer.Output = Join-Path $sandbox 'separate'
                [void][IO.Directory]::CreateDirectory($transfer.Output)
            }
            if ($kind -eq 'all') { $popup.Controls['ExportAll'].PerformClick() }
            else {
                $rows.Controls['theme:first'].Controls['RequestExport'].PerformClick()
                if (!$popup.Exporting) { throw 'Exporting a linked theme needs a choice.' }
                $popup.Controls["Export$kind"].PerformClick()
            }
            if ($kind -eq 'separate') {
                foreach ($file in 'Alpha custom.json','Zulu custom.json') {
                    $json = [IO.File]::ReadAllText((Join-Path $transfer.Output $file)) | ConvertFrom-Json
                    if ($json.Source -cne 'https://github.com/JramJAM' -or $json.themes.Count -ne 1) {
                        throw 'Separate export should save two single-theme collections.'
                    }
                }
                continue
            }
            $json = [IO.File]::ReadAllText($transfer.Output) | ConvertFrom-Json
            $expected = @{ single=1; linked=2; all=28 }
            if ($json.Source -cne 'https://github.com/JramJAM' -or $json.themes.Count -ne $expected[$kind]) {
                throw "Unexpected $kind export."
            }
        }
        $request = $rows.Controls[$selected].Controls['RequestRemoval']
        $request.PerformClick()
        if (!$popup.Confirming -or $rows.Enabled -or $message.Text -notmatch 'JAM Themes.json.+System Default') {
            throw 'Missing active removal warning.'
        }
        Invoke-CardKey $popup.Controls['CancelAction'] Escape
        if ($popup.Confirming -or !$popup.Visible -or !$rows.Enabled -or $rows.Controls.Count -ne 28) {
            throw 'Escape must cancel the pending removal.'
        }
        $popup.Controls['Dismiss'].PerformClick()
    }
    if ($gallery.Controls.Count -ne 15 -or $previewKey -in $gallery.Controls.Current.Key) {
        throw 'A management action lost the manual preview.'
    }
    Assert-ThemeSelection $selected
    $linked = $gallery.Controls[1]
    if ($linked.Text -cne 'Alpha custom') { throw 'New pair was not sorted in the light gallery.' }
    $linked.Toggle.PerformClick()
    if ($gallery.Controls[14] -ne $linked -or $linked.Text -cne 'Zulu custom') { throw 'Preview did not re-sort by displayed name.' }
    Assert-ThemeSelection $selected
    Invoke-CardKey $linked Enter
    Assert-ThemeSelection 'theme:second'
    Invoke-ModalCheck $picker.Controls['ManageThemes'] 'ThemeManager' {
        $rows = $popup.Controls['MyThemes']
        $rows.Controls['theme:second'].Controls['RequestRemoval'].PerformClick()
        $popup.Controls['RemoveTheme'].PerformClick()
        if ($rows.Controls.Count -ne 27 -or $popup.Controls['ThemeStatus'].Text -notmatch 'System Default') {
            throw 'Removal did not update the manager immediately.'
        }
        Assert-ThemeSelection 'System'
        Invoke-CardKey $popup.Controls['Dismiss'] Escape
    }
    if ($gallery.Controls[1].Toggle -or !$gallery.Controls[0].Checked -or
        $gallery.Controls[1].Current.Key -cne 'theme:first') { throw 'Remaining variant must be a fixed card.' }
    $gallery.Controls[1].PerformClick()
    Assert-ThemeSelection 'theme:first'
    Initialize-ThemeLibrary
    Assert-ThemeSelection 'theme:first'
    if ($script:palettes.Count -ne 27 -or $script:palettes.Contains('theme:second') -or
        [IO.File]::ReadAllText($transfer.Source) -cne $original) { throw 'Manager edits or original file did not survive reopen.' }
}

function Test-Palette {
    if ($script:libraryError -or $script:palettes.Count -ne $catalog.themes.Count -or
        [IO.File]::Exists($themeLibraryPath)) { throw 'Expected only installed themes on first open.' }
    Assert-ThemeSelection 'System'
    Set-WatchdogAppearance 'invalid preference'
    Assert-ThemeSelection 'System'
    $readAppearance = (Get-Command Get-WindowsAppearance).ScriptBlock
    $display = @{ Contrast = $false; Scale = 1 }
    function Get-WindowsAppearance {
        $appearance = & $readAppearance $display.Contrast
        $appearance.Scale = $display.Scale
        return $appearance
    }
    Set-WatchdogAppearance 'Light'
    foreach ($factor in 2,1) {
        $display.Scale = $factor
        Update-WindowsAppearance
        if (!$paletteButton.Visible -or !$paletteButton.AccessibleName -or !$paletteButton.TabStop -or
            $paletteButton.Size -ne $modeButton.Size -or $paletteButton.Right -gt $modeButton.Left -or $paletteButton.Top -ne $modeButton.Top -or
            $paletteButton.Left -lt $title.Right -or $paletteButton.TabIndex -ge $modeButton.TabIndex) {
            throw 'Expected an accessible palette button between the heading and the sun/moon button.'
        }
        Invoke-ModalCheck $paletteButton 'ThemePicker' {
            $gallery = $popup.Controls['ThemeList']
            $cards = @($gallery.Controls | Sort-Object TabIndex)
            if ($cards.Count -ne 14 -or $cards[0].AccessibleName -cne 'System Default' -or
                $gallery.SelectedIndex -ne -1 -or @($cards | Where-Object Checked).Count) {
                throw 'Expected 13 pairs, System Default and a preserved manual override.'
            }
            Test-GalleryLayout $popup $gallery $cards $popup.Controls['DoneTheme']
            Assert-ThemeSelection 'Light'
            $names = @($catalog.themes | Where-Object appearance -eq 'light' | Sort-Object name | ForEach-Object name)
            foreach ($i in 1..13) {
                $card = $cards[$i]
                if (!$card.Toggle.TabStop -or !$card.CanSelect -or $card.Text -cne $names[$i-1] -or
                    $card.Toggle.Text -cne 'Light' -or $card.Toggle.AccessibleName -notlike 'Preview * (Dark).*' -or
                    !$card.ClientRectangle.Contains($card.Toggle.Bounds)) { throw "Unexpected card $i." }
            }
            if ($factor -eq 2) { $popup.Controls['DoneTheme'].PerformClick(); return }
            $first = $cards[1]
            $first.Focus() | Out-Null
            Invoke-CardKey $first Tab
            if (!$first.Toggle.Focused) { throw 'Tab did not reach the preview button.' }
            Invoke-CardKey $first.Toggle Space
            if ($first.Toggle.Text -cne 'Dark' -or $gallery.SelectedIndex -ne -1) { throw 'Preview switched the applied mode.' }
            Assert-ThemeSelection 'Light'
            Invoke-CardKey $first Enter
            Assert-ThemeSelection $first.Current.Key
            if (!$popup.Tag.IsDimmed) { throw 'Missing modal scrim after palette selection.' }
            if (!$first.Checked -or $cards[2].Toggle.Text -ne 'Dark' -or
                $popup.Controls['GalleryNotice'].Text -ne "$($first.Text) (Dark) selected.") { throw 'Expected dark linked cards.' }
            $first.Toggle.PerformClick()
            if ($first.Checked -or $gallery.SelectedIndex -ne -1 -or !(Get-WindowsAppearance).Dark) {
                throw 'The active checkmark appeared on a different variant.'
            }
            Invoke-CardKey $first Space
            if (!$first.Checked -or (Get-WindowsAppearance).Dark) { throw 'Space did not apply the preview.' }
            Invoke-CardKey $first End
            if (!$cards[-1].Checked -or !$gallery.ClientRectangle.IntersectsWith($cards[-1].Bounds)) { throw 'End failed.' }
            Invoke-CardKey $cards[-1] Home
            Assert-ThemeSelection 'System'
            Invoke-CardKey $cards[0] Down
            Invoke-CardKey $cards[1] Down
            $below = 1 + $gallery.Columns
            if (!$cards[$below].Checked) { throw 'Down did not follow the grid.' }
            Invoke-CardKey $cards[$below] Up
            Invoke-CardKey $cards[1] Right
            if (!$cards[2].Checked) { throw 'Arrow navigation failed.' }
            Invoke-CardKey $cards[2] Left
            if ($first.Toggle.Text -eq 'Dark') { $first.Toggle.PerformClick() }
            $first.PerformClick()
            Invoke-CardKey $first Escape
        }
        if ($form.ActiveControl -ne $paletteButton) { throw 'Palette button did not regain focus.' }
    }
    $active = $script:preferredMode
    $scheme = $script:palettes[$active]
    if ($scheme.Dark -or !$modeButton.ShowSun -or $modeButton.AccessibleDescription -notlike "*$($scheme.Name) (Dark)*" -or
        $form.BackColor -ne $scheme.Roles.appBackground -or $apply.BackColor -ne $scheme.Roles.primaryAction) {
        throw 'The selected light palette did not reach the editor.'
    }
    $modeButton.PerformClick()
    Assert-ThemeSelection $scheme.Partner
    if ($modeButton.ShowSun) { throw 'Dark partner has the wrong toolbar icon.' }
    $display.Contrast = $true
    Update-WindowsAppearance
    if (!$paletteButton.Enabled -or (Get-WindowsAppearance).Custom -or
        $hostBox.ForeColor -ne [Drawing.SystemColors]::WindowText) { throw 'Contrast mode did not take priority.' }
    $display.Contrast = $false
    Update-WindowsAppearance
    $modeButton.PerformClick()
    Assert-ThemeSelection $active
    Invoke-ModalCheck $paletteButton 'ThemePicker' {
        if (!$popup.Controls['ThemeList'].Controls[1].Checked) { throw 'Reopening forgot the selected variant.' }
        Test-ThemeManager $popup
        $popup.Controls['DoneTheme'].PerformClick()
    }
    # Replace the selected personal record while Settings stays open.
    $replacement = [IO.File]::ReadAllText($themeLibraryPath) | ConvertFrom-Json
    $replacement.themes[0].name = 'Changed externally'
    $replacement.themes[0].swatches.s1 = '#123456'
    [IO.File]::WriteAllText($themeLibraryPath, ($replacement | ConvertTo-Json -Depth 10))
    Invoke-ModalCheck $paletteButton 'ThemePicker' {
        Assert-ThemeSelection 'theme:first'
        $selected = $script:palettes['theme:first']
        if ($selected.Name -cne 'Changed externally' -or $selected.Source.swatches.s1 -cne '#123456' -or
            $popup.Controls['ThemeList'].Controls.Text -cnotcontains 'Changed externally') {
            throw 'Reopening the picker missed a change on disk.'
        }
        $popup.Controls['DoneTheme'].PerformClick()
    }
    $modeButton.PerformClick()
    Assert-ThemeSelection 'Dark'
    foreach ($code in 0x204,0x205) {
        $msg = [Windows.Forms.Message]::Create($modeButton.Handle, $code, [IntPtr]::Zero, [IntPtr]::new(1))
        $modeButton.WindowTarget.OnMessage([ref]$msg)
    }
    Assert-ThemeSelection 'System'
    if ((Get-WindowsAppearance).Dark -ne (Get-WindowsAppearance).WindowsDark) { throw 'Windows appearance did not resume.' }

    # A theme may use the same swatch everywhere. Preserve the authored colors
    # while ensuring the editor, manager and route back to System remain usable.
    $mono = $catalog.themes[2]
    $mono.id = 'mono'
    $mono.name = 'Monochrome'
    $mono.PSObject.Properties.Remove('pairedThemeId')
    foreach ($slot in 's1','s2','s3','s4','s5') { $mono.swatches.$slot = '#777777' }
    $path = Join-Path $sandbox 'mono.json'
    [IO.File]::WriteAllText($path, ($mono | ConvertTo-Json -Depth 8))
    [void](Import-ThemeFiles @($path))
    $pending = $inputs.MAX_FAILS.Value
    try {
        $inputs.MAX_FAILS.Value = 9
        Set-WatchdogAppearance 'theme:mono'
        Assert-ThemeSelection 'theme:mono'
        $sample = $script:palettes['theme:mono']
        if ($sample.Roles.primaryText -ne $sample.Roles.appBackground) { throw 'Fallback altered the authored colors.' }
        foreach ($control in $form,$title,$hostBox,$apply,$appList,$historyBox,$ruleBox,$modeButton,$paletteButton) {
            if ([WatchdogAppearance.NativeTheme]::Contrast($control.BackColor,$control.ForeColor) -lt 4.5) {
                throw 'Monochrome palette left a control unreadable.'
            }
        }
        if ([WatchdogAppearance.NativeTheme]::Contrast($modeButton.BackColor,$modeButton.FocusInk) -lt 3) {
            throw 'Insufficient contrast on the keyboard focus indicator.'
        }
        Switch-WatchdogAppearance $true
        Assert-ThemeSelection 'System'
        if ($inputs.MAX_FAILS.Value -ne 9) { throw 'Changing the palette discarded unsaved edits.' }
    } finally { $inputs.MAX_FAILS.Value = $pending }
}

$originalLocal = $env:LOCALAPPDATA
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$folderName = 'JAM-Watchdog-palette-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $folderName
$fixture = Join-Path $sandbox 'NetworkWatchdog\appearance-v1.local.txt'
$probe = [Windows.Forms.Timer]@{ Interval = 150 }
$check = @{ Done = $false; Error = $null }
$probe.Add_Tick({
    $probe.Stop()
    # The timer predates Settings and can deliver ticks with the host's
    # startup DPI context. Open the picker in the editor's per-monitor context.
    $priorContext = [WatchdogAppearance.NativeTheme]::SetThreadDpiAwarenessContext([IntPtr]::new(-4))
    try {
        if ($appearancePath -ne $fixture -or !$dryRun.Checked) { throw 'Expected an isolated dry-run profile.' }
        Test-Palette
        if (Test-Path -LiteralPath $settingsPath) { throw 'Appearance changed the monitoring configuration.' }
        $check.Done = $true
    } catch {
        $check.Error = $_
    } finally {
        $form.Close()
        [void][WatchdogAppearance.NativeTheme]::SetThreadDpiAwarenessContext($priorContext)
    }
})
if (Test-Path -LiteralPath $sandbox) { throw 'Test directory already exists.' }
try {
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $fixture))
    $env:LOCALAPPDATA = $sandbox
    [IO.File]::WriteAllText((Join-Path $sandbox 'NetworkWatchdog\themes.local.json'),'{"themes":[{"id":"legacy"}]}')
    [IO.File]::WriteAllText((Join-Path $sandbox 'NetworkWatchdog\appearance.txt'),'legacy')
    $probe.Start()
    . $editor -SkipStartupCheck
    if ($check.Error) { throw $check.Error }
    if (!$check.Done) { throw 'Settings exited before completing palette checks.' }
} finally {
    $probe.Dispose()
    $env:LOCALAPPDATA = $originalLocal
    if (Test-Path -LiteralPath $sandbox) {
        $item = Get-Item -LiteralPath $sandbox
        if ($item.FullName -ne [IO.Path]::Combine($temp,$folderName) -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Unexpected test directory.'
        }
        Remove-Item -LiteralPath $item.FullName -Recurse -Force
        if (Test-Path -LiteralPath $sandbox) { throw 'Test directory remains.' }
    }
}
'PASS: Windows paired previews, selection, keyboard, scaling, contrast, management, exports and reopen.'
