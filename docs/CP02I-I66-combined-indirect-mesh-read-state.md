# CP-02I I6.6 — remove redundant mesh-argument scratch barriers (GTX 1080 Ti)

## Starting point and measurable question

I6.5 had four valid 120-second prologue runs: A, **B1 and B2** (the second
B was inadvertently launched instead of A2), and A2. The extra resource-free
compute Dispatch averaged ~0.00413 ms on GPU across 1,468 samples with no
2-ms outliers; 5,660 adjacent empty timestamp intervals also had no 2-ms
outliers. The *actual* `a33242afca01d943` compute Dispatch still showed
2–3 ms spikes. I6.5 is diagnostic evidence, **not an FPS win**.

I6.6 tackles an independent concrete source of GPU commands: the scratch
buffer for GPU-clamped indirect arguments is read by both `ExecuteIndirect`
and the batched mesh-argument generator's root SRV. Previously each mesh
argument batch transitions the same scratch buffer:

1. `INDIRECT_ARGUMENT -> INDIRECT_ARGUMENT | NON_PIXEL_SHADER_RESOURCE`;
2. executes the batched argument shader;
3. `INDIRECT_ARGUMENT | NON_PIXEL_SHADER_RESOURCE -> INDIRECT_ARGUMENT`.

The clamp's UAV writes are *already complete and barrier-ordered* before
either consumer. The inner batch only **reads** the clamped scratch buffer;
the generated arguments are written to a **different** buffer. D3D12 allows
multiple read-only resource state bits, so the opt-in `-MeshArgsSharedRead`
leaves the clamped scratch buffer in the combined read-only state for the
rest of the list. This removes **two resource-state transition barriers per
mesh argument batch** without skipping the clamp's UAV-to-read barrier or
the final read-to-COMMON cleanup. It does not change mesh workloads, shader
group counts, or the resource writes.

Reference behavior is the default. `-MeshArgsSharedRead` only works with
`-MeshBatchArgs` and the Safe/DRED-faults profile, with no count gating or
GPU-timestamp sampling. It passes `VICTORY_MESH_ARGS_SHARED_READ=1` into the
actual game process via the launcher. It is a **performance hypothesis**:
only a GTX 1080 Ti A/B/A2 run can establish an FPS benefit. The 2.8-ms title
shader spikes need not improve because they are a different path.

## Three independent Windows PowerShell 5.1 commands

Download the **single** GitHub Actions I6.6 artifact ZIP and unpack it once
into `C:\Users\FireGreen\Downloads\GabeGTA6-I66-windows`. There is **no
ZIP inside the ZIP**. Use an ordinary non-admin PowerShell. The commands
locate the script *recursively* so either GitHub artifact extraction layout
works. Run A, B, then A2, each for 120 seconds. On the game-selection
screen, press **Enter** to start the prologue as consistently as possible;
no F9/F10 scene markers. Do not run two game instances simultaneously.

All three: Safe, 512 MiB mesh output, `-MeshBatchArgs`, DRED faults-only,
120 seconds, same 2-GiB window budget and memory census, exactly **500 MiB
free physical RAM guarded every second**. GPU hotspots and I6.5 null
controls are **OFF** to measure FPS without their GPU work.

### A — I66-A-ReadSeparate (reference)

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I66-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    if (-not (Test-Path -LiteralPath $base -PathType Container)) { throw "Папка I66 отсутствует: $base" }
    if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Игра не найдена: $game" }
    $launcher = Get-ChildItem -LiteralPath $base -Recurse -File -Filter 'i47-one-command-1080ti.ps1' | Select-Object -First 1 -ExpandProperty FullName
    if (-not $launcher) { throw 'Скрипт I66 не найден. Распакуй GitHub ZIP полностью один раз.' }
    $root = Split-Path -Parent (Split-Path -Parent $launcher)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
    if ($LASTEXITCODE -ne 0) { throw 'I66 SelfTest не пройден, игра не запущена.' }
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
        -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -MaxSeconds 120 -LogDir "$root\logs\I66-A-ReadSeparate"
    if ($LASTEXITCODE -ne 0) { throw 'I66 A завершился с ошибкой.' }
    Write-Host "I66 A: $root\logs\I66-A-ReadSeparate"
}
```

### B — I66-B-ReadCombined (the single changed flag)

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I66-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    if (-not (Test-Path -LiteralPath $base -PathType Container)) { throw "Папка I66 отсутствует: $base" }
    if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Игра не найдена: $game" }
    $launcher = Get-ChildItem -LiteralPath $base -Recurse -File -Filter 'i47-one-command-1080ti.ps1' | Select-Object -First 1 -ExpandProperty FullName
    if (-not $launcher) { throw 'Скрипт I66 не найден. Распакуй GitHub ZIP полностью один раз.' }
    $root = Split-Path -Parent (Split-Path -Parent $launcher)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
    if ($LASTEXITCODE -ne 0) { throw 'I66 SelfTest не пройден, игра не запущена.' }
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
        -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -MeshArgsSharedRead -MaxSeconds 120 -LogDir "$root\logs\I66-B-ReadCombined"
    if ($LASTEXITCODE -ne 0) { throw 'I66 B завершился с ошибкой.' }
    Write-Host "I66 B: $root\logs\I66-B-ReadCombined"
}
```

### A2 — I66-A2-ReadSeparate (reference repeat)

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I66-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    if (-not (Test-Path -LiteralPath $base -PathType Container)) { throw "Папка I66 отсутствует: $base" }
    if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Игра не найдена: $game" }
    $launcher = Get-ChildItem -LiteralPath $base -Recurse -File -Filter 'i47-one-command-1080ti.ps1' | Select-Object -First 1 -ExpandProperty FullName
    if (-not $launcher) { throw 'Скрипт I66 не найден. Распакуй GitHub ZIP полностью один раз.' }
    $root = Split-Path -Parent (Split-Path -Parent $launcher)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" -SelfTest
    if ($LASTEXITCODE -ne 0) { throw 'I66 SelfTest не пройден, игра не запущена.' }
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
        -GameExe "$game" -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -MaxSeconds 120 -LogDir "$root\logs\I66-A2-ReadSeparate"
    if ($LASTEXITCODE -ne 0) { throw 'I66 A2 завершился с ошибкой.' }
    Write-Host "I66 A2: $root\logs\I66-A2-ReadSeparate"
}
```

## Interpreting the result

1. Verify prologue actually ran on **all** runs. Exclude any invalid run.
2. Check the preflight or controller log: A/A2 `I6.6 ... False`, B `True`.
   In B, the host log must additionally print `I6.6 shared indirect/SRV read
   state applied=true`. If the host never reports this, treat B as invalid.
3. Compare 5-second title-present FPS heartbeat over the **same prologue
   window** (historically 45–115 seconds), and count all valid present/frame
   samples. Report B relative to both A and A2, not just the faster baseline.
4. Check GPU crashes, DRED, RAM and VRAM, visual errors, and whether the
   B improvement exceeds the natural A/A2 spread.
5. If B is significantly faster and graphically correct, consider making
   the combined read state the default in a later revision. If B is slower,
   discard the opt-in and preserve the original two barriers.

This experiment intentionally adds no new runtime GPU timestamps or shader
captures. Their previously measured ~2.8-ms spikes and the I6.5 controls
remain separate evidence, not prerequisites for deciding this FPS test.
