# CP-02I I4.5 — bounded WPR heap allocation-call-stack trace

Date: 2026-11-28. Experimental branch:
`diag-cp02i-i45-wpr-heap-stacks`.

## Why a trace is warranted

The real I4.4 GTX 1080 Ti capture
([results](cp02i-i44-gtx1080ti-real-default-heap-results.md)) measured
the default Win32 process heap jumping from **1609 to 7770 MiB
allocated** during the loading spike (+6161 MiB). The simultaneous
`VirtualQuery` population of private 15.8-MiB segments grew from
1228 to 7493 MiB (+6265 MiB). This close *aggregate* correlation
strongly suggests the default heap is the main contributor, but cannot
identify individual allocation sites or module owners. Rust's own
allocator counter remained near ~1 GiB, and the title XMem allocation
hooks exist. More blind budgets or early GPU resource destruction would
be unsound.

Microsoft documents WPR's Heap profile as a way to record heap activity
with allocation stacks: [recording](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/recording-for-heap-analysis),
[command line](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/wpr-command-line-options).
The `-HeapTracingConfig` setting can reduce performance **until disabled**.
The ETL may contain private module paths / call-stack addresses; it must
stay local until inspected and a minimal, scrubbed owner summary is chosen.

## Separation of privilege — essential

The **elevated** `scripts/i45-wpr-heap-1080ti.ps1` only manages WPR
and the temporary IFEO heap trace setting for **`victory.exe`**. It
**never launches the game**, because running an untrusted game executable
as Administrator would be unsafe.

The game launches separately from a **normal, non-administrator**
PowerShell through the familiar `first-boot-1080ti.ps1`, now with the
independent `-WprTraceGuard` safety mode:

- Same Safe / Series S / 720p / MipDrop 3 and 2048-MiB I3 window budget.
- I4 memory census and I4.2 owner census remain. **Do not** enable
  I4.3 pressure or I4.4 heap-summary extra work during ETW tracing.
- New, opt-in **8-GiB** minimum free physical RAM and **1-s** watchdog
  polling. No override below 8 GiB in this profile. Older profiles
  retain their 2-GiB thresholds and timings unchanged.
- Recorder also monitors free RAM and aborts tracing below 6 GiB.
  Its 75-s limit and 25-s wait for the game bound the registry-setting
  lifetime in normal operation. No guarantee is possible if Windows
  terminates the admin PowerShell or the system loses power.
- Recorder requires **at least 16 GiB free RAM and 10 GiB free disk**
  before tracing. It refuses a preexisting `victory.exe` instance and
  refuses to overwrite a preexisting IFEO `TracingFlags` configuration.
- The non-admin launcher refuses to start if fewer than **12 GiB** RAM
  are free, or if accidentally invoked with administrator privileges.
  WPR's temporary file-mode ETL chunks are directed to the checked
  `-TraceDir` volume, not the default system temporary directory; the
  recorder stops early if free disk falls below **5 GiB**.
- The WPR recorder automatically **disables IFEO first** in `finally`,
  then saves a compressed ETL with `-skipPdbGen`, recording cleanup and
  trace status in a local summary. A separate elevated `-Cleanup` action
  is available if the recording is interrupted.

**No automatically downloaded binaries, no game assets, no system
registry changes at build or `-SelfTest` time.** A user explicitly
starts the elevated trace, and a separate non-admin game process.
The WPR tooling may be absent from Windows; it must be installed from
the official Windows Performance Toolkit before a real trace.

## Windows CI acceptance

- On Windows PowerShell 5.1, `first-boot-1080ti.ps1 -SelfTest` verifies
  the exact opt-in 8-GiB/1-s trace guard, unchanged 2-GiB behavior of
  previous profiles, Safe and 2048-MiB CPU-window settings, and no
  I4.3/I4.4 or early-resource policy overlap.
- `i45-wpr-heap-1080ti.ps1 -SelfTest` parses both scripts and makes no
  WPR calls, registry changes, game launch or elevated-admin request.
- All existing Clippy, workspace, diagnostic and WARP GPU tests pass.
- Package only a separate `GabeGTA6-I45-Windows` ZIP on this experimental
  branch; leave `main`, `a-publier` and release workflows untouched.

## One cautious real-hardware run, *only after green CI*

Unpack the verified ZIP into a new folder; the two terminals reference
the same directory. Save all work first; closing background programs
is recommended. WPR and ETL files can consume considerable resources.
Stop the trial if Windows becomes unresponsive. Check the tooling and
administrator rights **before starting the actual game**.

First, in an ordinary **non-admin** PowerShell:

```powershell
$root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I45-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'

powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\first-boot-1080ti.ps1" -SelfTest
powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\i45-wpr-heap-1080ti.ps1" -SelfTest

# This command is for the NON-ADMIN window, but run it only AFTER the
# ADMIN recorder announces that WPR is recording:
powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 `
    -MemoryDiagnostics -OwnerCensus -WprTraceGuard `
    -MaxSeconds 60 -LogDir "$root\logs\I45-game"
```

In a **second, explicitly elevated Administrator** PowerShell, start
the recorder *immediately before* the final non-admin game command:

```powershell
$root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I45-windows'

powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\i45-wpr-heap-1080ti.ps1" `
    -Record -MaxSeconds 75 -TraceDir "$root\logs\I45-heaptrace"
```

It prints `WPR Heap is RECORDING` before the user starts the game.
The administrator terminal **must remain open** until it reports
`IFEO heap tracing disabled successfully: True`. The two terminals
must not be confused. If WPR is absent or configuration fails, **do
not start the game trace**; report that error first.

### Recovery if the admin terminal is interrupted

Run this in an *elevated* PowerShell (does not launch any game):

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\i45-wpr-heap-1080ti.ps1" -Cleanup
```

This only removes this image's WPR heap-tracing setting. It intentionally
does not cancel another WPR session that may have started afterward;
inspect `wpr -status` if the trace was interrupted.

Send us the **small** `I45-trace-summary.txt`, basic first-boot logs,
and the **size** of the ETL first. Do not upload the ETL or any game
assets until we decide the smallest private, useful owner evidence to
extract, e.g. a WPA heap allocation stack summary.

## Gate for a real RAM fix

Do not alter memory ownership based only on the default-heap total.
Identify at least one large-growing allocation stack and its native
module first, then inspect owner and release conditions in source.
Only an owner-specific, opt-in, WARP-tested improvement that reduces
real private/resident RAM on a matched hardware run can be called a fix.
