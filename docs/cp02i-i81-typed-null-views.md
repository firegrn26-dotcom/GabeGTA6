# CP-02I I8.1: typed null views on GTX 1080 Ti

Status: experimental **source implementation**. Windows CI and an in-game
120-second A/B against I7.8 are distinct gates; green CI does not establish a
graphics fix or faster FPS on Pascal.

## Why this follows I8.0

- The I7.8 diagnostic host produces an image on the GTX 1080 Ti. The last
  I7.8 versus I8.0 gameplay comparison did not show a convincing speedup:
  heavy-window median 2.819 versus 2.880 FPS and GPU median 284.6 versus
  286.2 ms. The two builds were evaluated in separate 120-second runs.
- D3D12 diagnostic message **#646** repeatedly reported a resource view kind
  mismatch (SRV/UAV). A descriptor that reads as a null Texture2D SRV cannot
  safely stand in for every shader resource kind. This is a plausible cause
  of missing or broken passes, **not** evidence of an FPS improvement.
- Diagnostic **#538** (a resource read while in COPY_DEST) and **#1378**
  (viewport/render target extent mismatch) are separate issues. I8.1 is not
  intended to fix either. Three compute PSOs still require Wave64 on a
  Wave32-only Pascal host.

## Implementation boundaries

This experiment branches directly from unchanged I7.8. The I7.9 state restore
and I8.0 waterfall lowering were measured separately and are deliberately
excluded so that the A/B has one coherent change.

1. The shader lowering stage records DXIL static table-view properties, and
   `HostShader.table_views` carries them to the host pipeline.
2. The shader cache uses a new translation version and cache format (`VSH3`)
   to reject stale entries lacking these annotations.
3. D3D12 descriptor creation chooses typed null SRVs, UAVs, or CBVs when the
   shader annotates an otherwise empty slot. Unsupported or unannotated kinds
   retain existing behavior.
4. A mirrored static table refuses to overwrite an existing typed null with
   an incompatible type, allowing a fresh per-draw table instead. Existing
   live views remain real views; no GPU resources are intentionally freed.
5. Newly copied dynamic tables use the same annotation data. Their cache key
   includes it to avoid reusing incompatible null descriptor tables.

Sources:

- [VIctory pull request #568](https://github.com/Marvisak/VIctory/pull/568)
  (closed without merging into upstream main after other upstream fixes
  guarded buffer reads through texture descriptors and kept table constants
  in place; this port's incremental effect on our older fork is unknown).
- [Microsoft D3D12 descriptor rules](https://learn.microsoft.com/en-us/windows/win32/direct3d12/descriptors-overview),
  including undefined behavior for incompatible null view types.

## Gates and interpretation

| Gate | Required evidence |
| --- | --- |
| Shader tests | All `victory-shader` library tests pass in Windows CI. |
| GPU tests | All `victory-gpu` library tests pass in Windows CI. |
| All-feature build | Clippy and diagnostic `victory.exe` build succeed. |
| Runner | PowerShell parser/self-tests pass; no game data in CI. |
| Gameplay | A: I7.8 original and B: I8.1, 120 seconds each, Safe mode, same game cache. |
| Memory | Watchdog requires 500 MiB free physical RAM, sampling once per second. |
| Graphics | User confirms image and compares the same prologue section. |
| Diagnostics | Compare #646 counts, other validation errors, crashes, and memory use. |
| Performance | Compare heavy-window median FPS, mean FPS and GPU ms, recording variation. |

The runner is `scripts/i81-ab-typed-nulls.ps1`. It invokes the existing
`i47-one-command-1080ti.ps1` for the two bounded runs, with
`-DredFaults -MeshBatchArgs -MeshOutputMB 512 -OfflineComputeFallback`,
and checks the exact I7.8 reference binary SHA-256. It does not need manual
scene markers. Keep the two shareable log archives; do not upload any game
executable, RPF files, shaders extracted from the title, or assets.

No I8.1 gameplay FPS, visual correctness conclusion, or validation-error
reduction may be recorded until the GTX 1080 Ti logs exist.

## Subsequent isolated experiments (not part of I8.1)

1. Investigate host-copy shader-write/read transitions, informed by
   [upstream #334](https://github.com/Marvisak/VIctory/pull/334), for #538.
   The failed I7.9/I7.8 COPY_DEST restore toggle does not establish that
   transition tracking is useless; the approaches target different paths.
2. For the three observed compute PSO hashes with Wave64 requirements,
   evaluate the distinct [#439](https://github.com/Marvisak/VIctory/pull/439)
   and [#189](https://github.com/Marvisak/VIctory/pull/189) approaches on
   **Wave32 NVIDIA**, keeping shader correctness and performance separate.
3. Audit missing command-list synchronization and existing GPU barriers
   against [upstream #1228](https://github.com/Marvisak/VIctory/pull/1228).
4. Investigate #1378 viewport mismatches only with a targeted capture;
   they are not demonstrated to account for the entire frame cost.

Do not extrapolate AMD or RTX performance results to GTX 1080 Ti.
