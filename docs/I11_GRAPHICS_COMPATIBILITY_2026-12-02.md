# I11 graphics compatibility: evidence-driven first implementation

Base: I10G 7c03ae63; keep I9.8 07413b17 and I88.2 performance unchanged.

## Physical evidence
I10G Full: black from startup, GPU removal (0x887A0006) near 45 s; 65,536 map writes, no allocation failure, typed null catalog present, snapshot marker absent. Runtime explicitly said earlier same-version shader translations were served. I9.8 No Remap and Stable Base lasted 120 s; latter not verified against the recurring target shader. Earlier global fence gate, individual DRAW skip and batching-off did not fix the remap hang.

## Confirmed source defects addressed
- shader_cache::build hashes host_settings, not translation_fingerprint. Previously host_settings distinguished direct vs flat remap, but not flat vs paged. Paged DXIL now has its own key; old cache remains intact.
- Probe descriptor ABI before translating even with disk caching disabled.
- Dynamic table entries previously published zero stride/address metadata in the paged map. Copy the metadata before publishing and clear it for null/CBV writes. Versioned dynamic CBV retains an owner even if the legacy slot-holds switch is off.
- Per-heap sweep/retention in V2 instead of global marker.
- Add an actual cache-key regression and a WARP real-heap dynamic metadata regression; retain earlier WARP tests.
- Pascal barycentrics was already merged in ancestry and was active in I10G log; do not cherry-pick again.

## Scope and gates
CI must pass before hardware testing. Reference is the safe default; Full is experimental; no target DRAW skip, no global fence gate. 120 s, 500 MiB watchdog, non-admin, one log archive. V2 additionally requires cache ABI, map, snapshot and typed-null markers. PASS_DURATION is not a visual correctness assertion.
No game assets or private captures are included.

Outstanding: full State::bind multi-stage GPU readback, typed texture/UAV catalog validation for all dimensions, lifetime of every dynamic path across actual submissions, ambient/probe correctness, Wave64 rejected PSO, graphics ABI and resource states, mesh attributes and texture formats. No claim these are fixed. Avoid a new full game run until Windows checks and targeted review; no performance merge.

## Additional compatibility and readback

Preserve only explicitly identified RTAS address-only views in the paged metadata even when the D3D12 resource is absent. This maintains the legacy software-BVH address semantics; it is not native ray tracing support. Clear logical metadata on explicit removal and dynamic release, and avoid stale metadata in root raw SRV/UAV slots. Add independent HLSL consumer of the real HostHeap and HostList snapshots: record two lists with different versions of a far title slot, clear the slot before submit, then verify both GPU data and mapped physical indices via readback. This is stronger than allocator-only tests, but still not the complete translated multi-stage State::bind fixture.

### Coherent per-pipeline snapshots

The paged path previously acquired a directory snapshot while preparing each stage. Subsequent stages may publish descriptors, leaving vertex/pixel or mesh-related stages of a single pipeline observing different directory versions. I11 prepares all stages first, then binds a single retained immutable snapshot to every SLOT_STRIDES root parameter. Flat/direct behavior is unchanged. The new one-time log reports compute/graphics and number of root parameters. This change requires hardware confirmation of the normal bind path; the independent HostList readback test is not a full game-pipeline test.
