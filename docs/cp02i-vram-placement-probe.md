# CP-02I — GTX 1080 Ti local VRAM vs host-RAM placement

Date: 2026-11-28. Experimental branch: `diag-cp02i-vram-placement-probe`.

## Confirmed CP-02H hardware data

The user ran the CP-02H Windows diagnostic (`57df11c`) on the physical
GTX 1080 Ti. The host binary SHA-256 was
`950C5F4D55E2413549B1D375CC616DCCB94B8A02D87820B7C6A2BBE3FD72CBE6`.
The returned text-log ZIP SHA-256 was
`165878663280f02fcaea207d48f4f63cbf5650db1b3f2e4a471ba42ba5bfb627`.
The watchdog stopped the host at approximately 52 seconds because physical
memory fell below 2 GiB; the last three-second sample reported 0.79 GiB free.
This is **not** a confirmed game exception and is **not** a successful gameplay
or graphics test.

The last detailed CP-02H memory line at 02:21:22 UTC reported:

- Private 19,047 MiB; working set 17,225 MiB; physical free 4,256 MiB
  (before the later 0.79-GiB watchdog sample).
- DXGI LOCAL 5,110 MiB of a 10,339-MiB process budget; NON_LOCAL
  5,938 MiB of a 15,156-MiB process budget. These are DXGI segment metrics,
  not interchangeable with process working set and not additive.
- 5,741 host copies of title memory totaling 3,248 MiB; 1,803 loose
  windows totaling 2,743 MiB; 1,430 MiB of window pages ever copied.
- Those 2,743 MiB of window copies cover only 1,551 MiB of **distinct**
  title memory: 1,192 MiB of overlapping copies, not 1,192 MiB of unique data.
- Among the loose windows, 2,723 MiB are held by descriptor slots and
  2,617 MiB by lists or a pass (sets overlap); 848 MiB were requested by
  unsized root views. These cannot simply be dropped while referenced.
- The Windows memory map classified 4,586 MiB of process heap segments
  (4,523 MiB resident), 7,237 MiB of write-combined buffers/mappings
  (2,144 MiB resident), and 3,747 MiB of other private allocations at
  least 1 MiB (3,695 MiB resident). Categories overlap process counters
  and must **not** be summed to determine private bytes.

For comparison, the earlier CP-02G last detailed sample was private
17,390 MiB, working set 15,755 MiB, LOCAL 5,014 MiB, NON_LOCAL 5,316 MiB;
2,476 MiB of loose windows covered 2,088 MiB of distinct title memory
(388 MiB overlap). The two captures were at different stages of loading:
CP-02H's 1-MiB grid **has not demonstrated a RAM saving**. Its overlapping
copies grew, so it must stay opt-in, not become the normal profile.

## What free VRAM can and cannot do

About 5.2 GiB remained in the **DXGI local budget** at the last sample.
The application can potentially place longer-lived shader-read resources
in `D3D12_HEAP_TYPE_DEFAULT` (dedicated GPU memory) and release CPU upload
staging once GPU fences confirm completion and the title no longer needs a
CPU-side writable/readable copy. Merely making a DEFAULT card-side twin
does **not** reduce host RAM, and may increase VRAM pressure.

The existing `VICTORY_CARD_WINDOWS_MB` path deliberately **retains** its
CPU-side mirror; it is a bandwidth/performance experiment, not RAM offload.
The existing `VICTORY_WINDOWS_BAR_MB` path can avoid that mirror by using
`D3D12_HEAP_TYPE_GPU_UPLOAD`, but only when `GPUUploadHeapSupported` is
reported by `D3D12_FEATURE_D3D12_OPTIONS16`. Support on the user's actual
Pascal/GTX1080Ti system is **not yet known**; never infer it from VRAM size.
The `victory gpu` capability report now prints a fail-closed yes/no/unavailable
line before the title is launched.

## Next experiment prerequisites (not yet implemented or passed)

1. Verify `GPU_UPLOAD` support on actual hardware from the capability line
   in a CI-built Windows diagnostic. If unsupported, do not try BAR mappings.
2. Trace overlapped loose-window creation and test safe reuse of existing
   covering windows against GPU descriptor/list lifetimes. The 1-MiB grid
   alone is not the optimization; overlap and retained references matter.
3. Measure GPU/CPU memory **per comparable scene stage**, without enabling
   heavy `VirtualQuery`/working-set scans in the timed performance baseline.
4. Evaluate local-only buffer placement with explicitly bounded GPU budget,
   correct upload/readback fences, and deterministic WARP tests.
5. Only then consider a GTX1080Ti A/B run with one new archive, verified
   checksums and an unchanged 2-GiB physical-RAM watchdog.

All CP-02H title files remained on the user's PC. Only text diagnostics
were received. No stable branch or original upstream PR is affected.
