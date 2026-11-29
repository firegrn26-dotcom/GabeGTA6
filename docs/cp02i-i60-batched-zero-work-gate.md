# CP-02I I6.0: GPU count-gating inside batched indirect mesh arguments

## What the real GPU readback proved (I5.9, 120-second 512-MiB runs)

The 1-in-16 readback sample measured **66,452** GPU-completed records in
I5.9 A and **69,671** in B. In the respective samples **92.44% / 92.47%**
of records contained zero GPU groups; **96.03% / 96.09%** of potential mesh
slices had no real groups. Both runs had **zero readback failures** and
observed a maximum real group count of **183**. These are *sampled slice
fractions*, not measured wasted GPU-time percentages.

Between 45 and 120 seconds, I5.9 batched argument generation reduced
argument-generator dispatches from about **2,854 to 1,520 per Present**,
but both paths still constructed about **5,700 potential ExecuteIndirect
calls per Present**. Present FPS changed from 7.90 to 8.10, a small
diagnostic result, not a controlled GPU-time attribution.

## What I6.0 changes

`-MeshBatchCountGate` is one **new, independent opt-in** on top of
`-MeshBatchArgs`. The same existing I5.8 1-thread GPU shader which writes
up to 64 pairs of indirect dispatch/draw arguments also writes up to 64
32-bit command counts (**1 if groups > 0, else 0**) into the end of that
buffer. Each corresponding compute and draw ExecuteIndirect reads its own
GPU-generated `pCountBuffer` word. No new shader dispatch, GPU/CPU fence,
readback, extra mesh output resource or early CPU decision is added.

The count words begin at offset **2048 bytes** after 64 pairs of 32-byte
arguments, with a 4-byte count stride; the total reusable argument buffer
is **2304 bytes**. It remains in `INDIRECT_ARGUMENT` state when it is
used as either argument or count buffer. Nonzero slices retain the original
argument values, ordering, compute-output barrier and draw; the original
I5.8 path is unchanged when `-MeshBatchCountGate` is absent.

**Limitations:** This does not remove the CPU recording loops, the
ExecuteIndirect API calls, or per-slice barriers. It only instructs the
GPU command processor to execute **zero commands** when a GPU-produced
group count is zero. The earlier unbatched I5.6 count gate actually
*regressed* on the GTX 1080 Ti. Grouping its count generation with the
existing batch may reduce overhead, but I6.0 can also regress and must be
compared with an A/B run. It is not yet a proven optimization.

Microsoft specification:
[`ID3D12GraphicsCommandList::ExecuteIndirect`](https://learn.microsoft.com/en-us/windows/win32/api/d3d12/nf-d3d12-id3d12graphicscommandlist-executeindirect),
where the executed command count is capped by the GPU-written count buffer,
and both argument and count buffers must be in the `INDIRECT_ARGUMENT` state.

## Controlled two-test comparison, no manual markers

The same binary, game, 512-MiB mesh buffer, 1280×720 Series S Safe
renderer, 2-GiB CPU-window budget, memory/owner census and DRED
faults-only are used throughout. Both tests run **120 seconds** and keep
the user-requested **500-MiB free physical RAM watchdog sampled every 1
second**. There is no extra RAM threshold, WPR, GPU timestamp profiling,
GPU readback sampling or manual F9/F10 scene annotation in these runs.

Extract the I6.0 Windows archive under Downloads. In ordinary **non-admin
Windows PowerShell 5.1** (adjust `$base` only if you extracted elsewhere):

```powershell
$ErrorActionPreference = 'Stop'
$base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I60-windows'
$root = Join-Path $base 'GabeGTA6-I60-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
$launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) {
    $root = $base
    $launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
}
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) { throw "Missing script: $launcher" }
if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Missing game executable: $game" }

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'SelfTest failed; do not start the game.' }

# I6.0 A: unchanged I5.8 batched algorithm, no I5.9 GPU readback.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshOutputMB 512 -MeshBatchArgs `
    -MaxSeconds 120 -LogDir "$root\logs\I60-A-Batch512-120s"

Read-Host 'Когда будешь готов к тесту B, нажми Enter' | Out-Null

# I6.0 B: exact same batch, plus GPU-generated zero-work command counts.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshOutputMB 512 -MeshBatchArgs -MeshBatchCountGate `
    -MaxSeconds 120 -LogDir "$root\logs\I60-B-BatchCountGate512-120s"
```

Select the player with **Enter** as usual. There is no need to press F9
or F10, take screenshots, synchronize scenes manually or watch diagnostic
graphs. Normal playing/observing is enough. If B loses rendering, the
GPU/device is removed, or the game exits unexpectedly, stop that profile
and retain its error logs. Do not repeat a clearly broken GPU mode.

Upload the two **small** `I47-shareable-logs.zip` files under the A and B
folders, keeping their A/B names distinct. No game assets, caches or raw
ETL. We will compare Present samples, the scene/draw-intensity mix,
host-GPU waiting, shader errors, RAM and VRAM. FPS trends are only
suggestive until verified across comparable content.
