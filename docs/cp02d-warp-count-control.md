# CP-02D — WARP count-buffer control experiment

Base: `1056fd2fc1cff7d5863c8e8e388d3f7c9f11ae50`.
Branch: `diag-cp02d-warp-count-control`.

Earlier GPU-generated `ExecuteIndirect` tests on Windows WARP repeatedly
executed a two-group dispatch despite a GPU count-word readback of zero.
An explicit queue fence and newly allocated default UAV buffers did not
eliminate the mismatch; those failures remain recorded and opt-in.

The new control test uses the **same** 12-byte DISPATCH command signature,
three records at byte offset 16, count word at offset 16 and atomic worker
as the device-local GPU-producer experiment, but fills the args and count
buffers using CPU-mapped CUSTOM-heap memory. It explicitly transitions
both buffers from COMMON to INDIRECT_ARGUMENT, waits for the queue, and
executes four fenced cases:

| Count | Max | Expected worker hits |
| --- | --- | --- |
| 0 | 3 | 0 |
| 1 | 3 | 2 |
| 3 | 3 | 6 |
| 4 | 3 | 6 |

If the control passes but the GPU-produced variant fails, the mismatch is
specific to GPU-generated count visibility or default-heap behavior rather
than a generic host command-signature/count-offset misunderstanding.
If the control also fails, investigation of the WARP adapter/harness must
continue. Do not infer a GTX 1080 Ti result or live console dispatch.
