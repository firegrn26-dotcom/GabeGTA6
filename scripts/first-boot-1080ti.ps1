# CP-02E: first GTA VI experimental Windows launch on GTX 1080 Ti.
# Only uses local game files. No uploads, automatic downloads or admin rights.
# PowerShell 5.1, Windows 11. Initially uses the conservative Series S/720p
# Pascal fallback in play-1060.ps1, with bounded runtime and local logs.
# The optional -Performance switch enables the upstream's faster CPU paths
# (thin command lists, renderer ports 1/2, joined submissions). The default
# remains Safe. Both modes preserve the free-RAM watchdog and timeout.
# CP-02H -WindowGrid1M is a separate opt-in 1-MiB window experiment with
# expensive memory-map/category tracing, for one bounded hardware test only.
# CP-02I I3 -WindowBudgetMB is a separate opt-in cap on CPU title-window
# copies during memory pressure; its default is off for a matched A/B run.
# CP-02I I4 -MemoryDiagnostics enables matched, periodic memory census;
# -MemoryPolicy additionally enables earlier pressure and DirectStorage
# intermediate-byte admission. I4.6 now applies the 500-MiB watchdog to both.
# CP-02I I4.1 -CoveringWindows opts into reusing an existing longer CPU
# window only if it covers the full range of a newly named window.
# CP-02I I4.2 -OwnerCensus enables a separate non-mutating window-owner
# report. It cannot, and does not, retire any GPU resource.
# CP-02I I4.3 -PressureMap opts into one additional VirtualQuery census
# when host private bytes are >=10 GiB and system RAM falls to <=6 GiB.
# CP-02I I4.4 -HeapBoundary adds a read-only *default Win32 process heap*
# summary to the I4.3 maps; other DLL/driver heaps are not enumerated.
# CP-02I I4.5 -WprTraceGuard is for a separate, non-admin game launch while
# an admin terminal records WPR Heap.
# CP-02I I5.0: five-second title-present FPS logging in all A/B modes.
# CP-02I I5.1 -GpuSpans: opt-in hardware GPU submission timestamps for
# Safe DRED faults-only diagnostics. Extra D3D12 commands affect throughput.
# CP-02I I5.2 -GpuHotspots: sample GPU commands in 1/16 host lists, with
# delayed readback after completion. Does not serialize submissions.
# CP-02I I5.3: the same opt-in also sums intervals by pipeline; repeated
# short commands can be more expensive than one peak interval.
# CP-02I I5.4 -GpuMeshPhases: additionally splits bounded sampled indirect
# mesh calls into argument generation, mesh compute and generated drawing.
# CP-02I I4.9 -DredFaults: compare DRED page-fault-only vs historical
# auto-breadcrumbs light mode, without changing any RAM watchdog setting.
# CP-02I I4.6: user-requested universal 500-MiB free-RAM watchdog for every
# bounded first-boot test profile. Danger: it is not a reliable OS reserve.
# Example:
#   .\scripts\first-boot-1080ti.ps1 -GameExe 'D:\MyGame\game_scarlett_master.exe' -Run -ScanExe
param(
    [string]$GameExe,
    [switch]$Run,
    [switch]$ScanExe,
    [switch]$SelfTest,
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
    [switch]$WindowGrid1M,
    [switch]$MemoryDiagnostics,
    [switch]$MemoryPolicy,
    [switch]$CoveringWindows,
    [switch]$OwnerCensus,
    [switch]$PressureMap,
    [switch]$HeapBoundary,
    [switch]$WprTraceGuard,
    [switch]$DredFaults,
    [ValidateRange(0, 8192)][int]$WindowBudgetMB = 0,
    [ValidateRange(30, 900)][int]$MaxSeconds = 180,
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'
$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$play = Join-Path $PSScriptRoot 'play-1060.ps1'
$victory = Join-Path $bundle 'target\diag\victory.exe'
$agility = Join-Path $bundle 'target\diag\D3D12\D3D12Core.dll'

function New-Cp02eLaunchOptions {
    param(
        [bool]$FastMode,
        [bool]$Grid1M = $false,
        [bool]$Census = $false,
        [bool]$Policy = $false,
        [bool]$Covering = $false,
        [bool]$Owners = $false,
        [bool]$Pressure = $false,
        [bool]$Heap = $false,
        [bool]$TraceGuard = $false,
        [bool]$DredFaults = $false,
        [bool]$CardSpans = $false,
        [bool]$CardHotspots = $false,
        [bool]$MeshPhases = $false,
        [int]$GpuSampleEvery = 16,
        [string]$TargetComputeHash = '',
        [bool]$D3D12BackgroundOff = $false,
        [bool]$GpuEmptyControls = $false,
        [bool]$GpuNullCompute = $false,
        [bool]$MeshArgsSharedRead = $false,
        [string]$PixGpuCapturerDll = '',
        [int]$PixAutoAfterSeconds = 0,
        [string]$PixAutoFramePath = '',
        [bool]$CountGate = $false,
        [bool]$BatchArgs = $false,
        [bool]$BatchCountGate = $false,
        [bool]$MeshWave = $false,
        [bool]$MeshParallelArgs = $false,
        [bool]$MeshPackedReads = $false,
        [bool]$OfflineComputeFallback = $false,
        [bool]$WaveWideLastResort = $false,
        [bool]$I83LdsPrivate = $false,
        [bool]$PsoInspect = $false,
        [bool]$PsoValidatedRetry = $false,
        [bool]$SendStateRestore = $false,
        [bool]$WorkCensus = $false,
        [bool]$MeshCommands = $false,
        [int]$MeshOutputMB = 64,
        [int]$BudgetMB = 0,
        [string]$TargetExe,
        [int]$Seconds,
        [string]$DiagnosticsDir
    )
    $options = @{
        Exe = $TargetExe
        Scale = 0.5
        MipDrop = 3
        Hud = $true
        MaxSeconds = $Seconds
        LogDir = $DiagnosticsDir
        MinFreeGB = 500.0 / 1024.0
        GuardPollSeconds = 1
        More = @{
            VICTORY_CARD_BUFFERS_MB = '1536'
            VICTORY_CARD_WINDOWS_MB = '768'
            VICTORY_TEXTURE_ROOM_PERCENT = '80'
            # Preserve the conservative GPU fallback in both A/B profiles.
            # Only CPU/list/descriptor/upload scheduling changes on opt-in.
            VICTORY_UNDER_WIDE = '0'
            VICTORY_LAND_ECHO = '0'
            VICTORY_LOG = 'info'
            VICTORY_D3D12_DRED = 'light'
            VICTORY_XMEM_TRACE = '1'
            VICTORY_FPS_HEARTBEAT = '1'
        }
    }
    if ($DredFaults) { $options.More.VICTORY_D3D12_DRED = 'faults' }
    if ($CardSpans) { $options.More.VICTORY_CARD_SPANS = '1' }
    if ($CardHotspots) { $options.More.VICTORY_CARD_HOTSPOTS = '1' }
    if ($MeshPhases) { $options.More.VICTORY_MESH_PHASES = '1' }
    if ($CardHotspots -and $GpuSampleEvery -ne 16) { $options.More.VICTORY_CARD_HOTSPOTS_EVERY = [string]$GpuSampleEvery }
    if ($TargetComputeHash) {
        $options.More.VICTORY_TARGET_DISPATCH_HASH = $TargetComputeHash
        $options.More.VICTORY_SHADER_SAVE_ONLY = $TargetComputeHash
        # Private binary assets are deliberately NOT in the /game folder
        # that I4.7 packs into its shareable logs archive.
        $options.More.VICTORY_SHADER_SAVE = [System.IO.Path]::Combine(
            [System.IO.Path]::GetDirectoryName($DiagnosticsDir),
            'private-shaders-DO-NOT-UPLOAD'
        )
    }
    # The lower-level play-1060.ps1 clears inherited VICTORY_* variables.
    # Put the background request in -More so victory.exe really receives it.
    if ($D3D12BackgroundOff) { $options.More.VICTORY_D3D12_BACKGROUND = '0' }
    if ($GpuEmptyControls) { $options.More.VICTORY_GPU_EMPTY_CONTROLS = '1' }
    if ($GpuNullCompute) { $options.More.VICTORY_GPU_NULL_COMPUTE = '1' }
    if ($MeshArgsSharedRead) { $options.More.VICTORY_MESH_ARGS_SHARED_READ = '1' }
    if ($PixGpuCapturerDll) { $options.More.VICTORY_PIX_GPU_CAPTURER_DLL = $PixGpuCapturerDll }
    if ($PixAutoAfterSeconds -gt 0) {
        $options.More.VICTORY_PIX_AUTO_DELAY_SECONDS = [string]$PixAutoAfterSeconds
        $options.More.VICTORY_PIX_AUTO_FRAME_FILE = $PixAutoFramePath
    }
    if ($CountGate) { $options.More.VICTORY_MESH_COUNT_GATE = '1' }
    if ($BatchArgs) { $options.More.VICTORY_MESH_BATCH_ARGS = '1' }
    if ($BatchCountGate) { $options.More.VICTORY_MESH_BATCH_COUNT_GATE = '1' }
    if ($MeshWave) { $options.More.VICTORY_MESH_WAVE = '1' }
    if ($MeshParallelArgs) { $options.More.VICTORY_MESH_PARALLEL_ARGS = '1' }
    if ($MeshPackedReads) { $options.More.VICTORY_MESH_PACKED_READS = '1' }
    if ($OfflineComputeFallback) { $options.More.VICTORY_OFFLINE_COMPUTE_FALLBACK = '1' }
    if ($WaveWideLastResort) { $options.More.VICTORY_I76_WAVE_WIDE_LAST_RESORT = '1' }
    if ($I83LdsPrivate) { $options.More.VICTORY_I83_LDS_PRIVATE = '1' }
    if ($PsoInspect) {
        $options.More.VICTORY_D3D12_DEBUG = '1'
        $options.More.VICTORY_I77_PSO_INSPECT = '1'
    }
    if ($PsoValidatedRetry) { $options.More.VICTORY_I77_VALIDATED_PSO_RETRY = '1' }
    if ($SendStateRestore) { $options.More.VICTORY_I78_SEND_STATE_RESTORE = '1' }
    if ($WorkCensus) {
        $options.More.VICTORY_MESH_WORK_CENSUS = '1'
        $options.More.VICTORY_PROLOGUE_MARKERS = '1'
    }
    if ($MeshCommands) { $options.More.VICTORY_MESH_COMMAND_CENSUS = '1' }
    if ($MeshOutputMB -ne 64) { $options.More.VICTORY_MESH_OUT_MB = [string]$MeshOutputMB }
    if (-not $FastMode) { $options.Safe = $true }
    if ($BudgetMB -gt 0) {
        # Keep this in -More: the lower-level launcher resets inherited
        # VICTORY_* variables before starting the process.
        $options.More.VICTORY_WINDOW_BUDGET_MB = [string]$BudgetMB
    }
    if ($Census -or $Policy) {
        # The VirtualQuery walk may pause other threads for hundreds of ms.
        # Every second memory line (about 10 s) balances detail and overhead.
        $options.More.VICTORY_MEMORY_CATEGORIES = '1'
        $options.More.VICTORY_MEMORY_MAP = '2'
        $options.More.VICTORY_I4_DSTORAGE_STATS = '1'
        $options.More.VICTORY_RESIDENCY = '1'
    }
    if ($Policy) {
        # Exactly these switches differ from the I4 reference run.
        $options.More.VICTORY_I4_EARLY_PRESSURE = '1'
        $options.More.VICTORY_I4_DSTORAGE_BUDGET = '1'
        # Deliberately preserve VICTORY_KEEP_FREED: freeing GPU-visible
        # resources early can cause title reads to lose the D3D12 device.
    }
    if ($Covering) {
        $options.More.VICTORY_I41_COVERING_WINDOWS = '1'
    }
    if ($Owners) {
        $options.More.VICTORY_I42_WINDOW_OWNERS = '1'
    }
    if ($Pressure) {
        $options.More.VICTORY_I43_PRESSURE_MAP = '1'
    }
    if ($Heap) {
        $options.More.VICTORY_I44_DEFAULT_HEAP = '1'
    }
    if ($Grid1M) {
        # Smaller windows only for asks with known lengths. Unsized GPU root
        # views retain their existing 4-MiB span, avoiding read truncation.
        $options.More.VICTORY_WINDOW_KB = '1024'
        # Separate committed/resident categories. The VirtualQuery walk is
        # deliberately expensive and is opt-in for this diagnostic run.
        $options.More.VICTORY_MEMORY_CATEGORIES = '1'
        $options.More.VICTORY_MEMORY_MAP = '1'
    }
    return $options
}

if ($SelfTest) {
    # CI must run this in Windows PowerShell 5.1, without a GPU or game files.
    foreach ($path in @($PSCommandPath, $play)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Script missing: $path" }
        $tokens = $null
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        if ($errors.Count -ne 0) { throw "PowerShell syntax errors in ${path}: $($errors | Out-String)" }
    }
    $safeOptions = New-Cp02eLaunchOptions -FastMode $false -TargetExe 'X:\fixture.exe' -Seconds 180 -DiagnosticsDir 'X:\logs'
    $fastOptions = New-Cp02eLaunchOptions -FastMode $true -TargetExe 'X:\fixture.exe' -Seconds 360 -DiagnosticsDir 'X:\logs'
    $gridOptions = New-Cp02eLaunchOptions -FastMode $true -Grid1M $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $budgetOptions = New-Cp02eLaunchOptions -FastMode $false -BudgetMB 2048 -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $censusOptions = New-Cp02eLaunchOptions -FastMode $false -BudgetMB 2048 -Census $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $policyOptions = New-Cp02eLaunchOptions -FastMode $false -BudgetMB 2048 -Census $true -Policy $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $coverOptions = New-Cp02eLaunchOptions -FastMode $false -BudgetMB 2048 -Census $true -Covering $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $ownerOptions = New-Cp02eLaunchOptions -FastMode $false -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $pressureOptions = New-Cp02eLaunchOptions -FastMode $false -BudgetMB 2048 -Census $true -Owners $true -Pressure $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $heapOptions = New-Cp02eLaunchOptions -FastMode $false -BudgetMB 2048 -Census $true -Owners $true -Pressure $true -Heap $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $traceOptions = New-Cp02eLaunchOptions -FastMode $false -BudgetMB 2048 -Census $true -Owners $true -TraceGuard $true -TargetExe 'X:\fixture.exe' -Seconds 60 -DiagnosticsDir 'X:\logs'
    $faultsOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -TargetExe 'X:\fixture.exe' -Seconds 180 -DiagnosticsDir 'X:\logs'
    $gpuBaseOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $i83BaseOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -OfflineComputeFallback $true -MeshOutputMB 512 -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $i83Options = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -OfflineComputeFallback $true -I83LdsPrivate $true -MeshOutputMB 512 -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $gpuSpansOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CardSpans $true -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $gpuHotspotsOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CardHotspots $true -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $gpuMeshOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CardHotspots $true -MeshPhases $true -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 90 -DiagnosticsDir 'X:\logs'
    $longMeshOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CardHotspots $true -MeshPhases $true -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $gateOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CountGate $true -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $meshOutputOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -MeshOutputMB 256 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $batchOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $batchGateOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -BatchCountGate $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $meshWaveOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshWave $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $parallelArgsOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshParallelArgs $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $packedReadsOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshPackedReads $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $offlineFallbackOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -OfflineComputeFallback $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $waveWideOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -OfflineComputeFallback $true -WaveWideLastResort $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $i77InspectOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -OfflineComputeFallback $true -PsoInspect $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $i77RetryOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -OfflineComputeFallback $true -PsoInspect $true -PsoValidatedRetry $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $i78RestoreOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -OfflineComputeFallback $true -SendStateRestore $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $workOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -WorkCensus $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $commandsOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -MeshCommands $true -BatchArgs $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $denseOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CardHotspots $true -MeshPhases $true -GpuSampleEvery 4 -BatchArgs $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $targetOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CardHotspots $true -MeshPhases $true -GpuSampleEvery 4 -BatchArgs $true -MeshOutputMB 512 -TargetComputeHash 'a33242afca01d943' -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $controlOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CardHotspots $true -MeshPhases $true -GpuSampleEvery 4 -BatchArgs $true -MeshOutputMB 512 -TargetComputeHash 'a33242afca01d943' -D3D12BackgroundOff $true -GpuEmptyControls $true -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $nullBaseOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CardHotspots $true -GpuSampleEvery 16 -BatchArgs $true -MeshOutputMB 512 -TargetComputeHash 'a33242afca01d943' -GpuEmptyControls $true -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $nullControlOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -CardHotspots $true -GpuSampleEvery 16 -BatchArgs $true -MeshOutputMB 512 -TargetComputeHash 'a33242afca01d943' -GpuEmptyControls $true -GpuNullCompute $true -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $sharedReadBaseOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $sharedReadOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshArgsSharedRead $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $pixGpuCapturerFixture = 'C:\Program Files\Microsoft PIX\2611.19\x64\WinPixGpuCapturer.dll'
    $pixBaseOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $pixOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshOutputMB 512 -PixGpuCapturerDll $pixGpuCapturerFixture -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $pixAutoFrameFixture = 'X:\private-pix-DO-NOT-UPLOAD\gpu-frame.wpix'
    $pixAutoOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshOutputMB 512 -PixGpuCapturerDll $pixGpuCapturerFixture -PixAutoAfterSeconds 60 -PixAutoFramePath $pixAutoFrameFixture -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 120 -DiagnosticsDir 'X:\logs'
    $longOptions = New-Cp02eLaunchOptions -FastMode $false -DredFaults $true -BatchArgs $true -MeshOutputMB 512 -BudgetMB 2048 -Census $true -Owners $true -TargetExe 'X:\fixture.exe' -Seconds 240 -DiagnosticsDir 'X:\logs'
    $expectedMinFreeGB = 500.0 / 1024.0
    if ($i83BaseOptions.More.ContainsKey('VICTORY_I83_LDS_PRIVATE') -or
        $i83Options.More.VICTORY_I83_LDS_PRIVATE -ne '1' -or
        $i83Options.More.Count -ne ($i83BaseOptions.More.Count + 1) -or
        $i83Options.MinFreeGB -ne $i83BaseOptions.MinFreeGB -or
        $i83Options.GuardPollSeconds -ne 1) {
        throw 'I8.3 must be an opt-in single-variable shader experiment with the same 500 MiB/1 s guard.'
    }
    foreach ($options in @($safeOptions, $fastOptions, $gridOptions, $budgetOptions,
            $censusOptions, $policyOptions, $coverOptions, $ownerOptions,
            $pressureOptions, $heapOptions, $traceOptions, $gpuBaseOptions, $gpuSpansOptions, $gpuHotspotsOptions, $gpuMeshOptions, $longMeshOptions, $gateOptions, $meshOutputOptions, $batchOptions, $meshWaveOptions, $packedReadsOptions, $offlineFallbackOptions, $waveWideOptions, $i77InspectOptions, $i77RetryOptions, $i78RestoreOptions, $workOptions, $commandsOptions, $denseOptions, $targetOptions, $controlOptions, $nullBaseOptions, $nullControlOptions, $sharedReadBaseOptions, $sharedReadOptions, $pixBaseOptions, $pixOptions, $pixAutoOptions, $longOptions)) {
        if ([math]::Abs($options.MinFreeGB - $expectedMinFreeGB) -gt 0.0000001 -or
            $options.GuardPollSeconds -ne 1) {
            throw 'CP-02I I4.6 all bounded first-boot test profiles must use exactly 500 MiB and 1-second polling.'
        }
    }
    if ($safeOptions.More.VICTORY_D3D12_DRED -ne 'light' -or
        $faultsOptions.More.VICTORY_D3D12_DRED -ne 'faults' -or
        $faultsOptions.MinFreeGB -ne $safeOptions.MinFreeGB -or
        $faultsOptions.GuardPollSeconds -ne 1 -or
        $faultsOptions.More.Count -ne $safeOptions.More.Count) {
        throw 'I4.9 DRED A/B must change only breadcrumbs, keeping the historical 500 MiB guard.'
    }
    foreach ($key in $safeOptions.More.Keys) {
        if ($key -ne 'VICTORY_D3D12_DRED' -and $faultsOptions.More[$key] -ne $safeOptions.More[$key]) {
            throw "I4.9 DRED A/B unexpectedly changed $key"
        }
    }
    if (-not $gpuSpansOptions.ContainsKey('Safe') -or
        $gpuSpansOptions.More.VICTORY_CARD_SPANS -ne '1' -or
        $gpuBaseOptions.More.ContainsKey('VICTORY_CARD_SPANS') -or
        $gpuSpansOptions.More.Count -ne ($gpuBaseOptions.More.Count + 1) -or
        $gpuSpansOptions.MaxSeconds -ne $gpuBaseOptions.MaxSeconds -or
        $gpuSpansOptions.MinFreeGB -ne $gpuBaseOptions.MinFreeGB -or
        $gpuSpansOptions.GuardPollSeconds -ne $gpuBaseOptions.GuardPollSeconds) {
        throw 'I5.1 GPU timestamps must be an opt-in single-variable diagnostic with the same safety profile.'
    }
    foreach ($key in $gpuBaseOptions.More.Keys) {
        if ($gpuSpansOptions.More[$key] -ne $gpuBaseOptions.More[$key]) {
            throw "I5.1 GPU timestamps unexpectedly changed $key"
        }
    }
    if (-not $gpuHotspotsOptions.ContainsKey('Safe') -or
        $gpuHotspotsOptions.More.VICTORY_CARD_HOTSPOTS -ne '1' -or
        $gpuBaseOptions.More.ContainsKey('VICTORY_CARD_HOTSPOTS') -or
        $gpuHotspotsOptions.More.ContainsKey('VICTORY_CARD_SPANS') -or
        $gpuHotspotsOptions.More.Count -ne ($gpuBaseOptions.More.Count + 1) -or
        $gpuHotspotsOptions.MaxSeconds -ne $gpuBaseOptions.MaxSeconds -or
        $gpuHotspotsOptions.MinFreeGB -ne $gpuBaseOptions.MinFreeGB -or
        $gpuHotspotsOptions.GuardPollSeconds -ne $gpuBaseOptions.GuardPollSeconds) {
        throw 'I5.2 GPU hotspots must be an opt-in single-variable diagnostic with the same safety profile.'
    }
    foreach ($key in $gpuBaseOptions.More.Keys) {
        if ($gpuHotspotsOptions.More[$key] -ne $gpuBaseOptions.More[$key]) {
            throw "I5.2 GPU hotspots unexpectedly changed $key"
        }
    }
    if ($gpuMeshOptions.More.VICTORY_MESH_PHASES -ne '1' -or
        $gpuMeshOptions.More.VICTORY_CARD_HOTSPOTS -ne '1' -or
        $gpuMeshOptions.More.Count -ne ($gpuHotspotsOptions.More.Count + 1) -or
        $gpuMeshOptions.MinFreeGB -ne $gpuHotspotsOptions.MinFreeGB -or
        $gpuMeshOptions.GuardPollSeconds -ne $gpuHotspotsOptions.GuardPollSeconds -or
        $gpuMeshOptions.MaxSeconds -ne $gpuHotspotsOptions.MaxSeconds) {
        throw 'I5.4 mesh phases must add only one variable and preserve I5.3 safety bounds.'
    }
    if ($longMeshOptions.MaxSeconds -ne 120 -or $longMeshOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $longMeshOptions.GuardPollSeconds -ne 1 -or -not $longMeshOptions.ContainsKey('Safe') -or
        $longMeshOptions.More.VICTORY_MESH_PHASES -ne '1' -or
        $longMeshOptions.More.VICTORY_CARD_HOTSPOTS -ne '1' -or
        $longMeshOptions.More.VICTORY_D3D12_DRED -ne 'faults' -or
        $longMeshOptions.More.Count -ne $gpuMeshOptions.More.Count -or
        $longMeshOptions.More.VICTORY_WINDOW_BUDGET_MB -ne '2048') {
        throw 'I5.6 restored the historical 500-MiB / 1-second RAM guard for 120-second diagnostics.'
    }
    if ($gateOptions.MaxSeconds -ne 120 -or $gateOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $gateOptions.GuardPollSeconds -ne 1 -or -not $gateOptions.ContainsKey('Safe') -or
        $gateOptions.More.VICTORY_MESH_COUNT_GATE -ne '1' -or
        $gateOptions.More.ContainsKey('VICTORY_CARD_HOTSPOTS') -or
        $gateOptions.More.ContainsKey('VICTORY_MESH_PHASES') -or
        $gateOptions.More.VICTORY_D3D12_DRED -ne 'faults' -or
        $gateOptions.More.Count -ne ($gpuBaseOptions.More.Count + 1) -or
        $gateOptions.More.VICTORY_WINDOW_BUDGET_MB -ne '2048') {
        throw 'I5.6 performance A/B must enable only the GPU count gate and retain the 500-MiB / 1-second RAM guard.'
    }
    if ($meshOutputOptions.MaxSeconds -ne 120 -or $meshOutputOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $meshOutputOptions.GuardPollSeconds -ne 1 -or -not $meshOutputOptions.ContainsKey('Safe') -or
        $meshOutputOptions.More.VICTORY_MESH_OUT_MB -ne '256' -or
        $meshOutputOptions.More.ContainsKey('VICTORY_MESH_COUNT_GATE') -or
        $meshOutputOptions.More.ContainsKey('VICTORY_CARD_HOTSPOTS') -or
        $meshOutputOptions.More.ContainsKey('VICTORY_MESH_PHASES') -or
        $gpuBaseOptions.More.ContainsKey('VICTORY_MESH_OUT_MB') -or
        $meshOutputOptions.More.VICTORY_D3D12_DRED -ne 'faults' -or
        $meshOutputOptions.More.Count -ne ($gpuBaseOptions.More.Count + 1) -or
        $meshOutputOptions.More.VICTORY_WINDOW_BUDGET_MB -ne '2048') {
        throw 'I5.7 mesh-output capacity A/B must differ by only one variable and preserve the 500-MiB / 1-second RAM guard.'
    }
    if ($batchOptions.MaxSeconds -ne 120 -or $batchOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $batchOptions.GuardPollSeconds -ne 1 -or -not $batchOptions.ContainsKey('Safe') -or
        $batchOptions.More.VICTORY_MESH_OUT_MB -ne '512' -or
        $batchOptions.More.VICTORY_MESH_BATCH_ARGS -ne '1' -or
        $batchOptions.More.ContainsKey('VICTORY_MESH_COUNT_GATE') -or
        $batchOptions.More.ContainsKey('VICTORY_CARD_HOTSPOTS') -or
        $batchOptions.More.ContainsKey('VICTORY_MESH_PHASES') -or
        $meshOutputOptions.More.ContainsKey('VICTORY_MESH_BATCH_ARGS') -or
        $batchOptions.More.VICTORY_D3D12_DRED -ne 'faults' -or
        $batchOptions.More.Count -ne ($gpuBaseOptions.More.Count + 2) -or
        $batchOptions.More.VICTORY_WINDOW_BUDGET_MB -ne '2048') {
        throw 'I5.8 batched mesh-argument A/B must enable one GPU algorithm flag at 512 MiB and retain the 500-MiB / 1-second guard.'
    }
    if ($batchGateOptions.MaxSeconds -ne $batchOptions.MaxSeconds -or
        $batchGateOptions.MinFreeGB -ne $batchOptions.MinFreeGB -or
        $batchGateOptions.GuardPollSeconds -ne $batchOptions.GuardPollSeconds -or
        $batchGateOptions.More.VICTORY_MESH_BATCH_COUNT_GATE -ne '1' -or
        $batchOptions.More.ContainsKey('VICTORY_MESH_BATCH_COUNT_GATE') -or
        $batchGateOptions.More.Count -ne ($batchOptions.More.Count + 1)) {
        throw 'I6.0 batched count-gate A/B must differ by exactly one GPU flag and retain the 500-MiB / 1-second guard.'
    }
    foreach ($key in $batchOptions.More.Keys) {
        if ($batchGateOptions.More[$key] -ne $batchOptions.More[$key]) {
            throw "I6.0 batched count gate unexpectedly changed $key"
        }
    }
    if ($meshWaveOptions.More.VICTORY_MESH_WAVE -ne '1' -or
        $batchOptions.More.ContainsKey('VICTORY_MESH_WAVE') -or
        $meshWaveOptions.More.Count -ne ($batchOptions.More.Count + 1) -or
        $meshWaveOptions.MinFreeGB -ne $batchOptions.MinFreeGB -or
        $meshWaveOptions.GuardPollSeconds -ne $batchOptions.GuardPollSeconds) {
        throw 'I7.0 mesh waves must differ only by one flag and retain the identical RAM watchdog.'
    }
    foreach ($key in $batchOptions.More.Keys) {
        if ($meshWaveOptions.More[$key] -ne $batchOptions.More[$key]) {
            throw "I7.0 mesh wave unexpectedly changed $key"
        }
    }
    if ($parallelArgsOptions.More.VICTORY_MESH_PARALLEL_ARGS -ne '1' -or
        $batchOptions.More.ContainsKey('VICTORY_MESH_PARALLEL_ARGS') -or
        $parallelArgsOptions.More.Count -ne ($batchOptions.More.Count + 1) -or
        $parallelArgsOptions.MaxSeconds -ne $batchOptions.MaxSeconds -or
        $parallelArgsOptions.MinFreeGB -ne $batchOptions.MinFreeGB -or
        $parallelArgsOptions.GuardPollSeconds -ne $batchOptions.GuardPollSeconds) {
        throw 'I7.1 parallel argument generator must differ from I5.8 by one GPU flag only.'
    }
    foreach ($key in $batchOptions.More.Keys) {
        if ($parallelArgsOptions.More[$key] -ne $batchOptions.More[$key]) {
            throw "I7.1 parallel mesh arguments unexpectedly changed $key"
        }
    }
    if ($packedReadsOptions.More.VICTORY_MESH_PACKED_READS -ne '1' -or
        $batchOptions.More.ContainsKey('VICTORY_MESH_PACKED_READS') -or
        $packedReadsOptions.More.Count -ne ($batchOptions.More.Count + 1) -or
        $packedReadsOptions.MaxSeconds -ne $batchOptions.MaxSeconds -or
        $packedReadsOptions.MinFreeGB -ne $batchOptions.MinFreeGB -or
        $packedReadsOptions.GuardPollSeconds -ne $batchOptions.GuardPollSeconds) {
        throw 'I7.2 packed reads must differ from I5.8 by one GPU flag only.'
    }
    foreach ($key in $batchOptions.More.Keys) {
        if ($packedReadsOptions.More[$key] -ne $batchOptions.More[$key]) {
            throw "I7.2 packed mesh reads unexpectedly changed $key"
        }
    }
    if ($offlineFallbackOptions.More.VICTORY_OFFLINE_COMPUTE_FALLBACK -ne '1' -or
        $batchOptions.More.ContainsKey('VICTORY_OFFLINE_COMPUTE_FALLBACK') -or
        $offlineFallbackOptions.More.Count -ne ($batchOptions.More.Count + 1) -or
        $offlineFallbackOptions.MaxSeconds -ne $batchOptions.MaxSeconds -or
        $offlineFallbackOptions.MinFreeGB -ne $batchOptions.MinFreeGB -or
        $offlineFallbackOptions.GuardPollSeconds -ne $batchOptions.GuardPollSeconds) {
        throw 'I7.5 offline compute cache bypass must differ from I5.8 by exactly one flag and retain the RAM guard.'
    }
    foreach ($key in $batchOptions.More.Keys) {
        if ($offlineFallbackOptions.More[$key] -ne $batchOptions.More[$key]) {
            throw "I7.5 offline compute fallback unexpectedly changed $key"
        }
    }
    if ($waveWideOptions.More.VICTORY_I76_WAVE_WIDE_LAST_RESORT -ne '1' -or
        $offlineFallbackOptions.More.ContainsKey('VICTORY_I76_WAVE_WIDE_LAST_RESORT') -or
        $waveWideOptions.More.Count -ne ($offlineFallbackOptions.More.Count + 1) -or
        $waveWideOptions.MaxSeconds -ne $offlineFallbackOptions.MaxSeconds -or
        $waveWideOptions.MinFreeGB -ne $offlineFallbackOptions.MinFreeGB -or
        $waveWideOptions.GuardPollSeconds -ne $offlineFallbackOptions.GuardPollSeconds) {
        throw 'I7.6 wave-wide experiment must differ from I7.5 by only one flag and retain the watchdog.'
    }
    foreach ($key in $offlineFallbackOptions.More.Keys) {
        if ($waveWideOptions.More[$key] -ne $offlineFallbackOptions.More[$key]) {
            throw "I7.6 wave-wide last-resort unexpectedly changed $key"
        }
    }
    if ($i77InspectOptions.More.VICTORY_D3D12_DEBUG -ne '1' -or
        $i77InspectOptions.More.VICTORY_I77_PSO_INSPECT -ne '1' -or
        $offlineFallbackOptions.More.ContainsKey('VICTORY_D3D12_DEBUG') -or
        $offlineFallbackOptions.More.ContainsKey('VICTORY_I77_PSO_INSPECT') -or
        $i77InspectOptions.More.Count -ne ($offlineFallbackOptions.More.Count + 2) -or
        $i77RetryOptions.More.VICTORY_I77_VALIDATED_PSO_RETRY -ne '1' -or
        $i77RetryOptions.More.Count -ne ($i77InspectOptions.More.Count + 1) -or
        $i77InspectOptions.More.ContainsKey('VICTORY_I77_VALIDATED_PSO_RETRY')) {
        throw 'I7.7 PSO inspection and validator retry must be separate opt-in variables.'
    }
    foreach ($key in $offlineFallbackOptions.More.Keys) {
        if ($i77InspectOptions.More[$key] -ne $offlineFallbackOptions.More[$key]) {
            throw "I7.7 PSO inspection unexpectedly changed $key"
        }
    }
    foreach ($key in $i77InspectOptions.More.Keys) {
        if ($i77RetryOptions.More[$key] -ne $i77InspectOptions.More[$key]) {
            throw "I7.7 PSO validator retry unexpectedly changed $key"
        }
    }
    if ($i78RestoreOptions.More.VICTORY_I78_SEND_STATE_RESTORE -ne '1' -or
        $offlineFallbackOptions.More.ContainsKey('VICTORY_I78_SEND_STATE_RESTORE') -or
        $i78RestoreOptions.More.Count -ne ($offlineFallbackOptions.More.Count + 1) -or
        $i78RestoreOptions.MaxSeconds -ne $offlineFallbackOptions.MaxSeconds -or
        $i78RestoreOptions.MinFreeGB -ne $offlineFallbackOptions.MinFreeGB -or
        $i78RestoreOptions.GuardPollSeconds -ne $offlineFallbackOptions.GuardPollSeconds) {
        throw 'I7.8 send-state experiment must differ from I7.5 by one flag and retain the RAM guard.'
    }
    foreach ($key in $offlineFallbackOptions.More.Keys) {
        if ($i78RestoreOptions.More[$key] -ne $offlineFallbackOptions.More[$key]) {
            throw "I7.8 send-state restoration unexpectedly changed $key"
        }
    }
    if ($workOptions.MaxSeconds -ne 120 -or $workOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $workOptions.GuardPollSeconds -ne 1 -or -not $workOptions.ContainsKey('Safe') -or
        $workOptions.More.VICTORY_MESH_OUT_MB -ne '512' -or
        $workOptions.More.VICTORY_MESH_WORK_CENSUS -ne '1' -or
        $workOptions.More.VICTORY_PROLOGUE_MARKERS -ne '1' -or
        $workOptions.More.ContainsKey('VICTORY_MESH_BATCH_ARGS') -or
        $workOptions.More.ContainsKey('VICTORY_CARD_HOTSPOTS') -or
        $workOptions.More.VICTORY_D3D12_DRED -ne 'faults' -or
        $workOptions.More.Count -ne ($gpuBaseOptions.More.Count + 3)) {
        throw 'I5.9 mesh work counters and user scene markers must be opt-in and retain the 500-MiB / 1-second guard.'
    }
    if ($commandsOptions.More.VICTORY_MESH_COMMAND_CENSUS -ne '1' -or
        $commandsOptions.More.ContainsKey('VICTORY_PROLOGUE_MARKERS') -or
        $commandsOptions.More.ContainsKey('VICTORY_MESH_BATCH_COUNT_GATE') -or
        $commandsOptions.More.VICTORY_MESH_BATCH_ARGS -ne '1' -or
        $commandsOptions.More.VICTORY_MESH_OUT_MB -ne '512' -or
        $commandsOptions.More.Count -ne ($batchOptions.More.Count + 1) -or
        $denseOptions.More.VICTORY_CARD_HOTSPOTS_EVERY -ne '4' -or
        $denseOptions.More.VICTORY_MESH_PHASES -ne '1' -or
        $denseOptions.More.ContainsKey('VICTORY_MESH_BATCH_COUNT_GATE') -or
        $longOptions.MaxSeconds -ne 240) {
        throw 'I6.1 command census, 1/4 GPU sampling, and longer A/B must preserve 512 MiB batched baseline without count gating.'
    }
    if ($targetOptions.More.VICTORY_TARGET_DISPATCH_HASH -ne 'a33242afca01d943' -or
        $targetOptions.More.VICTORY_SHADER_SAVE_ONLY -ne 'a33242afca01d943' -or
        $targetOptions.More.VICTORY_SHADER_SAVE -ne 'X:\private-shaders-DO-NOT-UPLOAD' -or
        $targetOptions.More.Count -ne ($denseOptions.More.Count + 3) -or
        $denseOptions.More.ContainsKey('VICTORY_SHADER_SAVE') -or
        $targetOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $targetOptions.GuardPollSeconds -ne 1 -or
        $targetOptions.MaxSeconds -ne 120) {
        throw 'I6.2 target compute must capture only one shader outside shareable logs, retaining I6.1 sampling and 500 MiB guard.'
    }
    if ($targetOptions.More.ContainsKey('VICTORY_D3D12_BACKGROUND') -or
        $targetOptions.More.ContainsKey('VICTORY_GPU_EMPTY_CONTROLS') -or
        $controlOptions.More.VICTORY_D3D12_BACKGROUND -ne '0' -or
        $controlOptions.More.VICTORY_GPU_EMPTY_CONTROLS -ne '1' -or
        $controlOptions.More.Count -ne ($targetOptions.More.Count + 2) -or
        $controlOptions.MinFreeGB -ne $targetOptions.MinFreeGB -or
        $controlOptions.GuardPollSeconds -ne 1) {
        throw 'I6.4 background OFF and timestamp-only control must be opt-in and reach the lower-level launcher through -More; 500 MiB guard unchanged.'
    }
    if ($nullBaseOptions.More.ContainsKey('VICTORY_GPU_NULL_COMPUTE') -or
        $nullBaseOptions.More.VICTORY_GPU_EMPTY_CONTROLS -ne '1' -or
        $nullControlOptions.More.VICTORY_GPU_NULL_COMPUTE -ne '1' -or
        $nullControlOptions.More.Count -ne ($nullBaseOptions.More.Count + 1) -or
        $nullControlOptions.MaxSeconds -ne 120 -or
        $nullControlOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $nullControlOptions.GuardPollSeconds -ne 1) {
        throw 'I6.5 null-compute A/B must change only one opt-in variable, keeping I6.4 timestamps and the 500-MiB / 1-second guard.'
    }
    if ($sharedReadBaseOptions.More.ContainsKey('VICTORY_MESH_ARGS_SHARED_READ') -or
        $sharedReadOptions.More.VICTORY_MESH_ARGS_SHARED_READ -ne '1' -or
        $sharedReadOptions.More.Count -ne ($sharedReadBaseOptions.More.Count + 1) -or
        -not $sharedReadOptions.ContainsKey('Safe') -or
        $sharedReadOptions.MaxSeconds -ne 120 -or
        $sharedReadOptions.More.VICTORY_MESH_BATCH_ARGS -ne '1' -or
        $sharedReadOptions.More.VICTORY_MESH_OUT_MB -ne '512' -or
        $sharedReadOptions.More.ContainsKey('VICTORY_CARD_HOTSPOTS') -or
        $sharedReadOptions.More.ContainsKey('VICTORY_GPU_EMPTY_CONTROLS') -or
        $sharedReadOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $sharedReadOptions.GuardPollSeconds -ne 1) {
        throw 'I6.6 combined-read A/B must change one runtime flag, without timestamps or RAM safety changes.'
    }
    foreach ($key in $sharedReadBaseOptions.More.Keys) {
        if ($sharedReadOptions.More[$key] -ne $sharedReadBaseOptions.More[$key]) {
            throw "I6.6 combined read unexpectedly changed $key"
        }
    }
    if (-not $pixOptions.ContainsKey('Safe') -or
        $pixBaseOptions.More.ContainsKey('VICTORY_PIX_GPU_CAPTURER_DLL') -or
        $pixOptions.More.VICTORY_PIX_GPU_CAPTURER_DLL -ne $pixGpuCapturerFixture -or
        $pixOptions.More.Count -ne ($pixBaseOptions.More.Count + 1) -or
        $pixOptions.MaxSeconds -ne 120 -or
        $pixOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $pixOptions.GuardPollSeconds -ne 1) {
        throw 'I6.7 PIX opt-in must add exactly one environment variable to the 120s safe reference.'
    }
    foreach ($key in $pixBaseOptions.More.Keys) {
        if ($pixOptions.More[$key] -ne $pixBaseOptions.More[$key]) {
            throw "I6.7 PIX capture unexpectedly changed $key"
        }
    }
    if ($pixAutoOptions.More.VICTORY_PIX_AUTO_FRAME_FILE -ne $pixAutoFrameFixture -or
        $pixAutoOptions.More.VICTORY_PIX_AUTO_DELAY_SECONDS -ne '60' -or
        $pixAutoOptions.More.Count -ne ($pixOptions.More.Count + 2) -or
        $pixAutoOptions.MinFreeGB -ne $expectedMinFreeGB -or
        $pixAutoOptions.GuardPollSeconds -ne 1 -or
        $pixAutoOptions.MaxSeconds -ne 120) {
        throw 'I6.8 automatic PIX profile must add only a bounded frame file/timer, preserving the RAM watchdog.'
    }
    foreach ($key in $pixOptions.More.Keys) {
        if ($pixAutoOptions.More[$key] -ne $pixOptions.More[$key]) {
            throw "I6.8 automatic PIX capture unexpectedly changed $key"
        }
    }
    if (-not $safeOptions.ContainsKey('Safe') -or $fastOptions.ContainsKey('Safe')) {
        throw 'Performance selection must leave Safe enabled by default and disable it only opt-in.'
    }
    foreach ($options in @($safeOptions, $fastOptions)) {
        if ($options.MipDrop -ne 3 -or $options.Scale -ne 0.5 -or
            $options.More.VICTORY_UNDER_WIDE -ne '0' -or $options.More.VICTORY_LAND_ECHO -ne '0' -or
            $options.More.VICTORY_XMEM_TRACE -ne '1' -or
            $options.More.VICTORY_FPS_HEARTBEAT -ne '1') {
            throw 'Performance selection must not relax the RAM guard or graphics-safety preset.'
        }
    }
    if ($safeOptions.More.ContainsKey('VICTORY_WINDOW_KB') -or
        $fastOptions.More.ContainsKey('VICTORY_WINDOW_KB') -or
        $gridOptions.ContainsKey('Safe') -or
        $gridOptions.More.VICTORY_WINDOW_KB -ne '1024' -or
        $gridOptions.More.VICTORY_MEMORY_MAP -ne '1' -or
        $gridOptions.More.VICTORY_MEMORY_CATEGORIES -ne '1' -or
        $gridOptions.More.VICTORY_XMEM_TRACE -ne '1') {
        throw 'CP-02H window-grid diagnostics must be explicit and preserve the RAM guard.'
    }
    if ($safeOptions.More.ContainsKey('VICTORY_WINDOW_BUDGET_MB') -or
        $fastOptions.More.ContainsKey('VICTORY_WINDOW_BUDGET_MB') -or
        -not $budgetOptions.ContainsKey('Safe') -or
        $budgetOptions.More.VICTORY_WINDOW_BUDGET_MB -ne '2048' -or
        $budgetOptions.MipDrop -ne 3 -or
        $budgetOptions.Scale -ne 0.5 -or $budgetOptions.MaxSeconds -ne 90) {
        throw 'CP-02I I3 RAM cap must be opt-in, safe-profile compatible and watchdog bounded.'
    }
    foreach ($options in @($censusOptions, $policyOptions)) {
        if (-not $options.ContainsKey('Safe') -or
            $options.MaxSeconds -ne 90 -or $options.More.VICTORY_WINDOW_BUDGET_MB -ne '2048' -or
            $options.More.VICTORY_MEMORY_CATEGORIES -ne '1' -or
            $options.More.VICTORY_MEMORY_MAP -ne '2' -or
            $options.More.VICTORY_I4_DSTORAGE_STATS -ne '1' -or
            $options.More.VICTORY_RESIDENCY -ne '1') {
            throw 'CP-02I I4 A/B must keep the same diagnostics, budget and watchdog.'
        }
    }
    foreach ($name in @('VICTORY_I4_EARLY_PRESSURE', 'VICTORY_I4_DSTORAGE_BUDGET')) {
        if ($censusOptions.More.ContainsKey($name) -or -not $policyOptions.More.ContainsKey($name)) {
            throw "CP-02I I4 opt-in is not isolated: $name"
        }
    }
    if ($coverOptions.More.VICTORY_I41_COVERING_WINDOWS -ne '1' -or
        $coverOptions.More.ContainsKey('VICTORY_I4_EARLY_PRESSURE') -or
        $coverOptions.MinFreeGB -ne $censusOptions.MinFreeGB -or
        $coverOptions.More.VICTORY_MEMORY_MAP -ne $censusOptions.More.VICTORY_MEMORY_MAP -or
        $censusOptions.More.ContainsKey('VICTORY_I41_COVERING_WINDOWS') -or
        $policyOptions.More.ContainsKey('VICTORY_I41_COVERING_WINDOWS')) {
        throw 'CP-02I I4.1 covering-window test must be isolated and share the reference watchdog and census.'
    }
    if ($ownerOptions.More.VICTORY_I42_WINDOW_OWNERS -ne '1' -or
        $ownerOptions.More.VICTORY_WINDOW_BUDGET_MB -ne '2048' -or
        $ownerOptions.More.VICTORY_MEMORY_MAP -ne $censusOptions.More.VICTORY_MEMORY_MAP -or
        $ownerOptions.More.ContainsKey('VICTORY_I41_COVERING_WINDOWS') -or
        $ownerOptions.More.ContainsKey('VICTORY_I4_EARLY_PRESSURE') -or
        $censusOptions.More.ContainsKey('VICTORY_I42_WINDOW_OWNERS') -or
        $coverOptions.More.ContainsKey('VICTORY_I42_WINDOW_OWNERS')) {
        throw 'CP-02I I4.2 owner census must be opt-in, diagnostic-only and watchdog bounded.'
    }
    if ($pressureOptions.More.VICTORY_I43_PRESSURE_MAP -ne '1' -or
        $pressureOptions.MaxSeconds -ne 90 -or
        $pressureOptions.GuardPollSeconds -ne 1 -or
        -not $pressureOptions.ContainsKey('Safe') -or
        $pressureOptions.More.VICTORY_WINDOW_BUDGET_MB -ne '2048' -or
        $pressureOptions.More.VICTORY_MEMORY_CATEGORIES -ne '1' -or
        $pressureOptions.More.VICTORY_MEMORY_MAP -ne '2' -or
        $pressureOptions.More.VICTORY_I42_WINDOW_OWNERS -ne '1' -or
        $pressureOptions.More.ContainsKey('VICTORY_I4_EARLY_PRESSURE') -or
        $pressureOptions.More.ContainsKey('VICTORY_I41_COVERING_WINDOWS') -or
        $ownerOptions.More.ContainsKey('VICTORY_I43_PRESSURE_MAP') -or
        $censusOptions.More.ContainsKey('VICTORY_I43_PRESSURE_MAP')) {
        throw 'CP-02I I4.3 must add only one opt-in pressure map and keep the universal watchdog.'
    }
    if ($heapOptions.More.VICTORY_I44_DEFAULT_HEAP -ne '1' -or
        $heapOptions.More.VICTORY_I43_PRESSURE_MAP -ne '1' -or
        $heapOptions.More.VICTORY_I42_WINDOW_OWNERS -ne '1' -or
        $heapOptions.GuardPollSeconds -ne 1 -or
        $heapOptions.MaxSeconds -ne 90 -or -not $heapOptions.ContainsKey('Safe') -or
        $heapOptions.More.VICTORY_WINDOW_BUDGET_MB -ne '2048' -or
        $heapOptions.More.VICTORY_MEMORY_MAP -ne '2' -or
        $heapOptions.More.ContainsKey('VICTORY_I4_EARLY_PRESSURE') -or
        $heapOptions.More.ContainsKey('VICTORY_I41_COVERING_WINDOWS') -or
        $pressureOptions.More.ContainsKey('VICTORY_I44_DEFAULT_HEAP') -or
        $ownerOptions.More.ContainsKey('VICTORY_I44_DEFAULT_HEAP')) {
        throw 'CP-02I I4.4 must add only the opt-in default heap summary on top of I4.3; RAM guard unchanged.'
    }
    if ($traceOptions.GuardPollSeconds -ne 1 -or
        $traceOptions.MaxSeconds -ne 60 -or -not $traceOptions.ContainsKey('Safe') -or
        $traceOptions.More.VICTORY_WINDOW_BUDGET_MB -ne '2048' -or
        $traceOptions.More.VICTORY_MEMORY_MAP -ne '2' -or
        $traceOptions.More.VICTORY_I42_WINDOW_OWNERS -ne '1' -or
        $traceOptions.More.ContainsKey('VICTORY_I43_PRESSURE_MAP') -or
        $traceOptions.More.ContainsKey('VICTORY_I44_DEFAULT_HEAP') -or
        $traceOptions.More.ContainsKey('VICTORY_I4_EARLY_PRESSURE') -or
        $traceOptions.More.ContainsKey('VICTORY_I41_COVERING_WINDOWS')) {
        throw 'CP-02I I4.5 WPR profile must remain opt-in and isolated from all earlier profiles.'
    }
    Write-Host 'CP-02E PS5.1 self-test PASS (game execution not attempted)'
    return
}

if (-not (Test-Path -LiteralPath $victory -PathType Leaf)) {
    throw "victory.exe missing: $victory. Extract the complete verified diagnostic ZIP."
}
if (-not (Test-Path -LiteralPath $agility -PathType Leaf)) {
    throw "DirectX Agility SDK missing: $agility. Extract the complete diagnostic ZIP."
}
if (-not (Test-Path -LiteralPath $play -PathType Leaf)) { throw "Launcher missing: $play" }
if (-not $GameExe) { throw 'Specify -GameExe with the path to your own local game_scarlett_master.exe.' }
if (-not (Test-Path -LiteralPath $GameExe -PathType Leaf)) {
    throw "Game executable not found: $GameExe. Game files must remain on your local disk."
}
$GameExe = (Resolve-Path -LiteralPath $GameExe).Path
if (-not $GameExe.EndsWith('.exe', [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unexpected game filename (not an .exe): $GameExe"
}
if ($GameExe.StartsWith($bundle + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Game executable must be outside the diagnostic/source directory.'
}

# I6.7 PIX is installed separately by the user, never copied into a build.
# Discover the matching x64 capturer explicitly before any game process starts.
if ($PixDllPath -and -not $PixCapture) {
    throw 'I6.7 -PixDllPath requires -PixCapture.'
}
if ($PixCapture) {
    $pixRoot = Join-Path $env:ProgramFiles 'Microsoft PIX'
    if (-not (Test-Path -LiteralPath $pixRoot -PathType Container)) {
        throw "I6.7 installed Microsoft PIX directory not found: $pixRoot"
    }
    if (-not $PixDllPath) {
        $pixFound = @(Get-ChildItem -LiteralPath $pixRoot -Recurse -File -Filter 'WinPixGpuCapturer.dll' -ErrorAction Stop |
            Where-Object { $_.FullName -notmatch '\\(x86|arm64)\\' })
        if ($pixFound.Count -ne 1) {
            $foundPaths = ($pixFound | ForEach-Object { $_.FullName }) -join '; '
            throw "I6.7 expected one installed x64 PIX GPU capturer; found $($pixFound.Count). Specify -PixDllPath explicitly: $foundPaths"
        }
        $PixDllPath = $pixFound[0].FullName
    }
    if (-not (Test-Path -LiteralPath $PixDllPath -PathType Leaf)) {
        throw "I6.7 PIX GPU capturer not found: $PixDllPath"
    }
    $PixDllPath = (Resolve-Path -LiteralPath $PixDllPath).Path
    if (-not $PixDllPath.StartsWith($pixRoot.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) -or
        -not [System.IO.Path]::GetFileName($PixDllPath).Equals('WinPixGpuCapturer.dll', [StringComparison]::OrdinalIgnoreCase) -or
        $PixDllPath -match '\\(x86|arm64)\\') {
        throw 'I6.7 PIX GPU capturer must be the x64 WinPixGpuCapturer.dll from the installed Microsoft PIX directory.'
    }
}

$gameRoot = Split-Path $GameExe -Parent
$store = Split-Path $gameRoot -Parent
if (-not $LogDir) { $LogDir = Join-Path $store 'GTA6_CP02E_logs' }
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
$LogDir = (Resolve-Path -LiteralPath $LogDir).Path
$env:VICTORY_GAME_DIR = $gameRoot
$env:VICTORY_CACHE_DIR = Join-Path $store 'victory-cache'
$env:VICTORY_DATA_DIR = Join-Path $store 'victory-data'
New-Item -ItemType Directory -Path $env:VICTORY_CACHE_DIR, $env:VICTORY_DATA_DIR -Force | Out-Null

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$preflightLog = Join-Path $LogDir "cp02e-preflight-$stamp.txt"
$gpuLog = Join-Path $LogDir "cp02e-gpu-$stamp.txt"
$graphics = @()
try { $graphics = @(Get-CimInstance Win32_VideoController -ErrorAction Stop | Select-Object -ExpandProperty Name) }
catch { Write-Warning "GPU inventory unavailable: $($_.Exception.Message)" }
$matchedGpu = @($graphics | Where-Object { $_ -match 'GTX\s*1080\s*Ti' }).Count -gt 0
$gameHash = (Get-FileHash -LiteralPath $GameExe -Algorithm SHA256).Hash
$metadata = @(
    "CP-02E preflight UTC: $([DateTime]::UtcNow.ToString('o'))",
    "Windows build: $([Environment]::OSVersion.Version.Build)",
    "PowerShell: $($PSVersionTable.PSVersion)",
    "GPU(s): $($graphics -join '; ')",
    "GTX 1080 Ti identified: $matchedGpu",
    "Game executable (local only): $GameExe",
    "Game executable SHA256: $gameHash",
    "Host executable: $victory",
    "Host executable SHA256: $((Get-FileHash -LiteralPath $victory -Algorithm SHA256).Hash)",
    "I3 optional CPU window budget (MiB; zero disables): $WindowBudgetMB",
    "I4 memory diagnostics: $([bool]($MemoryDiagnostics -or $MemoryPolicy -or $OwnerCensus -or $PressureMap))",
    "I4 early-memory policy: $([bool]$MemoryPolicy)",
    "I4.1 covering-window reuse: $([bool]$CoveringWindows)",
    "I4.2 non-mutating window-owner census: $([bool]$OwnerCensus)",
    "I4.3 pressure-triggered VirtualQuery census: $([bool]$PressureMap)",
    "I4.4 default process heap boundary: $([bool]$HeapBoundary)",
    "I4.5 opt-in WPR trace safety guard: $([bool]$WprTraceGuard)",
    "I4.9 DRED mode: $(if ($DredFaults) { 'faults (auto-breadcrumbs forced OFF)' } else { 'light (auto-breadcrumbs ON)' })",
    'I5.0 title-present FPS heartbeat: enabled (5-second samples)',
    "I5.1 GPU submission timestamps: $([bool]$GpuSpans)",
    "I5.2 sampled GPU command hotspots: $([bool]$GpuHotspots)",
    "I5.3 sampled pipeline GPU-time totals: $([bool]$GpuHotspots)",
    "I5.4 sampled indirect mesh phases: $([bool]$GpuMeshPhases)",
    "I6.1 GPU hotspot sampling: 1/$GpuSampleEvery host lists",
    "I6.2 target compute hash and private local capture: $(if ($TargetComputeHash) { $TargetComputeHash } else { 'off' })",
    "I6.4 D3D12 background disable requested: $([bool]$D3D12BackgroundOff)",
    "I6.4 adjacent empty GPU timestamp controls: $([bool]$GpuEmptyControls)",
    "I6.5 resource-free compute Dispatch control: $([bool]$GpuNullCompute)",
    "I6.6 combined indirect mesh-argument read state: $([bool]$MeshArgsSharedRead)",
    "I6.7 PIX GPU capture requested: $([bool]$PixCapture)",
    "I6.7 selected installed PIX capturer (empty when off): $PixDllPath",
    "I6.8 PIX automatic frame capture delay in seconds (0=off): $PixAutoAfterSeconds",
    "I5.6 GPU zero-work count gate: $([bool]$MeshCountGate)",
    "I5.7 mesh-output buffer (MiB): $MeshOutputMB",
    "I5.8 batched GPU mesh arguments: $([bool]$MeshBatchArgs)",
    "I6.0 batched GPU zero-work count gate: $([bool]$MeshBatchCountGate)",
    "I7.0 multi-indirect mesh wave: $([bool]$MeshWave)",
    "I7.1 parallel batched mesh argument generator: $([bool]$MeshParallelArgs)",
    "I7.2 packed vertex reads in mesh emulation: $([bool]$MeshPackedReads)",
    "I7.5 offline compute PSO fallback: $([bool]$OfflineComputeFallback)",
    "I7.6 wave-wide last-resort shader fallback: $([bool]$WaveWideLastResort)",
    "I7.7 D3D12 debug and targeted PSO inspection: $([bool]$PsoInspect)",
    "I7.7 validator-signed PSO retry: $([bool]$PsoValidatedRetry)",
    "I7.8 GPU upload COPY_DEST restoration: $([bool]$SendStateRestore)",
    "I5.9 GPU mesh work census and F9/F10 markers: $([bool]$MeshWorkCensus)",
    "I6.1 emitted mesh command census, automatic fingerprints, no markers: $([bool]$MeshCommands)",
    'I4.6 free-RAM watchdog limit (MiB): 500',
    'I4.6 free-RAM watchdog poll interval (seconds): 1',
    "GPU cache: $env:VICTORY_CACHE_DIR",
    "Save data: $env:VICTORY_DATA_DIR",
    "Logs: $LogDir"
)
$metadata | Set-Content -LiteralPath $preflightLog -Encoding UTF8
Get-Content -LiteralPath $preflightLog | ForEach-Object { Write-Host $_ }
if ([Environment]::OSVersion.Version.Build -lt 22000) {
    Write-Warning 'This preset is intended for Windows 11; read the Agility SDK notes before continuing.'
}
if (-not $matchedGpu) {
    Write-Warning 'GTX 1080 Ti was not identified; check the selected GPU before a real launch.'
    if ($Run) { throw 'First boot aborted: target GPU not identified.' }
}
if ($ScanExe) {
    if (-not (Get-Command Start-MpScan -ErrorAction SilentlyContinue)) {
        throw 'Microsoft Defender custom scan is unavailable. Review the executable source before running.'
    }
    Write-Host 'Scanning ONLY the local executable with Microsoft Defender...'
    Start-MpScan -ScanType CustomScan -ScanPath $GameExe -ErrorAction Stop
    Write-Host 'Defender scan request completed. This does not prove file authenticity.'
}

Write-Host 'Running the host GPU capability probe...'
$oldPreference = $ErrorActionPreference
try {
    $ErrorActionPreference = 'Continue'
    & $victory gpu *> $gpuLog
    $gpuCode = $LASTEXITCODE
} finally { $ErrorActionPreference = $oldPreference }
Get-Content -LiteralPath $gpuLog -Tail 30 | ForEach-Object { Write-Host $_ }
if ($gpuCode -ne 0) { throw "GPU probe failed (exit $gpuCode). Log: $gpuLog" }

if (-not $Run) {
    Write-Host 'CP-02E preflight finished; the game was NOT launched. Add -Run to try booting.'
    return
}

if ($WindowGrid1M -and -not $Performance) {
    throw '-WindowGrid1M requires the explicit -Performance switch.'
}
if ($Run -and $GpuSpans -and ($Performance -or $WprTraceGuard -or -not $DredFaults)) {
    throw '-GpuSpans is a standalone Safe + DRED faults-only GPU profile; no Performance or WPR.'
}
if ($Run -and $GpuHotspots -and ($Performance -or $WprTraceGuard -or -not $DredFaults -or $GpuSpans)) {
    throw '-GpuHotspots requires Safe + DRED faults-only, without WPR, Performance or -GpuSpans.'
}
if ($Run -and $GpuMeshPhases -and -not $GpuHotspots) {
    throw '-GpuMeshPhases requires -GpuHotspots and the existing safe I5.3 profile.'
}
if ($Run -and $GpuSampleEvery -ne 16 -and -not $GpuHotspots) {
    throw '-GpuSampleEvery 4 requires -GpuHotspots.'
}
if ($TargetComputeHash -and $TargetComputeHash -cnotmatch '^[0-9a-fA-F]{16}$') {
    throw 'I6.2 target compute hash must contain exactly 16 hex digits.'
}
if ($Run -and $TargetComputeHash -and (-not $GpuHotspots -or -not $DredFaults -or $Performance -or $WprTraceGuard -or $GpuSpans)) {
    throw 'I6.2 target compute requires Safe, DRED faults-only and GPU hotspots, without WPR or GPU spans.'
}
if ($Run -and $GpuEmptyControls -and (-not $TargetComputeHash -or -not $GpuHotspots)) {
    throw 'I6.4 empty GPU controls require a target compute hash and GPU hotspots.'
}
if ($Run -and $GpuNullCompute -and (-not $TargetComputeHash -or -not $GpuEmptyControls -or -not $GpuHotspots)) {
    throw 'I6.5 null compute requires target compute sampling and I6.4 empty controls.'
}
if ($Run -and $MeshArgsSharedRead -and (-not $MeshBatchArgs -or -not $DredFaults -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshBatchCountGate -or $MeshCountGate)) {
    throw 'I6.6 combined mesh read requires Safe + DRED faults-only + batched arguments without GPU timestamps, count gating or WPR.'
}
if ($Run -and $PixCapture -and (-not $DredFaults -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $GpuEmptyControls -or $GpuNullCompute -or $D3D12BackgroundOff -or $TargetComputeHash -or $MeshArgsSharedRead -or $MeshCountGate -or $MeshBatchCountGate -or $MeshPackedReads -or $MeshWorkCensus -or $MeshCommands -or -not $MeshBatchArgs -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120)) {
    throw 'I6.7 PIX needs a 120-second Safe + DRED faults-only + batched 512-MiB mesh run, without simultaneous timestamp, WPR or performance experiments.'
}
if ($Run -and $PixAutoAfterSeconds -gt 0 -and (-not $PixCapture -or $PixAutoAfterSeconds -lt 10)) {
    throw 'I6.8 automated PIX frame requires -PixCapture and a 10-90 second delay.'
}
if ($Run -and $D3D12BackgroundOff -and (-not $DredFaults -or -not $GpuHotspots -or $Performance -or $WprTraceGuard -or $GpuSpans)) {
    throw 'I6.4 background experiment requires Safe + DRED faults-only GPU hotspots without WPR or GPU spans.'
}
if ($Run -and $MeshCommands -and (-not $DredFaults -or $Performance -or $WprTraceGuard -or $GpuSpans -or $MeshWorkCensus)) {
    throw 'I6.1 -MeshCommands requires Safe + DRED faults-only without WPR, GPU spans or manual work markers.'
}
if ($Run -and $MeshBatchCountGate -and (-not $MeshBatchArgs -or $MeshCountGate -or -not $DredFaults -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus)) {
    throw 'I6.0 -MeshBatchCountGate requires -MeshBatchArgs + Safe + -DredFaults without other GPU profiling or WPR.'
}
if ($Run -and $MeshWave -and (-not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $MeshCountGate -or $MeshBatchCountGate -or $MeshArgsSharedRead -or $PixCapture -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.0 -MeshWave requires 120 seconds, Safe, DRED faults-only, 512-MiB mesh output and batched arguments, without other GPU experiments.'
}
if ($Run -and $MeshParallelArgs -and (-not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshArgsSharedRead -or $PixCapture -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.1 -MeshParallelArgs requires 120-second Safe + DRED faults-only + I5.8 512-MiB mesh with no other GPU experiments.'
}
if ($Run -and $MeshPackedReads -and (-not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshArgsSharedRead -or $PixCapture -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.2 -MeshPackedReads requires 120-second Safe + DRED faults-only + I5.8 512-MiB mesh with no other GPU experiments.'
}
if ($Run -and $OfflineComputeFallback -and (-not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshArgsSharedRead -or $PixCapture -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshWorkCensus -or $MeshCommands -or $TargetComputeHash)) {
    throw 'I7.5 -OfflineComputeFallback requires 120-second Safe + DRED faults-only + I5.8 512-MiB mesh without other GPU experiments.'
}
if ($Run -and $WaveWideLastResort -and (-not $OfflineComputeFallback -or -not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $PixCapture -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.6 -WaveWideLastResort requires the unchanged I7.5 baseline and no other GPU experiment.'
}
if ($Run -and $I83LdsPrivate -and (-not $OfflineComputeFallback -or -not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $WaveWideLastResort -or $PsoInspect -or $PsoValidatedRetry -or $SendStateRestore -or $PixCapture -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I8.3 -I83LdsPrivate needs the I7.8 Safe 120-second baseline and cannot combine with other GPU experiments.'
}
if ($Run -and $PsoValidatedRetry -and -not $PsoInspect) {
    throw 'I7.7 -PsoValidatedRetry requires -PsoInspect.'
}
if ($Run -and $PsoInspect -and (-not $OfflineComputeFallback -or -not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $WaveWideLastResort -or $PixCapture -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.7 PSO inspection requires the I7.5 Safe 120-second reference and no other GPU experiment.'
}
if ($Run -and $SendStateRestore -and (-not $OfflineComputeFallback -or -not $MeshBatchArgs -or -not $DredFaults -or $MeshOutputMB -ne 512 -or $MaxSeconds -ne 120 -or $WaveWideLastResort -or $PixCapture -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases -or $MeshCountGate -or $MeshBatchCountGate -or $MeshWave -or $MeshParallelArgs -or $MeshPackedReads -or $MeshWorkCensus -or $MeshCommands)) {
    throw 'I7.8 send-state restoration requires the I7.5 Safe 120-second reference and no other GPU experiment.'
}
if ($Run -and $MeshWorkCensus -and (-not $DredFaults -or $Performance -or $WprTraceGuard -or $GpuSpans -or $GpuHotspots -or $GpuMeshPhases)) {
    throw '-MeshWorkCensus requires Safe + -DredFaults without GPU timestamp, WPR or Performance experiments.'
}
if ($Run -and $GpuMeshPhases -and $MaxSeconds -gt 120) {
    throw 'I5.5 mesh phase diagnosis is bounded to at most 120 seconds.'
}
if ($Run -and $GpuMeshPhases -and $MaxSeconds -gt 90 -and (-not $GpuHotspots -or
    -not $DredFaults -or $Performance -or $WprTraceGuard -or $GpuSpans)) {
    throw 'I5.5 91-120 seconds requires Safe + -DredFaults -GpuHotspots -GpuMeshPhases, without WPR or -GpuSpans.'
}
if ($Run -and $PressureMap -and (-not $OwnerCensus -or $WindowBudgetMB -ne 2048 -or
    $Performance -or $WindowGrid1M -or $CoveringWindows -or $MemoryPolicy)) {
    throw '-PressureMap requires -OwnerCensus -WindowBudgetMB 2048, Safe mode, and no other memory experiments.'
}
if ($Run -and $HeapBoundary -and -not $PressureMap) {
    throw '-HeapBoundary requires -PressureMap; it never runs without the I4.3 safety profile.'
}
if ($Run -and $WprTraceGuard -and (-not $OwnerCensus -or $WindowBudgetMB -ne 2048 -or
    $Performance -or $WindowGrid1M -or $CoveringWindows -or $MemoryPolicy -or
    $PressureMap -or $HeapBoundary)) {
    throw '-WprTraceGuard requires -OwnerCensus -WindowBudgetMB 2048, Safe mode, and no I4.3/I4.4 trace overhead.'
}
if ($Run -and $WprTraceGuard) {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList $identity
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'I4.5 game launch must run in a NON-ADMIN PowerShell. Only the separate WPR recorder needs Administrator.'
    }
    $freeGB = [double](Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).FreePhysicalMemory * 1KB / 1GB
    if ($freeGB -lt 12) {
        throw "I4.5 refuses to launch with only $([math]::Round($freeGB, 2)) GiB free RAM; close background apps first."
    }
}

Write-Warning 'Experimental first boot: title PSO, root resources and GPU indirect behavior remain incomplete.'
Write-Warning 'An unknown or untrusted game executable is NOT made safe by this diagnostic tool.'
if ($Performance) {
    Write-Warning 'OPT-IN performance experiment: renderer CPU shortcuts may change title behavior; stop on artifacts, TDR or new errors.'
}
if ($WindowGrid1M) {
    Write-Warning 'CP-02H 1-MiB windows plus costly memory categories/map: experimental; default GPU root-view windows remain 4 MiB.'
}
if ($WindowBudgetMB -gt 0) {
    Write-Warning "CP-02I I3 opt-in RAM cap: $WindowBudgetMB MiB. Idle CPU windows may be recopied; measure both RAM and frame time."
}
if ($MemoryDiagnostics -or $MemoryPolicy -or $OwnerCensus -or $PressureMap) {
    Write-Warning 'CP-02I I4 memory census enabled: address-space walks can temporarily delay rendering.'
}
if ($MemoryPolicy) {
    Write-Warning 'CP-02I I4 policy enabled: early RAM pressure and bounded DirectStorage intermediates; GPU-resource retention unchanged.'
}
if ($CoveringWindows) {
    Write-Warning 'CP-02I I4.1: experimental full-coverage window sharing; keep the I4 reference run for comparison.'
}
if ($OwnerCensus) {
    Write-Warning 'CP-02I I4.2: measuring COM/Arc owner groups and submission counters; no GPU resources will be freed.'
}
if ($PressureMap) {
    Write-Warning 'CP-02I I4.3: one extra, potentially blocking memory-map walk at <=6 GiB free RAM and >=10 GiB private bytes; no memory will be reclaimed. The 500-MiB RAM watchdog polls every 1 second.'
}
if ($HeapBoundary) {
    Write-Warning 'CP-02I I4.4: read-only HeapSummary of the default Windows process heap; other private heaps/driver allocations are NOT classified. A summary may temporarily block heap allocation; no memory will be freed.'
}
if ($DredFaults) {
    Write-Warning 'CP-02I I4.9 A/B: DRED auto-breadcrumbs forced off; GPU page-fault reporting remains on. Compare against the light-mode baseline; this is not proven to save RAM yet.'
}
if ($GpuSpans) {
    Write-Warning 'CP-02I I5.1 GPU timestamp lists add D3D12 work and delay measurements by up to 512 submissions; NOT a comparable FPS benchmark.'
}
if ($GpuHotspots) {
    Write-Warning "CP-02I I5.2/I5.3 samples timestamps and grouped shader costs in 1/$GpuSampleEvery host lists, reads after GPU completion; NOT a comparable FPS benchmark."
}
if ($TargetComputeHash) {
    Write-Warning 'I6.2 saves selected proprietary shader binaries ONLY to the local private-shaders-DO-NOT-UPLOAD folder, outside shareable logs. Do not upload that folder.'
}
if ($D3D12BackgroundOff) {
    Write-Warning 'I6.4 requests D3D12 background processing OFF. Verify I6.4 host log requested=true applied=true; a failed device/API request is not a valid OFF test.'
}
if ($GpuEmptyControls) {
    Write-Warning 'I6.4 inserts two additional timestamp-only intervals around sampled target Dispatch calls; no additional draw or Dispatch. This diagnostic perturbs timing and is not an FPS benchmark.'
}
if ($GpuNullCompute) {
    Write-Warning 'I6.5 submits one additional 1-thread compute Dispatch per sampled target; PSO change and restoration are timestamped separately. GPU work and timing change; NOT an FPS benchmark.'
}
if ($PixCapture) {
    Write-Warning 'I6.7 PIX GPU capture: the loaded capture DLL and recording can substantially affect GPU/CPU memory, VRAM and frame time. Not a comparable FPS run; capture one frame and keep proprietary .wpix files local.'
}
if ($PixAutoAfterSeconds -gt 0) {
    Write-Warning "I6.8 automatically asks PIX to capture exactly one upcoming GPU frame $PixAutoAfterSeconds seconds after host startup. A .wpix file may contain proprietary game resources and must not be shared."
}
if ($GpuMeshPhases) {
    Write-Warning 'CP-02I I5.4 additionally timestamps bounded mesh-emulator stages; not a performance optimization or a comparable FPS benchmark.'
}
if ($MeshWorkCensus) {
    Write-Warning 'CP-02I I5.9: GPU readback samples 1/16 indirect mesh calls (up to 8 records each) only after list completion. Extra GPU copies/barriers affect FPS; this is NOT an FPS benchmark.'
    Write-Host 'Prologue markers: hold F9 briefly for a cutscene/title card/audio cue, F10 for gameplay; only while the game window has focus. Markers write timestamps, not game assets.'
}
if ($MeshCommands) {
    Write-Warning 'CP-02I I6.1: only mesh-as-compute commands are counted, with CPU workload signatures per frame. Extra CPU accounting affects FPS. No manual prologue markers and no game assets in these logs.'
}
if ($WprTraceGuard) {
    Write-Warning 'CP-02I I4.5 WPR: the game watchdog is 500 MiB/1 s, but the separate elevated WPR recorder still stops tracing at under 6 GiB free RAM. This is not an FPS benchmark.'
}
Write-Warning 'CP-02I I4.6: bounded test stops below 500 MiB free physical RAM, checked every 1 s. DANGER: Windows can freeze, page heavily or run out of memory between samples. Save other work before running; no guarantee of OS safety.'
if ($MeshCountGate) {
    Write-Warning 'CP-02I I5.6: GPU zero-work indirect count gate enabled for A/B performance measurement. This changes ExecuteIndirect command counts; rendering correctness is not yet proven on GTX 1080 Ti.'
}
if ($MeshBatchArgs -and $MeshCountGate) {
    throw 'I5.8 batched GPU mesh arguments cannot be combined with the I5.6 count gate.'
}
if ($MeshBatchArgs) {
    Write-Warning 'CP-02I I5.8: batched GPU mesh arguments are experimental. Up to 64 indirect slices share one generated argument batch; rendering correctness and speed are unproven on GTX 1080 Ti.'
}
if ($MeshBatchCountGate) {
    Write-Warning 'CP-02I I6.0: experimental per-slice GPU command counts are generated within the existing batched arguments shader; the I5.6 standalone count gate previously regressed. Compare A/B for performance AND graphical correctness.'
}
if ($MeshOutputMB -ne 64) {
    Write-Warning "CP-02I I5.7: mesh output buffer increased from the 64-MiB reference to $MeshOutputMB MiB. May change VRAM use; measured performance and graphical correctness remain unproven."
}
$mode = if ($WindowGrid1M) { 'Performance + CP-02H 1-MiB sized windows' } elseif ($Performance) { 'Performance (thin lists, renderer ports 1/2)' } else { 'Safe' }
if ($WindowBudgetMB -gt 0) { $mode += " + I3 CPU window budget $WindowBudgetMB MiB" }
if ($MemoryDiagnostics -or $MemoryPolicy -or $OwnerCensus -or $PressureMap) { $mode += ' + I4 memory census' }
if ($MemoryPolicy) { $mode += ' + I4 early-memory policy' }
if ($CoveringWindows) { $mode += ' + I4.1 full-coverage window reuse' }
if ($OwnerCensus) { $mode += ' + I4.2 window-owner census' }
if ($PressureMap) { $mode += ' + I4.3 pressure memory map' }
if ($HeapBoundary) { $mode += ' + I4.4 default heap boundary' }
if ($WprTraceGuard) { $mode += ' + I4.5 WPR capture' }
if ($DredFaults) { $mode += ' + I4.9 DRED faults-only' } else { $mode += ' + DRED light' }
if ($GpuSpans) { $mode += ' + I5.1 GPU submission timestamps' }
if ($GpuHotspots) { $mode += ' + I5.3 GPU command/pipeline totals' }
if ($D3D12BackgroundOff) { $mode += ' + I6.4 D3D12 background OFF (requested)' }
if ($GpuEmptyControls) { $mode += ' + I6.4 empty GPU timestamp controls' }
if ($GpuNullCompute) { $mode += ' + I6.5 resource-free compute Dispatch control' }
if ($MeshArgsSharedRead) { $mode += ' + I6.6 combined indirect read state' }
if ($PixCapture) { $mode += ' + I6.7 PIX GPU capture attach' }
if ($PixAutoAfterSeconds -gt 0) { $mode += " + I6.8 automatic PIX frame after $PixAutoAfterSeconds seconds" }
if ($GpuMeshPhases) { $mode += ' + I5.4 indirect mesh phase breakdown' }
if ($MeshCountGate) { $mode += ' + I5.6 GPU zero-work count gate' }
if ($MeshOutputMB -ne 64) { $mode += " + I5.7 mesh output $MeshOutputMB MiB" }
if ($MeshBatchArgs) { $mode += ' + I5.8 batched GPU mesh arguments' }
if ($MeshBatchCountGate) { $mode += ' + I6.0 batched zero-work count gate' }
if ($MeshWave) { $mode += ' + I7.0 multi-indirect mesh wave' }
if ($MeshParallelArgs) { $mode += ' + I7.1 parallel batched argument generator' }
if ($MeshPackedReads) { $mode += ' + I7.2 packed mesh vertex reads' }
if ($OfflineComputeFallback) { $mode += ' + I7.5 offline compute cache fallback' }
if ($WaveWideLastResort) { $mode += ' + I7.6 wave-wide last-resort shader fallback' }
if ($I83LdsPrivate) { $mode += ' + I8.3 opt-in conservative per-lane LDS fallback' }
if ($PsoInspect) { $mode += ' + I7.7 D3D12 debug and PSO inspection (not a benchmark)' }
if ($PsoValidatedRetry) { $mode += ' + I7.7 validator-signed retry of three compute PSOs' }
if ($SendStateRestore) { $mode += ' + I7.8 copy-destination state restoration' }
if ($MeshWorkCensus) { $mode += ' + I5.9 GPU work census + manual prologue markers' }
if ($MeshCommands) { $mode += ' + I6.1 emitted mesh command census + automatic frame fingerprints' }
Write-Host "Launching at 1280x720 (Series S, $mode, MipDrop 3), capped at $MaxSeconds seconds."
Write-Host 'When the user-selection screen appears, use Enter in the game window.'
$pixAutoFramePath = ''
if ($PixAutoAfterSeconds -gt 0) {
    # Keep binary game frame captures outside the /game shareable-log folder.
    # The user alone retains this private folder; controller ZIP excludes it.
    $pixPrivateDir = Join-Path (Split-Path -Parent $LogDir) 'private-pix-DO-NOT-UPLOAD'
    New-Item -ItemType Directory -Path $pixPrivateDir -Force | Out-Null
    $pixAutoFramePath = Join-Path $pixPrivateDir 'gpu-frame.wpix'
    if (Test-Path -LiteralPath $pixAutoFramePath) {
        throw "I6.8 refuses to overwrite an existing private PIX capture: $pixAutoFramePath"
    }
}
$launch = New-Cp02eLaunchOptions -FastMode ([bool]$Performance) -Grid1M ([bool]$WindowGrid1M) `
    -Census ([bool]($MemoryDiagnostics -or $OwnerCensus -or $PressureMap)) -Policy ([bool]$MemoryPolicy) `
    -Covering ([bool]$CoveringWindows) -Owners ([bool]$OwnerCensus) -Pressure ([bool]$PressureMap) `
    -Heap ([bool]$HeapBoundary) `
    -TraceGuard ([bool]$WprTraceGuard) -DredFaults ([bool]$DredFaults) -CardSpans ([bool]$GpuSpans) -CardHotspots ([bool]$GpuHotspots) -MeshPhases ([bool]$GpuMeshPhases) -GpuSampleEvery $GpuSampleEvery -TargetComputeHash $TargetComputeHash -D3D12BackgroundOff ([bool]$D3D12BackgroundOff) -GpuEmptyControls ([bool]$GpuEmptyControls) -GpuNullCompute ([bool]$GpuNullCompute) -MeshArgsSharedRead ([bool]$MeshArgsSharedRead) -PixGpuCapturerDll $PixDllPath -PixAutoAfterSeconds $PixAutoAfterSeconds -PixAutoFramePath $pixAutoFramePath -CountGate ([bool]$MeshCountGate) -BatchArgs ([bool]$MeshBatchArgs) -BatchCountGate ([bool]$MeshBatchCountGate) -MeshWave ([bool]$MeshWave) -MeshParallelArgs ([bool]$MeshParallelArgs) -MeshPackedReads ([bool]$MeshPackedReads) -OfflineComputeFallback ([bool]$OfflineComputeFallback) -WaveWideLastResort ([bool]$WaveWideLastResort) -PsoInspect ([bool]$PsoInspect) -PsoValidatedRetry ([bool]$PsoValidatedRetry) -SendStateRestore ([bool]$SendStateRestore) -WorkCensus ([bool]$MeshWorkCensus) -MeshCommands ([bool]$MeshCommands) -MeshOutputMB $MeshOutputMB `
    -I83LdsPrivate ([bool]$I83LdsPrivate) -BudgetMB $WindowBudgetMB -TargetExe $GameExe `
    -Seconds $MaxSeconds -DiagnosticsDir $LogDir
& $play @launch
Write-Host "CP-02E finished. Keep the files in $LogDir for our analysis; do not upload game assets."
