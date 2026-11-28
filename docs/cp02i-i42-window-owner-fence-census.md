# CP-02I I4.2 — first source-level GPU window-owner/fence census

Date: 2026-11-28. Experimental branch:
`diag-cp02i-i42-window-owner-fence-census`.

## What hardware actually showed before I4.2

I4.1's matched executable A/B logs on the GTX 1080 Ti reached the 2-GiB
system-RAM watchdog in **both** modes. Full-cover aliases fired 15 times
and avoided an estimated **60 MiB cumulatively**, not enough to account for
process private bytes around 19–20 GiB. Late memory lines reported about
2,376–2,432 MiB of loose windows retained by GPU command lists/passes.
The sets of descriptor-, Arc-, and COM-held resources overlap. An opt-in
2-GiB CPU-window budget cannot discard a buffer still referenced by GPU.
See [`cp02i-i41-gtx1080ti-ab-results.md`](cp02i-i41-gtx1080ti-ab-results.md).

## I4.2 scope: only measure, do not retire

The optional `VICTORY_I42_WINDOW_OWNERS=1` / `-OwnerCensus` obtains a
non-mutating read-locked snapshot of the current `LOOSE` title-memory
window registry once at each existing detailed memory line. It groups map
keys by `Arc<Shadow>` identity to count **unique GPU/CPU backings** and
subtracts the Arc reference contributed by *every* alias key.

Each backing belongs to exactly one of four disjoint groups:

1. Map-only: no observed extra Arc or COM owner.
2. External COM only: buffer has an additional COM reference (descriptor,
   host list or another consumer), but no extra `Arc<Shadow>` reference.
3. External Arc only: a list/pass/other code holds `Arc<Shadow>`, but the
   buffer has no extra observed COM reference.
4. Both COM and Arc retained: both sorts of external owner are present.

The census reports counts and backing bytes by group, named-key total,
unique count, alias-key count, and backings with placed/mapped/card-twin
and unsized-root properties. These auxiliary categories overlap and are
**not** additive with group totals or Windows Private Bytes. The host's
global submission STARTED/FINISHED counters are sampled **before and after**
the registry walk, not assigned to individual buffers. In particular,
`STARTED == FINISHED` does **not** prove a title-owned descriptor or
recorded-but-not-reset list can be destroyed. COM and Arc counts are
approximate under concurrent recording.

The new report **does not** touch resource lifecycle, list reset, shader
descriptors, GPU fences, title pages, textures, WDDM placement, the I3/I4
policies or default memory-copy behavior. The registry walk can cost CPU
time and must remain an opt-in diagnostic feature.

## CI acceptance

* A default-build unit test proves two named map aliases count as two
  ordinary Arc owners, not two GPU-list holders, and checks all four classes.
* The existing real WARP shader/fence test for I4.1 asserts that a shared
  backing appearing under two names plus two live GPU SRVs belongs to the
  both-COM-and-Arc group, then reads both SRVs after the registry keys and
  Arc owners are dropped; the GPU fence completes before descriptor changes.
* Clippy (default and diagnostics), all current Windows tests, existing
  WARP alias/descriptor tests and PowerShell 5.1 script self-test must pass.
* A diagnostic host ZIP containing only code, docs, scripts, executable and
  DirectX Agility SDK is produced; no title assets or Release workflow.

## One guarded real-hardware diagnostic run, only after green CI

Extract `GabeGTA6-I42-windows.zip` to a **new** folder. Preserve the old
I4/I4.1 ZIPs and logs. Use the previously verified **local** title file;
never upload it, game assets, cache, saves or protected keys.

```powershell
$root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I42-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" -SelfTest

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 -MemoryDiagnostics `
    -OwnerCensus -MaxSeconds 90 -LogDir "$root\logs\owners"

Compress-Archive -Path "$root\logs\owners" -DestinationPath "$root\I42-owner-logs.zip" -Force
```

No `-CoveringWindows`, `-MemoryPolicy` or `-WindowGrid1M` for this first
source-attribution run: the instrumentation should not be confounded by
other new memory behavior. The watchdog still terminates the host if free
physical RAM falls below 2 GiB. Stop manually if the machine becomes
unresponsive. `-ExecutionPolicy Bypass` applies to the child process only.

## Gate for a *real* RAM optimization after the capture

1. Determine how many of the 2.4 GiB backings are map-only and idle,
   Arc-held, COM-held, or both; compare snapshot time to stage and to
   STARTED/FINISHED. A GPU-list reference is not automatically a resource
   that is safe to discard after an old frame.
2. Inspect title list reset, descriptor generation/rebinding and host
   `RETIRED` queues in source, isolate one candidate with a measured owner.
3. Only then implement fence-safe reuse/retirement with WARP GPU readback
   across recorded, submitted, signaled and completed phases.
4. Require real RAM savings at matched loading stage, no added GPU TDR,
   no lost graphics update, and no re-upload thrash before making a new
   memory policy default. Do not optimize solely for time-to-watchdog.
