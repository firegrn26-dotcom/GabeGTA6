# I9.1: same I9.0 Pascal picture and descriptor layout, with DRED automatic
# breadcrumbs on B only. The I7.8 reference remains untouched. Not a fix.
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [string]$ReferenceRoot = 'C:\Users\FireGreen\Downloads\GabeGTA6-I78-windows',
    [ValidateSet('light', 'full')][string]$DredMode = 'light',
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'

$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$reference = Join-Path $ReferenceRoot 'target\diag\victory.exe'
$referenceRunner = Join-Path $ReferenceRoot 'scripts\i47-one-command-1080ti.ps1'
$experiment = Join-Path $bundle 'target\diag\victory.exe'
$experimentRunner = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$manifest = Join-Path $bundle 'i91-host-sha256.txt'
foreach ($file in @($GameExe, $reference, $referenceRunner, $experiment, $experimentRunner, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "I9.1 missing file: $file" }
}
$shaA = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'
$shaB = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($shaB -notmatch '^[0-9A-F]{64}$') { throw 'I9.1 SHA manifest invalid.' }
if ((Get-FileHash -LiteralPath $reference -Algorithm SHA256).Hash -ne $shaA) {
    throw 'I9.1 wrong I7.8 reference host.'
}
if ((Get-FileHash -LiteralPath $experiment -Algorithm SHA256).Hash -ne $shaB) {
    throw 'I9.1 experimental host does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I91-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

Write-Host 'I9.1: 120-second I7.8 reference + 120-second I9.0 sharper picture with DRED breadcrumbs.'
Write-Host 'Safe mode; free-physical-RAM guard 500 MiB polled each second; no manual markers.'
Write-Warning 'DRED breadcrumbs add GPU work. B is for localizing DEVICE_HUNG, not measuring a fair FPS gain.'
Write-Warning 'Do not retry automatically after a driver reset. Preserve logs, not game EXE/RPF/shader files.'
$runs = @(
    @{ Name = 'A-I78-reference'; Runner = $referenceRunner; Experiment = $false },
    @{ Name = 'B-I91-dred-breadcrumbs'; Runner = $experimentRunner; Experiment = $true }
)
$keys = @(
    'GABEGTA6_I86_IDENTITY_LOW_SLOTS',
    'GABEGTA6_I88_RECYCLE_CLEARED_SLOTS',
    'GABEGTA6_I89_SKIP_WIND_COMPUTE',
    'GABEGTA6_I90_COMPACT_IDENTITY_SLOTS',
    'GABEGTA6_I91_DRED_MODE'
)
foreach ($run in $runs) {
    $path = Join-Path $LogDir $run.Name
    New-Item -ItemType Directory -Force -Path $path | Out-Null
    Write-Host "`n=== $($run.Name) ===" -ForegroundColor Cyan
    $launchArgs = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $run.Runner,
        '-GameExe', $GameExe, '-DredFaults', '-MeshBatchArgs',
        '-OfflineComputeFallback', '-MeshOutputMB', '512', '-MaxSeconds', '120',
        '-LogDir', $path
    )
    $prior = @{}
    foreach ($key in $keys) {
        $prior[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        Remove-Item -LiteralPath "Env:\$key" -ErrorAction SilentlyContinue
    }
    try {
        if ($run.Experiment) {
            $launchArgs += '-I84ViewRemap'
            $env:GABEGTA6_I86_IDENTITY_LOW_SLOTS = '1'
            $env:GABEGTA6_I88_RECYCLE_CLEARED_SLOTS = '1'
            $env:GABEGTA6_I90_COMPACT_IDENTITY_SLOTS = '1'
            $env:GABEGTA6_I91_DRED_MODE = $DredMode
        }
        & powershell.exe @launchArgs
        if ($LASTEXITCODE -ne 0) {
            throw "I9.1 $($run.Name) failed with PowerShell exit code $LASTEXITCODE; logs: $path"
        }
    } finally {
        foreach ($key in $keys) {
            [Environment]::SetEnvironmentVariable($key, $prior[$key], 'Process')
        }
    }
    $gameLogs = Join-Path $path 'game'
    $stderrFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.stderr.log' -File)
    $memoryFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.memory.csv' -File)
    if ($stderrFiles.Count -ne 1 -or $memoryFiles.Count -ne 1) {
        throw "I9.1 $($run.Name): expected stderr and memory CSV: $path"
    }
    if ($run.Experiment) {
        foreach ($pattern in @(
            'I8.8 fence-lagged physical slot recycling ON',
            'I9.0 expanded title-view pool',
            'I9.1 DRED auto-breadcrumbs override ON'
        )) {
            if (-not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern $pattern -SimpleMatch -Quiet)) {
                throw "I9.1 $($run.Name): expected mode missing: $pattern; logs: $path"
            }
        }
    }
    if (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern '0x887A0006|VIctory: host GPU failure' -Quiet) {
        if ($run.Experiment -and -not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern 'breadcrumbs (done/count' -SimpleMatch -Quiet)) {
            Write-Warning 'DRED did not return a usable breadcrumb history; the other GPU logs are still preserved.'
        }
        throw "I9.1 $($run.Name): GPU device hung. Preserve both logs, no automatic retry: $path"
    }
    $last = Get-Content -LiteralPath $memoryFiles[0].FullName | Select-Object -Last 1
    $elapsed = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
    if ($elapsed -lt 119) { throw "I9.1 $($run.Name): short run ($elapsed s); logs: $path" }
}
Write-Host "I9.1: both 120-second arms completed; keep logs: $LogDir" -ForegroundColor Green
