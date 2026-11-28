# CP-02I I4.6 — I4.5 GTX 1080 Ti results and unified 500-MiB RAM watchdog

Date: 2026-11-29. Experimental branch: `diag-cp02i-i46-unified-500mib-guard`.
Objective: diagnose **RAM growth before improving graphics or FPS**. Never
ship title data, non-public SDKs or the game's executable in a diagnostic ZIP.

## I4.5 real-machine evidence (owner-supplied)

Sources: `I45-game-04-logs.zip`, `I45-trace-summary.txt`, local I4.5
PowerShell record output. No raw ETL or game data was uploaded for analysis.

- Windows build 26300, NVIDIA GTX 1080 Ti; host SHA256
  `303C4862ED6FDE7241C55E63ABD0C04C97E57DB792CCAECE29FD677D0B2B0314`.
- Game host configuration: Series S / Safe / 720p / MipDrop 3; I3
  `WindowBudgetMB=2048`; memory diagnostics and I4.2 owner census on.
  I4.3 pressure and I4.4 heap-summary instrumentation off.
- Trace ran for **60.5 seconds**. `Game started while recording: True`,
  `IFEO heap tracing disabled successfully: True`, `ETL saved
  successfully: True`. The ETL was approximately **2021.13 MB** and stays
  on the user's Windows disk.
- The **8-GiB** I4.5 game watchdog terminated the process at the last
  sampled **7.87 GiB free RAM** (t=49 s). This is the *old* I4.5 test;
  it is not evidence that 500 MiB is safe. The game had not reached the
  desired prologue checkpoint.

| Seconds | Process private (GiB) | Free physical RAM (GiB) | Working set (GiB) |
|---:|---:|---:|---:|
| 20 | 6.45 | 17.79 | 3.64 |
| 35 | 6.81 | 16.99 | 4.20 |
| 40 | 8.59 | 14.20 | 6.76 |
| 44 | 10.79 | 12.61 | 8.78 |
| 45 | 13.79 | 9.80 | 12.19 |
| 49 | **15.98** | **7.87** | **14.38** |

From t44 to t49: **+5.19 GiB private bytes in five seconds**. A single
1-second RAM check cannot guarantee that a machine remains responsive
at such allocation rates. Closing background software gives headroom
but does not fix the allocations.

Host logging near t48 recorded ~**2448 MiB** of CPU title-window memory
held by command-list COM/Arc owners. This is a *different accounting
population* from private bytes, is not a proven leak, and cannot be
freed before GPU fence/reference lifetime rules are met. The tracked
Rust heap was ~**959 MiB**, and the heuristic 15.8-MiB Win32 process
heap segment class at t48 was **2090 MiB committed** / **2064 MiB
resident**. In the *earlier I4.4 run*, that heap class and the default
Win32 process heap both grew another ~6 GiB by t52; this difference in
test time makes cross-run totals non-comparable without aligned stacks.

One `private growth making lists` counter printed the impossible value
`17592186044161 MB` near pressure. This appears to be arithmetic
underflow/overflow and **must not** be used as real allocation evidence.
All the broad `memory by category` groups are approximate and overlap.

**Unresolved:** the I4.5 trace-summary file proves a valid recording,
not which module or call stack allocated the RAM. No owner-specific
memory-lifetime fix is justified until the user extracts a narrow heap
stack report from the locally saved ETL.

## I4.6 change: 500 MiB for every bounded first-boot test

At the owner's explicit request, every CP-02E/I mode invoked with
`scripts/first-boot-1080ti.ps1 -Run` uses these fixed settings:

| Test profile | Free physical RAM stop | Poll interval |
|---|---:|---:|
| Safe / Performance / 1-MiB window | **500 MiB** | **1 s** |
| I3 / I4 / I4 early policy / I4.1 / I4.2 | **500 MiB** | **1 s** |
| I4.3 pressure map / I4.4 heap boundary | **500 MiB** | **1 s** |
| I4.5 `-WprTraceGuard` game process | **500 MiB** | **1 s** |

This is a **free system physical RAM floor, not a cap on the game's
memory usage**. It does not prevent the game's process from using more
than 8 GiB, 16 GiB or any specific amount. Each bounded run also has
`-MaxSeconds`. The launcher refuses to start an ordinary 500-MiB test
if free physical RAM is initially below 4 GiB. A WPR-linked game still
requires 12 GiB at start. Failed free-RAM queries now stop the bounded
game process instead of silently disabling the watchdog. The generic
standalone `scripts/play-1060.ps1` retains its previous 2-GiB default
unless a diagnostic caller passes the exact 500-MiB floor. Unlimited
launch paths and unrelated historical ZIPs are not modified.

**Risk accepted by request, not eliminated:** Windows may freeze, begin
swapping severely, kill other applications, or fail before the next
1-second poll. The 500-MiB value is NOT a safe Windows reserve. Save
other work, close background applications and never run an unbounded
session as a substitute. The separate *elevated WPR recorder* has its
own emergency stop of tracing at **6 GiB free physical RAM**. This
does not kill the non-admin game or change its 500-MiB watchdog.

WPR may leave `IFEO\victory.exe\TracingFlags=0` after a successful
disable. I4.6 treats that value as *inactive* and permits the next
trace without a user manually modifying HKLM; **nonzero** values still
cause refusal to protect another tracing setup. The recorder remains
an explicit, elevated diagnostic tool, separate from non-admin game.

## Next evidence: inspect the already-recorded ETL locally

On the owner's Windows PC (no new game launch or second WPR session):

1. Open **Windows Performance Analyzer (WPA)** from the Microsoft
   Windows Performance Toolkit. Open the existing
   `I45-heaptrace-04\I45-heap-allocation-stacks.etl` (~2 GiB). Do not
   upload the whole ETL.
2. In Graph Explorer, choose **Memory > Heap Allocations**; select the
   relevant allocation-by-stack table. Filter the process to
   `victory.exe`. Inspect **Process**, **Stack**, **Impacting Size**
   (outstanding bytes, not all-time allocation count), and, if
   available, **Alloc Time**. Compare early versus the late loading
   interval. Module ownership cannot be inferred from a raw address
   alone if symbols are unavailable.
3. Group by stack/module and export only the largest ~20 growing
   allocations to a small CSV/text summary. Strip personal usernames,
   local directories, confidential guest filenames and addresses if
   present. If stack symbols are unresolved, record module + relative
   offset (not absolute private memory addresses) and note symbol state.
4. Cross-reference the heaviest allocation sites with `victory-hle`
   guest XMem/CRT, `victory-gpu` CPU-window ownership, DirectStorage
   intermediates, D3D12 runtime and NVIDIA user-mode driver. Do not
   apply arbitrary RAM caps or release GPU resources without fenced
   lifetime proof.

Official references:
[WPA Heap Allocations field guide](https://learn.microsoft.com/en-us/troubleshoot/windows-server/support-tools/support-tools-xperf-wpa-wpr),
[WPA Analysis tab and table filtering](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/analysis-tab),
[WPA Exporter](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/exporter).

## Post-CI real test: one bounded non-WPR boot

Unpack the I4.6 CI artifact fully. Its top-level folder is
`GabeGTA6-I46-windows` (Windows extraction may create a second folder).
Verify `target\diag\victory.exe` and run:

```powershell
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
$root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I46-windows\GabeGTA6-I46-windows'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" -SelfTest
powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 `
    -MemoryDiagnostics -OwnerCensus -MaxSeconds 90 `
    -LogDir "$root\logs\I46-boot-A"
```

Adjust `$root` to the actual unpacked location. Do not run as Admin;
**do not start WPR** for this first gameplay progression check. Inspect
the preflight text for `500` MiB and `1` s before watching the game.
Retain only the first-boot logs plus the separately exported small WPA
owner table. The real-hardware result remains **untested** until this
new artifact is run on the owner's PC.
