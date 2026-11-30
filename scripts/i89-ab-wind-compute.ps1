# I8.9: A = verified I7.8, B = I8.8 visual/descriptors with only the WindNew
# compute hash intentionally skipped. Do not equate this experiment with a
# correct shader implementation. Both bounded runs retain the RAM watchdog.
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
$manifest = Join-Path $bundle 'i89-host-sha256.txt'
foreach ($file in @($GameExe, $reference, $referenceRunner, $experiment, $experimentRunner, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "I8.9 missing file: $file" }
}
$shaA = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'
$shaB = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($shaB -notmatch '^[0-9A-F]{64}$') { throw 'I8.9 SHA manifest invalid.' }
if ((Get-FileHash -LiteralPath $reference -Algorithm SHA256).Hash -ne $shaA) {
    throw 'I8.9: wrong I7.8 reference host.'
}
if ((Get-FileHash -LiteralPath $experiment -Algorithm SHA256).Hash -ne $shaB) {
    throw 'I8.9: experimental host does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I89-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

Write-Host 'I8.9: 120-second Safe I7.8 reference + 120-second I8.8 picture with the WindNew GPU-hang suspect skipped.'
Write-Host 'Free physical RAM guard: 500 MiB every 1 second. No scene markers.'
Write-Warning 'WindNew compute is intentionally omitted in B. Wind-related visuals may be absent; this is hang isolation, not a graphics fix.'
Write-Warning 'If a GPU driver reset occurs, keep logs and do not retry automatically.'
$runs = @(
    @{ Name = 'A-I78-reference'; Runner = $referenceRunner; Experiment = $false },
    @{ Name = 'B-I89-wind-compute-isolated'; Runner = $experimentRunner; Experiment = $true }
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
    $keys = @(
        'GABEGTA6_I86_IDENTITY_LOW_SLOTS',
        'GABEGTA6_I88_RECYCLE_CLEARED_SLOTS',
        'GABEGTA6_I89_SKIP_WIND_COMPUTE'
    )
    $prior = @{}
    foreach ($key in $keys) {
        $prior[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
    }
    try {
        if ($run.Experiment) {
            $launchArgs += '-I84ViewRemap'
            # Only the project-prefixed switches survive the stock launcher.
            $env:GABEGTA6_I86_IDENTITY_LOW_SLOTS = '1'
            $env:GABEGTA6_I88_RECYCLE_CLEARED_SLOTS = '1'
            $env:GABEGTA6_I89_SKIP_WIND_COMPUTE = '1'
        } else {
            foreach ($key in $keys) {
                Remove-Item -LiteralPath "Env:\$key" -ErrorAction SilentlyContinue
            }
        }
        & powershell.exe @launchArgs
        if ($LASTEXITCODE -ne 0) {
            throw "I8.9 $($run.Name) failed with PowerShell exit code $LASTEXITCODE; logs: $path"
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
        throw "I8.9 $($run.Name): expected one stderr and one memory log: $path"
    }
    if (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern '0x887A0006|VIctory: host GPU failure' -Quiet) {
        throw "I8.9 $($run.Name): GPU device hung. Keep logs; do not retry automatically: $path"
    }
    if ($run.Experiment) {
        $required = @(
            'I8.6 low physical slots preserved',
            'I8.7 root-constant indexed descriptors included',
            'I8.8 fence-lagged physical slot recycling ON',
            'I8.9 WindNew compute pass intentionally skipped',
            'skipped shader 00167d58cc5a78d7'
        )
        foreach ($pattern in $required) {
            if (-not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern $pattern -SimpleMatch -Quiet)) {
                throw "I8.9 $($run.Name): expected feature or skipped dispatch not observed: $pattern; logs: $path"
            }
        }
    }
    $last = Get-Content -LiteralPath $memoryFiles[0].FullName | Select-Object -Last 1
    $elapsed = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
    if ($elapsed -lt 119) {
        throw "I8.9 $($run.Name): short run ($elapsed seconds); not a complete A/B: $path"
    }
}
Write-Host "I8.9 A/B reached 120 s in both arms without a logged device hang. Keep logs: $LogDir" -ForegroundColor Green
Write-Host 'This does not prove correctness; WindNew was omitted in B. No game EXE, RPF or shader binaries may be shared.'
