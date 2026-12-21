# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
. (Join-Path $PSScriptRoot 'watchdog-theme-library.ps1')
$script:palettes = [ordered]@{}

function Set-WatchdogAppearance([string]$id) {
    if ($id -ne 'System' -and (Get-WindowsAppearance).Contrast) { return }
    if ($id -cnotin 'Light','Dark','System' -and $id -cnotin $script:palettes.psbase.Keys) { return }
    try {
        Write-SettingsFile $appearancePath $id
    } catch {
        Show-SettingsError 'Check that your local settings folder is writable and has space for the appearance preference.'
        return
    }
    $script:preferredMode = $id
    Update-WindowsAppearance
}

function Show-WatchdogPalettes {
    $picker = [WatchdogAppearance.ThemePicker]@{
        Name = 'ThemePicker'; Text = 'Color themes'; StartPosition = 'CenterParent'
        FormBorderStyle = 'Sizable'; MinimizeBox = $false; MaximizeBox = $false
        ClientSize = [Drawing.Size]::new(1040, 820); AutoScaleMode = 'None'
    }
    try {
        $heading = Add-Label $picker 'Color themes' 22 15 615 34
        $heading.Name = 'GalleryHeading'
        $hint = Add-Label $picker '' 188 15 610 34
        $hint.Name = 'GalleryHint'
        $list = [WatchdogAppearance.ThemeList]@{
            Name = 'ThemeList'; AccessibleName = 'Color themes'
            Location = [Drawing.Point]::new(20, 82); Size = [Drawing.Size]::new(640, 486)
        }
        $picker.Controls.Add($list)
        $notice = Add-Label $picker '' 24 762 508 58
        $notice.Name = 'GalleryNotice'
        $notice.AutoEllipsis = $true
        $heading.TextAlign = $hint.TextAlign = $notice.TextAlign = 'MiddleLeft'

        function Update-ThemeGallery {
            $list.ClearOptions()
            $list.AddOption('System Default', $null, 'Automatic', 'Follow Windows colors and appearance.', $null)
            foreach ($scheme in $script:palettes.psbase.Values) {
                $kind = if ($scheme.Dark) { 'Dark' } else { 'Light' }
                $list.AddOption($scheme.Name, $scheme.Swatches, $kind, $scheme.Description, $scheme.Roles)
            }
            $hint.Text = if ($script:libraryError) { 'Cannot load themes. See Add/Remove Themes.' }
                elseif (!$script:palettes.psbase.Count) { 'Use Add/Remove Themes to import a JSON file.' }
                else { 'Choose a theme to apply it immediately.' }
            $ids = @('System') + @($script:palettes.psbase.Keys)
            $list.SelectedIndex = [Array]::IndexOf($ids, $script:preferredMode)
            $notice.Text = if ($list.SelectedIndex -ge 0) { $list.Controls[$list.SelectedIndex].Text + ' selected.' }
                else { "Manual $script:preferredMode mode is active." }
            $list.Reflow()
        }
        Update-ThemeGallery
        $list.Add_SelectedIndexChanged({
            if ($list.SelectedIndex -lt 0) { return }
            $ids = @('System') + @($script:palettes.psbase.Keys)
            $choice = $ids[$list.SelectedIndex]
            if ($choice -ceq $script:preferredMode) { return }
            Set-WatchdogAppearance $choice
            if ($script:preferredMode -cne $choice) {
                $list.SelectedIndex = [Array]::IndexOf($ids, $script:preferredMode)
            } else {
                $notice.Text = $list.Controls[$list.SelectedIndex].Text + ' selected.'
            }
        })
        $manage = Add-Button $picker 'Add/Remove Themes' 370 580 180
        $manage.Name = 'ManageThemes'
        $manage.Add_Click({
            if (Show-ThemeManager $picker) {
                if ($script:preferredMode -notin 'System','Light','Dark' -and !$script:palettes.Contains($script:preferredMode)) {
                    $script:preferredMode = 'System'
                    Set-WatchdogAppearance 'System'
                }
                Update-ThemeGallery
                $script:appearanceKey = ''
                Update-WindowsAppearance
            }
            $manage.Select()
        })
        $done = Add-Button $picker 'Done' 568 580 90
        $done.Name = 'DoneTheme'
        $done.DialogResult = 'Cancel'
        $picker.CancelButton = $done
        $picker.AcceptButton = $done
        $picker.ActiveControl = $list.Controls[[Math]::Max(0,$list.SelectedIndex)]
        Set-TabOrder @($list,$manage,$done)
        Initialize-DialogAppearance $picker
        [void]$picker.ShowDialog($form)
        $paletteButton.Select()
    } finally { $picker.Dispose() }
}
