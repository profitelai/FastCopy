# File Copy GUI - Total Commander Style
# Simple visual interface for file copying

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Create main form
$form = New-Object System.Windows.Forms.Form
$form.Text = "File Copy Manager - Total Commander Style"
$form.Size = New-Object System.Drawing.Size(1000, 700)
$form.StartPosition = "CenterScreen"
$form.FormBorderStyle = "FixedDialog"
$form.MaximizeBox = $false

# Create main panel
$mainPanel = New-Object System.Windows.Forms.Panel
$mainPanel.Dock = "Fill"
$mainPanel.Padding = New-Object System.Windows.Forms.Padding(10)
$form.Controls.Add($mainPanel)

# Create top panel for buttons
$topPanel = New-Object System.Windows.Forms.Panel
$topPanel.Height = 50
$topPanel.Dock = "Top"
$mainPanel.Controls.Add($topPanel)

# Create copy button
$copyButton = New-Object System.Windows.Forms.Button
$copyButton.Text = "COPY"
$copyButton.Size = New-Object System.Drawing.Size(100, 40)
$copyButton.Location = New-Object System.Drawing.Point(450, 5)
$copyButton.BackColor = [System.Drawing.Color]::LightGreen
$copyButton.Font = New-Object System.Drawing.Font("Arial", 10, [System.Drawing.FontStyle]::Bold)
$topPanel.Controls.Add($copyButton)

# Create status label
$statusLabel = New-Object System.Windows.Forms.Label
$statusLabel.Text = "Ready to copy files..."
$statusLabel.Size = New-Object System.Drawing.Size(200, 20)
$statusLabel.Location = New-Object System.Drawing.Point(10, 15)
$topPanel.Controls.Add($statusLabel)

# Create middle panel for file browsers
$middlePanel = New-Object System.Windows.Forms.Panel
$middlePanel.Dock = "Fill"
$middlePanel.Padding = New-Object System.Windows.Forms.Padding(5)
$mainPanel.Controls.Add($middlePanel)

# Create left panel (source)
$leftPanel = New-Object System.Windows.Forms.Panel
$leftPanel.Width = 480
$leftPanel.Dock = "Left"
$leftPanel.BorderStyle = "FixedSingle"
$middlePanel.Controls.Add($leftPanel)

# Left panel title
$leftTitle = New-Object System.Windows.Forms.Label
$leftTitle.Text = "SOURCE (Left Side)"
$leftTitle.Size = New-Object System.Drawing.Size(200, 20)
$leftTitle.Location = New-Object System.Drawing.Point(10, 5)
$leftTitle.Font = New-Object System.Drawing.Font("Arial", 10, [System.Drawing.FontStyle]::Bold)
$leftTitle.ForeColor = [System.Drawing.Color]::Blue
$leftPanel.Controls.Add($leftTitle)

# Left path textbox
$leftPathBox = New-Object System.Windows.Forms.TextBox
$leftPathBox.Size = New-Object System.Drawing.Size(350, 25)
$leftPathBox.Location = New-Object System.Drawing.Point(10, 30)
$leftPathBox.Text = "C:\Projects"
$leftPanel.Controls.Add($leftPathBox)

# Left browse button
$leftBrowseButton = New-Object System.Windows.Forms.Button
$leftBrowseButton.Text = "Browse..."
$leftBrowseButton.Size = New-Object System.Drawing.Size(80, 25)
$leftBrowseButton.Location = New-Object System.Drawing.Point(370, 30)
$leftPanel.Controls.Add($leftBrowseButton)

# Left file list
$leftFileList = New-Object System.Windows.Forms.ListBox
$leftFileList.Size = New-Object System.Drawing.Size(460, 400)
$leftFileList.Location = New-Object System.Drawing.Point(10, 65)
$leftFileList.SelectionMode = "MultiExtended"
$leftPanel.Controls.Add($leftFileList)

# Create right panel (destination)
$rightPanel = New-Object System.Windows.Forms.Panel
$rightPanel.Width = 480
$rightPanel.Dock = "Right"
$rightPanel.BorderStyle = "FixedSingle"
$middlePanel.Controls.Add($rightPanel)

# Right panel title
$rightTitle = New-Object System.Windows.Forms.Label
$rightTitle.Text = "DESTINATION (Right Side)"
$rightTitle.Size = New-Object System.Drawing.Size(200, 20)
$rightTitle.Location = New-Object System.Drawing.Point(10, 5)
$rightTitle.Font = New-Object System.Drawing.Font("Arial", 10, [System.Drawing.FontStyle]::Bold)
$rightTitle.ForeColor = [System.Drawing.Color]::Red
$rightPanel.Controls.Add($rightTitle)

# Right path textbox
$rightPathBox = New-Object System.Windows.Forms.TextBox
$rightPathBox.Size = New-Object System.Drawing.Size(350, 25)
$rightPathBox.Location = New-Object System.Drawing.Point(10, 30)
$rightPathBox.Text = "F:\Projects"
$rightPanel.Controls.Add($rightPathBox)

# Right browse button
$rightBrowseButton = New-Object System.Windows.Forms.Button
$rightBrowseButton.Text = "Browse..."
$rightBrowseButton.Size = New-Object System.Drawing.Size(80, 25)
$rightBrowseButton.Location = New-Object System.Drawing.Point(370, 30)
$rightPanel.Controls.Add($rightBrowseButton)

# Right file list
$rightFileList = New-Object System.Windows.Forms.ListBox
$rightFileList.Size = New-Object System.Drawing.Size(460, 400)
$rightFileList.Location = New-Object System.Drawing.Point(10, 65)
$rightFileList.SelectionMode = "MultiExtended"
$rightPanel.Controls.Add($rightFileList)

# Create bottom panel for options
$bottomPanel = New-Object System.Windows.Forms.Panel
$bottomPanel.Height = 100
$bottomPanel.Dock = "Bottom"
$bottomPanel.BorderStyle = "FixedSingle"
$mainPanel.Controls.Add($bottomPanel)

# Copy options
$mirrorCheckbox = New-Object System.Windows.Forms.CheckBox
$mirrorCheckbox.Text = "Mirror (delete extra files in destination)"
$mirrorCheckbox.Size = New-Object System.Drawing.Size(300, 20)
$mirrorCheckbox.Location = New-Object System.Drawing.Point(10, 10)
$bottomPanel.Controls.Add($mirrorCheckbox)

$incrementalCheckbox = New-Object System.Windows.Forms.CheckBox
$incrementalCheckbox.Text = "Incremental (only new/changed files)"
$incrementalCheckbox.Size = New-Object System.Drawing.Size(300, 20)
$incrementalCheckbox.Location = New-Object System.Drawing.Point(10, 35)
$bottomPanel.Controls.Add($incrementalCheckbox)

$logCheckbox = New-Object System.Windows.Forms.CheckBox
$logCheckbox.Text = "Create log file"
$logCheckbox.Size = New-Object System.Drawing.Size(150, 20)
$logCheckbox.Location = New-Object System.Drawing.Point(10, 60)
$logCheckbox.Checked = $true
$bottomPanel.Controls.Add($logCheckbox)

# Progress bar
$progressBar = New-Object System.Windows.Forms.ProgressBar
$progressBar.Size = New-Object System.Drawing.Size(400, 20)
$progressBar.Location = New-Object System.Drawing.Point(200, 10)
$progressBar.Visible = $false
$bottomPanel.Controls.Add($progressBar)

# Dock the middle panel last so it does not cover the COPY button
$middlePanel.BringToFront()

# Functions
function Load-Directory {
    param($path, $listBox)
    
    try {
        $listBox.Items.Clear()
        
        if (Test-Path $path) {
            # Add parent directory
            $parent = Split-Path $path -Parent
            if ($parent -and $parent -ne $path) {
                $listBox.Items.Add("[DIR] ..")
            }
            
            # Add directories
            Get-ChildItem $path -Directory | ForEach-Object {
                $listBox.Items.Add("[DIR] $($_.Name)")
            }
            
            # Add files
            Get-ChildItem $path -File | ForEach-Object {
                $size = if ($_.Length -gt 1GB) { "{0:N2} GB" -f ($_.Length / 1GB) }
                       elseif ($_.Length -gt 1MB) { "{0:N2} MB" -f ($_.Length / 1MB) }
                       elseif ($_.Length -gt 1KB) { "{0:N2} KB" -f ($_.Length / 1KB) }
                       else { "$($_.Length) B" }
                $listBox.Items.Add("[FILE] $($_.Name) ($size)")
            }
        } else {
            $listBox.Items.Add("[ERROR] Path not found: $path")
        }
    } catch {
        $listBox.Items.Add("[ERROR] Error loading directory: $($_.Exception.Message)")
    }
}

function Browse-Folder {
    param($textBox)
    
    $folderBrowser = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderBrowser.Description = "Select folder"
    $folderBrowser.SelectedPath = $textBox.Text
    
    if ($folderBrowser.ShowDialog() -eq "OK") {
        $textBox.Text = $folderBrowser.SelectedPath
    }
}

function Start-Copy {
    $source = $leftPathBox.Text.Trim()
    $destination = $rightPathBox.Text.Trim()
    
    if (-not $source -or -not $destination) {
        [System.Windows.Forms.MessageBox]::Show("Please select both source and destination paths!", "Error", "OK", "Error")
        return
    }
    
    if (-not (Test-Path $source)) {
        [System.Windows.Forms.MessageBox]::Show("Source path does not exist!", "Error", "OK", "Error")
        return
    }
    
    # Create destination if it doesn't exist
    if (-not (Test-Path $destination)) {
        try {
            New-Item -ItemType Directory -Path $destination -Force | Out-Null
        } catch {
            [System.Windows.Forms.MessageBox]::Show("Cannot create destination directory!", "Error", "OK", "Error")
            return
        }
    }
    
    # Build robocopy command
    $logDir = Join-Path $PSScriptRoot "logs"
    $script:logFile = Join-Path $logDir ("copy_log_{0}.log" -f (Get-Date -Format "yyyyMMdd_HHmmss"))
    
    # Quote paths; a trailing backslash must be doubled or it swallows the closing quote
    $quote = { param($p) '"' + ($p -replace '(\\+)$', '$1$1') + '"' }
    $robocopyParams = @((& $quote $source), (& $quote $destination), "/E", "/MT:16", "/R:3", "/W:5")
    
    if ($mirrorCheckbox.Checked) {
        $robocopyParams += "/MIR"
    }
    
    if ($incrementalCheckbox.Checked) {
        $robocopyParams += "/XO"
    }
    
    if ($logCheckbox.Checked) {
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        $robocopyParams += "/LOG:" + (& $quote $script:logFile)
    }
    
    # Show progress
    $progressBar.Visible = $true
    $progressBar.Style = "Marquee"
    $copyButton.Enabled = $false
    $statusLabel.Text = "Copying files... Please wait..."
    
    # Start robocopy without a console window
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = "robocopy.exe"
    $startInfo.Arguments = $robocopyParams -join " "
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $script:copyStarted = Get-Date
    $script:copyProcess = [System.Diagnostics.Process]::Start($startInfo)
    
    # Script scope: the tick handler runs after this function has returned
    $script:copyTimer = New-Object System.Windows.Forms.Timer
    $script:copyTimer.Interval = 250
    $script:copyTimer.Add_Tick({
        if (-not $script:copyProcess.HasExited) { return }
        $script:copyTimer.Stop()
        $script:copyTimer.Dispose()
        
        $code = $script:copyProcess.ExitCode
        $seconds = "{0:N1}" -f ((Get-Date) - $script:copyStarted).TotalSeconds
        $progressBar.Visible = $false
        $copyButton.Enabled = $true
        
        # Robocopy exit codes: below 8 is success, 8 and above means something failed
        if ($code -ge 8) {
            $statusLabel.Text = "ERROR: Copy failed (exit code $code)"
        } elseif ($code -band 1) {
            $statusLabel.Text = "SUCCESS: Files copied in $seconds s"
        } else {
            $statusLabel.Text = "SUCCESS: Nothing new to copy"
        }
        Load-Directory $rightPathBox.Text $rightFileList
        
        if ($logCheckbox.Checked) {
            [System.Windows.Forms.MessageBox]::Show("$($statusLabel.Text)`nLog file: $($script:logFile)", "Copy Result", "OK", "Information")
        }
    })
    $script:copyTimer.Start()
}

# Event handlers
$leftBrowseButton.Add_Click({
    Browse-Folder $leftPathBox
    Load-Directory $leftPathBox.Text $leftFileList
})

$rightBrowseButton.Add_Click({
    Browse-Folder $rightPathBox
    Load-Directory $rightPathBox.Text $rightFileList
})

$leftPathBox.Add_TextChanged({
    Load-Directory $leftPathBox.Text $leftFileList
})

$rightPathBox.Add_TextChanged({
    Load-Directory $rightPathBox.Text $rightFileList
})

$copyButton.Add_Click({
    Start-Copy
})

# Load initial directories
Load-Directory $leftPathBox.Text $leftFileList
Load-Directory $rightPathBox.Text $rightFileList

# Show form
$form.Add_Shown({$form.Activate()})
[System.Windows.Forms.Application]::Run($form)
