# I8.3: one control run on the stable I7.8 host and one opt-in wave32
# translation run. Only local game files; 120 s and 500 MiB/1 s watchdog.
# No game files or GPU captures are added to the shareable logs.
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [Parameter(Mandatory = $true)][string]$ReferenceBundle,
    [ValidateRange(15, 200)][int]$MinFreeDiskGiB = 15
)

$ErrorActionPreference = 'Stop'
$experimental = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$reference = (Resolve-Path -LiteralPath $ReferenceBundle).Path
$aRunner = Join-Path $reference 'scripts\i47-one-command-1080ti.ps1'
$bRunner = Join-Path $experimental 'scripts\i47-one-command-1080ti.ps1'
$aHost = Join-Path $reference 'target\diag\victory.exe'
$bHost = Join-Path $experimental 'target\diag\victory.exe'
$expectedReference = '225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535'

foreach ($file in @($GameExe, $aRunner, $bRunner, $aHost, $bHost)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "Missing file: $file"
    }
}
if ((Get-FileHash -LiteralPath $aHost -Algorithm SHA256).Hash -ne $expectedReference) {
    throw 'The reference victory.exe is not the verified I7.8 build.'
}
if ((Get-FileHash -LiteralPath $aHost -Algorithm SHA256).Hash -eq
    (Get-FileHash -LiteralPath $bHost -Algorithm SHA256).Hash) {
    throw 'The experimental host is identical to I7.8. No A/B can be run.'
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this test in an ordinary, non-admin Windows PowerShell 5.1.'
}
$free = [math]::Round((Get-PSDrive -Name C).Free / 1GB, 2)
if ($free -lt $MinFreeDiskGiB) {
    throw "Only $free GiB free on C:. The test needs at least $MinFreeDiskGiB GiB."
}

$base = Join-Path $experimental ('logs\I83-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
Write-Host 'I8.3: two matched 120-second Safe runs. Enter the prologue in both.'
Write-Host 'Both launches protect 500 MiB of free physical RAM at 1-second polling.'
Write-Host 'The I8.3 LDS fallback is opt-in in B only, and may change shader output.'

foreach ($run in @(
        @('A-I78-reference', $aRunner, $false),
        @('B-I83-lane-private-lds', $bRunner, $true)
    )) {
    $name = [string]$run[0]
    $runner = [string]$run[1]
    $optIn = [bool]$run[2]
    $logs = Join-Path $base $name
    Write-Host "`n=== $name ===" -ForegroundColor Cyan
    $childArgs = @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $runner,
        '-GameExe', $GameExe, '-DredFaults', '-MeshBatchArgs',
        '-MeshOutputMB', '512', '-OfflineComputeFallback',
        '-MaxSeconds', '120', '-LogDir', $logs
    )
    if ($optIn) { $childArgs += '-I83LdsPrivate' }
    & powershell.exe @childArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Run $name failed with exit code $LASTEXITCODE. Logs: $logs"
    }
}

$bLogs = Join-Path $base 'B-I83-lane-private-lds\game'
$stderr = @(Get-ChildItem -LiteralPath $bLogs -Filter 'cp02e-first-boot-*.stderr.log' -File)
if ($stderr.Count -ne 1) {
    throw "Expected one experimental stderr log in $bLogs; found $($stderr.Count)."
}
if (-not (Select-String -LiteralPath $stderr[0].FullName -Pattern 'I83-LDS-PRIVATE enabled' -Quiet)) {
    throw 'B finished, but the shader translator did not confirm I8.3 activation. Keep logs; do not claim a valid A/B.'
}
Write-Host "`nI8.3 A/B completed and activation confirmed: $base" -ForegroundColor Green
Write-Host 'Keep both small I47-shareable-logs.zip archives; no EXE, RPF or shader binaries.'
