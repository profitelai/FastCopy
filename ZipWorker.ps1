# Builds one zip file for FastCopy. Runs as its own process so the window stays responsive.
param([Parameter(Mandatory)][string]$Spec)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression
$job = Get-Content -LiteralPath $Spec -Raw -Encoding UTF8 | ConvertFrom-Json

# Progress goes to the log the window reads
$stream = New-Object System.IO.FileStream($job.Log, "Create", "Write", "ReadWrite")
$log = New-Object System.IO.StreamWriter($stream, [System.Text.Encoding]::Unicode)
$log.AutoFlush = $true

# These formats are already compressed, so they are only stored
$stored = ".zip .7z .rar .gz .jpg .jpeg .png .gif .webp .heic .mp3 .m4a .mp4 .mov .mkv .avi .docx .xlsx .pptx .pdf".Split(" ")

$failed = 0
$partial = $job.Out + ".partial"
try {
    # List everything first so the window can show a percentage
    $entries = New-Object System.Collections.ArrayList
    $pending = New-Object System.Collections.Stack
    foreach ($path in @($job.Items)) {
        $item = Get-Item -LiteralPath $path -Force
        $pending.Push(@($item, $item.Name))
    }
    $total = [long]0
    while ($pending.Count) {
        $item, $name = $pending.Pop()
        if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint -and $item.PSIsContainer) { continue }
        if (-not $item.PSIsContainer) {
            [void]$entries.Add(@($item, $name))
            $total += $item.Length
            continue
        }
        try { $children = @(Get-ChildItem -LiteralPath $item.FullName -Force) }
        catch { $failed++; $log.WriteLine("ERROR $($item.FullName): $($_.Exception.Message)"); continue }
        if (-not $children.Count) { [void]$entries.Add(@($item, "$name/")) }
        foreach ($child in $children) { $pending.Push(@($child, "$name/$($child.Name)")) }
    }
    $log.WriteLine("TOTAL $total")

    $output = New-Object System.IO.FileStream($partial, "CreateNew")
    $zip = New-Object System.IO.Compression.ZipArchive($output, [System.IO.Compression.ZipArchiveMode]::Create)
    $buffer = New-Object byte[] (4MB)
    try {
        foreach ($pair in $entries) {
            $file, $name = $pair
            if ($file.PSIsContainer) { [void]$zip.CreateEntry($name); continue }
            try { $in = New-Object System.IO.FileStream($file.FullName, "Open", "Read", "ReadWrite") }
            catch { $failed++; $log.WriteLine("ERROR $($file.FullName): $($_.Exception.Message)"); continue }
            try {
                $level = if ($stored -contains $file.Extension) { "NoCompression" } else { "Fastest" }
                $entry = $zip.CreateEntry($name, [System.IO.Compression.CompressionLevel]$level)
                try { $entry.LastWriteTime = $file.LastWriteTime } catch { }
                $target = $entry.Open()
                try {
                    while (($read = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
                        $target.Write($buffer, 0, $read)
                        $log.WriteLine("  New File  $read  $name")
                    }
                } finally { $target.Dispose() }
            } finally { $in.Dispose() }
        }
    } finally {
        $zip.Dispose()
        $output.Dispose()
    }
    [System.IO.File]::Move($partial, $job.Out)
} catch {
    $log.WriteLine("ERROR $($_.Exception.Message)")
    if ([System.IO.File]::Exists($partial)) { [System.IO.File]::Delete($partial) }
    $failed = 16
} finally {
    $log.Dispose()
}
if ($failed) { exit 8 }
exit 0
