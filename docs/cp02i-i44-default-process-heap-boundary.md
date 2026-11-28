# CP-02I I4.4: Win32 default process heap boundary

Date: 2026-11-28. Experimental branch:
`diag-cp02i-i44-default-heap-boundary`.

## Evidence and question

The two GTX 1080 Ti I4.3 captures are documented in
[`cp02i-i43-gtx1080ti-background-vs-clean-results.md`](cp02i-i43-gtx1080ti-background-vs-clean-results.md).
The clean-desktop near-pressure `VirtualQuery` snapshot classified
7427 MiB committed (7326 MiB resident) in high-address, `MEM_PRIVATE`
allocations with a whole allocation span of exactly `0xfd0000`
(15.8125 MiB), vs 1199 MiB committed (1187 MiB resident) ~11 s earlier.
This is a *size-based heuristic*, not an allocator, driver, heap or
call-stack attribution. The Rust global-allocation tracker recorded
only ~1084 MiB in all Rust code, also not a complete process accounting.

I4.4 tests one specific boundary: **how much of the process's memory
belongs to its default Win32 heap** at each existing normal/pressure map
checkpoint? The result can rule in or rule out the default heap as a
large contributor. It does **not** identify the owner of the 15.8-MiB
population or prove that any address in that population belongs to the
default heap. A further opt-in allocation-site trace may still be needed.

## Narrow implementation

`-HeapBoundary` sets `VICTORY_I44_DEFAULT_HEAP=1` in the child host.
It must be used with the **existing** `-PressureMap -OwnerCensus
-WindowBudgetMB 2048` Safe profile. In the existing background memory-map
thread, **after** each completed `VirtualQuery`/sampled-residency map:

1. `GetProcessHeap` obtains only the process default heap, whose lifetime
   is maintained by the operating system.
2. `HeapSummary` with a correctly sized x64 `HEAP_SUMMARY` returns the
   default heap's allocated, committed, reserved and maximum reserve bytes.
3. Log those four counters in MiB and the duration of the native call,
   or log an explicit unavailable message. The stats are approximate in
   a concurrently allocating process and cannot be added directly to
   title windows or the `VirtualQuery` categories.

Do **not** use `HeapWalk`, `HeapCompact`, `HeapFree`, `HeapDestroy`,
`GetProcessHeaps` handles, hooks into allocation paths, or a registry
change in this block. [Microsoft warns](https://learn.microsoft.com/en-us/windows/win32/api/heapapi/nf-heapapi-getprocessheaps)
that handles from `GetProcessHeaps` can be invalidated when other code
destroys private heaps. `HeapSummary` is a documented read-only operation
for a heap handle ([API](https://learn.microsoft.com/en-us/windows/win32/api/heapapi/nf-heapapi-heapsummary),
[structure](https://learn.microsoft.com/en-us/windows/win32/api/heapapi/ns-heapapi-heap_summary));
the API's minimum supported Windows build is 20348, below the owner's
observed build 26300. It can still take time or fail; the duration and
failure are logged without claiming measurement on failure.

There is no change to texture data, GPU allocations, owner lifetimes,
fences, memory cap, resolution, caches, title files or save data. The
normal/pressure address-space walks already used by I4.3 remain.
The 2-GiB physical-RAM watchdog and its **1-s** polling are mandatory.
This is diagnostic **only**, not a performance or RAM fix.

Log marker:

`CP-02I I4.4 default process heap (MiB, not all host heaps): allocated ... committed ... reserved ... maximum reserve ...; query ... ms`

Align this with the preceding `memory map` and nearby process-private
line; repeat at the next map checkpoint to determine the default heap's
change. If the default heap remains small while the size-based private
segment class expands rapidly, focus subsequent attribution on other
Win32 private heaps, direct `VirtualAlloc` calls and driver/third-party
allocations, rather than assuming Rust or the default heap is at fault.

## Windows CI gate

- x64 structure size of `HEAP_SUMMARY` is 40 bytes, and a safe current-
  process `GetProcessHeap`/`HeapSummary` smoke test succeeds without a
  game or GPU.
- Windows PowerShell 5.1 `-SelfTest` proves that the new environment
  variable is absent from I4.3 and all prior profiles; I4.4 keeps Safe,
  the 2048-MiB window budget, previous owner census/pressure flags,
  2-GiB watchdog and 1-s polling, without enabling earlier memory
  policy or covering windows.
- Existing Clippy, default/diagnostic unit tests and GPU WARP/alias/
  descriptor/fence/readback coverage pass.
- Only a separate `GabeGTA6-I44-Windows` CI artifact is published on
  this branch; no Release workflow or title data is touched.

## One guarded hardware trial after all CI gates pass

Use a new directory containing the verified I4.4 ZIP, after closing
unnecessary background applications and saving other work. Do not use
the old 500-MiB watchdog or any different memory experiment. Keep the
same game executable locally, without uploading game files.

```powershell
$root = 'C:\Users\FireGreen\Downloads\GabeGTA6-I44-windows'
$game = 'C:\Users\FireGreen\Downloads\ИСК\GTA6.Xbox.v1.0.2.1-CYBERLEEK\game_scarlett_master.exe'

powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\first-boot-1080ti.ps1" -SelfTest

powershell.exe -NoProfile -ExecutionPolicy Bypass `
    -File "$root\scripts\first-boot-1080ti.ps1" `
    -GameExe "$game" -Run -WindowBudgetMB 2048 `
    -MemoryDiagnostics -OwnerCensus -PressureMap -HeapBoundary `
    -MaxSeconds 90 -LogDir "$root\logs\default-heap"

Compress-Archive -Path "$root\logs\default-heap" `
    -DestinationPath "$root\I44-default-heap-logs.zip" -Force
```

Record the native call time, process private/working-set and 15.8-MiB
segment progression. Stop if the PC is unresponsive; the normal guard
may kill the child early. No FPS/graphics acceptance claim is possible
until the source of allocation growth is identified and corrected.
