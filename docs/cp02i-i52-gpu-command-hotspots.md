# CP-02I I5.2 — sampled GPU-command hotspots, GTX 1080 Ti

Date: 2026-11-29. Experimental branch `diag-cp02i-i52-gpu-hotspots`,
continuing I5.1 on its own branch. Nothing is merged into `main`,
`a-publier`, or a release; no title assets are included.

## What the owner tests have established

The I5.1 90-second Safe + faults-only + GPU spans run ended at the time
limit, not a reported crash. Observed GPU timestamp busy time was around
93% in the later windows; the longest measured submission took about 255 ms.
GPU utilization was also observed near 100% by the owner after the prologue
started. Those measurements support investigating GPU-side work, but do
**not** prove useful shader execution, actual scene FPS, or correct output.
They do not diagnose the still-gray image or the shader translation failures.

## What I5.2 changes

`VICTORY_CARD_HOTSPOTS=1` independently selects one in sixteen **host lists
at creation** to receive D3D12 timestamp queries just before each noted
GPU operation and at list close. A selected list stays selected if reused.
At most 1023 operation intervals are recorded per list. Longer lists label
their last interval as **multiple commands**, not a single shader.

The results are read when the existing submission machinery has already
waited for the GPU and resets the list. The feature adds **no separate GPU
fence wait or single-list serial mode**. It still adds commands, bookkeeping
and CPU work on sampled lists, so the resulting throughput is not an FPS
benchmark and cannot be directly compared with I5.0/I5.1.

Each existing telemetry window reports the number of sampled lists, number
of measured command intervals, their total timestamp milliseconds, and up
to six largest command intervals in descending order. Descriptions retain
operation and pipeline/shader identifiers, but omit descriptor/root values
and render-target addresses from these shareable lines. Intervals may also
contain ordinary resource barriers or work between the two timestamp
commands: a large interval is a **candidate**, not a shader-only profiler
result. A list not yet reset is not represented in that window. A zero
sample count is inconclusive, not evidence of idle GPU.

The normal Safe and Performance launch settings remain unchanged when
`-GpuHotspots` is absent. The flag is permitted only with Safe +
`-DredFaults`, and without `-GpuSpans` or WPR. Existing 720p Series S,
MipDrop 3, window budget, owner census, max 90 seconds, 500-MiB free-RAM
watchdog polled every second, and 4-GiB start gate stay in effect.

## Checks before running on the owner's machine

1. Windows PowerShell 5.1 `-SelfTest` checks that the flag changes only
   `VICTORY_CARD_HOTSPOTS` and preserves the other safety settings.
2. Rust tests check bounded top-six reporting and removal of resource/root
   details from the human-readable command prefix.
3. Windows CI Clippy, default/diagnostics tests, check, and the I5.2
   package job must pass. Verify the archive before forwarding it.

## One bounded test, after CI passes

Unzip `GabeGTA6-I52-windows.zip`. In normal, **non-admin** Windows
PowerShell 5.1, substituting the owner's actual local paths:

```powershell
$root = 'C:\path\to\GabeGTA6-I52-windows'
$game = 'D:\my-local-game\game_scarlett_master.exe'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -SelfTest
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -GameExe "$game" -DredFaults -GpuHotspots -MaxSeconds 90 -LogDir "$root\logs\I52-GpuHotspots-Safe"
```

Run no other test at the same time. Do **not** add `-GpuSpans`,
`-Performance`, or `-Wpr`. The collector creates a shareable logs ZIP;
send only that ZIP, not any game executable, game data or raw ETL.
The RAM watchdog reduces risk but is **not** a guarantee against an OS
hang, GPU timeout, or memory exhaustion. Save other work first; stop if
the machine becomes unstable.

## How the next analysis will use the output

- Compare the largest GPU command intervals and pipeline/shader hashes
  with the corresponding GPU busy and 5-second title-Present heartbeat.
- Distinguish heavy compute/mesh translation passes from graphics draws,
  copies and synchronization where the available labels permit it.
- If repeated samples implicate a particular shader hash, inspect its
  translation and pipeline implementation; do not disable unknown work
  merely to increase a Present counter.
- If samples are too sparse or no selected lists complete, report the
  experiment as inconclusive before considering a different sampling plan.

No speedup, visual fix, or physical GTX 1080 Ti success is claimed by
compiling this diagnostic.
