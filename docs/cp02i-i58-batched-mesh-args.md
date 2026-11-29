# CP-02I I5.8: opt-in batched GPU indirect-mesh arguments

## Evidence and intent

Three I5.7 120-second follow-ups compared the *same host executable* and
game hashes with 64, 512 and 1024 MiB output buffers, alongside an earlier
256-MiB run. In host reporting intervals with 3,000–4,000 draws/frame,
approximate title Present/s was 2.57 (64), 5.67 (256), 6.21 (512), and
6.67 (1024). These are **not synchronized scenes or actual rendered FPS**.
The 64-MiB test stayed near 30 Present/s until around 60 s; the other
three began their heavy prologue sections near 35 s. The host's reported
"on GPU" wait is a CPU-side estimate, **not a hardware GPU timestamp**.
The in-game red HUD bars show frame time >115 ms and clip at the graph's
current upper scale. Its `GPU 100%` is a queue-idleness approximation, not
NVIDIA hardware utilization.

The I5.6 CountGate mode made the workload slower and remains off. I5.7
at 512 MiB is a useful intermediate capacity: I5.7 at 1024 MiB was only
modestly faster for about 515 MB more video-memory use at the end of the
run. Neither result proves which group slices actually did GPU work.

The existing `mesh_as_compute_indirect()` **generates one pair of GPU
dispatch/draw arguments per potential slice**, each using a shader dispatch,
resource barriers and state restoration. When the title requests fewer
groups, the GPU-generated dispatch/draw arguments are zero. Even when
those arguments are zero, preparing every potential slice still costs
commands and transitions. The title's group count stays on the GPU.

## Isolated opt-in implementation

`VICTORY_MESH_BATCH_ARGS=1` selects a **separate** indirect-mesh path.
It changes only the *generation* of indirect arguments:

- The argument shader reads the same bounded GPU mesh record once per
  batch and writes up to 64 dispatch/draw pairs to separate 32-byte slots
  in one 2-KiB argument buffer. The buffer layout and slot count are
  fixed and tested.
- The bounded record transitions to shader-readable state once per batch
  and returns to indirect-argument state before any indirect execution.
- The generated argument buffer transitions from UAV to indirect-readable
  once per batch and returns to COMMON after the batch.
- **Each compute mesh dispatch, compute-output buffer barrier, generated
  graphics draw, and output reset remains in the same order.** Each
  `ExecuteIndirect` reads its own argument slot. No CPU readback, GPU count
  buffer, new culling heuristic, title work suppression, or shader/PSO
  translation change is added.
- The ordinary I5.7 single-slice path is left intact when the new flag
  is absent. The new mode is mutually exclusive with I5.6 CountGate.

Possible outcomes include better throughput, no benefit, corrupted
rendering or device failure. The shader compilation and layout unit tests
cannot establish real GTX 1080 Ti performance or title correctness.

## Windows A/B: two 120-second tests at **512 MiB**

Unzip `GabeGTA6-I58-windows.zip` in Downloads. From an ordinary,
**non-admin** Windows PowerShell 5.1 console, run this complete block.
It checks both possible extraction layouts. Start the prologue in the
same way and at about the same time for both tests. At the user-selection
screen press Enter in the game window.

```powershell
$ErrorActionPreference = 'Stop'
$base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I58-windows'
$root = Join-Path $base 'GabeGTA6-I58-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
$launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) {
    $root = $base
    $launcher = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
}
if (-not (Test-Path -LiteralPath $launcher -PathType Leaf)) { throw "Не найден скрипт: $launcher" }
if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Не найден файл игры: $game" }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'SelfTest не прошёл. Запуск отменён.' }

# A: unmodified reference algorithm, 512-MiB mesh output
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshOutputMB 512 `
    -MaxSeconds 120 -LogDir "$root\logs\I58-A-Reference512-120s"

# B: exactly one extra flag, batched GPU argument generation
Read-Host 'Тест A завершён. Нажми Enter, когда будешь готов запустить B' | Out-Null
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" -DredFaults -MeshOutputMB 512 -MeshBatchArgs `
    -MaxSeconds 120 -LogDir "$root\logs\I58-B-Batch512-120s"
```

Do not run A and B concurrently. If either run fails unexpectedly, retain
its logs and inspect the failure before starting another test. For each
completed run, send its separate `I47-shareable-logs.zip` from the
corresponding logs directory, renamed to identify A or B. Do not upload
game assets, caches or raw ETL. Approximate gameplay/cutscene timing is
useful for comparing different prologue stretches.

**Same safety profile as I5.7:** Safe renderer, 1280x720, 2-GiB optional
CPU window budget, memory/owner census, DRED faults-only, GPU timestamp
instrumentation OFF, 120-second maximum. All bounded tests retain exactly
the user-requested **500-MiB free-physical-RAM watchdog polled once per
second**. No additional RAM limit, dynamic throttling or concealment of
failing workloads is introduced. Hardware and OS safety is not guaranteed.
