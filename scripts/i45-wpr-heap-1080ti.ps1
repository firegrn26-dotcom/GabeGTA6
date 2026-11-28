# CP-02I I4.5: bounded Windows Performance Recorder heap call-stack trace.
# Elevated recorder only. NEVER launches the untrusted/title game process.
# Start the game from a SEPARATE, non-elevated PowerShell via the normal
# first-boot-1080ti.ps1 -WprTraceGuard (I4.6: 500-MiB game watchdog;
# this recorder independently stops tracing below 6 GiB free RAM).
# This script temporarily enables IFEO heap tracing for victory.exe.
# The -Cleanup switch disables that setting if a prior recorder was interrupted.
param(
    [switch]$SelfTest,
    [switch]$Record,
    [switch]$Cleanup,
    # Only for I4.7 non-admin controller; uses two marker files in TraceDir.
    [switch]$Orchestrated,
    [ValidateRange(45, 120)][int]$MaxSeconds = 75,
    [string]$TraceDir = ''
)
$ErrorActionPreference = 'Stop'
$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$firstBoot = Join-Path $PSScriptRoot 'first-boot-1080ti.ps1'
$victory = Join-Path $bundle 'target\diag\victory.exe'

# If orchestration fails before the ready marker, notify the regular-user
# controller without requiring it to inspect a disappearing elevated window.
trap {
    if ($Orchestrated -and $TraceDir -and (Test-Path -LiteralPath $TraceDir -PathType Container)) {
        try {
            $_.Exception.Message | Set-Content -LiteralPath (Join-Path $TraceDir 'I47-recorder-error.txt') -Encoding UTF8
        } catch { }
    }
    break
}

function Test-I45ActiveTraceFlags {
    param([object]$Existing)
    # WPR's normal 'disable' leaves TracingFlags=0 in some Windows builds.
    # That zero is inactive and must not force manual registry edits.
    return ($null -ne $Existing -and [uint32]$Existing.TracingFlags -ne 0)
}

if ($SelfTest) {
    foreach ($path in @($PSCommandPath, $firstBoot)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing script: $path" }
        $tokens = $null
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        if ($errors.Count -ne 0) { throw "PowerShell parse errors in ${path}: $($errors | Out-String)" }
    }
    if ($Record -or $Cleanup -or $Orchestrated) { throw 'SelfTest cannot be combined with changes to WPR or IFEO.' }
    if ((Test-I45ActiveTraceFlags $null) -or
        (Test-I45ActiveTraceFlags ([pscustomobject]@{ TracingFlags = 0 })) -or
        -not (Test-I45ActiveTraceFlags ([pscustomobject]@{ TracingFlags = 1 }))) {
        throw 'I4.6 inactive IFEO TracingFlags=0 regression.'
    }
    Write-Host 'CP-02I I4.5 PS5.1 self-test PASS (WPR/IFEO and game untouched)'
    return
}

if ($Record -eq $Cleanup) {
    throw 'Choose exactly one action: -Record or -Cleanup; neither is automatic.'
}
if ($Orchestrated -and -not $Record) {
    throw '-Orchestrated only applies to -Record; use the non-admin I4.7 controller.'
}

# WPR HeapTracingConfig modifies HKLM IFEO; do not proceed without an
# explicitly elevated administrator shell. This script never starts victory.
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList $identity
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'I4.5 WPR setup requires an elevated PowerShell. Run the GAME separately in a normal, non-admin terminal.'
}

$wprCommand = Get-Command wpr.exe -ErrorAction SilentlyContinue
if ($null -eq $wprCommand) {
    throw 'wpr.exe unavailable. Install the official Windows Performance Toolkit before attempting I4.5; no registry settings were changed.'
}
$wpr = $wprCommand.Source

if ($Cleanup) {
    & $wpr -HeapTracingConfig victory.exe disable
    if ($LASTEXITCODE -ne 0) { throw "WPR IFEO cleanup failed (exit $LASTEXITCODE)." }
    Write-Host 'I4.5 IFEO victory.exe heap tracing disabled. Existing WPR recordings were NOT touched.' -ForegroundColor Green
    return
}

if (-not (Test-Path -LiteralPath $victory -PathType Leaf)) {
    throw "Diagnostic host missing: $victory"
}
if (@(Get-Process -Name victory -ErrorAction SilentlyContinue).Count -gt 0) {
    throw 'Another victory.exe is already running. Close it before enabling per-image heap tracing.'
}

$ifeo = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\victory.exe'
if (Test-Path -LiteralPath $ifeo) {
    $existing = Get-ItemProperty -LiteralPath $ifeo -Name TracingFlags -ErrorAction SilentlyContinue
    if (Test-I45ActiveTraceFlags $existing) {
        throw 'victory.exe has nonzero IFEO TracingFlags. Refusing to overwrite an active tracing setup.'
    }
}

if (-not $TraceDir) {
    $TraceDir = Join-Path $bundle ('logs\I45-heaptrace-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
}
if (Test-Path -LiteralPath $TraceDir) {
    if (-not $Orchestrated -or @(Get-ChildItem -LiteralPath $TraceDir -Force -ErrorAction Stop).Count -ne 0) {
        throw "Trace directory must be new, or empty when orchestrated: $TraceDir"
    }
}

$os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
$freeGB = [double]$os.FreePhysicalMemory * 1KB / 1GB
if ($freeGB -lt 16) {
    throw "Only $([math]::Round($freeGB, 2)) GiB free physical RAM. I4.5 requires >=16 GiB before starting a heap trace."
}

$driveRoot = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($TraceDir))
$disk = New-Object -TypeName IO.DriveInfo -ArgumentList $driveRoot
if ($disk.AvailableFreeSpace -lt 10GB) {
    throw 'Less than 10 GiB disk space available for the WPR ETL. No tracing was started.'
}

$null = New-Item -ItemType Directory -Path $TraceDir -Force
$TraceDir = (Resolve-Path -LiteralPath $TraceDir).Path
$trace = Join-Path $TraceDir 'I45-heap-allocation-stacks.etl'
$summary = Join-Path $TraceDir 'I45-trace-summary.txt'
$readyMarker = Join-Path $TraceDir 'I47-recorder-ready.txt'
$stopMarker = Join-Path $TraceDir 'I47-recorder-stop.txt'
$configured = $false
$recording = $false
$seenGame = $false
$reason = 'time limit'
$started = [DateTime]::UtcNow
$stopSucceeded = $false
$cleanupSucceeded = $false
$recordEnd = $started

try {
    # If the external setup call partially succeeds then reports an error,
    # we still own responsibility for undoing the newly created IFEO flag.
    $configured = $true
    & $wpr -HeapTracingConfig victory.exe enable
    if ($LASTEXITCODE -ne 0) { throw "WPR IFEO setup failed (exit $LASTEXITCODE)." }

    # File mode is unbounded. Keep temporary ETL chunks on the same volume
    # whose free space was checked above, never on an arbitrary system drive.
    & $wpr -start Heap -filemode -recordtempto "$TraceDir"
    if ($LASTEXITCODE -ne 0) { throw "WPR Heap recording did not start (exit $LASTEXITCODE)." }
    $recording = $true
    $started = [DateTime]::UtcNow

    if ($Orchestrated) {
        # Publish readiness only after WPR actually starts. The regular user
        # owns the empty TraceDir, so the controller can request cleanup.
        "recording; host=$victory" | Set-Content -LiteralPath $readyMarker -Encoding Ascii
    }

    Write-Host 'I4.5 WPR Heap is RECORDING. Start the game NOW in your separate NON-ADMIN PowerShell.' -ForegroundColor Yellow
    Write-Host "Maximum recording $MaxSeconds s. Recorder does NOT launch the game. Trace: $trace"
    Write-Host 'The game command MUST include -WprTraceGuard (500 MiB game guard); this recorder stops tracing if free RAM is below 6 GiB.'

    for ($sec = 0; $sec -lt $MaxSeconds; $sec++) {
        if ($Orchestrated -and (Test-Path -LiteralPath $stopMarker)) {
            $reason = 'I4.7 non-admin controller requested trace stop'
            break
        }
        Start-Sleep -Seconds 1
        $games = @(Get-Process -Name victory -ErrorAction SilentlyContinue | Where-Object {
            try { [String]::Equals($_.Path, $victory, [StringComparison]::OrdinalIgnoreCase) }
            catch { $false }
        })
        if ($games.Count -gt 0) { $seenGame = $true }
        if ($seenGame -and $games.Count -eq 0) {
            $reason = 'game exited / guarded launcher stopped'
            break
        }
        if (-not $seenGame -and $sec -ge 24) {
            $reason = 'game did not start within 25 seconds'
            break
        }

        $freeGB = [double](Get-CimInstance Win32_OperatingSystem -ErrorAction Stop).FreePhysicalMemory * 1KB / 1GB
        if ($freeGB -lt 6) {
            $reason = 'recorder emergency margin below 6 GiB free RAM'
            Write-Warning 'Emergency RAM margin reached. Stop the game in the NON-ADMIN launcher if it is still running.'
            break
        }
        if ($disk.AvailableFreeSpace -lt 5GB) {
            $reason = 'recorder emergency margin below 5 GiB free disk'
            Write-Warning 'WPR temporary files are approaching the disk safety margin. Stopping the trace.'
            break
        }
    }
} finally {
    $recordEnd = [DateTime]::UtcNow
    # A ready marker must mean that tracing is active, never merely that
    # WPR once started. Retire it before stopping or merging the ETL.
    if ($Orchestrated -and (Test-Path -LiteralPath $readyMarker)) {
        Remove-Item -LiteralPath $readyMarker -ErrorAction SilentlyContinue
    }
    # Disable persistent IFEO *before* the potentially long ETL merge.
    if ($configured) {
        try {
            & $wpr -HeapTracingConfig victory.exe disable
            $cleanupSucceeded = $LASTEXITCODE -eq 0
            if (-not $cleanupSucceeded) { Write-Warning "IFEO cleanup returned $LASTEXITCODE" }
        } catch { Write-Warning "IFEO cleanup error: $($_.Exception.Message)" }
    }
    if ($recording) {
        try {
            & $wpr -stop "$trace" -skipPdbGen -compress
            $stopSucceeded = $LASTEXITCODE -eq 0
            if (-not $stopSucceeded) {
                Write-Warning "WPR stop failed (exit $LASTEXITCODE). Attempting to cancel our recording."
                & $wpr -cancel
            }
        } catch {
            Write-Warning "WPR stop error: $($_.Exception.Message). Use WPR status/cleanup tools to inspect the session."
        }
    }
    @(
        'CP-02I I4.5 WPR heap trace',
        "UTC: $([DateTime]::UtcNow.ToString('o'))",
        "Host: $victory",
        "Host SHA256: $((Get-FileHash -LiteralPath $victory -Algorithm SHA256).Hash)",
        "Game started while recording: $seenGame",
        "Reason stopped: $reason",
        "Recording duration (s): $([math]::Round(($recordEnd - $started).TotalSeconds, 1))",
        "IFEO heap tracing disabled successfully: $cleanupSucceeded",
        "ETL saved successfully: $stopSucceeded",
        "ETL: $trace",
        'Raw ETL may contain module paths and call-stack addresses. Keep it local until the next analysis step.'
    ) | Set-Content -LiteralPath $summary -Encoding UTF8
    Write-Host "I4.5 summary: $summary"
    if (-not $cleanupSucceeded) {
        Write-Warning 'IMPORTANT: IFEO cleanup was not confirmed. Run this script with -Cleanup in an elevated shell.'
    }
}
