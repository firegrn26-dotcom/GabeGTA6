# I9.5: unchanged I9.4 game profile, exact bound SRV/UAV Shadow owner.
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'
$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$i94 = Join-Path $PSScriptRoot 'i94-one-command-null-remap.ps1'
$hostExe = Join-Path $bundle 'target\diag\victory.exe'
$manifest = Join-Path $bundle 'i95-host-sha256.txt'
foreach ($file in @($i94, $GameExe, $hostExe, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "I9.5 missing file: $file"
    }
}
$expected = (Get-Content -LiteralPath $manifest -Raw).Trim()
if ($expected -notmatch '^[a-fA-F0-9]{64}$' -or
    (Get-FileHash -LiteralPath $hostExe -Algorithm SHA256).Hash -ine $expected) {
    throw 'I9.5 executable SHA256 does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I95-BOUND-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
Write-Host 'I9.5: one 120-second run; same I9.4 graphics and memory profile.'
Write-Host 'Refresh bound SRV/UAV Shadow owner in heap sweep and direct table path.'
Write-Warning 'Experimental GPU path: DEVICE_HUNG may recur. No automatic retry.'
$failure = $null
try {
    & $i94 -GameExe $GameExe -LogDir $LogDir
} catch {
    $failure = $_.Exception.Message
}
$gameLogs = Join-Path (Join-Path $LogDir 'B-I93-deferred-remap-publication') 'game'
$stderr = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.stderr.log' -File -ErrorAction SilentlyContinue)
if ($stderr.Count -eq 1 -and (Select-String -LiteralPath $stderr[0].FullName -Pattern 'I9.5 exact bound shadow refresh active' -SimpleMatch -Quiet)) {
    Write-Host 'I9.5 exact bound shadow refresh marker observed.' -ForegroundColor Green
} else {
    Write-Warning 'I9.5 runtime marker not verified; preserve logs. This is not a successful exposure test.'
    if (-not $failure) { $failure = 'I9.5 runtime marker missing.' }
}
if ($failure) { throw "I9.5 bounded test failed: $failure; logs: $LogDir" }
Write-Host "I9.5 bounded test completed. Verify visuals separately. Logs: $LogDir" -ForegroundColor Green
