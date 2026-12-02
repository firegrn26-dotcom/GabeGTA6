# I13 binding correctness

Base I12 7050932b, test host SHA DDF1AF2B...0506A72. I12 Full reported GPU_OR_HOST_FAILURE, 52s last memory sample, arena exhaustion false, lifetime violation false, no physical descriptor allocation/range miss records. Last arena high-water report reserved 32 MiB (not peak), 1,048,576 fixed writes and 981,397 clears. DRED 0x887A0006, list 779, index 39 op 5 ExecuteIndirect, kind 0 max 1, vertex 167501e87c356551 / pixel 9727fc3c51b2f11c; word 8 title slots 328264..328269. DRED resolves current title records, not necessarily actual snapshot contents. Image black, sound stuttered at prologue. I11 Reference passed 120s. No proven single root cause.

## Changes
- Preserve the exact BoundBuffer selected by make_twinned_bound for new and cached temporary descriptors. V2 preparation uses the bound recording owner for both fresh and reused tables, including selected entries. Do not refresh/write a different registry shadow for a refused buffer view.
- Include root-indexed-only groups in TablePlan; materialize selected known indices below the snapshot boundary in the direct path. Match wrapping 32-bit arithmetic. No global shader skip.
- Invalid required V2 snapshot span explicitly rejects the bind rather than falling through to an unprepared table. Legacy fallback retained.
- FreshFrom defaults to 262144 for I13 experiment (vs 500000 in I12); configurable 262144..500000. This covers the DRED range. It is not proof of a fault in those slots. Increased temporary-slot demand is possible.
- Keep I12 compact arena, dynamic split, persistent reservation, heap retention, I11 ABI, 128MiB default, 384000 dynamic slots, 512MiB mesh, 120s, 500MiB watchdog. No changes to shader cache ABI or separate performance branch.
- Regression tests: indexed-only plan and wrapping arithmetic; real WARP SRV/UAV owner identity with unchanged records and registry replacement, copied CPU descriptor included. Existing WARP tests retained.
- Remaining: full graphics pass correctness, GPU based validation, indirect argument/read state audits, three failed compute PSOs, light probes and actual gameplay quality. No guarantee that the two binding defects explain the hang.

## Additional I13 gates
- Record the actual retained paged root (not current title heap) for four historical DRED pairs at power-of-two occurrences through 256. Trace declared and draw-evaluable indexed entries, original/actual logical indices, physical index and metadata; not proof of actual per-lane shader accesses.
- Ambient stand-in gets resource description from its own dynamic descriptor's retained resource. Probe handles reject missing owners or wrong resource dimensions in V2. No new GPU light probe dispatch enabled.
- Bound indirect source/count/destination by actual D3D12 buffer extents; retain argument clamp and its barriers. I9.2 standalone mode excludes windows as well as batching. No global batch disable.
- Full enables existing structural inspection of the three refused compute PSOs, including a validator check when available, without signing retry or shader rewrite. Inspect profile additionally requests CPU D3D12 debug layer; Validation remains the GPU-based diagnostic profile. Neither is used as a performance baseline.
