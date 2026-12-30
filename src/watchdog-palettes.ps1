# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
. (Join-Path $PSScriptRoot 'watchdog-theme-library.ps1')
$script:palettes = [ordered]@{}

function Set-WatchdogAppearance([string]$id) {
    if ($id -cnotin 'Light','Dark','System' -and $id -cnotin $script:palettes.psbase.Keys) { return }
    Write-ThemePreference $id
    Update-WindowsAppearance
}

function Switch-WatchdogAppearance([bool]$restore) {
    $other = $script:palettes[$script:preferredMode].Partner
    if ($restore) { Set-WatchdogAppearance 'System' }
    elseif ($other) { Set-WatchdogAppearance $other }
    elseif ((Get-WindowsAppearance).Dark) { Set-WatchdogAppearance 'Light' }
    else { Set-WatchdogAppearance 'Dark' }
}

function Get-ThemeLabel([string]$id) {
    if ($id -eq 'System') { return 'System Default' }
    if ($id -in 'Light','Dark') { return "$id mode" }
    $scheme = $script:palettes[$id]
    if (!$scheme.Partner) { return $scheme.Name }
    $kind = if ($scheme.Dark) { 'Dark' } else { 'Light' }
    return "$($scheme.Name) ($kind)"
}

function Update-ThemeGallery($picker, $theme, [switch]$Populate) {
    $list = $picker.Controls['ThemeList']
    if ($Populate) {
        $options = @([WatchdogAppearance.ThemeOption]::new('System','System Default',
            'Follow Windows colors and appearance.','',$null,$null))
        $partners = @('')
        foreach ($key in $script:palettes.psbase.Keys) {
            $scheme = $script:palettes[$key]
            $kind = if ($scheme.Dark) { 'Dark' } else { 'Light' }
            $options += [WatchdogAppearance.ThemeOption]::new($key,$scheme.Name,$scheme.Description,$kind,
                $scheme.Swatches,$scheme.Roles)
            $partners += [string]$scheme.Partner
        }
        $list.Populate($options,$partners,$theme.Dark,$script:preferredMode)
    } else { $list.FollowMode($theme.Dark,$script:preferredMode) }
    $picker.Controls['GalleryHint'].Text = if ($theme.Contrast) {
        'Windows contrast is active. Your choice will apply when it ends.'
    } elseif (!$script:palettes.psbase.Count) {
        'Use Add/remove themes to import a JSON theme or collection.'
    } elseif ($list.Controls.Count -le $script:palettes.psbase.Count) {
        'Use the sun or moon to preview. Select a card to apply it.'
    } elseif ($script:preferredMode -in 'Light','Dark') {
        'Choose System Default to follow Windows.'
    } else { 'Choose a theme to apply it immediately.' }
    $picker.Controls['GalleryWarning'].Text = [string]$script:libraryWarning
    $picker.Controls['GalleryNotice'].Text = "$(Get-ThemeLabel $script:preferredMode) selected."
    $picker.Arrange()
}

function Select-ThemeFiles($owner) {
    $open = [Windows.Forms.OpenFileDialog]@{
        Title = 'Add themes'; Filter = 'JSON files (*.json)|*.json'
        Multiselect = $true; RestoreDirectory = $true
    }
    try {
        if ($open.ShowDialog($owner) -eq 'OK') { $open.FileNames }
    } finally { $open.Dispose() }
}

function Select-ThemeDestination($owner,$kind) {
    if ($kind -eq 'separate') {
        $folder = [Windows.Forms.FolderBrowserDialog]@{
            Description = 'Choose a folder for the separate light and dark JSON files.'
        }
        try {
            if ($folder.ShowDialog($owner) -eq 'OK') { $folder.SelectedPath }
        } finally { $folder.Dispose() }
        return
    }
    $save = [Windows.Forms.SaveFileDialog]@{
        Title = 'Export to a new file'; Filter = 'JSON files (*.json)|*.json'
        RestoreDirectory = $true; DefaultExt = 'json'; AddExtension = $true
        OverwritePrompt = $false
    }
    try {
        if ($save.ShowDialog($owner) -eq 'OK') { $save.FileName }
    } finally { $save.Dispose() }
}

function Show-ThemeManager($owner) {
    $manager = [WatchdogAppearance.ThemeManager]@{
        Name = 'ThemeManager'; Text = 'Add/remove themes'; StartPosition = 'CenterParent'
        ShowInTaskbar = $false; MinimizeBox = $false; MaximizeBox = $false
        ClientSize = [Drawing.Size]::new(560, 540); AutoScaleMode = 'None'
    }
    $tips = [Windows.Forms.ToolTip]::new()
    try {
        (Add-Label $manager 'Your themes' 0 0 1 1).Name = 'GalleryHeading'
        $help = 'Imports go to User Themes.json. Removal edits the file that owns the theme.'
        (Add-Label $manager $help 0 0 1 1).Name = 'Explanation'
        $add = Add-Button $manager "Add themes$([char]0x2026)" 0 0 1
        $add.Name = 'AddThemes'
        $all = Add-Button $manager "Export all$([char]0x2026)" 0 0 1
        $all.Name = 'ExportAll'
        $rows = [Windows.Forms.Panel]@{ Name = 'MyThemes'; AccessibleName = 'Your themes'; AutoScroll = $true }
        $manager.Controls.Add($rows)
        $status = Add-Label $manager '' 0 0 1 1
        $status.Name = 'ThemeStatus'
        $status.AutoEllipsis = $true
        $cancel = Add-Button $manager 'Cancel' 0 0 1
        $cancel.Name = 'CancelAction'
        $remove = Add-Button $manager 'Remove' 0 0 1
        $remove.Name = 'RemoveTheme'
        $single = Add-Button $manager 'This theme' 0 0 1
        $single.Name = 'ExportSingle'
        $linked = Add-Button $manager 'Linked pair' 0 0 1
        $linked.Name = 'ExportLinked'
        $separate = Add-Button $manager "Export light and dark separately$([char]0x2026)" 0 0 1
        $separate.Name = 'ExportSeparate'
        $dismiss = Add-Button $manager 'Close' 0 0 1
        $dismiss.Name = 'Dismiss'
        $dismiss.DialogResult = 'Cancel'
        Set-TabOrder @($add,$all,$rows,$cancel,$remove,$single,$linked,$separate,$dismiss)

        function Set-ManagerStatus([string]$message, [string]$action = '', [string]$id = '') {
            $manager.Confirming = $action -eq 'remove'
            $manager.Exporting = $action -eq 'export'
            $cancel.Visible = [bool]$action
            $remove.Visible = $manager.Confirming
            $single.Visible = $linked.Visible = $separate.Visible = $manager.Exporting
            $rows.Enabled = $add.Enabled = !$action -and !$script:libraryError
            $all.Enabled = $add.Enabled -and $script:palettes.psbase.Count -gt 0
            $status.Text = if ($message) { $message } elseif (!$script:palettes.psbase.Count) { 'No themes added yet.' } else { '' }
            $tips.SetToolTip($status,$status.Text)
            $status.Tag = $id
            $manager.Arrange()
            # WinForms assigns DialogResult.Cancel to a CancelButton automatically.
            $manager.CancelButton = if ($action) { $cancel } else { $dismiss }
            $cancel.DialogResult = 'None'
            $manager.ActiveControl = if ($action) { $cancel } elseif ($add.Enabled) { $add } else { $dismiss }
        }

        function Save-ThemeExport($key,$kind) {
            $path = Select-ThemeDestination $manager $kind
            if (!$path) { Set-ManagerStatus ''; return }
            try { $message = Export-ThemeFile $path $key $kind }
            catch { $message = 'Could not export. Choose a writable folder and avoid existing filenames.' }
            Set-ManagerStatus $message
        }

        function Update-ThemeEntries([string]$message) {
            $rows.SuspendLayout()
            try {
                $tips.RemoveAll()
                while ($rows.Controls.Count) { $rows.Controls[0].Dispose() }
                foreach ($id in $script:palettes.psbase.Keys) {
                    $scheme = $script:palettes[$id]
                    $kind = if ($scheme.Dark) { 'Dark' } else { 'Light' }
                    $row = [Windows.Forms.Panel]@{ Name = $id; TabIndex = $rows.Controls.Count }
                    $rows.Controls.Add($row)
                    $caption = Add-Label $row $scheme.Name 0 0 1 1
                    $caption.Name = 'Title'
                    $detail = Add-Label $row "$kind $([char]0xb7) $($id.Substring(6))" 0 0 1 1
                    $detail.Name = 'Identifier'
                    $caption.AutoEllipsis = $detail.AutoEllipsis = $true
                    $tips.SetToolTip($caption,$caption.Text)
                    $sourceFile = if ($scheme.Source.personal) { 'User Themes.json' } else { 'JAM Themes.json' }
                    $tips.SetToolTip($detail,"$($detail.Text)`n$sourceFile")
                    $export = Add-Button $row "Export$([char]0x2026)" 0 0 1
                    $export.Name = 'RequestExport'
                    $export.AccessibleName = "Export $($scheme.Name), $kind ($($id.Substring(6)))"
                    $export.Add_Click({
                        $key = $this.Parent.Name
                        if ($script:palettes[$key].Partner) {
                            Set-ManagerStatus "Export $(Get-ThemeLabel $key) alone or include its linked theme?" 'export' $key
                        } else { Save-ThemeExport $key 'single' }
                    })
                    $request = Add-Button $row "Remove$([char]0x2026)" 0 0 1
                    $request.Name = 'RequestRemoval'
                    $request.AccessibleName = "Remove $($scheme.Name), $kind ($($id.Substring(6)))"
                    $request.Add_Click({
                        $key = $this.Parent.Name
                        $scheme = $script:palettes[$key]
                        $kind = if ($scheme.Dark) { 'Dark' } else { 'Light' }
                        $source = if ($scheme.Source.personal) { 'User Themes.json' } else { 'JAM Themes.json' }
                        $prompt = "Remove $($scheme.Name) ($kind) from $($source)?"
                        if ($key -eq $script:preferredMode) { $prompt += ' This will restore System Default.' }
                        Set-ManagerStatus $prompt 'remove' $key
                    })
                }
            } finally { $rows.ResumeLayout() }
            Set-ManagerStatus $message
            if ($manager.Visible) {
                Update-ThemeGallery $owner (Get-WindowsAppearance) -Populate
                $script:appearanceKey = ''
                Update-WindowsAppearance
            }
        }

        $cancel.Add_Click({ Set-ManagerStatus '' })
        $all.Add_Click({ Save-ThemeExport '' 'all' })
        $single.Add_Click({ Save-ThemeExport $status.Tag 'single' })
        $linked.Add_Click({ Save-ThemeExport $status.Tag 'linked' })
        $separate.Add_Click({ Save-ThemeExport $status.Tag 'separate' })
        $add.Add_Click({
            $paths = @(Select-ThemeFiles $manager)
            if (!$paths.Count) { return }
            Set-ManagerStatus "Reading themes$([char]0x2026)"
            $manager.Refresh()
            try { $message = Import-ThemeFiles $paths }
            catch { Set-ManagerStatus 'Could not add themes. Check the JSON and User Themes.json permissions. Reopen Color themes.'; return }
            Update-ThemeEntries $message
        })
        $remove.Add_Click({
            try { $message = Remove-Theme $status.Tag }
            catch { Set-ManagerStatus 'Could not remove the theme. Check file permissions and reopen Color themes.'; return }
            Update-ThemeEntries $message
        })
        Update-ThemeEntries $script:libraryWarning
        Initialize-DialogAppearance $manager
        [void]$manager.ShowDialog($owner)
    } finally { $tips.Dispose(); $manager.Dispose() }
}

function Show-WatchdogPalettes {
    Initialize-ThemeLibrary
    $script:appearanceKey = ''
    Update-WindowsAppearance
    $picker = [WatchdogAppearance.ThemePicker]@{
        Name = 'ThemePicker'; Text = 'Color themes'; StartPosition = 'CenterParent'
        ShowInTaskbar = $false; MinimizeBox = $false; MaximizeBox = $false
        ClientSize = [Drawing.Size]::new(1040, 690); AutoScaleMode = 'None'
    }
    try {
        $heading = Add-Label $picker 'Color themes' 22 15 615 34
        $heading.Name = 'GalleryHeading'
        $hint = Add-Label $picker '' 188 15 610 34
        $hint.Name = 'GalleryHint'
        (Add-Label $picker '' 0 0 1 1).Name = 'GalleryWarning'
        $list = [WatchdogAppearance.ThemeList]@{
            Name = 'ThemeList'; AccessibleName = 'Color themes'
            Location = [Drawing.Point]::new(20, 82); Size = [Drawing.Size]::new(640, 486)
        }
        $picker.Controls.Add($list)
        $notice = Add-Label $picker '' 24 620 508 58
        $notice.Name = 'GalleryNotice'
        $notice.AutoEllipsis = $true
        $heading.TextAlign = $hint.TextAlign = $notice.TextAlign = 'MiddleLeft'
        $list.Add_Apply({ param($card) Set-WatchdogAppearance $card.Current.Key })
        $manage = Add-Button $picker 'Add/remove themes' 370 580 180
        $manage.Name = 'ManageThemes'
        $manage.Add_Click({
            Show-ThemeManager $picker
            $manage.Select()
        })
        $done = Add-Button $picker 'Done' 568 580 90
        $done.Name = 'DoneTheme'
        $done.DialogResult = 'Cancel'
        $picker.CancelButton = $done
        Update-ThemeGallery $picker (Get-WindowsAppearance) -Populate
        $picker.ActiveControl = $list.Controls[[Math]::Max(0,$list.SelectedIndex)]
        Set-TabOrder @($list,$manage,$done)
        Initialize-DialogAppearance $picker
        [void]$picker.ShowDialog($form)
        $paletteButton.Select()
    } finally { $picker.Dispose() }
}
