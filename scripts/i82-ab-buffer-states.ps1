# I8.2 GTX 1080 Ti: tracked host-buffer GPU states vs untouched I7.8.
# No game files are packaged; both 120-second runs retain the existing
# 500-MiB free-physical-memory watchdog at 1-second polling intervals.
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
if ($actualRefSha -ne $expectedRefSha) { throw "I7.8 reference SHA mismatch: $actualRefSha" }
$experimentalShaPath = Join-Path $experimentalRoot 'target\diag\victory.sha256'
if (-not (Test-Path -LiteralPath $experimentalShaPath -PathType Leaf)) {
    throw "I8.2 CI artifact SHA file missing: $experimentalShaPath"
}
$expectedExperimentalSha = (Get-Content -LiteralPath $experimentalShaPath -Raw).Trim().ToUpperInvariant()
$actualExperimentalSha = (Get-FileHash -LiteralPath $experimentalHost -Algorithm SHA256).Hash.ToUpperInvariant()
if ($actualExperimentalSha -ne $expectedExperimentalSha) {
    throw "I8.2 experimental host SHA mismatch: $actualExperimentalSha"
}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run in ordinary, non-admin Windows PowerShell 5.1.'
}
$free = [math]::Round((Get-PSDrive -Name C).Free / 1GB, 2)
if ($free -lt $MinFreeDiskGiB) { throw "Only $free GiB free on C:. Need $MinFreeDiskGiB GiB." }

$base = Join-Path $experimentalRoot ('logs\I82-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$runs = @(
    @('A-I78-reference-buffer-states', $referenceRunner, '0'),
    @('B-I82-tracked-buffer-states', $experimentalRunner, '1')
)
Write-Host 'I8.2: two 120-second Safe runs; only B tracks title-buffer UAV/read states.' -ForegroundColor Cyan
Write-Host '500 MiB free physical RAM guard, checked every second. No manual scene markers.'
foreach ($run in $runs) {
    $name = [string]$run[0]
    $runner = [string]$run[1]
    $logDir = Join-Path $base $name
    Write-Host "`n=== $name ===" -ForegroundColor Cyan
    # Each child process inherits its own explicit experimental setting.
    # The reference executable ignores this variable entirely.
    $env:VICTORY_I82_BUFFER_STATES = [string]$run[2]
    $arguments = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner,
        '-GameExe', $GameExe, '-DredFaults', '-MeshBatchArgs',
        '-MeshOutputMB', '512', '-OfflineComputeFallback',
        '-MaxSeconds', '120', '-LogDir', $logDir
    )
    & powershell.exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "Run $name exited with $LASTEXITCODE; logs: $logDir" }
}
Write-Host "`nI8.2 A/B complete; preserve both log archives at: $base" -ForegroundColor Green
Write-Host 'Do not upload game EXE, RPF or game shader binaries.'
