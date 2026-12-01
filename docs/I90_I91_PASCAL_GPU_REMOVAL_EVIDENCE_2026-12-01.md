# Pascal GTA VI: I9.0 evidence and I9.1 DRED isolation

## Input and provenance

- User-supplied `I90-AB-20261201-120129.rar` (2026-12-01), containing the
  **B-I90-title-view-capacity** `game/*.stderr.log`, `*.memory.csv`, preflight,
  GPU capability text, stdout, and `I47-console.log` (six files). Despite the
  user's description of two A/B folders, no A-I78 folder is present inside
  this particular attachment. Do not invent a fresh A comparison.
- Prior I8.9 archive: A-I78 completed 120 s; B-I89 device hung at
  2026-11-30T23:30:42.636Z. That B first logged exhausted physical remap slots
  at 23:30:39.153Z with `pool=237854`.

## Findings from B-I90 (GTX 1080 Ti, FL 12_1, wave32)

1. The I9.0 physical-layout opt-in is confirmed in the host log:
   `identity_until=262144`, `pool=475710`, `dynamic=262144`, while the
   established 500,000-slot per-draw snapshot boundary remains unchanged.
2. No `I8.4 remap host slots exhausted` warning occurred. I8.8 fence-retired
   and reused at least 262,144 old title-view slots (power-of-two counters).
3. DEVICE_HUNG **still occurred** at `2026-12-01T09:04:35.798Z`, HRESULT
   `0x887A0006`. Last memory sample: 60 s, private 18.36 GiB, free physical
   RAM 5.28 GiB. Not a free-RAM-watchdog termination.
4. WindNew compute hash `00167d58cc5a78d7` was first bound at
   `09:04:09.475Z`, 26.32 seconds before device removal. Binding alone
   does not establish that the dispatch hung the GPU; the earlier I8.9
   skip banner never produced a confirmed dropped-dispatch record.
5. After the prologue begins, 5-second host heartbeat samples dropped from
   roughly 30 FPS in earlier loading sequences to 3–4 FPS. These are not
   GPU-only frame times, nor a controlled I8.9 vs I9.0 FPS comparison.
6. User visual observation: no checkerboard trousers or other visible
   artifacts during I9.0 B, lighting and overall picture more faithful than
   the working I7.8 reference, and the crash happens somewhat later.
7. Faults-only DRED logged `device-removed data; none`. This deliberately
   disables automatic breadcrumbs, so it cannot identify the failed command.

## Consequences

- Physical slot exhaustion was a **real I8.9 bug** and no longer appears in
  I9.0; it is **not the only cause** of the repeated GPU hang.
- Do not shrink the 262,144-slot dynamic table reserve: past NVIDIA reports
  show fresh per-draw descriptor exhaustion can remove world geometry.
- Do not assume RTX/AMD speedups reproduce on GTX 1080 Ti; hardware comparison
  is only informative about the 1M-slot descriptor cap.
- I9.1 retains I9.0 rendering and uses opt-in DRED `light` auto-breadcrumbs
  to identify the first unfinished GPU command and associated pipelines.
  Its A arm remains verified I7.8 with faults-only DRED and 120 s duration.
- Keep 500 MiB free-physical-RAM guard every second, 120 s runs, no manual
  markers, no game binaries/assets/shader binaries in artifacts.

## External primary sources

- Microsoft DRED specification: https://microsoft.github.io/DirectX-Specs/d3d/DeviceRemovedExtendedData.html
- NVIDIA dynamic descriptor capacity: https://github.com/Marvisak/VIctory/issues/747
- WindNew compute hang report (not proof on Pascal): https://github.com/Marvisak/VIctory/issues/3330
