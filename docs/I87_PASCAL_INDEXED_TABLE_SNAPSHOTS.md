# I8.7 — root-indexed descriptor table snapshots (Pascal)

Status: **opt-in experimental GPU test; not yet run on GTX 1080 Ti**.
Keep I7.8 as the unchanged reference. Do not treat I8.4–I8.6 as stable.

## Recorded I8.6 evidence, 2026-12-01

User archive: `I86-AB-20261201-011337.rar`, both independent test folders.

| Trial | Samples / result | Minimum free physical RAM | FPS notes |
| --- | --- | --- | --- |
| A-I78-reference | 120 s; scheduled time cutoff | 6.79 GiB | 23 heartbeat windows; median from post-30s windows 3.249 |
| B-I86-identity-low-sparse-high | 40 s memory samples; GPU device hung at approximately 41 s | 7.79 GiB | 7 heartbeat windows; post-30s value 6.10 is *one* transitional window, not a comparable FPS result |

B reports `0x887A0006` and `device-removed data; none`. It had 35
submissions in flight / 177 host lists at device removal. The launcher
did activate `I8.6 low physical slots preserved` with a 237,854-slot
sparse high-index pool. No pool-exhaustion warning was logged. The three
known Wave64 compute hashes still fail `0x80070057` in both arms. RAM
was not the cause of the stop. The user reports Jason's trousers looked
like a multicolour checkerboard shortly before entering the prologue;
this visual symptom is not independently identified in text logs.

## Distinct source-level problem

`TableGroup::needs_snapshot` used the **maximum statically named**
descriptor offset for deciding whether a table overlaps the I7.8
500,000-slot physical in-place boundary. But some translated shaders
use `RootIndexedView`: a descriptor chosen at draw time from a root
constant. That additional offset was ignored. The table could therefore
look safe at bind time even though the draw accesses an entry beyond the
physical identity region. The ordinary `fresh_tables` path already knows
how to copy and lifetime-hold a selected table in dynamic slots; it
was simply not invoked for this boundary-crossing case.

I8.7 uses the same root-constant calculation that `State::tables`
already uses for the snapshot itself, and includes the highest selected
descriptor when checking whether the table requires a snapshot.
The change is in `crates/victory-gpu/src/draw.rs`, with a unit test of
the boundary and overflow behavior. On the non-remapped renderer, the
extra check is not activated (`fresh_from == count`). I8.6 physical
identity for low slots and the high-slot map remain unchanged.

This is a defensible correction but **does not establish why** the GPU
hung: the logs have no DRED auto-breadcrumbs or invalid-command name.
It also cannot prove that the visual checkerboard is this particular
descriptor-table issue rather than a compressed texture, missing
resource, stale table, or shader bug. Microsoft's Direct3D 12 rules
require descriptors used by unfinished GPU work to remain valid.

Relevant first-party evidence and implementations:

* https://learn.microsoft.com/en-us/windows/win32/direct3d12/advanced-use-of-descriptor-tables
* https://github.com/Marvisak/VIctory/pull/3518
* https://github.com/CSTCryst/VIctory-Cryst-NVIDIA (RTX 5060 Ti evidence,
  *not* GTX 1080 Ti evidence; descriptor tables copied per draw)

## Validation and run policy

The `i87-ab-indexed-tables.ps1` runner checks immutable I7.8's host
SHA-256 and this CI artifact's own host SHA-256, runs each arm at most
120 seconds with a 500 MiB free-RAM guard checked every second, and
never retries a GPU hang automatically. No manual scene markers.
The B-arm log must include the I8.7 feature banner, otherwise the runner
rejects the experiment. No game assets or shader binaries are included.

Windows WARP, compiler tests and CI do not demonstrate GTX 1080 Ti
stability, successful graphics repair, or FPS gain. A subsequent game
test is needed to evaluate all three.
