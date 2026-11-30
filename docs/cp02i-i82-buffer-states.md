# I8.2 — host-buffer resource-state correctness (GTX 1080 Ti)

Status: **experimental, not gameplay-validated**. Separate branch derived from
I7.8 `e0425526875463e994e70e89860b6a8bb5845cb4`. The stable reference is
unchanged. This is a correctness experiment, **not an FPS optimization claim**.

## Why this path

The 2026-11-30 I8.1 A/B showed picture in both runs, three identical rejected
compute PSOs (`2da4beb386509b77`, `369cbe906ea72764`,
`02384a60fda6f2d0`) and no convincing improvement in heavy-scene FPS.
The A/B disabled I7.7 D3D12 debug inspection; it **cannot** establish whether
typed null descriptors reduced debug-layer error #646.

Another independently plausible source of missing draw contents is title-memory
host-buffer copies used first as unordered-access shader output and then as
vertex/index/constant/SRV/indirect input. Implicit D3D12 COMMON promotion does
not remove the need for correct state transitions between these uses within a
command list. The approach follows the primary implementation and tests of
[Marvisak/VIctory PR #334](https://github.com/Marvisak/VIctory/pull/334).
Unlike I7.8's texture-upload `COPY_DEST` experiment, this concerns
**buffer** `UNORDERED_ACCESS` and shader/draw reads. They are distinct paths.

## Implementation

- `VICTORY_I82_BUFFER_STATES=1` enables new tracking. Absent or `0` keeps I7.8
  GPU commands unchanged; one warning in stderr confirms activation in B.
- `HostList` tracks each `ID3D12Resource` buffer's first/current/last state.
  Every draw, dispatch, or argument-clamp starts a command generation. A UAV
  binding wins when the same command also references the buffer as a read.
- Explicit in-list barriers are inserted when the *next command* changes a
  buffer between `D3D12_RESOURCE_STATE_UNORDERED_ACCESS` and
  `D3D12_RESOURCE_STATE_GENERIC_READ`. A prelude makes the first transition
  from COMMON, while close returns every tracked buffer to COMMON for the
  next parallel-recorded command list.
- Covered references: root CBV/SRV, root SRV tables, root UAVs, ordinary SRV/UAV
  descriptor tables, vertex/index views, and root SRVs of indirect-argument
  clamp shaders. Existing *private scratch* indirect-buffer states remain
  managed by the I7.8 indirect subsystem, not by the new tracker.
- Known gap: dynamic descriptor indices chosen inside shaders cannot be
  attributed precisely to one host buffer; that route needs separate work.
- Pure Rust tests cover write-to-read-to-write and write-wins within one
  command. Windows CI compiles and runs the rest of the GPU/shader tests.

## Controlled A/B

The workflow builds an independent `GabeGTA6-I82-Windows` artifact. Extract its
**outer** GitHub Actions ZIP to `C:\Users\FireGreen\Downloads\GabeGTA6-I82-windows`
(the `scripts` and `target` directories must be immediately inside that folder).
Do not nest archives. Keep the existing I7.8 folder intact. Run from a normal,
non-admin Windows PowerShell 5.1 console:

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $runner = 'C:\Users\FireGreen\Downloads\GabeGTA6-I82-windows\scripts\i82-ab-buffer-states.ps1'
    $game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'
    if (-not (Test-Path -LiteralPath $runner -PathType Leaf)) { throw "Missing I8.2 runner: $runner" }
    if (-not (Test-Path -LiteralPath $game -PathType Leaf)) { throw "Missing local game executable: $game" }
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runner -GameExe $game
    if ($LASTEXITCODE -ne 0) { throw "I8.2 A/B runner failed with exit code $LASTEXITCODE" }
}
```

Both runs: Safe, Series S 720p, MipDrop 3, 512-MiB mesh output, I5.8 mesh
argument batching, I7.5 offline compute fallback, 120 seconds each, no
manual prologue markers. They share the title cache. Free physical RAM guard
**500 MiB polled every second**. The first run is the verified SHA256 I7.8
reference, the second is the CI I8.2 host with SHA256 verified against its
artifact manifest. Stop if unexpected graphical corruption or severe memory
pressure appears; the watchdog is not a guarantee of OS safety.

Preserve both `I47-shareable-logs.zip` files and the original stdout, stderr,
GPU/probe reports and memory CSVs. Do not send EXE/RPF/game shader binaries.
Without paired visual evidence, FPS changes alone cannot prove graphics
correctness; compare both pictures and especially recurring D3D12 state
warnings and dropped draws. The three Wave64-related PSO rejects may persist;
this I8.2 patch does **not** emulate Wave64.
