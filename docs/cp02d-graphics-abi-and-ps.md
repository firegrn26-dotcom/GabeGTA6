# CP-02D/2 — guarded graphics ABI and translated pixel GPU regression

Base: `ceb67764cdb5547eb4c28d5b4a267fa94adc171b` (CP-02D/1,
Windows CI and artifact verified). Experimental branch:
`diag-cp02d-graphics-bindings`. No game files, title executable, or
hardware GTX 1080 Ti run are necessary for these source-only checks.

## Graphics descriptor: validated shape does not mean renderable PSO

`device.rs` vtable f[57] at `0x1c8` now forwards to
`pipeline/deserialize_graphics.rs`. ABI comes from the measured GPLv3
[PR #3586](https://github.com/Marvisak/VIctory/pull/3586), pinned head
`1960fa53e7759e8cfae8e254b66826af668e7d38`. The PR remains an
unmerged, incomplete implementation: it returns an empty lazy object with
no real graphics state or draw output. That behavior was **not** copied.

The adapter checks a 0x108-byte repr(C) structure: root pointer, pairs
`state_a` and `state_b`, and seven stage code/record pairs. `state_a` is
optional with measured tagged sizes 380..420 or 464..520 in 8-byte steps;
`state_b` must be at least 0x50 bytes. Stage code lengths are dword aligned,
at least one stage must be present. Zero-sized pairs are absent. Windows
title memory is read with the existing guarded host reader, and individual
pairs (16 MiB) plus the whole descriptor (32 MiB) have allocation limits.
Only sizes and short content hashes are logged, with exponential rate
limiting of valid calls.

**Semantics:** invalid inputs produce `E_POINTER`, `E_NOINTERFACE`, or
`E_INVALIDARG` as appropriate and clear an available output pointer;
structurally valid descriptions produce **`E_NOTIMPL` and no object**.
Graphics fixed-state blobs, root signature integration, stage interpretation
and real PSO creation remain open. Treating an unrenderable graphics object
as `S_OK` would be worse than an explicit unsupported path.

## Translated Pixel Shader instead of stub PS

`victory-shader/src/emit/mod.rs` now builds a small GFX10 **native pixel
program** that exports constant white to `SV_Target0`. It traverses the
usual native IR -> DXIL translator. The Windows WARP regression then uses
that translated PS in the existing mesh-as-compute -> generated record-reader
VS -> `DrawInstanced` -> GPU readback harness. A pixel **inside** the
triangle must be `[1,1,1,1]`, while a pixel outside must retain the
nonzero clear color `[0.25,0.5,0.75,1]`.

This confirms execution of a *translated native synthetic* PS and the
pipeline linkage, **not** pairing a game-provided PS with a game-provided
mesh stage or fixed-function state. Future tests must use representative
varying inputs, resource bindings, depth/RT state and barycentric A/B.

## Verification gates

- `deserialize_graphics::tests::` on the real device slot: ABI,
  measurements, COM negative cases and invalid memory on Windows.
- `mesh_compute_translated_pixel_executes_and_reads_back_on_warp` with
  D3D12 debug layer, required (not a silently skipped optional test).
- All Windows workspace default/diagnostics tests; both Clippy modes,
  aggregate CI check, packaging and ZIP integrity.
- Only after the tests are **observed green** should a KB checkpoint
  be closed. The graphics host/runtime milestone remains **open**.

Rollback: move back to `diag-cp02d-runtime-pipelines` at `ceb67764`.
Neither `main`, `a-publier`, nor upstream is changed by this branch.
