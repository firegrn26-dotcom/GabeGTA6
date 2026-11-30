# CP-02I I7.8 — copy-state restoration, 32-lane compute and descriptor follow-up

## Evidence from I7.7 (2026-11-30)

User's D3D12 debug log from the 120-second Safe prologue run on a GTX 1080 Ti:

| Debug message | Observations | Interpretation |
| --- | ---: | --- |
| ID 622, `WaveSize(64)` exceeds host maximum 32 | 6 | Three rejected compute PSOs, retried once each; validating a DXIL container does not change this hardware limit. |
| ID 646, UAV descriptor bound to an SRV table, parameter 1 | 271 | Mismatched descriptor types, not proof of an absent UAV-to-texture mirror. Need to identify which code path produced the handle before changing binding types. |
| ID 538, root SRV buffer still in `COPY_DEST` | 180 | Missing transition on a buffer that may be read later in the same `ExecuteCommandLists` batch. |
| ID 1378, viewport 1280x720, target 640x360 | 257 | Title's own half-resolution pass may intentionally use different dimensions; no blind viewport scaling. |
| ID 645, unsupported shader-visible descriptor heap sizes | 2 | Host-capability probes; not proof that heaps remained 4M descriptors. |

The rejected compute shader hashes are `02384a60fda6f2d0`, `369cbe906ea72764`, and `2da4beb386509b77`. The images were present in I7.7; translation counts were unchanged from I7.6. FPS in debug runs is not a performance reference.

### Why not remove WaveSize(64)

On this NVIDIA card the maximum wave lane count is 32. Console wave64 programs can exchange data between lanes 0–63, and some use LDS, ballots, and wave-wide synchronization. Replacing the DXIL declaration with 32 would not preserve those semantics. The active upstream `Marvisak/VIctory` PR #189 adds TGSM-backed emulation and uniformity checks, but its testers report that hash `02384a60fda6f2d0` is still rejected by translation as a divergent `v_readfirstlane`. The upstream code also differs substantially from our I7.7 branch; blindly replacing the local emitter would discard our earlier fixes. Revisit it only as a separate shader-only prototype with regression tests.

## I7.8 isolated implementation

`VICTORY_I78_SEND_STATE_RESTORE=1` opts into explicitly restoring resource states at the end of GPU-side copy uploads in `host/send.rs`:

* All touched shadow buffers are explicitly restored to `COMMON`, including those left in `COPY_DEST` by an earlier upcheck. This makes a subsequent root SRV or UAV access eligible for promotion.
* Unlike an explicit `COPY_DEST → NON_PIXEL_SHADER_RESOURCE` transition, this does not leave a persistent SRV state that could invalidate the next frame's upload assumption that buffers start at `COMMON`.
* With the option off, the existing I7.5/I7.7 behavior is unchanged.

Official D3D12 documentation says promotion from `COMMON` to `COPY_DEST` is legal, but there is no implicit decay **between command lists executed in the same `ExecuteCommandLists` call**. A transition is therefore required before an SRV read. It also warns that explicit transitions can be expensive. Accordingly this test checks *both* correctness and GPU time and has an immediate opt-out.

The I7.8 code is a *candidate repair* for ID 538, not a proven fix until a GPU debug run verifies that warning's frequency. It intentionally does not attempt to fix 646/622/1378 together.

## Windows verification

1. `scripts/i47-one-command-1080ti.ps1 -SelfTest` checks the runner and launch-script PowerShell syntax. `scripts/first-boot-1080ti.ps1 -SelfTest` checks I7.8 differs from the reference by exactly one environment flag and retains the watchdog.
2. Use `scripts/i78-ab-send-state.ps1 -GameExe 'C:\path\to\game_scarlett_master.exe'` from **ordinary PowerShell**. It runs two 120-second tests with the same Safe, faults-only DRED, 512-MiB mesh output, batched arguments, and offline-compute fallback settings; B alone enables `-SendStateRestore`.
3. Compare the five-second FPS samples, GPU frame time if present, crashes, image contents, and the number of completed prologue scenes. Keep the local archives `A-I75-reference/I47-shareable-logs.zip` and `B-I78-restore/I47-shareable-logs.zip`.
4. For D3D12 warning counts, a *separate*, non-performance run can add `-PsoInspect -SendStateRestore` to the I7.5 options. Do not combine timing comparisons with this debug-layer run.

No PIX captures, raw ETL or game assets are required for the first A/B. Do not upload any private GPU frame captures or game resources.

## Next isolation, pending I7.8 results

ID 646: track the root-signature parameter index, `host.dynamic` allocation ID and descriptor-kind creation in `root_srv_table`/`root_uav`, without mutating the descriptor kind based on the warning alone. Separately assess whether the same descriptor was reused or rewritten before the binding. Do not conflate a root table type mismatch with UAV texture mirroring.

ID 622: evaluate the upstream TGSM Wave64 emulation with real PSO validation and shader-level tests on a fork isolated from this state experiment. Exact hash `02384a60fda6f2d0` requires a verified divergent-flow solution, not a direct `WaveSize(32)` substitution.
