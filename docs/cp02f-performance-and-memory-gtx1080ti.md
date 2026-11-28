# CP-02F: real-title prologue performance triage on GTX 1080 Ti

Branch: `diag-cp02f-performance-telemetry`, based on the isolated CP-02E
physical first-boot evidence. **No game executable, game archives, local paths
or title-file checksums are stored here.** No original/upstream PR is opened.

## CP-02E second physical run: observed facts (2026-11-28)

The user made room for 18.84 GiB of physical RAM before launch and reused the
unchanged verified 7301238 diagnostic binary/Series S Safe 720p preset. The
user heard voices and audio at the prologue, but saw a gray image. Host-reported
title timing in the heavy stage fell from 30 FPS for menus to roughly
**0.3–3.5 FPS** in the apparent prologue. The visual scene and exact content
are **user observations**, not pixels independently verified by the log.

`memory.csv` (process private bytes and free physical RAM in GiB):

| Elapsed seconds | Private | Free RAM |
| ---: | ---: | ---: |
| 3 | 5.77 | 15.88 |
| 31 | 6.72 | 13.74 |
| 34 | 9.44 | 10.98 |
| 37 | 14.44 | 7.08 |
| 40 | 15.59 | 6.30 |
| 58 | 18.10 | 3.98 |
| 83 | 19.03 | 3.24 |
| 98 | 20.01 | 2.27 |
| 102 | **21.05** | **1.34** |

The 2-GiB protective watchdog deliberately ended this run near 102 seconds,
**not** the configured 360-second cap. That is not evidence of a title crash.
Game title allocations versus host duplication are not yet attributable from
this CSV. The port's own documentation estimates ~35 GiB private memory in a
working world and recommends 64 GiB host RAM; that estimate was measured on a
different PC, not yet reached in this GTX1080Ti run. A Windows page file does
not make physical-RAM pressure harmless or remove paging cost.

Other directly observed title-runtime indicators:

- The host used about 4.8–5.4 GiB of the GPU's 10.3-GiB dedicated budget in
  late-stage samples. The GPU is **not** proven to be the sole performance
  bottleneck; its work also had synchronizing waits.
- `shader translated` info events: 1,194 (compute 139, mesh 297,
  pixel 602, vertex 156); 651 failed compute translations, 352 of them with
  `FSPX resource of an unknown root type`. Event counts may include different
  shaders and do not imply that every successful translation was presented.
- The `f[57]` Xbox offline graphics descriptor path still logs
  `E_NOTIMPL` at a lower-bound threshold of 16,384 calls; fixed graphics state
  and valid title PSO remain unimplemented.
- Late host log: 2.1 FPS / 480.5 ms per frame, with **1,461 dropped
  host-pipeline operations per frame** (913 indirect); another sample showed
  0.3 FPS / 2,858.9 ms per frame and 1,981 dropped operations (1,069 indirect).
  This is missing/incomplete rendering, **not merely lower image quality**.
- The host was periodically idle waiting for the CPU/title to submit work.
  A frame account logged **1,598 ms after present before the next list** and
  approximately 13.4 CPU-seconds across its threads. This is evidence of
  severe CPU/thread-side work, but no per-process CPU-percentage trace was
  collected in this version. GPU-side waits also occurred.
- 20,003 bindless textures remained waiting to upload and 3,324 were passed
  over unmapped in one late summary. A gray screen could involve missing
  graphics pipelines, resource binds, video composition or these pending
  uploads; **the precise cause is unproven**.

## Confirmed source-level performance tradeoff

The CP-02E launcher called `play-1060.ps1 -Safe`. In that script Safe skips the
ordinary faster branch: `VICTORY_THIN=1` (threaded command-list translation),
`VICTORY_JOIN_PARTS=6`, `VICTORY_UPLOAD_AHEAD=1` and two renderer ports,
`VICTORY_PORT_CONSTANTS=1` and `VICTORY_PORT_DESCRIPTORS=1`. This likely
contributes to CPU cost, but no A/B hardware measurement has been made with
those paths on the user's card.

This branch adds **optional** `-Performance` to the first-boot launcher. The
default remains Safe and retains 1280x720, MipDrop3, Series S, 2-GiB free-RAM
watchdog, time limit, and no game assets in GitHub. Both profiles explicitly
keep `VICTORY_UNDER_WIDE=0` and `VICTORY_LAND_ECHO=0` from the tested GPU
fallback. `-Performance` opts into
those faster renderer paths without quietly changing the known-good preset.

Guarded runs now log, every ~3 seconds, `working_set_gb`,
`cpu_total_s` and `cpu_cores_busy` in addition to private/free GiB. The CPU
field is process CPU-time delta divided by elapsed wall-time delta, i.e. an
approximate number of fully busy logical CPU equivalents, **not** a total
system percentage or attribution to one title or GPU thread.

Windows CI's native PowerShell 5.1 `-SelfTest` parses both scripts and checks
that Safe stays the default, Performance is explicit, and the 2-GiB guard is
preserved. WARP/ABI regressions and both build jobs remain mandatory.

## Ordered next checkpoints

1. [ ] **F0 source/Windows CI:** CI 4/4 and Windows build on this exact
   branch SHA, followed by verified artifact checksums.
2. [ ] **F1 safe performance A/B:** one guarded GTX1080Ti `-Performance`
   run, only after F0. Preserve 2-GiB guard; compare same-scene host FPS,
   CPU core equivalents, memory, dropped draws, warning counts and visual
   changes. Any title crashes/device removals invalidate the speed claim.
3. [ ] **F2 real memory budget:** differentiate title private allocations,
   host mirrors, GPU shared usage, texture staging, transient cache and page
   pressure; reduce RAM without sending game files or dropping correctness.
4. [ ] **F3 correctness first:** `f[57]` fixed state and graphics PSO,
   FSPX root constants/heap ABI based on verified declarations, binding and
   video/overlay/depth behavior, then indirect and barriers. Add focused unit
   and Windows WARP cases before hardware checks. A gray screen with high
   FPS is **not** success.
5. [ ] **F4 visuals:** only once title correctness and acceptable speed are
   reproducible, improve resolution, MIP quality, ray tracing and lighting.

`main`, `a-publier`, and the confirmed CP-02C branch are not modified.
