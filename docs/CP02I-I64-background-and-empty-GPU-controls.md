# CP-02I I6.4 — D3D12 background A/B and empty GPU timestamp controls

## What changed

- `-D3D12BackgroundOff` explicitly passes `VICTORY_D3D12_BACKGROUND=0`
  through the lower-level launcher's `-More` settings. Merely assigning
  `$env:VICTORY_D3D12_BACKGROUND = '0'` in the parent PowerShell **did not
  work** in I6.3: `play-1060.ps1` removed inherited `VICTORY_*` settings.
- The host logs `I6.4 D3D12 background processing experiment` with
  `requested=true applied=true/false` and an error when applicable. An OFF
  run with `applied=false` is **not** a valid background OFF experiment.
- `-GpuEmptyControls` adds two adjacent GPU timestamp intervals to **sampled
  target Dispatch calls only**: one before and one after the real Dispatch.
  No GPU draw, dispatch, barrier or resource operation runs between the
  timestamp markers of either empty control. The target Dispatch is still
  measured by its own exact bracket, followed by the ordinary after-target
  interval. The list's 1024-slot timestamp limit reserves all four notes
  together or skips instrumentation of that target call.
- Each 1-second GPU report includes `I6.4 empty GPU timestamp intervals`
  with control interval counts, total/maximum GPU milliseconds, and count of
  intervals at least 2 ms. The same over-2-ms count is included in the I6.2
  exact target Dispatch summary.
- The empty controls test the timestamp/driver scheduling baseline, **not**
  the speed of an alternate shader. If empty controls stay near zero while
  the Dispatch has 2.8 ms peaks, that alone does not prove all 2.8 ms are
  shader arithmetic: resource stalls and GPU preemption can still matter.
- No new frame fingerprints, manual scene markers, memory pressure policy,
  or GPU workload optimization. The physical RAM watchdog remains
  **500 MiB every 1 second**.

## Windows PowerShell 5.1 setup

Unpack `GabeGTA6-I64-windows.zip` under Downloads. From an ordinary,
**non-administrator** PowerShell:

```powershell
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:USERPROFILE 'Downloads\GabeGTA6-I64-windows'
$root = Join-Path $base 'GabeGTA6-I64-windows'
$launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
if (-not (Test-Path -LiteralPath $launcher)) {
    $root = $base
    $launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
}
$game = Join-Path $env:USERPROFILE 'Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
if (-not (Test-Path -LiteralPath $launcher)) { throw "Launcher missing: $launcher" }
if (-not (Test-Path -LiteralPath $game)) { throw "Game missing: $game" }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'SelfTest failed' }
```

## Tests (the same 120-second prologue each time)

Run these one at a time and press Enter at the game-selection screen as
consistently as possible. No manual annotation or marker keys are required.
All have identical diagnostic overhead. Run A, B, then A again if practical
to separate a background effect from scene/startup variability.

**A — background processing normal:**

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
    -GpuHotspots -GpuSampleEvery 16 -TargetComputeHash a33242afca01d943 `
    -GpuEmptyControls -MaxSeconds 120 -LogDir "$root\logs\I64-A-BackgroundNormal"
```

**B — background processing OFF:**

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
    -GpuHotspots -GpuSampleEvery 16 -TargetComputeHash a33242afca01d943 `
    -GpuEmptyControls -D3D12BackgroundOff -MaxSeconds 120 `
    -LogDir "$root\logs\I64-B-BackgroundOff"
```

**A2 — background processing normal again:** repeat A with a new log path
`"$root\logs\I64-A2-BackgroundNormal"`.

The B stderr log must contain `I6.4 D3D12 background processing experiment`
with `requested=true applied=true`. If it says `applied=false`, retain
the logs but do not treat that run as background OFF.

Keep the `I47-shareable-logs.zip` archives from each test; the actual game
files and raw ETL traces are not required for this comparison.

## What to compare

1. `I6.2 target compute GPU intervals`: Dispatch calls, average, maximum,
   and `exact_dispatch_over_2ms`.
2. `I6.4 empty GPU timestamp intervals`: before/after control duration,
   maximum, and `before_over_2ms`/`after_over_2ms`.
3. `I5 title-present FPS heartbeat`: approximate heavy-prologue FPS and
   presented frame counts, with scene timing noted as an uncertainty.
4. `I5.2/I5.3 sampled GPU command/pipeline totals`: determine whether the
   ~2.8 ms events remain common in multiple unrelated GPU commands.

These are instrumented runs, not comparable uninstrumented FPS benchmarks.
