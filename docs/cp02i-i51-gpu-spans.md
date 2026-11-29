# CP-02I I5.1 — opt-in GPU submission timestamps, GTX 1080 Ti

Date: 2026-11-29. Experimental branch `diag-cp02i-i51-gpu-spans`, based on
verified I5.0 commit `e07ee52d7f152f48e3cb5eaee4590f18b56b9181`.
No change to stable `main`, `a-publier`, title assets, or release workflow.

## Hardware finding that motivates this experiment

Both I5.0 logs from the owner's GTX 1080 Ti were received and analyzed.
With Series S / 1280x720 / MipDrop3 / 2048-MiB window budget / DRED faults
only / 500-MiB free-RAM watchdog at 1 s / no WPR:

| Metric, 90-second run | B Safe (`032835`) | C Performance (`033031`) |
| --- | ---: | ---: |
| Title Presents per second, last ten 5-s windows | 4.536 | 4.545 |
| Process private at 90 s | 18.16 GiB | 17.99 GiB |
| Lowest free physical RAM | 7.69 GiB | 7.53 GiB |
| Late GPU/host wait median | 173.75 ms/frame | 228.35 ms/frame |
| Stop reason | 90-s time limit | 90-s time limit |

Neither run was killed by the memory watchdog or a reported process crash.
The user saw nearly **100% GPU utilization** on starting the prologue. Host
telemetry estimated ~98% GPU queue busy, but that inference does not prove
productive shader execution or correct visual frames. The screen remains gray,
with some pipelines still dropped. `title Present/s` is not rendered FPS.
Performance mode did not improve the heavy-stage Present rate.

## Why this is diagnostic only

`VICTORY_GPU_TIMING` is **not** a comparable frame-rate profiler: setting it
disables asynchronous flights in `host.rs::late_stage` and changes submission
behavior. Do not enable it in the matched title run.

The already implemented `VICTORY_CARD_SPANS=1` uses GPU timestamp queries in
two short D3D12 command lists surrounding each flight submission. Results are
read when the 512-slot ring is reused: **512 submissions late**, so early
five-second lines may have no data, and late windows are shifted relative to
the title's FPS heartbeat. The timestamp commands themselves add overhead.

I5.1 exposes these timestamps through a single `-GpuSpans` flag in the
one-command controller. It requires **Safe + `-DredFaults`, no Performance,
no WPR**; the normal Safe path does not set `VICTORY_CARD_SPANS`.
The same 500-MiB/1-second RAM watchdog, 4-GiB start gate, 90-s runtime,
owner census, 2048-MiB window budget, 720p and shader settings remain.

In addition to existing per-frame stamped working/idle/longest durations,
the periodic line now prints `stamped queue busy XX.X%` or `n/a` if fewer
than two completed stamped intervals were read. This percentage is
`sum(busy GPU timestamps) / (sum(busy) + sum(idle gaps))` within the
observed submission interval. It is **not** Task Manager GPU utilization,
SM/compute occupancy, or proof that valid pictures were drawn. The existing
host idle/flight-wait counters should be kept alongside it.

## Checks before an owner run

1. Windows PowerShell 5.1 controller and first-boot `-SelfTest` pass with no
   game, GPU or admin privileges; tests assert this opt-in changes exactly
   `VICTORY_CARD_SPANS` among launch settings and keeps the watchdog.
2. Rust unit regression verifies zero/one samples produce `n/a`, two
   non-overlapping GPU timestamp spans produce the expected busy fraction,
   invalid spans cannot change the result.
3. Windows default tests, diagnostics tests, Clippy, check and I5.1 ZIP
   package all succeed. Verify download and SHA256 before forwarding the ZIP.

## One owner run **only after** all checks pass

Unzip the verified `GabeGTA6-I51-windows.zip`. In ordinary **non-admin**
Windows PowerShell 5.1 (not WPR, no new software installation):

```powershell
$root = 'C:\path\to\GabeGTA6-I51-windows'
$game = 'D:\my-local-game\game_scarlett_master.exe'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -SelfTest
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -GameExe "$game" -DredFaults -GpuSpans -MaxSeconds 90 -LogDir "$root\logs\I51-GpuSpans-Safe"
```

Those paths are placeholders, **not** the owner's actual paths. Do not run
concurrently with other tests. The existing one-command collector prepares
the shareable log ZIP; never upload game executable/assets or raw ETL.
The 500-MiB guard is **not** a guarantee Windows will remain responsive.
Save work, stop on a GPU timeout or serious artifacts, and allow RAM to
recover after the test. No physical GTX result or speedup is claimed by
building this diagnostic alone.

## Interpretation / next decision

- Timestamp busy near 100% plus a large `GPU wait` is consistent with a
  saturated GPU/queue path; then profile which mesh/compute/graphics passes
  dominate rather than changing CPU limits blindly.
- Low stamped busy while host reports long waits suggests queue dependencies,
  CPU submission gaps or blocked waits; inspect synchronization and readback.
- Results too sparse due to the 512-submission delay are **inconclusive**;
  do not infer GPU utilization from empty timestamp windows.
- Do not tune `VICTORY_LATE_WAIT_LISTS` by guess: source records regressions
  from 256 to 128/64/32 in other runs. Do not skip required GPU passes merely
  to increase title-Present rate.
