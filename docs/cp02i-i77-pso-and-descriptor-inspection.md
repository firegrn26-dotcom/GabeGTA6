# I7.7: GTX 1080 Ti refused-PSO and placed-view inspection

## Why this experiment exists

- The previously tested I7.5 and I7.6 prologue runs reported three compute
  PSO failures with `0x80070057`: `02384a60fda6f2d0`,
  `369cbe906ea72764`, `2da4beb386509b77`. The reason is not yet proven.
- Some older `placed unordered texture view not mirrored` warnings were
  mislabeled: the shared fallback branch also handled `Placed(false)` **SRV**
  views. I7.7 labels SRV read failures and UAV write failures separately and
  logs their title/host formats. This changes diagnostics, not resource mapping.
- A block-compressed BC1/BC7 view cannot simply be recreated as a host
  typed UAV. D3D12 resource/view rules must be satisfied; guessing would risk
  silent corruption or device loss. No automatic texture remapping was added.
- The title's descriptor heap exceeds the host's mirrored heap capacity. I7.7
  separately counts **actual host mirror requests** beyond the capacity. Such
  requests are not themselves proof of GPU shader out-of-bounds access.

## Opt-in behavior

`-PsoInspect` enables the pre-device D3D12 debug layer, and, only after one
of the three named compute PSOs has failed, logs translated DXIL header,
root-signature register binding counts, root DWORD count and D3D12 messages.
It runs the local DXIL validator on an **in-memory clone** of the shader.
No DXIL, game assets or `.wpix` captures are saved or uploaded.

`-PsoValidatedRetry` additionally attempts those three failed PSOs a second
time with the validator-signed clone (the exact same root signature). It only
attempts a retry when local validation succeeds; it does not change root
bindings, recompile the shader, or target other hashes. This is **experimental**
and may not improve the picture, FPS or memory, and can cause a GPU hang.

Neither option is enabled by default. Both require the bounded I7.5 reference:
Safe, `-DredFaults -MeshBatchArgs -OfflineComputeFallback -MeshOutputMB 512
-MaxSeconds 120`, without I7.6 or PIX. `-PsoValidatedRetry` requires
`-PsoInspect`. The 500-MiB RAM watchdog is unchanged; save all other work
before testing, as the OS can still freeze between samples.

The D3D12 debug layer has substantial overhead: **never compare its FPS to
an ordinary I7.5/I7.6 run as a performance benchmark**. A/B for the PSO
retry is meaningful only with the debug layer enabled in both runs.

## What to compare after the Windows run

1. Counts of `I7.7 refused compute PSO`, validator acceptance/error, and
   `I7.7 validated DXIL PSO retry succeeded` vs `also refused`.
2. `D3D12 ERROR` messages about root signatures, shader validation or UAVs.
3. Separate `placed shader texture view ... reads return zero` and
   `placed unordered texture view ... writes ... lost`, with both formats.
4. `I7.7 active title descriptor beyond host mirrored slots` counts; do not
   conflate these with the title heap's allocated slot count.
5. Screenshot of the same prologue scene; compare visual completeness against
   I7.5. Only after correctness is established should GPU optimization resume.

Share only the runner-created `I47-shareable-logs.zip`. Do **not** share the
proprietary game executable, shader binaries, raw ETL, or GPU frame captures.
