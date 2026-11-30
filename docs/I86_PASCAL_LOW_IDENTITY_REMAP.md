# I8.6 — preserve legacy Pascal physical descriptor indices

Status: **experimental; no game run or visual verification on GTX 1080 Ti yet**.
I7.8 remains the stable reference, unchanged. I8.4 and I8.5 must not be
represented as stable releases.

## The user's I8.5 evidence

Archive `I85-AB-20261201-005019.rar` has one full A/B:

| Trial | Recorded duration | Heavy-scene FPS samples after 30 s | Result |
| --- | --- | --- | --- |
| A-I78-reference | 120 s | Median 3.194 (17 windows) | Time guard, no GPU removal |
| B-I85-remap-fresh-tables | 59 s sampled | Median 2.706 (5 windows) | `0x887A0006` at about 60 s |

The two FPS medians do **not** constitute a matched 120-second comparison;
the B run was cut short. The user reports that I8.5 looked visually better.
That is useful qualitative feedback consistent with restoring high-table
snapshots; there is no screenshot pair for objective verification.

The minimum free physical RAM was 7.05 GiB (A) / 7.01 GiB (B); the crash
was not a 500 MiB watchdog trip. DRED faults-only returned `device-removed
data; none`. No I8.4 physical-pool-exhaustion warning was present. Three
compute PSOs still failed with `0x80070057`:
`2da4beb386509b77`, `369cbe906ea72764`, `02384a60fda6f2d0`.
The last reported frame also spent hundreds of milliseconds on GPU/CPU
data synchronization. No logged command identifies the exact trigger of
the device hang. Three recorded GPU hangs across I8.4/I8.5 make further
experiments high-risk until a targeted fix is established.

## Narrow architectural change

I8.4 sparsely assigned **every** console title descriptor, including the
first 500,000 entries that the I7.8 Pascal reference already displayed
in place. I8.5 restored per-draw table snapshots at that 500,000 boundary
but still shuffled all lower in-place descriptors. Changing descriptors
unnecessarily expands the differences from the known working host.

The opt-in I8.6 `GABEGTA6_I86_IDENTITY_LOW_SLOTS=1` profile keeps console
indices 1..499,999 at matching physical slots and maps high console
indices starting at physical 500,000. Slot zero is reserved for the GPU
slot-map SRV, so console slot zero is mapped via the high pool. The last
262,144 physical slots remain dynamic, two slots are spill and null. This
leaves 237,854 physical slots for high-index/zero sparse assignments.
Exhaustion returns null with an explicit warning; no slot is recycled
while GPU work is in flight. I8.5's table snapshots remain enabled.

The non-remapped renderer and all prior opt-in modes remain unchanged.
The distinct `GABEGTA6_` prefix is intentional: the standard launcher
discards inherited `VICTORY_*` variables, so using that prefix would
silently disable the experiment. The A/B runner verifies I8.6's identity
layout banner in the actual game stderr before reporting success.
This changes *which physical slots* title descriptors use; it does not
yet guarantee that overlapping descriptor updates are lifetime-safe, or
that `DEVICE_HUNG` cannot recur.

## Validation and run policy

CI validates normal and identity sparse remaps using WARP, standalone
concurrent allocator tests, shader/DXIL tests, GPU unit tests, Clippy and
the PowerShell 5.1 parser. WARP cannot prove correctness of NVIDIA Pascal
shader scheduling or graphics output.

Use the bundled `scripts/i86-ab-identity-low-remap.ps1`: verify both
host SHA-256 files, A=I7.8, B=I8.6, Safe, 120 seconds each, no manual
markers, 500 MiB free-RAM guard every second. If B hangs, the runner
stops and preserves logs with no automatic retry. Share text logs, memory
CSVs and hardware measurements. Never upload game EXE, RPF
or raw game shader binaries.
