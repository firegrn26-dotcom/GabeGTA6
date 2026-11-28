# CP-02I I4.8: read an EXISTING WPR heap ETL with Microsoft's Xperf.
# No game launch, UAC prompt, IFEO, WPR recording or registry writes.
# The reports are summaries only; the original ETL is never modified.
param(
    [switch]$SelfTest,
    [string]$TracePath = '',
    [string]$ReportDir = '',
    [ValidateRange(1, 100)][int]$Top = 30,
    # Compatibility with the first I4.8 build. Heap reports now ALWAYS
    # require -symbols on the owner's Xperf; this switch is a no-op.
    [switch]$Symbols
)
$ErrorActionPreference = 'Stop'

function Find-I48Xperf {
    $found = Get-Command xperf.exe -ErrorAction SilentlyContinue
    if ($found -and $found.Source -and (Test-Path -LiteralPath $found.Source -PathType Leaf)) {
        return $found.Source
    }
    $programRoots = @(
        [Environment]::GetEnvironmentVariable('ProgramFiles(x86)'),
        [Environment]::GetEnvironmentVariable('ProgramFiles')
    ) | Where-Object { $_ }
    foreach ($programRoot in $programRoots) {
        $candidate = Join-Path $programRoot 'Windows Kits\10\Windows Performance Toolkit\xperf.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return $null
}

function Get-I48HeapGroupingSwitch {
    param([ValidateSet('Images', 'Stacks')][string]$View)
    # The installed Windows Performance Toolkit accepts -images (plural).
    # Microsoft's older web reference documents -image (singular), which
    # fails with `heap: argument -image unexpected` on the owner's Xperf.
    if ($View -eq 'Images') { return '-images' }
    return '-stacks'
}

function Get-I48HeapCommandArguments {
    param(
        [string]$Trace,
        [string]$Output,
        [ValidateSet('Images', 'Stacks')][string]$View,
        [int]$Count
    )
    # The real 2026 Windows Performance Toolkit insists on -symbols for
    # both -images and -stacks. Without it, it decodes ETL but then fails.
    return @(
        '-i', $Trace, '-o', $Output, '-symbols',
        '-a', 'heap', (Get-I48HeapGroupingSwitch -View $View),
        '-top', [string]$Count
    )
}

if ($SelfTest) {
    if ($TracePath -or $ReportDir -or $Symbols -or $Top -ne 30) {
        throw 'I4.8 SelfTest cannot be combined with report arguments.'
    }
    $tokens = $null
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$tokens, [ref]$errors)
    if ($errors.Count -ne 0) { throw "I4.8 parser errors: $($errors | Out-String)" }
    if ((Find-I48Xperf) -and -not (Test-Path -LiteralPath (Find-I48Xperf) -PathType Leaf)) {
        throw 'I4.8 Xperf resolver returned a missing file.'
    }
    $imageArgs = @(Get-I48HeapCommandArguments -Trace 'sample.etl' -Output 'images.txt' -View Images -Count 30)
    $stackArgs = @(Get-I48HeapCommandArguments -Trace 'sample.etl' -Output 'stacks.txt' -View Stacks -Count 30)
    if ($imageArgs -notcontains '-images' -or $imageArgs -notcontains '-symbols' -or
        $stackArgs -notcontains '-stacks' -or $stackArgs -notcontains '-symbols' -or
        $imageArgs -contains '-image') {
        throw 'I4.8 Xperf -images/-stacks/-symbols argument regression.'
    }
    Write-Host 'CP-02I I4.8 PS5.1 self-test PASS (no ETL parsed, game, UAC, WPR or IFEO changes)'
    return
}

if (-not $TracePath) { throw 'Provide -TracePath to an existing I4.5/I4.7 ETL; no automatic search of game files.' }
if (-not (Test-Path -LiteralPath $TracePath -PathType Leaf)) { throw "ETL not found: $TracePath" }
$trace = (Resolve-Path -LiteralPath $TracePath).Path
if ([IO.Path]::GetExtension($trace) -ine '.etl') { throw 'The input must be a .etl file.' }
$traceSize = (Get-Item -LiteralPath $trace).Length
if ($traceSize -lt 1024) { throw 'ETL is unexpectedly small; do not process a marker or incomplete trace.' }

$xperf = Find-I48Xperf
if (-not $xperf) {
    throw ('Xperf.exe was not found. Install Microsoft Windows Performance Toolkit (Windows ADK); ' +
        'WPR.exe built into Windows does not necessarily include Xperf. ' +
        'See https://learn.microsoft.com/en-us/windows-hardware/test/wpt/')
}

$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
if (-not $ReportDir) {
    $ReportDir = Join-Path $bundle ('logs\I48-heap-report-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
}
$fullReportDir = [IO.Path]::GetFullPath($ReportDir)
if (Test-Path -LiteralPath $fullReportDir) {
    throw "Refusing to overwrite an existing report directory: $fullReportDir"
}
$reportVolume = [IO.Path]::GetPathRoot($fullReportDir)
$reportDisk = New-Object IO.DriveInfo -ArgumentList $reportVolume
if ($reportDisk.AvailableFreeSpace -lt 5GB) {
    throw 'Less than 5 GiB free on the report drive. Free disk space first; the original ETL was not touched.'
}

$null = New-Item -ItemType Directory -Path $fullReportDir -Force
$imageReport = Join-Path $fullReportDir 'I48-heap-top-images.txt'
$stackReport = Join-Path $fullReportDir 'I48-heap-top-stacks.txt'
$manifest = Join-Path $fullReportDir 'I48-summary.txt'
$archive = Join-Path $fullReportDir 'I48-shareable-heap-report.zip'

Write-Host "Reading existing ETL: $trace"
Write-Host "ETL size: $([math]::Round($traceSize / 1GB, 2)) GiB"
Write-Host "Xperf: $xperf"
Write-Host "Report directory: $fullReportDir"
Write-Host 'No game will be launched and WPR will not be started.'
Write-Host 'Symbol decoding is required by Xperf and enabled; configured symbol sources may be contacted.'

try {
    # First group by image/module; then retain the 30 (configurable) largest
    # outstanding allocation stacks. These actions are documented by Microsoft:
    # https://learn.microsoft.com/en-us/previous-versions/windows/desktop/xperf/sample-heap-actions
    $argsImage = @(Get-I48HeapCommandArguments -Trace $trace -Output $imageReport -View Images -Count $Top)
    Write-Host 'Xperf phase 1/2: heap outstanding bytes by image...'
    & $xperf @argsImage
    if ($LASTEXITCODE -ne 0) { throw "Xperf heap image report failed (exit $LASTEXITCODE)." }

    $argsStacks = @(Get-I48HeapCommandArguments -Trace $trace -Output $stackReport -View Stacks -Count $Top)
    Write-Host 'Xperf phase 2/2: heap outstanding bytes by allocation stack...'
    & $xperf @argsStacks
    if ($LASTEXITCODE -ne 0) { throw "Xperf heap stack report failed (exit $LASTEXITCODE)." }

    foreach ($report in @($imageReport, $stackReport)) {
        if (-not (Test-Path -LiteralPath $report -PathType Leaf)) {
            throw "Xperf did not create a required report: $report"
        }
        if ((Get-Item -LiteralPath $report).Length -eq 0) {
            throw "Xperf returned an empty report: $report"
        }
    }
    @(
        'CP-02I I4.8 offline heap report',
        "UTC: $([DateTime]::UtcNow.ToString('o'))",
        "ETL SHA256: $((Get-FileHash -LiteralPath $trace -Algorithm SHA256).Hash)",
        "ETL size bytes: $traceSize",
        "Top stacks/images: $Top",
        'Symbol decoding enabled: True (Xperf heap aggregation requires it)',
        "Xperf: $xperf",
        'The original ETL was read only; no WPR recording or game was started.',
        'Module paths, process names, and call-stack addresses may be private; review before sharing.',
        'The report describes HEAP allocations only, not all VirtualAlloc/D3D12 memory.'
    ) | Set-Content -LiteralPath $manifest -Encoding UTF8
    Compress-Archive -LiteralPath @($imageReport, $stackReport, $manifest) -DestinationPath $archive -ErrorAction Stop
    Write-Host "I4.8 finished. Small archive to review/share: $archive" -ForegroundColor Green
    Write-Host 'Keep the original ETL local. No need to run the game again.'
} catch {
    Write-Warning "I4.8 report incomplete: $($_.Exception.Message)"
    Write-Warning "Any partial text reports remain in $fullReportDir; original ETL was never changed."
    throw
}
