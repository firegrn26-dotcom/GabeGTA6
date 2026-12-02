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
