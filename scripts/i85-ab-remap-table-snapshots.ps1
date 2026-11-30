# I8.5 Pascal: restore I7.8's high descriptor-table snapshots under the
# I8.4 sparse remap. A is the unchanged I7.8 reference, B the I8.5 host.
# No game files leave this PC. Use an ordinary (NON-ADMIN) PowerShell 5.1.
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
$manifest = Join-Path $bundle 'i85-host-sha256.txt'
foreach ($file in @($GameExe, $reference, $referenceRunner, $experiment, $experimentRunner, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "I8.5 missing file: $file"
    }
}
$shaA = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'
$shaB = ((Get-Content -LiteralPath $manifest -Raw).Trim()).ToUpperInvariant()
if ($shaB -notmatch '^[0-9A-F]{64}$') { throw 'I8.5 experimental SHA manifest invalid.' }
if ((Get-FileHash -LiteralPath $reference -Algorithm SHA256).Hash -ne $shaA) {
    throw 'I8.5: wrong I7.8 reference executable.'
}
if ((Get-FileHash -LiteralPath $experiment -Algorithm SHA256).Hash -ne $shaB) {
    throw 'I8.5: experimental host does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I85-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

Write-Host 'I8.5: two 120-second Safe runs; enter the prologue in both, no scene markers.'
Write-Host 'Free-RAM watchdog: 500 MiB, checked every second.'
Write-Warning 'I8.4 GPU device hung twice on Pascal. Stop immediately on a repeated driver reset.'

$runs = @(
    @{ Name = 'A-I78-reference'; Runner = $referenceRunner; Remap = $false },
    @{ Name = 'B-I85-remap-fresh-tables'; Runner = $experimentRunner; Remap = $true }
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
        throw "I8.5 $($run.Name) failed with PowerShell exit code $LASTEXITCODE; logs: $path"
    }
    # I8.4's launcher printed 'A/B complete' after DEVICE_HUNG because the
    # process exit-code object was empty. Never label such a run complete.
    $gameLogs = Join-Path $path 'game'
    $stderrFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.stderr.log' -File)
    $memoryFiles = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.memory.csv' -File)
    if ($stderrFiles.Count -ne 1 -or $memoryFiles.Count -ne 1) {
        throw "I8.5 $($run.Name): expected exactly one stderr log and one memory CSV: $path"
    }
    if (Select-String -LiteralPath $stderrFiles[0].FullName -Pattern '0x887A0006|VIctory: host GPU failure' -Quiet) {
        throw "I8.5 $($run.Name): GPU device hung/was removed. Keep logs; do not retry automatically: $path"
    }
    $last = Get-Content -LiteralPath $memoryFiles[0].FullName | Select-Object -Last 1
    $elapsed = [double]::Parse($last.Split(',')[0], [cultureinfo]::InvariantCulture)
    if ($elapsed -lt 119) {
        throw "I8.5 $($run.Name): short run ($elapsed s); do not report a complete A/B: $path"
    }
}
Write-Host "I8.5 A/B finished without a logged device hang. Keep logs: $LogDir" -ForegroundColor Green
Write-Host 'This does not prove graphics are correct. Do not upload game EXE, RPF or game shader binaries.'
