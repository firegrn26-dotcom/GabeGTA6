# CP-02H — bounded 1-MiB title-window memory experiment

Date: 2026-11-28. Experimental branch: `diag-cp02h-window-grid-memory`.

## What the GTX 1080 Ti CP-02G run actually established

The verified CP-02G hardware run (43 s) ended on the existing host free-RAM
watchdog: process private 20.44 GiB, working set 19.27 GiB and 1.71 GiB of
physical RAM available. It did not establish a title exception, correct world
rendering, or playable FPS. Only diagnostic text logs were examined; no game
files are included in the repository.

Unique Xbox `Section` commits were logged once at 4,162 MiB near startup,
without another 1-GiB upward boundary before the stop. This is a **section
commit census**, not the process's physical working set. The 16+16 GiB guest
virtual reservations should not be treated as physical use. The instrumentation
does not count direct title `VirtualAlloc` commits or host buffers.

The built-in `victory_gpu::copystat` diagnostics identify two large categories
which grew during the title's scene loading:

| At the two memory lines | Earlier | Later |
| --- | ---: | ---: |
| Process private | 8,584 MiB | 17,390 MiB |
| Process resident | 6,987 MiB | 15,755 MiB |
| Live copies of title memory | 36 MiB | 2,980 MiB |
| GPU non-local/shared memory in use | 1,027 MiB | 5,316 MiB |
| Host textures | 1,892 MiB | 2,691 MiB |

These are **overlapping categories**, not additive components of private bytes.
Of 2,476 MiB of copies of title windows outside buffers, 2,464 MiB were shown
by descriptor slots, and 2,460 MiB held by lists/passes. Evicting those copies
with `let_go_idle` is unsafe while these references exist. About 1,344 MiB of
those windows' 4-KiB pages had ever been copied; this suggests window-granularity
over-allocation, not necessarily an equal amount of reclaimable physical RAM.

During the same run, 670 compute translations failed (371 FSPX unknown-root)
and graphics f[57] `E_NOTIMPL` remained; correct pixels are a separate blocker.

## H0 source-only change: existing verified mechanisms, no allocator rewrite

`-WindowGrid1M` explicitly changes only **sized** title-window requests:

* `VICTORY_WINDOW_KB=1024` chooses 1 MiB instead of the default 4 MiB.
  Unsized root views retain their 4-MiB windows, because their actual GPU read
  bounds are unknown. `VICTORY_WINDOW_TAILS` stays off to limit duplicate
  buffers, `VICTORY_WINDOWS_OWN` stays off, and in-place heaps are not enabled.
* `VICTORY_MEMORY_CATEGORIES=1` adds the existing by-category report.
* `VICTORY_MEMORY_MAP=1` walks Windows memory regions at each five-second
  diagnostic line. The walk can stall memory operations and hurt performance:
  it is **only for this bounded forensic run**, never a normal-play preset.
* The old `-Performance` path alone, and the default Safe path, retain the same
  memory window size. The 2-GiB free-RAM guard and max runtime are unchanged.

No new graphics commands, shader conversions, or allocation shortcuts are
introduced. The experiment can still change rendering behavior and is not
safe to count as an optimization until tested on hardware.

## Checkpoints

- [ ] H0 Windows PowerShell 5.1 self-test, full Windows CI (Clippy, Default,
      Diagnostics), reproducible Windows package SHA256.
- [ ] H1 **one** bounded GTX 1080 Ti hardware run with opt-in 1-MiB windows,
      memory categories and maps; compare at comparable GPU frame and resident
      memory pressure, plus GPU errors and FPS. No game assets uploaded.
- [ ] H2 If fewer resident bytes and no regression, retain the smaller grid;
      otherwise revert to 4 MiB and use the recorded allocation-size groups
      to target a specific host/GPU owner.
- [ ] H3 Investigate non-local GPU budget, host upload reuse, and descriptor
      lifetime. Unit/WARP tests before any freeing of referenced buffers.

This document deliberately records diagnostic categories and outcomes, not
unverified causes or promised FPS improvements.
