# CP-02D/4 — isolated host ExecuteIndirect + translated PS on WARP

Base: `1d8755e28475c5e4a7bdc5c2408eb0b8c200a248`, experimental
branch `diag-cp02d-indirect-warp`. This checkpoint extends the synthetic
GPU harness: no game executable, game shaders or assets are involved.

The earlier readback harness verified a direct mesh-as-compute `Dispatch`,
then a direct `DrawInstanced` with a generated vertex shader. A new opt-in
mode now records D3D12 `ExecuteIndirect` for both operations, with:

- A GPU-visible 28-byte UPLOAD argument buffer kept in `GENERIC_READ` and
  alive through the queue fence.
- A 12-byte `DISPATCH` signature: `[1, 1, 1]` groups at offset 0.
- A 16-byte `DRAW` signature: `[max_primitives*3, 1, 0, 0]` at offset 12.
- The same translated native GFX10 synthetic PS exporting white, generated
  record-reader VS, compute UAV barriers, draw, resource transition and
  independent CPU readback of the vertex records and render-target texels.

The required Windows WARP regression with D3D12 debug layer is
`mesh_compute_translated_pixel_indirect_executes_and_reads_back_on_warp`.
It expects mesh triangle indices `[0,1,2]`, an inside white pixel
`[1,1,1,1]`, and outside clear `[0.25,0.5,0.75,1]`.

**Scope limit:** this test validates the *host* D3D12 indirect command
signatures and GPU execution/readback. It does not exercise a real Xbox
`DispatchMeshX` producer shader, real console graphics descriptor, console
flags/payload, arbitrary count buffer, root descriptor table layout,
resource lifetime across a title frame, or physical GTX 1080 Ti hardware.
All of those remain separate checkpoints. Do not call this game FPS.
