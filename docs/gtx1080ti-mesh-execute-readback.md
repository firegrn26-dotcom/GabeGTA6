# GTX 1080 Ti: real mesh-as-compute dispatch → draw → readback

Experimental branch: `diag-mesh-execute-readback`, based on
`diag-mesh-draw-pso`. This does not start a game or read proprietary assets.
The previous stable branch, P029–P032 build, and previous PSO-only diagnostic
are preserved.

## Why this test exists

On 27 November 2026 a GTX 1080 Ti successfully translated and validated 13/13
selected mesh programs, created 13/13 compute PSOs, and separately created
13/13 generated vertex+pixel graphics PSOs. Those were *creation* checks:
they did not execute a dispatch, cross a UAV barrier, run a draw, or inspect
rendered pixels.

## Test procedure

The `victory-shader` test executable includes a synthetic 32-lane triangle:

1. Lower native mesh IR to a compute shader (Pascal fallback).
2. Create a default-heap raw UAV buffer for 32 vertex + 32 primitive records.
3. Dispatch one thread group into the UAV.
4. Apply a UAV barrier and transition to non-pixel SRV state.
5. Bind the same buffer as `t<SLOT_MESH_OUT>` to the generated VS.
6. Draw 32 three-vertex primitives with a stub PS into a 16×16 RGBA32F target.
7. Copy both record buffer and target to READBACK memory, wait on a fence
   (30-second timeout), and inspect exact data.

Required record checks: first three positions of a half-screen triangle,
primitive indices `[0,1,2]`. The pixel inside the triangle must be
`[0,0,0,0]` (PS output); the pixel outside must retain the clear value
`[0.25,0.5,0.75,1]`. A successful PSO with a missing draw cannot pass.

Windows CI runs this on **WARP**:
`emit::tests::mesh_compute_generated_draw_executes_and_reads_back_on_warp`.
An opt-in sibling test runs on an explicitly selected **hardware adapter**:
`emit::tests::mesh_compute_generated_draw_executes_and_reads_back_on_hardware`.

## Running the physical GTX 1080 Ti test

Unzip the workflow artifact `GabeGTA6-windows.zip`. The package now includes
`target/diag/victory-mesh-tests.exe`, the same Rust unit-test executable
used by Windows CI. No Rust, Visual Studio, game files, administrator rights,
or antivirus exclusions are required on the user's PC.

PowerShell 5.1:

```powershell
$toolRoot = 'C:\Users\FireGreen\Downloads\GabeGTA6_MeshExecute_win64\GabeGTA6-windows'
$probe = Join-Path $toolRoot 'target\diag\victory-mesh-tests.exe'
$log = Join-Path $toolRoot 'gtx1080ti_mesh_execute_readback.txt'
if (-not (Test-Path -LiteralPath $probe)) { throw 'Missing victory-mesh-tests.exe' }
$env:VICTORY_MESH_HARDWARE_TEST = '1'
$env:VICTORY_D3D12_ADAPTER = 'NVIDIA GeForce GTX 1080 Ti'
Remove-Item Env:\VICTORY_WARP -ErrorAction SilentlyContinue
Remove-Item Env:\VICTORY_D3D12_WARP -ErrorAction SilentlyContinue
try {
    & $probe mesh_compute_generated_draw_executes_and_reads_back_on_hardware --nocapture --test-threads=1 2>&1 |
        Tee-Object -FilePath $log
    Write-Host "Exit code: $LASTEXITCODE"
} finally {
    Remove-Item Env:\VICTORY_MESH_HARDWARE_TEST -ErrorAction SilentlyContinue
}
Write-Host "Log: $log"
```

Expected: `1 passed; 0 failed`, including printed adapter and two pixel
values. A failing assertion or device-removal error **must** be reported
without treating previous successful PSO creation as evidence of execution.

## What this does not establish

- No real title shader is executed, no actual title meshlet or pixel-shader
  pairing is tested, and no Xbox graphics command stream is decoded.
- A passing synthetic test does not prove game boot, correct images, safety
  of unrelated executables, performance, or GTA VI PC availability.
- The project must still implement correct runtime binding, native PS pairing,
  deserialization of graphics command lists, and end-to-end title validation.
