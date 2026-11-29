# CP-02I I6.2 — targeted compute-Dispatch GPU timing and one-shader capture

This diagnostic branch is based on the working I6.1 **Safe, 512 MiB mesh-output,
batched arguments, count-gate OFF** baseline. It does not optimize shaders or
modify the title's command stream unless explicitly requested by a profiler.
I6.2 fixes the batched mesh-argument *reporting label* and adds an opt-in
one-compute-hash GPU probe. It does not skip dispatches or barriers.

## What the measurements mean

- I6.2 emits GPU timestamps immediately before and after **only the selected
  direct compute `Dispatch`** on sampled host lists. The `exact_dispatch_gpu_ms`
  interval excludes *following* unmarked D3D12 operations. It can still
  include hardware scheduling or waits within the Dispatch itself.
- `after_dispatch_gpu_ms` covers the interval between the post-Dispatch marker
  and the next command marker (or the list's close). It can include **unmarked
  barriers, other commands and idle time**; do not call it shader cost.
- I5.3's historical GPU pipeline totals include a Dispatch and whatever
  unmarked work follows it, and are **not** directly comparable to the I6.2
  exact-Dispatch bucket. The target is identified by *runtime hash*.
- I5.5 now recognizes `phase batched mesh args ...` and groups its time with
  `phase mesh arguments ...`. Earlier I6.1 zero argument-time measurements
  for batched mesh calls were affected by the missing string classification.
- Both timing modes are intentionally expensive. Sampled milliseconds are
  **not** full-frame GPU time or a reliable FPS benchmark.

## Privacy and files

`-TargetComputeHash a33242afca01d943` enables three environment variables:

```
VICTORY_CARD_HOTSPOTS=1
VICTORY_TARGET_DISPATCH_HASH=a33242afca01d943
VICTORY_SHADER_SAVE_ONLY=a33242afca01d943
VICTORY_SHADER_SAVE=<log directory>/private-shaders-DO-NOT-UPLOAD
```

Only matching shader bytecode is written locally as
`a33242afca01d943.compute.cdxil` and
`a33242afca01d943.compute.dxil`. The `private-shaders-DO-NOT-UPLOAD` folder is
a **sibling** of `game`, not inside it, and is omitted from
`I47-shareable-logs.zip`. Do **not** upload the private folder, game archives,
raw shaders or ETL traces to GitHub or this chat.

## Commands — Windows PowerShell 5.1, ordinary non-admin console

Extract the **entire** `GabeGTA6-I62-windows.zip`; the launcher handles
both flat and doubly nested extraction layouts:

```powershell
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:USERPROFILE 'Downloads\GabeGTA6-I62-windows'
$root = Join-Path $base 'GabeGTA6-I62-windows'
$game = Join-Path $env:USERPROFILE 'Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
$launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
if (-not (Test-Path -LiteralPath $launcher)) {
    $root = $base
    $launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
}
if (-not (Test-Path -LiteralPath $launcher)) { throw "Launcher not found: $launcher" }
if (-not (Test-Path -LiteralPath $game)) { throw "Game not found: $game" }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'SelfTest failed; no game run' }
```

**T1: corrected batched-mesh phases, no target marker**, 120 s:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
    -GpuHotspots -GpuMeshPhases -GpuSampleEvery 4 `
    -MaxSeconds 120 -LogDir "$root\logs\I62-T1-MeshArgsReference"
```

**T2: identical profile with a selected Dispatch bracket and one-shader
local capture**, 120 s:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
    -GpuHotspots -GpuMeshPhases -GpuSampleEvery 4 `
    -TargetComputeHash a33242afca01d943 `
    -MaxSeconds 120 -LogDir "$root\logs\I62-T2-TargetCompute"
```

**T3 (optional): target Dispatch without extra mesh-stage stamps**, 120 s:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
    -GpuHotspots -GpuSampleEvery 4 `
    -TargetComputeHash a33242afca01d943 `
    -MaxSeconds 120 -LogDir "$root\logs\I62-T3-TargetNoMeshPhases"
```

No F9/F10 scene markers. Use Enter on the player-selection screen; let the
watchdog finish the run. Share **only** the generated `I47-shareable-logs.zip`
for each test. All bounded profiles retain the requested **500 MiB free
physical RAM guard, checked every second**; it is not a guarantee against
system hangs.

If a run contains no `I6.2 target compute GPU intervals` with a positive
`exact_dispatch_calls`, check whether the shader appeared in sampled host
lists or whether the 1024 timestamp-slot budget was reached; do not interpret
zero as proof that this shader is free. The local selected-shader file is
written on first translation, not necessarily at its first GPU Dispatch.

## Analysis order

1. Confirm exact target matched and local files were created. Use only the
   **metadata** lines from logs for remote analysis.
2. Compare I62-T1 vs T2 phase `arguments/compute/draw` totals and counts to
   validate the corrected reporting with the same game profile.
3. Compare the target's `exact_dispatch_gpu_ms` against the separately
   attributed `after_dispatch_gpu_ms`. Inspect their distribution across
   time windows, not just one maximum.
4. If exact Dispatch is expensive, inspect the locally retained native/DXIL
   code and resources on the user's PC. If the after-Dispatch gap dominates,
   trace the neighboring barriers and indirect command ordering first.
