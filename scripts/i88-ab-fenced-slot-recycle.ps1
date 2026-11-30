# I8.8: only the experimental host recycles explicitly cleared high title
# descriptor slots after the GPU retirement window. A is immutable I7.8.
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
$manifest = Join-Path $bundle 'i88-host-sha256.txt'
foreach ($file in @($GameExe, $reference, $referenceRunner, $experiment, $experimentRunner, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "I8.8 missing file: $file" }
}
$shaA = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'
$shaB = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($shaB -notmatch '^[0-9A-F]{64}$') { throw 'I8.8 SHA manifest invalid.' }
if ((Get-FileHash -LiteralPath $reference -Algorithm SHA256).Hash -ne $shaA) {
    throw 'I8.8: wrong I7.8 reference host.'
}
if ((Get-FileHash -LiteralPath $experiment -Algorithm SHA256).Hash -ne $shaB) {
    throw 'I8.8: experimental host does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I88-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

Write-Host 'I8.8: 120-second Safe I7.8 reference + 120-second I8.7 picture with fenced slot recycling.'
Write-Host 'Free physical RAM guard: 500 MiB every 1 second. No scene markers.'
Write-Warning 'Previous Pascal remap tests reset the GPU near prologue entry. On a device hang keep logs and do not retry automatically.'
$runs = @(
    @{ Name = 'A-I78-reference'; Runner = $referenceRunner; Remap = $false },
    @{ Name = 'B-I88-fenced-slot-recycle'; Runner = $experimentRunner; Remap = $true }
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
    $identityBefore = [Environment]::GetEnvironmentVariable('GABEGTA6_I86_IDENTITY_LOW_SLOTS', 'Process')
    $recycleBefore = [Environment]::GetEnvironmentVariable('GABEGTA6_I88_RECYCLE_CLEARED_SLOTS', 'Process')
    try {
        if ($run.Remap) {
            $launchArgs += '-I84ViewRemap'
            # The stock launcher deliberately filters inherited VICTORY_*.
            # Project-prefixed switches survive without editing its policy.
            $env:GABEGTA6_I86_IDENTITY_LOW_SLOTS = '1'
            $env:GABEGTA6_I88_RECYCLE_CLEARED_SLOTS = '1'
        } else {
            Remove-Item Env:\GABEGTA6_I86_IDENTITY_LOW_SLOTS -ErrorAction SilentlyContinue
            Remove-Item Env:\GABEGTA6_I88_RECYCLE_CLEARED_SLOTS -ErrorAction SilentlyContinue
        }
        & powershell.exe @launchArgs
        if ($LASTEXITCODE -ne 0) {
            throw "I8.8 $($run.Name) failed with PowerShell exit code $LASTEXITCODE; logs: $path"
        }
    } finally {
        if ($null -eq $identityBefore) {
            Remove-Item Env:\GABEGTA6_I86_IDENTITY_LOW_SLOTS -ErrorAction SilentlyContinue
        } else {
            $env:GABEGTA6_I86_IDENTITY_LOW_SLOTS = $identityBefore
        }
        if ($null -eq $recycleBefore) {
            Remove-Item Env:\GABEGTA6_I88_RECYCLE_CLEARED_SLOTS -ErrorAction SilentlyContinue
        } else {
            $env:GABEGTA6_I88_RECYCLE_CLEARED_SLOTS = $recycleBefore
        }
    }
    $gameLogs = Join-Path $path 'game'
    $stderrFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.stderr.log' -File)
    $memoryFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.memory.csv' -File)
    if ($stderrFiles.Count -ne 1 -or $memoryFiles.Count -ne 1) {
        throw "I8.8 $($run.Name): expected one stderr and one memory log: $path"
    }
    if (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern '0x887A0006|VIctory: host GPU failure' -Quiet) {
        throw "I8.8 $($run.Name): GPU device hung. Keep logs; do not retry automatically: $path"
    }
    if ($run.Remap) {
        if (-not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern 'I8.6 low physical slots preserved' -Quiet)) {
            throw "I8.8 $($run.Name): low physical-slot identity was not activated: $path"
        }
        if (-not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern 'I8.7 root-constant indexed descriptors included' -Quiet)) {
            throw "I8.8 $($run.Name): indexed-table correction was not activated: $path"
        }
        if (-not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern 'I8.8 fence-lagged physical slot recycling ON' -Quiet)) {
            throw "I8.8 $($run.Name): GPU-fenced descriptor retirement was not activated: $path"
        }
    }
    $last = Get-Content -LiteralPath $memoryFiles[0].FullName | Select-Object -Last 1
    $elapsed = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
    if ($elapsed -lt 119) {
        throw "I8.8 $($run.Name): short run ($elapsed seconds); not a complete A/B: $path"
    }
}
Write-Host "I8.8 A/B completed without a logged device hang. Keep logs: $LogDir" -ForegroundColor Green
Write-Host 'This does not prove graphics correctness. Do not upload game EXE, RPF or game shader binaries.'
