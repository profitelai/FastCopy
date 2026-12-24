# FastCopy - two-pane file copy and move window (robocopy, 16 threads)
param([switch]$NoShow)   # -NoShow builds the window without opening it (used for testing)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName Microsoft.VisualBasic
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:jobs = New-Object System.Collections.Queue
$script:process = $null
$script:busy = $false
$script:current = $null
$script:waiting = New-Object System.Collections.ArrayList

function Show-Message($text) {
    [void][System.Windows.Forms.MessageBox]::Show($text, "FastCopy", "OK", "Information")
}

function Confirm-Action($text) {
    [System.Windows.Forms.MessageBox]::Show($text, "FastCopy", "OKCancel", "Question") -eq "OK"
}

function Format-Size([long]$bytes) {
    if ($bytes -ge 1GB) { return "{0:N2} GB" -f ($bytes / 1GB) }
    if ($bytes -ge 1MB) { return "{0:N2} MB" -f ($bytes / 1MB) }
    if ($bytes -ge 1KB) { return "{0:N1} KB" -f ($bytes / 1KB) }
    "$bytes B"
}

# Quote a path for robocopy; a trailing backslash must be doubled or it swallows the closing quote
function Format-Arg($value) { '"' + ($value -replace '(\\+)$', '$1$1') + '"' }

# ---------------- Panes ----------------

function Open-Folder($pane, $path, $focusName) {
    try {
        if ($path -match '^[A-Za-z]:$') { $path += "\" }
        $full = (Get-Item -LiteralPath $path -Force -ErrorAction Stop).FullName
        $entries = @(Get-ChildItem -LiteralPath $full -ErrorAction Stop |
            Sort-Object @{ Expression = { -not $_.PSIsContainer } }, Name)
    } catch {
        Show-Message "Cannot open folder:`n$path`n`n$($_.Exception.Message)"
        $pane.PathBox.Text = $pane.Path
        return
    }

    $pane.Path = $full
    $pane.PathBox.Text = $full
    $list = $pane.List
    $list.BeginUpdate()
    $list.Items.Clear()

    if (Split-Path $full -Parent) {
        $up = $list.Items.Add("[..]")
        $up.Tag = $null
    }
    foreach ($entry in $entries) {
        if ($entry.PSIsContainer) {
            $item = $list.Items.Add("[$($entry.Name)]")
            [void]$item.SubItems.Add("<DIR>")
            $item.Font = $script:boldFont
        } else {
            $item = $list.Items.Add($entry.Name)
            [void]$item.SubItems.Add((Format-Size $entry.Length))
        }
        [void]$item.SubItems.Add($entry.LastWriteTime.ToString("yyyy-MM-dd HH:mm"))
        $item.Tag = $entry
    }
    $list.EndUpdate()

    if ($list.Items.Count) {
        $target = $list.Items[0]
        foreach ($item in $list.Items) {
            if ($item.Tag -and $item.Tag.Name -eq $focusName) { $target = $item; break }
        }
        $target.Selected = $true
        $target.Focused = $true
        $target.EnsureVisible()
    }
    $root = [System.IO.Path]::GetPathRoot($full)
    $index = $pane.Drive.Items.IndexOf($root.ToUpper())
    if ($pane.Drive.SelectedIndex -ne $index) { $pane.Drive.SelectedIndex = $index }
}

function Open-Parent($pane) {
    $parent = Split-Path $pane.Path -Parent
    if ($parent) { Open-Folder $pane $parent (Split-Path $pane.Path -Leaf) }
}

function Open-Item($pane) {
    $item = $pane.List.FocusedItem
    if (-not $item) { return }
    if (-not $item.Tag) { Open-Parent $pane }
    elseif ($item.Tag.PSIsContainer) { Open-Folder $pane $item.Tag.FullName }
    else {
        try { Start-Process -FilePath $item.Tag.FullName -ErrorAction Stop }
        catch { Show-Message "Cannot open file:`n$($_.Exception.Message)" }
    }
}

# Ticked items win; with nothing ticked, the highlighted items are used
function Get-ChosenItems($pane) {
    $chosen = @($pane.List.CheckedItems | Where-Object { $_.Tag })
    if (-not $chosen.Count) { $chosen = @($pane.List.SelectedItems | Where-Object { $_.Tag }) }
    @($chosen | ForEach-Object { $_.Tag })
}

function Set-ActivePane($pane) {
    $script:active = $pane
    foreach ($p in $script:panes) {
        $on = [object]::ReferenceEquals($p, $pane)
        $p.PathBox.BackColor = if ($on) { [System.Drawing.Color]::LightSkyBlue } else { [System.Drawing.SystemColors]::Window }
    }
}

function Get-OtherPane {
    if ([object]::ReferenceEquals($script:active, $script:panes[0])) { $script:panes[1] } else { $script:panes[0] }
}

function Update-Panes {
    foreach ($p in $script:panes) {
        $list = $p.List
        $ticked = @($list.CheckedItems | ForEach-Object { $_.Tag.Name })
        $marked = @($list.SelectedItems | Where-Object { $_.Tag } | ForEach-Object { $_.Tag.Name })
        $focus = if ($list.FocusedItem -and $list.FocusedItem.Tag) { $list.FocusedItem.Tag.Name }
        $top = if ($list.TopItem) { $list.TopItem.Index } else { 0 }

        $before = $p.Path
        $path = $before
        while ($path -and -not (Test-Path -LiteralPath $path)) { $path = Split-Path $path -Parent }
        if (-not $path) { continue }
        Open-Folder $p $path $focus
        if ($p.Path -ne $before) { continue }

        foreach ($item in $list.Items) {
            if (-not $item.Tag) { continue }
            if ($ticked -contains $item.Tag.Name) { $item.Checked = $true }
            if ($marked -contains $item.Tag.Name) { $item.Selected = $true }
        }
        if ($top -lt $list.Items.Count) { $list.TopItem = $list.Items[$top] }
    }
}

# ---------------- Copy and move ----------------

# True when both names lead to the same folder (junction, mapped drive, network share)
function Test-SameFolder($a, $b) {
    $marker = ".fastcopy-probe-" + [guid]::NewGuid().ToString("N")
    $probe = Join-Path $b $marker
    try {
        [System.IO.File]::WriteAllText($probe, "")
        return [System.IO.File]::Exists((Join-Path $a $marker))
    } catch {
        return $false
    } finally {
        if ([System.IO.File]::Exists($probe)) { [System.IO.File]::Delete($probe) }
    }
}

# Returns why a transfer cannot run, or nothing when it can
function Get-Problem($t) {
    if (-not (Test-Path -LiteralPath $t.Destination)) { return "The destination folder does not exist." }
    if ($t.Source.TrimEnd('\') -eq $t.Destination.TrimEnd('\') -or (Test-SameFolder $t.Source $t.Destination)) {
        return "Both panes show the same folder. Open a different folder in the other pane."
    }
    foreach ($item in $t.Items) {
        if (-not (Test-Path -LiteralPath $item.FullName)) { return "'$($item.Name)' is no longer in $($t.Source)." }
        if (-not $item.PSIsContainer) { continue }
        if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            return "'$($item.Name)' is a link to another folder. Open it and choose what is inside instead."
        }
        $inside = $item.FullName.TrimEnd('\') + '\'
        if (($t.Destination.TrimEnd('\') + '\').StartsWith($inside, [System.StringComparison]::OrdinalIgnoreCase)) {
            return "Cannot $($t.Verb.ToLower()) '$($item.Name)' into itself."
        }
    }
}

# Asks for confirmation, then runs the transfer now or adds it to the queue
function Start-Transfer([bool]$move) {
    $pane = $script:active
    $items = @(Get-ChosenItems $pane)
    if (-not $items.Count) { Show-Message "Tick or highlight the files or folders first."; return }

    $t = [pscustomobject]@{
        Verb = if ($move) { "Move" } else { "Copy" }
        Move = $move
        Items = $items
        Source = $pane.Path
        Destination = (Get-OtherPane).Path
        Mirror = (-not $move) -and $script:mirrorBox.Checked -and @($items | Where-Object { $_.PSIsContainer }).Count
        Newer = $script:newerBox.Checked
        Log = $script:logBox.Checked
        Title = ""
    }
    $problem = Get-Problem $t
    if ($problem) { Show-Message $problem; return }

    # A name also counts as existing when an earlier transfer is about to put it there
    $pending = @(@($script:current) + @($script:waiting) | Where-Object { $_ -and $_.Destination -eq $t.Destination } |
        ForEach-Object { $_.Items } | ForEach-Object { $_.Name })
    $existing = @($items | Where-Object {
        ($pending -contains $_.Name) -or (Test-Path -LiteralPath (Join-Path $t.Destination $_.Name)) }).Count
    $names = ($items | Select-Object -First 8 | ForEach-Object { "  " + $_.Name }) -join "`n"
    if ($items.Count -gt 8) { $names += "`n  ... and $($items.Count - 8) more" }
    $question = "$($t.Verb) $($items.Count) item(s):`n$names`n`nTo: $($t.Destination)"
    if ($existing) { $question += "`n`n$existing already exist there. Files with the same name will be overwritten." }
    if ($t.Mirror) { $question += "`n`nMIRROR IS ON: files inside the destination folders that are not in the source will be DELETED." }
    if ($script:busy) { $question += "`n`nAnother transfer is running, so this one will be added to the queue." }
    if (-not (Confirm-Action $question)) { return }

    $what = if ($items.Count -eq 1) { $items[0].Name } else { "$($items.Count) items" }
    $t.Title = "$($t.Verb) $what  ->  $($t.Destination)"
    [void]$script:waiting.Add($t)

    # Clear the selection so the next one starts fresh
    foreach ($item in @($pane.List.CheckedItems)) { $item.Checked = $false }
    $pane.List.SelectedItems.Clear()

    if ($script:busy) { Update-Queue } else { Start-NextTransfer }
}

function Start-NextTransfer {
    while ($script:waiting.Count) {
        $t = $script:waiting[0]
        $script:waiting.RemoveAt(0)
        # Folders may have changed while this one waited
        $problem = Get-Problem $t
        if ($problem) { Show-Message "Skipped: $($t.Title)`n`n$problem"; continue }
        Invoke-Transfer $t
        return
    }
    $script:current = $null
    Set-Busy $false
}

function Invoke-Transfer($t) {
    $script:current = $t
    $script:jobs.Clear()
    $script:failures = 0
    $script:moved = @()
    $script:logFile = $null
    $move = $t.Move

    $common = @("/MT:16", "/R:2", "/W:2", "/NP", "/NFL", "/NDL", "/XJ")
    if ($t.Newer) { $common += "/XO" }
    if ($t.Log) {
        $logDir = Join-Path $PSScriptRoot "logs"
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        $script:logFile = Join-Path $logDir ("copy_log_{0}.log" -f (Get-Date -Format "yyyyMMdd_HHmmss"))
        $common += "/LOG+:" + (Format-Arg $script:logFile)
    }

    $files = @()
    foreach ($item in $t.Items) {
        $target = Join-Path $t.Destination $item.Name

        # Moving on the same drive is only a rename, so do it at once when nothing is in the way
        if ($move -and -not (Test-Path -LiteralPath $target) -and
            [System.IO.Path]::GetPathRoot($t.Source) -eq [System.IO.Path]::GetPathRoot($t.Destination)) {
            try {
                if ($item.PSIsContainer) { [System.IO.Directory]::Move($item.FullName, $target) }
                else { [System.IO.File]::Move($item.FullName, $target) }
                continue
            } catch { }
        }

        if ($move) { $script:moved += $item.FullName }
        if ($item.PSIsContainer) {
            $extra = @("/E")
            if ($move) { $extra += "/MOVE", "/IS", "/IT" }
            if ($t.Mirror) { $extra += "/MIR" }
            $script:jobs.Enqueue((@((Format-Arg $item.FullName), (Format-Arg $target)) + $extra + $common) -join " ")
        } else {
            $files += $item.Name
        }
    }

    # Files go to robocopy in batches that fit on one command line
    $extra = if ($move) { @("/MOV", "/IS", "/IT") } else { @() }
    $head = (Format-Arg $t.Source) + " " + (Format-Arg $t.Destination)
    $batch = @()
    $length = 0
    foreach ($name in $files) {
        if ($batch.Count -and $length + $name.Length -gt 28000) {
            $script:jobs.Enqueue((@($head) + $batch + $extra + $common) -join " ")
            $batch = @()
            $length = 0
        }
        $batch += Format-Arg $name
        $length += $name.Length + 3
    }
    if ($batch.Count) { $script:jobs.Enqueue((@($head) + $batch + $extra + $common) -join " ") }

    $script:total = $script:jobs.Count
    $script:started = Get-Date
    Set-Busy $true
    Start-NextJob
    $script:timer.Start()
}

function Start-NextJob {
    if (-not $script:jobs.Count) { $script:process = $null; return }
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = "robocopy.exe"
    $info.Arguments = $script:jobs.Dequeue()
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $script:process = [System.Diagnostics.Process]::Start($info)
    Update-Queue
}

function Step-Transfer {
    if ($script:process) {
        if (-not $script:process.HasExited) { return }
        # Robocopy exit codes: below 8 is success, 8 and above means something failed
        if ($script:process.ExitCode -ge 8 -or $script:process.ExitCode -lt 0) { $script:failures++ }
        Start-NextJob
        if ($script:process) { return }
    }
    $script:timer.Stop()
    $done = $script:current
    $seconds = "{0:N1}" -f ((Get-Date) - $script:started).TotalSeconds
    $left = @($script:moved | Where-Object { Test-Path -LiteralPath $_ }).Count
    $result = "$($done.Verb) done in $seconds s"
    $warning = $null
    if ($script:failures) {
        $result = "$($done.Verb) finished with errors."
        if ($script:logFile) { $result += " Details: $($script:logFile)" }
        else { $result += " Tick 'Write log file' and repeat to see details." }
        $warning = "$($done.Title)`n`n$result"
    } elseif ($left) {
        $result = "Move done in $seconds s, but $left item(s) still have content in the source."
        $warning = "$($done.Title)`n`n$result"
    }

    # Start the next one before any message box, so the queue does not wait for a click
    Start-NextTransfer
    Update-Panes
    if (-not $script:busy) { $script:statusLabel.Text = $result }
    if ($warning) { Show-Message $warning }
}

function Update-Queue {
    $script:queueBox.BeginUpdate()
    $script:queueBox.Items.Clear()
    if ($script:current) { [void]$script:queueBox.Items.Add("Running:  $($script:current.Title)") }
    foreach ($t in $script:waiting) { [void]$script:queueBox.Items.Add("Waiting:  $($t.Title)") }
    $script:queueBox.EndUpdate()
    if ($script:current) {
        $step = $script:total - $script:jobs.Count
        $script:statusLabel.Text = "$($script:current.Verb): step $step of $($script:total), $($script:waiting.Count) waiting..."
    }
}

function Remove-Queued($index) {
    # Row 0 is the running transfer; Cancel stops that one
    if ($index -lt 1 -or $index -gt $script:waiting.Count) { return }
    $t = $script:waiting[$index - 1]
    if (-not (Confirm-Action "Remove from the queue?`n`n$($t.Title)")) { return }
    # The queue can move on while the question is open
    if ($script:waiting.Contains($t)) { $script:waiting.Remove($t); Update-Queue }
}

function Stop-Transfer {
    if (-not $script:busy) { return }
    $script:timer.Stop()
    $script:jobs.Clear()
    $script:waiting.Clear()
    if ($script:process -and -not $script:process.HasExited) {
        $script:process.Kill()
        $script:process.WaitForExit()
    }
    $script:current = $null
    Set-Busy $false
    Update-Panes
    $script:statusLabel.Text = "Cancelled. Some files may be only partly copied; run it again to finish."
}

function Request-Cancel {
    if (-not $script:busy) { return }
    $text = "Cancel the running transfer?"
    if ($script:waiting.Count) { $text = "Cancel the running transfer and the $($script:waiting.Count) waiting in the queue?" }
    if (Confirm-Action $text) { Stop-Transfer }
}

function Set-Busy([bool]$busy) {
    $script:busy = $busy
    $script:progress.Visible = $busy
    $script:cancelButton.Enabled = $busy
    $script:queueBox.Visible = $busy
    Update-Queue
}

function New-Folder {
    $name = [Microsoft.VisualBasic.Interaction]::InputBox("Name of the new folder:", "New folder", "").Trim()
    if (-not $name) { return }
    if ($name.IndexOfAny([System.IO.Path]::GetInvalidFileNameChars()) -ge 0) { Show-Message "That name has characters Windows does not allow."; return }
    try {
        New-Item -ItemType Directory -Path (Join-Path $script:active.Path $name) -ErrorAction Stop | Out-Null
        Update-Panes
    } catch {
        Show-Message "Cannot create folder:`n$($_.Exception.Message)"
    }
}

# ---------------- Window ----------------

$script:form = New-Object System.Windows.Forms.Form
$form.Text = "FastCopy"
$form.Size = New-Object System.Drawing.Size(1100, 700)
$form.MinimumSize = New-Object System.Drawing.Size(800, 450)
$form.StartPosition = "CenterScreen"
$form.KeyPreview = $true
$form.Font = New-Object System.Drawing.Font("Segoe UI", 9)
$script:boldFont = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)

$layout = New-Object System.Windows.Forms.TableLayoutPanel
$layout.Dock = "Fill"
$layout.ColumnCount = 2
$layout.RowCount = 1
[void]$layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 50)))
[void]$layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 50)))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Percent", 100)))
$form.Controls.Add($layout)

function New-Pane([int]$column) {
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Dock = "Fill"

    $list = New-Object System.Windows.Forms.ListView
    $list.Dock = "Fill"
    $list.View = "Details"
    $list.CheckBoxes = $true
    $list.FullRowSelect = $true
    $list.MultiSelect = $true
    $list.HideSelection = $false
    [void]$list.Columns.Add("Name", 280)
    [void]$list.Columns.Add("Size", 90, "Right")
    [void]$list.Columns.Add("Modified", 120)

    $bar = New-Object System.Windows.Forms.Panel
    $bar.Dock = "Top"
    $bar.Height = 28

    $pathBox = New-Object System.Windows.Forms.TextBox
    $pathBox.Dock = "Fill"

    $drive = New-Object System.Windows.Forms.ComboBox
    $drive.Dock = "Left"
    $drive.Width = 60
    $drive.DropDownStyle = "DropDownList"
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) { [void]$drive.Items.Add($d.Name.ToUpper()) }

    $up = New-Object System.Windows.Forms.Button
    $up.Dock = "Right"
    $up.Width = 50
    $up.Text = "Up"

    # The control that fills the space is added first so the docked edges are laid out before it
    $bar.Controls.AddRange(@($pathBox, $drive, $up))
    $panel.Controls.AddRange(@($list, $bar))
    $layout.Controls.Add($panel, $column, 0)

    $pane = [pscustomobject]@{ List = $list; PathBox = $pathBox; Drive = $drive; Path = ""; DoubleClick = $false }
    foreach ($control in $list, $pathBox, $drive, $up) { $control.Tag = $pane }

    $list.Add_Enter({ Set-ActivePane $this.Tag })
    $pathBox.Add_Enter({ Set-ActivePane $this.Tag })
    $list.Add_ItemActivate({ Open-Item $this.Tag })
    $up.Add_Click({ Set-ActivePane $this.Tag; Open-Parent $this.Tag })
    $drive.Add_SelectionChangeCommitted({
        Set-ActivePane $this.Tag
        Open-Folder $this.Tag ([string]$this.SelectedItem)
        $this.Tag.List.Focus()
    })
    $pathBox.Add_KeyDown({
        if ($_.KeyCode -eq "Return") {
            $_.SuppressKeyPress = $true
            Open-Folder $this.Tag $this.Text.Trim().Trim('"')
            $this.Tag.List.Focus()
        }
    })
    # A double-click opens the item, so it must not also tick it
    $list.Add_MouseDown({ $this.Tag.DoubleClick = $_.Clicks -gt 1 })
    $list.Add_MouseUp({ $this.Tag.DoubleClick = $false })
    $list.Add_ItemCheck({
        $modifiers = [System.Windows.Forms.Control]::ModifierKeys
        if ($this.Tag.DoubleClick -or ($modifiers -band ([System.Windows.Forms.Keys]"Shift, Control")) -or
            ($this.Items[$_.Index].Text -eq "[..]")) {
            $_.NewValue = $_.CurrentValue
        }
    })
    $list.Add_PreviewKeyDown({ if ($_.KeyCode -eq "Tab") { $_.IsInputKey = $true } })
    $list.Add_KeyDown({
        $pane = $this.Tag
        if ($_.KeyCode -eq "Back") {
            Open-Parent $pane
        } elseif ($_.KeyCode -eq "Tab") {
            (Get-OtherPane).List.Focus()
        } elseif ($_.KeyCode -eq "Insert" -and $this.FocusedItem) {
            $item = $this.FocusedItem
            $item.Checked = -not $item.Checked
            if ($item.Index + 1 -lt $this.Items.Count) {
                $next = $this.Items[$item.Index + 1]
                $this.SelectedItems.Clear()
                $next.Selected = $true
                $next.Focused = $true
                $next.EnsureVisible()
            }
        } elseif ($_.Control -and $_.KeyCode -eq "A") {
            foreach ($item in $this.Items) { if ($item.Tag) { $item.Selected = $true } }
        } else { return }
        $_.Handled = $true
        $_.SuppressKeyPress = $true
    })
    $pane
}

$script:panes = @((New-Pane 0), (New-Pane 1))

$bottom = New-Object System.Windows.Forms.FlowLayoutPanel
$bottom.Dock = "Bottom"
$bottom.AutoSize = $true
$bottom.Padding = New-Object System.Windows.Forms.Padding(4)
$form.Controls.Add($bottom)

function New-Button($text, $action) {
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $text
    $button.AutoSize = $true
    $button.Height = 30
    $button.Add_Click($action)
    $bottom.Controls.Add($button)
    $button
}

function New-Checkbox($text) {
    $box = New-Object System.Windows.Forms.CheckBox
    $box.Text = $text
    $box.AutoSize = $true
    $box.Margin = New-Object System.Windows.Forms.Padding(12, 8, 0, 0)
    $bottom.Controls.Add($box)
    $box
}

$copyButton = New-Button "F5 Copy" { Start-Transfer $false }
$moveButton = New-Button "F6 Move" { Start-Transfer $true }
$folderButton = New-Button "F7 New folder" { New-Folder }
$refreshButton = New-Button "F2 Refresh" { Update-Panes }
$script:cancelButton = New-Button "Esc Cancel" { Request-Cancel }
$cancelButton.Enabled = $false

$script:newerBox = New-Checkbox "Keep newer files at destination"
$script:mirrorBox = New-Checkbox "Mirror folders on copy (deletes extras)"
$script:logBox = New-Checkbox "Write log file"

$status = New-Object System.Windows.Forms.StatusStrip
$script:statusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
$statusLabel.Spring = $true
$statusLabel.TextAlign = "MiddleLeft"
$statusLabel.Text = "Double-click a folder to open it. Tick or highlight items, then Copy or Move to the other side."
$script:progress = New-Object System.Windows.Forms.ToolStripProgressBar
$progress.Style = "Marquee"
$progress.Visible = $false
[void]$status.Items.Add($statusLabel)
[void]$status.Items.Add($progress)
$form.Controls.Add($status)

$script:queueBox = New-Object System.Windows.Forms.ListBox
$queueBox.Dock = "Bottom"
$queueBox.Height = 70
$queueBox.Visible = $false
$queueBox.Add_DoubleClick({ Remove-Queued $this.SelectedIndex })
$form.Controls.Add($queueBox)

# The panes fill whatever the bottom bars leave
$layout.BringToFront()

$script:timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 200
$timer.Add_Tick({ Step-Transfer })

$form.Add_KeyDown({
    switch ($_.KeyCode) {
        "F2" { Update-Panes }
        "F5" { Start-Transfer $false }
        "F6" { Start-Transfer $true }
        "F7" { New-Folder }
        "Escape" { Request-Cancel }
        default { return }
    }
    $_.Handled = $true
})

$form.Add_FormClosing({
    if ($script:busy) {
        if (Confirm-Action "Transfers are still running or waiting. Cancel them and close?") { Stop-Transfer }
        else { $_.Cancel = $true }
    }
})

$start = $env:USERPROFILE
Open-Folder $panes[0] $start
Open-Folder $panes[1] $start
Set-ActivePane $panes[0]

$form.Add_Shown({ $form.Activate(); [void]$script:panes[0].List.Focus() })
if (-not $NoShow) { [void]$form.ShowDialog() }
