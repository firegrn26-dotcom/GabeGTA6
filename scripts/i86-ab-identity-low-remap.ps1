# I8.6: A is the immutable I7.8 Pascal reference; B adds I8.5's table
# snapshots and retains physical identity for console title slots 1..499999.
# No game files leave the PC. Run in an ordinary NON-ADMIN PowerShell 5.1.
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
$manifest = Join-Path $bundle 'i86-host-sha256.txt'
foreach ($file in @($GameExe, $reference, $referenceRunner, $experiment, $experimentRunner, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "I8.6 missing file: $file" }
}
$shaA = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'
$shaB = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($shaB -notmatch '^[0-9A-F]{64}$') { throw 'I8.6 experimental SHA manifest invalid.' }
if ((Get-FileHash -LiteralPath $reference -Algorithm SHA256).Hash -ne $shaA) {
    throw 'I8.6: wrong I7.8 reference executable.'
}
if ((Get-FileHash -LiteralPath $experiment -Algorithm SHA256).Hash -ne $shaB) {
    throw 'I8.6: experimental host does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I86-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

Write-Host 'I8.6: two 120-second Safe runs, no scene markers.'
Write-Host 'Free physical RAM guard: 500 MiB every 1 second.'
Write-Warning 'I8.4 and I8.5 sparse remapping caused Pascal device hangs. Stop if the driver resets; no automatic retry.'
$runs = @(
    @{ Name = 'A-I78-reference'; Runner = $referenceRunner; Remap = $false },
    @{ Name = 'B-I86-identity-low-sparse-high'; Runner = $experimentRunner; Remap = $true }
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
            $env:GABEGTA6_I86_IDENTITY_LOW_SLOTS = '1'
        } else {
            Remove-Item Env:\GABEGTA6_I86_IDENTITY_LOW_SLOTS -ErrorAction SilentlyContinue
        }
        & powershell.exe @launchArgs
        if ($LASTEXITCODE -ne 0) {
            throw "I8.6 $($run.Name) failed with PowerShell exit code $LASTEXITCODE; logs: $path"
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
        throw "I8.6 $($run.Name): expected one stderr and one memory log: $path"
    }
    if (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern '0x887A0006|VIctory: host GPU failure' -Quiet) {
        throw "I8.6 $($run.Name): GPU device hung. Keep logs; do not retry automatically: $path"
    }
    if ($run.Remap -and -not (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern 'I8.6 low physical slots preserved' -Quiet)) {
        throw "I8.6 experimental remap was not activated; keep logs: $path"
    }
    $last = Get-Content -LiteralPath $memoryFiles[0].FullName | Select-Object -Last 1
    $elapsed = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
    if ($elapsed -lt 119) {
        throw "I8.6 $($run.Name): short run ($elapsed seconds); do not report a complete A/B: $path"
    }
}
Write-Host "I8.6 A/B finished without logged device hang. Keep logs: $LogDir" -ForegroundColor Green
Write-Host 'This does not prove graphics correctness. Do not upload game EXE, RPF or game shader binaries.'
