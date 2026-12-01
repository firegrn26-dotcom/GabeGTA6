# I9.2: isolate the DRED-identified Pascal ExecuteIndirect DRAW without
# deleting the pass or disabling the improved I9.0 view remapping. One
# 120-second experimental arm; I9.1's two already-recorded arms are the
# reference (avoid a guaranteed GPU reset before this attempt).
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'

$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$runner = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$hostExe = Join-Path $bundle 'target\diag\victory.exe'
$manifest = Join-Path $bundle 'i92-host-sha256.txt'
foreach ($file in @($GameExe, $runner, $hostExe, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "I9.2 missing file: $file"
    }
}
$sha = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($sha -notmatch '^[0-9A-F]{64}$') { throw 'I9.2 host SHA256 manifest invalid' }
if ((Get-FileHash -LiteralPath $hostExe -Algorithm SHA256).Hash -ne $sha) {
    throw 'I9.2 host executable does not match the CI manifest'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I92-SERIAL-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
$testDir = Join-Path $LogDir 'B-I92-serial-indirect-draw'
New-Item -ItemType Directory -Force -Path $testDir | Out-Null

Write-Host 'I9.2: one 120-second Safe Pascal run; same improved I9.0/I9.1 picture.'
Write-Host 'Only DRED-identified indirect DRAW uses a standalone GPU argument clamp and barriers.'
Write-Host 'Free physical RAM: guard 500 MiB polled every second; no manual prologue markers.'
Write-Warning 'I9.1 reference already hung after ~59 s; do not repeat it or this test automatically after a driver reset.'
Write-Warning 'Experimental GPU path: a DEVICE_HUNG is still possible. Keep the error logs.'

$keys = @(
    'GABEGTA6_I86_IDENTITY_LOW_SLOTS',
    'GABEGTA6_I88_RECYCLE_CLEARED_SLOTS',
    'GABEGTA6_I89_SKIP_WIND_COMPUTE',
    'GABEGTA6_I90_COMPACT_IDENTITY_SLOTS',
    'GABEGTA6_I91_DRED_MODE',
    'GABEGTA6_I92_SERIAL_SUSPECT_DRAW'
)
$prior = @{}
foreach ($key in $keys) {
    $prior[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
    [Environment]::SetEnvironmentVariable($key, $null, 'Process')
}
try {
    $env:GABEGTA6_I86_IDENTITY_LOW_SLOTS = '1'
    $env:GABEGTA6_I88_RECYCLE_CLEARED_SLOTS = '1'
    $env:GABEGTA6_I90_COMPACT_IDENTITY_SLOTS = '1'
    $env:GABEGTA6_I91_DRED_MODE = 'light'
    $env:GABEGTA6_I92_SERIAL_SUSPECT_DRAW = '1'

    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner `
        -GameExe $GameExe -DredFaults -MeshBatchArgs -OfflineComputeFallback `
        -MeshOutputMB 512 -I84ViewRemap -MaxSeconds 120 -LogDir $testDir
    if ($LASTEXITCODE -ne 0) {
        throw "I9.2 bounded game launcher exited $LASTEXITCODE. Logs: $testDir"
    }
} finally {
    foreach ($key in $keys) {
        [Environment]::SetEnvironmentVariable($key, $prior[$key], 'Process')
    }
}

$gameLogs = Join-Path $testDir 'game'
$stderrFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.stderr.log' -File)
$memoryFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.memory.csv' -File)
if ($stderrFiles.Count -ne 1 -or $memoryFiles.Count -ne 1) {
    throw "I9.2 expected one stderr log and one memory CSV. Logs: $testDir"
}
$stderr = $stderrFiles[0].FullName
foreach ($marker in @(
    'I8.8 fence-lagged physical slot recycling ON',
    'I9.0 expanded title-view pool',
    'I9.1 DRED auto-breadcrumbs override ON',
    'I9.2 Pascal suspect indirect DRAW isolation ON',
    'I9.2 suspect ExecuteIndirect DRAW uses standalone GPU clamp and barriers'
)) {
    if (-not (Select-String -LiteralPath $stderr -Pattern $marker -SimpleMatch -Quiet)) {
        throw "I9.2 expected mode / suspect DRAW not observed: $marker; logs: $testDir"
    }
}
if (Select-String -LiteralPath $stderr -Pattern '0x887A0006|VIctory: host GPU failure' -Quiet) {
    throw "I9.2 GPU device hung again. DRED logs preserved; no automatic retry: $testDir"
}
$last = Get-Content -LiteralPath $memoryFiles[0].FullName | Select-Object -Last 1
$seconds = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
if ($seconds -lt 119) {
    throw "I9.2 ended before 120 s ($seconds s). Preserve logs: $testDir"
}
Write-Host "I9.2 completed 120 seconds without the earlier detected DEVICE_HUNG. Logs: $testDir" -ForegroundColor Green
