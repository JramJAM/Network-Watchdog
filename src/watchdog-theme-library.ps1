# SPDX-FileCopyrightText: 2026 JramJAM
# SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
# Only copy the theme data the editor uses. Never write to an imported file.
# BEGIN PORTABLE THEMES
function ConvertFrom-WatchdogThemeJson([string]$text) {
    $document = ConvertFrom-Json -InputObject $text -ErrorAction Stop
    if ($document -isnot [pscustomobject] -or $document.schemaVersion -ne 2) { throw 'Expected a version 2 theme or collection.' }
    $items = if ($document.PSObject.Properties['themes']) {
        if ($document.themes -isnot [array]) { throw 'Invalid theme collection.' }
        $document.themes
    } else { $document }
    $result = [ordered]@{}
    foreach ($item in $items) {
        $id = $item.id
        if ($id -isnot [string] -or $id -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*\z' -or
            $id -in 'light','dark','system' -or $result.Contains($id) -or $item.schemaVersion -ne 2 -or
            $item.name -isnot [string] -or !$item.name.Trim() -or $item.name -match '[\r\n]' -or
            ($null -ne $item.description -and $item.description -isnot [string]) -or
            $item.appearance -isnot [string] -or $item.appearance -notin 'light','dark' -or
            $item.swatches -isnot [pscustomobject] -or $item.roles -isnot [pscustomobject]) {
            throw 'Invalid or duplicate theme.'
        }
        $swatches = [ordered]@{}
        foreach ($color in $item.swatches.PSObject.Properties) {
            if ($color.Value -isnot [string] -or $color.Value -notmatch '^#[a-f0-9]{6}\z') { throw 'Invalid swatch.' }
            $swatches[$color.Name] = [Drawing.ColorTranslator]::FromHtml($color.Value)
        }
        if ($swatches.psbase.Count -ne 5) { throw 'Expected five colors.' }
        $roles = @{}
        foreach ($entry in $item.roles.PSObject.Properties) {
            if ($entry.Value -isnot [string] -or !$swatches.Contains($entry.Value)) { throw 'Unknown swatch.' }
            $roles[$entry.Name] = $swatches[$entry.Value]
        }
        foreach ($role in 'appBackground','secondaryText','selectedBorder','surface','primaryText','controlBorder','inputBackground','inputText',
            'primaryAction','onPrimaryAction','focusIndicator','disabledText','selectedBackground',
            'selectedForeground','primaryHover','onPrimaryHover','primaryPressed','onPrimaryPressed') {
            if (!$roles[$role]) { throw 'Missing theme role.' }
        }
        $result[$id] = @{
            Name = $item.name.Trim(); Description = [string]$item.description; Dark = $item.appearance -eq 'dark'
            Swatches = [Drawing.Color[]]@($swatches.psbase.Values); Roles = $roles
            Source = [ordered]@{
                schemaVersion = 2; id = $id; name = $item.name.Trim(); description = [string]$item.description
                appearance = $item.appearance; swatches = $item.swatches; roles = $item.roles
            }
        }
    }
    return $result
}
# END PORTABLE THEMES

function Get-ThemeLibraryText {
    try { return [IO.File]::ReadAllText($themeLibraryPath) }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return $null }
}

function Initialize-ThemeLibrary {
    $script:palettes = [ordered]@{}
    $script:libraryError = $false
    try {
        $script:libraryText = Get-ThemeLibraryText
        if ($null -ne $script:libraryText) {
            $script:palettes = ConvertFrom-WatchdogThemeJson $script:libraryText
        }
    } catch { $script:libraryError = $true }
}

function Save-ThemeLibrary($themes) {
    $data = [ordered]@{ schemaVersion = 2; themes = @($themes.psbase.Values | ForEach-Object { $_.Source }) }
    $json = ConvertTo-Json -InputObject $data -Depth 6 -Compress
    $verified = ConvertFrom-WatchdogThemeJson $json
    if ($script:libraryError -or ![object]::Equals((Get-ThemeLibraryText), $script:libraryText)) {
        throw 'The theme file changed or could not be read.'
    }
    Write-SettingsFile $themeLibraryPath $json
    $script:libraryText = $json
    $script:palettes = $verified
}

function Select-ThemeFiles($owner) {
    $open = [Windows.Forms.OpenFileDialog]@{
        Title = 'Add themes or collections'; Filter = 'JSON theme files (*.json)|*.json'
        Multiselect = $true; RestoreDirectory = $true
    }
    try {
        if ($open.ShowDialog($owner) -eq 'OK') { $open.FileNames }
    } finally { $open.Dispose() }
}

function Import-ThemeFiles($themes, [string[]]$paths) {
    # Read and validate the entire selection before changing the pending list.
    $newThemes = [ordered]@{}
    $skipped = 0
    foreach ($path in $paths) {
        $incoming = ConvertFrom-WatchdogThemeJson ([IO.File]::ReadAllText($path))
        if (!$incoming.psbase.Count) { throw 'Empty collection.' }
        foreach ($id in $incoming.psbase.Keys) {
            if ($themes.Contains($id) -or $newThemes.Contains($id)) { $skipped++; continue }
            $newThemes[$id] = $incoming[$id]
        }
    }
    foreach ($id in $newThemes.psbase.Keys) { $themes[$id] = $newThemes[$id] }
    return $skipped
}

function Show-ThemeManager($owner) {
    $pending = [ordered]@{}
    foreach ($id in $script:palettes.psbase.Keys) { $pending[$id] = $script:palettes[$id] }
    $manager = [Windows.Forms.Form]@{
        Name = 'ThemeManager'; Text = 'Add/Remove Themes'; StartPosition = 'CenterParent'
        FormBorderStyle = 'FixedDialog'; MinimizeBox = $false; MaximizeBox = $false
        ClientSize = [Drawing.Size]::new(530, 410); AutoScaleMode = 'None'
    }
    try {
        [void](Add-Label $manager 'Add a JSON theme or collection. Removing a theme keeps the original file.' 18 14 494 40)
        $entries = [Windows.Forms.ListBox]@{
            Name = 'MyThemes'; AccessibleName = 'My themes'; SelectionMode = 'MultiExtended'
            Location = [Drawing.Point]::new(18,58); Size = [Drawing.Size]::new(494,180)
            IntegralHeight = $false; HorizontalScrollbar = $true
        }
        $manager.Controls.Add($entries)
        $add = Add-Button $manager 'Add from JSON...' 18 250 150
        $remove = Add-Button $manager 'Remove selected' 178 250 150
        $status = Add-Label $manager '' 18 295 494 52
        $status.Name = 'ThemeStatus'
        $apply = Add-Button $manager 'Save changes' 266 360 136
        $apply.Name = 'SaveThemes'
        $cancel = Add-Button $manager 'Cancel' 412 360 100
        $cancel.DialogResult = 'Cancel'
        $manager.CancelButton = $cancel
        Set-TabOrder @($entries,$add,$remove,$apply,$cancel)

        function Update-ThemeEntries {
            $entries.BeginUpdate()
            try {
                $entries.Items.Clear()
                foreach ($id in $pending.psbase.Keys) {
                    $theme = $pending[$id]
                    $kind = if ($theme.Dark) { 'Dark' } else { 'Light' }
                    [void]$entries.Items.Add("$($theme.Name)  ($kind)  -  $id")
                }
            } finally { $entries.EndUpdate() }
            $remove.Enabled = $false
            $status.Text = if ($script:palettes.Contains($script:preferredMode) -and !$pending.Contains($script:preferredMode)) {
                'Saving will switch the active theme to System Default.'
            } elseif (!$pending.psbase.Count) { 'No custom themes. Choose Add from JSON to get started.' }
            else { 'Select one or more themes to remove. Use Ctrl or Shift to select several.' }
        }
        Update-ThemeEntries
        $apply.Enabled = $false
        $apply.Add_EnabledChanged({ $script:appearanceKey = ''; Update-WindowsAppearance })
        $entries.Add_SelectedIndexChanged({ $remove.Enabled = $entries.SelectedIndices.Count -gt 0 })
        $add.Add_Click({
            $paths = @(Select-ThemeFiles $manager)
            if (!$paths.Count) { return }
            $before = $pending.psbase.Count
            try { $skipped = Import-ThemeFiles $pending $paths }
            catch {
                $status.Text = 'Nothing added. Choose readable version 2 JSON files with five colors and valid theme roles.'
                return
            }
            $added = $pending.psbase.Count - $before
            if ($added) {
                Update-ThemeEntries
                $entries.TopIndex = $before
                $apply.Enabled = $true
            }
            $status.Text = if ($added -eq 1) { 'Added 1 theme.' } else { "Added $added themes." }
            if ($skipped) { $status.Text += " Skipped $skipped duplicate IDs. Remove a theme first to replace it." }
        })
        $remove.Add_Click({
            $keys = @($pending.psbase.Keys)
            foreach ($index in $entries.SelectedIndices) { $pending.Remove($keys[$index]) }
            Update-ThemeEntries
            $apply.Enabled = $true
            $entries.Select()
        })
        $apply.Add_Click({
            try { Save-ThemeLibrary $pending }
            catch {
                $status.Text = 'Could not save. Check folder permissions and reopen Settings if the theme file changed.'
                return
            }
            $manager.DialogResult = 'OK'
        })
        if ($script:libraryError) {
            $add.Enabled = $false
            $status.Text = 'Cannot load themes. Repair or move %LOCALAPPDATA%\NetworkWatchdog\themes.local.json and reopen Settings.'
        }
        $manager.ActiveControl = if ($script:libraryError) { $cancel } elseif ($entries.Items.Count) { $entries } else { $add }
        Initialize-DialogAppearance $manager
        return $manager.ShowDialog($owner) -eq 'OK'
    } finally { $manager.Dispose() }
}
