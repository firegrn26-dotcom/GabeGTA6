# CP-02D — distinguish producer corruption from ExecuteIndirect consumption

Base: `ef09ecc2037f16621d2894f1f17b9875a6a67406`.
Branch: `diag-cp02d-gpu-count-forensics`.

Host Windows WARP runs `46084363413`, `46084811082`, `46085389516`
and `46085889237` established that the first D3D12 GPU-generated
indirect argument sometimes reads back as `4` despite the HLSL producer
writing literal `2`, and that a zero count sometimes executed a
two-group worker command. The tests did correctly read the count buffer;
the root cause is not yet proven. Both tests remain opt-in and have
**not** passed.

This experiment inserts an independent GPU readback before
`ExecuteIndirect`, with transitions to `COPY_SOURCE`, a completed queue
fence, then transitions back to `INDIRECT_ARGUMENT` for the worker.
The diagnostic prints `active`, producer-only records and count, then
performs the existing worker and after-execute readback checks.

It also fixes a validation gap in the stand-alone `WarpHarness`: unlike
`victory-shader`'s harness, it did not directly enable `ID3D12Debug` when
`VICTORY_D3D12_DEBUG=1` was set. The new setup explicitly enables the
debug layer before creating the WARP D3D12 device; missing debug support
fails loudly instead of being mistaken for a validated GPU result.

- **Producer readback already wrong:** investigate translated HLSL
  producer, root UAV registers, resource lifetime and DEFAULT heap.
- **Producer correct but after-execute readback wrong:** investigate
  WARP `ExecuteIndirect` consumption, resource barriers and aliasing.
- **Both correct but hits wrong:** investigate countBuffer semantics,
  worker root binding and synchronization.

The separate Windows workflow intentionally runs the *known failing*
ignored tests using `--ignored` so that red outcomes are collected as
forensic evidence. A red run is **not a regression approval gate** and
does not claim title GPU correctness or gameplay. Do not add the two
opt-in tests to the stable CI gates until the discrepancy is resolved.

## First forensic run — confirmed evidence

[Actions #46086586264](https://github.com/firegrn26-dotcom/GabeGTA6/actions/runs/46086586264)
on commit `f64c8234cf30157c0c9d1ee69e4c8681ba68f239`:

- GPU producer readback **before** `ExecuteIndirect` at `count=1`:
  exact count `1`, records `[2,1,1, 1,1,1, 3,1,1]` (correct).
- After executing the worker, first record read back as `[4,1,1]`,
  not `[2,1,1]` — discrepancy is **after** producer-only readback.
- GPU producer readback **before** `ExecuteIndirect` at `count=0`:
  exact count `0`, all records correct; after execution the worker still
  reported two hits, which contradicts the D3D12 count semantics.
- Both forensic jobs intentionally **FAILED**, with no silent skip.

These observations narrow the problem to the D3D12 ExecuteIndirect
consumer, resource transitions or its WARP/harness interactions; they
do **not** establish a faulty physical NVIDIA driver. The subsequent
commit enables D3D12 debug validation explicitly to reveal misuse, if
any, and must be assessed separately.
