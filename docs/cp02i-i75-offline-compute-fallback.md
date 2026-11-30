# CP-02I I7.5 — Xbox precompiled compute PSO fallback

## Why this experiment replaces the proposed graphics PSO decoder

The two console device methods at vtable offsets `0x1c8` (graphics) and
`0x218` (compute) retrieve **offline precompiled native PSOs**. A failure is
not necessarily a failed draw. The title can create the graphics PSO through
its ordinary stream description (`0x2b0`) or the compute PSO through its
ordinary description (`0x1f0`). In particular, the reported 16,384
`E_NOTIMPL` responses on `0x1c8` are not evidence by themselves that 16,384
graphics commands were dropped.

Measured upstream behavior for this exact GTA VI title build (1.0.2.1):
https://github.com/Marvisak/VIctory/pull/3163 . That investigation reports
that allowing an offline-native compute PSO to succeed can prevent the title
from using its ordinary compute fallback and can severely increase dropped
draws. Those measurements were made on different hardware/code; they do **not**
predict the magnitude on the GTX 1080 Ti fork.

This fork currently implements `0x218` as a native FSPX reconstruction and
returns a valid, lazy PSO (`S_OK`). I7.5 introduces the single opt-in
environment variable `VICTORY_OFFLINE_COMPUTE_FALLBACK=1`. With it,
`0x218` validates output/IID/descriptor, clears `*out` and returns
`E_NOTIMPL` **before** it reads native shader blobs. The game's normal
compute PSO creation should then run. The existing graphics `0x1c8` behavior,
shader translator, mesh algorithms and resource policies are unchanged.
The default behavior when the flag is absent is **unchanged**.

## Exactly one-variable A/B test

Reference: existing I7.4 Safe + faults-only DRED + batched mesh arguments +
512-MiB mesh output; 120 seconds; no PIX or timestamp instrumentation.

Experimental I7.5: same settings, plus
`-OfflineComputeFallback` passed to `scripts/i47-one-command-1080ti.ps1`.
Both modes use 500 MiB free physical RAM / 1-second watchdog; a watchdog
cannot guarantee protection against Windows freeze or paging.

The following mode appears in preflight and console logs:

```
I7.5 offline compute PSO fallback: True
```

The host log records messages with a power-of-two counter:

```
I7.5 offline compute PSO fallback requested (0x218 E_NOTIMPL) count=...
```

Do not call the test successful merely because 0x218 fails. Compare I7.5
with I7.4 across corresponding prologue time windows:

- Total and unique compute shader translation failures, especially native
  FSPX failures and the ordinary `create_compute_x` fallback results.
- Host overlay `FPS`, `GPU`, `CPU`, `DRAWS`, `DROP` and cache/VRAM use.
- Per-frame dropped-draw fraction, draw count, 5-second FPS/host GPU time
  distributions; separate prologue startup from steady-state windows.
- Visual correctness: still not proved by matching metrics.

If I7.5 is worse or the compute fallback is not invoked, disable the switch.
Never upload game executable, game resources, private shader binaries, raw
ETL, or a PIX `.wpix`. Only share the small `I47-shareable-logs.zip`.
