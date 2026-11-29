# CP-02I I6.9: one NON-ADMIN command, bounded 120-s game diagnostic with
# a separate elevated 35-s GPUView queue trace. No PIX replay / GPU queries.
# Windows PowerShell 5.1 compatible. Saves all output in a fresh logs folder.
param(
    [switch]$SelfTest,
    [string]$GameExe = '',
    [ValidateRange(0, 100)][int]$TraceAfterSeconds = 50,
    [ValidateRange(10, 50)][int]$TraceSeconds = 35
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$controller = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$recorderScript = Join-Path $PSScriptRoot 'i69-gpuview-recorder-1080ti.ps1'
$hostExe = Join-Path $root 'target\diag\victory.exe'

if ($SelfTest) {
    if ($GameExe -or $TraceAfterSeconds -ne 50 -or $TraceSeconds -ne 35) {
        throw 'I6.9 SelfTest must not request a game or real trace.'
    }
    foreach ($script in @($PSCommandPath, $controller, $recorderScript)) {
        if (-not (Test-Path -LiteralPath $script -PathType Leaf)) {
            throw "I6.9 missing script: $script"
        }
        $tokens = $null
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($script, [ref]$tokens, [ref]$errors)
        if ($errors.Count -ne 0) { throw "I6.9 invalid syntax in ${script}: $($errors | Out-String)" }
    }
    & $recorderScript -SelfTest
    & $controller -SelfTest
    Write-Host 'I6.9 one-command GPUView self-test PASS (no game, ETW, UAC or changed settings)'
    return
}

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run I6.9 from an ordinary, NON-ADMIN PowerShell. Only GPUView recording is elevated.'
}
foreach ($path in @($GameExe, $hostExe, $controller, $recorderScript)) {
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "I6.9 missing required file: $path"
    }
}
$GameExe = (Resolve-Path -LiteralPath $GameExe).Path
$runDir = Join-Path $root ('logs\I69-GPUView-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
if (Test-Path -LiteralPath $runDir) { throw "Refusing to reuse logs folder: $runDir" }
$traceDir = Join-Path $runDir 'private-gpuview-DO-NOT-UPLOAD'
New-Item -ItemType Directory -Path $traceDir -Force -ErrorAction Stop | Out-Null
$traceDir = (Resolve-Path -LiteralPath $traceDir).Path
$readyMarker = Join-Path $traceDir 'I69-recorder-ready.txt'
$errorMarker = Join-Path $traceDir 'I69-recorder-error.txt'
$startMarker = Join-Path $traceDir 'I69-game-start.txt'
$stopMarker = Join-Path $traceDir 'I69-game-finished.txt'
$summaryPath = Join-Path $traceDir 'I69-trace-summary.txt'

if ($recorderScript.Contains('"') -or $traceDir.Contains('"')) {
    throw 'Paths containing double quotes cannot be forwarded safely to UAC.'
}
$recorderArgs = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -TraceDir "{1}" -DelaySeconds {2} -CaptureSeconds {3}' -f `
    $recorderScript, $traceDir, $TraceAfterSeconds, $TraceSeconds
$recorder = $null
$gameStarted = $false
$gameError = $null

Write-Host ''
Write-Host 'I6.9: GPUView REAL-QUEUE DIAGNOSTIC' -ForegroundColor Cyan
Write-Host "Logs: $runDir"
Write-Host 'Game: 120 seconds, NON-ADMIN, Safe / DRED faults-only / MeshBatchArgs / 512 MiB.'
Write-Host 'Free physical RAM watchdog UNCHANGED: 500 MiB, checked every 1 second.'
Write-Host "GPUView ETW: starts ~${TraceAfterSeconds}s after game launch; records up to ${TraceSeconds}s."
Write-Host 'No PIX DLL. No manual F9/F10: press Enter at the selection screen.'
Write-Host 'GPUView will require ONE Windows UAC confirmation. Never elevate the game.'
Write-Host 'This trace perturbs performance and must not be compared as a normal FPS run.'
Write-Host ''

try {
    $recorder = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') `
        -ArgumentList $recorderArgs -Verb RunAs -PassThru -ErrorAction Stop
    $ready = $false
    for ($i = 0; $i -lt 120; $i++) {
        if (Test-Path -LiteralPath $errorMarker -PathType Leaf) {
            throw "GPUView recorder preflight failed: $(Get-Content -LiteralPath $errorMarker -Raw)"
        }
        $recorder.Refresh()
        if ($recorder.HasExited) { throw 'GPUView recorder ended before readiness. Game NOT launched.' }
        if (Test-Path -LiteralPath $readyMarker -PathType Leaf) { $ready = $true; break }
        Start-Sleep -Milliseconds 500
    }
    if (-not $ready) { throw 'GPUView recorder did not become ready in 60 seconds; game NOT launched.' }
    'Starting non-admin game test.' | Set-Content -LiteralPath $startMarker -Encoding Ascii
    $gameStarted = $true
    & $controller -GameExe $GameExe -DredFaults -MeshBatchArgs `
        -MeshOutputMB 512 -MaxSeconds 120 -LogDir $runDir
} catch {
    $gameError = $_.Exception.Message
    Write-Warning "I6.9 run interrupted: $gameError"
} finally {
    'Game controller exited or was interrupted.' |
        Set-Content -LiteralPath $stopMarker -Encoding Ascii
    if ($null -ne $recorder) {
        try {
            $recorder.Refresh()
            if (-not $recorder.HasExited) {
                Write-Host 'Waiting for elevated GPUView to stop and merge its ETL ...'
                if (-not $recorder.WaitForExit(120000)) {
                    Write-Warning 'GPUView recorder still active after 120 s. Inspect its window before running another trace.'
                }
            }
        } catch { Write-Warning "Cannot verify GPUView recorder exit: $($_.Exception.Message)" }
    }
}

Write-Host ''
if (Test-Path -LiteralPath $summaryPath -PathType Leaf) {
    Get-Content -LiteralPath $summaryPath | ForEach-Object { Write-Host $_ }
}
if (Test-Path -LiteralPath $errorMarker -PathType Leaf) {
    Write-Warning "GPUView recording error: $(Get-Content -LiteralPath $errorMarker -Raw)"
}
$shareable = Join-Path $runDir 'I47-shareable-logs.zip'
if (Test-Path -LiteralPath $shareable -PathType Leaf) {
    Write-Host "Small GAME logs: $shareable" -ForegroundColor Green
}
Write-Host "Private GPUView folder: $traceDir" -ForegroundColor Yellow
Write-Host 'Never share raw ETL, GPUView staging files or game resources.'
if ($gameError) { throw $gameError }
if (-not (Test-Path -LiteralPath $summaryPath -PathType Leaf)) {
    throw "GPUView did not produce a summary. Inspect $traceDir before retrying."
}
