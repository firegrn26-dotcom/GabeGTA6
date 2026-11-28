# CP-02D — reject oversized console root input before constructing a slice

Base: `dab3e5c140b2a90be9c2ed09f0946c79cfdf8193`.
Branch: `diag-cp02d-root-abi-input-guard`.

The bounded `State::set_constants()` guard in `draw.rs` was insufficient
by itself: `list.rs::state::compute_constants` and `graphics_constants`
first called `items(values, count)`, which constructed a borrowed slice
with the caller's unchecked `u32 count`. A huge or overflowing count
could violate Rust slice preconditions even if `State` later rejected it.

`root_words()` now rejects invalid slots, offsets, counts and nonzero
lengths with null pointers **before** `items` is called. Exactly 64 DWORDs
are permitted; offset+count uses `checked_add`. Invalid calls do not alter
the stored root arguments. The targeted Windows-only unit test passes
deliberately dangling pointers with out-of-range dimensions, verifying
that these calls short-circuit without dereferencing them.

This limits dimension-based UB but is **not** a full safe-copy wrapper for
an invalid non-null pointer with valid dimensions. It does not establish
the real title's root signature ABI or translate its shaders.
