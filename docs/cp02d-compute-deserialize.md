# CP-02D: first verified-size offline compute pipeline entry (experimental)

Baseline: `diag-mesh-execute-readback` at
`bec8b7040ed342bcb9704fc5054cb8dc7f9f5cc4`.
Work branch: `diag-cp02d-runtime-pipelines`. No game files are needed.

## Source, provenance, licensing

The compute descriptor layout and FSPX/ACCC reconstruction are adapted
from [Marvisak/VIctory PR #3586](https://github.com/Marvisak/VIctory/pull/3586),
by `kotekompotek`, head
`1960fa53e7759e8cfae8e254b66826af668e7d38` (GPL-3.0).
The local source and the adapted source both carry GPLv3 licenses. This
is a partial adaptation, not an upstream merge or endorsement of that PR.

## Implemented vs not implemented

- Device vtable slot 67 (`0x218`) dispatches to a typed 0x48-byte compute
  descriptor, with root pointer and four 16-byte pointer/length pairs.
- Length-zero pairs are absent even if a non-null pointer is present;
  nonzero lengths are capped at 16 MiB, and invalid pairs fail `E_INVALIDARG`.
- On Windows, the descriptor and each source pair are copied through
  `ReadProcessMemory` rather than unsafely following unmapped game pointers.
- Required kind 0 has seven 32-bit state words, kind 6 contains aligned
  machine code; optional kind 7 metadata must agree with the code length.
- Reconstructed FSPX is packed into a DXBC container with one ACCC part;
  the existing shader cache and normal *lazy* pipeline object are reused.
- COM failure returns an error and clears a writable output pointer; it
  does not fake an object or substitute a graphics shader.

Not implemented: the Xbox graphics descriptor (`f[57]` / `0x1c8`),
serialized pipeline creation, actual GPU dispatch in this path,
root-signature compatibility, and true title PS pairing. The new compute
handler returns a valid *lazy* pipeline: `S_OK` at creation does not imply
that subsequent host translation/PSO construction or dispatch will succeed.

## Tests and exit criteria

The new `deserialize_compute` unit tests exercise the real device slot,
the reconstructed container and native compute program, IR translation,
shader cache sharing, release, negative COM arguments, malformed blobs,
and a Windows-only unreadable pointer.

Required verification before marking this code checkpoint complete:

1. Windows default and diagnostics `cargo test --workspace --locked`.
2. Windows Clippy and aggregate check.
3. Review CI logs to ensure the new tests actually ran, without skip.
4. Capture the final commit and CI URLs here and in the knowledge base.

No new GTX 1080 Ti test is needed until we have a GPU execution case
different from already completed CP-02C.

## Remaining design checks

- f[57] graphics description of 0x108 bytes is only partly understood:
  PR #3586 returns a lazy graphics object without native translated
  shaders, so its `S_OK` must **not** be promoted as renderer support.
- `list.rs::dispatch_mesh_x` currently drops every indirect call. The
  existing `draw.rs::mesh_as_compute_indirect` handles kind-10 command
  signatures, but `DispatchMeshX`'s `x/flags/indirect/payload` ABI must be
  proven before routing memory addresses into that code.
- D3D12 `ExecuteIndirect` argument and count buffers must be in
  `D3D12_RESOURCE_STATE_INDIRECT_ARGUMENT`, with appropriate alignment,
  bounds and root-signature compatibility; see Microsoft Learn.

Rollback: revert this branch's compute-deserializer commit (or return to
`bec8b704...`) without modifying `main`, `a-publier`, or earlier diagnostics.
