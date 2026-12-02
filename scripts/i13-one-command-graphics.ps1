# I10G Graphics Foundation: independent profiles, one bounded non-admin run.
param(
    [switch]$SelfTest,
    [string]$GameExe,
    [ValidateSet('Reference','DirectControl','Identity','Limited','Compact','Full','Inspect','Validation')][string]$Profile = 'Reference',
    [ValidateRange(262144,499999)][int]$DynamicSlots = 384000,
    [ValidateRange(0,2097152)][int]$TitleLimit = 0,
    [ValidateRange(64,256)][int]$ArenaMB = 128,
    [ValidateRange(262144,500000)][int]$FreshFrom = 262144,
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'
if ($SelfTest) {
    if ($GameExe) { throw 'I10G SelfTest never starts the game.' }
    Write-Host 'I13 launcher self-test PASS'
    return
}
$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$runner = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$hostExe = Join-Path $bundle 'target\diag\victory.exe'
$manifest = Join-Path $bundle 'i13-host-sha256.txt'
foreach ($file in @($GameExe,$runner,$hostExe,$manifest)) {
    if (-not $file -or -not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "I13 missing file: $file" }
}
$expected = (Get-Content -LiteralPath $manifest -Raw).Trim()
if ($expected -notmatch '^[a-fA-F0-9]{64}$' -or
    (Get-FileHash -LiteralPath $hostExe -Algorithm SHA256).Hash -ine $expected) {
    throw 'I13 executable SHA256 does not match the CI manifest.'
}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList $identity
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Use ordinary NON-ADMIN PowerShell.' }
if (Get-Process -Name victory -ErrorAction SilentlyContinue) { throw 'Close existing victory.exe before starting.' }
$stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8)
if (-not $LogDir) { $LogDir = Join-Path $bundle ('logs\I13-' + $Profile + '-' + $stamp) }
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
if (Test-Path -LiteralPath (Join-Path $LogDir 'game')) { throw 'I10G requires a fresh log directory.' }
$mode = switch ($Profile) {
    'Identity' { 'identity' }
    'Limited' { 'v2' }
    'Compact' { 'v2' }
    'Full' { 'v2' }
    'Inspect' { 'v2' }
    'Validation' { 'v2' }
    default { 'legacy' }
}
if ($TitleLimit -eq 0) { $TitleLimit = if ($Profile -in @('Identity','Limited')) { 500000 } else { 2097152 } }
$remap = $Profile -in @('Identity','Limited','Compact','Full','Inspect','Validation')
$settings = @{
    GABEGTA6_I10G_MODE = $mode
    GABEGTA6_I12_DYNAMIC_SPLIT = $(if ($Profile -in @('Full','Inspect','Validation')) { '1' } else { '0' })
    GABEGTA6_I10G_DYNAMIC = [string]$DynamicSlots
    GABEGTA6_I10G_LIMIT = [string]$TitleLimit
    GABEGTA6_I10G_ARENA_MB = [string]$ArenaMB
    GABEGTA6_I10G_FRESH_FROM = [string]$FreshFrom
    GABEGTA6_I10G_DIRECT_DYNAMIC = $(if ($Profile -eq 'DirectControl') { '1' } else { '0' })
    GABEGTA6_I10G_VALIDATION = $(if ($Profile -eq 'Validation') { '1' } else { '0' })
    GABEGTA6_I13_DEBUG = $(if ($Profile -eq 'Inspect') { '1' } else { '0' })
    GABEGTA6_I13_PSO_INSPECT = $(if ($mode -eq 'v2') { '1' } else { '0' })
    GABEGTA6_I86_IDENTITY_LOW_SLOTS = '1'
    GABEGTA6_I88_RECYCLE_CLEARED_SLOTS = '1'
    GABEGTA6_I89_SKIP_WIND_COMPUTE = $null
    GABEGTA6_I90_COMPACT_IDENTITY_SLOTS = '1'
    GABEGTA6_I91_DRED_MODE = 'light'
    GABEGTA6_I92_SERIAL_SUSPECT_DRAW = '1'
    GABEGTA6_I93_DEFER_VIEW_MAP_PUBLISH = '1'
    GABEGTA6_I97_DESCRIPTOR_FENCE_GATE = '0'
    GABEGTA6_I98_TARGET_DRAW = '0'
}
$prior = @{}
$exitCode = -1
$failure = ''
Write-Host "I13 BINDING CORRECTNESS: $Profile / $mode" -ForegroundColor Cyan
Write-Host "Dynamic reserve requested: $DynamicSlots; title limit: $TitleLimit; arena: $ArenaMB MiB per V2 view heap"
Write-Host '120 seconds, Safe 1280x720, 512 MiB Mesh, RAM guard 500 MiB. No global Fence Gate or target DRAW skip.'
if ($Profile -eq 'Validation') { Write-Warning 'GPU-based validation is diagnostic and may be very slow.' }
try {
    foreach ($k in $settings.Keys) {
        $prior[$k] = [Environment]::GetEnvironmentVariable($k,'Process')
        [Environment]::SetEnvironmentVariable($k,$settings[$k],'Process')
    }
    $args = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$runner,'-GameExe',$GameExe,
        '-DredFaults','-MeshBatchArgs','-OfflineComputeFallback','-MeshOutputMB','512','-MaxSeconds','120','-LogDir',$LogDir)
    if ($remap) { $args += '-I84ViewRemap' }
    & powershell.exe @args
    $exitCode = $LASTEXITCODE
} catch {
    $failure = $_.Exception.Message
    Write-Warning $failure
} finally {
    foreach ($k in $prior.Keys) { [Environment]::SetEnvironmentVariable($k,$prior[$k],'Process') }
}
$stderr = @(Get-ChildItem -LiteralPath $LogDir -Recurse -File -Filter '*.stderr.log' -ErrorAction SilentlyContinue)
$mem = @(Get-ChildItem -LiteralPath $LogDir -Recurse -File -Filter '*.memory.csv' -ErrorAction SilentlyContinue)
$map = $false; $snap = $false; $typed = $false; $identitySeen = $false; $remapSeen = $false; $cacheAbi = $false
$compact = $false; $fixed = $false; $rewrite = $false
$boundShadow = $false; $indexedEntry = $false; $pipelineMap = $false
$gate = $false; $skip = $false; $gpu = $false; $arena = $false; $heap = $false
$missRecords = 0
$traceRecords = 0; $psoRecords = 0; $spanRefusals = 0
$seconds = 0.0
if ($stderr.Count -eq 1) {
    $p = $stderr[0].FullName
    $map = Select-String -LiteralPath $p -SimpleMatch 'I10G immutable map and versioned title descriptor pool initialized' -Quiet
    $snap = Select-String -LiteralPath $p -SimpleMatch 'I10G immutable GPU map snapshot retained by recorded list' -Quiet
    $compact = Select-String -LiteralPath $p -SimpleMatch 'I12 compact map and recording-owned dynamic leaves initialized' -Quiet
    $fixed = Select-String -LiteralPath $p -SimpleMatch 'I12 recording-owned dynamic map publications (no COW)' -Quiet
    $rewrite = Select-String -LiteralPath $p -Pattern 'I12 recording-owned dynamic descriptor .* (rewritten|published twice) before release' -Quiet
    $boundShadow = Select-String -LiteralPath $p -SimpleMatch 'I13 recording-owned descriptor exact bound shadow active' -Quiet
    $indexedEntry = Select-String -LiteralPath $p -SimpleMatch 'I13 direct root-indexed table entry prepared' -Quiet
    $pipelineMap = Select-String -LiteralPath $p -SimpleMatch 'I11 paged map bound after complete pipeline preparation' -Quiet
    $cacheAbi = Select-String -LiteralPath $p -SimpleMatch 'I11 paged shader-cache ABI separated from legacy remap' -Quiet
    $typed = Select-String -LiteralPath $p -SimpleMatch 'I10G typed null catalog initialized' -Quiet
    $identitySeen = Select-String -LiteralPath $p -SimpleMatch 'I10G identity-only control active' -Quiet
    $remapSeen = Select-String -LiteralPath $p -SimpleMatch 'I8.4 shader-visible descriptor remap initialized' -Quiet
    $gate = Select-String -LiteralPath $p -SimpleMatch 'I9.7 fence-protected descriptor gate active' -Quiet
    $skip = Select-String -LiteralPath $p -SimpleMatch 'I9.8 selected indirect DRAW skipped before clamp' -Quiet
    $gpu = Select-String -LiteralPath $p -Pattern 'DEVICE_HUNG|0x887A0006|host GPU failure|device removed' -Quiet
    $arena = Select-String -LiteralPath $p -SimpleMatch 'I10G immutable map arena exhausted' -Quiet
    $heap = Select-String -LiteralPath $p -SimpleMatch 'host view heaps hold' -Quiet
    $traceRecords = @(Select-String -LiteralPath $p -SimpleMatch 'I13 exact retained table map entry').Count
    $psoRecords = @(Select-String -LiteralPath $p -SimpleMatch 'I7.7 refused compute PSO: bounded structural diagnosis').Count
    $spanRefusals = @(Select-String -LiteralPath $p -Pattern 'I13 indirect clamp span refused|I13 indirect source/count outside actual host resource|I13 clamped arguments outside actual scratch resource').Count
    $missRecords = @(Select-String -LiteralPath $p -SimpleMatch 'I10G descriptor allocation or range limit: binding a typed null').Count
}
if ($mem.Count -eq 1) {
    $last = Import-Csv -LiteralPath $mem[0].FullName | Select-Object -Last 1
    if ($last) { $seconds = [double]$last.seconds }
}
$verified = $stderr.Count -eq 1 -and $heap -and (-not $gate) -and (-not $skip) -and ($remapSeen -eq $remap)
if ($mode -eq 'v2') { $verified = $verified -and $map -and $snap -and $typed -and $cacheAbi -and $compact -and $pipelineMap }
if ($Profile -in @('Full','Inspect','Validation')) { $verified = $verified -and $fixed -and (-not $rewrite) }
if ($mode -eq 'identity') { $verified = $verified -and $identitySeen -and (-not $map) }
$status = 'NOT_VERIFIED'
if ($arena) { $status = 'MAP_ARENA_EXHAUSTED' }
elseif ($rewrite) { $status = 'DYNAMIC_LIFETIME_VIOLATION' }
elseif ($gpu) { $status = 'GPU_OR_HOST_FAILURE' }
elseif ($failure -or $exitCode -ne 0) { $status = 'LAUNCHER_FAILURE' }
elseif ($seconds -lt 119) { $status = 'ENDED_EARLY' }
elseif ($verified) { $status = 'PASS_DURATION' }
@(
    'Experiment=I13_BINDING_CORRECTNESS'
    "Profile=$Profile"
    "Mode=$mode"
    "Status=$status"
    "HostSHA256=$expected"
    "RequestedDynamic=$DynamicSlots"
    "RequestedTitleLimit=$TitleLimit"
    "ArenaMiB=$ArenaMB"
    "FreshFrom=$FreshFrom"
    "RemapMarker=$remapSeen"
    "VersionedMap=$map"
    "SnapshotMarker=$snap"
    "PagedCacheAbiMarker=$cacheAbi"
    "CompactArena=$compact"
    "FixedDynamicPublished=$fixed"
    "ExactDynamicBoundShadow=$boundShadow"
    "DirectIndexedEntry=$indexedEntry"
    "PipelineMapBound=$pipelineMap"
    "SnapshotTraceRecords=$traceRecords"
    "PsoInspectionRecords=$psoRecords"
    "IndirectSpanRefusals=$spanRefusals"
    "DynamicLifetimeViolation=$rewrite"
    "TypedNullCatalog=$typed"
    "IdentityMarker=$identitySeen"
    "AllocationOrLimitLogRecords=$missRecords"
    "FenceGate=$gate"
    "TargetSkip=$skip"
    "GPUFailure=$gpu"
    "ArenaExhausted=$arena"
    "LastMemorySampleSeconds=$seconds"
    "ExitCode=$exitCode"
    "LauncherError=$failure"
    'LimitSeconds=120'
    'RAMGuardMiB=500'
) | Set-Content -LiteralPath (Join-Path $LogDir 'i13-status.txt') -Encoding UTF8
$zip = Join-Path (Join-Path $env:USERPROFILE 'Downloads') "GTA_PC_TEST_PLAY_I13_$($Profile)_$stamp.zip"
$files = @(Get-ChildItem -LiteralPath $LogDir -Recurse -File | Where-Object {
    $_.Extension -in @('.log','.csv','.txt') -and $_.Length -le 50MB -and $_.FullName -notmatch '(?i)DO-NOT-UPLOAD'
})
for ($attempt=1; $attempt -le 5; $attempt++) {
    try {
        Compress-Archive -LiteralPath @($files | ForEach-Object {$_.FullName}) -DestinationPath $zip -CompressionLevel Optimal -Force
        break
    } catch { if ($attempt -eq 5) { throw }; Start-Sleep -Seconds 2 }
}
Write-Host ''
Get-Content -LiteralPath (Join-Path $LogDir 'i13-status.txt')
Write-Host "Report: $zip" -ForegroundColor Cyan
if ($status -eq 'PASS_DURATION') { exit 0 }
exit 1
