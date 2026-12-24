# Command-line fast copy (robocopy, 16 threads)
param(
    [Parameter(Mandatory)][string]$Source,
    [Parameter(Mandatory)][string]$Destination
)

if (-not (Test-Path -LiteralPath $Source)) {
    Write-Host "Source not found: $Source" -ForegroundColor Red
    exit 1
}

$started = Get-Date
robocopy $Source $Destination /E /MT:16 /R:3 /W:5 /NP /NFL /NDL
$code = $LASTEXITCODE
$seconds = "{0:N1}" -f ((Get-Date) - $started).TotalSeconds

# Robocopy exit codes: below 8 is success
if ($code -ge 8) {
    Write-Host "FAILED (robocopy exit code $code)" -ForegroundColor Red
    exit 1
}
Write-Host "Done in $seconds s" -ForegroundColor Green
exit 0
