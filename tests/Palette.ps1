# Open only Settings, with a private profile and no Startup check.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$root = Split-Path -Parent $PSScriptRoot
$editor = Join-Path $root 'src\watchdog-settings.ps1'
$catalogPath = Join-Path $root 'assets\modern-color-schemes.json'
$hash = (Get-FileHash -LiteralPath $catalogPath -Algorithm SHA256).Hash.ToLowerInvariant()
$approved = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'catalog.sha256'))
if ($approved -cne ($hash + [char]10)) { throw 'The catalog differs from the reviewed export.' }
$expectedThemes = ([IO.File]::ReadAllText($catalogPath) | ConvertFrom-Json).themes
if (!$expectedThemes.Count) { throw 'Expected a nonempty theme catalog.' }

function Assert-ThemeSelection($id) {
    if ($script:preferredMode -cne $id -or [IO.File]::ReadAllText($appearancePath) -cne $id) {
        throw 'Theme selection and saved preference differ.'
    }
}

function Test-ThemeCatalog {
    $badCatalog = Join-Path $sandbox 'malformed.json'
    if ((Read-WatchdogPalettes $badCatalog).Count) { throw 'Missing catalog did not fall back.' }
    [IO.File]::WriteAllText($badCatalog,'{broken')
    if ((Read-WatchdogPalettes $badCatalog).Count) { throw 'Malformed catalog did not fall back.' }
    Set-WatchdogAppearance 'invalid preference'
    Assert-ThemeSelection $expectedThemes[-1].id
    $ids = @($script:palettes.Keys)
    if ($ids.Count -ne $expectedThemes.Count) { throw 'Not all themes loaded.' }
    for ($i = 0; $i -lt $ids.Count; $i++) {
        $entry = $expectedThemes[$i]
        $palette = $script:palettes[$ids[$i]]
        if ($ids[$i] -cne $entry.id -or $palette.Name -cne $entry.name -or
            $palette.Dark -ne ($entry.appearance -eq 'dark') -or $palette.Swatches.Count -ne 5) {
            throw "Theme metadata or order differs at index $i."
        }
        for ($j = 0; $j -lt 5; $j++) {
            $slot = 's' + ($j + 1)
            $color = [Drawing.ColorTranslator]::FromHtml($entry.swatches.$slot)
            if ($palette.Swatches[$j].ToArgb() -ne $color.ToArgb()) { throw "Unexpected $slot in theme $i." }
        }
        foreach ($role in $entry.roles.PSObject.Properties) {
            $expected = [Drawing.ColorTranslator]::FromHtml($entry.swatches.($role.Value))
            if ($palette.Roles[$role.Name].ToArgb() -ne $expected.ToArgb()) {
                throw "Incorrect role $($role.Name) in theme $i."
            }
        }
        Set-WatchdogAppearance $entry.id
        Assert-ThemeSelection $entry.id
        $actual = Get-WindowsAppearance
        if (!$actual.Custom -or $actual.Dark -ne $palette.Dark -or $modeButton.ShowSun -eq $palette.Dark -or
            $form.BackColor.ToArgb() -ne $palette.Roles.surface.ToArgb() -or
            $hostBox.BackColor.ToArgb() -ne $palette.Roles.inputBackground.ToArgb() -or
            $save.BackColor.ToArgb() -ne $palette.Roles.primaryAction.ToArgb()) {
            throw "Theme $i did not reach the editor."
        }
        foreach ($control in $hostBox,$appList,$save,$historyBox,$ruleBox,$paletteButton,$modeButton) {
            if ([WatchdogAppearance.NativeTheme]::Contrast($control.BackColor,$control.ForeColor) -lt 4.5) {
                throw "Low contrast in theme $i on $($control.AccessibleName)."
            }
        }
    }
}

function Assert-CheckedCard($gallery, $cards, [int]$index) {
    $card = $cards[$index]
    if ($gallery.SelectedIndex -ne $index -or !$card.Checked -or !$card.TabStop -or
        @($cards | Where-Object Checked).Count -ne 1 -or @($cards | Where-Object TabStop).Count -ne 1 -or
        !($card.AccessibilityObject.State -band [Windows.Forms.AccessibleStates]::Checked)) {
        throw "Expected one checked, keyboard-accessible theme at index $index."
    }
    $id = if ($index) { $expectedThemes[$index - 1].id } else { 'System' }
    Assert-ThemeSelection $id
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
            throw "Expected $columns columns and a visible footer at width $width."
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

function Invoke-ThemePicker([int]$wantedRow, [switch]$Escape, [switch]$CheckLayout) {
    # Inspect the real modal dialog on its nested message loop.
    $modeBefore = $script:preferredMode
    $pickerProbe = [Windows.Forms.Timer]@{ Interval = 150 }
    $pickerState = @{ Opened = $false; Error = $null }
    $pickerProbe.Add_Tick({
        $pickerProbe.Stop()
        $popup = [Windows.Forms.Application]::OpenForms['ThemePicker']
        try {
            if (!$popup) { throw 'Missing theme picker.' }
            $choices = $popup.Controls.Find('ThemeList',$true)[0]
            $done = $popup.Controls.Find('DoneTheme',$true)[0]
            if ($popup.Text -cne 'Color themes' -or $done.Text -cne 'Done' -or
                $popup.CancelButton -ne $done -or $popup.AcceptButton -ne $done) {
                throw 'Expected a single Done action and Escape to close.'
            }
            $cards = @($choices.Controls | Sort-Object TabIndex)
            if (!$choices.AccessibleName -or $choices.TabStop -or !$choices.AutoScroll -or
                $cards.Count -ne ($expectedThemes.Count + 1) -or
                $cards[0].AccessibleName -cne 'System Default') {
                throw 'The accessible gallery or System Default option is missing.'
            }
            for ($row = 0; $row -lt $cards.Count; $row++) {
                $card = $cards[$row]
                if ($card -isnot [Windows.Forms.RadioButton] -or $card.TabIndex -ne $row -or !$card.CanSelect) {
                    throw "Missing selectable radio button at index $row."
                }
                if (!$row) { continue }
                $entry = $expectedThemes[$row - 1]
                if ($card.AccessibleName -cne $entry.name -or $card.AccessibleDescription -notmatch $entry.appearance -or
                    !$card.AccessibleDescription.Contains($entry.description)) {
                    throw "Unexpected accessible theme information at index $row."
                }
            }
            if ($modeBefore -in 'Light','Dark') {
                Assert-ThemeSelection $modeBefore
                if ($choices.SelectedIndex -ne -1 -or @($cards | Where-Object Checked).Count) {
                    throw 'Opening the picker replaced a manual mode.'
                }
            }
            if ($CheckLayout) {
                Assert-CheckedCard $choices $cards $expectedThemes.Count
                if (!$choices.ClientRectangle.IntersectsWith($cards[-1].Bounds)) {
                    throw 'The saved theme was not visible when reopening.'
                }
                Test-GalleryLayout $popup $choices $cards $done
                Invoke-CardKey $cards[-1] Home
                Assert-CheckedCard $choices $cards 0
                Invoke-CardKey $cards[0] Right
                Assert-CheckedCard $choices $cards 1
                foreach ($point in [Drawing.Point]::new(20,20), [Drawing.Point]::new($cards[1].Width-20,$cards[1].Height-20)) {
                    $hit = [Drawing.Point]::new($cards[1].Left+$point.X,$cards[1].Top+$point.Y)
                    if ($choices.ClientRectangle.Contains($hit) -and $choices.GetChildAtPoint($hit) -ne $cards[1]) {
                        throw 'The preview or description does not belong to the selectable card.'
                    }
                }
                $below = 1 + $choices.Columns
                Invoke-CardKey $cards[1] Down
                Assert-CheckedCard $choices $cards $below
                Invoke-CardKey $cards[$below] Up
                Assert-CheckedCard $choices $cards 1
                Invoke-CardKey $cards[1] End
                Assert-CheckedCard $choices $cards $expectedThemes.Count
                if (!$choices.ClientRectangle.IntersectsWith($cards[-1].Bounds)) {
                    throw 'End did not scroll to the last theme.'
                }
            }
            $choices.ScrollControlIntoView($cards[$wantedRow])
            $cards[$wantedRow].PerformClick()
            Assert-CheckedCard $choices $cards $wantedRow
            if (!$popup.Visible) { throw 'Selection closed the gallery.' }
            if ($Escape) {
                Invoke-CardKey $cards[$wantedRow] Escape
            } else { $done.PerformClick() }
            if ($popup.DialogResult -ne 'Cancel') { throw 'Done or Escape did not dismiss the picker.' }
            $pickerState.Opened = $true
        } catch {
            $pickerState.Error = $_
            foreach ($child in @($form.OwnedForms)) { $child.Close() }
        }
    })
    try {
        $pickerProbe.Start()
        $paletteButton.PerformClick()
        if ($pickerState.Error) { throw $pickerState.Error }
        if ($form.ActiveControl -ne $paletteButton) { throw 'Closing the picker did not restore palette focus.' }
        if (!$pickerState.Opened) { throw 'The palette button did not open its dialog.' }
    } finally { $pickerProbe.Dispose() }
}

function Assert-ModeButton([bool]$dark) {
    $action = if ($dark) { 'Switch to light mode' } else { 'Switch to dark mode' }
    if (!$modeButton.Enabled -or $modeButton.ShowSun -eq $dark -or
        $modeButton.AccessibleName -cne $action -or $modeTip.GetToolTip($modeButton) -cne $action) {
        throw 'The mode icon or next action does not match the current appearance.'
    }
}

function Test-Palette {
    # Simulate text scaling and contrast changes only inside this call.
    $readAppearance = (Get-Command Get-WindowsAppearance).ScriptBlock
    $display = @{ Contrast = $false; Scale = 1 }
    function Get-WindowsAppearance {
        $appearance = & $readAppearance $display.Contrast
        $appearance.Scale = $display.Scale
        return $appearance
    }
    foreach ($factor in 2,1) {
        $display.Scale = $factor
        Update-WindowsAppearance
        if (!$paletteButton.Visible -or !$paletteButton.AccessibleName -or !$paletteButton.TabStop -or
            $paletteButton.Size -ne $modeButton.Size -or $paletteButton.Right -gt $modeButton.Left -or $paletteButton.Top -ne $modeButton.Top -or
            $paletteButton.Left -lt $title.Right -or $paletteButton.TabIndex -ge $modeButton.TabIndex) {
            throw 'Expected an accessible palette button between the heading and the sun/moon button.'
        }
        if ($factor -eq 2) { Invoke-ThemePicker $expectedThemes.Count -CheckLayout }
    }
    Assert-ThemeSelection $expectedThemes[-1].id
    if (!(Get-WindowsAppearance).Custom) { throw 'Saved palette was not restored.' }
    Test-ThemeCatalog
    Invoke-ThemePicker 0 -Escape -CheckLayout
    Assert-ThemeSelection 'System'
    Invoke-ThemePicker 1
    Assert-ThemeSelection $expectedThemes[0].id
    $display.Contrast = $true
    Update-WindowsAppearance
    if ($paletteButton.Enabled -or !$modeButton.Enabled -or (Get-WindowsAppearance).Custom -or
        $hostBox.ForeColor -ne [Drawing.SystemColors]::WindowText) { throw 'Contrast mode did not take priority.' }
    $display.Contrast = $false
    Update-WindowsAppearance
    Assert-ThemeSelection $expectedThemes[0].id
    if (!(Get-WindowsAppearance).Custom) { throw 'The custom theme did not resume after contrast mode.' }
    foreach ($kind in 'light','dark') {
        $scheme = $expectedThemes | Where-Object appearance -eq $kind | Select-Object -First 1
        if (!$scheme) { throw "Missing $kind test palette." }
        Invoke-ThemePicker ([array]::IndexOf($expectedThemes,$scheme) + 1) -Escape:($kind -eq 'dark')
        Assert-ThemeSelection $scheme.id
        $selected = Get-WindowsAppearance
        $dark = $kind -eq 'dark'
        if (!$selected.Custom -or $selected.Dark -ne $dark) { throw 'Closing the picker changed the theme.' }
        Assert-ModeButton $dark
        $modeButton.PerformClick()
        $switched = Get-WindowsAppearance
        if ($switched.Custom -or $switched.Dark -eq $dark) { throw 'The sun/moon button did not switch modes.' }
        Assert-ModeButton (!$dark)
        $saved = if ($switched.WindowsDark -eq $switched.Dark) { 'System' } elseif ($dark) { 'Light' } else { 'Dark' }
        Assert-ThemeSelection $saved
    }
    Invoke-ThemePicker 1
    $display.Contrast = $true
    Update-WindowsAppearance
    $modeButton.PerformClick()
    Assert-ThemeSelection 'System'
    $display.Contrast = $false
    Update-WindowsAppearance
    Invoke-ThemePicker 0
    Assert-ThemeSelection 'System'
    $automatic = Get-WindowsAppearance
    if ($automatic.Custom -or $automatic.Dark -ne $automatic.WindowsDark) { throw 'System Default did not resume.' }
}

$originalLocal = $env:LOCALAPPDATA
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$folderName = 'JAM-Watchdog-palette-' + [guid]::NewGuid().ToString('N')
$sandbox = Join-Path $temp $folderName
$fixture = Join-Path $sandbox 'NetworkWatchdog\appearance.txt'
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
    [IO.File]::WriteAllText($fixture,$expectedThemes[-1].id)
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
"PASS: $($expectedThemes.Count) reviewed palettes, picker, scaling, saved mode, high contrast and System Default."
