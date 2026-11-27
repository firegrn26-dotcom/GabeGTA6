# CP-02D/5 — GPU-produced indirect records, count 0/1/N and barriers

Base: `e25cf2c376342a206d07ac0a11e1e24af6d94b4c`. Branch:
`diag-cp02d-gpu-indirect-counts`. Synthetic host D3D12 WARP evidence only.

## Existing coverage retained (do not duplicate)

`crates/victory-gpu/src/indirect.rs` already exercises the clamping shader,
mesh argument slice generation, count buffers with 4,093 inactive garbage
records, stride preservation, budget exhaustion, and batched/windowed
`ExecuteIndirect` on WARP. `diag-cp02d-indirect-warp` separately executes
indirect Dispatch and Draw with translated native GFX10 pixel shading and
graphics readback. Neither test proves that a console title passes compatible
`DispatchMeshX` flags or owns correct graphics root bindings.

## New coverage

`warp_gpu_produced_indirect_arguments_count_zero_one_and_many` compiles a
minimal HLSL 5.1 compute **producer** and a separate worker on Windows WARP.
Unlike the prior test's CPU UPLOAD records, this producer writes three
dispatch argument records into a DEFAULT-heap UAV and writes the count word
into a second DEFAULT-heap UAV:

- Records at nonzero byte offset 16: `[2,1,1]`, `[1,1,1]`, `[3,1,1]`.
- Count word at byte offset 16: `0`, `1`, `3`, then `4` with max count `3`.
- GPU command order: producer Dispatch; explicit UAV ordering; transitions
  UAV → `INDIRECT_ARGUMENT`; worker `ExecuteIndirect` with max `3`; transitions
  `INDIRECT_ARGUMENT` → `COPY_SOURCE`; two GPU readback copies; queue fence.
- Expected atomic hit counts: `0`, `2`, `6`, `6`. The last case verifies the
  max cap. Readback must recover both the producer-written records and the
  exact count word, proving the consumer did not run on CPU-filled arguments.

This is a **source/WARP-host test**. The same scenario has not been run
through the console `dispatch_mesh_x` vtable with title shadow-memory
registration and a live graphics pipeline. No gameplay or GTX 1080 Ti FPS
claim follows from this test.

Mandatory gates: focused CI WARP/D3D12 debug test, complete default and
diagnostics workspace tests, Clippy, Windows diagnostic build and artifact
SHA-256 verification, all pinned to the exact branch commit before closure.
