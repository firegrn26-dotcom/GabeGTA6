# CP-02I I6.8: one-command fully orchestrated PIX GPU frame diagnostic.
# Launches no external UI and requires no administrator elevation. PIX's
# installed capturer is loaded into victory.exe and requests one GPU frame.
# The existing i47/first-boot/play stack owns RAM and time safety controls.
param(
    [string]$GameExe = '',
    [ValidateRange(10, 90)][int]$CaptureAfterSeconds = 60,
    [string]$PixDllPath = '',
    [switch]$SelfTest
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$controller = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$firstBoot = Join-Path $PSScriptRoot 'first-boot-1080ti.ps1'

if ($SelfTest) {
    if ($GameExe -or $PixDllPath -or $CaptureAfterSeconds -ne 60) {
        throw 'I6.8 SelfTest must not request any real game, PIX DLL or nondefault capture interval.'
    }
    foreach ($script in @($PSCommandPath, $controller, $firstBoot)) {
        if (-not (Test-Path -LiteralPath $script -PathType Leaf)) {
            throw "I6.8 missing script: $script"
        }
        $tokens = $null
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($script, [ref]$tokens, [ref]$errors)
        if ($errors.Count -gt 0) {
            throw "I6.8 invalid PowerShell syntax in ${script}: $($errors | Out-String)"
        }
    }
    & $controller -SelfTest
    & $firstBoot -SelfTest
    Write-Host 'I6.8 one-command automatic PIX self-test PASS (no game, DLL load or UAC)' -ForegroundColor Green
    return
}

if (-not $GameExe -or -not (Test-Path -LiteralPath $GameExe -PathType Leaf)) {
    throw 'I6.8 requires -GameExe pointing to the existing local game_scarlett_master.exe.'
}
$GameExe = (Resolve-Path -LiteralPath $GameExe).Path
$runDir = Join-Path $root ('logs\I68-AutoPix-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
if (Test-Path -LiteralPath $runDir) {
    throw "I6.8 refuses to mix diagnostic logs with an existing run: $runDir"
}

Write-Host 'I6.8: starting one bounded 120-second Safe PIX GPU-frame run.' -ForegroundColor Cyan
Write-Host 'The game remains NON-ADMIN; watchdog stays at 500 MiB free physical RAM / 1 second.'
Write-Host "PIX will be asked to capture one upcoming GPU frame after $CaptureAfterSeconds seconds."
Write-Host 'When the game selection screen appears, press Enter once as usual. No PIX GUI or F9/F10 needed.'
Write-Host "All run output: $runDir"

$launch = @{
    GameExe = $GameExe
    DredFaults = $true
    MeshBatchArgs = $true
    MeshOutputMB = 512
    PixCapture = $true
    PixAutoAfterSeconds = $CaptureAfterSeconds
    MaxSeconds = 120
    LogDir = $runDir
}
if ($PixDllPath) { $launch.PixDllPath = $PixDllPath }
& $controller @launch

$capturePath = Join-Path $runDir 'private-pix-DO-NOT-UPLOAD\gpu-frame.wpix'
$shareable = Join-Path $runDir 'I47-shareable-logs.zip'
Write-Host "Shareable logs: $shareable" -ForegroundColor Green
if (Test-Path -LiteralPath $capturePath -PathType Leaf) {
    $captureInfo = Get-Item -LiteralPath $capturePath
    if ($captureInfo.Length -gt 0) {
        Write-Host "PRIVATE PIX capture: $capturePath ($($captureInfo.Length) bytes)" -ForegroundColor Green
        Write-Warning 'Keep the .wpix file on this PC. It can include copyrighted shaders/textures/game memory.'
    } else {
        Write-Warning "I6.8 PIX created an empty .wpix file. Preserve game logs for diagnosis: $runDir"
    }
} else {
    Write-Warning "I6.8 did not save a .wpix frame. Preserve the stderr game log and shareable ZIP for diagnosis: $runDir"
}
