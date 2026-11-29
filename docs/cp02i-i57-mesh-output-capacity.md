# CP-02I I5.7: 256-MiB mesh-output buffer, single opt-in comparison

## Why this experiment

The two I5.6 120-second runs both reached their time limits with the original
500-MiB free-RAM guard. CPU usage reported by the tester was 20–30%; the
prologue alternates gameplay and short in-game cinematic sequences. This
variation limits direct time-based comparisons.

Nevertheless, the I5.6 count-gated test B had a worse title-Present rate
than reference A in the heavy portion: approximately 2.77/s versus 4.40/s.
The host's average **submission-completion wait**, not hardware GPU time,
was roughly 367 ms/frame (B) versus 189 ms/frame (A). CountBuffer reads per
slice are a plausible cause, not proven by these logs. The CountGate remains
**off** in I5.7; do not enable `-MeshCountGate` for this comparison.

`crates/victory-gpu/src/draw.rs::mesh_out()` already supports setting the
output buffer with `VICTORY_MESH_OUT_MB` (64 MiB by default, valid 1–1024).
`mesh_as_compute_indirect` splits each possible mesh record into up to
`ceil(65,535 / capacity)` slices, where capacity depends on buffer size
and shader output bytes per group. The I5.4/I5.5 CPU bounds saw a median
of roughly 12–14 potential slices per indirect call in heavy windows,
with some reaching 39–43. Those are CPU-side upper bounds, not verified
active GPU groups.

Raising the output buffer to 256 MiB may increase groups per slice and
reduce command/barrier repetition, with exactly the same per-group output
layout. It can also use about 192 MiB more GPU memory and may or may not
change performance. This is a capacity experiment, **not** a proven fix.

## Changes

- New optional `-MeshOutputMB` launcher parameter. Default 64 MiB passes
  no new environment variable, preserving the reference behavior.
- 256 MiB sets `VICTORY_MESH_OUT_MB=256` in the launched host only.
- Same Safe + `-DredFaults`/1280x720/2-GiB window budget and I4 census.
- All bounded profiles, including 120 seconds, retain exactly the existing
  **500-MiB free-memory watchdog polled every second**. No other guards.
- All GPU timestamp hotspot and phase instrumentation OFF for performance
  comparisons. CountGate OFF.

## One next 120-second Windows test

The existing I5.6 A run already serves as a 64-MiB reference. Do not repeat
that completed test just to check the new option. If the new result looks
promising, a same-build 64/256 confirmation can follow later to account for
changing scenes and cache state.

Unzip `GabeGTA6-I57-windows.zip` and use an ordinary non-admin Windows
PowerShell 5.1 console. The code handles both common extraction layouts.

```powershell
$ErrorActionPreference = 'Stop'
$base = 'C:\Users\FireGreen\Downloads\GabeGTA6-I57-windows'
$root = Join-Path $base 'GabeGTA6-I57-windows'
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
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$launcher" `
    -GameExe "$game" `
    -DredFaults `
    -MeshOutputMB 256 `
    -MaxSeconds 120 `
    -LogDir "$root\logs\I57-Mesh256-120s"
```

At the user-selection screen, press Enter as in earlier tests. Share only:

`$root\logs\I57-Mesh256-120s\I47-shareable-logs.zip`

Do not upload raw ETL, game assets or caches. Note approximately when
gameplay and cinematics appeared, because the title-Present heartbeat
is **not** verified rendered FPS and different scenes cannot be compared
as if their GPU workloads were identical.
