# CP-02G: Xbox physical-section memory attribution (Windows / GTX 1080 Ti)

Branch: `diag-cp02g-memory-attribution`, based on the tested CP-02F source.
Only port source, tests and anonymized observed log metrics belong here. No
game files, game executable, personal local paths, or title-file checksums.

## Physical runs and cause of the earlier CP-02F stop

The third title run (CP-02F opt-in `-Performance`) was **not a title crash**.
The guarded PowerShell host terminated it when system free physical memory
fell below 2 GiB at elapsed **46 s**. Before launch **21.34 GiB** were free;
at 46 s there were **1.82 GiB** free, **21.00 GiB process private** and
**19.71 GiB process working set**. Its CPU sampling reached about 4–8 busy
logical-core equivalents late in the run. GPU/graphics correctness remained
incomplete: **666 failed compute translations**, **367 FSPX unknown-root**,
many dropped host pipeline operations and ~**1.5 FPS** in the heavy stage.

The previous Safe run (18.84 GiB free before launch) hit the same guard after
102 s at **21.05 GiB private**, **1.34 GiB free**. Performance reached GPU
queue **frame 1024 at ~44 s**, vs Safe approaching frame 1000 at ~90–95 s.
This is suggestive of faster loading/command processing, **not a controlled
speedup claim**: shader/filesystem caches, starting free memory and host build
differed. Both runs reached similar memory occupancy near the same stage.

At the CP-02F pressure event, existing host counters reported
`buffer_mirror_span_mib=959` (address *span*, not necessarily resident),
`texture_staging_mib=64`, `spare_scratch_mib=94`,
`game_filled_gpu_texture_mib=2281`, with **~62 GiB system commit headroom**.
It is unsupported to attribute the full 21 GiB process private consumption to
texture staging or GPU VRAM. The cause of the gray scene remains unresolved.

## Source-level finding

`crates/victory-hle/src/modules/xmem.rs` maps the Xbox physical-memory API
onto pagefile-backed Win32 sections. The title also reserves **16 GiB plus
16 GiB address ranges** early; those reservation figures are **virtual
address space, not 32 GiB of resident RAM**. An Xbox physical section uses
`SEC_RESERVE` on Windows and individual 64 KiB pages become committed when
first touched or mapped. The same section page can be visible at multiple
guest addresses. Summing all view lengths would double-count shared pages.

CP-02G adds a low-impact census of **unique 64 KiB physical-section pages**:

- Reuses `Section::committed` bits already maintained by the mapper;
  `AtomicU64::fetch_or` identifies the first successful commit of a page.
- Aggregates new pages into a process-wide live-section-byte counter and
  subtracts the remaining committed pages when their section is dropped.
- When `VICTORY_XMEM_TRACE=1`, logs each crossed GiB boundary with section
  committed MiB and Windows process `PagefileUsage` and `WorkingSetSize` MiB.
- The diagnostic **does not modify allocation sizes, mappings, memory
  protections, residency policy, title budgets, or the 2 GiB watchdog**.
- Excludes direct `XMemVirtualAlloc` commits, GPU/host caches and other
  allocations from the section counter. It is a **partial accounting**, not
  an estimate of all guest RAM. A large discrepancy is actionable evidence
  for the next attribution step, not automatically a leak.

Unit tests cover repeated aliases, crossing a 64-bit word boundary, and
partial overlap without counting a page twice. Windows PowerShell 5.1
`-SelfTest` checks tracing is enabled in the dedicated first-boot profile.

## Checkpoints

1. [ ] **G0 source/Windows CI:** unit test and full 4/4 CI plus Windows build
   on this exact branch SHA. Pass only after verified Actions results.
2. [ ] **G1 physical log (user):** only after G0, one bounded new diagnostic
   test on GTX1080Ti, same 2 GiB guard. Record guest-section high-water vs
   process private/working set and comparable frame. Existing CP02F logs
   suffice for baseline; no need to repeat them.
3. [ ] **G2 attribution fixes:** if guest sections dominate, investigate
   allocation lifetime, sharing, duplication and title physical-page budgets.
   If they do not, inspect direct title commits and host caches/arenas before
   trying eviction, compression or backing-store changes. Focus on large,
   proven categories rather than a 64 MiB staging pool.
4. [ ] **G3 graphics correctness:** valid `f[57]` graphics PSO, FSPX resource
   roots, bindings, pixel/overlay/video and GPU indirect remain independent
   blockers. A faster gray screen is not a successful port.

No changes to `main` or `a-publier`; no upstream PR.
