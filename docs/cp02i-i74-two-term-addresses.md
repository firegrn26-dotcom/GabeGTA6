# I7.4: root-relative address tracing, after the FSPX parser fix

## New evidence from three guarded 120-second runs

Same GTX 1080 Ti, 1280x720, Safe mode, I5.8 batched mesh arguments,
512-MiB mesh output, faults-only DRED, no PIX. Three user runs were compared
by unique shader hash and 5-second telemetry windows; no proprietary shaders
or raw capture data were imported into the source tree.

| Run | Failed compute shader hashes | Passed compute shader hashes | FSPX unknown root | Mean FPS t>=40s | Host GPU ms t>=40s |
| --- | ---: | ---: | ---: | ---: | ---: |
| I5.8 baseline | 752 | 140 | 450 | 7.94 | 86.07 |
| I7.2 packed reads | 752 | 140 | 450 | 7.89 | 86.45 |
| I7.3 FSPX constants | 727 | 165 | 0 | 6.89 | 111.45 |

I7.3 correctly recognized FSPX root constants, but only 25 of the 450
previously rejected compute programs became translatable. Of the other 425:

- 370 now fail `an address with two computed terms`.
- 12 fail partial typed-buffer store, 11 root provenance, 9 partial image
  store, and 23 hit miscellaneous GFX10 limitations.

I7.3 increased GPU work and reduced measured FPS; no visual correction was
reported. A slower GPU after restoring some shaders is not by itself a CPU or
RAM bottleneck. The low FPS should not be treated as solved.

## Narrow I7.4 change

The source's `resource::Tracer::address` previously rejected a root-relative
low address that already had a computed term when a separate SMEM `soffset`
or `global_*` VGPR term was also present. The captured numbers make this the
highest-volume remaining first translation error.

I7.4 retains the original low-address SSA value, its known root pointer and
the separate offset. The DXIL lowerer builds `(low - root) + second_offset`
at the access site and adds only the instruction's immediate separately.
The subtraction retains constants already added to `low` exactly once.
Root constants in dword 0 are no longer misidentified as root pointers.

The patch does *not* globally allow arbitrary multi-term pointer addresses:
if the root cannot be proven, it still fails rather than inventing a host
descriptor. No zero-work gating, new GPU batching, or RAM policy is changed.

Synthetic tests check the known table base, two root-constant indices and
SMEM immediate, plus the case of a constant dword mistaken for a pointer.
Windows CI tests the complete shader library and builds an isolated ZIP.
The approach is informed by upstream [Marvisak/VIctory PR #645](https://github.com/Marvisak/VIctory/pull/645),
but only this narrow address form is implemented; phi/loop induction and
complex carry/SSA cases are not enabled. PR #645 was closed and also notes
high-half-carry edge cases, so those paths must remain fail-closed.

## Hardware retest and stop criteria

Run one *non-admin*, guarded 120-second launch with `-MeshBatchArgs`,
`-MeshOutputMB 512`, `-DredFaults` and no PIX. Verify visually, count unique
compute translation failures by hash, and compare FPS/GPU time after 40s.
If all address errors merely change to another stage or GPU time worsens
without visible correctness, do not promote I7.4 as an optimization.
Keep the game, resource archives, shader binary blobs, raw ETL and private
`.wpix` capture local. Share only the launcher-produced small logs ZIP.
