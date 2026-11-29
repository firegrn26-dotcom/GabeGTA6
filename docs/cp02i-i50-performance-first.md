# CP-02I I5.0 — performance-first GTX 1080 Ti, title-present FPS heartbeat

Date: 2026-11-29. Parent I4.9 commit `67eea50d481aa2de8daa0dced5fb024edb6609ff`.
Experimental branch `diag-cp02i-i50-performance-heartbeat`.
Priority: **stable boot/RAM, then performance, visual correctness later**.

## New owner evidence: logs.rar, first I4.9 run

One RAR5 `logs.rar` uploaded by the owner, opened locally via
libarchive, contained six *text-only* diagnostic files (one
`game/` folder and one console transcript). It identifies **I49-A-light**
and `VICTORY_D3D12_DRED=light`; it does NOT contain B/faults-only logs.
The owner also reports a separate, apparently more stable ~23-GiB game
session; this remains an **unverified account** until B logs arrive.
Avoid comparing different test arms as though they were identical.

| I49-A-light metric | Real observed value |
| --- | --- |
| GTX GPU | NVIDIA GeForce GTX 1080 Ti, 11107 MiB VRAM |
| Boot / graphics | Series S, 1280x720, Safe, MipDrop3, gray frame, title running |
| DRED | light, auto-breadcrumbs forcibly ON |
| I3 CPU window budget | 2048 MiB |
| Bounded RAM protection | 500 MiB free physical RAM, 1-second sampling |
| At t=30 seconds | 8.01 GiB process private, 14.81 GiB free RAM |
| At t=40 seconds | 19.92 GiB process private, 4.37 GiB free RAM |
| At t=50 seconds | 23.32 GiB process private, 1.25 GiB free RAM |
| At t=54 seconds | 24.95 GiB process private, 0.11 GiB free RAM |
| Exit | watchdog-killed before 90-second time limit |

This A run **did not stabilize at 23 GiB**; do not report a RAM fix
from it. The user may have observed a separate B run. The 500-MiB RAM
watchdog is not a memory cap and cannot prevent OS stalls.

### CPU/GPU bottlenecks, real telemetry

The ~47 periodic native telemetry summaries expose substantial frame cost,
including values near the final heavy-pressure interval:

| Subsystem | Example late value per frame | Interpretation |
| --- | ---: | --- |
| GPU/device wait in submitting thread | 165.6–230.4 ms | dominates the slow intervals |
| Estimated GPU busy | ~97–100% | based on work submitted/queued, not a hardware-profiler measurement |
| Submission preparation/list steps | ~16.5–23.8 ms | significant CPU work; may overlap with other tasks |
| Descriptor heap record sync | ~7.39–12.14 ms | up to ~701,001 slots examined and thousands mirrored |
| GPU texture refresh | ~9.9 ms across worker threads | not necessarily critical path |
| Page/watch guard waiting | ~16.3 ms in late sample | contention; counts from all threads, not additive to frame total |

The title's power-of-two frame log reached `frame=512` around
00:02:04.7 UTC and later pipeline logs reported `frame=954` near
00:02:40.6, suggesting ~12 title-presents/s over the late 36 seconds.
**This is a rough inference**, not a measured rolling FPS or completed
GPU-frame rate. Shader translation also reported ~700 failures (dominated
by unsupported FSPX resource root types); title PSO/root resources are
incomplete and likely contribute to the gray image, but are outside the
performance-first change.

The high GPU wait strongly argues against assuming an isolated CPU
shortcut will cure performance. DRED AutoBreadcrumbs were still ON in this
A sample; the memory and speed effects of B remain to be measured.

## I5.0 implementation: enable existing fast path, add FPS telemetry

1. Add an opt-in `-Performance` switch to the *existing*
   `scripts/i47-one-command-1080ti.ps1`, forwarding it to the
   already implemented `first-boot-1080ti.ps1 -Performance`.
   Existing Safe behavior remains the default; it is not a new GPU
   algorithm and can change renderer behavior.
2. Preserve `-DredFaults` for both arms. The planned comparison is
   **B Safe DRED faults-only vs C Performance DRED faults-only**, with no
   WPR. A run with WPR+Performance is explicitly refused.
3. Add a low-overhead `VICTORY_FPS_HEARTBEAT=1` telemetry hook in
   `crates/victory-gpu/src/queue.rs` on title Present: a monotonic
   five-second window, `window_frames`, `window_ms`, `fps`.
   It measures *title presentation rate* (calls/sec), not GPU
   render completion or displayed visual correctness.
4. Add pure regression tests for zero duration, 30 FPS over two seconds,
   and two FPS over half a second; add Windows PS5.1 self-test assertion
   that Safe and Performance both enable the same heartbeat.
5. Retain 500-MiB free-RAM watchdog/1s, 2048-MiB CPU window budget,
   1280x720, MipDrop3, OwnerCensus, diagnostics and title cache.
   No changes to shader translation, PSOs, visual assets, GPU resource
   lifetime or protected release branches.

## Hardware A/B steps

Extract the CI `GabeGTA6-I50-windows.zip`, set `$root` to the folder
containing `scripts` and `target\diag\victory.exe`, and `$game`
to the existing local game executable. Regular **non-admin**
Windows PowerShell 5.1, no WPR:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -SelfTest
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -GameExe "$game" -DredFaults -MaxSeconds 90 -LogDir "$root\logs\I50-B-safe-faults"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -GameExe "$game" -DredFaults -Performance -MaxSeconds 90 -LogDir "$root\logs\I50-C-fast-faults"
```

Run the game commands **sequentially, never concurrently**.
Close background apps equally in both cases. Game is killed if physical
free RAM drops below 500 MiB, sampled once a second; this is **not** OS
safety insurance. Stop if GPU hang, new crashes or visual artifacts occur.
Both runs automatically produce `I47-shareable-logs.zip`; send both
small ZIPs. Do not upload game executables, assets or raw ETL.

Measure rolling title-present FPS mean/median and p10/p90 if enough
samples, stage reached, elapsed time, process Private GiB, free-RAM
minimum and GPU/CPU wait metrics at matched progress. One log heartbeat
per 5s makes objective comparison possible even with a gray frame.
If performance mode worsens RAM, sync, or game progress, revert/disable
the opt-in; no change to default Safe profile.

## Status

- Actual A run analyzed: **yes**; RAM still grows, ended by watchdog.
- Owner B run reports ~23-GiB stability: **unverified until B archive**.
- I5.0 source/build and CI: **pending** at authoring time.
- GPU/CPU FPS gain: **not yet demonstrated on hardware**.
