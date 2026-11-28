# CP-02I I4.9 — WPR ETL heap attribution and isolated DRED-breadcrumb A/B

Date: 2026-11-29. Experimental branch: `diag-cp02i-i49-dred-breadcrumb-ab`.
Parent: I4.8.2 commit `7b7087eef31de3f4e53b39cb1292b2aa8fa5775c`.
Priority: memory stability/performance before graphics; do not touch protected branches.

## Real evidence (owner GTX 1080 Ti, 32 GiB system RAM)

The owner provided three small files: `heap-images.txt`, `heap-stacks.txt`
and `I48-heap-report.zip`, generated from one *existing* 2.03-GiB
`I45-heap-allocation-stacks.etl`, I4.8 one-command/WPR game run
`I47-20261129-015838`. Only text summaries were analyzed; never ship/upload
the ETL or game files.

Export succeeded on the owner's installed Windows Performance Toolkit with:
`xperf -i <ETL> -o <TXT> -symbols -a heap -images -top 30` and
`-symbols -a heap -stacks -top 30`. `-images` is plural; `-symbols`
is required (both earlier incompatibilities were corrected in I4.8.2).

The main game instance is `victory.exe` PID **8664**. A second instance
PID **26976** appears in the trace with only **517.6 KiB** outstanding; do
not mistake it for the game.

| Main process / Xperf heap metric | Observed |
| --- | ---: |
| Total alloc operations | 46,357,793 |
| Cumulative allocated | 18,354,677.1 KiB (not net memory) |
| Outstanding heap allocation count | 7,571,974 |
| Outstanding heap bytes | 4,487,987.4 KiB (~4.28 GiB) |
| Largest single allocation-stack group outstanding | 2,753,636.0 KiB (~2.63 GiB) |
| Largest group's still-outstanding allocations | 3,394,705 |

The dominant group runs **from our D3D12 ResourceBarrier call via
D3D12Core.dll's DRED auto-breadcrumb injection into NVIDIA's
`nvwgf2umx.dll` heap allocation**. Additional material stacks at
~252 MiB, ~168 MiB and ~157 MiB also pass through
`Dred::CAutoBreadcrumbs::PlaceBreadcrumb`; an
`ExecuteIndirect` path is also present. Another ~314-MiB stack begins
with `victory.exe` without an NVIDIA frame. Xperf cannot decode most
game/NVIDIA symbols (`victory.exe!?`, `nvwgf2umx.dll!?`), so precise
functions/ownership beyond the named runtime calls remain unresolved.

**Critical caveats:**

- `heap-images.txt` attributes 100% to `ntdll.dll` because Xperf groups
  by the *top* allocation frame; it is not proof ntdll caused the memory.
  The full stacks are necessary for attribution.
- Xperf printed `Unable to query stack top at 1938944us`. Its 30 largest
  stack groups sum to more than its global outstanding heap number; do
  not sum these groups as independent memory partitions, infer leak size
  from their sum, or infer the 2.63-GiB grouping is the marginal cost of
  breadcrumbs.
- WPR stopped at the recorder's 6-GiB **free-RAM** safety margin
  ~54 seconds after start, whereas the game continued until its
  independent 500-MiB watchdog. This heap snapshot does **not** account
  for the full later 23–25 GiB private memory and does not replace
  mapped/VirtualAlloc/COM/Rust census. Nor does any of this prove a driver
  bug or a GPU object leak.
- `VICTORY_D3D12_DRED=light` is explicitly set by
  `scripts/first-boot-1080ti.ps1` in every prior I4.x tested profile.
  In `crates/victory-gpu/src/host.rs`, `dred_light()` calls
  `SetAutoBreadcrumbsEnablement(D3D12_DRED_ENABLEMENT_FORCED_ON)`.
  This makes breadcrumbs a **strong, directly testable hypothesis**,
  not a proven sole explanation for RAM growth.
- Device-removed *page-fault* reporting remains enabled for both arms.

## I4.9 isolated change

Keep the historical A/control arm exactly as before:
`DRED=light`, with auto-breadcrumbs *forced on*.

Add opt-in `-DredFaults` as the **B/treatment arm** in both
`first-boot-1080ti.ps1` and the established one-command controller
`i47-one-command-1080ti.ps1`. This sets
`VICTORY_D3D12_DRED=faults`; the host explicitly configures
`D3D12_DRED_ENABLEMENT_FORCED_OFF` for auto-breadcrumbs **before
device creation** while continuing `SetPageFaultEnablement(FORCED_ON)`.
The host previously left auto-breadcrumbs system-controlled for
`faults`, which could be re-enabled by Windows after GPU instability.

No change to GPU resources, fences, command semantics, game assets,
rendering quality, title memory windows or VRAM residency. All bounded
tests still enforce **500 MiB free physical RAM sampled every 1 s**
(the user's requested threshold; it **does not guarantee OS safety**).
Same Safe 1280x720, MipDrop3, 2048-MiB CPU window budget,
OwnerCensus and MemoryDiagnostics. Both test arms use **no WPR** to
avoid 2-GiB ETL generation, large tracing overhead or UAC.
No elevated game process. Use different `-LogDir` per arm and retain
all logs.

## Owner first A/B commands (Windows PowerShell 5.1, non-admin)

After extracting the CI-provided `GabeGTA6-I49-windows.zip`, locate
the folder containing `scripts` and `target\diag\victory.exe`.
Set `$root` to that folder and `$game` to the existing local game EXE.

Self-test, no game:
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" -SelfTest
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -SelfTest
```

A (historical DRED light), one command:
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -GameExe "$game" -MaxSeconds 90 -LogDir "$root\logs\I49-A-dred-light"
```

B (new DRED faults-only), one command:
```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\i47-one-command-1080ti.ps1" -GameExe "$game" -DredFaults -MaxSeconds 90 -LogDir "$root\logs\I49-B-dred-faults"
```

Each command automatically makes its own `I47-shareable-logs.zip`.
Provide **both small ZIPs**; retain game, ETL, shader cache and save data
locally. Do not run two game instances simultaneously. Close other
programs if possible and use the same background conditions for A/B.

Compare time-normalized process Private MiB, Windows free physical RAM,
Windows heap committed/resident, successful boot stage and error logs,
and optionally frame timing. A strict improvement requires reproducible
*lower RAM use at matched progress* with no new crashes/artifacts.
If no improvement, the DRED stack association is not sufficient; return
to allocation/fence/command-list retention investigation.

## Sources

- [Microsoft DRED guidance](https://learn.microsoft.com/en-us/windows/win32/direct3d12/use-dred):
  auto-breadcrumbs are diagnostic and incur CPU/GPU and memory overhead.
- [DRED enablement semantics](https://learn.microsoft.com/en-us/windows/win32/api/d3d12/ne-d3d12-d3d12_dred_enablement):
  FORCED_OFF vs SYSTEM_CONTROLLED vs FORCED_ON.
- [DRED settings before creating a D3D12 device](https://learn.microsoft.com/en-us/windows/win32/api/d3d12/nn-d3d12-id3d12deviceremovedextendeddatasettings).
- Previous project findings: `docs/cp02i-i48-two-i47-real-runs-offline-wpr-attribution.md`.

## Status

- Windows ETL report obtained and attributed: **done** (actual owner run).
- I4.9 source switches and regression tests: pending CI verification.
- Performance and memory benefit on GTX 1080 Ti: **not yet tested**.
- Keep graphics quality changes frozen until memory diagnosis stabilizes.
