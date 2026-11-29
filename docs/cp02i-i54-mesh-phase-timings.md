# CP-02I I5.4 — bound and time the indirect mesh fallback on GTX 1080 Ti

Date: 2026-11-29. Experimental branch `diag-cp02i-i54-mesh-phases`,
based on I5.3. No change to the game's shaders, triangle counts,
resource barriers, default renderer settings, main branches or release.

## Why this targeted run

The owner returned the I5.3 90-second Safe/faults-only test as
`I47-shareable-logs(6).zip`. It stopped at the requested time limit, not
a GPU device-loss or free-RAM threshold. At its endpoint the host used
18.08 GiB private bytes with 6.80 GiB physical RAM free. Title Present/s
was ~28–30 early and usually ~2–9 after the heavier scene began.
Neither title Present/s nor the host's "GPU wait" time establishes
rendered picture FPS.

I5.3 collected 36,492 valid sampled GPU command intervals in 78
reporting windows, totalling 3,076.7 ms. The eight highest-total
pipeline groups per window (a **censored** selection) included:

| Group | Reported top-eight sums | Calls in those groups |
| --- | ---: | ---: |
| Indirect mesh translated to compute + draw | 1,373.7 ms | 11,076 |
| Ordinary compute dispatches | 421.3 ms | 739 |
| Direct mesh translated to compute + draw | 15.9 ms | 78 |

Thus **at least 44.6%** of the sampled, completed host-list command
time appears under indirect mesh emulation, before counting this class
when it ranks below eighth. It is *not* 44.6% of all GPU frame time.
The hot indirect group `[mesh 792314eae4f7da77, pixel
7bdefdfde461f6e3]` alone contributed 275.3 ms and 1,133 calls
among top-eight summaries, across ten reporting windows. Other indirect
mesh hashes contributed substantial repeated cost. This is evidence
to investigate mesh emulation; it is not proof of one defective shader.

The fallback's existing single timing interval includes all of:

1. GPU generation of indirect dispatch/draw arguments from a title
   record, and its D3D12 resource transitions.
2. Running the translated mesh program as compute, writing triangle
   records to a shared output buffer.
3. Drawing those records through the generated vertex shader and title
   pixel shader, with relevant barriers and state setup.

Additionally, a title record's *actual* group count stays on the GPU.
The fallback records enough slices to cover **up to 65,535 groups**,
and the GPU makes unused slices' argument counts zero. Even zero-count
slices still have associated command and barrier overhead. CPU-side
recording counts can reveal whether there is large potential excess,
but cannot reveal the number of slices that genuinely rendered geometry.

## What I5.4 changes (only with `-GpuHotspots -GpuMeshPhases`)

- Keeps I5.3's 1/16 host-list GPU timestamp sampling, read only after the
  normal GPU completion fence. Neither flag changes the title's output
  or drops mesh work.
- Separates complete indirect mesh calls into per-slice **`phase mesh
  arguments`**, **`phase mesh compute`**, and **`phase mesh draw`**
  groups, retaining the mesh and pixel shader hashes in each key. The
  time for each phase includes relevant barriers, state preparations,
  and intervening commands, so it is **not** a pure shader duration.
- Reserves all the slices of a call before splitting it. At most 64
  slices per selected list receive extra timestamps; large/unselected
  calls retain their original unsplit `indirect mesh as compute` bucket.
  This avoids falsely charging an unsplit tail to one stage. The usual
  1,023-interval per-list limit remains and any overflow is labelled.
- Also reports CPU-known calls, upper-bound number of potential slices,
  maximum slices per call, and how many calls were phase-sampled or
  skipped. These counts are not GPU execution counts.
- With just `-GpuHotspots` (no `-GpuMeshPhases`), I5.3 remains the
  identical command-note and GPU timestamp mode. Without both flags,
  the ordinary Safe/Performance paths stay unchanged.

## Safe owner test on PowerShell 5.1

Unpack `GabeGTA6-I54-windows.zip` in Downloads. If the extraction
creates a doubled `GabeGTA6-I54-windows` folder, the following handles
either folder layout. Open **ordinary, non-admin** PowerShell 5.1:

```powershell
$ErrorActionPreference = 'Stop'
$base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I54-windows'
$root = Join-Path $base 'GabeGTA6-I54-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
if (-not (Test-Path -LiteralPath "$root\scripts\i47-one-command-1080ti.ps1")) { $root = $base }
$launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
if (-not (Test-Path -LiteralPath $launcher)) { throw "Launcher missing: $launcher" }
if (-not (Test-Path -LiteralPath $game)) { throw "Game executable missing: $game" }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'SelfTest failed; do not start the game.' }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -GameExe "$game" -DredFaults -GpuHotspots -GpuMeshPhases -MaxSeconds 90 -LogDir "$root\logs\I54-MeshPhases-Safe"
```

The existing 500-MiB/1-second free-RAM watchdog, 4-GiB start gate,
90-second bound, Safe mode, Series S 720p, MipDrop 3, 2-GiB CPU-window
budget and DRED faults-only selection stay unchanged. Do not combine
with `-Performance`, `-GpuSpans`, WPR, or another game test. Save other
work before running: the RAM watchdog is not an OS safety guarantee.
Do not upload the title binary, title shaders, raw ETL or game assets.
Return only `$root\logs\I54-MeshPhases-Safe\I47-shareable-logs.zip`.

## Interpretation and next decision

- If `phase mesh draw` dominates, focus next on the generated vertex
  shader, excess triangles or raster pipeline work, preserving geometry.
- If `phase mesh compute` dominates, inspect mesh output writes, group
  records and shader translation/occupancy.
- If `phase mesh arguments` or unsplit high-slice calls dominate, study
  an exact GPU-side way to skip unused slices without introducing CPU
  readbacks or truncating title geometry.

Do not treat timed mode as an FPS benchmark: extra timestamps add
overhead and the sampling omits some lists, late resets, and the host's
own card-copy hash/compare lists. The I5.3 baseline remains separate.
