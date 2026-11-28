# CP-02E — GTX 1080 Ti first-boot smoke test

Branch: `diag-cp02e-firstboot-gtx1080ti`, based on the verified CP-02D
`diag-cp02d-list-abi-array-bounds` tree. This is a controlled **attempt**
to boot a user's own local copy; no GTA VI boot/frame/FPS is claimed by
source code, a Windows build, a GPU synthetic test or this document.

## Scope and safeguards

- Target: Windows 11 x64, GTX 1080 Ti 11 GiB, Ryzen 7000, 32 GiB RAM,
  Windows PowerShell **5.1** (the user's existing Rust/MSVC need not be used).
- `scripts/first-boot-1080ti.ps1` checks a complete diagnostic ZIP, the
  host's x64 executable, D3D12 Agility DLL, local game executable path,
  GPU identity, EXE SHA-256 and `victory.exe gpu`. It places logs and shader
  cache **outside** the game directory, as its siblings on local storage.
- `-Run` is explicit. Without it only preflight/GPU checks run. `-ScanExe`
  optionally requests a Microsoft Defender custom scan of the executable;
  a clean scan cannot prove provenance or safety of an unknown executable.
- First boot reuses the existing `play-1060.ps1` Pascal/Series S route:
  1280x720, `-Safe`, render scale 0.5, texture mip-drop 3, GPU/HUD logging.
  It intentionally caps duration to **180 seconds** by default and stops
  if free physical RAM falls below 2 GiB. New optional `-MaxSeconds` and
  `-LogDir` parameters preserve old behavior when unused.
- No game binaries, archives, textures or personal paths are committed,
  uploaded, hashed in a public service, or attached to Actions. Hashes of
  the local executable exist **only in local log files**.

The official Windows port is not supplied by Rockstar. The source fork's
README documents a different contributor's GTX 1060 experimental title
startup, user-selection screen and 1.5–4 FPS in the prologue. That account
is not a verified test on this user's GTX 1080 Ti, and it does not resolve
graphics PSO `E_NOTIMPL`, root resources, barriers or WARP indirect-count
failures.

## Install and start (replace the paths with your own local folders)

Unzip the **verified standalone Windows diagnostic package** to one
directory, keeping `scripts/`, `target/diag/` and `target/diag/D3D12/`
together. In a non-elevated **Windows PowerShell 5.1** session:

```powershell
$root = 'C:\Path\To\GTA6_CP02E'
$game = 'D:\Games\YourOwnGTA6\game_scarlett_master.exe'
& "$root\scripts\first-boot-1080ti.ps1" -GameExe $game -ScanExe
# Only if the preflight succeeded and you trust the local executable:
& "$root\scripts\first-boot-1080ti.ps1" -GameExe $game -Run -MaxSeconds 180
```

The first command **never** launches the game. The second invokes the
port and stops automatically after three minutes, or earlier when system
memory is low. Once the console-user-selection screen appears, press
Enter in the game window; no keyboard injection is enabled by default.

Diagnostics written next to the game directory (not inside it):

- `GTA6_CP02E_logs/cp02e-preflight-*.txt`: GPU, environment, host/title
  executable SHA-256 (paths and hashes can be redacted before sharing).
- `GTA6_CP02E_logs/cp02e-gpu-*.txt`: host GPU capabilities.
- `GTA6_CP02E_logs/cp02e-first-boot-*.stdout.log` and `*.stderr.log`: 
  title runtime and D3D12 diagnostics.
- `GTA6_CP02E_logs/cp02e-first-boot-*.memory.csv`: elapsed seconds,
  committed/private memory and free host RAM.

**User involvement:** install nothing; use only the one verified bundle,
run the prepared PS5.1 commands, then share **logs**, not title assets.
For crashes or TDR, stop the attempt and preserve all logs. Do not repeat
with aggressive graphics settings until this first result is analyzed.

## Verification gate

Windows CI runs the PS5.1 `-SelfTest` parser without game files, alongside
the existing WARP/ABI and workspace checks. Windows build must include both
launch scripts, the GPU probe executable and Agility DLLs. Neither CI nor
build is a real title launch. CP-02E boot/frame checks remain open until a
physical Windows result is supplied.
