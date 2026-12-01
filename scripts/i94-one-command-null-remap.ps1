# I9.4: conservative follow-up to I9.3. Keep the rendering, memory guard,
# I8.8 fence-lagged recycling and I9.3 publication order unchanged. The new
# host reasserts the GPU-null mapping for every fresh sparse slot and reports
# the first persistent host-copy mismatch with read-only remap lifetime state.
param(
    [Parameter(Mandatory = $true)][string]$GameExe,
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'
$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$i93 = Join-Path $PSScriptRoot 'i93-one-command-deferred-remap.ps1'
$hostExe = Join-Path $bundle 'target\diag\victory.exe'
$manifest = Join-Path $bundle 'i94-host-sha256.txt'
foreach ($file in @($i93, $GameExe, $hostExe, $manifest)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
        throw "I9.4 missing file: $file"
    }
}
$expected = (Get-Content -LiteralPath $manifest -Raw).Trim()
if ($expected -notmatch '^[a-fA-F0-9]{64}$' -or
    (Get-FileHash -LiteralPath $hostExe -Algorithm SHA256).Hash -ine $expected) {
    throw 'I9.4 executable SHA256 does not match the CI manifest.'
}
if ($LogDir -eq '') {
    $LogDir = Join-Path $bundle (Join-Path 'logs' ('I94-MAP-' + (Get-Date -Format 'yyyyMMdd-HHmmss')))
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
Write-Host 'I9.4: one bounded 120-second Pascal run, identical I9.3 graphics/memory profile.'
Write-Host 'New invariant: a fresh physical title slot stays GPU-null until descriptor creation.'
Write-Host 'Diagnostic: first persistent host-copy mismatch includes physical slot, published map, generation and retirement counters.'
Write-Warning 'I9.3 and real VICTORY_INDIRECT_BATCH=0 previously DEVICE_HUNG. This experiment may also hang the GPU; no automatic retry.'

$failure = $null
try {
    & $i93 -GameExe $GameExe -LogDir $LogDir
} catch {
    $failure = $_.Exception.Message
}
$gameLogs = Join-Path (Join-Path $LogDir 'B-I93-deferred-remap-publication') 'game'
$stderr = @(Get-ChildItem -LiteralPath $gameLogs -Filter '*.stderr.log' -File -ErrorAction Stop)
if ($stderr.Count -ne 1) {
    throw "I9.4 expected exactly one stderr log; found $($stderr.Count): $gameLogs"
}
foreach ($marker in @(
    'I9.3 physical descriptor publication deferred until D3D12 descriptor write completes',
    'I9.4 effective indirect argument grouping'
)) {
    if (-not (Select-String -LiteralPath $stderr[0].FullName -Pattern $marker -SimpleMatch -Quiet)) {
        throw "I9.4 expected host marker missing: $marker; logs: $gameLogs"
    }
}
if ($failure) {
    throw "I9.4 bounded game test failed: $failure; logs: $gameLogs"
}
Write-Host "I9.4 completed bounded test; verify visuals separately. Logs: $gameLogs" -ForegroundColor Green
