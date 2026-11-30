# I8.0 (I80) — shape-proven descriptor waterfall on Pascal

Base: I7.9 state-evidence tree, itself derived from verified I7.8 `e042552`.

## Source and scope

Imported exactly the `resource.rs` waterfall-shape optimization authored by VIctory-NVIDIA contributors, merged upstream PR [#458](https://github.com/trustno1-coder/VIctory-NVIDIA/pull/458), commit `dad477dba62ad0cdb7692eaa5b867b026b514b12`. The original commit changes only `crates/victory-shader/src/resource.rs` (+346/-1). It was applied as a source patch and retained in a separate experiment, not merged into `main`.

When `Tracer::waterfall` cannot prove a one-block, self-loop descriptor-waterfall, `Tracer::waterfall_shape` may prove it using the console compiler's exact mask/branch/table-load shape. It refuses loops with stores, atomics, mismatched masks or unsafe control flow. The goal is to remove redundant cross-half synchronization on 32-lane NVIDIA hosts **without** skipping shaders or geometry.

Original author reports 149 to 41 barriers in one decal pass and a 2.5–4 ms improvement in some RTX 3090 Ti GPU-bound frames, **not** a measurement or prediction for GTX 1080 Ti. Code integration is not proof of image correctness or FPS gain.

`victory-shader::TRANSLATOR_VERSION` is bumped from 2 to 3. The disk cache otherwise serves translations from the old build unchanged despite new source code (`shader_cache.rs`), which would silently invalidate the experiment. Consequently the first I80 run may compile shaders into a fresh version-3 cache; this is a potential **cold-cache confounder**, not GPU performance. Inspect the cache counters in logs and, if needed, repeat only B after warming before accepting an FPS conclusion. Do not delete the user's old cache to make the comparison.

## A/B on the user's physical GTX 1080 Ti

`scripts/i80-ab-waterfall.ps1` runs two fixed 120-second modes, each with the same I7.5 Safe/Series S/1280x720/MipDrop3 baseline: DRED faults only, 512 MiB mesh output, batched mesh arguments, offline compute fallback, 2048 MiB optional CPU-window budget, 500 MiB free-RAM guard polled every second. CountGate, MeshWave, approximate wave64 fallback, D3D12 debug layer, PIX, WPR, and GPU timestamps are all OFF.

- A: previously tested I7.8 host, reference SHA256 `225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535` (no SendStateRestore).
- B: I80 host with **only the source waterfall change in active defaults** (I7.9 state evidence is opt-in and OFF).

The script validates the reference binary hash, keeps per-run logs separate, and prompts for Enter as usual. Compare same heavy prologue stage, 60–120 s median/mean title-present FPS, GPU ms, draw/dispatch counts, missing PSOs, graphics, RAM, and watchdog reason. A small difference without repeat A2 is inconclusive. Host SHA and screenshots/observed missing geometry matter.

Do not confuse this optimization with a fix for the three refused Wave64 PSOs. Those remain a separate `WaveSize(64)` vs Pascal wave32 problem and require deterministic cross-half readback tests. BVH-disabled drops are also unaffected.
