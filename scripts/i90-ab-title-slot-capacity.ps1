# I9.0: A = verified I7.8, B = the I8.8 sharper picture and fence-lagged
# recycling with more physical space for title descriptors. This is not a
# proven graphics fix; compare against the earlier I8.9 pool-exhaustion log.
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
$manifest = Join-Path $bundle 'i90-host-sha256.txt'
foreach ($file in @($GameExe, $reference, $referenceRunner, $experiment, $experimentRunner, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "I9.0 missing file: $file" }
}
$shaA = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'
$shaB = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($shaB -notmatch '^[0-9A-F]{64}$') { throw 'I9.0 SHA manifest invalid.' }
if ((Get-FileHash -LiteralPath $reference -Algorithm SHA256).Hash -ne $shaA) {
    throw 'I9.0: wrong I7.8 reference host.'
}
if ((Get-FileHash -LiteralPath $experiment -Algorithm SHA256).Hash -ne $shaB) {
    throw 'I9.0: experimental host does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I90-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

Write-Host 'I9.0: A = verified I7.8; B = I8.8 graphics with the title-view pool enlarged from 237,854 to 475,710.'
Write-Host 'Both runs: 120 seconds, Safe, 500 MiB free-RAM guard checked every second, no scene markers.'
Write-Warning 'I9.0 remaps additional low title slots. Inspect all textures, including Jason trousers. Do not retry automatically after GPU hang.'
$runs = @(
    @{ Name = 'A-I78-reference'; Runner = $referenceRunner; Experiment = $false },
    @{ Name = 'B-I90-title-view-capacity'; Runner = $experimentRunner; Experiment = $true }
)
$keys = @(
    'GABEGTA6_I86_IDENTITY_LOW_SLOTS',
    'GABEGTA6_I88_RECYCLE_CLEARED_SLOTS',
    'GABEGTA6_I89_SKIP_WIND_COMPUTE',
    'GABEGTA6_I90_COMPACT_IDENTITY_SLOTS'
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
        }
        & powershell.exe @launchArgs
        if ($LASTEXITCODE -ne 0) {
            throw "I9.0 $($run.Name) failed with PowerShell exit code $LASTEXITCODE; logs: $path"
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
        throw "I9.0 $($run.Name): expected one stderr and one memory log: $path"
    }
    if ($run.Experiment) {
        $required = @(
            'I8.6 low physical slots preserved',
            'I8.7 root-constant indexed descriptors included',
            'I8.8 fence-lagged physical slot recycling ON',
            'I9.0 expanded title-view pool'
        )
        foreach ($pattern in $required) {
            if (-not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern $pattern -SimpleMatch -Quiet)) {
                throw "I9.0 $($run.Name): expected mode missing: $pattern; logs: $path"
            }
        }
        if (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern 'I8.4 remap host slots exhausted' -Quiet) {
            Write-Warning "I9.0 still exhausted physical title slots; keep logs: $path"
        }
    }
    if (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern '0x887A0006|VIctory: host GPU failure' -Quiet) {
        throw "I9.0 $($run.Name): GPU device hung; keep logs and do not retry automatically: $path"
    }
    $last = Get-Content -LiteralPath $memoryFiles[0].FullName | Select-Object -Last 1
    $elapsed = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
    if ($elapsed -lt 119) {
        throw "I9.0 $($run.Name): short run ($elapsed seconds); retain logs: $path"
    }
}
Write-Host "I9.0: both A/B runs finished 120 seconds; inspect image and logs: $LogDir" -ForegroundColor Green
Write-Host 'No game executable, RPF files or binary shader content should be uploaded.'
