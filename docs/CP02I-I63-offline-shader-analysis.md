# CP-02I I6.3 — private compute-shader instruction audit (no game run)

## Motivation

I6.2 identified a costly selected compute Dispatch (`a33242afca01d943`)
on the GTX 1080 Ti. It typically uses one group of `1x1x1` threads and
references a single declared resource; sampled exact Dispatch intervals
averaged ~0.75 ms and reached ~3.05 ms. This **does not prove** the shader
is spending that time on arithmetic: execution, internal waits, resource
access and GPU scheduling are not separated by timestamps.

The existing `victory-shader` GFX10 native decoder can inspect the **original
private `.cdxil` capture from I62-T2 locally**. I6.3 adds
`victory.exe shader-probe <local.cdxil>` and a PowerShell 5.1 launcher.
There is no title launch, change to GPU submission, memory budget or RAM
watchdog. No 120-second game test is required for this step.

The safe text report contains thread-group size, wave width, allocated VGPRs,
LDS bytes, declared resource *classes*, static reachable instruction counts,
memory, atomic, wait, barrier and branch counts, backward-branch loop
candidates and the 24 most common opcode *names*. It contains **no** native
words, disassembly, operands, file paths, game content or host DXIL.

Static loop candidates are not proof of iterations at runtime; indirect
branches, compiler patterns and decoder gaps limit this first-pass analysis.
The report cannot directly measure memory latency or prove what a GPU does.

## PowerShell 5.1 — run once, offline

Extract all of `GabeGTA6-I63-windows.zip`. This script tries both a nested
and flat I63 directory; it automatically looks for the original I62-T2
shader under your Downloads folder (both nested and flat I62 ZIP layouts).

```powershell
$base = Join-Path $env:USERPROFILE 'Downloads\GabeGTA6-I63-windows'
$root = Join-Path $base 'GabeGTA6-I63-windows'
$script = Join-Path $root 'scripts\i63-offline-shader-report.ps1'
if (-not (Test-Path -LiteralPath $script)) {
    $root = $base
    $script = Join-Path $root 'scripts\i63-offline-shader-report.ps1'
}
if (-not (Test-Path -LiteralPath $script)) { throw "I63 launcher not found: $script" }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$script" -SelfTest
if ($LASTEXITCODE -ne 0) { throw 'SelfTest failed' }
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$script"
```

If the I62 archive was extracted to a different location, specify **only
locally** the original file:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$script" `
    -ShaderFile 'C:\your\I62-T2-TargetCompute\private-shaders-DO-NOT-UPLOAD\a33242afca01d943.compute.cdxil'
```

Upload or paste **only**
`logs\I63-Offline-Shader\I63-safe-shader-report.txt`. Do not upload the
`.cdxil`, `.dxil`, private-shaders directory, game assets or raw ETL.

## What to decide from the report

1. Multiple backward branches with memory/atomic instructions suggest
   potential polling or traversal; check loop structure before optimizing.
2. No static backward branches does **not** rule out expensive memory latency,
   indirect control flow or GPU scheduling. It does narrow the hypothesis.
3. Compare memory/atomic/wait opcode counts with the shader's single-thread
   configuration. A 1-thread group may occupy a full GPU wave inefficiently.
4. Only after this offline evidence, choose an opt-in runtime A/B hypothesis.
   Preserve reference behaviour, 120-second matched tests and the existing
   500 MiB free-RAM watchdog (1-second polling) on all future bounded tests.
