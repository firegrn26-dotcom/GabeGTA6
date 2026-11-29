# CP-02I I6.9 — GPUView real GPU queues (GTX 1080 Ti)

## Why this experiment

The I6.8 PIX replay exported 188,029 events in one frame. Joining the two
independent PIX exports shows 7,539 ordered indirect compute/draw pairs:

- 7,133 (94.62%) pairs have zero CS and zero VS invocations;
- 406 pairs have nonzero CS and VS invocations;
- the 7,133 empty pairs account for about 28.106 ms of combined **EOP-to-EOP**
  intervals, which **must not** be interpreted as fully avoidable GPU time;
- PIX presents a 74.884 ms EOP-to-EOP `Wait`, but the matching fence was created
  with initial value 883, matching `Wait(..., 883)`. No blocked queue or game
  bottleneck is proven by that playback event.

I5.6 and I6.0 count-gate optimizations regressed frame performance on actual
hardware. Do not enable either by default or remove resource-state barriers
simply because the indirect invocation counter was zero. First inspect **real**
hardware queue scheduling independently of PIX playback.

## One ordinary PowerShell command

Unpack the single GitHub artifact ZIP normally (no nested ZIP). Keep the game
executable local. Open a **NON-ADMIN** PowerShell 5.1 and run this entire command:

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I69fix2-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    $launcher = Join-Path $root 'scripts\i69-auto-gpuview-1080ti.ps1'
    $hostExe = Join-Path $root 'target\diag\victory.exe'
    foreach ($path in @($game, $launcher, $hostExe)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing: $path" }
    }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher -GameExe $game
    if ($LASTEXITCODE -ne 0) { throw "I6.9 launcher failed (exit $LASTEXITCODE)" }
}
```

Approve one UAC request for **the GPUView recorder only**, then press Enter
on the normal game selection screen. The title remains non-admin and the
ordinary 500-MiB/1-second free physical RAM watchdog is unchanged. The title
runs for up to **120 seconds** using the Safe renderer, 512 MiB mesh output,
batched arguments, DRED faults only, and **without** PIX capture.

The elevated recorder waits about **50 seconds** from the game-start marker,
records at most **35 seconds** with normal-detail `Log.cmd` (not reduced
`Log m`), and stops/merges the trace; real ETL event
tracing (and any later replay in GPUView) can affect resources and performance.
The capture isn't a comparable FPS benchmark. Stop early if the game exits.

## Where to find the results

Each run has a new `logs\I69-GPUView-YYYYMMDD-HHMMSS` folder containing:

- `game\*.stdout.log`, `*.stderr.log`, `*.memory.csv` and `I47-console.log`
  from the existing safe bounded controller;
- `I47-shareable-logs.zip` — **small** existing game logs ZIP;
- `private-gpuview-DO-NOT-UPLOAD\I69-trace-summary.txt` — text result;
- `private-gpuview-DO-NOT-UPLOAD\private-gpuview-tools\Merged.etl` —
  **PRIVATE** full GPUView capture. It can contain proprietary app data.

**Never upload** raw ETL, the staged GPUView installation directory,
proprietary game files, PIX `gpu-frame.wpix` or shader blobs. Send the small
`I47-shareable-logs.zip` plus the text from `I69-trace-summary.txt` and the
eventually exported **sanitized** GPUView queue summary instead. Do not create
a ZIP containing another ZIP.

To open the trace after the test, launch installed GPUView and open the local
`Merged.etl` using File > Open. Keep the raw ETL private. Investigate actual
queue packet execution, waits, submissions, and preemption around the 50–85 s
window; focus on proving whether GPU queue gaps or redundant indirect packets
consume measurable time before selecting an optimization.

This recorder stages GPUView's own `Log.cmd` and its helpers in the private run
folder to prevent overwriting existing traces in the ADK installation. It
passes the installed physical RAM size through `TRACE_LOGGING_MEMORY` because
the Microsoft batch file otherwise searches for an **English** line in
`systeminfo.exe`, which is absent on Russian Windows. This value is used only
to size ETW buffers, never to alter the 500-MiB game memory watchdog. It
requires an installed Windows Performance Toolkit (`GPUView.exe`, `Log.cmd`,
`xperf.exe`) and at least 8 GiB free **disk space** to begin the trace. This
disk preflight does not alter the game's RAM watchdog. Do not run WPR or another
GPUView trace concurrently; if Log.cmd reports a session collision, resolve
that session before another test.

## I6.9 correction after the first trace attempts (30 November 2026)

The original recorder called `Log.cmd` in two **separate** CMD processes.
Microsoft's batch file relies on `TLOG=NORMAL` being carried into its second
call to enter `:StopNormal`. Because that environment variable was lost, the
recorder called its **start branch twice**; the second attempt could raise
`Xperf: NT Kernel Logger (0xb7)` (`ERROR_ALREADY_EXISTS`) and leave ETW loggers
running. This was our recorder bug, **not evidence of a GPU/driver fault** or
that a third-party program was definitely recording.

The corrected recorder explicitly uses `set "TLOG=" & call Log.cmd` for start
and `set "TLOG=NORMAL" & call Log.cmd` for stop/merge, even in the emergency
cleanup path. It checks `NT Kernel Logger`, `CaptureState`, `SchedulingLog` and
`NoCaptureState` with read-only `logman query ... -ets` **before it tells the
controller to launch the game**, again immediately before recording, and
after start/stop. If any session is already active, the recorder refuses to
start and **does not terminate it**. This deliberately avoids interrupting
WPR, another GPUView run, or a session left by the earlier I6.9 failure.

**Before any new I6.9 test after the 0xb7 error**, open an elevated PowerShell
and inspect `& "$env:SystemRoot\System32\logman.exe" query -ets` and
`& "$env:SystemRoot\System32\wpr.exe" -status`. If a relevant ETW session is
still active, identify its owner and keep the previous logs before choosing a
safe manual cleanup. Do not blindly run `xperf -stop` or `wpr -cancel`.

In the last failed test, the game also exited **before** the 120-second
watchdog, and its stderr file was briefly locked while the shareable ZIP was
being created. The exit reason **cannot be established without the actual
game stderr/memory logs**. The controller now retries the **same small logs
ZIP** up to five times for transient sharing violations. The ZIP still never
contains an ETL, game asset or another ZIP.

If the recorder exits unexpectedly or a trace fails to merge, inspect
`I69-logcmd-output.txt` and `I69-recorder-error.txt` in the private folder
before re-running; do not start a second GPUView trace while one may be active.

Official Microsoft documentation:

- https://learn.microsoft.com/en-us/windows-hardware/drivers/display/using-gpuview
- https://learn.microsoft.com/en-us/windows-hardware/drivers/display/generating-a-trace-for-gpuview
