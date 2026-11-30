# I7.9 correctness-only A/B. Debug-layer FPS is NOT a performance result.
# Launch from ordinary, non-administrator Windows PowerShell 5.1.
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

$base = Join-Path $root ('logs\I79-DEBUG-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
Write-Host 'I7.9 D3D12 correctness comparison: do not compare FPS with I7.8 or between these debug runs.' -ForegroundColor Yellow
Write-Host 'Both tests use the fixed 120-second duration and the 500-MiB / 1-second RAM guard.'
foreach ($run in @(@('A-I75-debug-reference', $false), @('B-I79-debug-restore', $true))) {
    $name = [string]$run[0]
    $experimental = [bool]$run[1]
    $logDir = Join-Path $base $name
    Write-Host "`n=== $name ===" -ForegroundColor Cyan
    $arguments = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner,
        '-GameExe', $GameExe, '-DredFaults', '-MeshBatchArgs',
        '-MeshOutputMB', '512', '-OfflineComputeFallback', '-PsoInspect',
        '-MaxSeconds', '120', '-LogDir', $logDir
    )
    if ($experimental) { $arguments += '-SendStateRestore' }
    & powershell.exe @arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Run $name exited with code $LASTEXITCODE; logs remain in $logDir"
    }
}
Write-Host "`nI7.9 correctness logs: $base" -ForegroundColor Green
Write-Host 'Send both shareable log archives; keep the game executable and assets on this PC.'
