# I12 descriptor architecture and lifetime

Base I11 b5099997, host SHA D464117A...115F7F. Reference completed 120s; Full ended at 39s with intentional map arena exhaustion at frame 1007, not a confirmed DRED device hang. Snapshot, cache ABI and compute/graphics bindings were present. Arena grew from 2048 to 32768 blocks in 1.228 seconds (01:48:25.538960Z to 01:48:26.766672Z). No physical allocation miss records. Free RAM 8.52 GB at last sample. Do not retry I11 unchanged.

## Implementation
- Root 512 B, middle 256 B, leaf 4096 B, coalescing buddy allocator in 256B units, unchanged GPU offset ABI. Default pages remain at offsets 0 and 4096. Peak/live/reserved and page class census.
- Full/Validation use preinstalled whole leaves for recording-owned dynamic slots. Their entries are written once before use and cleared only on release; title and partial boundary leaves remain immutable COW. Rewrites detected before physical descriptor copies. Existing State::tables_done V2 retention is preserved.
- Reserve aligned tail for the persistent memory directory (4096 slots); memory.rs uses persistent_dynamic, keeping its map COW. Compact profile isolates compact allocation without split.
- No shader ABI change; I11 cache compatibility retained. No target skip, global fence gate or performance-branch changes.
- Tests: buddy coalescing, 131072 synthetic transient publications with 32768 retained root references in a 64 MiB arena, unchanged live map bytes, title/partial/persistent COW. Existing real HostList WARP GPU readback retained.
- Fixed dynamic pages rely on list ownership and valid in-range shader accesses. Out-of-range dynamic table reads and complete real multi-stage gameplay lifetime remain hardware validation concerns. No unsafe page reuse on exhaustion. 128 MiB default retained; no automatic unbounded arena growth.

## Hardware gate
CI must pass. Reference remains stable control. Full tests split and compact map together. If Full fails, Compact can isolate the new split; do not conclude visual correctness from PASS_DURATION. Watchdog 500 MiB, 120s, 512 MiB mesh. No game assets or private captures.

## Recording ownership and additional test gates
V2 dynamic allocations now retain the actual Arc<HostHeap> until recording completion/drop, not a possibly reused title heap pointer. Root and fresh-table caches identify the host heap generation in V2; the persistent memory directory uses process-unique heap identity. Legacy allocation release behavior retained. CARD_STEPS (optional submission-time CBV rewriting) explicitly uses CPU fills in split mode, because it is incompatible with the write-once guard. New stress test retains 8192 distinct title roots twice and verifies reclamation, plus real GPU readback with two disjoint live dynamic descriptors, re-submission, reset, and exact slot reuse. The GPU readback uses an independent HLSL map consumer and a one-view source table, not full translated State::bind or arbitrary game shader indices.
