# I7.9 — upload-state evidence and targeted debug comparison

## Base and limits

- Parent: `e0425526875463e994e70e89860b6a8bb5845cb4` (I7.8).
- I7.8 physical 120-s A/B on GTX 1080 Ti (2026-11-30): 60–120 s median title-present 2.68 / 2.74 FPS, GPU time 228.9 / 232.1 ms. There is **no demonstrated speedup**.
- B-I78 stderr confirms `0x80070057` for three compute PSOs (`2da4beb386509b77`, `369cbe906ea72764`, `02384a60fda6f2d0`); this change does not repair their Wave64 requirements.
- I7.7 reports 180 COPY_DEST shader-read warnings, but I7.8 did **not** enable the D3D12 debug layer. Disappearance of message #538 is therefore unverified.

## Code change

`crates/victory-gpu/src/host/send.rs` records counters only when `VICTORY_I78_SEND_STATE_RESTORE=1`:

- title-buffer states inspected by the upload recorder;
- queued `COPY_DEST -> COMMON` resource transitions;
- queued `UNORDERED_ACCESS -> COMMON` transitions;
- other known prior states changed to `COMMON`;
- buffers with no known prior state (no explicit transition recorded);
- buffers already in `COMMON` (no transition required).

`host.rs` emits one aggregated `I7.9 upload-state evidence per frame` line per existing logging window, without per-resource flood. The buckets partition the inspected buffers. It adds **no GPU operations or changes to resource-state decisions** beyond I7.8. D3D12 `ResourceBarrier` has no success return value: these counters prove only that the CPU recorded barrier commands, not GPU execution or shader-read correctness.

## Validation

Windows CI runs the shader/GPU unit suites, strict Clippy, existing PowerShell self-tests, diagnostic build, and flat archive packaging. The `i79-ab-state-debug.ps1` orchestration performs two separate **debug-only** runs:

1. A — I7.5 Safe reference, `PsoInspect` enabled, restoration OFF;
2. B — identical reference, `PsoInspect` enabled, restoration ON.

Both retain 1280x720/Series S, 512-MiB mesh output, MeshBatchArgs ON, OfflineComputeFallback ON, DRED faults-only, a 500-MiB physical RAM guard polled once per second, and 120-second test duration. The user starts the prologue with Enter, with no manual frame markers. Logs are separated under `logs\I79-DEBUG-AB-...`.

**Do not compare debug-layer FPS as a performance benchmark.** Compare counts of warning #538 and other categories, exact graphics/pass identifiers when available, and the three refused PSOs. An observed change to warning totals without matching scene timing is only suggestive. A future clean A/B must disable `PsoInspect`/GPU timestamps/PIX/WPR.

## Unresolved

- There is no game-shader binary in the repository. The three Wave64 shader hashes need an independently validated cross-half semantics implementation and deterministic GPU readback before a Pascal gameplay test; simply forcing `WaveSize(32)` or enabling approximate wave-local fallbacks is not an acceptable fix.
- The BVH-disabled skips (~286–288 per frame) are independent of this upload-path experiment.
- The ~200-ms flight/readback waits in B-I78 and ~230-ms per-frame GPU time are measured by different clocks/accounting paths. They require targeted queue/fence attribution before optimization.
