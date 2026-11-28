# CP-02I I4.3: pressure-triggered process memory map

Date: 2026-11-28. Experimental branch:
`diag-cp02i-i43-pressure-memory-map`.

## Why this narrow diagnostic is necessary

See [`cp02i-i42-gtx1080ti-owner-lowmem-results.md`](cp02i-i42-gtx1080ti-owner-lowmem-results.md).
The verified I4.2 owner census found about **2.3 GiB** of loose window
backings simultaneously referenced by external COM and Arc consumers at the
last content-loading transition. Most of the ~17–20 GiB process Private
Bytes therefore cannot be assigned to the `LOOSE` window registry alone.

The existing periodic VirtualQuery map was last taken **before** the
~32–38-s RAM spike. L500's 500-MiB OS watchdog merely let the system reach
0.37 GiB free and furnished no newer owner-census interval. Repeating
extremely low-memory runs is unsafe and not useful.

## Exact scope

`VICTORY_I43_PRESSURE_MAP=1`, exposed by the first-boot script's optional
`-PressureMap`, causes **at most one additional** `log_memory_map()` walk
when an already-collected diagnostics sample simultaneously reports:

- Free system physical RAM <= **6 GiB**, and
- Host process Private Bytes >= **10 GiB**.

The trigger runs on the ordinary approximately **5-s** `copystat` interval.
The familiar VirtualQuery memory map keeps its existing every-second-line
(~10-s) cadence; `WALKING` prohibits two simultaneous walks. If a normal
walk is already active, I4.3 does not start another; the unconsumed trigger
may be retried at the next diagnostics interval if the title is still alive.
The additional walk is asynchronous, may cost hundreds of milliseconds and
may delay title page faults. Its cost is not suitable for FPS benchmarking.

The specific marker is:

`CP-02I I4.3 pressure memory map requested: free physical N MiB, private M MiB`

followed by the existing `memory map (... regions, ... ms)` line and
`memory map, other private allocations by size`. Interpret them as a
single **near-pressure** sample, not as per-object allocations or proof of
GPU residency. The owner/category summary on the same logging interval
uses other, partially overlapping accounting methods.

This branch changes **no** game or graphics behavior, GPU resource
retirement, memory copy rules, residency limits, title heaps, cache or save
paths. The default stays unchanged and the **2-GiB watchdog stays enabled**.
Only this diagnostic profile polls it every **1 s** instead of **3 s**:
the I4.2 reference fell from 2.10 GiB free at 40 s to 0.50 GiB at 43 s,
so waiting three seconds between probes allowed dangerous overshoot. Faster
polling reduces, but cannot eliminate, the risk of Windows stalling before
the watchdog runs. Other launch profiles still use their 3-s cadence.
The risky I4.2-L500 watchdog override is deliberately **not included** in
this branch.

## CI acceptance

- Pure Windows unit test checks trigger disabled by default, disabled after
  one use, and the exact free-RAM/private-byte cutoff inclusive bounds.
- Windows PowerShell 5.1 `-SelfTest` proves the opt-in is isolated from
  I4.2 and preserves 2 GiB free, Safe, 2048-MiB CPU window budget, 1-s
  watchdog polling (3 s for other profiles), and normal *detailed map*
  cadence; other memory experiments are rejected.
- Clippy (default, diagnostics), workspace tests, existing WARP GPU alias/
  descriptor/fence/readback tests all pass.
- A separate `GabeGTA6-I43-windows.zip` is packaged on CI success; no
  release or title files are published.

## One guarded Windows hardware capture, only after green CI

Unpack the verified ZIP into a **new** directory; use the same local
executable as earlier. Save any open work, do not upload game assets or
protected material. Do **not** pass `-LowMemory500MB`, `-MemoryPolicy`,
`-CoveringWindows`, `-WindowGrid1M` or `-Performance`.

```powershell
$root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I43-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'

powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\first-boot-1080ti.ps1" -SelfTest

powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 `
    -MemoryDiagnostics -OwnerCensus -PressureMap `
    -MaxSeconds 90 -LogDir "$root\logs\pressure"

Compress-Archive -Path "$root\logs\pressure" `
    -DestinationPath "$root\I43-pressure-logs.zip" -Force
```

Keep the `*.stderr.log`, `*.memory.csv`, `*.stdout.log`, preflight and GPU
capability report, even if the watchdog stops the process as before.

## Gate for the subsequent *fix*

Compare the categories of the near-pressure VirtualQuery snapshot to the
pre-spike map and process Private Bytes at matched content stage. Choose
one real allocation population to trace to its exact owner and release
condition before changing lifetime or reducing any memory cap. For a GPU
resource, require WARP tests of recorded/submitted/completed fences and
readback after rebind, not just a global submission counter equality. A
successful fix must reduce physical RAM and process private use in a repeat
hardware capture without new GPU faults or substantial resubmission cost.
