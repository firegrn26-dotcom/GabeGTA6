# I8.5 — restore high descriptor-table snapshots under NVIDIA remapping

Status: **experimental; no GTX 1080 Ti test of I8.5 yet**. I7.8 is the
stable reference. Do not retry I8.4 unchanged on the user's Pascal GPU.

## Why I8.4 was rejected

The user's `logs(2).rar` contains two complete A/B directories, not one:

| Local run directory | I7.8 A | I8.4 B |
| --- | --- | --- |
| `I84-AB-20261201-001950` | 120 s, time guard | 39 s sampled; device hung at ~40 s |
| `I84-AB-20261201-002252` | 120 s, time guard | 44 s sampled; device hung at ~45 s |

Both B stderr logs terminate with `0x887A0006` (`DXGI_ERROR_DEVICE_HUNG`),
11 and 15 relay submissions ahead of 90 and 95 lists respectively. DRED
device-removed data is `none`. The lowest free physical RAM observed in
each B is 9.17 and 7.72 GiB: the 500 MiB watchdog did not trigger. Neither
log reports the sparse physical-slot pool exhausted. The three known
Wave64 compute PSOs (`2da4beb386509b77`, `369cbe906ea72764`,
`02384a60fda6f2d0`) still fail in all four logs. I8.4's changed shader
cache led to much higher CPU time during the first 40 seconds; early FPS
samples are not meaningful for a performance claim.

The exact command leading to the GPU hang remains unknown because the A/B
ran DRED faults-only without D3D12 debug and breadcrumbs. We do not claim
that the following regression caused the hang, only that it is real and
has a direct correctness rationale.

## Confirmed table-snapshot regression and correction

Before remapping, the Pascal reference physically mirrors only the first
500,000 console title slots. `TableGroup::needs_snapshot(...)` therefore
creates descriptor tables beyond this boundary afresh for each draw, to
preserve the entries as recorded. I8.4 replaces the physical count with
the virtual console count (1,245,184), inadvertently allowing those same
tables to be read in place. The independent NVIDIA implementation also
documents graphical corruption when high descriptor tables are no longer
snapshotted and restores the snapshot boundary in `HostHeap::fresh_from()`:

https://github.com/CSTCryst/VIctory-Cryst-NVIDIA

I8.5 restores the I7.8 table-snapshot boundary (500,000) only when sparse
remapping is active. The virtual title heap still exposes high individual
views through I8.4's slot map. Normal non-remapped hosts are unchanged.
The shader translator and its I8.4 cache key are unchanged.

## Validation and user trial

Windows CI must pass shader tests, DXIL validation, GPU unit tests,
the synthetic WARP remap test (including the new `fresh_from() = 500000`
assertion), PowerShell 5.1 self-tests, Clippy, and build the diagnostic
executable. These checks do **not** substitute for running the game on
GTX 1080 Ti.

Use the full `scripts/i85-ab-remap-table-snapshots.ps1` A/B runner with the
original I7.8 hash check and a CI-generated I8.5 host SHA manifest. The
script performs two 120-second Safe trials, 500 MiB free-RAM guard every
second and no markers. It refuses to call a GPU-hung or short trial
"complete" even if the underlying old launcher printed that.

Inspect visuals first, then GPU stability and FPS, and retain separate A/B
logs. Do not upload game executables, RPF files or game shader binaries.
If I8.5 also produces DEVICE_HUNG, its mapped high views or GPU lookup
still need targeted isolation; do not claim the problem solved.
