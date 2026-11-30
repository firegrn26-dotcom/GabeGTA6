# CP-02I I6.9: elevated GPUView ETW recorder ONLY. The title must never run
# in this process. The normal-user controller owns the 500-MiB/1-s watchdog.
# GPUView's Log.cmd is staged in a per-run private folder to avoid overwriting
# any ETL files in the user's Windows Performance Toolkit installation.
param(
    [switch]$SelfTest,
    [string]$TraceDir = '',
    [ValidateRange(0, 100)][int]$DelaySeconds = 50,
    [ValidateRange(10, 50)][int]$CaptureSeconds = 35
)
$ErrorActionPreference = 'Stop'

if ($SelfTest) {
    if ($TraceDir -or $DelaySeconds -ne 50 -or $CaptureSeconds -ne 35) {
        throw 'I6.9 recorder SelfTest does not accept live trace parameters.'
    }
    $tokens = $null
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$tokens, [ref]$errors)
    if ($errors.Count -ne 0) { throw "I6.9 recorder syntax: $($errors | Out-String)" }
    Write-Host 'I6.9 GPUView recorder self-test PASS (no UAC, ETW, game or filesystem writes)'
    return
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'I6.9 GPUView recorder needs Administrator. The GAME must remain NON-ADMIN.'
}
if (-not $TraceDir -or -not (Test-Path -LiteralPath $TraceDir -PathType Container)) {
    throw 'I6.9 recorder requires the existing per-run trace directory.'
}
$TraceDir = (Resolve-Path -LiteralPath $TraceDir).Path
$readyMarker = Join-Path $TraceDir 'I69-recorder-ready.txt'
$errorMarker = Join-Path $TraceDir 'I69-recorder-error.txt'
$startMarker = Join-Path $TraceDir 'I69-game-start.txt'
$stopMarker = Join-Path $TraceDir 'I69-game-finished.txt'
$summaryPath = Join-Path $TraceDir 'I69-trace-summary.txt'
$cmdLogPath = Join-Path $TraceDir 'I69-logcmd-output.txt'
$staged = Join-Path $TraceDir 'private-gpuview-tools'
$recording = $false

# GPUView's NORMAL Log.cmd owns these four named ETW sessions. Do not stop a
# pre-existing session: it may belong to WPR, PIX, or an unrelated recorder.
$gpuViewSessions = @('NT Kernel Logger', 'CaptureState', 'SchedulingLog', 'NoCaptureState')
function Get-ActiveGpuViewSessions {
    $active = @()
    foreach ($session in $gpuViewSessions) {
        # CMD handles stderr locally; localized "logger not found" diagnostics
        # must not turn into terminating native errors in PowerShell 5.1.
        & cmd.exe /d /c ('logman.exe query "{0}" -ets >nul 2>&1' -f $session) | Out-Null
        if ($LASTEXITCODE -eq 0) { $active += $session }
    }
    return $active
}
function Assert-NoExistingGpuViewSessions {
    $active = @(Get-ActiveGpuViewSessions)
    if ($active.Count -gt 0) {
        throw ('GPUView ETW sessions already active: ' + ($active -join ', ') +
            '. No trace/game started. Inspect existing loggers; never automatically stop another tool''s ETW session.')
    }
}

try {
    # Run this before signalling ready; a stale NT Kernel Logger would
    # otherwise waste a full game launch and risk overwriting another trace.
    Assert-NoExistingGpuViewSessions
    $sources = @(
        "${env:ProgramFiles(x86)}\Windows Kits\10\Windows Performance Toolkit\gpuview",
        "$env:ProgramFiles\Windows Kits\10\Windows Performance Toolkit\gpuview"
    )
    $source = $null
    foreach ($candidate in $sources) {
        if (Test-Path -LiteralPath (Join-Path $candidate 'Log.cmd') -PathType Leaf) {
            $source = $candidate
            break
        }
    }
    if (-not $source) { throw 'Installed GPUView Log.cmd not found. Install Windows Performance Toolkit.' }
    if (-not (Get-Command xperf.exe -ErrorAction SilentlyContinue) -and
        -not (Test-Path -LiteralPath (Join-Path (Split-Path $source -Parent) 'xperf.exe') -PathType Leaf)) {
        throw 'xperf.exe not found in PATH or Windows Performance Toolkit.'
    }
    # Log.cmd invokes Xperf by name; ADK does not always add WPT to PATH.
    $env:PATH = (Split-Path -Path $source -Parent) + ';' + $env:PATH

    $volume = [IO.Path]::GetPathRoot($TraceDir)
    $driveName = $volume.Substring(0, 1)
    $drive = Get-PSDrive -Name $driveName -ErrorAction Stop
    if ($drive.Free -lt (8GB)) {
        throw "GPUView requires at least 8 GiB free DISK space before capture on $volume."
    }

    # Microsoft's GPUView Log.cmd parses an ENGLISH 'Total Physical Memory'
    # line from systeminfo.exe. On Russian Windows that findstr returns no
    # value and CMD fails with '4000 was unexpected at this time'. Log.cmd
    # explicitly supports this variable as a nonempty override. Supply TOTAL
    # installed physical RAM, not current free RAM and not the game's watchdog.
    $physicalMemory = (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop).TotalPhysicalMemory
    $totalMemoryMiB = [int][math]::Floor([double]$physicalMemory / 1MB)
    if ($totalMemoryMiB -lt 2048 -or $totalMemoryMiB -gt 1048576) {
        throw "GPUView could not determine a valid installed RAM capacity: $totalMemoryMiB MiB."
    }
    $env:TRACE_LOGGING_MEMORY = [string]$totalMemoryMiB

    if (Test-Path -LiteralPath $staged) { throw "Refusing to reuse GPUView staging folder: $staged" }
    New-Item -ItemType Directory -Path $staged -ErrorAction Stop | Out-Null
    # Preserve every helper and plugin expected by the installed Log.cmd.
    Get-ChildItem -LiteralPath $source -Force -ErrorAction Stop |
        Copy-Item -Destination $staged -Recurse -Force -ErrorAction Stop
    # Some ADK Log.cmd versions refer to ..\xperf.exe rather than using PATH.
    # Keep that relative lookup inside our own trace folder too.
    $wptXperf = Join-Path (Split-Path -Path $source -Parent) 'xperf.exe'
    if (Test-Path -LiteralPath $wptXperf -PathType Leaf) {
        Copy-Item -LiteralPath $wptXperf -Destination (Join-Path $TraceDir 'xperf.exe') -ErrorAction Stop
    }
    $logCmd = Join-Path $staged 'Log.cmd'
    if (-not (Test-Path -LiteralPath $logCmd -PathType Leaf)) {
        throw 'GPUView Log.cmd did not copy into the private staging directory.'
    }

    @(
        'I6.9 elevated GPUView recorder READY',
        "GPUView source: $source",
        "Private ETL directory: $staged",
        "Delay after game-start marker: $DelaySeconds s",
        "Max trace length: $CaptureSeconds s",
        "Installed physical RAM given to localized Log.cmd: $totalMemoryMiB MiB",
        'This process never launches or modifies the game.'
    ) | Set-Content -LiteralPath $readyMarker -Encoding UTF8

    $seenStart = $false
    for ($i = 0; $i -lt 240; $i++) {
        if (Test-Path -LiteralPath $stopMarker) { break }
        if (Test-Path -LiteralPath $startMarker) { $seenStart = $true; break }
        Start-Sleep -Milliseconds 500
    }
    if (-not $seenStart) {
        'Game did not start; no GPUView trace recorded.' | Set-Content -LiteralPath $summaryPath
        return
    }

    for ($i = 0; $i -lt $DelaySeconds; $i++) {
        if (Test-Path -LiteralPath $stopMarker) { break }
        Start-Sleep -Seconds 1
    }
    if (Test-Path -LiteralPath $stopMarker) {
        'Game finished before scheduled capture; no GPUView trace recorded.' |
            Set-Content -LiteralPath $summaryPath
        return
    }

    Push-Location -LiteralPath $staged
    try {
        # Log.cmd's toggle is TLOG in the *same CMD environment*. Separate
        # cmd.exe invocations never inherit its previous "set TLOG=NORMAL".
        # Set it empty explicitly to start; use NORMAL explicitly to stop.
        Assert-NoExistingGpuViewSessions
        'Starting GPUView Log.cmd (normal detail) ...' | Add-Content -LiteralPath $cmdLogPath
        # Merge xperf stderr inside CMD. PowerShell 5.1 with
        # ErrorActionPreference=Stop can otherwise throw NativeCommandError
        # before we inspect and clean up a partially started trace.
        & cmd.exe /d /c 'set "TLOG=" & call Log.cmd 2>&1' |
            Out-File -LiteralPath $cmdLogPath -Append -Encoding UTF8
        $startCode = $LASTEXITCODE
        $activeAfterStart = @(Get-ActiveGpuViewSessions)
        # A failed Log.cmd can exit zero even if individual xperf commands
        # failed. Stop partial sessions started after our clean preflight.
        $recording = ($activeAfterStart.Count -gt 0)
        if ($startCode -ne 0) { throw "GPUView Log.cmd start failed: $startCode" }
        if ($activeAfterStart.Count -ne $gpuViewSessions.Count) {
            throw ('GPUView started only ' + $activeAfterStart.Count + '/' + $gpuViewSessions.Count +
                ' ETW sessions: ' + ($activeAfterStart -join ', ') + '. Check I69-logcmd-output.txt.')
        }
        for ($i = 0; $i -lt ($CaptureSeconds * 2); $i++) {
            if (Test-Path -LiteralPath $stopMarker) { break }
            Start-Sleep -Milliseconds 500
        }
    } finally {
        try {
            if ($recording) {
                'Stopping GPUView Log.cmd and merging ETL ...' |
                    Add-Content -LiteralPath $cmdLogPath
                & cmd.exe /d /c 'set "TLOG=NORMAL" & call Log.cmd 2>&1' |
                    Out-File -LiteralPath $cmdLogPath -Append -Encoding UTF8
                $stopCode = $LASTEXITCODE
                $remaining = @(Get-ActiveGpuViewSessions)
                if ($remaining.Count -gt 0) {
                    throw ('GPUView stop left active ETW sessions: ' + ($remaining -join ', ') +
                        '. Do not start another recording; inspect sessions manually.')
                }
                $recording = $false
                if ($stopCode -ne 0) { throw "GPUView Log.cmd stop/merge failed: $stopCode" }
            }
        } finally {
            Pop-Location
        }
    }

    $merged = Join-Path $staged 'Merged.etl'
    if (-not (Test-Path -LiteralPath $merged -PathType Leaf)) {
        throw "Log.cmd exited, but Merged.etl not found in $staged. Inspect $cmdLogPath."
    }
    $size = (Get-Item -LiteralPath $merged).Length
    if ($size -le 0) { throw 'GPUView created an empty Merged.etl.' }
    @(
        'I6.9 GPUView ETW recording COMPLETE',
        "Trace: $merged",
        "Bytes: $size",
        "Capture duration requested: $CaptureSeconds s",
        'ETL is PRIVATE. Do not upload it or the staged folder.',
        'Capture is diagnostic, not a comparable FPS benchmark.'
    ) | Set-Content -LiteralPath $summaryPath -Encoding UTF8
} catch {
    $_.Exception.Message | Set-Content -LiteralPath $errorMarker -Encoding UTF8
    Write-Error $_
    exit 1
} finally {
    if ($recording) {
        # Only reached after a clean preflight and a start attempt that left
        # our session(s) active. Use the STOP branch, never start again.
        try {
            Push-Location -LiteralPath $staged
            & cmd.exe /d /c 'set "TLOG=NORMAL" & call Log.cmd 2>&1' |
                Out-File -LiteralPath $cmdLogPath -Append -Encoding UTF8
            Pop-Location
            $remaining = @(Get-ActiveGpuViewSessions)
            if ($remaining.Count -gt 0) {
                Write-Warning "GPUView sessions still active: $($remaining -join ', '). Do NOT start a second trace."
            }
        } catch { Write-Warning "Emergency GPUView stop failed: $($_.Exception.Message)" }
    }
}
