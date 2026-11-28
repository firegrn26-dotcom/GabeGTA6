# CP-02I I4.8 — two I4.7 GTX 1080 Ti runs and offline heap attribution

Date: 2026-11-29. Parent: `diag-cp02i-i47-one-command-wpr`.
Experimental branch: `diag-cp02i-i48-offline-heap-report`.
Work order: **RAM and boot stability first; graphics later**.

## Actual I4.7 results (not simulated)

The owner supplied two different `I47-shareable-logs.zip` archives,
not duplicates. The archive first-boot stamps identify the two runs:

| Measure | Normal one-command | One-command `-Wpr` |
|---|---:|---:|
| First-boot stamp, local | `20261129-010459` | `20261129-010844` |
| Host SHA256 | `855A7845EFEF44143DBDC7914FCB422FDA0B619C99D7631D1E4621CE3FA75F77` | same |
| Last CSV sample since launch | 56 s | 67 s |
| Process private bytes at last sample | 25.09 GiB | 23.09 GiB |
| Working set at last sample | 23.35 GiB | 21.83 GiB |
| Free physical RAM at last sample | **0.02 GiB** (~20 MiB) | **0.33 GiB** (~338 MiB) |
| Game exit reason from console | watchdog-killed, free RAM below 500 MiB | same |
| WPR / heap ETL | Not requested | WPR started before game, ETL saved |

On the normal run, private memory held near 6.56 GiB from t~9 to t24,
reached 7.10 GiB at t31, **14.36 GiB at t35**, 19.26 GiB at t40,
and 25.09 GiB at t56. With WPR overhead, it was near 6.3–6.7 GiB
through t35, reached 10.76 GiB at t43, **14.82 GiB at t45**,
and 23.09 GiB at t67. These are **not frame-time- or boot-time-matched
A/B benchmarks**; tracing overhead and prior system loads differ.
Neither test demonstrates lower memory consumption. The 500-MiB free-RAM
watchdog is a *sampling-based stop request*, not a per-process allocation
cap or a guarantee of Windows safety. Free memory fell below the threshold
between 1-second polls in both runs.

### Memory-map evidence during the growth

Memory maps are periodic **snapshots before termination**, not exact
measurements at the last CSV sample. All figures below are MiB.

| Diagnostic snapshot | Process default-heap segments, private / resident | Guest mapped page views, mapped / resident | Other private >=1 MiB, private / resident | GPU write-combined buffers, mapped / resident |
|---|---:|---:|---:|---:|
| Normal 22:05:21Z, stable | 774 / 765 | 2218 / 571 | 672 / 640 | 2081 / 525 |
| Normal 22:05:31Z, growth begins | 1184 / 1172 | 4938 / 2344 | 702 / 666 | 3982 / 801 |
| Normal 22:05:44Z, heavy pressure | **7638 / 7531** | 5323 / 3702 | **2490 / 2435** | 6344 / 1860 |
| WPR 22:09:18Z, stable | 1003 / 992 | 2388 / 712 | 687 / 660 | 2014 / 395 |
| WPR 22:09:31Z, growth | 2162 / 2135 | 5682 / 4077 | 2307 / 2257 | 6089 / 1456 |
| WPR 22:09:43Z, heavy pressure | **5858 / 5779** | 5492 / 3891 | **2514 / 2454** | 6287 / 1568 |

**Most actionable new finding:** the heuristic default Windows process
heap population rose from roughly 0.75 GiB to **7.64 GiB** during the
normal run, contemporaneous with RAM exhaustion. That is evidence of
substantial native heap allocation/retention, **not evidence of which
library calls `HeapAlloc`** or whether the allocations are temporary,
fragmented or permanently leaked. The Windows page mappings and other
private allocations also expand sharply; an exclusive heap fix alone
may not account for the entire private-memory increase. VirtualQuery
categories and owner counters describe overlapping populations; **do
not sum them as disjoint memory consumers**.

Near pressure in the WPR run, the I4.2 census counted **607 backings /
2628 MiB with both external COM and Arc owners**, plus only small
map-only/COM-only/Arc-only groups. These hold the GPU window copies
until their consumers retire. The I3 2048-MiB budget is an *optional CPU
window policy*, not an overall process memory cap. The Rust heap
diagnostic reported about **1074 MiB** at the same snapshot; it does
not explain the much larger native process heap. The I4 DirectStorage
intermediate census reached 0 MiB at the final samples; this does not
support DirectStorage intermediates as the dominating ongoing source.

## The WPR trace is real and worth analyzing

The I4.7 `-Wpr` console and `I45-trace-summary.txt` agree:

- The game started after WPR recording was ready: **True**.
- Heap recording lasted **55.3 seconds** and then stopped on the
  *recorder's* **below-5-GiB-free-disk safety margin**.
- The **separate game** continued and eventually tripped the owner's
  **500-MiB free-physical-RAM watchdog**.
- `IFEO heap tracing disabled successfully: True`.
- `ETL saved successfully: True`.
- The `I47-recorder-stop.txt` attachment is only the controller's stop
  marker, not the ETL or its allocation-stack report.

Existing ETL, retained **only on the owner's PC**:

```text
C:\Users\FireGreen\Downloads\GabeGTA6-I47-windows\GabeGTA6-I47-windows\logs\I47-20261129-010840\wpr-heap\I45-heap-allocation-stacks.etl
```

The uploaded shareable ZIP **does not contain the ETL**. We cannot
honestly attribute native heap allocations to guest runtime, NVIDIA,
D3D12, CRT, texture staging or another component without using the
allocation call stacks from this ETL. The existing trace covers at least
the initial memory growth; repeating a multi-gigabyte WPR recording is
not justified yet. The recorder's disk check was triggered while running,
not evidence of today's remaining disk space after WPR finalized files.

## I4.8 offline export: one command, zero game runs

The new `scripts/i48-offline-heap-report-1080ti.ps1` **only reads the
existing ETL**, locates Microsoft `xperf.exe` (which may require the
Windows Performance Toolkit), and writes two bounded text reports:

1. Top outstanding heap allocations grouped by module/image.
2. Top outstanding allocations grouped by allocation call stack.

It produces a small ZIP of reports and manifest; it does **not** copy the
raw ETL. It never starts WPR, launches the game, prompts for admin, sets
IFEO flags or modifies the original trace. The script refuses to
overwrite an existing report directory and requires 5 GiB free disk on
the report drive. The owner's installed Xperf requires `-symbols` to aggregate heaps, so the
updated script always enables symbol decoding. Depending on the
configured symbol path, it may contact symbol servers and spend time
and disk space resolving symbols. `-Symbols` is retained as a backward-
compatible no-op switch.

Microsoft's documented Xperf command form is `xperf -i trace.etl -o
report.txt -symbols -a heap -stacks -top 25`; older docs mention `-image`,
but the owner's installed Xperf requires `-images` (plural). Xperf may
process large heap traces slowly, and a newer
Windows Toolkit may report unsupported options or missing stack data;
the resulting text must be inspected before treating it as valid.

```powershell
$root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I48-windows\GabeGTA6-I48-windows'
$etl = 'C:\Users\FireGreen\Downloads\GabeGTA6-I47-windows\GabeGTA6-I47-windows\logs\I47-20261129-010840\wpr-heap\I45-heap-allocation-stacks.etl'

# Safe check, no ETL analysis:
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i48-offline-heap-report-1080ti.ps1" -SelfTest

# One offline export; NO game:
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i48-offline-heap-report-1080ti.ps1" -TracePath "$etl"
```

If the Windows Performance Toolkit is not installed and `xperf.exe`
cannot be found, the script **stops without making reports** and
indicates where to obtain it from Microsoft. Do not confuse the built-in
`wpr.exe` with the separately installed Xperf/WPA tools. If the disk is
still short, move files or free sufficient space with the owner's
direction; **do not delete trace history automatically**.

Sources:

- [Microsoft Xperf Actions](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/xperf-actions)
- [Microsoft sample heap actions](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/xperf/sample-heap-actions)
- [Microsoft heap actions and outstanding allocation definitions](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/xperf/using-actions-to-analyze-process-heap-data)
- [Microsoft WPR/WPA heap workflow](https://learn.microsoft.com/en-us/troubleshoot/windows-server/support-tools/support-tools-xperf-wpa-wpr)

## Next engineering decision gate

1. Obtain and inspect `I48-shareable-heap-report.zip` from the existing
   55.3-second WPR trace, **without** starting the game.
2. If the top outstanding allocations show stable stacks and a specific
   host-owned callsite, implement a narrowly scoped opt-in lifecycle or
   allocator fix with unit and WARP regression tests.
3. Build on Windows CI, deliver a one-command 500-MiB-guarded A/B
   package, measure private memory and progress, and keep graphics
   quality unchanged until memory is stable.

The current evidence does not yet justify freeing GPU resources while
fences are outstanding or blaming a specific driver/module.

## I4.8 actual repeat with the unchanged one-command recorder

Received 2026-11-29 (Moscow time): `I47-shareable-logs(2).zip`,
`I47-console.log`, `I45-trace-summary(2).txt` and an orchestrator
`I47-recorder-stop(1).txt`. These describe **one new run**, not four
independent experiments. It used the CI-built I4.8 host SHA256
`8CEAD5093BC4CC1B57599145E3AAD90250F89AC53575D82BFE89858AA89DAA32`,
same title executable SHA256 as before, and script paths from the I4.8
package. The owner reported 25.6 GiB available on C: before starting.

The first-boot stamp was `20261129-015842`, the run directory
`I47-20261129-015838`. The PowerShell 5.1 one-command self-test passed,
preflight validated the GTX 1080 Ti and Direct3D 12, and the controller
started the game without elevation after WPR readiness. The game again
tripped the 500-MiB-free-RAM watchdog. The final CSV sample at 66 s
reported private **22.88 GiB**, working set **21.64 GiB**, free physical
**0.32 GiB**. Thus I4.8 has not fixed the RAM spike; I4.8 only adds an
offline reporter, not an allocator change.

The third run's shape is closely aligned with the earlier traced run:

| Run with WPR | WPR I4.7 | New I4.8 repeat |
|---|---:|---:|
| Private at about 45 s | 14.82 GiB | 14.92 GiB |
| Private near final sample | 23.09 GiB (t67) | 22.88 GiB (t66) |
| Free physical near final sample | 0.33 GiB | 0.32 GiB |
| Native process heap segments during late heavy pressure | 5858 MiB (5779 resident) | 5817 MiB (5738 resident) |
| Both COM and Arc owners at late I4.2 census | 607 / 2628 MiB | 598 / 2580 MiB |
| WPR recording lifetime | 55.3 s | 54.3 s |
| WPR recording stop | below 5 GiB free **disk** | below 6 GiB free **RAM** |
| ETL saved / IFEO disabled | true / true | true / true |

The new WPR ETL location, **owner's PC only**:

```text
C:\Users\FireGreen\Downloads\GabeGTA6-I48-windows\GabeGTA6-I48-windows\logs\I47-20261129-015838\wpr-heap\I45-heap-allocation-stacks.etl
```

The new `I47-shareable-logs(2).zip` still contains **no ETL** and no
allocation stack attribution. The owner said the previous I4.7 version
and its reports were deleted, so the new ETL becomes the primary trace
to inspect. Do **not** run the game again while it remains available.
Run the I4.8 offline script against **this new path**. Retain the ETL
even after producing `I48-shareable-heap-report.zip`, since a later
symbol-enabled or WPA analysis may be necessary.

### I4.8.1 actual Xperf command compatibility correction

The owner verified the ETL exists and measures **2.03 GiB**, and the
PowerShell 5.1 self-test passed. The Windows Performance Toolkit is
already installed, `xperf.exe` was found at the normal Windows Kits
location. On the first *real* I4.8 offline export, Xperf rejected the
script's `-image` option before reading/analyzing the ETL:

```text
xperf: error: heap: argument -image unexpected.
... -images ... Similar to -stacks and -frames, but aggregation is by image
```

**Cause:** the old Microsoft Xperf heap-actions web reference spells
this argument `-image`, but the installed toolkit explicitly requires
`-images` (plural). This is a tool interface mismatch, **not bad ETL**.
The I4.8.1 script now uses a central grouping-argument function that
returns `-images` and `-stacks`, with a no-ETL/no-WPR/no-game regression
assertion in `-SelfTest`. The old partial output directory should be
preserved or ignored; do not overwrite it. The script creates a fresh
timestamped directory when rerun.

Real ETL-to-text extraction still needs to pass on the owner's PC;
CI's PowerShell self-test cannot validate 2-GiB Windows heap trace
processing. If another Xperf compatibility issue is reported, prefer
its installed `-a heap` usage output over legacy online syntax.

### Second local compatibility finding: symbol decoding is mandatory

The owner reran the action with valid `-images`. Xperf completed both
ETL decoding passes (`[1/2] 100%`, `[2/2] 100%`) but refused to group
allocations with:

```text
error: heap: -frames, -stacks or -images requires symbol decoding.
Please add -symbols to xperf command line.
```

The first script and the first manual workaround both omitted `-symbols`
by default. This confirms `-symbols` is **required** for the owner's
installed toolkit, not an optional enhancement. The I4.8.2 script
generates both `-images` and `-stacks` command lines with `-symbols`
automatically; the self-test constructs both without opening an ETL
and verifies the exact flags. The 2.03-GiB ETL is still intact; no
game launch or WPR recorder is necessary. Actual heap export remains
pending real-machine confirmation with these combined flags.
