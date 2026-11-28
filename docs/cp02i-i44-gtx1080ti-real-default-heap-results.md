# CP-02I I4.4 — real GTX 1080 Ti default Win32 heap boundary

Date: 2026-11-28. Owner-supplied `I44-default-heap-logs.zip`, one unique
hardware boot at `20261128-231812` (PowerShell local timestamp). Only
derived diagnostics, hashes and source-level deductions are recorded here;
the game files and any non-public SDK contents are excluded.

## Identity and scope

- Title executable SHA256:
  `E95020B2FA4A721DB3DF59FDECF75621730AC559D8835252F6C3B658D5A08993`.
- I4.4 host executable SHA256:
  `BB07FB836AD8B504F0B29028C65B473E1B2C2CE806235F144DE69BF3101E1421`.
- Windows build 26300; PowerShell 5.1.26100.9818; NVIDIA GTX 1080 Ti.
- Series S / Safe / 1280×720 / MipDrop 3; I3 CPU windows 2048 MiB;
  I4 memory diagnostics, I4.2 owner census, I4.3 pressure map and I4.4
  default heap summary enabled. I4 policy and I4.1 covering off.
- Same 2-GiB free-RAM watchdog with 1-s polling. No game/launcher
  application code, GPU lifetime, texture budget or safety floor changed.

The archive includes stderr, stdout, a memory CSV, GPU probe and
preflight, but **not the PowerShell exit/termination message**. The CSV
ends after **52 s** at private **23.28 GiB**, working set **21.60 GiB**,
and free physical **2.00 GiB** (two-decimal precision). This is consistent
with a watchdog-stop near its floor, not direct evidence of an exact
exit code. The log does not establish a usable rendered gameplay frame.

## Measured heap progression

The default process heap is queried with documented `GetProcessHeap`
and `HeapSummary` after the preexisting `VirtualQuery` memory map. Both
walks happen on a background diagnostics thread. The different counters
are **concurrent approximations, not matched per-allocation accounting**.

| Checkpoint, UTC | Default heap allocated / committed (MiB) | Heuristic 15.8-MiB private segments committed / resident (MiB) | HeapSummary time |
|---|---:|---:|---:|
| 20:18:24.66 | 1149 / 1245 | 773 / 764 | 134 ms |
| 20:18:34.99 | 1154 / 1247 | 776 / 767 | 138 ms |
| 20:18:45.54 | 1609 / 1739 | 1228 / 1215 | 270 ms |
| 20:18:58.89, pressure | **7770 / 8240** | **7493 / 7389** | **2191 ms** |

Last pre-spike to near-pressure deltas:

- Default Win32 process heap **+6161 MiB allocated**, **+6501 MiB
  committed**.
- The size-based `0xfd0000` private segments **+6265 MiB committed**,
  **+6174 MiB resident**.
- Difference of the *two committed growth measurements* is just 236 MiB
  across ~13 s; this strongly correlates the class with the default
  Windows heap's expansion. However `HeapSummary` is only an **aggregate**
  and the `VirtualQuery` class is determined by size and address: neither
  proves that any *particular* segment belongs to that heap.

The same I4.4 `memory by category` line before pressure reported
**~1073 MiB** for the tracked Rust global heap, far below the default
Win32 heap's ~7770 MiB allocated. These are not identical accounting
systems; their rough difference (~6.5 GiB) is a lead for allocations by
other host code, title middleware/CRT, Windows/D3D12 components or
driver code, **not attribution to one of them**.

In source, `victory-hle/src/modules/xmem.rs` exposes both
`XMemAllocDefault` (host `std::alloc` with a private header) and the
title's exported `__XMemAllocationHooks__`; the latter was observed as
present (`xmem allocation hooks found=true`). This is an avenue to
check, **not evidence that XMem called the default heap for 6 GiB**.
Many title CRT imports also pass through to `ucrtbase.dll`; host GPU
libraries and user-mode drivers can allocate through Win32 heaps too.

At pressure, the separate I4.2 `LOOSE`-backing owner census showed
562 COM+Arc-held backings / ~2412 MiB, still not eligible for blanket
early freeing. GPU dedicated local-memory usage was ~5631 MiB of
~10339 MiB budget, so a simple VRAM budget overflow is not supported.
Other map categories overlap and must not be summed as Private Bytes.

## Instrumentation cost, safety decision

The pressure map was requested at **20:18:56.202 UTC** with free
physical 2827 MiB and private 22424 MiB. The `VirtualQuery` map took
493 ms, and **`HeapSummary` took another 2191 ms** at peak allocation.
This is unacceptable for FPS measurement and could delay an already
RAM-constrained application. I4.4 was diagnostic only and should **not
be repeated without a specific new question**. No 500-MiB watchdog
override or GPU-resource retention experiment is justified by the log.

## Next evidence gate: allocation call stacks, not another RAM limit

1. Collect the *allocation call stacks* responsible for default-heap
   growth at the ~30–45-s loading transition, distinguishing runtime
   Rust allocations from guest CRT / XMem hooks, D3D12, user-mode
   NVIDIA driver, etc. Do not infer an owner from the heap name alone.
2. Microsoft documents **Windows Performance Recorder (WPR) Heap**
   tracing using per-image `-HeapTracingConfig`, and **UMDH/GFlags**
   with a user-mode stack-trace database. Both are potentially heavy,
   require preparation and can affect timing / memory. WPR configuration
   persists in IFEO until explicitly disabled; **cleanup must be
   guaranteed and recoverable**. A short, guarded trace should use
   a **higher stop margin** than 2 GiB free physical RAM, e.g. 6–8 GiB,
   and should avoid running the costly I4.4 `-HeapBoundary` concurrently.
3. Verify trace-tool availability and administrator requirements on the
   Windows host before any such test. Do not alter IFEO or install tracing
   tools silently. Protect raw ETL data (which may contain module names,
   paths and call-stack addresses) and share only a necessary sanitized
   summary, not game assets. If no safe stack trace is feasible, a
   narrow, opt-in source-level XMem/CRT boundary census is an alternative
   but is **less conclusive**.
4. After a top call stack and owner lifetime is identified, make *one*
   owner-specific bounded optimization. Validate no premature GPU frees,
   fences, WARP readback correctness, host/private/physical RAM and
   frame-time cost on a matched clean-desktop hardware run. Continue
   prioritizing performance and RAM stability before image quality.

Official Windows references:

- [WPR recording for heap analysis](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/recording-for-heap-analysis)
- [WPR command-line options, including HeapTracingConfig cleanup](https://learn.microsoft.com/en-us/windows-hardware/test/wpt/wpr-command-line-options)
- [UMDH user-mode memory leak tracing](https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/using-umdh-to-find-a-user-mode-memory-leak)
- [HeapSummary API](https://learn.microsoft.com/en-us/windows/win32/api/heapapi/nf-heapapi-heapsummary)
