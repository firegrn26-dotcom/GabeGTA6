# CP-02D D4d — bounded console state arrays

Experimental branch: `diag-cp02d-list-abi-array-bounds` (based on the
`diag-cp02d-warp-count-control` source safeguards). This change does not
decode a title graphics PSO or establish actual GTA VI rendering.

`list.rs::state::items` converts console-provided pointers and counts into
Rust slices. Before this checkpoint, several callers accepted an arbitrary
`u32` count. In particular, a contiguous render-target handle range could
attempt to allocate billions of entries, or wrap its 128-byte stride.

The new `bounded_items` validates dimensions and non-null inputs **before**
constructing the slice. The ABI handlers reject out-of-bounds state updates,
rather than accepting a truncated or partially updated state:

| ABI input | Maximum D3D12 count | Additional constraint |
| --- | --- | --- |
| Viewports | 16 | Non-null pointer for nonzero count |
| Scissor rectangles | 16 | Non-null pointer for nonzero count |
| Shader-visible descriptor heaps | 2 | One per permitted heap type, validated later |
| Vertex buffers | 32 | `start + count <= 32` without overflow |
| Render targets | 8 | Contiguous `first + 128*(count-1)` cannot overflow |

Reference: Microsoft Learn, *Constants (D3D12.h)* and
*ID3D12GraphicsCommandList::SetDescriptorHeaps*.
The MAX values are **host D3D12 limits**, not proof of unknown console ABI
extensions. Bad input is now rejected with a one-time diagnostic.

The focused unit test
`console_state_arrays_reject_oversized_counts_before_raw_slices`
checks impossible counts against dangling pointers (which must never be
read), boundary values, null arrays, `u32` slot overflow, legal contiguous
handles and `u64` handle overflow. Windows CI runs it explicitly, then
gates all default/diagnostic workspace tests, Clippy and Windows build.

**Residual risk:** these checks do not validate whether a non-null pointer
to otherwise in-range input is mapped/readable. No new real title shader,
PSO or GPU count-buffer behavior is claimed by this checkpoint.
