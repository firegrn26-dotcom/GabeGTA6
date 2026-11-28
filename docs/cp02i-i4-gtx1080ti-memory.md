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

## Actual GTX 1080 Ti A/B capture, 2026-11-28 (19:35 Moscow)

Source: user-supplied `I4-AB-logs.zip`, comprising both `memory.csv`,
`stdout.log`, `stderr.log`, preflight and GPU capability reports. The archive
passed ZIP integrity checks. Both runs used the same I4 host executable
SHA-256 `5138415db041f105abd2db1d31d24e7a20152b8698b719de4efab59127d2984a`.
No title data was stored in the repository.

**Result: neither mode avoided the 2-GiB physical-RAM watchdog.** The last
3-second script samples were:

| Script metric | A reference | B I4 policy |
| --- | ---: | ---: |
| Last CSV sample | 37 s | 40 s |
| Private bytes | 17.39 GiB | 18.03 GiB |
| Working set | 16.29 GiB | 17.01 GiB |
| Free physical RAM | 1.54 GiB | 1.33 GiB |
| Free RAM at first 3-s sample | 14.08 GiB | 14.44 GiB |
| Exit | watchdog | watchdog |

The last comparable *loading phase*, identified by ~549 loose title-memory
windows and ~24,000 host textures, was recorded at different elapsed times
and must **not** be mistaken for a precisely time-aligned comparison:

| Detailed `copystat` | A (about 34 s) | B (about 38 s) |
| --- | ---: | ---: |
| Private bytes | 16,152 MiB | 16,784 MiB |
| Working set | 14,362 MiB | 15,646 MiB |
| Free physical RAM | 3,803 MiB | 2,648 MiB |
| All host title-memory copies | 3,077 MiB | 3,070 MiB |
| Loose window copies | 2,400 MiB | 2,392 MiB |
| Loose windows held by GPU lists/pass | 2,384 MiB | 2,380 MiB |
| Loose windows shown by descriptor slots | 2,388 MiB | 2,276 MiB |
| Unsized root-window copies | 792 MiB | 760 MiB |
| Distinct title memory covered by loose windows | 2,020 MiB | 2,024 MiB |
| Overlap (separate copies covering common title bytes) | 380 MiB | 368 MiB |
| Host textures (all) | 2,647 MiB | 2,677 MiB |
| Texture pool blocks | 2,816 MiB | 2,176 MiB |
| Staging pool blocks | 576 MiB | 256 MiB |
| Host lists alive | 870 | 985 |
| LOCAL GPU use of 10,339 MiB budget | 5,140 MiB | 4,587 MiB |
| NON_LOCAL (shared) GPU use | 5,040 MiB | 4,940 MiB |

**The early pressure control worked as configured**: B emitted
`early_i4_policy=true` when free RAM was 5,739 MiB, while A emitted
`early_i4_policy=false` at 2,358 MiB. B's lower texture/staging pool blocks
are *consistent with* early trimming but not proof of an isolated 960-MiB
physical saving: stages, active resources and pool ownership differed. The
remaining growth overwhelmed the relief within seconds.

**The zlib→BCPack intermediate admission did not exercise its target path**:
the I4 counter reported zero live/peak bytes and zero allocations in both
runs. B reported 361 DirectStorage requests waiting at one census, but this
does not establish decompression-buffer retention. Do not claim this policy
caused the loading-time difference.

The last A `VirtualQuery` census (about 34 s, before the watchdog) attributed
resident pages to: mapped title pages ~3,993 MiB; process heap segments
~2,257 MiB; other private allocations >=1 MiB ~2,261 MiB; write-combined
buffers shared with GPU ~1,666 MiB; windows and other 4-MiB allocations
~1,631 MiB; host file mappings ~1,025 MiB. These classifications can overlap
the `copystat` ownership counters; do not sum them against Private Bytes.
The ~3,977-MiB reserved title-page pool had **0 MiB resident**; it is not an
actual 4-GiB RAM consumer. The GPU had several GiB of unused LOCAL budget,
so a VRAM-only explanation is not supported.

Both diagnostic stderr logs contained **zero `ERROR` lines** and no observed
GPU-device-removed or OOM crash signature. Warnings were numerous (~717 A,
~710 B), predominantly known incomplete shader/graphics-pipeline handling.
The stop reason is the external memory watchdog, not a confirmed renderer
crash. The log census added measurable VirtualQuery overhead, so this A/B
cannot serve as a clean FPS benchmark.

### Decisions from this capture

1. **Reject B as a proven RAM fix.** Both runs ran out of available physical
   memory at essentially the same content-loading transition; a few seconds
   of delay does not meet the sustained-memory criterion.
2. **Do not tighten `VICTORY_WINDOW_BUDGET_MB` to 512 or 1024 MiB.** Around
   2,380 MiB of windows are GPU-list pinned and around 2,276–2,388 MiB are
   descriptor-pinned. The reference counts are heavily overlapping: a lower
   soft cap cannot legally evict those windows.
3. **Prioritize exact owner/fence lifetime and alias-reuse diagnostics.**
   Roughly 368–380 MiB of overlapping loose-window copies are potential
   savings *if* existing covered ranges can safely share data without
   weakening unsized views or descriptor-generation semantics. Tests must
   prove safety across two lists and a completed GPU fence.
4. **Inspect the large non-window populations**: resident mapped title
   pages, process heap segments, large private allocations and write-combined
   shared GPU buffers. Their owner lifetimes are not resolved by this census.
5. **Measure starting physical headroom in the next matched hardware run.**
   The system provided only ~14 GiB before this title's main growth despite
   having 32 GiB installed. Other applications and OS usage are a potential
   confounder; do not alter the 2-GiB watchdog or claim that all unavailable
   memory belongs to the game.
6. Keep graphical work deferred, preserve GPU fences and `VICTORY_KEEP_FREED`,
   and avoid aggressive 2-second stale-texture recycling: previous tests
   produced large reload and recreation churn. The next source change must
   be selected from measured ownership, not guessed VRAM limits.
