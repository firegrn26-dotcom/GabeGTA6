# CP-02I I4.2-L500: one-off 500-MiB RAM-watchdog experiment

This is an **opt-in, high-risk diagnostic** of *how far the existing I4.2 GPU
owner census reaches before host RAM becomes critical*. It does not fix RAM
retention, GPU owners, DirectStorage, command-list fences, or game rendering.

## Motivation

The 2026-11-28 GTX 1080 Ti I4/I4.1 A/B runs both stopped at the default
2-GiB free-physical-RAM watchdog. We want one I4.2 owner-census sample farther
into the process lifetime, without comparing unequal startup conditions as if
they measured performance. A lower threshold might yield extra evidence, but
it could also freeze Windows; **do not interpret a longer run as a RAM fix**.

## Changes and limits

- Standard `first-boot-1080ti.ps1` and lower-level `play-1060.ps1` still use
  **2 GiB** by default. A second mode, `-LowMemory500MB`, explicitly chooses
  exactly **500 MiB of free physical RAM**, or `500 / 1024` GiB.
- The low-memory mode requires the *unchanged* I4.2 Safe + `-OwnerCensus`
  + `-WindowBudgetMB 2048` profile, no `-MemoryPolicy`, `-CoveringWindows`,
  `-Performance`, or `-WindowGrid1M`; capped at **60 seconds**.
- Before `-Run`, at least **4096 MiB of free physical RAM** must be available.
  Its absence aborts the experiment without starting the title.
- Only this low-memory mode polls free RAM every **one second** (formerly three
  seconds) and aborts on a failed free-RAM telemetry query. The preflight GPU
  probe and existing title logs remain in place.
- Neither watchdog is instantaneous or independent of Windows scheduling.
  Under heavy allocation pressure the OS may hang, swap excessively or
  terminate other processes **before the threshold check can execute**.
  `500 MiB` is a requested trigger, **not a guaranteed safety reserve**.
- The I4.2 owner census is non-mutating: no GPU backing is reclaimed. Global
  submission STARTED/FINISHED counts are *not* per-resource fence proofs.

## Before running

1. Save documents and close other applications. Do not use the computer for
   anything important during the run.
2. Ensure Windows has an adequately sized, functioning page file, sufficient
   free disk space, and at least 4 GiB free physical RAM at preflight. Neither
   the page file nor free disk space guarantees the watchdog can react.
3. Verify the downloaded archive/hash and run its PowerShell 5.1 self-test.
4. Use the **same local game executable and cache paths** as the earlier I4.2
   owner-census attempt, if possible. Do not upload game binaries or assets.

```powershell
$root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I42-L500-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'

powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\first-boot-1080ti.ps1" -SelfTest

powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 `
    -MemoryDiagnostics -OwnerCensus -LowMemory500MB `
    -MaxSeconds 60 -LogDir "$root\logs\owners-500mb"

Compress-Archive -Path "$root\logs\owners-500mb" `
    -DestinationPath "$root\I42-L500-owner-logs.zip" -Force
```

Save the logs even if the watchdog kills the process. Do not repeatedly retry
if Windows begins swapping heavily, goes unresponsive, reports out-of-memory,
or GPU/TDR errors appear.

## What counts as useful evidence

- `*.memory.csv`: last valid `(seconds, private_gb, free_gb, working_set_gb)`
  sample, plus the change since previous I4.2 run and time cap/exit reason.
- `*.stderr.log`: `I4.2 owner census`, map-only / external COM / Arc / both
  backing counts and bytes, aliases, GPU pinned bytes, and submission counters.
- `*.stdout.log`, `cp02e-preflight-*`, `cp02e-gpu-*`: game state, GPU mode,
  executable hash and whether the dangerous opt-in parameter was actually set.

The test succeeds diagnostically if it produces usable owner snapshots. **A
successful boot or higher FPS is not expected or claimed.**
