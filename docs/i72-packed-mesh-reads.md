# I7.2 — packed reads from emulated mesh output on GTX 1080 Ti

## Evidence and scope

The I6.8 private PIX frame (`20261130-042108`) had approximately 74.47 ms
of top-level EOP-to-EOP GPU intervals. In its exported event list, 625
`Dispatch -> ResourceBarrier -> DrawInstanced` sequences matched the direct
mesh-as-compute path, totalling about 9.95 ms of dispatch intervals and
6.68 ms of draw intervals. These are *replay* intervals, not a complete
per-shader attribution or an FPS result. The private capture stays local.

Two PIX event/PSO examples:

| Event | Emulated mesh shader | Pixel shader | Dispatch | Following draw |
| --- | --- | --- | --- | --- |
| 9566 | `99daf52a34e3b6a4` | `4479187af47f2660` | (116,1,1) | 44,544 vertices |
| 58348 | `a26422c01dcf5612` | `5436c45060d74ebe` | (1,1,1) | 384 vertices |

The code path is `draw.rs::mesh_as_compute`. It writes mesh records in a
compute dispatch; `emit/mesh_vs.rs` generates the vertex shader that reads
these records for the subsequent raster draw. The *indirect* argument
experiments I5.8, I6.0, I7.0 and I7.1 do not optimize these VS loads.

## Experiment

`VICTORY_MESH_PACKED_READS=1` changes only the generated VS read pattern:

- Base reference: one `rawBufferLoad.f32` for each 32-bit output component.
- I7.2: 2–4 adjacent components of one vertex/primitive output come from
  one masked `rawBufferLoad.f32`; each returned component is extracted and
  written to the same output signature register as before.
- 1-component, missing and synthetic outputs are unchanged.
- The buffer offsets, mesh compute shader, D3D12 draw command counts,
  barriers, pipeline root signature, CPU allocations and fixed 512-MiB
  mesh-output buffer are unchanged. The new VS bytes produce a distinct
  pipeline-library cache key.
- Both direct and indirect emulated mesh draws use the generated VS. This
  is a **mesh vertex-read** experiment, not a direct-only performance claim.

The switch is **off by default**. Driver/compiler validation, GPU timing,
image correctness and FPS improvement on GTX 1080 Ti remain unproven until
the two Windows runs are compared. A regression means leaving it off.

## Controlled A/B

Use the `GabeGTA6-I72-windows` artifact, PowerShell 5.1 without admin,
and the same scene/prologue input. Do not enable PIX or other GPU
instrumentation during these FPS runs.

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I72-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    $runner = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
    $hostExe = Join-Path $root 'target\diag\victory.exe'

    foreach ($path in @($game, $runner, $hostExe)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Не найден файл: $path"
        }
    }
    $base = Join-Path $root ('logs\I72-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))

    Write-Host 'I7.2 A: I5.8 reference (120 s)' -ForegroundColor Cyan
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner `
        -GameExe $game -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -MaxSeconds 120 -LogDir (Join-Path $base 'A-I58-reference')
    if ($LASTEXITCODE -ne 0) { throw "A exited with $LASTEXITCODE" }

    Write-Host 'I7.2 B: packed mesh output reads (120 s)' -ForegroundColor Cyan
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner `
        -GameExe $game -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -MeshPackedReads -MaxSeconds 120 -LogDir (Join-Path $base 'B-I72-packed-reads')
    if ($LASTEXITCODE -ne 0) { throw "B exited with $LASTEXITCODE" }

    Write-Host "I7.2 A/B complete: $base" -ForegroundColor Green
}
```

Both modes keep Safe rendering, faults-only DRED, the 2048-MiB CPU window
budget, the 500-MiB/1-s physical-memory watchdog, 120-s timeout and I5.8
batch arguments. Game resources and private captures are never packaged.

Compare the 5-second title-present FPS samples from *matched prologue
segments*, memory pressure, visible geometry and stability. Since shader
translation is cached, the first trial may be affected by PSO compilation:
compare equivalent steady-state intervals. Run a second A/B only if the
first difference is near measurement noise.
