# CP-02I I6.8 — one command for automatic PIX GPU frame collection

## Purpose and what is automated

I6.7 loads `WinPixGpuCapturer.dll` early and supports manual PIX GUI attach.
I6.8 keeps the same Safe + `-DredFaults` + `-MeshBatchArgs` + 512 MiB GPU
mesh-output profile, adds an **opt-in one-shot PIX GPU frame request**, and
gives the user a single wrapper command. The question remains the same:
what GPU commands/resources surround the short compute shader with hash
`a33242afca01d943`, whose GPU timestamp intermittently reaches ~2.8 ms?

The automation:

1. Finds its own extracted `GabeGTA6-I68-windows` directory and creates a
   new uniquely timestamped `logs/I68-AutoPix-...` run folder.
2. Runs the existing Windows PowerShell 5.1 `i47-one-command` controller,
   preserving the **500 MiB free physical RAM / 1-second watchdog** and the
   **120-second** hard timeout, with a 2048 MiB CPU window budget.
3. Detects the installed PIX GPU capturer under `%ProgramFiles%\Microsoft PIX`
   and loads the DLL before D3D12 initialization. It does **not** start PIX
   GUI or change any global Windows settings.
4. After 60 seconds, `victory.exe` calls the installed capturer's
   `CaptureNextFrame` export, which implements Microsoft's
   `PIXGpuCaptureNextFrames()`. It requests **one next present-to-present
   GPU frame** and gives it the fully qualified local `.wpix` destination.
5. The controller collects stdout/stderr, memory CSV, GPU/owner census and
   5-second frame heartbeat. It creates a separate **shareable text-log ZIP**
   without the proprietary GPU capture. The original `.wpix` remains in a
   private sibling folder.

The user still presses **Enter once at the game's selection screen**, as in
the previous matched prologue tests. No F9/F10 markers, no PIX GUI actions,
no additional software and no variable state from earlier PowerShell calls.
The capture time is measured from `victory.exe` startup, not from Enter.
At the existing ~8 FPS, the one-frame request is a diagnostic snapshot, not
a statistically meaningful measurement of 2.8-ms spike frequency.

## Single complete PowerShell 5.1 command

Download the **single** Windows artifact ZIP and extract it once to
`C:\Users\FireGreen\Downloads\GabeGTA6-I68-windows`. Open normal
**non-administrator** Windows PowerShell 5.1 and paste one line:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Users\FireGreen\Downloads\GabeGTA6-I68-windows\scripts\i68-auto-pix-1080ti.ps1" -GameExe "C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe"
```

The command self-configures the 120-second Safe run with `-PixCapture`,
`-PixAutoAfterSeconds 60`, `-DredFaults`, `-MeshBatchArgs` and
`-MeshOutputMB 512`. There is no hidden dependency on previous runs.

Optional separate dry run with no game and no PIX DLL load:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Users\FireGreen\Downloads\GabeGTA6-I68-windows\scripts\i68-auto-pix-1080ti.ps1" -SelfTest
```

## Output paths and success criteria

Each run has its own `logs\I68-AutoPix-YYYYMMDD-HHMMSS\` directory:

| Relative path | Meaning | May be shared? |
| --- | --- | --- |
| `I47-console.log` | Script setup, safety and diagnostic messages | Yes |
| `game\*.stdout.log` and `game\*.stderr.log` | Host messages, GPU stats and PIX request result | Yes, after reviewing paths |
| `game\*.memory.csv` | RAM and CPU over 120 seconds | Yes |
| `I47-shareable-logs.zip` | Small bundle of the preceding text/CSV | **Yes** |
| `private-pix-DO-NOT-UPLOAD\gpu-frame.wpix` | Raw captured game GPU frame | **No** — proprietary game data |

In the game stderr check:

* `I6.7 PIX GPU capturer requested=true loaded=true`
* `I6.8 PIX auto frame requested=true delay_seconds=60`
* `I6.8 PIX auto frame queued=true hresult=0x00000000`

`queued=true` confirms only that PIX accepted the request. The actual
`.wpix` file must exist and be nonempty to consider frame collection
successful. If no frame was presented, capture failed, or the game's
120-second watchdog stopped the process during saving, report the stderr
and controller logs as a failed/partial capture—not as a successful test.
Do not overwrite old captures; every test uses a fresh directory.

**Important:** PIX capture can substantially increase RAM and VRAM use,
pause the game and distort FPS. The normal 500 MiB/1-second physical-RAM
watchdog remains unchanged, but it cannot prevent instantaneous memory
pressure or ensure the capture finishes before the 120-second stop.
Save other work first. This profile must **not** be compared as an FPS
A/B benchmark with I6.6 or other runs.

## Follow-up profiles

PIX captures D3D12 calls, resources and event timings. GPUView/WPR is a
**separate** later profile to determine WDDM GPU queue occupancy, scheduling
and context waits. PresentMon 2.6 is a **separate** frame-delivery profiler.
The installed programs can be automated by independent modes in the same
wrapper after the first PIX frame succeeds; running all simultaneously
would confound timing comparisons.

Official Microsoft reference:

https://learn.microsoft.com/en-us/windows/pix/get-started/programmatic-capture
