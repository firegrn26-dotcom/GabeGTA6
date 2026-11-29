# CP-02I I6.1 — mesh command census and dense GPU timings

This is a **diagnostic** build based on the I5.9-B / I6.0-A reference:
512 MiB mesh output + `-MeshBatchArgs` **without** `-MeshBatchCountGate`.
I6.0's GPU count-buffer gate regressed the measured prologue; it remains
available for research but is never enabled by the commands below.

## What these runs can tell us

- `-MeshCommands`: opt-in CPU accounting of **actually emitted** fallback
  mesh commands: argument-generator dispatches, compute/draw `ExecuteIndirect`,
  resource transitions around records, argument buffers and mesh output,
  plus failed pipeline setup. The 5-second lines include per-frame workload
  fingerprints based on host pipeline identity, record counts and mesh capacity.
  They use the frame token provided by the emulator, **not** game content.
  No manual F9/F10 scene marking is requested.
- `-GpuHotspots -GpuMeshPhases -GpuSampleEvery 16`: existing sampled GPU
  stage timings on 1/16 host lists.
- `-GpuHotspots -GpuMeshPhases -GpuSampleEvery 4`: four times denser sample
  selection. Timestamp slots remain bounded per list; 1/4 is **not** four
  times the number of mesh-stage timestamps for every command.
- The fingerprints are workload hints. Equal/different fingerprints do **not**
  prove equal/different cinematic frames or exact progress in the title.

These modes can significantly slow the game. **Do not compare their FPS**
directly with a low-overhead A/B run. They do not capture pixels, sound,
game buffers or game assets. The CPU census only covers the two
mesh-as-compute implementations, **not all GPU commands**.

## PowerShell 5.1 (ordinary, non-admin)

Extract the whole I61 ZIP and run the following in the same PowerShell:

```powershell
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:USERPROFILE 'Downloads\GabeGTA6-I61-windows'
$root = Join-Path $base 'GabeGTA6-I61-windows'
$game = Join-Path $env:USERPROFILE 'Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
$launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
if (-not (Test-Path -LiteralPath $launcher)) { $root = $base; $launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1' }
if (-not (Test-Path -LiteralPath $launcher)) { throw "Script not found: $launcher" }
if (-not (Test-Path -LiteralPath $game)) { throw "Game not found: $game" }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'SelfTest failed' }
```

Run **T1** first: emitted commands + automatic frame fingerprints, 120 s.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
    -MeshCommands -MaxSeconds 120 -LogDir "$root\logs\I61-T1-Commands"
```

Run **T2**: GPU phases at the original 1/16 sampling rate, 120 s.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
    -GpuHotspots -GpuMeshPhases -GpuSampleEvery 16 `
    -MaxSeconds 120 -LogDir "$root\logs\I61-T2-Gpu16"
```

Run **T3**: GPU phases at denser 1/4 sampling, 120 s.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
    -GpuHotspots -GpuMeshPhases -GpuSampleEvery 4 `
    -MaxSeconds 120 -LogDir "$root\logs\I61-T3-Gpu4"
```

If the first three are successful, **T4** is an optional *low-overhead*,
longer 240-second baseline to examine subsequent scenes. It is not a
replacement for the previous 120-second comparative runs.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
    -MaxSeconds 240 -LogDir "$root\logs\I61-T4-Baseline240"
```

Do not change in-game resolution/preset or manually place markers. Use Enter
at the selection screen. Let each run end on its own; copy the generated
`I47-shareable-logs.zip` for each run. Do **not** upload raw ETL, game assets
or caches.

Every bounded mode retains the user's chosen **500 MiB free physical RAM
watchdog, polled every 1 second**. It is *not* a guarantee against freezes;
be aware of that risk during long/heavy experiments.

## After receiving logs

1. Calculate the real emitted-command budget per presented frame and
   identify which resource transitions dominate the mesh fallback.
2. Align 5-second windows and the automatic frame fingerprints cautiously;
   compare scene mixes, not just averages.
3. Read the mesh phase GPU timings for 1/16 vs 1/4 and determine whether
   argument generation, compute or generated draw is the critical stage.
4. Only then design a WARP-correctness-controlled hardware microbenchmark
   with command/no-op and barrier variants. Do not reorder compute/draw
   across shared-output-buffer dependencies before proving equivalence.
