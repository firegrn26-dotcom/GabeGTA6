# CP-02I I4.7: one ordinary PowerShell command starts the bounded game test.
# Optional -Wpr elevates ONLY the heap recorder using Windows UAC, waits for
# its ready marker, then runs the title in this non-admin PowerShell.
# No persistent policy changes, unattended UAC bypasses, services or tasks.
param(
    [switch]$SelfTest,
    [string]$GameExe,
    [switch]$Wpr,
    [switch]$DredFaults,
    [switch]$Performance,
    [switch]$GpuSpans,
    [switch]$GpuHotspots,
    [switch]$GpuMeshPhases,
    [ValidateSet(4,16)][int]$GpuSampleEvery = 16,
    [string]$TargetComputeHash = '',
    [switch]$D3D12BackgroundOff,
    [switch]$GpuEmptyControls,
    [switch]$GpuNullCompute,
    [switch]$MeshArgsSharedRead,
    [switch]$PixCapture,
    [string]$PixDllPath = '',
    [ValidateRange(0, 90)][int]$PixAutoAfterSeconds = 0,
    [switch]$MeshCountGate,
    [switch]$MeshBatchArgs,
    [switch]$MeshBatchCountGate,
    [switch]$MeshWave,
    [switch]$MeshParallelArgs,
    [switch]$MeshPackedReads,
    [switch]$OfflineComputeFallback,
    [switch]$WaveWideLastResort,
    [switch]$I83LdsPrivate,
    [switch]$PsoInspect,
    [switch]$PsoValidatedRetry,
    [switch]$SendStateRestore,
    [switch]$MeshWorkCensus,
    [switch]$MeshCommands,
    [ValidateRange(1, 1024)][int]$MeshOutputMB = 64,
    [ValidateRange(30, 240)][int]$MaxSeconds = 90,
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'
$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$firstBoot = Join-Path $PSScriptRoot 'first-boot-1080ti.ps1'
$wprScript = Join-Path $PSScriptRoot 'i45-wpr-heap-1080ti.ps1'
$hostExe = Join-Path $bundle 'target\diag\victory.exe'

if ($SelfTest) {
    if ($I83LdsPrivate) { throw 'I8.3 cannot be enabled during SelfTest.' }
    if ($Wpr -or $GameExe -or $DredFaults -or $Performance -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $GpuSampleEvery -ne 16 -or $TargetComputeHash -or $D3D12BackgroundOff -or $GpuEmptyControls -or $GpuNullCompute -or $MeshArgsSharedRead -or $PixCapture -or $PixDllPath -or $PixAutoAfterSeconds -or $MeshCountGate -or $MeshBatchArgs -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $OfflineComputeFallback -or $WaveWideLastResort -or $PsoInspect -or $PsoValidatedRetry -or $SendStateRestore -or $MeshWorkCensus -or $MeshCommands -or $MeshOutputMB -ne 64) { throw 'I4.7 SelfTest must not request a game or active experiment.' }
    foreach ($script in @($PSCommandPath, $firstBoot, $wprScript)) {
        if (-not (Test-Path -LiteralPath $script -PathType Leaf)) { throw "Missing script: $script" }
        $tokens = $null
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($script, [ref]$tokens, [ref]$errors)
        if ($errors.Count -ne 0) { throw "PowerShell syntax errors in ${script}: $($errors | Out-String)" }
    }
    Write-Host 'CP-02I I4.7 PS5.1 self-test PASS (no game, WPR, UAC or IFEO changes)'
    return
}

if ($TargetComputeHash -and $TargetComputeHash -cnotmatch '^[0-9a-fA-F]{16}$') {
    throw 'I6.2 -TargetComputeHash must contain exactly 16 hexadecimal characters.'
}
if ($TargetComputeHash -and (-not $GpuHotspots -or -not $DredFaults -or $Wpr -or $Performance -or $GpuSpans)) {
    throw 'I6.2 -TargetComputeHash requires -GpuHotspots -DredFaults in Safe mode without WPR or -GpuSpans.'
}
if ($GpuEmptyControls -and -not $TargetComputeHash) {
    throw 'I6.4 -GpuEmptyControls requires a valid -TargetComputeHash and sampled -GpuHotspots.'
}
if ($GpuNullCompute -and (-not $TargetComputeHash -or -not $GpuEmptyControls)) {
    throw 'I6.5 -GpuNullCompute requires -TargetComputeHash and -GpuEmptyControls with sampled -GpuHotspots.'
}
if ($D3D12BackgroundOff -and ($Wpr -or $Performance -or -not $DredFaults -or -not $GpuHotspots -or $GpuSpans)) {
    throw 'I6.4 -D3D12BackgroundOff requires Safe + -DredFaults -GpuHotspots without WPR or -GpuSpans.'
}
if ($PixDllPath -and -not $PixCapture) {
    throw 'I6.7 -PixDllPath is only used with -PixCapture.'
}
if ($PixAutoAfterSeconds -gt 0 -and -not $PixCapture) {
    throw 'I6.8 -PixAutoAfterSeconds requires -PixCapture.'
}
if ($PixAutoAfterSeconds -gt 0 -and $PixAutoAfterSeconds -lt 10) {
    throw 'I6.8 -PixAutoAfterSeconds needs at least 10 seconds for GPU initialization.'
}
if ($PixCapture -and ($Wpr -or $Performance -or -not $DredFaults -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $GpuEmptyControls -or $GpuNullCompute -or $D3D12BackgroundOff -or $TargetComputeHash -or $MeshArgsSharedRead -or $MeshCountGate -or $MeshBatchCountGate -or $MeshParallelArgs -or $MeshPackedReads -or $MeshWorkCensus -or $MeshCommands -or -not $MeshBatchArgs -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120)) {
    throw 'I6.7 -PixCapture requires 120 s Safe + -DredFaults -MeshBatchArgs -MeshOutputMB 512, without other GPU instrumentation, WPR or performance experiments.'
}

if ($MeshBatchArgs -and $MeshCountGate) {
    throw 'I5.8 batched mesh arguments and I5.6 CountGate use incompatible argument layouts; select only one.'
}
if ($MeshBatchCountGate -and -not $MeshBatchArgs) {
    throw 'I6.0 -MeshBatchCountGate requires -MeshBatchArgs (the same I5.8 reference algorithm).'
}
if ($MeshArgsSharedRead -and (-not $MeshBatchArgs -or -not $DredFaults -or $Wpr -or $Performance -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshBatchCountGate -or $MeshCountGate)) {
    throw 'I6.6 -MeshArgsSharedRead requires Safe + -DredFaults -MeshBatchArgs without CountGate, GPU timestamps or WPR.'
}
if ($MeshBatchCountGate -and ($Wpr -or $Performance -or -not $DredFaults -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus)) {
    throw 'I6.0 -MeshBatchCountGate requires Safe + -DredFaults without other GPU profiling or WPR.'
}
if ($MeshWave -and (-not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $MeshCountGate -or $MeshBatchCountGate -or $MeshArgsSharedRead -or $PixCapture -or $Wpr -or $Performance -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.0 -MeshWave requires 120 s Safe, DRED faults-only, 512 MiB, batched arguments, with no GPU instrumentation, CountGate, PIX or WPR.'
}
if ($MeshParallelArgs -and (-not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshArgsSharedRead -or $PixCapture -or $Wpr -or $Performance -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.1 -MeshParallelArgs requires 120 s Safe, DRED faults-only, batched mesh arguments and 512 MiB, with no other GPU experiments.'
}
if ($MeshPackedReads -and (-not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshArgsSharedRead -or $PixCapture -or $Wpr -or $Performance -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.2 -MeshPackedReads requires 120 s Safe, DRED faults-only, I5.8 batched arguments, 512 MiB and no other GPU experiments.'
}
if ($OfflineComputeFallback -and (-not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshArgsSharedRead -or $PixCapture -or $Wpr -or $Performance -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus -or $MeshCommands -or $TargetComputeHash)) {
    throw 'I7.5 -OfflineComputeFallback requires 120 s Safe, DRED faults-only, I5.8 batched arguments, 512 MiB and no other GPU experiment or instrumentation.'
}
if ($WaveWideLastResort -and (-not $OfflineComputeFallback -or -not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $Wpr -or $PixCapture -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshBatchCountGate -or $MeshCountGate -or $MeshWorkCensus -or $MeshCommands -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $Performance)) {
    throw 'I7.6 -WaveWideLastResort requires the I7.5 Safe 120-second baseline and no other experiment.'
}
if ($I83LdsPrivate -and (-not $OfflineComputeFallback -or -not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $WaveWideLastResort -or $PsoInspect -or $PsoValidatedRetry -or $SendStateRestore -or $Wpr -or $PixCapture -or $Performance -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I8.3 -I83LdsPrivate requires Safe 120 seconds, DRED faults-only, I5.8 mesh batch and 512 MiB, without other GPU experiments.'
}
if ($PsoValidatedRetry -and -not $PsoInspect) {
    throw 'I7.7 -PsoValidatedRetry requires -PsoInspect.'
}
if ($PsoInspect -and (-not $OfflineComputeFallback -or -not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $WaveWideLastResort -or $Wpr -or $PixCapture -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshBatchCountGate -or $MeshCountGate -or $MeshWorkCensus -or $MeshCommands -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $Performance)) {
    throw 'I7.7 PSO inspection requires the I7.5 Safe 120-second reference, without any other GPU experiment.'
}
if ($SendStateRestore -and (-not $OfflineComputeFallback -or -not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $Wpr -or $PixCapture -or $Performance -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $WaveWideLastResort -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshBatchCountGate -or $MeshCountGate -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.8 -SendStateRestore requires the I7.5 Safe 120-second reference without other GPU experiments.'
}

if ($Wpr -and $Performance) {
    throw 'I5.0 Performance A/B does not support -Wpr. Use the low-overhead non-WPR test.'
}
if ($GpuSpans -and ($Wpr -or $Performance -or -not $DredFaults)) {
    throw 'I5.1 -GpuSpans requires Safe + -DredFaults without -Wpr; GPU timestamps perturb performance.'
}
if ($GpuHotspots -and ($Wpr -or $Performance -or -not $DredFaults -or $GpuSpans)) {
    throw 'I5.2 -GpuHotspots requires Safe + -DredFaults without -Wpr or -GpuSpans; sampled GPU timestamps perturb performance.'
}
if ($GpuMeshPhases -and -not $GpuHotspots) {
    throw 'I5.4 -GpuMeshPhases requires -GpuHotspots (and the existing Safe + -DredFaults profile).'
}
if ($GpuSampleEvery -ne 16 -and -not $GpuHotspots) {
    throw 'I6.1 -GpuSampleEvery 4 requires -GpuHotspots.'
}
if ($MeshCommands -and (-not $DredFaults -or $Wpr -or $Performance -or $GpuSpans -or $MeshWorkCensus)) {
    throw 'I6.1 -MeshCommands requires Safe + -DredFaults, without WPR, Performance, -GpuSpans or -MeshWorkCensus.'
}
if ($MeshWorkCensus -and (-not $DredFaults -or $Wpr -or $Performance -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases)) {
    throw 'I5.9 -MeshWorkCensus requires Safe + -DredFaults, without WPR, Performance or GPU timestamp experiments.'
}
if ($MaxSeconds -gt 90 -and (-not $DredFaults -or $Performance -or $Wpr -or $GpuSpans)) {
    throw 'I5.6 91-120 seconds requires Safe + -DredFaults, without WPR or -GpuSpans.'
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList $identity
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'I4.7 must start from an ordinary, NON-ADMIN PowerShell. It elevates only the WPR recorder when requested.'
}
if (-not (Test-Path -LiteralPath $hostExe -PathType Leaf)) {
    throw "Missing diagnostic host: $hostExe. Unpack the complete I4.7 Windows ZIP."
}
if (-not $GameExe -or -not (Test-Path -LiteralPath $GameExe -PathType Leaf)) {
    throw 'Specify -GameExe with the path to your own local game executable.'
}
$GameExe = (Resolve-Path -LiteralPath $GameExe).Path
if (-not $LogDir) {
    $LogDir = Join-Path $bundle ('logs\I47-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
}
if ($Wpr -and (Test-Path -LiteralPath (Join-Path $LogDir 'wpr-heap'))) {
    throw "This WPR trace directory already exists. Use a fresh -LogDir: $LogDir"
}
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
$LogDir = (Resolve-Path -LiteralPath $LogDir).Path
$gameLogs = Join-Path $LogDir 'game'
New-Item -ItemType Directory -Path $gameLogs -Force | Out-Null
$traceDir = Join-Path $LogDir 'wpr-heap'
$readyMarker = Join-Path $traceDir 'I47-recorder-ready.txt'
$errorMarker = Join-Path $traceDir 'I47-recorder-error.txt'
$stopMarker = Join-Path $traceDir 'I47-recorder-stop.txt'
$traceSummary = Join-Path $traceDir 'I45-trace-summary.txt'
$recorder = $null
$transcriptActive = $false

try {
    try {
        Start-Transcript -LiteralPath (Join-Path $LogDir 'I47-console.log') -ErrorAction Stop | Out-Null
        $transcriptActive = $true
    } catch {
        Write-Warning "Console transcript unavailable: $($_.Exception.Message). Normal game logs will still be collected."
    }

    Write-Host "I4.7 bounded diagnostic: game only in this NON-ADMIN console; host $hostExe"
    Write-Host 'Free physical RAM watchdog: 500 MiB, checked every 1 second.'
    Write-Host "I5.0 renderer mode: $(if ($Performance) { 'PERFORMANCE (opt-in, experimental)' } else { 'Safe (reference)' })" 
    Write-Host "I5.1 GPU timestamps: $(if ($GpuSpans) { 'ON (diagnostic, not an FPS benchmark)' } else { 'off' })"
    Write-Host "I5.2/I5.3 GPU command/pipeline hotspots: $(if ($GpuHotspots) { "ON (1/$GpuSampleEvery host lists; diagnostic, not an FPS benchmark)" } else { 'off' })"
    Write-Host "I5.4 indirect mesh phase breakdown: $(if ($GpuMeshPhases) { 'ON (bounded; extra GPU timestamps)' } else { 'off' })"
    Write-Host "I6.2 isolated compute Dispatch + local shader capture: $(if ($TargetComputeHash) { $TargetComputeHash + ' (local binary outside shareable ZIP)' } else { 'off' })"
    Write-Host "I6.4 D3D12 background processing: $(if ($D3D12BackgroundOff) { 'OFF requested (check host log applied=true)' } else { 'normal (reference)' })"
    Write-Host "I6.4 adjacent empty GPU timestamp controls: $(if ($GpuEmptyControls) { 'ON around sampled target Dispatch (not an FPS benchmark)' } else { 'off' })"
    Write-Host "I6.5 resource-free compute Dispatch controls: $(if ($GpuNullCompute) { 'ON (actual PSO/Dispatch; experimental, not an FPS benchmark)' } else { 'off' })"
    Write-Host "I6.6 combined indirect mesh-argument read state: $(if ($MeshArgsSharedRead) { 'ON (experimental FPS A/B)' } else { 'off (reference)' })"
    Write-Host "I6.7 PIX GPU capture attach: $(if ($PixCapture) { 'ON (external installed PIX DLL; not an FPS benchmark)' } else { 'off (reference)' })"
    Write-Host "I6.8 automatic PIX GPU frame capture delay (0=off): $PixAutoAfterSeconds seconds"
    Write-Host "I5.6 GPU zero-group count gate: $(if ($MeshCountGate) { 'ON (experimental performance A/B)' } else { 'off (reference)' })"
    Write-Host "I5.8 batched mesh arguments: $(if ($MeshBatchArgs) { 'ON (up to 64 slices per argument dispatch)' } else { 'off (I5.7 reference)' })"
    Write-Host "I6.0 batched zero-work command counts: $(if ($MeshBatchCountGate) { 'ON (experimental; both indirect commands read GPU count)' } else { 'off (I5.8 reference)' })"
    Write-Host "I7.0 multi-indirect mesh wave: $(if ($MeshWave) { 'ON (8 output lanes, GPU count per wave; experimental)' } else { 'off (I5.8 reference)' })"
    Write-Host "I7.1 parallel mesh argument generation: $(if ($MeshParallelArgs) { 'ON (64 threads per batch; experimental)' } else { 'off (I5.8 serial reference)' })"
    Write-Host "I7.2 packed mesh vertex reads: $(if ($MeshPackedReads) { 'ON (masked vector loads; experimental)' } else { 'off (scalar reference)' })"
    Write-Host "I7.5 offline compute PSO fallback: $(if ($OfflineComputeFallback) { 'ON (0x218 E_NOTIMPL; ask game to use ordinary compute create)' } else { 'off (native FSPX reference)' })"
    Write-Host "I7.6 wave-wide last resort: $(if ($WaveWideLastResort) { 'ON (experimental; risk of GPU hang/device loss)' } else { 'off (reference)' })"
    Write-Host "I8.3 lane-private LDS wave32 retry: $(if ($I83LdsPrivate) { 'ON (experimental, potentially different shader output)' } else { 'off (I7.8 reference)' })"
    Write-Host "I7.7 PSO/D3D12 debug inspection: $(if ($PsoInspect) { 'ON (diagnostic, not an FPS benchmark)' } else { 'off' })"
    Write-Host "I7.7 validator-signed PSO retry (three known hashes): $(if ($PsoValidatedRetry) { 'ON (experimental)' } else { 'off' })"
    Write-Host "I7.8 restore COPY_DEST states after GPU uploads: $(if ($SendStateRestore) { 'ON (experimental)' } else { 'off (reference)' })"
    Write-Host "I5.9 GPU work census + manual scene markers: $(if ($MeshWorkCensus) { 'ON (GPU readback sample; F9 cutscene, F10 gameplay; NOT an FPS benchmark)' } else { 'off' })"
    Write-Host "I6.1 CPU command census + automatic frame fingerprints: $(if ($MeshCommands) { 'ON (mesh fallback only; NO manual markers; not an FPS benchmark)' } else { 'off' })"
    Write-Host "I5.7 mesh output buffer: $MeshOutputMB MiB $(if ($MeshOutputMB -eq 64) { '(reference)' } else { '(opt-in capacity experiment)' })"
    Write-Host "I4.9 DRED A/B mode: $(if ($DredFaults) { 'faults-only (no auto-breadcrumbs)' } else { 'light (historical auto-breadcrumbs)' })" 
    Write-Host "Logs: $LogDir"

    $launch = @{
        GameExe = $GameExe
        WindowBudgetMB = 2048
        MemoryDiagnostics = $true
        OwnerCensus = $true
        MaxSeconds = $MaxSeconds
        LogDir = $gameLogs
    }

    if ($DredFaults) { $launch.DredFaults = $true }
    if ($Performance) { $launch.Performance = $true }
    if ($GpuSpans) { $launch.GpuSpans = $true }
    if ($GpuHotspots) { $launch.GpuHotspots = $true }
    if ($GpuMeshPhases) { $launch.GpuMeshPhases = $true }
    if ($GpuSampleEvery -ne 16) { $launch.GpuSampleEvery = $GpuSampleEvery }
    if ($TargetComputeHash) { $launch.TargetComputeHash = $TargetComputeHash.ToLowerInvariant() }
    if ($D3D12BackgroundOff) { $launch.D3D12BackgroundOff = $true }
    if ($GpuEmptyControls) { $launch.GpuEmptyControls = $true }
    if ($GpuNullCompute) { $launch.GpuNullCompute = $true }
    if ($MeshArgsSharedRead) { $launch.MeshArgsSharedRead = $true }
    if ($PixCapture) { $launch.PixCapture = $true }
    if ($PixDllPath) { $launch.PixDllPath = $PixDllPath }
    if ($PixAutoAfterSeconds -gt 0) { $launch.PixAutoAfterSeconds = $PixAutoAfterSeconds }
    if ($MeshCountGate) { $launch.MeshCountGate = $true }
    if ($MeshBatchArgs) { $launch.MeshBatchArgs = $true }
    if ($MeshBatchCountGate) { $launch.MeshBatchCountGate = $true }
    if ($MeshWave) { $launch.MeshWave = $true }
    if ($MeshParallelArgs) { $launch.MeshParallelArgs = $true }
    if ($MeshPackedReads) { $launch.MeshPackedReads = $true }
    if ($OfflineComputeFallback) { $launch.OfflineComputeFallback = $true }
    if ($WaveWideLastResort) { $launch.WaveWideLastResort = $true }
    if ($I83LdsPrivate) { $launch.I83LdsPrivate = $true }
    if ($PsoInspect) { $launch.PsoInspect = $true }
    if ($PsoValidatedRetry) { $launch.PsoValidatedRetry = $true }
    if ($SendStateRestore) { $launch.SendStateRestore = $true }
    if ($MeshWorkCensus) { $launch.MeshWorkCensus = $true }
    if ($MeshCommands) { $launch.MeshCommands = $true }
    if ($MeshOutputMB -ne 64) { $launch.MeshOutputMB = $MeshOutputMB }

    if ($Wpr) {
        if (-not (Get-Command wpr.exe -ErrorAction SilentlyContinue)) {
            throw 'WPR is not installed. Install Windows Performance Toolkit or run without -Wpr.'
        }
        $freeGB = [double](Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).FreePhysicalMemory * 1KB / 1GB
        if ($freeGB -lt 16) {
            throw "Automatic WPR capture requires at least 16 GiB free at start; available $([math]::Round($freeGB, 2)) GiB. Close background apps."
        }
        # Complete GPU/file preflight before recording. No game launches here.
        & $firstBoot @launch

        # The non-admin user creates this empty trace folder so it remains
        # writable for stop coordination after the recorder elevates.
        New-Item -ItemType Directory -Path $traceDir -ErrorAction Stop | Out-Null
        if ($wprScript.Contains('"') -or $traceDir.Contains('"')) {
            throw 'Paths containing a quotation mark cannot be forwarded to UAC safely.'
        }
        $recorderArguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -Record -Orchestrated -MaxSeconds 120 -TraceDir "{1}"' -f $wprScript, $traceDir
        Write-Host 'Requesting Administrator approval for the WPR recorder ONLY; the game will remain non-admin.' -ForegroundColor Yellow
        $recorder = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') `
            -ArgumentList $recorderArguments -Verb RunAs -PassThru -ErrorAction Stop

        $ready = $false
        for ($i = 0; $i -lt 120; $i++) {
            if (Test-Path -LiteralPath $errorMarker) {
                throw "WPR recorder failed before start: $(Get-Content -LiteralPath $errorMarker -Raw)"
            }
            $recorder.Refresh()
            if ($recorder.HasExited) {
                throw "Elevated WPR recorder exited before readiness (code $($recorder.ExitCode)). No game was started."
            }
            if (Test-Path -LiteralPath $readyMarker) {
                $ready = $true
                break
            }
            Start-Sleep -Milliseconds 500
        }
        if (-not $ready) {
            throw 'WPR did not signal readiness within 60 s. The game was NOT started.'
        }
        Write-Host 'WPR is now recording. Starting the game automatically in this NON-ADMIN console.' -ForegroundColor Green
        $launch.WprTraceGuard = $true
    }

    $launch.Run = $true
    & $firstBoot @launch
} finally {
    if ($null -ne $recorder) {
        try {
            if (Test-Path -LiteralPath $traceDir) {
                'I4.7 controller finished the game phase.' | Set-Content -LiteralPath $stopMarker -Encoding Ascii
            }
            $recorder.Refresh()
            if (-not $recorder.HasExited) {
                Write-Host 'Waiting for the elevated recorder to disable IFEO and save the ETL...'
                if (-not $recorder.WaitForExit(120000)) {
                    Write-Warning 'WPR has not exited after 120 seconds. Inspect its elevated window and IFEO status; do not start another trace.'
                }
            }
            if (Test-Path -LiteralPath $traceSummary) {
                Get-Content -LiteralPath $traceSummary | ForEach-Object { Write-Host $_ }
            } elseif (Test-Path -LiteralPath $errorMarker) {
                Write-Warning "WPR recorder error: $(Get-Content -LiteralPath $errorMarker -Raw)"
            } else {
                Write-Warning 'No WPR summary yet. If recording was interrupted, use the existing elevated -Cleanup procedure.'
            }
        } catch {
            Write-Warning "Recorder coordination failed: $($_.Exception.Message). Inspect WPR and IFEO before retrying."
        }
    }
    if ($transcriptActive) {
        try { Stop-Transcript | Out-Null } catch { Write-Warning "Cannot close console transcript: $($_.Exception.Message)" }
    }
    # The user only uploads this small bundle, never the multi-GB private ETL.
    # Package after closing the transcript so PowerShell 5.1 can read it.
    try {
        if ($PixAutoAfterSeconds -gt 0) {
            $pixPrivateFolder = Join-Path $LogDir 'private-pix-DO-NOT-UPLOAD'
            $pixCaptureFile = Join-Path $pixPrivateFolder 'gpu-frame.wpix'
            if (Test-Path -LiteralPath $pixCaptureFile -PathType Leaf) {
                $pixCaptureInfo = Get-Item -LiteralPath $pixCaptureFile
                Write-Host "I6.8 private PIX capture: $pixCaptureFile ($($pixCaptureInfo.Length) bytes; DO NOT UPLOAD)" -ForegroundColor Green
            } else {
                Write-Warning "I6.8 no .wpix file created. Check game stderr for CaptureNextFrame HRESULT: $pixPrivateFolder"
            }
        }
        $shareFiles = @($gameLogs)
        $consoleLog = Join-Path $LogDir 'I47-console.log'
        if (Test-Path -LiteralPath $consoleLog -PathType Leaf) { $shareFiles += $consoleLog }
        if (Test-Path -LiteralPath $traceSummary -PathType Leaf) { $shareFiles += $traceSummary }
        $shareZip = Join-Path $LogDir 'I47-shareable-logs.zip'
        # The game's stderr writer can briefly outlive its host, especially
        # after an early exit. Retry transient file-sharing violations without
        # deleting, changing or repackaging the private game/ETL artifacts.
        for ($attempt = 1; $attempt -le 5; $attempt++) {
            try {
                Compress-Archive -LiteralPath $shareFiles -DestinationPath $shareZip -Force -ErrorAction Stop
                break
            } catch {
                if ($attempt -eq 5) { throw }
                Write-Warning "Small log ZIP attempt $attempt/5 failed; retrying after file handles settle: $($_.Exception.Message)"
                Start-Sleep -Seconds 2
            }
        }
        Write-Host "Small logs ZIP (safe from raw ETL/game assets): $shareZip" -ForegroundColor Green
    } catch {
        Write-Warning "Could not package small logs ZIP: $($_.Exception.Message). Original logs remain in $LogDir."
    }
}
Write-Host "I4.7 finished. Retain diagnostic logs under $LogDir. Do not upload the raw ETL or game assets."
