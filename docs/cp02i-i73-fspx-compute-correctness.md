# I7.3 — FSPX root-constant layout before further GPU experiments

## Evidence, and work already done

The same 120-second GTX 1080 Ti prologue scene in I7.2 A (I5.8) and B
(packed mesh vertex reads) logged **752 distinct compute shader translation
failures** each, including **450 `FSPX resource of an unknown root type`**.
The remaining 302 belong to unrelated GFX10 translation limitations (address
provenance and computed terms, partial image/buffer writes, unknown buffer
strides, and smaller groups). These are *distinct failure reasons*, not a
count of dropped frames or of slow GPU commands.

Packed vertex reads (I7.2), I7.1 parallel mesh arguments, I7.0 indirect
waves and I6.0 count gating did not establish a repeatable FPS benefit;
do **not** rerun those experiments as substitutes for shader correctness.

The earlier PIX single-frame CSV showed approximately 32.5 ms in GPU
dispatches, 23.9 ms in draws and 14.3 ms in a single wait out of roughly
74.5 ms of summed EOP durations. Parent ExecuteIndirect rows already include
nested work and must not be double counted. These measurements do not show
which rejected shader or missing pass caused the incomplete scene.

## Root cause and I7.3 change

An `ACCC`/`FSPX` resource record gives the **first** user-data SGPR of a
root-constants parameter (`RootType::Constants`, raw type `0`) but **not the
number of root-constant dwords**. The old reader handled tables, 64-bit root
descriptors and immediate samplers, but rejected constants as unknown, even
though the lowerer supports root constants. The number of user SGPRs is
encoded in `COMPUTE_PGM_RSRC2.USER_SGPR`.

I7.3 sizes root constants to the next metadata parameter that occupies
user SGPRs, or to `USER_SGPR` if they are last. It skips immediate samplers
when finding the boundary, and rejects zero-sized/out-of-range constants.
It does *not* infer layouts for unknown root types, silently substitute
zero constants, skip shaders, or modify draw-command batching. Translations
that succeeded previously retain the same shader-cache version.

This follows the independently measured FSPX fix in
[HAL9000RELOADED/victory-fork commit 4ecaa7a](https://github.com/HAL9000RELOADED/victory-fork/commit/4ecaa7a0ccf35441b9a73e63a5a080c1d46fcf02)
(GPL-3.0), adapted here with synthetic tests and a boundary check.

### Validated without proprietary title data

- Synthetic FSPX where constants are followed by a root descriptor.
- Constants in the final root slot, with immediate sampler metadata after.
- Zero/out-of-range user SGPRs and an unknown root type still fail closed.
- Windows CI additionally runs the full shader test suite, Clippy, launcher
  self-tests and a diagnostic build; the resulting ZIP contains no game assets.

## Hardware test and stopping criteria

**First** obtain the Windows CI ZIP. Then make exactly one guarded I7.3
run with the same I5.8 reference settings (`-MeshBatchArgs`,
`-MeshOutputMB 512`, `-DredFaults`, Safe renderer, *no PIX attach*) and
the same prologue segment. **Do not compare different gameplay scenes.**

Check the shareable logs for (1) FSPX unknown-root count, (2) newly exposed
GFX10/DXIL errors, (3) graphics correctness, (4) FPS/GPU-time samples,
(5) RAM watchdog/exits. A decline in FPS with newly visible correct work is
not enough to label the change a performance regression; it may be a
correctness improvement, requiring separate profiling.

The 302 other GFX10 failures are intentionally **not** addressed by this
patch: fixes to their address/data-flow tracking must have representative
tests before changing the translator. The graphics pipeline `f[57]` and
resource binding remain separate correctness gaps. Never upload a game's
executable, resources, shader binaries, private `.wpix`, or raw ETL.
