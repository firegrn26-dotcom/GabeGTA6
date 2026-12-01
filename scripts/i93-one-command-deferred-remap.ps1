# I9.3: test descriptor publication ordering without disabling the I9.0
# rendering or the earlier I9.2 indirect-DRAW isolation. A single 120-second
# experimental arm; B-I9.2 (~55 s DEVICE_HUNG) remains the reference.
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'

$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$runner = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$hostExe = Join-Path $bundle 'target\diag\victory.exe'
$manifest = Join-Path $bundle 'i93-host-sha256.txt'
foreach ($file in @($GameExe, $runner, $hostExe, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "I9.3 missing file: $file"
    }
}
$sha = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($sha -notmatch '^[0-9A-F]{64}$') { throw 'I9.3 host SHA256 manifest invalid' }
if ((Get-FileHash -LiteralPath $hostExe -Algorithm SHA256).Hash -ne $sha) {
    throw 'I9.3 host executable does not match the CI manifest'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I93-PUBLISH-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
$testDir = Join-Path $LogDir 'B-I93-deferred-remap-publication'
New-Item -ItemType Directory -Force -Path $testDir | Out-Null

Write-Host 'I9.3: one 120-second Safe Pascal run; unchanged I9.2 shader/render setup.'
Write-Host 'New physical remap slots stay invisible until their D3D12 descriptor has been written.'
Write-Host 'Free physical RAM: guard 500 MiB polled every second; no manual prologue markers.'
Write-Warning 'B-I9.2 already hung after ~55 s; do not repeat that baseline or this test after a driver reset.'
Write-Warning 'Experimental GPU path: a DEVICE_HUNG is still possible. Keep the error logs.'

$keys = @(
    'GABEGTA6_I86_IDENTITY_LOW_SLOTS',
    'GABEGTA6_I88_RECYCLE_CLEARED_SLOTS',
    'GABEGTA6_I89_SKIP_WIND_COMPUTE',
    'GABEGTA6_I90_COMPACT_IDENTITY_SLOTS',
    'GABEGTA6_I91_DRED_MODE',
    'GABEGTA6_I92_SERIAL_SUSPECT_DRAW',
    'GABEGTA6_I93_DEFER_VIEW_MAP_PUBLISH'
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
    $env:GABEGTA6_I93_DEFER_VIEW_MAP_PUBLISH = '1'

    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner `
        -GameExe $GameExe -DredFaults -MeshBatchArgs -OfflineComputeFallback `
        -MeshOutputMB 512 -I84ViewRemap -MaxSeconds 120 -LogDir $testDir
    if ($LASTEXITCODE -ne 0) {
        throw "I9.3 bounded game launcher exited $LASTEXITCODE. Logs: $testDir"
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
    throw "I9.3 expected one stderr log and one memory CSV. Logs: $testDir"
}
$stderr = $stderrFiles[0].FullName
foreach ($marker in @(
    'I8.8 fence-lagged physical slot recycling ON',
    'I9.0 expanded title-view pool',
    'I9.1 DRED auto-breadcrumbs override ON',
    'I9.2 Pascal suspect indirect DRAW isolation ON',
    'I9.2 suspect ExecuteIndirect DRAW uses standalone GPU clamp and barriers',
    'I9.3 physical descriptor publication deferred until D3D12 descriptor write completes'
)) {
    if (-not (Select-String -LiteralPath $stderr -Pattern $marker -SimpleMatch -Quiet)) {
        throw "I9.3 expected mode / suspect DRAW not observed: $marker; logs: $testDir"
    }
}
if (Select-String -LiteralPath $stderr -Pattern '0x887A0006|VIctory: host GPU failure' -Quiet) {
    throw "I9.3 GPU device hung again. DRED logs preserved; no automatic retry: $testDir"
}
$last = Get-Content -LiteralPath $memoryFiles[0].FullName | Select-Object -Last 1
$seconds = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
if ($seconds -lt 119) {
    throw "I9.3 ended before 120 s ($seconds s). Preserve logs: $testDir"
}
Write-Host "I9.3 completed 120 seconds without the earlier detected DEVICE_HUNG. Logs: $testDir" -ForegroundColor Green
