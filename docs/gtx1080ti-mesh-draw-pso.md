# GTX 1080 Ti — second-half mesh PSO diagnostic

The previous hardware smoke test (`diag-gtx1080ti-pso`) created **13 of 13** D3D12
compute pipeline states from console mesh shaders on a GTX 1080 Ti. That test
did **not** check the generated graphics pipeline used to draw the compute
stage's triangle records.

This experimental branch adds an independent graphics-PSO check for each mesh
shader when `victory translate ... --pipelines` is run with
`VICTORY_MESH_AS_COMPUTE=1`.

## Checked

1. The console mesh shader translates to compute DXIL.
2. D3D12 accepts its **compute PSO**.
3. The translator generates the actual record-reader vertex shader using
   `mesh_vs`, binding root SRV `SLOT_MESH_OUT`.
4. D3D12 accepts its **vertex + stub-pixel graphics PSO** separately.

The output retains the prior mesh counter (compute PSOs on Pascal) and adds:

```text
mesh draw    N generated vertex+pixel graphics pipelines created (separate from mesh compute pipelines; no draws executed)
```

With `--list` each shader has `mesh draw pipeline created` or a separate
`mesh draw pipeline:` failure. A zero CLI exit code does not guarantee
success for individual shaders; inspect both counts and errors.

A Windows WARP unit test uses a synthetic triangle mesh, creates both
compute and generated graphics PSOs and checks that non-lowered mesh shaders
do not pass the new draw-half check.

## Not yet proven

- GPU dispatch/UAV writes, buffer transitions, draw execution or pixel
  readback on the physical GTX 1080 Ti.
- Real pixel shader and graphics state linkage: the test uses a stub PS.
- Console pipeline deserializer slots 57/67, still `E_NOTIMPL` in this fork.
- GTA VI boot, rendering, or FPS.

Upstream [Marvisak/VIctory PR #3586](https://github.com/Marvisak/VIctory/pull/3586)
reconstructs compute pipelines but its current graphics placeholder drops
draws; it must not be imported into the stable branch unreviewed.

No game files are included. The stable `main`, `a-publier`, `pascal-p029-p032`
and previous `diag-gtx1080ti-pso` branches are unchanged.
