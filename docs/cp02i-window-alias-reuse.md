# CP-02I S1 — reuse existing full 4-MiB title windows

Date: 2026-11-28. Experimental branch: `diag-cp02i-window-alias-reuse`.
Parent: `diag-cp02i-vram-placement-probe` at
`b2e18cd98314883b50711ebe6e9152abd35fe6d5` (Windows CI/build green).

## Measured motivation (not an optimization result)

On the physical GTX 1080 Ti, CP-02H `VICTORY_WINDOW_KB=1024` ended under
the 2-GiB-free RAM watchdog at about 52 seconds. Its last detailed GPU
memory line found 2,743 MiB of loose title windows covering only 1,551 MiB
of distinct title addresses: about 1,192 MiB was copied under overlapping
window ranges. The 4-MiB CP-02G diagnostic at a *different loading phase*
found 2,476 MiB of windows covering 2,088 MiB: 388 MiB overlap.
Those measurements do **not** isolate how much the patch can save.

## Implementation, correctness rules and scope

- **Disabled by default.** No change to the normal 4-MiB grid; reuse is
  relevant only to an explicit smaller sized-window grid (such as CP-02H).
- If a new *sized* `shadow::find` request wants a smaller grid-aligned key,
  and an already-existing complete 4-MiB-cell copy contains its range,
  reuse that exact `Arc<Shadow>` and GPU resource. Bind its smaller key as a
  **persistent alias**, so future descriptor refreshes find the *same*
  resource regardless of other windows added later.
- **Never alias an unsized root view.** Its shader may read to the end of
  the 4-MiB cell, not just one byte. Do not reuse a small copy in its place.
- `find_any` retains its pre-existing independent holder policy for direct
  draw/index/indirect asks. No changes to shader ABI or resource barriers.
- `let_go_idle` counts internal alias references separately from in-flight
  command-list references; only unreferenced groups are eligible, and every
  alias key of a retired resource is removed atomically under the table lock.
  A separate *live* alias count returns to zero when aliases are retired;
  both idle sweeps and in-place invalidations then use the original low-CPU
  path. Cumulative telemetry remains unchanged.
- Invalidation of any part of an in-place title window removes all its
  alias names and retires that underlying resource only once.
- `window_use`, `windows`, and `spans` count each underlying copy once,
  not once per alias key. The old no-alias cleanup path stays fast.
- An additive diagnostic reports the cumulative number of aliases and
  their nominal sized-window allocation bytes **avoided**. These are
  *estimates*, not a resident RAM saving or a measured FPS improvement.

## Verification gates

1. Unit tests: 1-MiB sized requests reuse full-cell keys; unsized root
   views cannot become aliases; boundary-crossing requests require a full
   range; two keys share one object and external list refs block release.
2. Existing `window_victims` unique-identity and Windows WARP/GPU regression
   suites remain green, including diagnostic features and Clippy.
   The dedicated I2c diagnostic test uses WARP to create the actual full
   `shadow::find` resource, bind two CBVs at the named fine-grid addresses,
   submit both source-offset GPU copies, wait for a fence, and check CPU
   readback values. Its 1-MiB and software-adapter settings live only in the
   isolated Windows CI test process, not in the usual host/game profile.
   A further isolated extension compiles a two-CBV HLSL compute shader,
   binds both alias descriptors in a shader-visible heap, dispatches on
   WARP and verifies both resulting words through an explicit UAV barrier
   and readback. This proves descriptor-table shader consumption, but does
   not yet exercise multiple command lists or a real title shader.
3. Build artifact is checksummed and only then offered for an actual GTX
   1080 Ti A/B experiment; compare two runs at a comparable frame/scene,
   avoid heavy Windows VirtualQuery scans in timed runs, and retain the
   2-GiB physical-RAM guard.

**Not proven:** bytes saved on real hardware, more free physical RAM, lower
CPU usage, any FPS improvement, correct title graphics, or title stability.
The `f[57]` graphics pipeline E_NOTIMPL and failed FSPX translations remain
separate blockers. No title assets are included.
