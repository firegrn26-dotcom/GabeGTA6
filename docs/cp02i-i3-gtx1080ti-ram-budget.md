# CP-02I I3 — GTX 1080 Ti CPU-window RAM budget A/B

This is an **opt-in, guarded diagnostic** of the host CPU copies of title memory.
It is not a graphics repair or a promised FPS increase. The gameplay executable
and its archives stay on the user's PC, outside this bundle and GitHub.

## Preflight

1. Extract the verified `GabeGTA6-windows` artifact into a **new** folder;
   never overwrite the earlier working baseline or the user's edited launcher.
2. Verify the supplied SHA256 for the downloaded archive and the bundled
   `target/diag/victory.exe`. Keep the Windows DirectX Agility `D3D12/` folder
   next to `victory.exe`.
3. Use PowerShell 5.1. Set `$root` to the **inner `GabeGTA6` folder** of the
   new package and `$game` to the user's **own** local
   `game_scarlett_master.exe`. Never copy the game into this test folder.
4. `-Run` starts experimental title code. Close other heavy software, keep a
   system pagefile, disable overlays if they interfere, and stop at the first
   TDR/driver reset, repeated rendering failure, unusual heat or instability.

```powershell
$root = 'C:\GTA6-I3\GabeGTA6'
$game = 'D:\MyGame\game_scarlett_master.exe'

# Parser and guarded-presets check; does not launch the game.
& "$root\scripts\first-boot-1080ti.ps1" -SelfTest

# Preflight only; records GPU and host hash, does not launch the game.
& "$root\scripts\first-boot-1080ti.ps1" -GameExe $game

# A: unchanged Safe profile. Hard stop at 90 s / <2 GiB free physical RAM.
& "$root\scripts\first-boot-1080ti.ps1" -GameExe $game -Run `
  -MaxSeconds 90 -LogDir "$root\logs\A-default"

# B: identical Safe profile plus 2-GiB opt-in window budget in Watch/High.
& "$root\scripts\first-boot-1080ti.ps1" -GameExe $game -Run `
  -MaxSeconds 90 -WindowBudgetMB 2048 -LogDir "$root\logs\B-i3-2048"
```

The launcher always preserves `MinFreeGB=2` and aborts on time limit. `0`
or an omitted `-WindowBudgetMB` disables I3; budget affects only RAM Watch/High,
not Calm. The sweep only targets old windows with no live CPU-list/descriptor/
resource owners, and **never forces GPU-pinned windows out**. A stricter cap can
cause recopying and **lower** FPS; that is why this is opt-in and must be A/B
tested. `-Performance`, `-WindowGrid1M`, and unrelated graphics/adapter knobs
are deliberately omitted so both legs use the same conservative profile.

## Evidence and limits

Compare the same fixed title stage and cache warmness. A-first can warm the
shader cache, so this first A/B is only a screening run: if feasible repeat
an A leg after B to detect time/cache drift before claiming a speed-up.

For each leg preserve exactly the three generated `*.stdout.log`,
`*.stderr.log`, and `*.memory.csv` files and write down visible scene/frame
stage, approximate time to stop, and any GPU reset. Optional `cp02e-preflight`
contains absolute local paths and game hash; it is **not needed for upload**.
Zip **only the six text files** for analysis. No title EXE/RPF, shader cache,
title keys, saves or screenshot of private desktop paths.

Metrics to review: initial free RAM, minimum free RAM, peak private and working
set, stop reason, RAM-band transitions, total/unique/alias window allocations,
GPU `HEAP_VIEWS_ELSEWHERE`, rendered-frame telemetry (not just Present count),
and whether the same scene was reached. A 2-GiB watchdog stop is **not** a
native title crash and a synthetic CI PASS is **not** game-rendered FPS.
