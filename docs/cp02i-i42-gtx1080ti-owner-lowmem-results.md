# CP-02I I4.2 / L500: GTX 1080 Ti real-hardware owner-census results

Date: 2026-11-28. Source: user-provided local diagnostic logs
`I42-owner-logs.zip` and `I42-L500-owner-logs.zip`. No game data has been
uploaded, committed, or required for this analysis. Same local title SHA-256
`E95020B2FA4A721DB3DF59FDECF75621730AC559D8835252F6C3B658D5A08993`,
same Safe Series S/720p/MipDrop 3 profile, same 2048-MiB I3 CPU window budget,
same I4 memory diagnostics and I4.2 owner census. I4.1 covering-window reuse
and I4 early-memory policy both remained **off**. The two executables differed
only in their diagnostic launch/watchdog revision; no renderer lifetime
optimization was being A/B tested.

## The 500-MiB watchdog did not extend the useful loading stage

| Measured in PowerShell memory CSV | 2-GiB watchdog I4.2 | 500-MiB watchdog L500 |
| --- | ---: | ---: |
| First sample (3 s), free physical RAM | 15.35 GiB | 14.35 GiB |
| Last 3/1-s sample | 43 s | 42 s |
| Last process Private Bytes | 19.64 GiB | 20.49 GiB |
| Last process working set | 18.44 GiB | 18.99 GiB |
| Last free physical RAM | 0.50 GiB | 0.37 GiB |
| Sample near 40 s, Private Bytes | 17.69 GiB | 19.29 GiB |
| Sample near 40 s, free physical RAM | 2.10 GiB | 1.25 GiB |

The ordinary watchdog polls every ~3 s: physical RAM crossed the 2-GiB
threshold **between** its 40- and 43-s samples, reaching 0.50 GiB before
the watchdog reacted. L500 polled every ~1 s, and at 42 s it had 0.37 GiB
free, below its 500-MiB trigger. The archives have no launcher console exit
reason, so a watchdog kill is inferred from the samples, not independently
verified by an exit-code report. Both stderr logs have no `ERROR` or panic
message; no title-ready or rendered-frame success was established.

The L500 system started with about **1 GiB less free RAM** at the first 3-s
sample. Different startup conditions and different sampling cadences prohibit
claims that L500 was faster or used 0.85 GiB more due to the change. Merely
lowering the safety floor is not a RAM optimization; repeating L500 risks a
Windows hang and is **not recommended**.

## I4.2 owners at the same ~38-s loading transition

`window_owner_census` deduplicates unique `LOOSE` backing `Arc<Shadow>`
identities. The four disjoint buckets **do** sum to the loose-backing total;
the card-twin and unsized counters are overlapping attributes of those same
backings, not extra RAM. The census is an instantaneous concurrent ownership
approximation, not a per-resource fence lifetime proof.

| Owner group | I4.2 2-GiB guard | L500 |
| --- | ---: | ---: |
| Map-only | 6 / 32 MiB | 29 / 152 MiB |
| External COM only | 3 / 12 MiB | 1 / 4 MiB |
| External Arc only | 19 / 104 MiB | 2 / 12 MiB |
| **Both external COM and Arc** | **548 / 2372 MiB** | **533 / 2296 MiB** |
| Total distinct backing entries | 576 / 2520 MiB | 565 / 2464 MiB |
| Alias map keys | 0 | 0 |
| Backings with card twins (overlap) | 760 MiB | 768 MiB |
| Backings with unsized root views (overlap) | 756 MiB | 796 MiB |
| Unique title bytes covered | 2108 MiB | 2084 MiB |
| Extra overlapping copy bytes | 412 MiB | 380 MiB |
| Global STARTED / FINISHED at census | 4047 / 3997 | 3939 / 3890 |

About **93–94% of loose-backing bytes** had both an observed external COM
and Arc hold at the same late stage. `STARTED - FINISHED` was ~50 globally,
but the counters are **not per backing** and cannot establish which particular
descriptor or list may be released. Do not free those 2.3 GiB on an age or
global-counter heuristic: a recorded-but-not-reset title list or outstanding
GPU read could still consume the buffer. Also, I4.1 full-cover alias logic
was off, so 0 alias map keys here is expected.

The four groups offer at most 32/152 MiB in the map-only class as a
candidate for closer safety review, not evidence of immediately reclaimable
resident physical memory. No aggressive fence or COM changes are justified.

## Important blind spot: no VirtualQuery map during the final growth

The I4 memory map ran at every **second 5-s diagnostic line**. In the last
ordinary map (around 32 s) the baseline had 83,776 regions, 4,098 MiB
committed title-page mappings (1,701 MiB sampled resident), 2,805 MiB
write-combined GPU-shared allocations (526 MiB sampled resident), and
1,095 MiB committed process heap segments (1,082 MiB resident). L500's
nearby map had 115,700 regions, 5,740 MiB mapped title pages (2,893 MiB
resident), 4,882 MiB write-combined allocations (1,123 MiB resident), and
1,224 MiB process heap segments (1,211 MiB resident).

The subsequent **~38-s** lightweight category lines showed process
Private Bytes of **17,593 MiB** (reference) and **18,430 MiB** (L500),
with ~2.5 GiB of unique loose windows. But the detailed VirtualQuery
breakdown was already stale and did not capture the 5–8 GiB burst between
~32 and ~38 seconds. In particular, the roughly 3,977 MiB *reserved*
title-page pool had 0 MiB resident in earlier maps; never count it as a
separate 4-GiB resident allocation. GPU-local saturation is not established.

These are partially overlapping measurements from different instruments.
Do **not** add title window, VirtualQuery or GPU residency counts to process
Private Bytes. The next actionable measurement is an event-triggered
VirtualQuery and category/owner snapshot at the pressure transition itself,
while retaining the 2-GiB guard.

## Decision / next checkpoint

1. Revert real-hardware tests to the **2-GiB free RAM watchdog**; do not
   repeat L500. It supplied no extra late owner-census interval.
2. I4.3 opt-in: one extra non-mutating VirtualQuery map when free physical
   RAM first falls to <=6 GiB **and** title host Private Bytes reach >=10 GiB.
   The existing 10-s map cadence and 5-s owner/category logging are
   unchanged. An overlapping previous map must never cause two walks.
3. Compare the pressure-triggered map with the owner census at the same
   stage. Find whether mapped title pages, process heaps, write-combined
   shared buffers, host textures, or other private allocations grow most.
4. Only after that choose a **source-level, fence-safe ownership fix** and
   prove it with WARP GPU readback and measured private/RAM savings at the
   same loading milestone. Performance first, graphics later.
