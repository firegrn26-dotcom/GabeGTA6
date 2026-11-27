# GTX 1080 Ti: isolated D3D12 PSO diagnostics

This experimental branch extends `victory translate --pipelines --validate`.
It does not execute game code. Keep the game's files local; never add them,
shader dumps, or the generated logs to this repository.

## Observed baseline (27 November 2026)

- `gpu`: GTX 1080 Ti, wave32, no hardware mesh shaders/barycentrics.
- Full `translate --validate`: 14,247/14,247 VS+PS, 2,682/2,682 CS,
  8,694/8,765 native mesh DXIL pass. There are 195 resource-tracking
  errors in `GS_VoxelizeGeneric`, plus 71 native mesh 32 KiB output errors.
- 12-shader host PSO sample: 11/12 created (7/8 VS+PS and 4/4 CS).
  `PS_Textured_Eight_55d60b26_Wrapped`, container hash
  `aa3a436371ee1190`, failed `CreateGraphicsPipelineState` with an
  uninformative `E_INVALIDARG`. The VS in the test is a synthetic stub,
  not necessarily the game's matching vertex shader.

## Experimental changes

1. With `--pipelines`, query the selected host adapter and configure
   `mesh-as-compute` and barycentrics emulation as the runtime would.
   `VICTORY_MESH_AS_COMPUTE=1/0` and
   `VICTORY_EMULATE_BARYCENTRICS=1/0` override the automatic choices.
2. A console `Ms` program lowered to compute DXIL is sent to
   `CreateComputePipelineState`, not `CreateMeshPipelineState`.
   This tests only the compute half of the software mesh path; it does
   **not** establish that the synthesized vertex shader, draw call, or
   final image work correctly.
3. Append D3D12 debug-layer messages to graphics PSO errors, just as
   compute PSO failures already do.

## Targeted PowerShell 5.1 test (new CI-built victory.exe)

Set `$toolRoot` to the new downloaded artifact, not the stable P029-P032
directory. Run from PowerShell without changing execution policies.

```powershell
$toolRoot = 'C:\path\to\new\GabeGTA6'
$gameRoot = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK'
$victory = Join-Path $toolRoot 'target\diag\victory.exe'
$shaders = Join-Path $gameRoot 'shaders.rpf'
$log = Join-Path $toolRoot 'gtx1080ti_mesh_pso_probe.txt'

$env:VICTORY_D3D12_ADAPTER = 'NVIDIA GeForce GTX 1080 Ti'
$env:VICTORY_HOST_WAVE = '32'
$env:VICTORY_HOST_RDNA = '0'
$env:VICTORY_D3D12_DEBUG = '1'
$env:VICTORY_TRANSLATE_ONLY = 'aa3a436371ee1190,cae2477d493c3988'
Remove-Item Env:\VICTORY_WARP -ErrorAction SilentlyContinue

& $victory translate $shaders --validate --pipelines --jobs 2 2>&1 |
    Tee-Object -FilePath $log
$exitCode = $LASTEXITCODE
Remove-Item Env:\VICTORY_TRANSLATE_ONLY -ErrorAction SilentlyContinue
Remove-Item Env:\VICTORY_D3D12_DEBUG -ErrorAction SilentlyContinue
Write-Host "Exit code: $exitCode"
Write-Host "Log: $log"
```

Expected log: `pipeline adapter` is GTX 1080 Ti and `pipeline fallbacks`
shows `mesh-as-compute true`, `barycentrics emulated true`. Review both
`pipelines` counters and any `pipeline:`/`validator:` error details.
`translate` may return exit code 0 even when individual shader failures
are listed; the failure summary is the source of truth.

Only after this bounded test is reviewed should more shader hashes be
selected from `gpu_pso_index.txt` for a wider comparison.
