# CP-02D/3 — conservative DispatchMeshX indirect route

Base: `2047ddac9244b13d051565973abc177e7408bdb1` (graphics ABI and
synthetic translated PS experiment). Branch: `diag-cp02d-indirect-mesh`.
This checkpoint is source-only and must not be reported as a GTA VI render.

## Audited implementation

The original `list.rs` state method **discarded** all `DispatchMeshX` calls
with a nonzero indirect address. The existing `State::execute_indirect` and
`State::mesh_as_compute_indirect` already handle an indirect *mesh* kind 10,
12-byte argument records, tracked shadow buffers, bounded/clamped D3D12
command-signature execution, and Pascal GPU compute + generated VS fallback.

Provenance: [Marvisak/VIctory PR #1546](https://github.com/Marvisak/VIctory/pull/1546),
unmerged head `d1892690c821128f770cfc4aaaeed29a4f21d14b` (GPL-3.0).
We independently reviewed the routing and retained its conservative one-record
limit: `execute_indirect(list, (10, 12, 1), indirect, None)`.

Safeguards:

- A zero indirect address preserves `dispatch_mesh(list, x)`.
- A nonzero address is **not** dereferenced on the CPU. The buffer must be
  tracked by shadow memory, compatible with the bound mesh pipeline, and
  pass the existing clamping and D3D12 argument-buffer path.
- A failed indirect run increments the previously existing dropped-indirect
  counter and warns once; no false success is returned.
- Nonzero console `flags` or `payload` trigger a one-time warning; their
  semantics remain unknown. No new ABI interpretation is invented.
- Direct `dispatch_mesh(x,y,z)` checks its dimension product with
  `checked_mul` to avoid `u32` overflow in a debug build.

## Verification gates and current limits

- Windows-only focused list regression uses a newly created console List6
  object; asserts direct calls do not increment indirect-drop count and
  that an invalid indirect call is counted, never misreported as successful.
- Required Windows CI workspace tests, Clippy, actionlint, and packaging
  must pass on the exact commit before closing this source integration.
- The `dispatch_mesh_x` path is **not yet** validated with a real title
  producer shader, tracked live argument buffer, valid mesh root bindings,
  or GPU readback after an *indirect* dispatch. The synthetic WARP
  mesh-as-compute -> generated VS -> translated PS test exercises a direct
  GPU dispatch, not this new indirect command path.
- The single-record limit and ignored flags/payload are explicit gaps.
  Do not extrapolate this success to a GTA VI boot or real-world FPS.
