# CP-02I I5.6: skip zero-work indirect mesh commands (opt-in A/B)

## Evidence from the completed I5.5 run

The I5.5 Safe + GPU-phase-diagnostics run finished at its **120-second time
limit**, not a free-RAM watchdog trip. Its lowest free physical memory was
6.36 GiB, its last process private memory sample was 19.18 GiB, and the
title's Present heartbeat fell from around 30/s to 2.6–11.1/s after
entering the heavy scene. Present/s is not verified rendered FPS.

Across 104 reporting windows, 139,527 GPU timestamp intervals represented
4,620.7 ms in the **sampled** workload. Bounded mesh-phase profiling yielded
25,897 intervals each for argument setup (104.629 ms), mesh compute
(70.430 ms), and draw (17.220 ms). The sum was 192.279 ms. This small
fraction of **all sampled GPU intervals** cannot be extrapolated to the
full workload: 2,349 indirect mesh calls were phase-profiled whereas
574,278 remained unsplit. In the heavy scene the CPU emitted roughly
thousands of indirect mesh calls and tens of thousands of *potential* mesh
slices per frame. The exact number of active GPU groups is not known.

## Change (one independent opt-in, off by default)

`mesh_args` already runs a GPU compute shader to read the title's actual
indirect mesh group count and calculate the indirect dispatch and draw
arguments per possible slice. For inactive slices it emits a zero-group
dispatch / zero-vertex draw, yet the host still issues both `ExecuteIndirect`
commands. With `VICTORY_MESH_COUNT_GATE=1`, that same shader writes an
additional 32-bit **0 or 1 command count** into the argument buffer at
byte offset 32. Both `ExecuteIndirect` calls then use that GPU-written count
via `pCountBuffer`, so a zero-group slice should skip executing these two
indirect commands. The CPU does not read back the count and all argument
buffers remain D3D12 `INDIRECT_ARGUMENT` during indirect execution.

This does **not** remove the CPU-side loops, shader argument generation,
barriers, or descriptor binding. It may offer little or no speedup or even
regress. Treat as an experiment, not a proven optimization. The reference
path is unchanged when the switch is absent. The host must be tested on
the actual GTX 1080 Ti for both rendering correctness and measured benefit.

Reference: [Microsoft `ID3D12GraphicsCommandList::ExecuteIndirect` docs](https://learn.microsoft.com/en-us/windows/win32/api/d3d12/nf-d3d12-id3d12graphicscommandlist-executeindirect):
the GPU command count is limited to `min(MaxCommandCount, pCountBuffer[CountBufferOffset])`;
the count and arguments buffers must be in `D3D12_RESOURCE_STATE_INDIRECT_ARGUMENT`.

## Memory threshold restored on user instruction

**All I5.6 bounded modes, including 120-second tests, use the original
500 MiB / 1-second free-RAM watchdog.** The I5.5 4-GiB extended threshold
was deliberately removed; no substitute safety mechanisms were added.
The absence of RAM watchdog trips in earlier runs does not guarantee that
future runs cannot freeze Windows. Save unrelated work before testing.

## A/B on the same I5.6 binary, without GPU timestamp diagnostics

Unzip `GabeGTA6-I56-windows.zip` and use ordinary non-admin Windows
PowerShell 5.1. Both modes keep Safe, DRED faults-only, 1280x720, mip drop
3, the same memory census/window budget and a 120-second duration. The
*only deliberate GPU-workload difference* is `-MeshCountGate`. The A/B
removes `-GpuHotspots` and `-GpuMeshPhases`, because timestamp instrumentation
makes previous diagnostic runs invalid as direct FPS benchmarks.

```powershell
$ErrorActionPreference = 'Stop'
$base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I56-windows'
$root = Join-Path $base 'GabeGTA6-I56-windows'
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

# A: reference, no GPU count gate; use Enter at the game selection screen.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MaxSeconds 120 `
    -LogDir "$root\logs\I56-A-Reference-120s"

# B: gated indirect zero-work. Use Enter again in the new game window.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshCountGate -MaxSeconds 120 `
    -LogDir "$root\logs\I56-B-CountGate-120s"
```

Share the two *small* files:

- `$root\logs\I56-A-Reference-120s\I47-shareable-logs.zip`
- `$root\logs\I56-B-CountGate-120s\I47-shareable-logs.zip`

Do not upload raw ETL, game assets, or caches. Use similar game interaction
and scene timing during A and B. We will compare Present heartbeat and
CPU/memory traces, but any observed difference remains tentative until
repeated under comparable scene timing. If graphics become more incorrect
or GPU device loss occurs with the gate, stop B and report it instead of
repeating the run.
