# CP-02D — WARP count-buffer control experiment

Base: `1056fd2fc1cff7d5863c8e8e388d3f7c9f11ae50`.
Branch: `diag-cp02d-warp-count-control`.

Earlier GPU-generated `ExecuteIndirect` tests on Windows WARP repeatedly
executed a two-group dispatch despite a GPU count-word readback of zero.
An explicit queue fence and newly allocated default UAV buffers did not
eliminate the mismatch; those failures remain recorded and opt-in.

The revised control test uses the **same** 12-byte DISPATCH command signature,
three records at byte offset 16, count word at offset 16 and atomic worker
as the device-local GPU-producer experiment, but fills the args and count
buffers using CPU-mapped **UPLOAD**-heap memory (D3D12 `GENERIC_READ`,
which includes indirect-argument reads). Each count case owns a separate
UPLOAD count resource and a fresh worker hit buffer; this avoids reusing
custom L0 WRITE_BACK memory after a previous GPU read. It executes four
fenced cases:

When `VICTORY_D3D12_DEBUG` is set, the stand-alone `WarpHarness` now
explicitly enables `ID3D12Debug` before device creation; the switch
previously affected a different host harness only.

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

The initial CUSTOM WRITE_BACK control on [CI #46086445222](https://github.com/firegrn26-dotcom/GabeGTA6/actions/runs/46086445222)
failed for `count=1` after `count=0` passed (`0` worker hits, expected `2`).
This is evidence of an issue with that control setup or visibility, **not**
proof that a correct D3D12 UPLOAD control also fails. The revised case must
pass Windows CI independently before it can be reported as verified.

On [CI #46086933745](https://github.com/firegrn26-dotcom/GabeGTA6/actions/runs/46086933745)
the UPLOAD-control process terminated without an assertion/panic with
**exit code 2173** while the previously missing D3D12 debug layer was
explicitly enabled. This does **not** validate the UPLOAD count cases.
The CPU control is therefore retained as a clearly **ignored, opt-in**
reproducer, alongside both unresolved GPU-generated cases. The main
Windows CI continues to require existing confirmed translated PS/mesh,
compute/graphics descriptor, root bounds, ABI input-guard and workspace
regressions; no new indirect count semantics are marked as passing.
