# CP-02I I9.4 — fresh sparse remap slots stay GPU-null until written

## Evidence audit (2026-12-01)

This is the **GabeGTA6** GitHub project/workspace only. The separate `GTA6_PC_PORT` GPU lab is not part of this test.

| Test | Host setting | Result | Last free physical RAM | First incomplete DRED command |
| --- | --- | --- | --- | --- |
| I7.8 reference | Original reference; no sparse remap | 120 s reached, visible image, heavy scene ~2.7 title-present FPS | >4.8 GiB | none in that bounded run |
| I9.1 | Auto-breadcrumbs, I8.8 recycle | ~59 s, `0x887A0006` | ~4.7 GiB | DRAW ExecuteIndirect, VS `b33a788ba3adc9bf`, PS `0fc6cbeb2f7104f6` |
| I9.2 | Isolates only that I9.1 shader pair | ~55 s, `0x887A0006` | >6 GiB | DRAW ExecuteIndirect, VS `643bfd75255b460a`, PS `f174d9d1fbbec89d` |
| I9.3 | Deferred remap publication | ~70 s, `0x887A0006`, frame 1266 | 5.34 GiB | DRAW ExecuteIndirect, VS `c6a7e6643a363179`, PS `38668962b61c8464` |
| Misnamed `NO_DRAW_BATCH` | **Not a valid A/B**: `VICTORY_*` environment was discarded by `play-1060.ps1`; batch remained 2 | ~55 s, `0x887A0006`, frame 947 | 5.86 GiB | VS `643bfd75255b460a`, PS `f174d9d1fbbec89d` |
| **Real** I9.3 no ordinary Draw batch | `VICTORY_INDIRECT_BATCH=0` sent via `-More`, `VICTORY_INDIRECT_WINDOW=1` unchanged; mesh batch untouched | ~41 s, `0x887A0006`, frame ~916 | **7.26 GiB** | DRAW ExecuteIndirect, VS `35ae5ac539b11bdb`, PS `ab3e927611ba3404` |

These are GPU device hangs, not proof of system-RAM exhaustion. DRED records the first **unfinished** command, which is not guaranteed to be the original fault. Different shader pairs suggest a shared path, but do not prove a descriptor bug.

Across I9.3 profiles, the renderer also reported a persistent view-heap slot/host-copy mismatch and failed host mirroring for some placed SRVs. Sparse title-view remapping (I8.4), fence-lagged physical-slot reuse (I8.8), and post-descriptor-write map publication (I9.3) remained active. In the real no-batch run the first mismatch was index 65075 at frame 916 (GPU frame completion was not proven), just before device removal.

## I9.4 change, deliberately narrow

- When a **new title index** acquires a sparse physical descriptor (fresh or recycled), **explicitly publish the permanent GPU null mapping** before releasing the allocator's BUSY state. Earlier I9.3 relied on initialization or retirement having left the map entry null; I9.4 enforces that invariant again, even if a stale map value is encountered.
- `descriptor_written` still publishes the actual physical index only after `Create*View` or `CopyDescriptorsSimple` finishes.
- The first host-copy mismatch now includes a read-only snapshot of physical assignment, published upload-buffer map value, null slot, BUSY flag, pending retirement, generation, pool size, and lifetime counters.
- The diagnostics build logs effective **host** `VICTORY_INDIRECT_BATCH` and `VICTORY_INDIRECT_WINDOW` values once, to avoid another invalid experiment. This does **not** prove which GPU command caused the TDR.
- Do **not** alter mesh emulation, shaders, image scaling, game files, DRED method, slot-recycling policy, or 500 MiB watchdog.

The new null store is defense-in-depth; a stale map entry at allocation is a plausible hazard but was **not confirmed** by existing logs. A future stable I9.4 run would not by itself prove the root cause without the corresponding diagnostics.

## Offline validation before any user run

- All `victory-shader` and `victory-gpu` library tests.
- New regression `i94_new_title_assignment_reasserts_null_until_descriptor_write` intentionally starts with a stale published map entry; checks the new allocation is GPU-null, that descriptor publication makes it visible, and that reuse is GPU-null again until rewritten.
- Existing I8.8/I9.3 generation, pending retirement, cancellation and publication tests.
- WARP GPU argument clamp and far-index descriptor tests under the Windows CI job.
- Clippy shaders/GPU including diagnostics, PowerShell 5.1 parser checks.
- Build a diagnostic I9.4 host and package only the host, Agility SDK, scripts, docs, two SHA256 manifests (for the delegated I9.3 launcher and I9.4), no title files, no nested ZIP.

## One bounded user test, **only after green Windows CI**

Use `scripts/i94-one-command-null-remap.ps1 -GameExe <local executable> -LogDir <new dedicated folder>` from the I9.4 Windows artifact. It delegates to the exact I9.3 Safe/512 MiB mesh/120 s/500 MiB RAM-guard launcher profile, then checks the new I9.4 runtime marker. The returned host log still needs DRED + visual review.

No A/B with different rendering options and no automatic rerun after device reset. If the run hangs, preserve only small shareable logs; keep raw GPU captures and game assets local. The maintained I7.8 reference and GitHub source remain untouched.
