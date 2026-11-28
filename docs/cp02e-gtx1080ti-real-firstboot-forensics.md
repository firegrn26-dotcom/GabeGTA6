# CP-02E E1: physical GTX 1080 Ti first title-boot forensics (2026-11-28)

This is a source-safe analysis of **one observed physical Windows run** of the
experimental host. The user supplied console text and a diagnostic-log archive.
**No game executable, game asset, shader bytecode, user-specific Windows path,
or local game-file hash belongs in this public repository.**

## Test identification and observed progress

- Experimental source: `diag-cp02e-firstboot-gtx1080ti`, Windows diagnostic
  commit `7301238cf24465911d5de09bf22edf7ab6e3c9ad`.
- Windows 11 x64 build 26300, Windows PowerShell 5.1, NVIDIA GeForce GTX 1080 Ti
  (11,107 MiB reported), D3D12 feature level 12_1, shader model 6.8.
- Console profile Xbox Series S; 1280x720 output, render scale 0.5, `-Safe`,
  texture mip-drop 3; bounded launch at most 180 seconds and minimum 2 GiB
  free physical RAM.
- **User visual report:** splash screen and initial menus displayed; then an
  apparent prologue loading screen was visible when the process disappeared.
  Exact menu/frame contents were **not independently captured** in the log.
- **Host log:** title executable mapped and its DLLs/imports resolved (no
  missing imports); title archives including `shaders.rpf`, `levels.rpf`,
  `textures.rpf`, `audio.rpf` opened. A real D3D12 device on GTX 1080 Ti was
  created, graphics frames were presented, host draws and shader translation
  were recorded. A `frame presented` checkpoint reached frame 4,096 at
  00:59:03Z and a first-bind entry mentions frame 5,121 by 00:59:42Z. Those
  are **frame indices, not a measured in-world FPS**.
- **Termination:** launcher reported `free system memory under 2 GiB` and
  force-stopped the process near elapsed 178-180 seconds. The empty exit-code
  field is expected after that watchdog kill, not an executable exit status.
  No fatal game exception or D3D12 device removal was observed in the supplied
  output. This does **not** guarantee the title would continue without memory
  pressure.

## Reproducible memory timeline

`private_gb` is the *host process's private bytes*, `free_gb` is Windows
reported free physical RAM; both are sampled by the launcher approximately
every three seconds. Values are from the user's `*.memory.csv`.

| Seconds | Private GiB | Free physical GiB |
| ---: | ---: | ---: |
| 3 | 5.70 | 8.94 |
| 58 | 6.55 | 7.61 |
| 166 | 6.67 | 7.37 |
| 169 | 6.77 | 7.37 |
| 172 | 8.49 | 4.43 |
| 175 | 11.24 | 2.81 |
| 178 | 14.77 | 1.14 |

At frame 5,120, the host's own residency log reported `physical_free_mib=1288`,
`available_commit_mib=53612`, `buffer_mirror_span_mib=1133`,
`texture_staging_mib=24`, `game_filled_gpu_texture_mib=2006`, and a reduction
in texture prefetch. Approximately 8 GiB of additional process private memory
appeared during the final ~12 seconds. **Hypothesis:** a prologue asset-loading
spike caused the RAM guard to trigger; the screen content and resource identity
were not machine-verified. Existing commit headroom does not imply enough
physical RAM was available.

## Real title graphics evidence and blockers

This is more than a synthetic PSO test, but it remains a partial title boot:

- The log recorded 444 successful `shader translated` lines: 38 compute,
  164 mesh, 199 pixel, 43 vertex. These are log-event counts, not a deduplicated
  inventory of all title shaders or proof that each resulting pipeline drew.
- It recorded **101 failed compute shader translation events**. 45 of those
  reported `an FSPX resource of an unknown root type`; other failures include
  GFX10 addresses with two computed terms, non-root parameter addresses,
  partial image/typed-buffer stores and lane-mask operations. Affected
  dispatches are dropped until those cases are implemented and tested.
- The guarded offline graphics descriptor path (`f[57]`,
  `pipeline/deserialize_graphics.rs`) logged `E_NOTIMPL` at a count threshold
  of **16,384** valid ABI parse calls. This is a lower bound, **not the exact
  final number**. Fixed console state cannot yet be mapped to a host PSO.
- The frame-4,096 queue summary logged a period with `draws=75298`,
  `drawn=75298`, `dispatches=2048`, `dispatched=0`. Queue counters describe
  host scheduling in that period, **not completed or correct in-world draws**;
  compute dispatches without valid host pipelines remain a blocker.
- The host warned that its view heap is capped at 1,000,000 descriptors while
  the title requested 1,245,184; some references beyond the cap are null.
  Other warnings mention unmirrored unordered texture views.

## Checkpoint interpretation

- **E1a COMPLETE:** real physical GTX 1080 Ti title process mapped resources,
  presented frames, and visibly reached splash/menus (user observation).
- **E1b NOT COMPLETE:** no verified rendered prologue world, stable game
  interaction or measured in-world FPS.
- **E1c MEMORY-LIMITED:** launch ended by the diagnostic watchdog, not an
  observed title crash. The RAM spike must be investigated under a guarded
  extended run with more headroom, if available.
- **E2 OPEN:** graphics fixed-state/PSO ABI, compute translation and root
  resources, descriptor cap, genuine mesh dispatches, GPU synchronization.

## Next controlled hardware step (no new binary required)

When the user can close unrelated high-memory applications, keep the same
verified `7301238` bundle, game directory, caches and 2-GiB RAM guard.
Use `-Run -MaxSeconds 360` (six-minute **maximum**, may end earlier). Do not
disable the watchdog, overclock, edit TDR settings, or force the low-memory
threshold below 2 GiB to reach the prologue. If it again stops at low RAM,
retain logs and prioritize host-memory budgeting before repeating. No game
files are to be shared; only the new `cp02e-*` diagnostic logs and an optional
user screenshot can be analyzed. This is a **proposed** test, not completed.
