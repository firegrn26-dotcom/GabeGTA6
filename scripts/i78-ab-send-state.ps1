# I7.8: two bounded, matched Safe runs on the user's Windows machine.
# Run in an ordinary (non-admin) PowerShell. The game never leaves the PC.
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [ValidateRange(15, 200)][int]$MinFreeDiskGiB = 15
)

$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$runner = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$hostExe = Join-Path $root 'target\diag\victory.exe'
foreach ($item in @($GameExe, $runner, $hostExe)) {
    if (-not (Test-Path -LiteralPath $item -PathType Leaf)) {
        throw "File not found: $item"
    }
}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this comparison in a non-admin PowerShell.'
}
$free = [math]::Round((Get-PSDrive -Name C).Free / 1GB, 2)
if ($free -lt $MinFreeDiskGiB) {
    throw "Only $free GiB free on C:. Free at least $MinFreeDiskGiB GiB before testing."
}

$base = Join-Path $root ('logs\I78-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
foreach ($run in @(@('A-I75-reference', $false), @('B-I78-restore', $true))) {
    $name = [string]$run[0]
    $experimental = [bool]$run[1]
    $logDir = Join-Path $base $name
    Write-Host "`n=== $name ===" -ForegroundColor Cyan
    $arguments = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner,
        '-GameExe', $GameExe, '-DredFaults', '-MeshBatchArgs',
        '-MeshOutputMB', '512', '-OfflineComputeFallback',
        '-MaxSeconds', '120', '-LogDir', $logDir
    )
    if ($experimental) { $arguments += '-SendStateRestore' }
    & powershell.exe @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Run $name exited with code $LASTEXITCODE; logs remain in $logDir"
    }
}
Write-Host "`nBoth bounded tests completed: $base" -ForegroundColor Green
Write-Host 'Preserve both I47-shareable-logs.zip archives. Do not upload game assets or .wpix files.'
