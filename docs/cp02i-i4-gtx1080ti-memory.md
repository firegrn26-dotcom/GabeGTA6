# CP-02I I4: GTX 1080 Ti RAM stability and memory diagnostics

Status: **experimental, opt-in; do not merge into stable branches before hardware measurements**.

## Why I4 exists

The first I3 hardware test on Windows 11 (32 GiB RAM, GTX 1080 Ti 11 GiB)
stopped after approximately 43 seconds as free system RAM crossed the 2 GiB
watchdog. A second test with `-WindowBudgetMB 2048` lasted approximately
46 seconds and reached a similar private-byte peak (~20.6 GiB). This does
**not** establish that I3 reduced peak RAM. There are at least three
potentially overlapping populations to measure: CPU title-memory windows,
GPU-anchored windows/command lists, and staging/texture/decompression memory.
The GPU residency log already indicated that the adapter was not at its
LOCAL VRAM budget while system memory was close to exhaustion.

## I4 changes, scope and safety

* Both A and B run the **same I4 executable** with identical 1280x720
  Series S / Safe / MipDrop 3 profile, I3 2048 MiB optional window budget,
  periodic category census, and the original **2 GiB free-RAM watchdog**.
  Neither mode uses the unverified fast renderer or `-WindowGrid1M`.
* `-MemoryDiagnostics` adds `VICTORY_MEMORY_CATEGORIES=1`,
  `VICTORY_MEMORY_MAP=2` (VirtualQuery census every second reporting interval,
  approximately 10 seconds), and `VICTORY_I4_DSTORAGE_STATS=1` (live/peak
  zlib→BCPack intermediate bytes and allocations); it enables existing host
  residency instrumentation. Memory categories **overlap** and must not be
  summed as a total. VirtualQuery scans cost CPU time.
* `-MemoryPolicy` includes all diagnostics and **additionally** opts into
  `VICTORY_I4_EARLY_PRESSURE=1` (host enters memory pressure at 6 GiB physical
  free and leaves at 8 GiB; existing commit thresholds remain 4/6 GiB), and
  `VICTORY_I4_DSTORAGE_BUDGET=1` (DirectStorage admission includes both source
  and zlib intermediate allocations for chained zlib→BCPack requests).
  An oversized request still runs alone; requests are delayed, not dropped.
* Existing `VICTORY_KEEP_FREED` policy and GPU resource lifetime, descriptors,
  alias mapping, GPU fences, game memory, and source assets are unchanged.
  An unproven early release of GPU-referenced memory could cause a GPU fault.
* The host may not show correct graphics yet: root resources, shaders, and
  indirect command handling remain incomplete. I4 is about memory, not FPS.

The new zlib intermediate counter is a diagnostic high-water mark of this
**particular allocation type**, not total DirectStorage heap usage. The
admission budget is soft (32 MiB default and oversized singleton allowed),
so no guaranteed peak saving is claimed without the hardware results.

## Windows test sequence, after green CI

Extract the GitHub Actions `GabeGTA6-I4-Windows` ZIP completely, then open
PowerShell 5.1. Set `$root` to the new extracted `GabeGTA6` folder containing
`target\diag\victory.exe`; set `$game` to a local **user-owned** title
executable. Do not upload or commit the executable, assets, saves or caches.

```powershell
$root = 'C:\path\to\GabeGTA6'
$game = 'C:\path\to\game_scarlett_master.exe'

# Checks script semantics without launching the game.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" -SelfTest

# A: diagnostics only; record the existing I3-style memory policy.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 -MemoryDiagnostics `
    -MaxSeconds 90 -LogDir "$root\logs\A-reference"

# B: identical run plus opt-in I4 memory pressure and decompression admission.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 -MemoryDiagnostics -MemoryPolicy `
    -MaxSeconds 90 -LogDir "$root\logs\B-policy"
```

Only run B after A has exited fully. Stop manually if the system becomes
unresponsive. The script enforces 90 seconds and the existing 2 GiB free-RAM
floor; its preflight checks GPU and executable hashes first. `-ExecutionPolicy
Bypass` applies only to the launched child PowerShell process and does not
change the machine policy.

## Compare and acceptance gates

1. Windows CI **clippy**, default and all-feature tests, existing WARP/fence
   alias tests, I4 residency/admission tests, PS5.1 script self-test, and
   diagnostic host packaging must all pass before asking for hardware tests.
2. In A/B stdout/stderr and `*.memory.csv`, compare **at the same seconds and
   the same loading phase**: private bytes, resident/working set, free physical
   RAM, available commit, GPU LOCAL/NON_LOCAL current use and budget, title
   window copies and pinned by GPU lists, textures and pools, command lists
   still held, DirectStorage intermediate high-water and requests waiting.
3. Success requires **sustained lower system RAM pressure** in B and ideally
   advancement past the previous ~46-second cutoff, with no new D3D12/alias
   failures, deadlocks, large copy/reload spikes, or severe load-time change.
   A lower intermediate counter alone is **not** an end-to-end RAM win.
4. The data decides the next I4 optimization: fence-safe idle command-list
   retirement, alias window reuse, or staging/texture pipeline. Do **not**
   shorten stale-texture retention or discard GPU-referenced buffers solely
   to satisfy a memory number: prior 2-second recycling experiments caused
   massive churn and reloads. Analyze the logs before modifying those paths.

Keep both log directories. Share diagnostic logs only (review file contents
for local paths); do not publish title binaries, game assets, or cache data.

## Knowledge-base note

I4 demonstrates opt-in budget accounting for intermediate decompression
buffers, tests scheduler admission and pressure hysteresis, and enables a
matched memory census. It deliberately does **not** claim the underlying
20 GiB private-heap growth is fixed. Follow-up work is gated on A/B evidence.
