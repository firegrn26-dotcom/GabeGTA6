# I6.3: offline only. Reads the private shader on this PC, saves only a
# sanitised instruction/statistics report. Never launches the game or a GPU test.
param(
    [switch]$SelfTest,
    [string]$ShaderFile = '',
    [string]$ReportDir = ''
)
$ErrorActionPreference = 'Stop'
$bundle = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$hostExe = Join-Path $bundle 'target\diag\victory.exe'
$hash = 'a33242afca01d943'
$fileName = "$hash.compute.cdxil"

if (-not (Test-Path -LiteralPath $hostExe -PathType Leaf)) {
    throw "I6.3 host not found: $hostExe. Unpack the entire I63 Windows ZIP."
}

if ($SelfTest) {
    if ($ShaderFile -or $ReportDir) { throw 'I6.3 SelfTest takes no input or output paths.' }
    $tokens = $null
    $errors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$tokens, [ref]$errors)
    if ($errors.Count -ne 0) { throw "I6.3 PowerShell syntax error: $($errors | Out-String)" }
    $null = & $hostExe shader-probe --help
    if ($LASTEXITCODE -ne 0) { throw 'I6.3 shader-probe CLI not available.' }
    Write-Host 'CP-02I I6.3 offline self-test PASS (no game, WPR, admin or GPU test)'
    return
}

if (-not $ShaderFile) {
    $candidates = @(
        (Join-Path $env:USERPROFILE 'Downloads\GabeGTA6-I62-windows\GabeGTA6-I62-windows'),
        (Join-Path $env:USERPROFILE 'Downloads\GabeGTA6-I62-windows')
    )
    foreach ($candidate in $candidates) {
        $privateFile = Join-Path $candidate ("logs\I62-T2-TargetCompute\private-shaders-DO-NOT-UPLOAD\" + $fileName)
        if (Test-Path -LiteralPath $privateFile -PathType Leaf) {
            $ShaderFile = $privateFile
            break
        }
    }
    if (-not $ShaderFile) {
        throw 'I62-T2 private .cdxil not found in the standard location. Pass -ShaderFile with its full local path (do not upload the file).'
    }
}

if (-not (Test-Path -LiteralPath $ShaderFile -PathType Leaf)) {
    throw 'Captured .cdxil does not exist. Pass -ShaderFile pointing to the I62-T2 private shader.'
}
if ([IO.Path]::GetExtension($ShaderFile) -ine '.cdxil') {
    throw 'Only the original private .cdxil can be inspected; the .dxil is the translated host shader.'
}
if (-not $ReportDir) { $ReportDir = Join-Path $bundle 'logs\I63-Offline-Shader' }
New-Item -ItemType Directory -Path $ReportDir -Force | Out-Null
$report = Join-Path $ReportDir 'I63-safe-shader-report.txt'

Write-Host 'I6.3 analyzing the locally captured original compute shader (no game or GPU launch)...'
$lines = & $hostExe shader-probe "$ShaderFile"
if ($LASTEXITCODE -ne 0) { throw 'Offline shader inspection failed; no report was written.' }
@($lines) | Set-Content -LiteralPath $report -Encoding UTF8
$lines | ForEach-Object { Write-Host $_ }
Write-Host "I6.3 report: $report"
Write-Host 'Send only I63-safe-shader-report.txt. Do not upload .cdxil, .dxil, the private folder or game files.'
