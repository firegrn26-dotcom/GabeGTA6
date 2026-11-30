# I7.1: parallel I5.8 GPU mesh argument generation (GTX 1080 Ti)

I5.8 generates up to 64 indirect mesh dispatch/draw argument pairs with a
single GPU thread in an HLSL loop. I7.1 uses one GPU thread per argument
pair (`numthreads(64,1,1)`, `SV_GroupThreadID.x`), and preserves exactly
the I5.8 argument layout and the 512-MiB mesh output buffer.

**This does not reduce `ExecuteIndirect` call count or remove barriers.**
It isolates argument-generation latency as a different GPU hypothesis.
It is not a proven FPS improvement and does not repeat previous failures:

- I5.6 CountGate: regression.
- I6.0 MeshBatchCountGate: 8.215 reference vs 6.965 experimental presents/s.
- I6.6 combined read state: no demonstrated improvement.
- I7.0 MeshWave: regression.
- I5.8 MeshBatchArgs: still the unchanged reference (mode A).

The GPU readback census found approximately 92.44% sampled mesh records
with zero groups. That is not a safe maximum-group bound, so all 65,535
possible groups are still covered. No CPU readback, extra synchronization
or VRAM allocation is added. I7.1 is enabled only by
`VICTORY_MESH_PARALLEL_ARGS=1` with I5.8 on and CountGate/MeshWave off.

Windows CI compiles the reference and experimental HLSL variants and
checks per-lane offset bounds, disjoint 32-byte slots and group-count
equivalence. Only a real A/B can establish runtime performance.

## A/B test — only after Windows CI passes

Download the `GabeGTA6-I71-Windows` workflow artifact; GitHub provides
one ZIP with no nested archive. Extract its contents to
`C:\Users\FireGreen\Downloads\GabeGTA6-I71-windows`.

Run this **entire block** in ordinary non-admin PowerShell 5.1. Game A and
B both run for 120 s, no PIX/GPUView, Safe 1280x720, DRED faults-only,
`MeshBatchArgs`, 512 MiB output, 500-MiB free-physical-RAM watchdog
polled every second. The only difference is `-MeshParallelArgs` in B.

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I71-windows'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    $runner = Join-Path $root 'scripts\i47-one-command-1080ti.ps1'
    $hostExe = Join-Path $root 'target\diag\victory.exe'
    foreach ($file in @($game, $runner, $hostExe)) {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Не найден: $file" }
    }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Запусти в обычном PowerShell, НЕ от администратора.'
    }
    $base = Join-Path $root ('logs\I71-AB-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner `
        -GameExe $game -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -MaxSeconds 120 -LogDir (Join-Path $base 'A-I58-reference')
    if ($LASTEXITCODE -ne 0) { throw "A failed: $LASTEXITCODE" }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner `
        -GameExe $game -DredFaults -MeshBatchArgs -MeshOutputMB 512 `
        -MeshParallelArgs -MaxSeconds 120 -LogDir (Join-Path $base 'B-I71-parallel-args')
    if ($LASTEXITCODE -ne 0) { throw "B failed: $LASTEXITCODE" }
    Write-Host "Папки A/B: $base"
}
```

Compare 45–115 s title Presents/s, GPU wait median, p95 frame time,
scene progression and graphics correctness. Upload only the separate
`I47-shareable-logs.zip` for A and B. Never upload raw `.wpix`, `.etl`,
private staging files, game assets or caches.
