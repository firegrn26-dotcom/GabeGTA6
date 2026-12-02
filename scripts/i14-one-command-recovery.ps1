# I14 stable direct rendering recovery. Non-admin, 120s per arm.
param(
    [switch]$SelfTest,
    [string]$GameExe,
    [ValidateSet('AB','Reference','Recovery','DeepValidation')][string]$Profile = 'AB',
    [string]$LogDir = ''
)
$ErrorActionPreference = 'Stop'
function Get-Census([string]$Path) {
    $rows = @{}
    foreach ($line in (Get-Content -LiteralPath $Path)) {
        $s = $line -replace '\x1b\[[0-9;]*m',''
        if ($s -match 'I14 pipeline census event\s+instance=(\d+)\s+key="?([^"\s]+)"?\s+role="?([^"\s]+)"?\s+event="?([^"\s]+)"?\s+total=(\d+)\s+frame=(\d+)\s+shaders=(.*)') {
            $id = $Matches[1] + ':' + $Matches[4]
            $n = [long]$Matches[5]
            if (-not $rows.ContainsKey($id) -or $rows[$id].LowerBound -lt $n) {
                $rows[$id] = [pscustomobject]@{Instance=$Matches[1];Key=$Matches[2];Role=$Matches[3];Event=$Matches[4];LowerBound=$n;Frame=$Matches[6];Shaders=$Matches[7]}
            }
        }
    }
    $rows.Values | Sort-Object Role,Key,Event,Instance
}
function Get-Settings([string]$Arm,[string]$Dir) {
    $recovery = $Arm -ne 'Reference'
    @{
        GABEGTA6_I14_RECOVERY = $(if ($recovery) {'1'} else {'0'})
        GABEGTA6_I14_CENSUS = '1'
        GABEGTA6_I14_PSO_BOOK = '1'
        GABEGTA6_I14_PSO_RETRY = $(if ($recovery) {'1'} else {'0'})
        GABEGTA6_I14_LIGHT_CSV = $(if ($Arm -eq 'DeepValidation') {Join-Path $Dir 'i14-light.csv'} else {'0'})
        GABEGTA6_I13_PSO_INSPECT = '1'
        GABEGTA6_I13_DEBUG = $(if ($Arm -eq 'DeepValidation') {'1'} else {'0'})
        GABEGTA6_I10G_VALIDATION = $(if ($Arm -eq 'DeepValidation') {'1'} else {'0'})
        GABEGTA6_I10G_MODE = 'legacy'
        GABEGTA6_I10G_DIRECT_DYNAMIC = '0'
        GABEGTA6_I12_DYNAMIC_SPLIT = '0'
        GABEGTA6_I89_SKIP_WIND_COMPUTE = $null
        GABEGTA6_I91_DRED_MODE = 'light'
        GABEGTA6_I92_SERIAL_SUSPECT_DRAW = '0'
        GABEGTA6_I97_DESCRIPTOR_FENCE_GATE = '0'
        GABEGTA6_I98_TARGET_DRAW = '0'
    }
}
if ($SelfTest) {
    if ($GameExe) {throw 'SelfTest never starts the game.'}
    $temp = [IO.Path]::GetTempFileName()
    try {
        @(
            'I14 pipeline census event instance=1 key=abc role="gi" event="recorded" total=8 frame=20 shaders=[a]'
            'I14 pipeline census event instance=1 key=abc role="gi" event="recorded" total=4 frame=19 shaders=[a]'
            'I14 pipeline census event instance=1 key=abc role="gi" event="failed_request" total=1 frame=21 shaders=[a]'
        ) | Set-Content -LiteralPath $temp
        $c = @(Get-Census $temp)
        if ($c.Count -ne 2 -or @($c | Where-Object {$_.Event -eq 'recorded' -and $_.LowerBound -eq 8}).Count -ne 1) {throw 'Census parser failed'}
        if ((Get-Settings 'Reference' '.').GABEGTA6_I14_RECOVERY -ne '0' -or (Get-Settings 'Recovery' '.').GABEGTA6_I14_RECOVERY -ne '1') {throw 'Profile settings failed'}
        if ((Get-Settings 'DeepValidation' '.').GABEGTA6_I10G_VALIDATION -ne '1') {throw 'Validation settings failed'}
    } finally {Remove-Item -LiteralPath $temp -Force}
    Write-Host 'I14 launcher self-test PASS'
    return
}
$bundle = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$runner = Join-Path $PSScriptRoot 'i47-one-command-1080ti.ps1'
$hostExe = Join-Path $bundle 'target\diag\victory.exe'
$manifest = Join-Path $bundle 'i14-host-sha256.txt'
foreach ($f in @($GameExe,$runner,$hostExe,$manifest)) {
    if (-not $f -or -not (Test-Path -LiteralPath $f -PathType Leaf)) {throw "Missing file: $f"}
}
$GameExe = (Resolve-Path -LiteralPath $GameExe).Path
$expected = (Get-Content -LiteralPath $manifest -Raw).Trim()
if ($expected -notmatch '^[a-fA-F0-9]{64}$' -or (Get-FileHash -LiteralPath $hostExe -Algorithm SHA256).Hash -ine $expected) {throw 'I14 host SHA256 mismatch.'}
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object -TypeName Security.Principal.WindowsPrincipal -ArgumentList $identity
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {throw 'Use ordinary NON-ADMIN PowerShell.'}
if (Get-Process -Name victory -ErrorAction SilentlyContinue) {throw 'Close existing victory.exe before starting.'}
$stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8)
if (-not $LogDir) {$LogDir = Join-Path $bundle ('logs\I14-' + $stamp)}
if (Test-Path -LiteralPath $LogDir) {throw 'I14 requires a fresh log directory.'}
New-Item -ItemType Directory -Path $LogDir | Out-Null
$LogDir = (Resolve-Path -LiteralPath $LogDir).Path
$arms = if ($Profile -eq 'AB') {@('Reference','Recovery')} else {@($Profile)}
$results = @()
foreach ($arm in $arms) {
    $dir = Join-Path $LogDir $arm
    New-Item -ItemType Directory -Path $dir | Out-Null
    $settings = Get-Settings $arm $dir
    $prior = @{}; $exitCode = -1; $failure = ''
    Write-Host "I14 $arm | direct heap | 120 seconds | 500 MiB RAM guard" -ForegroundColor Cyan
    try {
        foreach ($k in $settings.Keys) {
            $prior[$k] = [Environment]::GetEnvironmentVariable($k,'Process')
            [Environment]::SetEnvironmentVariable($k,$settings[$k],'Process')
        }
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner -GameExe $GameExe -DredFaults -MeshBatchArgs -OfflineComputeFallback -MeshOutputMB 512 -MaxSeconds 120 -LogDir $dir
        $exitCode = $LASTEXITCODE
    } catch {$failure = $_.Exception.Message; Write-Warning $failure}
    finally {foreach ($k in $prior.Keys) {[Environment]::SetEnvironmentVariable($k,$prior[$k],'Process')}}
    $stderr = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Filter '*.stderr.log')
    $mem = @(Get-ChildItem -LiteralPath $dir -Recurse -File -Filter '*.memory.csv')
    $seconds = 0.0; $gpu = $false; $heap = $false; $remap = $false; $marker = $false; $bad = $false; $pressure = $false; $census = @()
    if ($stderr.Count -eq 1) {
        $p = $stderr[0].FullName
        $gpu = Select-String -LiteralPath $p -Pattern 'DEVICE_HUNG|0x887A0006|host GPU failure|device removed' -Quiet
        $heap = Select-String -LiteralPath $p -SimpleMatch 'host view heaps hold' -Quiet
        $remap = Select-String -LiteralPath $p -Pattern 'I8.4 shader-visible descriptor remap initialized|I10G immutable map and versioned title descriptor pool initialized' -Quiet
        $marker = Select-String -LiteralPath $p -SimpleMatch 'I14 direct recovery enabled' -Quiet
        $bad = Select-String -LiteralPath $p -Pattern 'I9.7 fence-protected descriptor gate active|I9.8 selected indirect DRAW skipped' -Quiet
        $pressure = Select-String -LiteralPath $p -Pattern 'no free dynamic descriptor slots|dynamic slots: .* [1-9][0-9]* refused' -Quiet
        $census = @(Get-Census $p)
        if ($census.Count) {$census | Export-Csv -NoTypeInformation -Encoding UTF8 -LiteralPath (Join-Path $dir 'i14-pipeline-census.csv')}
        Select-String -LiteralPath $p -Pattern 'I7.7 .*PSO|I7.7 DXIL validator|I14 target .*metadata|I14 invalid raw|stand-in|format.*refus' | ForEach-Object {$_.Line} | Set-Content -LiteralPath (Join-Path $dir 'i14-render-details.txt') -Encoding UTF8
    }
    if ($mem.Count -eq 1) {
        $last = Import-Csv -LiteralPath $mem[0].FullName | Select-Object -Last 1
        if ($last) {$seconds = [double]$last.seconds}
    }
    $status = 'NOT_VERIFIED'
    if ($gpu) {$status='GPU_OR_HOST_FAILURE'}
    elseif ($failure -or $exitCode -ne 0) {$status='LAUNCHER_FAILURE'}
    elseif ($seconds -lt 119) {$status='ENDED_EARLY'}
    elseif ($remap -or $bad -or ($marker -ne ($arm -ne 'Reference'))) {$status='WRONG_PROFILE'}
    elseif ($pressure) {$status='DYNAMIC_SLOT_PRESSURE'}
    elseif ($heap -and $census.Count -gt 0) {$status='PASS_DURATION'}
    $r = [pscustomobject]@{Profile=$arm;Status=$status;Seconds=$seconds;GPUFailure=$gpu;DirectHeap=$heap;Remap=$remap;RecoveryMarker=$marker;CensusRows=$census.Count;SlotPressure=$pressure;ExitCode=$exitCode;Error=$failure;HostSHA256=$expected}
    $results += $r
    $r | Format-List | Out-String | Set-Content -LiteralPath (Join-Path $dir 'i14-status.txt') -Encoding UTF8
    $r | Format-List | Out-Host
    if ($status -ne 'PASS_DURATION') {break}
    if ($arm -eq 'Reference' -and $Profile -eq 'AB') {Start-Sleep -Seconds 5}
}
$results | Export-Csv -NoTypeInformation -Encoding UTF8 -LiteralPath (Join-Path $LogDir 'i14-summary.csv')
$stage = Join-Path $LogDir '_report'
$files = @(Get-ChildItem -LiteralPath $LogDir -Recurse -File | Where-Object {$_.Extension -in @('.log','.csv','.txt') -and $_.Length -le 50MB -and $_.FullName -notmatch '(?i)DO-NOT-UPLOAD'})
New-Item -ItemType Directory -Path $stage | Out-Null
foreach ($f in $files) {
    $rel = $f.FullName.Substring($LogDir.Length).TrimStart('\')
    $dest = Join-Path $stage $rel
    New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
    Copy-Item -LiteralPath $f.FullName -Destination $dest
}
$zip = Join-Path (Join-Path $env:USERPROFILE 'Downloads') ('GTA_PC_TEST_PLAY_I14_' + $Profile + '_' + $stamp + '.zip')
Compress-Archive -Path (Join-Path $stage '*') -DestinationPath $zip -CompressionLevel Optimal
Write-Host "Report: $zip" -ForegroundColor Green
if ($results.Count -eq @($arms).Count -and @($results | Where-Object {$_.Status -ne 'PASS_DURATION'}).Count -eq 0) {exit 0}
exit 1
