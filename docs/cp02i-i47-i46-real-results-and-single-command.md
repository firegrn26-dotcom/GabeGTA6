# CP-02I I4.7 — I4.6 hardware evidence, one-command test and WPR automation

Date: 2026-11-29. Experimental branch `diag-cp02i-i47-one-command-wpr`.
The owner wants one command for all upcoming GTX 1080 Ti diagnostic runs,
including optional elevated Windows Performance Recorder (WPR) tracing.
Preserve the I4.6 **500 MiB system-free-physical-RAM game watchdog** and
**1-second polling** in every bounded `first-boot-1080ti.ps1 -Run` mode.

## I4.6 real-machine test evidence

Uploaded `I46-test-01-logs.zip` contains preflight, stdout, stderr, GPU
probe and 53 sampled rows in the memory CSV. It does **not** contain
the PowerShell stop/exit reason or a screenshot of game progression.
The game executable was identified by the established SHA256
`E95020B2FA4A721DB3DF59FDECF75621730AC559D8835252F6C3B658D5A08993`;
I4.6 host SHA256 was
`4B65DA0F6928DC553561E3B79DBEDC14C923BF0E6D332602A2511F0CEE044082`.
The preflight explicitly reported **500 MiB / 1 second**.

| Since launch | Private (GiB) | Working set (GiB) | Free RAM (GiB) |
|---:|---:|---:|---:|
| 30 s | 6.98 | 4.37 | 16.32 |
| 34 s | 11.06 | 9.00 | 11.91 |
| 35 s | 15.52 | 13.41 | 8.62 |
| 40 s | 18.93 | 17.26 | 4.79 |
| 49 s | 21.61 | 20.14 | 2.40 |
| 53 s | 23.32 | 21.80 | 0.77 |
| 55 s | 23.91 | 22.27 | 0.49 |
| 56 s | **24.19** | **22.57** | **0.43** |

The last sampled value is **below** the 500-MiB floor (0.48828125 GiB)
and is consistent with watchdog termination. **The precise stop reason
cannot be established from this ZIP alone**; I4.7 therefore adds a
PowerShell console transcript to subsequent shareable log bundles.

The I4.6 stderr memory map near t56 reports **9,925 MB committed / 9,787 MB
resident** in heuristic ~15.8-MiB private process heap segments. The
tracked Rust allocator was ~1085 MB. The I4.2 GPU owner census held
591 both-COM-and-Arc CPU window backings / **2556 MiB**, which remain
subject to command-list/fence lifetime. Those category populations can
overlap; do not add them together or attribute the entire Win32 heap to
guest CRT, NVIDIA, D3D12, XMem or any one library without WPR stacks.

This test does **not** demonstrate a RAM fix: I4.6 only moved the
watchdog and allowed progress nearer memory exhaustion. The prior I4.5
run with WPR tracing is not an apples-to-apples timing benchmark due to
substantial tracing overhead. The next actual heap fix requires a small
stack-owner summary from the existing I4.5 ETL, which remains local.

## One command, least privilege

`scripts/i47-one-command-1080ti.ps1` is the new front door. Run it in
an **ordinary non-admin Windows PowerShell 5.1**. It detects the packaged
host and title executable, enables the existing Safe / Series S / 720p /
I3 2048-MiB budget / I4 census / I4.2 owner diagnostics, and invokes
the existing **bounded 500-MiB/1-s game watchdog**. It automatically:

1. Runs the same host GPU preflight when WPR is requested (game not
   launched by preflight).
2. With `-Wpr` only: checks that WPR is installed and at least 16 GiB
   is free; creates a fresh user-owned tracing directory; starts
   **only** the WPR recorder in an elevated PowerShell through normal
   Windows UAC. The user authorizes the UAC prompt. No bypass.
3. The elevated recorder enables IFEO heap tracing, starts WPR,
   writes a ready marker **only after** the recorder is active, and
   watches for a stop marker. The regular controller waits for readiness
   and immediately invokes the game without admin rights. On timeout,
   explicit error or canceled UAC, **no game is started**.
4. The original first-boot watchdog stops the game below 500 MiB free
   RAM, after `-MaxSeconds` or by game exit. The controller asks the
   recorder to stop in `finally`, waits for its IFEO cleanup and WPR
   ETL save, and reports its summary. If the controller crashes, the
   recorder still has its bounded 120-s recording lifetime and manual
   elevated `-Cleanup` recovery. It cannot guarantee cleanup after OS
   power loss or a terminated elevated process.
5. Creates a local `I47-shareable-logs.zip` with the **game logs**, a
   **console transcript including watchdog exit reason**, and, when
   available, a small WPR summary. **No raw ETL, game executables or
   assets** are included in that shareable archive.

The WPR recorder separately stops **tracing** below **6 GiB** free RAM
or 5 GiB available disk, to protect system-wide tracing and the ETL.
The game still has the owner's **500-MiB** threshold. Once tracing has
stopped, gameplay may continue to the lower 500-MiB game stop floor.
WPR also refuses already-active nonzero `TracingFlags`; zero is inactive.

**Security:** launching the title from an elevated terminal would give
an unknown game executable Administrator privileges. I4.7 explicitly
refuses this and uses Windows UAC for the separate trusted recorder
only. A second elevated window may appear automatically, but no second
manual command is needed. UAC confirmation cannot be automated or
bypassed. No system execution policy, service or scheduled task is
installed. The 500-MiB guard is not a safe OS reserve; Windows can freeze
between 1-second samples. Close other applications and save work first.

## Windows examples after green CI

Unpack the entire `GabeGTA6-I47-windows.zip` package. In a normal
PowerShell, set `$root` to its **actual** directory; `target\diag\victory.exe`
and `scripts\i47-one-command-1080ti.ps1` must exist there.

```powershell
$root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I47-windows\GabeGTA6-I47-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'

# Dry test; no game, admin prompt, WPR or IFEO changes.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -SelfTest

# Normal bounded game test: one command, no admin or WPR.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -GameExe "$game"

# OPTIONAL for a *new* short heap-trace experiment: one game command,
# Windows asks UAC permission for recorder automatically.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -GameExe "$game" -Wpr
```

**Do not repeat a 2-GiB WPR capture just to try automation.** We already
have the I4.5 ETL on the user's PC and must first extract its top
growing heap stacks in WPA. When a new, specifically justified WPR run
is needed, the final command handles it. Hardware automation behavior
remains untested until the owner explicitly runs the signed-in UAC flow.

## Separate telemetry correctness fix

`host::LISTS[2]` is a wrapping `u64` representation of a **signed**
process-private-memory delta recorded during list creation. The regular
`memory, more` log already cast it to `i64`, but `memory by category`
accidentally printed it as unsigned, creating impossible values like
`17592186044161 MB` when memory shrank. I4.7 uses a shared signed
conversion for both outputs and adds a regression test. It does **not**
change allocator behavior, GPU ownership, the watchdog or performance.

Accept the new I4.7 branch only after Windows PowerShell 5.1 selftests,
Rust regressions and existing GPU/WARP CI pass. Package a new
experimental ZIP without changing `main`, `a-publier`, releases or the
user's game files.
