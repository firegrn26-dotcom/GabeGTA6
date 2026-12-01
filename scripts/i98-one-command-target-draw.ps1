# I9.8: exact recurring ordinary indirect DRAW isolation; same I9.7 fence gate and profile.
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'
$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$runner = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$hostExe = Join-Path $bundle 'target\diag\victory.exe'
$manifest = Join-Path $bundle 'i98-host-sha256.txt'
foreach ($file in @($GameExe, $runner, $hostExe, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "I9.8 missing file: $file" }
}
$expected = (Get-Content -LiteralPath $manifest -Raw).Trim()
if ($expected -notmatch '^[a-fA-F0-9]{64}$' -or
    (Get-FileHash -LiteralPath $hostExe -Algorithm SHA256).Hash -ine $expected) {
    throw 'I9.8 executable SHA256 does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I98-TARGET-DRAW-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
if (Test-Path -LiteralPath (Join-Path $LogDir 'game')) { throw 'I9.8 requires a new log directory.' }

$settings = @{
    GABEGTA6_I86_IDENTITY_LOW_SLOTS = '1'
    GABEGTA6_I88_RECYCLE_CLEARED_SLOTS = '1'
    GABEGTA6_I89_SKIP_WIND_COMPUTE = $null
    GABEGTA6_I90_COMPACT_IDENTITY_SLOTS = '1'
    GABEGTA6_I91_DRED_MODE = 'light'
    GABEGTA6_I92_SERIAL_SUSPECT_DRAW = '1'
    GABEGTA6_I93_DEFER_VIEW_MAP_PUBLISH = '1'
    GABEGTA6_I97_DESCRIPTOR_FENCE_GATE = '1'
    GABEGTA6_I98_TARGET_DRAW = 'skip'
}
$prior = @{}
$childCode = -1
$failure = $null
Write-Host 'I9.8: one 120-second Safe Pascal run; exact recurring indirect DRAW skipped; I9.7 fence gate retained.'
Write-Host 'GPU waits for its fence before allowing the guarded CPU writes. DRED override: light.'
Write-Warning 'Diagnostic omission may alter image and FPS. DEVICE_HUNG is still possible. No automatic retry.'
try {
    foreach ($key in $settings.Keys) {
        $prior[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, $settings[$key], 'Process')
    }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner -GameExe $GameExe -DredFaults -MeshBatchArgs -OfflineComputeFallback -MeshOutputMB 512 -I84ViewRemap -MaxSeconds 120 -LogDir $LogDir
    $childCode = $LASTEXITCODE
} catch {
    $failure = $_.Exception.Message
} finally {
    foreach ($key in $prior.Keys) {
        [Environment]::SetEnvironmentVariable($key, $prior[$key], 'Process')
    }
}

$gameLogs = Join-Path $LogDir 'game'
$stderr = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.stderr.log' -File -ErrorAction SilentlyContinue)
$memory = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.memory.csv' -File -ErrorAction SilentlyContinue)
$seconds = 0.0
$missing = @()
$hung = $false
$targetSkipped = $false
if ($stderr.Count -eq 1) {
    $hung = Select-String -LiteralPath $stderr[0].FullName -Pattern '0x887A0006|DXGI_ERROR_DEVICE_HUNG|VIctory: host GPU failure' -Quiet
    $markers = @(
        'I8.8 fence-lagged physical slot recycling ON',
        'I9.0 expanded title-view pool',
        'I9.1 DRED auto-breadcrumbs override ON',
        'I9.3 physical descriptor publication deferred until D3D12 descriptor write completes',
        'I9.4 effective indirect argument grouping',
        'I9.5 exact bound shadow refresh active',
        'I9.6 typed raw remap nulls initialized',
        'I9.7 fence-protected descriptor gate active',
        'I9.8 exact indirect DRAW isolation enabled',
        'I9.8 selected indirect DRAW skipped before clamp'
    )
    $targetSkipped = Select-String -LiteralPath $stderr[0].FullName -Pattern 'I9.8 selected indirect DRAW skipped before clamp' -SimpleMatch -Quiet
    foreach ($marker in $markers) {
        if (-not (Select-String -LiteralPath $stderr[0].FullName -Pattern $marker -SimpleMatch -Quiet)) {
            $missing += $marker
        }
    }
} else { $missing += 'exactly one game stderr log' }
if ($memory.Count -eq 1) {
    $last = Get-Content -LiteralPath $memory[0].FullName | Select-Object -Last 1
    if ($last -and $last -notmatch '^seconds,') {
        $seconds = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
    }
} else { $missing += 'exactly one memory CSV' }

$status = 'PASS_DURATION'
if ($hung) { $status = 'GPU_HUNG_OR_HOST_FAILURE' }
elseif ($failure -or $childCode -ne 0) { $status = 'LAUNCHER_FAILURE' }
elseif ($missing.Count -gt 0) { $status = 'EXPOSURE_NOT_VERIFIED' }
elseif ($seconds -lt 119) { $status = 'ENDED_EARLY' }

@(
    "Version=I9.8"
    "Status=$status"
    "ChildExitCode=$childCode"
    "LastMemorySampleSeconds=$seconds"
    "MissingMarkers=$($missing -join '; ')"
    "LauncherError=$failure"
    "FenceGate=1"
    "TargetIndirectDraw=skip"
    "TargetSkipVerified=$targetSkipped"
    "DRED=light"
    "LimitSeconds=120"
    "RAMGuardMiB=500"
) | Set-Content -LiteralPath (Join-Path $LogDir 'i98-status.txt') -Encoding UTF8

Write-Host ''
if ($status -eq 'PASS_DURATION') {
    Write-Host "I9.8 RESULT: $status; last RAM sample $seconds s; visuals still require verification." -ForegroundColor Green
    exit 0
}
Write-Host "I9.8 RESULT: $status; last RAM sample $seconds s; logs: $LogDir" -ForegroundColor Yellow
if ($missing.Count -gt 0) { Write-Host "Unverified markers: $($missing -join '; ')" }
exit 1
