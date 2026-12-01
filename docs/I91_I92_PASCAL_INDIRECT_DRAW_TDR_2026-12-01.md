# I9.1 DRED evidence and I9.2 targeted indirect-draw correction (2026-12-01)

## Primary evidence, user GTX 1080 Ti

User sent `A-I78-reference(1).rar` and `B-I91-dred-breadcrumbs.rar` separately.
Each contains `I47-console.log`, `*.stdout.log`, `*.stderr.log`,
`*.memory.csv`, the host GPU capability report, and preflight metadata.
Game SHA256: `E95020B2FA4A721DB3DF59FDECF75621730AC559D8835252F6C3B658D5A08993`.

| Field | A-I78 | B-I91 |
|---|---|---|
| Host SHA256 | `225438432A804C1B755264F0C2F4B5928DAE260D21EC7B3BB6DC9596E134B535` | `4AF0976781ABCD3C8E8626CCD856F0E7B6550462541C9F5CD9D8AFA7E3472B8F` |
| Elapsed | 120 s, bounded watchdog exit | ~59 s, GPU device removed |
| Minimum free physical RAM | 4.88 GiB | 4.66 GiB |
| Peak private process memory | 19.47 GiB | 19.61 GiB |
| I5 five-second heartbeat median, windows below 10 FPS | 2.96, 16 samples | 3.41, 5 samples |

The heartbeat medians are **not comparable proof of a performance gain**:
different durations, scene progress, and B has extra DRED work. The user's
earlier I9.0 observations were brighter/sharper lighting and no checkerboard
pants; screenshots/visual correctness cannot be verified from these logs.

In B, `GABEGTA6_I91_DRED_MODE=light` did take effect in the host despite the
outer PowerShell preflight still printing the baseline `DRED faults-only` flag:
`I9.1 DRED auto-breadcrumbs override ON mode="light"`.

`I9.0 expanded title-view pool` was active with `identity_until=262144`,
`pool=475710`, `dynamic=262144`. I8.8 fence-lagged physical slot recycling
reported 262144 reclaimed slots. No `I8.4 remap host slots exhausted` message
appears. These observations exclude the earlier known pool-exhaustion symptom,
not every possible descriptor-lifetime issue. No DRED page-fault address was
reported. Free-RAM guard did not fire.

At `2026-12-01T09:39:35.327Z`, `victory_gpu::host` logged
`0x887A0006 DXGI_ERROR_DEVICE_HUNG` after one submission ahead of two lists.
The DRED auto-breadcrumb report identified **host list 526**: 85 of 115
operations had completed, with the first incomplete operation at zero-based
index **85** (op 5, D3D12 `EXECUTEINDIRECT`). This was an ordinary indirect
DRAW, `kind=0`, `max=1`, list indirect execution #39:

- Vertex pipeline hash `b33a788ba3adc9bf`;
- Pixel pipeline hash `0fc6cbeb2f7104f6`;
- Root user-word #8 `0xa04900` points to title view slots `328264..328269`.
  The DRED snapshot reports alternating null and filled slots; this alone
  does **not** prove misuse because descriptors may be optional or have been
  rewritten between record and removal.
- Adjacent completed indirect DRAW #38 was vertex `7046d635e0a3ea4b`,
  pixel `37849edc52ccf0e0`.
- DRED listed commands 47..110 between barriers. Because GPU work is
  pipelined, the first incomplete draw is a **localization clue**, not
  conclusive proof the shader itself contains the bug.

Both A and B still reject three known compute pipelines with `0x80070057`:
`2da4beb386509b77`, `369cbe906ea72764`, `02384a60fda6f2d0`.
Those Wave64-on-Wave32 translation issues are separate outstanding graphics
work and were not fixed by I9.1 or I9.2.

The previous WindNew compute hash `00167d58cc5a78d7` was a timing suspect,
but it is **not** the incomplete DRED command. Do not remove wind/shadow or
lighting passes based only on that earlier correlation.

## I9.2 experiment (implemented, **not yet measured on Pascal**)

`GABEGTA6_I92_SERIAL_SUSPECT_DRAW=1` is deliberately opt-in and applies
only to indirect `kind=0` when the host pipeline name is exactly
`[vertex b33a788ba3adc9bf, pixel 0fc6cbeb2f7104f6]`.

This changes *how one argument is prepared*, not which title shaders or
draws run. It ends the current shared argument batch and runs the existing
GPU `indirect::bound` clamp for that draw. The clamp inserts UAV barriers,
transitions the scratch buffer to and from UAV and indirect-argument read
states, and then `ExecuteIndirect` runs as before. Other pipelines keep
their existing batching. This tests whether shared argument-table reuse,
visibility of writes, or missing per-draw synchronization causes the hang.
It **will not** cure an invalid shader, descriptor mapping, or unrelated GPU
workload; if the next run still hangs, retain DRED and move to those hypotheses.

Do not silently enable this globally until the user's GTX 1080 Ti verifies
120 seconds, the visual result and progress against the I7.8 baseline.
I9.1's two already-recorded arms are retained as the comparison: the I9.2
runner performs **one B arm** so a known-to-hang I9.1 run cannot reset the GPU
before the new experiment. The same 500 MiB / 1 s free RAM guard and
120-second limit remain. Do not publish game executables, RPF files or
shader binaries; no nested ZIP artifacts.

## Primary documentation

- Microsoft `ExecuteIndirect` contract and `INDIRECT_ARGUMENT` state:
  https://learn.microsoft.com/en-us/windows/win32/api/d3d12/nf-d3d12-id3d12graphicscommandlist-executeindirect
- Microsoft DRED enumeration op 5 = `EXECUTEINDIRECT`:
  https://learn.microsoft.com/en-us/windows/win32/api/d3d12/ne-d3d12-d3d12_auto_breadcrumb_op
- Microsoft DRED pipeline caveats:
  https://github.com/microsoft/DirectX-Specs/blob/master/d3d/DeviceRemovedExtendedData.md
