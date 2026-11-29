# CP-02I I6.5 — resource-free compute Dispatch control (GTX 1080 Ti)

## Why this experiment

In the valid I6.4 A/B/A2 runs, the sampled original compute shader
`a33242afca01d943` repeatedly took about 2.8 ms on the GPU despite its
19 reachable original instructions. Other compute shaders showed comparable
peaks. Across 2,066 sampled target calls, 478 (23.1%) lasted at least 2 ms;
4,132 adjacent empty timestamp-only intervals had **zero** such peaks.
This excludes a universal timestamp-only ~2.8-ms artifact, but does not
identify the cause of stalls during actual compute Dispatch execution.

The I6.4 background OFF request reached the D3D12 runtime but returned
`requested=true applied=false` / `0x887A002D`; the B result cannot establish
any benefit or cost of disabling background processing. I6.5 therefore does
not retry that failed condition. All three runs use normal D3D12 background.

## What is different from I6.4

`-GpuNullCompute` adds `VICTORY_GPU_NULL_COMPUTE=1` **only** to the sampled
target shader. It creates an additional compute PSO with the original title
root signature but with no title resource reads/writes and a minimal 1x1x1
shader. Its actual `Dispatch(1,1,1)` runs immediately after the target's real
Dispatch. The original PSO is restored before the next title operation.

The GPU timestamp report separates:

1. **I62 target compute dispatch:** the title's real Dispatch.
2. **I65 null compute setup:** the control PSO switch.
3. **I65 null compute dispatch:** the resource-free real GPU Dispatch.
4. **I65 null compute restore:** restore of the title PSO.
5. **I64 empty before/after:** timestamp-only reference intervals.

The I6.5 report fields include `null_calls`, `null_gpu_ms`,
`null_max_gpu_ms`, `null_over_2ms`, `setup_calls`, `setup_gpu_ms`,
`restore_calls`, `restore_gpu_ms`. A valid B test must have `null_calls > 0`
and `null_calls` should match the sampled target-call count, except a possible
partial final reporting window. Failure to compile/create the control PSO
produces a warning and `null_calls=0`; do not treat that as a zero-latency
result. No extra Dispatch runs in A and A2.

**Limitations:** This is an intentionally perturbed diagnostic, not a claimed
FPS optimization. The empty compute shader can be optimized by the driver,
and the control runs *after* the title Dispatch in the same command list.
A short control cannot rule out preemption, title resource hazards, or
driver scheduling of a different shader. The extra PSO switches themselves
can change subsequent GPU timing. Compare distributions and counts, not only
one maximum.

## Three independent 120-second Windows PowerShell 5.1 commands

Download the **single ZIP** from the I6.5 Windows CI artifact and unpack it
fully once into `C:\Users\FireGreen\Downloads\GabeGTA6-I65-windows`. GitHub's
artifact is already a ZIP: there is **no inner ZIP**. Use an ordinary
non-administrator Windows PowerShell 5.1, one entire block at a time. Press
**Enter** on the game's selection screen for each prologue. No F9/F10.

Every run uses Safe renderer, faults-only DRED, 512 MiB mesh output,
`-MeshBatchArgs`, sampled hotspots 1/16, the same shader hash, I6.4 empty
controls, and exactly **500 MiB free physical RAM checked once per second**.
The diagnostic controller maintains the existing memory census. Do not change
other parameters between runs.

### A — I65-A-NullOff

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I65-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    if (-not (Test-Path -LiteralPath $base -PathType Container)) { throw "Папка I65 отсутствует: $base" }
    if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Игра не найдена: $game" }
    $launcher = Get-ChildItem -LiteralPath $base -Recurse -File -Filter 'i47-one-command-1080ti.ps1' | Select-Object -First 1 -ExpandProperty FullName
    if (-not $launcher) { throw 'Файл i47-one-command-1080ti.ps1 не найден. Распакуй один I65 ZIP полностью.' }
    $root = Split-Path -Parent (Split-Path -Parent $launcher)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
    if ($LASTEXITCODE -ne 0) { throw 'I65 SelfTest не пройден, игра не запускается.' }
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
        -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -GpuHotspots -GpuSampleEvery 16 -TargetComputeHash a33242afca01d943 `
        -GpuEmptyControls -MaxSeconds 120 -LogDir "$root\logs\I65-A-NullOff"
    if ($LASTEXITCODE -ne 0) { throw 'I65 A завершился с ошибкой.' }
    Write-Host "I65 A: $root\logs\I65-A-NullOff"
}
```

### B — I65-B-NullOn (the single changed variable)

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I65-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    if (-not (Test-Path -LiteralPath $base -PathType Container)) { throw "Папка I65 отсутствует: $base" }
    if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Игра не найдена: $game" }
    $launcher = Get-ChildItem -LiteralPath $base -Recurse -File -Filter 'i47-one-command-1080ti.ps1' | Select-Object -First 1 -ExpandProperty FullName
    if (-not $launcher) { throw 'Файл i47-one-command-1080ti.ps1 не найден. Распакуй один I65 ZIP полностью.' }
    $root = Split-Path -Parent (Split-Path -Parent $launcher)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
    if ($LASTEXITCODE -ne 0) { throw 'I65 SelfTest не пройден, игра не запускается.' }
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
        -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -GpuHotspots -GpuSampleEvery 16 -TargetComputeHash a33242afca01d943 `
        -GpuEmptyControls -GpuNullCompute -MaxSeconds 120 -LogDir "$root\logs\I65-B-NullOn"
    if ($LASTEXITCODE -ne 0) { throw 'I65 B завершился с ошибкой.' }
    Write-Host "I65 B: $root\logs\I65-B-NullOn"
}
```

### A2 — I65-A2-NullOff (repeat baseline)

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I65-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    if (-not (Test-Path -LiteralPath $base -PathType Container)) { throw "Папка I65 отсутствует: $base" }
    if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Игра не найдена: $game" }
    $launcher = Get-ChildItem -LiteralPath $base -Recurse -File -Filter 'i47-one-command-1080ti.ps1' | Select-Object -First 1 -ExpandProperty FullName
    if (-not $launcher) { throw 'Файл i47-one-command-1080ti.ps1 не найден. Распакуй один I65 ZIP полностью.' }
    $root = Split-Path -Parent (Split-Path -Parent $launcher)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
    if ($LASTEXITCODE -ne 0) { throw 'I65 SelfTest не пройден, игра не запускается.' }
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
        -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -GpuHotspots -GpuSampleEvery 16 -TargetComputeHash a33242afca01d943 `
        -GpuEmptyControls -MaxSeconds 120 -LogDir "$root\logs\I65-A2-NullOff"
    if ($LASTEXITCODE -ne 0) { throw 'I65 A2 завершился с ошибкой.' }
    Write-Host "I65 A2: $root\logs\I65-A2-NullOff"
}
```

### Analyze these logs

- Confirm that the prologue actually started in **all** three runs; an A1
  without prologue is invalid (as happened in I6.3).
- Check B `I6.5 resource-free compute Dispatch control` has nonzero
  `null_calls`, and no PSO creation warnings. A/A2 should have no I6.5 call.
- Compare 2.8-ms target spikes, control Dispatch spikes, setup/restore
  timings, adjacent empty intervals and other compute hashes.
- For prologue FPS, compare the same elapsed portion (historically 45–115s),
  report valid present/frame counts and run-to-run variation.
- Record RAM private bytes, free physical RAM, errors, and any visible changes
  separately from numerical measurements.
- If the null control also repeatedly takes ~2.8 ms, investigate GPU compute
  dispatch scheduling, context switching and pipeline occupancy. If it stays
  consistently short, prioritize the translated title shader's resource
  dependencies and surrounding GPU work (without claiming a proven cause).
