# I8.4 — bounded NVIDIA shader-visible descriptor remapping

Status: **experimental; no GTX 1080 Ti A/B measurements yet**. This branch
starts from I7.8 `e042552`, not from the unproven I8.3 wave/LDS change.

## Why

In I8.3's A/B, both builds requested 1,245,184 title descriptors. On the
GTX 1080 Ti, D3D12 accepted at most a 1,000,000-descriptor shader-visible
CBV/SRV/UAV heap. The I7.8 reference retained at most 500,000 title
descriptors in place while using the other 499,999 for dynamic tables.
An index the title computes past the mirrored range can therefore read a
null resource, even when the corresponding original title descriptor exists.

The shader translator and host now have a matching **opt-in** mapping:

- The translator preserves the console's source slot index and performs a
  GPU raw-buffer load through a view at **physical host slot zero** to find
  that descriptor's actual slot. Samplers and root views remain unchanged.
- The host keeps a per-title-slot physical allocation. Indices not yet
  assigned map to a permanent null descriptor. Source indices beyond the
  slot-map's 2^21 entries also read null rather than escaping the heap.
- A distinct contiguous `2^18`-descriptor region is reserved for dynamic
  tables, whose source indices retain the title count as their base.
- Physical slots once assigned to a title index are **not recycled** in
  this first 120-second experiment, avoiding aliasing across GPU submissions.
  The allocator refuses extra slots safely when full; do not assume this
  can run indefinitely without proper fence-safe reclamation.
- The lookup changes the shader cache key. The 500-MiB/1-second free-RAM
  watchdog, Safe renderer, and other I7.8 controls remain unchanged.

Activation (by the provided A/B runner only):

`-I84ViewRemap` -> `VICTORY_I84_VIEW_REMAP=1` on the experimental host.
The reference arm omits the switch and uses the original I7.8 executable.

## Testing

1. The Windows CI workflow builds and runs shader tests, host tests, and
   an opt-in WARP validation of actual physical slots above index 1M.
2. The runner `scripts/i84-ab-view-remap.ps1` verifies the original I7.8
   binary hash and the new artifact's SHA256, then runs two 120-second
   Safe profiles, entering the prologue in each with no manual markers.
3. Keep the two log folders and compare visual correctness, compute PSO
   hashes, title-present FPS, GPU-active frame time, resource-copy volume,
   and descriptor-slot exhaustion warnings. Screenshots from the same
   scene may be attached; do **not** upload game executables, RPF files,
   or game shader binaries.

## Limitations

This changes title descriptor addressing, **not** the three rejected
Wave64 compute PSOs or the undecoded graphics PSOs. It does not repair
placed texture SRVs whose source address is zero or implement RT/BVH.
The reservation of dynamic slots differs from I7.8 because the capped
heap must also hold dynamically mapped title descriptors: performance
differences cannot be attributed to the lookup alone without follow-up
isolation. If the 2^18 region starves a draw, or physical title slots
fill up, the design must add safe reclamation and a flexible slot budget.
The original I7.8 reference remains untouched.

Related independent implementations: `CSTCryst/VIctory-Cryst-NVIDIA` (tested
on RTX 5060 Ti, not Pascal) and Marvisak/VIctory issue #3411 (RTX 5090).
