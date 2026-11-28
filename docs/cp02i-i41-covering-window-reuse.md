# CP-02I I4.1 — opt-in full-coverage title-window sharing

**Hardware outcome:** the 2026-11-28 A/B run confirmed 15 aliases and
60 MiB of cumulative avoided allocations, but **both modes reached the
2-GiB-free system-RAM watchdog**. See
[`cp02i-i41-gtx1080ti-ab-results.md`](cp02i-i41-gtx1080ti-ab-results.md)
for actual measurements, confounding starting RAM, and I4.2 direction.

Date: 2026-11-28. Experimental branch:
`diag-cp02i-i41-covering-window-reuse`.

## Evidence and scope

The actual I4 GTX 1080 Ti A/B watchdog captures found 2,392–2,400 MiB of
loose title-memory windows, of which about 2,380 MiB were held by GPU lists
and 2,276–2,388 MiB by live descriptor slots (the sets overlap). Those copies
covered 2,020–2,024 MiB of distinct title address ranges, leaving
**368–380 MiB of overlap**. Tightening the existing 2-GiB soft budget is
not safe or useful while most windows are GPU-pinned.

This block tries one conservative source-level improvement on the **default
4-MiB window grid only**. When a newly named window is entirely contained
in a previous *actual backing allocation*, the later name points to that
same `Arc<Shadow>`, GPU resource and page-change bookkeeping. The key stays
stable for descriptor refreshes. In particular, an unsized root view must be
covered to the **end of its entire 4-MiB cell**; partial overlap is refused.
All previous I3/I4 behavior is unchanged unless
`VICTORY_I41_COVERING_WINDOWS=1` is explicitly enabled.

The earlier I2e alias cleanup already accounts for all map names per unique
copy before deciding that `Arc::strong_count` reflects an external GPU-list
owner. Reusing that machinery preserves descriptor-held and command-list-held
resources; it does *not* forcibly free any referenced GPU memory, alter fence
retirement, or bypass CPU buffer-page invalidation.

The reported `WINDOW_ALIASES` byte count is **cumulative allocation
avoidance**, not a measured decrease in resident system RAM. Some of the
368–380 MiB overlaps are partial, so no guaranteed saving is predicted.

## Static/CI acceptance

* Exact/fully-enclosing requests share one backing; partial overlap and
  overflow never alias.
* Alias names are retained independently, and external GPU owners prevent
  premature cleanup.
* A Windows WARP shader reads two different addresses through a long window
  and an unsized alias **after both registry keys have been removed**;
  descriptor resources live through the completed GPU fence.
* All prior WARP/parallel mirror/descriptor lifetime regressions still pass;
  Clippy, ordinary and diagnostics workspace tests, PowerShell 5.1 self-test,
  and diagnostic host packaging are green.
* Stable branches, title files and Release workflows are untouched.

## Matched real-hardware run after green CI

Unzip `GabeGTA6-I41-Windows` to a **new** directory and point `$root` to
its `target\diag\victory.exe`. Use the same local `$game` title executable
already verified by the I3/I4 preflight. Run the exact same I4 memory census,
same 2-GiB protection and same I3 2048-MiB soft budget in both modes.
Do **not** enable `-MemoryPolicy` or `-WindowGrid1M` in either run; that
would confound the effect of the I4.1 alias optimization.

```powershell
$root = 'C:\path\to\GabeGTA6-I41-windows'
$game = 'C:\path\to\game_scarlett_master.exe'

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" -SelfTest

# A: same executable, I4.1 sharing off.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 -MemoryDiagnostics `
    -MaxSeconds 90 -LogDir "$root\logs\A-reference"

# B: only the full-cover window alias path differs.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 -MemoryDiagnostics `
    -CoveringWindows -MaxSeconds 90 -LogDir "$root\logs\B-covering"
```

Compare seconds *and* same loading stage. The key measures are private bytes,
working set, free physical RAM, total/loose/pinned window copies, distinct
title ranges, alias reuse counter, page-copy volume, CPU frame time, GPU
LOCAL/NON_LOCAL usage and any D3D12 errors. Also record baseline system RAM
available before each run; the I4 captures began with only ~14 GiB available
on the 32-GiB host. A faster or slower watchdog stop alone cannot establish
memory savings. The script still stops if free RAM falls below 2 GiB.

This experiment deliberately does **not** change texture-cache retention,
GPU list reset conditions, page-mapping lifetimes, or DirectStorage request
budgets. Subsequent work on those areas requires independent ownership and
fence evidence, not forced eviction.
