# CP-02I I6.7 — optional PIX GPU frame capture on GTX 1080 Ti

## Why this experiment exists

I6.5 confirmed that the selected 19-static-instruction compute shader
`a33242afca01d943` sometimes takes around 2.8 ms of GPU timestamp time.
The isolated resource-free Dispatch averaged about 4.13 microseconds, with
zero 2-ms outliers; surrounding empty timestamp intervals also had no 2-ms
outliers. This points beyond the generic cost of Dispatch or timestamp
measurement. It does **not** prove that the 2.8 ms is shader execution:
resource dependencies, prior queue work, GPU cache, or scheduler waits remain
plausible. I6.6 removed two state transitions per mesh-argument batch but its
valid 120-second A/B/A2 runs did not beat reference FPS beyond natural run
variance. I6.6 remains off by default.

The single I6.7 question: **what commands and resources surround the slow
Dispatch in an actual captured frame?** A later separate GPUView ETW trace
can distinguish scheduled GPU work from queue starvation and context switches.
Do not infer scheduling directly from GPU instruction count or shader source.

## Changes, safety, and failure modes

* `-PixCapture` adds only `VICTORY_PIX_GPU_CAPTURER_DLL` to the child game
  process environment. It is passed through the `-More` launch settings
  because the lower-level launcher clears inherited `VICTORY_*` variables.
* In `victory.exe`, before the logging setup and any D3D12 initialization,
  this opt-in flag loads the selected installed **x64**
  `WinPixGpuCapturer.dll` using an absolute path. A failure stops the game
  cleanly. The startup log must contain:
  `I6.7 PIX GPU capturer requested=true loaded=true`.
* The launcher searches `%ProgramFiles%\Microsoft PIX` and demands exactly
  one x64 capturer. If several PIX versions are installed, provide
  `-PixDllPath 'C:\Program Files\Microsoft PIX\<version>\...\WinPixGpuCapturer.dll'`
  pointing at the **same** PIX installation used by the GUI.
* Normal runs do not load PIX or change the GPU pipeline. No PIX DLLs,
  game binaries, or proprietary captures are bundled in the build.
* The PIX profile is deliberately isolated from GPU hotspots, custom
  timestamps, Performance, WPR, count gating and I6.6's read-state flag.
  Capture instrumentation significantly affects timings and memory: **do
  not compare its FPS to an unprofiled run**.
* The 500-MiB free physical RAM watchdog with a 1-second polling interval,
  Safe renderer, DRED faults-only, 512-MiB mesh output, `-MeshBatchArgs`,
  2-GiB CPU window budget and 120-second hard timeout are unchanged.
  The watchdog cannot guarantee OS safety between polling instants. Save
  other work before capturing.

## One complete independent PowerShell 5.1 test

Download the **single** I6.7 GitHub Actions artifact ZIP. Extract it **once**
to `C:\Users\FireGreen\Downloads\GabeGTA6-I67-windows`.
Open an **ordinary non-admin** PowerShell 5.1. No prior variable state is
required; the script searches recursively for the launcher in the extracted
folder. The paths match the previous I6.6 tests.

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I67-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    if (-not (Test-Path -LiteralPath $base -PathType Container)) { throw "Папка I67 отсутствует: $base" }
    if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Игра не найдена: $game" }
    $launcher = Get-ChildItem -LiteralPath $base -Recurse -File -Filter 'i47-one-command-1080ti.ps1' |
        Select-Object -First 1 -ExpandProperty FullName
    if (-not $launcher) { throw 'I67 не распакована полностью; внутри не должно быть второго ZIP.' }
    $root = Split-Path -Parent (Split-Path -Parent $launcher)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
    if ($LASTEXITCODE -ne 0) { throw 'SelfTest I67 не пройден; игра не запущена.' }
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
        -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -PixCapture -MaxSeconds 120 -LogDir "$root\logs\I67-Pix-GpuFrame"
    if ($LASTEXITCODE -ne 0) { throw 'I67 PIX-запуск завершился ошибкой; сохрани текстовые логи.' }
    Write-Host "Логи I67: $root\logs\I67-Pix-GpuFrame" -ForegroundColor Green
}
```

## How to take the capture

1. **Before running PowerShell**, open the installed **Microsoft PIX
   2611.19** GUI and navigate to its device connection / process-attach
   page. Do not use PIX's "Launch Win32": our PowerShell launcher must keep
   its 500-MiB/1-second watchdog and 120-second timeout.
2. Start the PowerShell command above. Confirm the game starts and, at the
   game selection screen, use **Enter** to begin the prologue. No F9/F10.
3. In PIX, select **Attach to Process**, find **`victory.exe`**, choose
   **GPU Capture** (not Timing Capture), and attach. The game executable is
   hosted inside `victory.exe`, not a second `game_scarlett_master.exe` process.
4. While the prologue runs, click **Take GPU Capture** for one representative
   frame; use the PIX button instead of guessing a shortcut. The game may
   pause significantly during capture. Save the capture locally.
5. In PIX, inspect the GPU event list, queues, durations and resource bindings
   around the relevant compute Dispatch. A source shader hash is **not**
   necessarily visible as the same text in PIX: match via pipeline, command
   order and resource binding. Mark unknown matches as hypotheses.
6. Verify game text logs contain `requested=true loaded=true`; if the
   capture cannot attach, report the PIX error, the selected installed DLL
   path from `CP02E-preflight`, and the startup log. Do not call the test
   valid merely because the switch was passed.

**Privacy and copyright:** `.wpix` / `.pix3` GPU captures can contain
proprietary game memory, shaders, textures, and geometry. Keep the raw capture
on the owner's PC. Share textual timing summaries, sanitized event names,
redacted screenshots, and normal diagnostic game logs only; exclude
`private-shaders-DO-NOT-UPLOAD` and game binaries.

## What a PIX capture can and cannot prove

PIX GPU Capture can show which graphics/compute commands and resources the
capture recorded, and may expose GPU timestamps and timings. A single frame
cannot by itself establish the statistical frequency of 2.8-ms spikes nor
prove a Windows scheduler cause. GPUView/WPR event traces are a subsequent
**separate** measurement for command buffer submission, queue residency,
context scheduling and waits. PresentMon 2.6 is already installed and can be
used separately for frame delivery, but mixing all three profilers in the
first experiment would obscure the result.

Official references:

* https://learn.microsoft.com/en-us/windows/pix/get-started/take-captures
* https://learn.microsoft.com/en-us/windows/pix/gpu-captures/gpu-captures-overview
