# I9.3 — do not publish uninitialized sparse NVIDIA descriptors

Status: **opt-in experiment; no GTX 1080 Ti game result yet**. Based on
I9.2 `34f39b969e094ffb5b6721985f6efcf527cb36f7` and the user's
B-I92 logs. This branch is not a stable fix until GPU validation.

## Existing evidence and why this differs from I9.2

- I7.8 reference ran 120 seconds without a GPU hang (but rendered much
  slower and with worse picture).
- B-I91 hung at about 59 seconds; DRED first incomplete: ordinary indirect
  DRAW, vertex `b33a788ba3adc9bf`, pixel `0fc6cbeb2f7104f6`,
  title descriptors 328264..328269.
- B-I92 enabled the suspect-only standalone GPU argument clamp (confirmed by
  its runtime marker), yet hung at about 55 seconds. DRED moved to a different
  DRAW: vertex `643bfd75255b460a`, pixel `f174d9d1fbbec89d`,
  title descriptors 328080..328085. This is **not proof** that the new
  shader caused the hang; queued GPU work may have failed earlier.
- No exhausted physical-slot pool, no 500-MiB RAM-guard trip; the old
  Wave64 PSOs still reject. Neither B is a matched 120-second FPS sample.

The I7.8 -> I8.4 source comparison isolates the first new rendering
regression to the descriptor remap and the shader's index lookup, while the
indirect batching mechanism largely predates it. Later I8.5–I9.2 changes
did not produce a stable remapped picture.

## Confirmed source-level ordering hazard

Before I9.3, `I84Remap::title_slot` allocated a physical descriptor and
published it into the GPU-visible raw slot map **before** the caller
finished `Create*View` or `CopyDescriptorsSimple`. A shader running
on the relay queue could therefore resolve a newly assigned title index
to an uninitialized or retired physical descriptor. The map is on a
persistently mapped upload buffer and the physical heap is shader-visible.

This is a defensible *code-level ordering defect*, not proof that the
specific I9.1/I9.2 Pascal TDRs used the unsafe interval.

## Exactly one opt-in change

`GABEGTA6_I93_DEFER_VIEW_MAP_PUBLISH=1`:

1. Reserve the physical slot and keep its shader map entry pointing to
   the permanent null descriptor during construction.
2. After `HostHeap::put` has created or copied the D3D12 descriptor,
   publish the physical slot through the raw map. Direct
   `HostHeap::copy_from` does the same after `CopyDescriptorsSimple`.
3. Recycled slots follow the same rule, so an old physical occupant
   never becomes visible merely because a new title slot reserved it.
4. I8.6 identity-low indices, I8.8 fence-lagged recycling, I9.0
   475,710-slot pool, I9.1 DRED-light, I9.2 suspect-only clamp, D3D12
   shaders, and all non-opt-in profiles stay unchanged.

The old I8.4 tests continue to exercise early-publish compatibility
mode. New unit tests check that an uninitialized title slot remains
mapped to null until the descriptor is written, including a reused
physical slot. WARP coverage runs the real `HostHeap::make_null` D3D12
descriptor-write path with the I9.3 switch enabled, and confirms that
the map becomes visible only after that write.

## Windows CI gate

The I9.3 workflow must pass `victory-shader` and `victory-gpu` tests,
the I9.3 WARP descriptor test, the indirect argument WARP regression,
Clippy, PowerShell 5.1 script parsing, and production diag build.
Do **not** substitute these for Pascal validation.

One artifact folder `GabeGTA6-I93-windows` includes the exe, Agility
SDK, scripts, docs, and SHA256 manifest; no game files, raw title
shaders, RPF files or nested ZIP.

## One user test only, after CI

Run `scripts/i93-one-command-deferred-remap.ps1` on GTX 1080 Ti with
the game EXE path. It preserves I9.2's exact 1280x720 Safe, I3 2048 MiB,
I5.7 512 MiB mesh output, I5.8 mesh batch64, I7.5 fallback,
I8.8 recycle, I9.0 capacity and I9.1 DRED-light controls. Time limit
120 seconds, free physical RAM guard 500 MiB every second. No manual
prologue markers, no automatic retry after `DXGI_ERROR_DEVICE_HUNG`.
Log both the early remap publication marker and the old I9.2 isolation
marker; compare the new DRED first incomplete command with B-I92.

Pass criteria: image remains at least as faithful as I9.0/I9.2 and
no device removal for the full 120 seconds. If still hung, do not claim
publication was the root cause: audit in-flight **descriptor rewrites**
and indirect producer/consumer synchronization next. Do not retry I9.2.

Primary source: https://github.com/firegrn26-dotcom/GabeGTA6
