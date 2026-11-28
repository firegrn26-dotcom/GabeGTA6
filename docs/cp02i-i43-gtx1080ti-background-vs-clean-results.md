# CP-02I I4.3 — two real GTX 1080 Ti runs, background apps vs clean desktop

Date: 2026-11-28. Source: owner's `I43-pressure-logs.zip` and
`I43-pressure-logs_close chrome.zip`; they contain only diagnostic text,
preflight, GPU capability and memory CSV, not game assets. The second ZIP
also repeats the first run: there are **two unique boot timestamps**, not
three boots (`222704` and `222859`).

## Experiment identity and limitations

The owner reports that the first launch had many browser tabs and background
programs open; for the second, the browser and other nonessential programs
were closed. Both use the same local title executable SHA256
`E95020B2FA4A721DB3DF59FDECF75621730AC559D8835252F6C3B658D5A08993`
and I4.3 Windows diagnostic host SHA256
`8B1437EB1E427B2C8F6DE099B6B1294FD7AAA4A5AA21827E49435A22F0BCEBF1`.
Both use Series S / Safe / 1280×720 / MipDrop 3, 2048-MiB I3 window
budget, diagnostics, owner census, I4.3 pressure map and the 2-GiB
system-free-RAM watchdog (1-s polling). I4 policy and I4.1 covering are off.

No PowerShell watchdog console output or process exit code was included.
The memory CSVs end with free physical RAM under 2 GiB, **consistent with**
watchdog termination, not independently proving its exact exit reason.
The two runs reach different content stages at the same elapsed second;
they are not an FPS benchmark or a controlled measure of memory saving.

## Observed process memory (GiB, Windows watchdog CSV)

| Metric | Apps open `222704` | Clean desktop `222859` |
|---|---:|---:|
| At 1 s: free physical | 14.57 | 21.33 |
| At 1 s: process Private Bytes | 3.59 | 3.59 |
| At 25 s: free physical / private | 11.23 / 6.51 | 18.20 / 6.69 |
| At 35 s: free physical / private | 8.23 / 8.26 | 8.65 / 16.03 |
| At 40 s: free physical / private | 6.91 / 9.41 | 5.06 / 20.02 |
| Last sample | 43 s | 50 s |
| Last: process Private Bytes | 15.25 | 23.43 |
| Last: process working set | 14.35 | 21.84 |
| Last: free physical | 1.66 | 1.67 |

**Interpretation:** closing background programs yielded **6.76 GiB more
initial physical-RAM headroom** and allowed the host to run seven seconds
longer. It **did not solve** the game's rapidly growing RAM demand: the clean
run reached 23.43 GiB process private / 21.84 GiB resident and still hit
the same 2-GiB RAM safety zone. Do not interpret the extra time as a game
speedup; loading and allocation rate differed between runs.

## Pressure-specific memory map: actionable lead

The apps-open run logs the pressure-map request at 19:27:47.640 UTC,
with free=1827 MiB, private=15480 MiB, but **no subsequent completed map**
appears in the retained stderr. Its last periodic map is at 19:27:36.507
UTC, before the spike: 53,940 regions, process heap segments
1011 MiB committed / 1001 MiB resident.

The clean run triggered the request at 19:29:42.734 UTC
(free=3700 MiB, private=22185 MiB) and completed a 174,217-region
VirtualQuery + sampled residency walk in **420 ms**, logged at
19:29:43.160 UTC. Its comparable earlier periodic map occurred at
19:29:31.949 UTC (112,771 regions):

| I4.3 VirtualQuery heuristic category | Before spike, MiB committed (resident) | Near pressure, MiB committed (resident) | Change, MiB committed (resident) |
|---|---:|---:|---:|
| **15.8-MiB host `MEM_PRIVATE` segments** (labelled `process heap segments`) | **1199 (1187)** | **7427 (7326)** | **+6228 (+6139)** |
| 4-MiB host private allocations (labelled windows) | 25 (21) | 2255 (1703) | +2230 (+1682) |
| Write-combined host allocations | 4302 (865) | 7018 (1914) | +2716 (+1049) |
| Other host private allocations at least 1 MiB | 710 (671) | 2425 (2364) | +1715 (+1693) |
| Mapped title page views | 5695 (2710) | 5359 (3722) | -336 (+1012) |
| Private title heaps at guest addresses | 2940 (1308) | 2957 (1574) | +17 (+266) |
| Title page pool (large, mapped) | 3977 (0) | 3977 (0) | 0 (0) |

The growing **15.8-MiB private segment population** is the most prominent
new signal: +6.00 GiB approximately resident over ~11 seconds, about
7.15 GiB resident at pressure. The category is a heuristic from
`crates/victory-gpu/src/copystat.rs`: high host address, private allocation,
whole allocation size exactly `0xfd0000`. `VirtualQuery` **does not identify
the allocating module or call stack**; the label does **not prove** these
pages are exclusively Windows's default heap, a D3D12 driver, our Rust
code, a leak, or safe to free. Sampled `K32QueryWorkingSetEx` residency is
approximate. Other reported counters include overlapping mappings/owners:
**do not sum category figures and do not subtract them from Private Bytes**.

The same clean run's owner census at ~44 s reports ~2364 MiB in 551
`LOOSE` backings referenced simultaneously by external COM and Arc owners;
at ~49 s ~2536 MiB in 587 such backings. The old I4.2 lifetime problem
remains, but indiscriminately releasing these backings is **unsafe** while
GPU descriptors / command lists can still refer to them. The latest
`our rust heap` instrumentation reads ~1084 MiB, far less than the large
segment category, another reason to **attribute allocation sites** first.
The GPU local-memory usage (~5.1 GiB of ~10.3-GiB budget at 49 s) does
not support assuming a simple dedicated VRAM overflow.

## Decision and next experimental gate

1. **No third low-RAM launch is needed yet.** Keep the default 2-GiB
   watchdog and 1-s I4.3 pressure polling; the previous 500-MiB profile
   exposed the machine to unnecessary system-memory exhaustion.
2. Scope I4.4 as an **allocation-owner/call-stack attribution** step for
   the 15.8-MiB private segment population and large host allocations.
   First evaluate out-of-process diagnostic options; avoid changing GPU
   resource lifetime based solely on size, using undocumented heap APIs,
   or walking/locking every live process heap from a rendering thread.
   A Windows heap trace may have high overhead and may require Windows
   tooling and configuration; assess on a safe, short profile first.
3. Use the instrumentation to distinguish application allocations,
   user-mode D3D12/driver allocations, title emulation, and legitimate
   streaming caches. Then implement one bounded, opt-in owner-specific
   retirement/budget fix and repeat an A/B run under the same background
   and content conditions, measuring private, working set, FPS, GPU
   correctness, and 2-GiB watchdog outcome. Do not optimize picture
   quality until the RAM budget is stable.

Official Windows references for a possible *future* tooling evaluation:
Microsoft [WPR heap analysis](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/recording-for-heap-analysis),
[UMDH allocation stack tracing](https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/using-umdh-to-find-a-user-mode-memory-leak),
[GetProcessHeaps concurrency and lifetime warnings](https://learn.microsoft.com/en-us/windows/win32/api/heapapi/nf-heapapi-getprocessheaps).
They are possibilities, not evidence that any particular allocator owns
the observed allocation population.

This file stores only derived statistics, hashes and diagnostics; no
game assets or copyrighted SDK contents are included.
