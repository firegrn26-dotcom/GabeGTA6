# CP-02I I5.3 — bounded per-pipeline GPU time totals (GTX 1080 Ti)

Date: 2026-11-29. Experimental branch `diag-cp02i-i53-gpu-aggregate`,
based on the verified I5.2 diagnostic branch. Nothing is merged into
`main`, `a-publier`, or a release, and no title assets are shipped.

## Why a third instrumentation pass is needed

The owner returned a complete 90-second I5.2 run. It ended by the time
limit (not a reported game crash or RAM watchdog event), with 18.08 GiB
private memory at the end and at least 6.78 GiB free physical RAM.
After frame 1026, title Present/s dropped from roughly 25–30 to usually
2.7–6.7. The host GPU queue-busy proxy was generally 99–100% late in
the run; this is not actual shader occupancy or rendered FPS.

I5.2 successfully measured 38,190 GPU command intervals from 1,182
sampled completed host-list recordings. The largest of the reported top
six intervals per telemetry window was only 3.06 ms. The same small
compute and mesh commands repeatedly appeared: for example, compute
`a33242afca01d943` (`dispatch 1x1x1`) appeared 61 times among
the *top six per window*, usually at 2.77–2.81 ms. These are not all
its calls. This cannot identify which shader contributes the largest
**cumulative** GPU time: the missing thousands of shorter intervals
could be responsible for most queue time.

There were 721 unique failed compute translations in the same log (420
unknown FSPX root-resource type), a separate known reason that rendering
remains incomplete. No successful visual frames or speedup are claimed.

## Exactly what I5.3 adds

The existing `-GpuHotspots` / `VICTORY_CARD_HOTSPOTS=1` opt-in path
still selects 1/16 host lists **at creation**, with up to 1,023 timed
operation intervals per selected recording. The same query readback
occurs only on list reset after the ordinary GPU completion fence wait.
No new per-command wait is introduced; none of this is an FPS benchmark.

In each existing telemetry window I5.3 also aggregates every completed
sampled interval by **operation class + shader pipeline**, across all
selected lists that completed in that window. It normalizes dispatch
dimensions and copy addresses, so two dispatch sizes of the same shader
sum into one bucket. It emits the top eight pipeline buckets by **summed
GPU milliseconds**, with call count, largest single interval, and share
of all sampled intervals. The I5.2 single-interval top-six remains for
comparison. Root values, GPU addresses, and render-target addresses
are omitted from the new pipeline summary keys.

To bound diagnostics memory, no more than 1,024 distinct pipeline keys
are tracked per reporting window. If more appear, the additional call
count and time go into an explicitly reported unattributed bucket; that
time is not falsely assigned to a shader. Long lists keep I5.2's
explicitly labelled multi-command tail interval.

**Important limits:** This is summed GPU timestamp time of a 1/16
*list sample*, not a whole-frame cost, GPU utilization, or an estimate
of overall shader occupancy. The proportion of *work* sampled is not
necessarily 1/16, because lists are reused. A timestamp interval can
include barriers, copies or other GPU work between two marked commands.
Repeated high totals are a hypothesis to investigate, not proof of a
shader bug. Short-lived lists not yet reset are absent from the window.

## Windows checks and next owner run

Clippy, default tests, diagnostics tests, the `-SelfTest` PowerShell 5.1
script checks and the I5.3 packaging job must all succeed before testing
on physical hardware. Unit tests verify grouped dispatch dimensions,
per-pipeline sums/maxima, redaction and bounded overflow behavior.

Extract `GabeGTA6-I53-windows.zip` into its own folder. In an ordinary
non-admin PowerShell 5.1 window, substitute the owner's real local
paths and run exactly one bounded Safe/faults-only test:

```powershell
$root = 'C:\path\to\GabeGTA6-I53-windows'
$game = 'D:\path\to\game_scarlett_master.exe'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -SelfTest
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -GameExe "$game" -DredFaults -GpuHotspots -MaxSeconds 90 -LogDir "$root\logs\I53-GpuTotals-Safe"
```

The unchanged 500-MiB/1-second free-RAM watchdog, 4-GiB start gate,
90-second bound, Series S 1280×720, MipDrop 3 and Safe mode still apply.
Do not combine with `-Performance`, `-GpuSpans` or WPR. Keep other work
saved and stop if the GPU hangs: the watchdog does not guarantee OS
safety. Only the generated `I47-shareable-logs.zip` should be uploaded,
never title executables/assets or raw ETL.

## Decision after I5.3

Prioritize repeated high **summed** GPU time, not the six single longest
intervals. Separate compute, mesh-to-compute, draw and copy totals before
choosing an optimization. Avoid disabling work or changing shader
semantics without verifying the generated image and barriers.
