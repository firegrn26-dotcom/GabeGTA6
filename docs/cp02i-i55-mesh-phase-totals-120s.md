# CP-02I I5.5: explicit mesh-stage totals, guarded 120-second test

## Why I5.5 follows I5.4

The user's completed I5.4 90-second Safe run on the GTX 1080 Ti reached the
configured timer; it does **not** need repeating. Its shareable logs recorded
87,352 bounded sampled GPU intervals across 1,170 sampled host lists.
Aggregate indirect-mesh-as-compute intervals contributed about 1,180 ms of
3,154 ms total sampled GPU intervals (37.4%). Those percentages describe
**sampled GPU intervals, not the whole frame or a reliable FPS benchmark**.

The new I5.4 phase timestamps were active, but individual stage groups did not
enter the top-eight printed pipeline totals. The log therefore could not
isolate the time of mesh argument generation, compute emulation, and draw.
I5.5 emits a dedicated `I5.5 all sampled indirect mesh phases` summary with
per-window call counts and total GPU milliseconds for:

- `arguments`: indirect command/argument setup;
- `compute`: mesh-as-compute execution;
- `draw`: the associated draw stage.

These three totals are collected before the bounded pipeline ranking and are
independent of whether any stage reaches the top eight. A top-three pipeline
ranking for each stage is also emitted when present. **No GPU work is removed
or accelerated in I5.5.** Timing still adds GPU overhead and can include
barriers; some potential indirect mesh slices may execute no effective work.

## Memory and duration decision

At the end of the completed 90-second I5.4 test the process private memory
was approximately 18.23 GiB and system free physical memory approximately
6.99 GiB; the lowest recorded free-memory sample was 6.94 GiB. The 90-second
test ended at its time limit, not at a recorded out-of-memory guard trip or
GPU device loss. These observations justify **one cautiously longer**
diagnostic run, but do not guarantee the next run will be safe.

The `i47-one-command-1080ti.ps1` launcher now allows `-MaxSeconds 120` only
with the existing Safe `-DredFaults -GpuHotspots -GpuMeshPhases` profile.
The longer profile stops the game when free physical RAM drops below
**4 GiB**, polled **once per second**; 90-second and shorter profiles retain
their previous 500-MiB / 1-second limit. OS paging or freezing can still
occur between samples. Close other applications, save work first, and use an
ordinary (non-admin) PowerShell 5.1 console.

## Exactly one next run (after the I5.5 Windows CI ZIP is ready)

Unpack `GabeGTA6-I55-windows.zip`. If the Windows ZIP extraction produced a
double-nested folder, the following command discovers the script in either
layout and verifies both files before launching:

```powershell
$ErrorActionPreference = 'Stop'
$base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I55-windows'
$root = Join-Path $base 'GabeGTA6-I55-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
$launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) {
    $root = $base
    $launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
}
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) { throw "Не найден скрипт: $launcher" }
if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Не найден файл игры: $game" }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'SelfTest не прошёл. Запуск отменён.' }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" `
    -DredFaults `
    -GpuHotspots `
    -GpuMeshPhases `
    -MaxSeconds 120 `
    -LogDir "$root\logs\I55-MeshStages-120s"
```

After the timer or RAM guard stops the test, share only:

`$root\logs\I55-MeshStages-120s\I47-shareable-logs.zip`

Do not upload raw ETL traces, game files, game assets, or caches. Observe
the title and the transition into the prologue; title Present/s is only a
heartbeat and must not be described as rendered frames per second.
