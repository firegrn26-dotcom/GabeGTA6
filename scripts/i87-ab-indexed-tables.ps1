# I8.7: root-indexed descriptor table correction on the I8.6 identity-low
# Pascal sparse remap. A is the immutable I7.8 reference.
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
$manifest = Join-Path $bundle 'i87-host-sha256.txt'
foreach ($file in @($GameExe, $reference, $referenceRunner, $experiment, $experimentRunner, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "I8.7 missing file: $file" }
}
$shaA = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'
$shaB = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($shaB -notmatch '^[0-9A-F]{64}$') { throw 'I8.7 SHA manifest invalid.' }
if ((Get-FileHash -LiteralPath $reference -Algorithm SHA256).Hash -ne $shaA) {
    throw 'I8.7: wrong I7.8 reference host.'
}
if ((Get-FileHash -LiteralPath $experiment -Algorithm SHA256).Hash -ne $shaB) {
    throw 'I8.7: experimental host does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I87-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

Write-Host 'I8.7: 120-second Safe reference + 120-second indexed-table-snapshot trial.'
Write-Host 'Free physical RAM guard: 500 MiB every 1 second. No scene markers.'
Write-Warning 'I8.4 through I8.6 caused Pascal GPU hangs. Do not retry if the display driver resets.'
$runs = @(
    @{ Name = 'A-I78-reference'; Runner = $referenceRunner; Remap = $false },
    @{ Name = 'B-I87-indexed-table-snapshots'; Runner = $experimentRunner; Remap = $true }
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
    $previous = [Environment]::GetEnvironmentVariable('GABEGTA6_I86_IDENTITY_LOW_SLOTS', 'Process')
    try {
        if ($run.Remap) {
            $launchArgs += '-I84ViewRemap'
            # The standard launcher strips inherited VICTORY_* variables;
            # this project prefix deliberately survives that filter.
            $env:GABEGTA6_I86_IDENTITY_LOW_SLOTS = '1'
        } else {
            Remove-Item Env:\GABEGTA6_I86_IDENTITY_LOW_SLOTS -ErrorAction SilentlyContinue
        }
        & powershell.exe @launchArgs
        if ($LASTEXITCODE -ne 0) {
            throw "I8.7 $($run.Name) failed with PowerShell exit code $LASTEXITCODE; logs: $path"
        }
    } finally {
        if ($null -eq $previous) {
            Remove-Item Env:\GABEGTA6_I86_IDENTITY_LOW_SLOTS -ErrorAction SilentlyContinue
        } else {
            $env:GABEGTA6_I86_IDENTITY_LOW_SLOTS = $previous
        }
    }
    $gameLogs = Join-Path $path 'game'
    $stderrFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.stderr.log' -File)
    $memoryFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.memory.csv' -File)
    if ($stderrFiles.Count -ne 1 -or $memoryFiles.Count -ne 1) {
        throw "I8.7 $($run.Name): expected one stderr and one memory log: $path"
    }
    if (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern '0x887A0006|VIctory: host GPU failure' -Quiet) {
        throw "I8.7 $($run.Name): GPU device hung. Keep logs; do not retry automatically: $path"
    }
    if ($run.Remap) {
        if (-not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern 'I8.6 low physical slots preserved' -Quiet)) {
            throw "I8.7 $($run.Name): I8.6 low-slot identity was not activated: $path"
        }
        if (-not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern 'I8.7 root-constant indexed descriptors included' -Quiet)) {
            throw "I8.7 $($run.Name): indexed-table patch was not activated: $path"
        }
    }
    $last = Get-Content -LiteralPath $memoryFiles[0].FullName | Select-Object -Last 1
    $elapsed = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
    if ($elapsed -lt 119) {
        throw "I8.7 $($run.Name): short run ($elapsed seconds); not a complete A/B: $path"
    }
}
Write-Host "I8.7 A/B completed without a logged device hang. Keep logs: $LogDir" -ForegroundColor Green
Write-Host 'This does not prove graphics correctness. Do not upload game EXE, RPF or game shader binaries.'
