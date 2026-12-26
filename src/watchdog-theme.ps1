# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Read personalization through Windows APIs in the settings UI's STA.
Add-Type -Path (Join-Path $PSScriptRoot 'watchdog-theme.cs'),(Join-Path $PSScriptRoot 'watchdog-history.cs') -ReferencedAssemblies System.Drawing,System.Windows.Forms
$windowsUI = [Windows.UI.ViewManagement.UISettings,Windows.UI.ViewManagement,ContentType=WindowsRuntime]::new()

. (Join-Path $PSScriptRoot 'watchdog-palettes.ps1')

function Get-WindowsColor($role) {
    $color = $windowsUI.GetColorValue($role)
    return [Drawing.Color]::FromArgb($color.R, $color.G, $color.B)
}

function Get-WindowsAppearance([bool]$contrast = [Windows.Forms.SystemInformation]::HighContrast) {
    $background = Get-WindowsColor Background
    $foreground = Get-WindowsColor Foreground
    $windowsDark = $foreground.GetBrightness() -gt $background.GetBrightness()
    $palette = $script:palettes[$script:preferredMode]
    if (!$contrast -and $palette) {
        $roles = $palette.Roles
        return @{
            Dark = $palette.Dark; WindowsDark = $windowsDark; Custom = $true; Roles = $roles
            Contrast = $false; Panel = $roles.surface; Input = $roles.inputBackground
            Text = $roles.primaryText; Accent = $roles.primaryAction; Border = $roles.controlBorder
            Effects = $false; Scale = [single]$windowsUI.TextScaleFactor
            Family = [Drawing.SystemFonts]::MessageBoxFont.FontFamily.Name
        }
    }
    $dark = $windowsDark
    if (!$contrast -and $script:preferredMode -in 'Dark', 'Light') {
        $dark = $script:preferredMode -eq 'Dark'
        if ($dark -ne $windowsDark) {
            $background, $foreground = $foreground, $background
        }
    }
    $accent = if ($dark) { Get-WindowsColor AccentLight1 } else { Get-WindowsColor AccentDark1 }
    $panel = [WatchdogAppearance.NativeTheme]::Tint($background,$foreground,7)
    $inputColor = $background
    $border = [WatchdogAppearance.NativeTheme]::Tint($background,$foreground,42)
    if ($contrast) {
        $dark = $false
        $panel = [Drawing.SystemColors]::Control
        $inputColor = [Drawing.SystemColors]::Window
        $foreground = [Drawing.SystemColors]::ControlText
        $accent = [Drawing.SystemColors]::WindowText
        $border = [Drawing.SystemColors]::WindowFrame
    } elseif ($dark) {
        $panel = [WatchdogAppearance.NativeTheme]::ReadDarkSurface('ImmersiveDarkChromeMedium',
            [WatchdogAppearance.NativeTheme]::Tint($background, $foreground, 13))
        $inputColor = [WatchdogAppearance.NativeTheme]::ReadDarkSurface('ImmersiveDarkChromeMediumLow',
            [WatchdogAppearance.NativeTheme]::Tint($panel, $foreground, 5))
        $border = [WatchdogAppearance.NativeTheme]::Tint($panel, $foreground, 42)
    }
    if (!$contrast) {
        $accent = [WatchdogAppearance.NativeTheme]::Readable($panel, $accent, $foreground, 3)
        $border = [WatchdogAppearance.NativeTheme]::Readable($panel, $border, $foreground, 3)
    }
    return @{
        Dark = $dark; WindowsDark = $windowsDark; Custom = $false
        Contrast = $contrast; Panel = $panel; Input = $inputColor
        Text = $foreground; Accent = $accent; Border = $border
        Effects = !$contrast -and $windowsUI.AdvancedEffectsEnabled
        Scale = [single]$windowsUI.TextScaleFactor
        Family = [Drawing.SystemFonts]::MessageBoxFont.FontFamily.Name
    }
}

function Set-ControlAppearance($control, $theme) {
    $control.BackColor = if ($theme.Custom -and ($control -is [WatchdogAppearance.ThemePicker] -or
        $control.Parent -is [WatchdogAppearance.ThemePicker])) { $theme.Roles.appBackground } else { $theme.Panel }
    $control.ForeColor = $theme.Text
    if ($control -is [WatchdogAppearance.Label] -or $control -is [WatchdogAppearance.Button]) {
        $control.DisabledInk = if ($theme.Custom) { $theme.Roles.disabledText }
        elseif ($theme.Contrast) { [Drawing.SystemColors]::GrayText } else {
            $subtle = [WatchdogAppearance.NativeTheme]::Tint($theme.Panel,$theme.Text,65)
            [WatchdogAppearance.NativeTheme]::Readable($theme.Panel, $subtle, $theme.Text, 4.5)
        }
    }
    if ($control -is [WatchdogAppearance.Label]) {
        $control.DetailInk = $theme.AccentInk
        if ($control.Name -eq 'Section') { $control.ForeColor = $theme.AccentInk }
        if ($control.Name -eq 'Divider') { $control.BackColor = $theme.Border }
    }
    if ($control -is [Windows.Forms.TextBoxBase] -or $control -is [Windows.Forms.UpDownBase] -or
        $control -is [Windows.Forms.ComboBox] -or $control -is [Windows.Forms.ListView] -or
        $control -is [Windows.Forms.ListBox]) {
        $control.BackColor = $theme.Input
        if ($theme.Custom) { $control.ForeColor = $theme.Roles.inputText }
        if ($theme.Contrast) { $control.ForeColor = [Drawing.SystemColors]::WindowText }
    }
    if ($control -is [WatchdogAppearance.ThemeList]) {
        $control.Enabled = !$theme.Contrast
        $control.Card = $theme.Panel
        $edge = if ($theme.Custom) { $theme.Roles.selectedBorder } else { $theme.Accent }
        $muted = if ($theme.Custom) { $theme.Roles.secondaryText } else { $theme.Text }
        $control.Edge = [WatchdogAppearance.NativeTheme]::Readable($theme.Panel,$edge,$theme.Text,3)
        $control.Muted = [WatchdogAppearance.NativeTheme]::Readable($theme.Panel,$muted,$theme.Text,4.5)
        $control.Outline = if ($theme.Custom -and $theme.Roles.decorativeBorder) { $theme.Roles.decorativeBorder }
        else { [WatchdogAppearance.NativeTheme]::Tint($theme.Panel,$theme.Text,24) }
        [WatchdogAppearance.NativeTheme]::Child($control,$theme.Dark)
        $control.Invalidate($true)
        return
    }
    if ($control -is [Windows.Forms.ButtonBase]) {
        $control.FlatStyle = if ($theme.Contrast -and $control.Name -notin 'ModeButton','ThemePickerButton') { 'System' } else { 'Flat' }
        $control.FlatAppearance.BorderColor = $theme.Border
        if ($theme.Contrast -and $control.Name -eq 'ModeButton') {
            $control.FocusInk = $control.ForeColor
            $control.PressedInk = $control.HoverInk = [Drawing.SystemColors]::HighlightText
            $control.FlatAppearance.MouseDownBackColor = [Drawing.SystemColors]::Highlight
            $control.FlatAppearance.MouseOverBackColor = [Drawing.SystemColors]::Highlight
        }
        if ($control -is [WatchdogAppearance.Button] -and !$theme.Contrast) {
            $control.HoverInk = [Drawing.Color]::Empty
            $control.PressedInk = [Drawing.Color]::Empty
            $control.FocusInk = $theme.Text
            $primary = $control.Name -eq 'Emphasis' -or $control.Name -eq 'DoneTheme' -or
                ($control.Name -eq 'SaveThemes' -and $control.Enabled)
            if (!$primary) {
                $control.FlatAppearance.BorderColor = $theme.AccentInk
                $control.ForeColor = $theme.AccentInk
            }
            if ($theme.Custom) {
                $roles = $theme.Roles
                $control.FocusInk = $roles.focusIndicator
                $control.FlatAppearance.MouseOverBackColor = $roles.primaryHover
                $control.FlatAppearance.MouseDownBackColor = $roles.primaryPressed
                $control.HoverInk = $roles.onPrimaryHover
                $control.PressedInk = $roles.onPrimaryPressed
                if ($primary) {
                    $control.BackColor = $roles.primaryAction
                    $control.ForeColor = $roles.onPrimaryAction
                    $control.FocusInk = $roles.onPrimaryAction
                }
            } elseif ($primary) {
                $control.BackColor = $theme.Accent
                $control.FlatAppearance.BorderColor = $theme.Accent
                $control.ForeColor = $theme.ActionInk
                $control.FocusInk = $control.ForeColor
            }
            foreach ($state in 'MouseOverBackColor','MouseDownBackColor') {
                if ($theme.Custom) { break }
                $amount = if ($state -eq 'MouseOverBackColor') { 7 } else { 13 }
                $color = [WatchdogAppearance.NativeTheme]::Tint($control.BackColor,$control.ForeColor,$amount)
                $control.FlatAppearance.$state = if ([WatchdogAppearance.NativeTheme]::Contrast($color,$control.ForeColor) -ge 4.5) {
                    $color
                } else { $control.BackColor }
            }
        }
    }
    if ($control -is [WatchdogAppearance.Tabs]) {
        $control.Surface = $theme.Panel
        $control.Ink = $control.Edge = $theme.AccentInk
        $control.Accent = if ($theme.Contrast) { [Drawing.SystemColors]::Highlight } else { $theme.Accent }
        $control.SelectedInk = $theme.ActionInk
    }
    if ($control -is [Windows.Forms.Form]) {
        [WatchdogAppearance.NativeTheme]::Child($control,$theme.Dark)
        [WatchdogAppearance.NativeTheme]::Frame($control,$theme.Dark,$theme.Effects)
    } else {
        [WatchdogAppearance.NativeTheme]::Child($control,$theme.Dark)
    }
    foreach ($child in $control.Controls) {
        Set-ControlAppearance $child $theme
    }
    $control.Invalidate()
}

function Initialize-DialogAppearance($window) {
    $window.Tag = [WatchdogAppearance.DialogLayout]::new($window)
    $window.Add_Load({ $script:appearanceKey = ''; Update-WindowsAppearance })
    $window.Add_Disposed({ $this.Tag.Dispose() })
}

function Update-WindowsAppearance {
    $theme = Get-WindowsAppearance
    $key = ($theme.Keys | Sort-Object | ForEach-Object {
        $value = $theme[$_]
        if ($value -is [Drawing.Color]) { $value.ToArgb() } else { [string]$value }
    }) -join '|'
    $key += "|$script:preferredMode"
    $windows = @([Windows.Forms.Application]::OpenForms | Where-Object {
        $_.Tag -is [WatchdogAppearance.DialogLayout] -and $_.WindowState -ne 'Minimized'
    })
    foreach ($window in $windows) {
        $key += "|$([Windows.Forms.Screen]::FromControl($window).WorkingArea)|$([WatchdogAppearance.NativeTheme]::GetDpiForWindow($window.Handle))"
    }
    if ($key -eq $script:appearanceKey) { return }
    $script:appearanceKey = $key
    $theme.AccentInk = [WatchdogAppearance.NativeTheme]::Readable($theme.Panel, $theme.Accent, $theme.Text, 4.5)
    $theme.ActionInk = if ($theme.Contrast) { [Drawing.SystemColors]::HighlightText }
        elseif ($theme.Custom) { $theme.Roles.onPrimaryAction }
        elseif ([WatchdogAppearance.NativeTheme]::Contrast($theme.Accent,$theme.Text) -ge 4.5) { $theme.Text }
        elseif ([WatchdogAppearance.NativeTheme]::Contrast($theme.Accent,(Get-WindowsColor Background)) -ge 4.5) {
            Get-WindowsColor Background
        } else { Get-WindowsColor Foreground }
    $paletteButton.Enabled = !$theme.Contrast
    $current = if ($theme.Contrast) { 'Windows contrast theme is active' }
        elseif ($theme.Custom) { $script:palettes[$script:preferredMode].Name }
        elseif ($script:preferredMode -eq 'System') { 'System Default' } else { $script:preferredMode }
    $paletteButton.AccessibleName = 'Color themes'
    $paletteButton.AccessibleDescription = "Current theme: $current"
    $modeTip.SetToolTip($paletteButton, 'Color themes')
    $modeButton.ShowSun = !($theme.Dark -or ($theme.Contrast -and $theme.WindowsDark))
    $action = if ($theme.Contrast) { 'Use system default' }
        elseif ($theme.Dark) { 'Switch to light mode' } else { 'Switch to dark mode' }
    $modeButton.AccessibleName = $action
    $modeTip.SetToolTip($modeButton, $action)
    [WatchdogAppearance.NativeTheme]::Menus($theme.Contrast, $script:preferredMode -eq 'System', $theme.Dark)
    foreach ($window in $windows) {
        if ($window -eq $form) {
            $window.Tag.Fit($window, $theme.Family, $theme.Scale, $title)
        } else {
            $window.Tag.Fit($window, $theme.Family, $theme.Scale, $null)
        }
        Set-ControlAppearance $window $theme
        if ($window -eq $form) { Update-AppControls; Update-RecoveryControls }
    }
}

function Show-SettingsNotice([string]$caption, [string]$message, [string]$action, [string]$cancelText) {
    $height = if ($message.Length -gt 160) { 215 } else { 92 }
    $dialog = [Windows.Forms.Form]@{
        Text = $caption; StartPosition = 'CenterParent'
        FormBorderStyle = 'FixedDialog'; MinimizeBox = $false; MaximizeBox = $false
        ClientSize = [Drawing.Size]::new(470, $height + 78)
    }
    try {
        $details = Add-TextBox $dialog $caption 16 16 438 $height
        $details.ReadOnly = $true
        $details.Text = $message
        $dismissWidth = if ($cancelText) { 150 } else { 100 }
        if (!$cancelText) { $cancelText = if ($action) { 'Cancel' } else { 'OK' } }
        $dismiss = Add-Button $dialog $cancelText (454 - $dismissWidth) ($height + 29) $dismissWidth
        $dismiss.DialogResult = 'Cancel'
        if ($action) {
            $accept = Add-Button $dialog $action ($dismiss.Left - 162) ($height + 29) 150
            $accept.DialogResult = 'OK'
            Set-TabOrder @($details,$accept,$dismiss)
        }
        $dialog.CancelButton = $dismiss
        $dialog.ActiveControl = $dismiss
        Initialize-DialogAppearance $dialog
        return $dialog.ShowDialog($form) -eq 'OK'
    } finally { $dialog.Dispose() }
}

function Show-SettingsError([string]$message) {
    [void](Show-SettingsNotice 'JAM Network Watchdog Settings' $message '')
}
