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

# ---------------- Network ----------------

# True for \\server on its own, which shows that computer's shared folders
function Test-ServerPath($path) { $path -match '^\\\\[^\\]+\\?$' }

function Test-NetworkPath($path) {
    if ($path.StartsWith('\\')) { return $true }
    try { (New-Object System.IO.DriveInfo([System.IO.Path]::GetPathRoot($path))).DriveType -eq "Network" }
    catch { $false }
}

# Up from a share goes to the computer's share list
function Get-ParentPath($path) {
    if (Test-ServerPath $path) { return $null }
    if ($path -match '^(\\\\[^\\]+)\\[^\\]+\\?$') { return $Matches[1] }
    Split-Path $path -Parent
}

function Get-Shares($server) {
    $lines = @(& net.exe view $server /all 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE) { throw (($lines | Where-Object { $_.Trim() }) -join " ") }
    $listing = $false
    foreach ($line in $lines) {
        if ($line -match '^-{5,}') { $listing = $true; continue }
        if ($listing -and $line -match '^(.+?)\s{2,}Disk\b') {
            $name = $Matches[1]
            [pscustomobject]@{ Name = $name; FullName = "$server\$name"; PSIsContainer = $true
                Attributes = [System.IO.FileAttributes]::Directory; LastWriteTime = $null }
        }
    }
}

function Connect-Network {
    $address = [Microsoft.VisualBasic.Interaction]::InputBox(
        "Computer or NAS address, for example \\MYNAS or \\192.168.1.20\share", "Open network location", "\\").Trim().Trim('"')
    if ($address -and $address -ne "\\") {
        if (-not $address.StartsWith('\\')) { $address = "\\" + $address }
        Open-Folder $script:active $address
        [void]$script:active.List.Focus()
    }
}

# Windows' own dialog, so any password goes to Windows and never through FastCopy
function Show-MapDrive { Start-Process rundll32.exe -ArgumentList "shell32.dll,SHHelpShortcuts_RunDLL Connect" }

# ---------------- Panes ----------------

function Open-Folder($pane, $path, $focusName) {
    try {
        if ($path -match '^[A-Za-z]:$') { $path += "\" }
        if (Test-ServerPath $path) {
            $full = $path.TrimEnd('\')
            $entries = @(Get-Shares $full | Sort-Object Name)
        } else {
            $full = (Get-Item -LiteralPath $path -Force -ErrorAction Stop).FullName
            $entries = @(Get-ChildItem -LiteralPath $full -Force -ErrorAction Stop |
                Sort-Object @{ Expression = { -not $_.PSIsContainer } }, Name)
        }
    } catch {
        $problem = "Cannot open folder:`n$path`n`n$($_.Exception.Message)"
        if ($path.StartsWith('\\')) {
            if (Confirm-Action "$problem`n`nIf it needs a password, open it in Windows Explorer, sign in there, then try again here.`n`nOpen Explorer now?") {
                Start-Process explorer.exe -ArgumentList (Format-Arg $path)
            }
        } else { Show-Message $problem }
        $pane.PathBox.Text = $pane.Path
        return
    }

    $pane.Path = $full
    $pane.PathBox.Text = $full
    $list = $pane.List
    $list.BeginUpdate()
    $list.Items.Clear()

    if (Get-ParentPath $full) {
        $up = $list.Items.Add("[..]", "up")
        $up.Tag = $null
    }
    $pane.Files = 0
    $pane.Folders = 0
    $pane.Bytes = [long]0
    foreach ($entry in $entries) {
        if ($entry.PSIsContainer) {
            $item = $list.Items.Add("[$($entry.Name)]", "folder")
            [void]$item.SubItems.Add("")
            [void]$item.SubItems.Add("<DIR>")
            $pane.Folders++
        } else {
            $base = [System.IO.Path]::GetFileNameWithoutExtension($entry.Name)
            $ext = $entry.Extension.TrimStart('.')
            if (-not $base) { $base = $entry.Name; $ext = "" }
            $item = $list.Items.Add($base, "file")
            [void]$item.SubItems.Add($ext)
            [void]$item.SubItems.Add($entry.Length.ToString("N0"))
            $pane.Files++
            $pane.Bytes += $entry.Length
        }
        $date = if ($entry.LastWriteTime) { $entry.LastWriteTime.ToString("yyyy-MM-dd HH:mm") } else { "" }
        [void]$item.SubItems.Add($date)
        $flags = ""
        foreach ($flag in @(@("ReadOnly", "r"), @("Archive", "a"), @("Hidden", "h"), @("System", "s"))) {
            $flags += if ($entry.Attributes -band [System.IO.FileAttributes]$flag[0]) { $flag[1] } else { "-" }
        }
        [void]$item.SubItems.Add($flags)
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
    Show-Drive $pane
    Update-Footer $pane
}

# Marks the current drive button and shows its free space
function Show-Drive($pane) {
    $root = [System.IO.Path]::GetPathRoot($pane.Path).ToUpper()
    foreach ($button in $pane.Drives.Items) {
        if ($button -is [System.Windows.Forms.ToolStripButton]) { $button.Checked = $button.Tag -eq $root }
    }
    $text = $root
    try {
        $drive = New-Object System.IO.DriveInfo($root)
        if ($drive.IsReady) {
            $text = "[{0}]  {1:N0} k of {2:N0} k free" -f $drive.VolumeLabel, ($drive.AvailableFreeSpace / 1KB), ($drive.TotalSize / 1KB)
        }
    } catch { }
    $pane.Info.Text = $text
}

# The line under each list: how much is ticked out of what is there
function Update-Footer($pane) {
    $bytes = [long]0; $files = 0; $folders = 0
    foreach ($item in $pane.List.CheckedItems) {
        if (-not $item.Tag) { continue }
        if ($item.Tag.PSIsContainer) { $folders++ } else { $files++; $bytes += $item.Tag.Length }
    }
    $pane.Footer.Text = "{0:N0} k / {1:N0} k in {2} / {3} file(s), {4} / {5} dir(s)" -f
        ($bytes / 1KB), ($pane.Bytes / 1KB), $files, $pane.Files, $folders, $pane.Folders
}

function Open-Parent($pane) {
    $parent = Get-ParentPath $pane.Path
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
        Set-Drives $p
        $list = $p.List
        $ticked = @($list.CheckedItems | ForEach-Object { $_.Tag.Name })
        $marked = @($list.SelectedItems | Where-Object { $_.Tag } | ForEach-Object { $_.Tag.Name })
        $focus = if ($list.FocusedItem -and $list.FocusedItem.Tag) { $list.FocusedItem.Tag.Name }
        $top = if ($list.TopItem) { $list.TopItem.Index } else { 0 }

        $before = $p.Path
        $path = $before
        while ($path -and -not (Test-ServerPath $path) -and -not (Test-Path -LiteralPath $path)) { $path = Get-ParentPath $path }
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
    if ($t.Move -and (Test-ServerPath $t.Source)) { return "Whole network shares cannot be moved. Open the share and pick what is inside." }
    if (-not (Test-Path -LiteralPath $t.Destination)) { return "The destination folder does not exist." }
    if (-not $t.Zip -and ($t.Source.TrimEnd('\') -eq $t.Destination.TrimEnd('\') -or (Test-SameFolder $t.Source $t.Destination))) {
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
        Zip = $false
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
    if ($existing) {
        $rule = if ($t.Newer) { "They are replaced only where the source is newer or the same age." } else { "Files with the same name will be overwritten." }
        $question += "`n`n$existing already exist there. $rule"
    }
    if ($t.Mirror) { $question += "`n`nMIRROR IS ON: files inside the destination folders that are not in the source will be DELETED." }
    if ($script:busy) { $question += "`n`nAnother transfer is running, so this one will be added to the queue." }
    # A plain copy with "only if newer" cannot lose anything newer, so it does not ask
    $ask = $move -or $t.Mirror -or -not $t.Newer
    if ($ask -and -not (Confirm-Action $question)) { return }

    $what = if ($items.Count -eq 1) { $items[0].Name } else { "$($items.Count) items" }
    $t.Title = "$($t.Verb) $what  ->  $($t.Destination)"
    [void]$script:waiting.Add($t)

    # Clear the selection so the next one starts fresh
    foreach ($item in @($pane.List.CheckedItems)) { $item.Checked = $false }
    $pane.List.SelectedItems.Clear()

    if ($script:busy) { Update-Queue } else { Start-NextTransfer }
}

# Zips the selection into the other pane's folder; an existing zip is never overwritten
function Start-Zip {
    $pane = $script:active
    $items = @(Get-ChosenItems $pane)
    if (-not $items.Count) { Show-Message "Tick or highlight the files or folders first."; return }

    $t = [pscustomobject]@{
        Verb = "Zip"; Zip = $true; Move = $false; Mirror = $false; Newer = $false
        Items = $items
        Source = $pane.Path
        Destination = (Get-OtherPane).Path
        Log = $script:logBox.Checked
        Title = ""
    }
    $problem = Get-Problem $t
    if ($problem) { Show-Message $problem; return }

    $what = if ($items.Count -eq 1) { $items[0].Name } else { "$($items.Count) items" }
    $t.Title = "Zip $what  ->  $($t.Destination)"
    [void]$script:waiting.Add($t)
    foreach ($item in @($pane.List.CheckedItems)) { $item.Checked = $false }
    $pane.List.SelectedItems.Clear()
    if ($script:busy) { Update-Queue } else { Start-NextTransfer }
}

# Named after the single item, or after the folder the items are in
function Get-ZipPath($t) {
    $base = if ($t.Items.Count -eq 1) {
        if ($t.Items[0].PSIsContainer) { $t.Items[0].Name } else { [System.IO.Path]::GetFileNameWithoutExtension($t.Items[0].Name) }
    } else { (Split-Path $t.Source -Leaf) -replace '[\\/:]', '' }
    if (-not $base) { $base = "archive" }
    $path = Join-Path $t.Destination "$base.zip"
    $n = 2
    while ((Test-Path -LiteralPath $path) -or (Test-Path -LiteralPath "$path.partial")) {
        $path = Join-Path $t.Destination "$base ($n).zip"
        $n++
    }
    $path
}

function Remove-ZipLeftovers {
    foreach ($file in $script:zipSpec, $script:zipPartial) {
        if ($file -and [System.IO.File]::Exists($file)) { [System.IO.File]::Delete($file) }
    }
    $script:zipSpec = $null
    $script:zipPartial = $null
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

    $common = @("/MT:16", "/R:2", "/W:2", "/NP", "/NDL", "/BYTES", "/XJ")
    $script:scans = New-Object System.Collections.Queue
    if ($t.Newer) { $common += "/XO" }
    $network = (Test-NetworkPath $t.Source) -or (Test-NetworkPath $t.Destination)
    if ($network) { $common += "/FFT" }
    if ($t.Log) {
        $logDir = Join-Path $PSScriptRoot "logs"
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        $script:logFile = Join-Path $logDir ("copy_log_{0}.log" -f (Get-Date -Format "yyyyMMdd_HHmmss"))
    }

    $files = @()
    if ($t.Zip) { $script:jobs.Enqueue($t) }
    foreach ($item in @($t.Items | Where-Object { -not $t.Zip })) {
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
            $where = @((Format-Arg $item.FullName), (Format-Arg $target))
            $script:jobs.Enqueue(($where + $extra + $common) -join " ")
            Add-Scan ($where + "/E") $move $t.Newer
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
            Add-Scan (@($head) + $batch) $move $t.Newer
            $batch = @()
            $length = 0
        }
        $batch += Format-Arg $name
        $length += $name.Length + 3
    }
    if ($batch.Count) {
        $script:jobs.Enqueue((@($head) + $batch + $extra + $common) -join " ")
        Add-Scan (@($head) + $batch) $move $t.Newer
    }

    $script:totalBytes = [long]0
    $script:doneBytes = [long]0
    $script:scanning = $false
    $script:started = Get-Date
    Set-Busy $true
    Start-NextJob
    $script:timer.Start()
}

# The scan never carries /MOVE, /MOV or /MIR, and /L makes it list only
function Add-Scan($what, $move, $newer) {
    $options = @("/L", "/NFL", "/NDL", "/NJH", "/BYTES", "/XJ", "/R:0", "/W:0")
    if ($move) { $options += "/IS", "/IT" }
    if ($newer) { $options += "/XO" }
    if ($network) { $options += "/FFT" }
    $script:scans.Enqueue((@($what) + $options) -join " ")
}

function Start-ZipWorker($t) {
    $script:tail = Join-Path ([System.IO.Path]::GetTempPath()) ("fastcopy-" + [guid]::NewGuid().ToString("N") + ".log")
    $script:tailAt = 0
    $script:tailRest = ""
    $out = Get-ZipPath $t
    $script:zipPartial = "$out.partial"
    $script:zipSpec = [System.IO.Path]::ChangeExtension($script:tail, ".json")
    @{ Items = @($t.Items | ForEach-Object { $_.FullName }); Out = $out; Log = $script:tail } |
        ConvertTo-Json | Set-Content -LiteralPath $script:zipSpec -Encoding UTF8
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = "powershell.exe"
    $info.Arguments = "-NoProfile -ExecutionPolicy Bypass -File " +
        (Format-Arg (Join-Path $PSScriptRoot "ZipWorker.ps1")) + " -Spec " + (Format-Arg $script:zipSpec)
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $script:process = [System.Diagnostics.Process]::Start($info)
}

function Start-Robocopy($arguments) {
    $script:tail = Join-Path ([System.IO.Path]::GetTempPath()) ("fastcopy-" + [guid]::NewGuid().ToString("N") + ".log")
    $script:tailAt = 0
    $script:tailRest = ""
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = "robocopy.exe"
    $info.Arguments = "$arguments /UNILOG:" + (Format-Arg $script:tail)
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $script:process = [System.Diagnostics.Process]::Start($info)
}

# Text robocopy has added to the current log since the last call
function Read-Tail {
    if (-not $script:tail -or -not [System.IO.File]::Exists($script:tail)) { return "" }
    $stream = New-Object System.IO.FileStream($script:tail, "Open", "Read", "ReadWrite")
    try {
        $count = $stream.Length - $script:tailAt
        $count -= $count % 2
        if ($count -le 0) { return "" }
        $buffer = New-Object byte[] $count
        [void]$stream.Seek($script:tailAt, "Begin")
        $read = $stream.Read($buffer, 0, $count)
        $script:tailAt += $read
        return [System.Text.Encoding]::Unicode.GetString($buffer, 0, $read).TrimStart([char]0xFEFF)
    } finally {
        $stream.Dispose()
    }
}

# Adds up the sizes of the files robocopy has started on
function Add-Done([switch]$final) {
    $text = $script:tailRest + (Read-Tail)
    # The zip worker reports its own total
    $total = [regex]::Match($text, '(?m)^TOTAL (\d+)')
    if ($total.Success) { $script:totalBytes = [long]$total.Groups[1].Value }
    $end = if ($final) { $text.Length } else { $text.LastIndexOf("`n") + 1 }
    $script:tailRest = $text.Substring($end)
    $pattern = '(?m)^\s*(?:New File|Newer|Older|Same|Tweaked|Modified|Changed)\s+(\d+)\s'
    foreach ($match in [regex]::Matches($text.Substring(0, $end), $pattern, "IgnoreCase")) {
        $script:doneBytes += [long]$match.Groups[1].Value
    }
}

function Close-Job {
    if ($script:scanning) {
        $match = [regex]::Match((Read-Tail), '(?m)^\s*Bytes\s*:\s*\d+\s+(\d+)')
        if ($match.Success) { $script:totalBytes += [long]$match.Groups[1].Value }
    } else {
        Add-Done -final
        if ($script:logFile -and [System.IO.File]::Exists($script:tail)) {
            Add-Content -LiteralPath $script:logFile -Value (Get-Content -LiteralPath $script:tail -Encoding Unicode) -Encoding UTF8
        }
    }
    if ([System.IO.File]::Exists($script:tail)) { [System.IO.File]::Delete($script:tail) }
    Remove-ZipLeftovers
}

# All the measuring runs first, then the copying
function Start-NextJob {
    $script:process = $null
    if ($script:scans.Count) {
        $script:scanning = $true
        Start-Robocopy $script:scans.Dequeue()
    } elseif ($script:jobs.Count) {
        if ($script:scanning) {
            $script:scanning = $false
            $script:started = Get-Date
        }
        $job = $script:jobs.Dequeue()
        if ($job -is [string]) { Start-Robocopy $job } else { Start-ZipWorker $job }
    } else { return }
    Show-Progress
}

function Format-Time([double]$seconds) {
    if ($seconds -ge 3600) { return "{0} h {1} min" -f [math]::Floor($seconds / 3600), [math]::Floor(($seconds % 3600) / 60) }
    if ($seconds -ge 60) { return "{0} min {1} s" -f [math]::Floor($seconds / 60), [math]::Floor($seconds % 60) }
    "{0} s" -f [math]::Ceiling($seconds)
}

function Show-Progress {
    if (-not $script:current) { return }
    $verb = $script:current.Verb
    $queued = if ($script:waiting.Count) { ", $($script:waiting.Count) waiting" } else { "" }
    if ($script:scanning -or $script:totalBytes -le 0) {
        $script:progress.Style = "Marquee"
        $text = if ($script:scanning) { "$($verb): measuring size..." } else { "$($verb): working..." }
        $script:form.Text = "FastCopy"
    } else {
        # A file counts when robocopy starts it, so hold at 99 until the job really ends
        $percent = [int][math]::Min(99, [math]::Floor(100 * $script:doneBytes / $script:totalBytes))
        $elapsed = ((Get-Date) - $script:started).TotalSeconds
        $eta = "estimating time..."
        $speed = ""
        if ($script:doneBytes -gt 0 -and $elapsed -ge 1) { $speed = "$(Format-Size ([long]($script:doneBytes / $elapsed)))/s, " }
        if ($percent -ge 99) { $eta = "finishing..." }
        elseif ($script:doneBytes -gt 0 -and $elapsed -ge 3) {
            $eta = "about " + (Format-Time ($elapsed * ($script:totalBytes - $script:doneBytes) / $script:doneBytes)) + " left"
        }
        $done = Format-Size ([math]::Min($script:doneBytes, $script:totalBytes))
        $text = "$($verb): $percent% - $done of $(Format-Size $script:totalBytes), $speed$eta"
        $script:progress.Style = "Continuous"
        $script:progress.Value = $percent
        $script:form.Text = "$percent% - FastCopy"
    }
    $script:statusLabel.Text = $text + $queued
}

function Step-Transfer {
    if ($script:process) {
        if (-not $script:process.HasExited) {
            if (-not $script:scanning) { Add-Done }
            Show-Progress
            return
        }
        Close-Job
        # Robocopy exit codes: below 8 is success, 8 and above means something failed
        if (-not $script:scanning -and ($script:process.ExitCode -ge 8 -or $script:process.ExitCode -lt 0)) { $script:failures++ }
        Start-NextJob
        if ($script:process) { return }
    }
    $script:timer.Stop()
    $done = $script:current
    $seconds = "{0:N1}" -f ((Get-Date) - $script:started).TotalSeconds
    $left = @($script:moved | Where-Object { Test-Path -LiteralPath $_ }).Count
    $result = "$($done.Verb) done in $seconds s"
    $took = ((Get-Date) - $script:started).TotalSeconds
    if ($script:doneBytes -gt 0 -and $took -gt 0) { $result += " at $(Format-Size ([long]($script:doneBytes / $took)))/s" }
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
        Show-Progress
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
    if ($script:tail -and [System.IO.File]::Exists($script:tail)) { [System.IO.File]::Delete($script:tail) }
    Remove-ZipLeftovers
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
    if (-not $busy) { $script:form.Text = "FastCopy" }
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
$form.Size = New-Object System.Drawing.Size(1200, 760)
$form.MinimumSize = New-Object System.Drawing.Size(900, 500)
$form.StartPosition = "CenterScreen"
$form.KeyPreview = $true
$form.Font = New-Object System.Drawing.Font("Segoe UI", 9)

# Small icons drawn here, so no image files are needed
$script:icons = New-Object System.Windows.Forms.ImageList
$icons.ColorDepth = "Depth32Bit"
function Add-Icon($name, [scriptblock]$draw) {
    $bitmap = New-Object System.Drawing.Bitmap(16, 16)
    $g = [System.Drawing.Graphics]::FromImage($bitmap)
    & $draw $g
    $g.Dispose()
    $script:icons.Images.Add($name, $bitmap)
}
Add-Icon "folder" { param($g)
    $g.FillRectangle([System.Drawing.Brushes]::Goldenrod, 1, 3, 6, 3)
    $g.FillRectangle([System.Drawing.Brushes]::Gold, 1, 5, 14, 9)
    $g.DrawRectangle([System.Drawing.Pens]::DarkGoldenrod, 1, 5, 13, 8)
}
Add-Icon "file" { param($g)
    $g.FillRectangle([System.Drawing.Brushes]::White, 3, 1, 10, 13)
    $g.DrawRectangle([System.Drawing.Pens]::DimGray, 3, 1, 9, 13)
    foreach ($y in 5, 8, 11) { $g.DrawLine([System.Drawing.Pens]::SteelBlue, 5, $y, 10, $y) }
}
Add-Icon "up" { param($g)
    $brush = [System.Drawing.Brushes]::ForestGreen
    $g.FillPolygon($brush, [System.Drawing.Point[]]@(
        (New-Object System.Drawing.Point(8, 1)), (New-Object System.Drawing.Point(14, 8)), (New-Object System.Drawing.Point(2, 8))))
    $g.FillRectangle($brush, 6, 8, 4, 7)
}

$layout = New-Object System.Windows.Forms.TableLayoutPanel
$layout.Dock = "Fill"
$layout.ColumnCount = 2
$layout.RowCount = 1
[void]$layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 50)))
[void]$layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", 50)))
[void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle("Percent", 100)))
$form.Controls.Add($layout)

function Set-Drives($pane) {
    $items = $pane.Drives.Items
    for ($i = $items.Count - 1; $i -ge 0; $i--) {
        if ($items[$i] -is [System.Windows.Forms.ToolStripButton]) { $items.RemoveAt($i) }
    }
    $at = 0
    foreach ($d in [System.IO.DriveInfo]::GetDrives()) {
        $button = New-Object System.Windows.Forms.ToolStripButton
        $button.Text = $d.Name.Substring(0, 1).ToLower()
        $button.Tag = $d.Name.ToUpper()
        $button.ToolTipText = $d.Name
        $button | Add-Member -NotePropertyName Pane -NotePropertyValue $pane
        $button.Add_Click({
            Set-ActivePane $this.Pane
            Open-Folder $this.Pane $this.Tag
            [void]$this.Pane.List.Focus()
        })
        $items.Insert($at++, $button)
    }
    $network = New-Object System.Windows.Forms.ToolStripButton
    $network.Text = "\\"
    $network.ToolTipText = "Open a network computer or NAS"
    $network | Add-Member -NotePropertyName Pane -NotePropertyValue $pane
    $network.Add_Click({ Set-ActivePane $this.Pane; Connect-Network })
    $items.Insert($at, $network)
}

function New-Pane([int]$column) {
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Dock = "Fill"
    $panel.Margin = New-Object System.Windows.Forms.Padding(1)

    $list = New-Object System.Windows.Forms.ListView
    $list.Dock = "Fill"
    $list.View = "Details"
    $list.SmallImageList = $script:icons
    $list.CheckBoxes = $true
    $list.FullRowSelect = $true
    $list.MultiSelect = $true
    $list.HideSelection = $false
    [void]$list.Columns.Add("Name", 250)
    [void]$list.Columns.Add("Ext", 50)
    [void]$list.Columns.Add("Size", 90, "Right")
    [void]$list.Columns.Add("Date", 115)
    [void]$list.Columns.Add("Attr", 45)

    $drives = New-Object System.Windows.Forms.ToolStrip
    $drives.Dock = "Top"
    $drives.GripStyle = "Hidden"
    $drives.RenderMode = "System"

    $info = New-Object System.Windows.Forms.ToolStripLabel
    $info.Alignment = "Right"

    $pathBox = New-Object System.Windows.Forms.TextBox
    $pathBox.Dock = "Top"

    $footer = New-Object System.Windows.Forms.Label
    $footer.Dock = "Bottom"
    $footer.Height = 20
    $footer.TextAlign = "MiddleLeft"

    # The control that fills the space is added first; the last one added docks outermost
    $panel.Controls.AddRange(@($list, $pathBox, $drives, $footer))
    $layout.Controls.Add($panel, $column, 0)

    $pane = [pscustomobject]@{ List = $list; PathBox = $pathBox; Drives = $drives; Info = $info; Footer = $footer
        Path = ""; DoubleClick = $false; Files = 0; Folders = 0; Bytes = [long]0 }
    $list.Tag = $pane
    $pathBox.Tag = $pane

    [void]$drives.Items.Add($info)
    Set-Drives $pane

    $list.Add_Enter({ Set-ActivePane $this.Tag })
    $pathBox.Add_Enter({ Set-ActivePane $this.Tag })
    $list.Add_ItemActivate({ Open-Item $this.Tag })
    $pathBox.Add_KeyDown({
        if ($_.KeyCode -eq "Return") {
            $_.SuppressKeyPress = $true
            Open-Folder $this.Tag $this.Text.Trim().Trim('"')
            $this.Tag.List.Focus()
        }
    })
    # A double-click opens the item, so it must not also tick it. Right-click ticks.
    $list.Add_MouseDown({
        $this.Tag.DoubleClick = $_.Clicks -gt 1
        if ($_.Button -eq "Right") {
            $item = $this.GetItemAt($_.X, $_.Y)
            if ($item -and $item.Tag) { $item.Checked = -not $item.Checked }
        }
    })
    $list.Add_MouseUp({ $this.Tag.DoubleClick = $false })
    $list.Add_ItemCheck({
        $modifiers = [System.Windows.Forms.Control]::ModifierKeys
        if ($this.Tag.DoubleClick -or ($modifiers -band ([System.Windows.Forms.Keys]"Shift, Control")) -or
            ($this.Items[$_.Index].Text -eq "[..]")) {
            $_.NewValue = $_.CurrentValue
        }
    })
    # Ticked files show in red
    $list.Add_ItemChecked({
        $_.Item.ForeColor = if ($_.Item.Checked) { [System.Drawing.Color]::Red } else { $this.ForeColor }
        Update-Footer $this.Tag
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

function Set-Marks([bool]$on) {
    foreach ($item in $script:active.List.Items) { if ($item.Tag) { $item.Checked = $on } }
}

function Edit-File {
    $item = $script:active.List.FocusedItem
    if ($item -and $item.Tag -and -not $item.Tag.PSIsContainer) {
        Start-Process notepad.exe -ArgumentList (Format-Arg $item.Tag.FullName)
    }
}

# Menu and toolbar
$toolbar = New-Object System.Windows.Forms.ToolStrip
$toolbar.GripStyle = "Hidden"
$toolbar.RenderMode = "System"
foreach ($entry in @(
    @("Refresh", { Update-Panes }), @("Copy", { Start-Transfer $false }), @("Move", { Start-Transfer $true }),
    @("Zip", { Start-Zip }), @("New folder", { New-Folder }), @("Mark all", { Set-Marks $true }), @("Unmark all", { Set-Marks $false }))) {
    $button = $toolbar.Items.Add($entry[0])
    $button.Add_Click($entry[1])
}
$form.Controls.Add($toolbar)

$menu = New-Object System.Windows.Forms.MenuStrip
function Add-Menu($title, $entries) {
    $top = New-Object System.Windows.Forms.ToolStripMenuItem($title)
    foreach ($entry in $entries) {
        $child = $top.DropDownItems.Add($entry[0])
        $child.Add_Click($entry[1])
    }
    [void]$menu.Items.Add($top)
}
Add-Menu "&Files" @(@("Copy  (F5)", { Start-Transfer $false }), @("Move  (F6)", { Start-Transfer $true }),
    @("Zip  (F9)", { Start-Zip }), @("New folder  (F7)", { New-Folder }), @("Exit  (Alt+F4)", { $script:form.Close() }))
Add-Menu "&Net" @(@("Open network location...", { Connect-Network }), @("Map network drive...", { Show-MapDrive }))
Add-Menu "&Mark" @(@("Mark all", { Set-Marks $true }), @("Unmark all", { Set-Marks $false }))
Add-Menu "&Show" @(, @("Refresh  (F2)", { Update-Panes }))
Add-Menu "&Help" @(, @("Keys", { Show-Message "Enter open, Backspace up, Tab other side.`nInsert or right-click marks a file.`nF3 view, F4 edit, F5 copy, F6 move, F7 new folder, F9 zip, Esc cancel." }))
$form.Controls.Add($menu)
$form.MainMenuStrip = $menu

# Options, queue, status and the function key bar, from top to bottom
$options = New-Object System.Windows.Forms.FlowLayoutPanel
$options.Dock = "Bottom"
$options.AutoSize = $true
$form.Controls.Add($options)

function New-Checkbox($text) {
    $box = New-Object System.Windows.Forms.CheckBox
    $box.Text = $text
    $box.AutoSize = $true
    $box.Margin = New-Object System.Windows.Forms.Padding(8, 5, 8, 0)
    $options.Controls.Add($box)
    $box
}

$script:newerBox = New-Checkbox "Copy only if newer"
$newerBox.Checked = $true
$script:mirrorBox = New-Checkbox "Mirror folders on copy (deletes extras)"
$script:logBox = New-Checkbox "Write log file"
$script:cancelButton = New-Object System.Windows.Forms.Button
$cancelButton.Text = "Esc Cancel"
$cancelButton.AutoSize = $true
$cancelButton.Enabled = $false
$cancelButton.Add_Click({ Request-Cancel })
$options.Controls.Add($cancelButton)

$script:queueBox = New-Object System.Windows.Forms.ListBox
$queueBox.Dock = "Bottom"
$queueBox.Height = 70
$queueBox.Visible = $false
$queueBox.Add_DoubleClick({ Remove-Queued $this.SelectedIndex })
$form.Controls.Add($queueBox)

$status = New-Object System.Windows.Forms.StatusStrip
$status.SizingGrip = $false
$script:statusLabel = New-Object System.Windows.Forms.ToolStripStatusLabel
$statusLabel.Spring = $true
$statusLabel.TextAlign = "MiddleLeft"
$statusLabel.Text = "Ready"
$script:progress = New-Object System.Windows.Forms.ToolStripProgressBar
$progress.Style = "Marquee"
$progress.Size = New-Object System.Drawing.Size(220, 16)
$progress.Visible = $false
[void]$status.Items.Add($statusLabel)
[void]$status.Items.Add($progress)
$form.Controls.Add($status)

$keys = New-Object System.Windows.Forms.TableLayoutPanel
$keys.Dock = "Bottom"
$keys.Height = 30
$keys.RowCount = 1
$functions = @(
    @("F3 View", { Open-Item $script:active }), @("F4 Edit", { Edit-File }), @("F5 Copy", { Start-Transfer $false }),
    @("F6 Move", { Start-Transfer $true }), @("F7 NewFolder", { New-Folder }), @("F9 Zip", { Start-Zip }),
    @("Alt+F4 Exit", { $script:form.Close() }))
$keys.ColumnCount = $functions.Count
foreach ($entry in $functions) {
    [void]$keys.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle("Percent", (100 / $functions.Count))))
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $entry[0]
    $button.Dock = "Fill"
    $button.Margin = New-Object System.Windows.Forms.Padding(0)
    $button.FlatStyle = "Flat"
    $button.FlatAppearance.BorderColor = [System.Drawing.SystemColors]::ControlDark
    $button.Add_Click($entry[1])
    $keys.Controls.Add($button)
}
$form.Controls.Add($keys)

# The panes fill whatever the bars leave
$layout.BringToFront()

$script:timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 200
$timer.Add_Tick({ Step-Transfer })

$form.Add_KeyDown({
    if ($_.Alt) { return }
    switch ($_.KeyCode) {
        "F2" { Update-Panes }
        "F3" { Open-Item $script:active }
        "F4" { Edit-File }
        "F5" { Start-Transfer $false }
        "F6" { Start-Transfer $true }
        "F7" { New-Folder }
        "F9" { Start-Zip }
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

# The name column takes the space the other columns leave
function Set-Columns {
    foreach ($p in $script:panes) {
        $p.List.Columns[0].Width = [math]::Max(150, $p.List.ClientSize.Width - 50 - 90 - 115 - 45 - 4)
    }
}
$form.Add_Resize({ Set-Columns })

$start = $env:USERPROFILE
Open-Folder $panes[0] $start
Open-Folder $panes[1] $start
Set-ActivePane $panes[0]

$form.Add_Shown({ $form.Activate(); Set-Columns; [void]$script:panes[0].List.Focus() })
if (-not $NoShow) { [void]$form.ShowDialog() }
