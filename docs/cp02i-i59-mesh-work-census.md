# CP-02I I5.9: GPU-confirmed empty mesh work and observable prologue markers

## Why this diagnostic exists

At **120 seconds** with exactly the same game and I5.8 host, 512-MiB
reference yielded about 7.91 Present/s, I5.8 batch arguments at 512 MiB
8.06 Present/s, and at 1024 MiB 8.30 Present/s over seconds 45–120.
The heavy 3,000–4,000-draw intervals were still around 6.2–6.4 Present/s.
All earlier I5.7 comparison runs **also lasted 120 seconds**. Progression
through the prologue cannot be attributed to a longer I5.8 time limit.

The GPU mesh implementation reserves possible slices for the **65,535**
group limit, even though the title's host-reported maximum requested count
was only **183** in the I5.8 runs. Those are not identical statistics:
the host total describes requests, while some argument records can contain
fewer groups. I5.8 batches argument generation but leaves one indirect
compute, output barrier, indirect draw and output reset per potential slice.
I5.6 CountGate previously regressed: it is kept OFF by default.

I5.9 makes **no optimization and changes no command counts**. It adds
`-MeshWorkCensus`, with two types of evidence, separately labelled:

1. CPU bounds for *all* host lists: potential mesh records/slices,
   possible indirect compute/draw calls, generated argument shader
   dispatches and maximum slices per record. These are *upper bounds*,
   not statements that the GPU executed nonzero work.
2. Real GPU-side group counts from **1 in 16 indirect mesh calls**, up to
   **8 evenly spaced records/call** and **128 samples per host command
   list**. Selected GPU-visible 32-bit clamp records are copied into each
   list's own 512-byte readback buffer. The source is returned to its
   original indirect-argument state. We read it *only after the GPU has
   completed the list*, during the existing reset. No blocking GPU fence,
   additional CPU read of the game's memory, or mutation of the original
   group count is performed.

The readback log reports actual nonzero and empty potential slices in
**the sampled GPU records**, not an exact whole-run percentage. Sample
reporting can lag (until the list is reused). If the source resource
cannot be copied or the bounded sample budget is exhausted, it is counted
as missing, not silently presented as an empty record. This mode adds GPU
copies and transitions, therefore it is **NOT an FPS benchmark**.

The normal non-diagnostic launch is unchanged. `-MeshWorkCensus` is opt-in
and independent of `-MeshBatchArgs`; the latter retains the separate
I5.7 reference path when disabled.

## Human prologue observations

The host has no proven chapter identifier or reliable cutscene detector.
FPS rises or the reading of `movies.rpf` are **not** story-progress events.
Instead, the diagnostic accepts two *optional* manual observations while
the game window has focus:

- **Hold F9 for about half a second** when a cutscene, title card, on-screen
  words or recognizable audio cue begins. If there are several, press F9
  once at each recognizable event.
- **Hold F10 for about half a second** when interactive gameplay resumes.

Each press logs its UTC timestamp (from the standard log prefix), sequence
number, emulated-title frame and monotonic milliseconds since the first
successful Present. No video, audio, frames or game assets are recorded.
The keys are *observations*, not gameplay controls; they are not consumed
or injected, so don't use them if they interfere with title hotkeys. At
roughly 6 FPS a short tap may be missed: hold briefly. No marking is
required for the game to run or for GPU census to work.

Compare the **same visible/audio cue** between two runs, not just last
frame counts. If the first cue is delayed or a particular cue never
appears within the 120-second window, retain that observation in the
test notes. The logs allow alignment to the human cue but cannot infer
its meaning on their own.

## Two 120-second tests, same binary, same 512-MiB mesh buffer

Unpack `GabeGTA6-I59-windows.zip` under Downloads. In an ordinary,
non-admin **Windows PowerShell 5.1**, run:

```powershell
$ErrorActionPreference = 'Stop'
$base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I59-windows'
$root = Join-Path $base 'GabeGTA6-I59-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
$launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) {
    $root = $base
    $launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
}
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) { throw "Не найден скрипт: $launcher" }
if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Не найден файл игры: $game" }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'SelfTest failed; no game launched.' }

# I5.9 A: previous 512-MiB I5.7 reference commands + identical diagnosis
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshOutputMB 512 -MeshWorkCensus `
    -MaxSeconds 120 -LogDir "$root\logs\I59-A-Census512-120s"

Read-Host 'Когда закончишь A, нажми Enter для B' | Out-Null

# I5.9 B: exactly one additional experimental GPU algorithm flag
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshOutputMB 512 -MeshWorkCensus -MeshBatchArgs `
    -MaxSeconds 120 -LogDir "$root\logs\I59-B-BatchCensus512-120s"
```

The launcher's first-boot script still uses the Safe renderer at 1280×720,
MipDrop 3, optional CPU window budget of 2 GiB, memory and owner census,
DRED page faults only and **the exact 500-MiB free physical RAM watchdog
polled once per second**. There is no new memory cutoff or throttling.
The unrelated historical 4-GiB *start-time* free-RAM cutoff has also been
removed for ordinary, non-WPR tests: it must not prevent diagnostics with
the user-requested 500-MiB runtime threshold. The WPR-only safety preflight
is not used in these I5.9 runs.
We do not enable `-GpuHotspots` / `-GpuMeshPhases` on this run; they would
further perturb GPU performance. After each test, upload just its separate
`I47-shareable-logs.zip` with an A/B name, **not** game assets or raw ETL.
