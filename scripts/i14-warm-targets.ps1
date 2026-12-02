# Optional local PSO-only diagnostic. No title execution.
param([switch]$SelfTest,[string]$CacheDir,[switch]$Again)
$ErrorActionPreference='Stop'
if ($SelfTest) {Write-Host 'I14 warm launcher self-test PASS';return}
$bundle=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$exe=Join-Path $bundle 'target\diag\victory.exe'
$sha=(Get-Content -LiteralPath (Join-Path $bundle 'i14-host-sha256.txt') -Raw).Trim()
if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ine $sha) {throw 'Host SHA256 mismatch'}
if (-not $CacheDir -or -not (Test-Path -LiteralPath $CacheDir -PathType Container)) {throw 'Specify existing local victory-cache.'}
if (Get-Process victory -ErrorAction SilentlyContinue) {throw 'Close victory.exe first.'}
$settings=@{VICTORY_CACHE_DIR=(Resolve-Path -LiteralPath $CacheDir).Path;VICTORY_I84_VIEW_REMAP='0';GABEGTA6_I14_TARGET_WARM='1';GABEGTA6_I14_PSO_RETRY='1';GABEGTA6_I13_PSO_INSPECT='1';GABEGTA6_I14_RECOVERY='1'}
$prior=@{}
try {
    foreach ($k in $settings.Keys) {$prior[$k]=[Environment]::GetEnvironmentVariable($k,'Process');[Environment]::SetEnvironmentVariable($k,$settings[$k],'Process')}
    $args=@('warm')
    if ($Again) {$args+='--again'}
    & $exe @args
    $code=$LASTEXITCODE
} finally {foreach ($k in $prior.Keys) {[Environment]::SetEnvironmentVariable($k,$prior[$k],'Process')}}
exit $code
