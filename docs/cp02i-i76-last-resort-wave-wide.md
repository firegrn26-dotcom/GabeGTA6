# CP-02I I7.6 — wave-wide translation as an isolated last resort

## Evidence and exact scope

I7.5 made the game's ordinary compute PSO fallback accessible. Its GTX 1080 Ti
log still reported these `CreateComputePipelineState` failures:

| Native compute hash | Independent diagnosis on a 32-lane NVIDIA host |
| --- | --- |
| `369cbe906ea72764` | Particle visibility, 64-thread group; wave-wide lowering may create its PSO |
| `02384a60fda6f2d0` | Relocation/heap shader, 128-thread group; this experiment **cannot** help |
| `2da4beb386509b77` | Alpha transmission prefilter, 256-thread group; this experiment **cannot** help |

The old `0x1c8` graphics and `0x218` compute native offline PSO refusals
are not, by themselves, failed draw/dispatch counts. See
`cp02i-i75-offline-compute-fallback.md` and the independent reconstruction:
https://github.com/Marvisak/VIctory/pull/3163 .

On several other NVIDIA 32-lane cards, a narrow *last-resort* wave-wide retry
created `369cbe906ea72764` after ordinary forms had failed. The upstream
patch and its tests/discussion are:

This is **not** a GTX 1080 Ti result: Pascal has not been tested with this
change. Successful pipeline creation does not prove the shader's output is
correct or that the prologue's frame time will improve.

- https://github.com/DexNom/VIctory/pull/40
- https://github.com/fxceless/victory-fork/issues/75
- https://github.com/fxceless/victory-fork/pull/500 (different LDS-address
  analysis: its first version had a false proof; do not copy blindly)
- https://github.com/fxceless/victory-fork/pull/158 (the early lane-private
  LDS heuristic had unsound cross-lane aliasing; its conservative revision
  restored **none** of the affected shaders)

## Implementation

The original wave-wide retry (`widen`) already exists in the translator.
I7.6 adds `VICTORY_I76_WAVE_WIDE_LAST_RESORT=1`: try `widen` **only after**
all ordinary, deep-skip, exact local-wave, approximate local-wave and
local-any forms fail to produce a compatible host-wave shader. It respects
`VICTORY_WAVE_WIDE=0` and `VICTORY_WAVE_DEEP_SKIPS=0`. It does not change any
successful earlier translation. `widen` refuses group sizes other than one
console wave (64 threads on the affected host).

The default (`VICTORY_I76_WAVE_WIDE_LAST_RESORT` unset) is identical to
I7.5. PowerShell exposes an opt-in `-WaveWideLastResort` switch. Both
launchers pass it through the `-More` environment map: the underlying launch
helper intentionally strips inherited `VICTORY_*` variables. Translator
source and environment-switch values enter the disk shader cache fingerprint;
two modes do not reuse incompatible translations.

The wide form inserts group barriers. A forced version of that form hung a
GPU on another program; this narrower retry avoids programs already handled
by another form, but **cannot guarantee no GPU hang, DRED error or incorrect
pixels**. It is not a performance optimization and does not solve the
multi-wave shaders. A CPU RAM watchdog also cannot prevent a GPU driver hang.

## A/B protocol (I7.5 reference vs I7.6)

Both runs are Safe, 1280×720, Series S, `DRED faults-only`, batched mesh
arguments, 512-MiB mesh output, no PIX/timestamp experiments, 120 seconds,
500-MiB free physical RAM watchdog (1-second polling), and the same game
executable, scene, cache and title choice. `-OfflineComputeFallback` stays
**on in both runs**; I7.6 differs by exactly one environment setting.

The diagnostic launcher checks this with `-SelfTest`. Test only after the
Windows CI job passes. Close other applications and save work before running.
If the screen freezes, Windows reports device removal, or visuals worsen,
stop I7.6 and continue with I7.5.

Compare the following from each run's small `I47-shareable-logs.zip`:

1. Whether `host pipeline shaders=[compute 369cbe906ea72764]` appears and
   the corresponding `host pipeline refused` disappears. Confirm **first bind**
   and actual dispatch before claiming useful recovery.
2. Drop reasons by hash and FPS/GPU time within **matching prologue scenes**.
   A higher draw count or slower frame time can mean more of the missing
   scene is finally rendered; do not compare unmatched frames as benchmarks.
3. Graphical correctness, driver errors, device removal, and the other two
   wave64 hash controls (`02384a60…`, `2da4beb…`).

Never upload a game executable, proprietary shader dump, raw ETL or PIX
`.wpix`. Send only the launcher-produced small safe logs ZIP, and describe
whether scenes actually appeared correctly.
