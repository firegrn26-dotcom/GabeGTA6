# I15 — Lighting recovery, first isolated candidate

Base: I14 `7051e14f23cf7178a88dc44be44dfbb858fc6eb9`. Only this branch is changed; I89 and Native are unrelated.

## Evidence from I14 (physical GTX 1080 Ti)
Reference, Recovery, LightOnly reached the prologue and completed the 120 s watchdog interval (last memory sample 119–120 s). User reported poor lighting but no artefacts or audio problems. DeepValidation ended at 69 s with CPU access violation 0xc0000005; D3D12 separately reported invalid COPY_DEST/SRV state. Causation between those events is not established.
Three rejected compute pipelines request WaveSize(64) on a 32-lane host: 2da4beb386509b77 (256 threads), 369cbe906ea72764 (64), 02384a60fda6f2d0 (128). DXIL signing did not fix them. A GI pipeline 39f0e9aeb156a61c is excluded and BVH builder is off. Ambient stand-in is active. The 193 LightOnly rows include scene changes and must not be interpreted as the percentage of the scene lacking illumination.

## Candidate
- Opt-in VICTORY_I15_THREADED_WAVE: after the original lowering produces a still-unusable 64-lane compute program on a 32-lane host, try existing proven uniform constant-edge threading and regular lowering once. Only accept None/32 wave declaration. Do not force WaveSize(32), add approximate fallbacks or widen branches with group barriers. A failed candidate preserves original behavior. New shader source/switch fingerprint separates cache entries. No claim that any specific title shader is now recovered or equivalent.
- StateRestore uses existing I7.8 send-state option in this isolated branch. It restores copied buffers to COMMON before same-batch reads. The earlier #538 may also originate elsewhere; this does not prove a fix.
- No descriptor remap, no GBV/debug layer, no BVH activation, no Ambient/exposure tuning, no changes to I89/Native.
- i15-one-command-lighting.ps1: Suite runs Reference (I14 Recovery + light measurement), StateRestore, WaveRetry independently; stops on failed duration, CPU exception, GPU failure, missing observations, or wrong profile. Combined is opt-in only after both candidates pass. 120 s each, non-admin, guard 500 MiB. PASS_DURATION is not a visual correctness result. Only text/CSV diagnostics leave the local game; no shader blobs or game assets.

## Acceptance gates
1. Windows Rust shader and GPU unit suites, focused WARP regressions, Clippy, PowerShell selftests; package host and manifest only on success.
2. On physical Pascal, compare target hash PSO refusals, ready/recorded census, CPU errors, light CSV and visual result; preserve I14 if regressions.
3. Before enabling BVH, establish builder stage dependencies and correct resource read/write and wave behavior; isolated replay and bounds tests first. The three PSO failures are not yet proven to be the cause of the missing GI. Restoring true GI and HDR is unfinished.

No game executable, private shader bytes, or SDK dumps are committed.