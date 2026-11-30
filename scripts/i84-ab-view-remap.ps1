# I8.4 Pascal: two bounded Safe launches, identical except for opt-in
# shader-visible descriptor remapping in the experimental host.
# No game files leave this computer. Do not run this console as Administrator.
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [string]$ReferenceRoot = 'C:\Users\FireGreen\Downloads\GabeGTA6-I78-windows',
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'

$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$reference = Join-Path $ReferenceRoot 'target\diag\victory.exe'
$referenceRunner = Join-Path $ReferenceRoot 'scripts\i47-one-command-1080ti.ps1'
$experiment = Join-Path $bundle 'target\diag\victory.exe'
$experimentRunner = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$manifest = Join-Path $bundle 'i84-host-sha256.txt'
foreach ($file in @($GameExe, $reference, $referenceRunner, $experiment, $experimentRunner, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "I8.4 missing file: $file"
    }
}
$shaA = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'
$shaB = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($shaB -notmatch '^[0-9A-F]{64}$') { throw 'I8.4 build manifest contains no valid SHA256.' }
if ((Get-FileHash -LiteralPath $reference -Algorithm SHA256).Hash -ne $shaA) {
    throw 'I8.4: wrong I7.8 reference build; the A/B comparison is invalid.'
}
if ((Get-FileHash -LiteralPath $experiment -Algorithm SHA256).Hash -ne $shaB) {
    throw 'I8.4: experimental host does not match the CI build manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I84-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

Write-Host 'I8.4: two 120-second Safe runs; enter the prologue in each, no manual scene markers.'
Write-Host 'Physical RAM watchdog: 500 MiB free, checked every second in both runs.'
Write-Warning 'Experimental sparse remap does not yet recycle physical slots. Stop on severe flicker or GPU device loss.'

$runs = @(
    @{ Name = 'A-I78-reference'; Runner = $referenceRunner; Remap = $false },
    @{ Name = 'B-I84-sparse-remap'; Runner = $experimentRunner; Remap = $true }
)
foreach ($run in $runs) {
    $path = Join-Path $LogDir $run.Name
    New-Item -ItemType Directory -Force -Path $path | Out-Null
    Write-Host "`n=== $($run.Name) ===" -ForegroundColor Cyan
    $args = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $run.Runner,
        '-GameExe', $GameExe, '-DredFaults', '-MeshBatchArgs',
        '-OfflineComputeFallback', '-MeshOutputMB', '512', '-MaxSeconds', '120',
        '-LogDir', $path
    )
    if ($run.Remap) { $args += '-I84ViewRemap' }
    & powershell.exe @args
    if ($LASTEXITCODE -ne 0) {
        throw "I8.4 $($run.Name) failed with PowerShell exit code $LASTEXITCODE; logs: $path"
    }
}
Write-Host "I8.4 A/B complete. Retain both log folders: $LogDir" -ForegroundColor Green
Write-Host 'Do not upload game EXE, RPF or game shader binaries.'
