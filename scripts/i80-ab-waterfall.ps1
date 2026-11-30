# I8.0 (I80) GTX 1080 Ti performance A/B: same Safe options, two compiled hosts.
# Existing I7.8 reference executable is required; no game files are packaged.
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [string]$ReferenceRoot = 'C:\Users\FireGreen\Downloads\GabeGTA6-I78-windows',
    [ValidateRange(15, 200)][int]$MinFreeDiskGiB = 15
)

$ErrorActionPreference = 'Stop'
$experimentalRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$referenceRunner = Join-Path $ReferenceRoot 'scripts\i47-one-command-1080ti.ps1'
$referenceHost = Join-Path $ReferenceRoot 'target\diag\victory.exe'
$experimentalRunner = Join-Path $experimentalRoot 'scripts\i47-one-command-1080ti.ps1'
$experimentalHost = Join-Path $experimentalRoot 'target\diag\victory.exe'
foreach ($item in @($GameExe, $referenceRunner, $referenceHost, $experimentalRunner, $experimentalHost)) {
    if (-not (Test-Path -LiteralPath $item -PathType Leaf)) { throw "File not found: $item" }
}
$expectedRefSha = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'
$actualRefSha = (Get-FileHash -LiteralPath $referenceHost -Algorithm SHA256).Hash.ToUpperInvariant()
if ($actualRefSha -ne $expectedRefSha) { throw "I7.8 reference host SHA mismatch: $actualRefSha" }
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run in ordinary, non-admin Windows PowerShell 5.1.'
}
$free = [math]::Round((Get-PSDrive -Name C).Free / 1GB, 2)
if ($free -lt $MinFreeDiskGiB) { throw "Only $free GiB free on C:. Need $MinFreeDiskGiB GiB." }

$base = Join-Path $experimentalRoot ('logs\I80-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$runs = @(
    @('A-I78-original-waterfall', $referenceRunner),
    @('B-I80-proven-waterfall-shape', $experimentalRunner)
)
Write-Host 'I80: two 120-second Safe runs. Enter the prologue in both; no manual markers.' -ForegroundColor Cyan
Write-Host 'The free-physical-RAM guard remains 500 MiB, checked every second.'
foreach ($run in $runs) {
    $name = [string]$run[0]
    $runner = [string]$run[1]
    $logDir = Join-Path $base $name
    Write-Host "`n=== $name ===" -ForegroundColor Cyan
    $arguments = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner,
        '-GameExe', $GameExe, '-DredFaults', '-MeshBatchArgs',
        '-MeshOutputMB', '512', '-OfflineComputeFallback',
        '-MaxSeconds', '120', '-LogDir', $logDir
    )
    & powershell.exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "Run $name exited with $LASTEXITCODE; logs: $logDir" }
}
Write-Host "`nI80 A/B complete. Keep both log archives: $base" -ForegroundColor Green
Write-Host 'Do not upload game EXE, RPF, or game shader binaries.'
