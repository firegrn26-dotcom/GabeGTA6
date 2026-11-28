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
