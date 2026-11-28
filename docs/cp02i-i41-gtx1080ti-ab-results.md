# CP-02I I4.1 — actual GTX 1080 Ti A/B: full-cover window sharing

Date: 2026-11-28 (20:28–20:30 Moscow time). Tested branch:
`diag-cp02i-i41-covering-window-reuse`, commit
`fb037787780d694fc563f86a611f20ae87c8432d`.

## Source and controls

The user ran the actual I4.1 Windows CI artifact on Windows 11 build 26300,
PowerShell 5.1, 32 GiB system RAM and NVIDIA GTX 1080 Ti (11,107 MiB
reported). Both runs used the **same binary** with SHA-256
`0cbc4d8b60f2fe8d5ca38650bd83c203eb18e6376649991263db862b4086ad4a`,
the same title executable hash `e95020b2fa4a721db3df59fdecf75621730ac559d8835252f6c3b658d5a08993`,
Series S, 1280x720, Safe, MipDrop 3, 2048-MiB optional CPU-window budget,
I4 memory census, 90-second cap and 2-GiB free-RAM watchdog. Neither test
enabled the I4 early-memory policy or 1-MiB window grid. **Only** B enabled
`-CoveringWindows` (`VICTORY_I41_COVERING_WINDOWS=1`).

Source: user-supplied `I41-AB-logs.zip`, archive SHA-256
`37a526316f0dfe08af27a56b4f86c3c0d68fad080afb2350aea10f36ad5efed0`.
The ZIP contains A/B `memory.csv`, `stderr.log`, `stdout.log`, preflight and
GPU reports. Only diagnostic text is analyzed; do not publish title files,
image caches, saves, shaders, or other game assets.

## Script watchdog samples

All process-memory columns below are **GiB** from the script's 3-second
sampling; GPU counters further below are **MiB** from independent diagnostic
lines. Samples are not synchronized to the same game frame or loading phase.

| Script metric | A reference | B covering |
| --- | ---: | ---: |
| Free physical RAM at 3 s | 13.72 GiB | 16.03 GiB |
| Private at 3 s | 5.85 GiB | 5.84 GiB |
| Last CSV sample | 40 s | 43 s |
| Private at last sample | 19.04 GiB | 20.03 GiB |
| Working set at last sample | 17.83 GiB | 18.81 GiB |
| Free physical RAM at last sample | 1.79 GiB | 1.15 GiB |
| End state | 2-GiB watchdog | 2-GiB watchdog |

B started with **2.31 GiB more available host RAM** and ran about three
seconds longer before the watchdog; this alone is **not** a speedup or RAM
improvement. B progressed further into scene initialization and held more
live data by its last sample. Comparing last-sample Private Bytes as an
isolated treatment effect would likewise be invalid.

## Exact GPU/window observations

The last available detailed `copystat` snapshots were recorded about 38 s
for A and 43 s for B. They represent different loading progress and are
shown for ownership scale, **not** as a controlled apples-to-apples delta:

| GPU/copy counter (MiB unless noted) | A | B |
| --- | ---: | ---: |
| Loose title-window copies (unique backings) | 2,584 | 2,448 |
| Distinct title address bytes covered by loose copies | 2,184 | 2,180 |
| Overlapping coverage | 400 | 268 |
| Loose copies held by command lists/passes | 2,376 | 2,432 |
| Unsized root-window backings | 796 | 1,108 |
| All host title-memory copies | 3,262 | 3,183 |
| CPU window pages ever copied | 1,388 | 1,417 |
| Host texture-render/write copies | 672 | 738 |
| Title-filled texture copies | 2,069 | 2,235 |
| Texture pool blocks | 2,880 | 2,432 |
| Staging pool blocks | 576 | 256 |
| GPU LOCAL in use (budget 10,339 MiB) | 5,289 | 4,858 |
| GPU NON_LOCAL/shared in use | 5,483 | 5,111 |
| Host command lists never reset (count) | 308 | 358 |
| **Full-cover alias names made since start (count)** | **0** | **15** |
| **Separate window allocations avoided, cumulative estimate** | **0** | **60 MiB** |

B's I4.1 branch **actually fired on real hardware**. It created 15 named
aliases to already-existing backings and avoided an estimated cumulative
60 MiB in would-be allocations. The counter does not report concurrently
resident physical bytes saved, and the observed 136-MiB difference between
late snapshots of unique window backings is **not** a measured causal saving:
the loading stages differ. Overlapping windows remain in both modes.

The vast majority of window buffers remain bound: about 2.4 GiB retained
by GPU lists/passes in each late snapshot, despite a 2-GiB soft window
budget. The budget cannot evict memory with outstanding GPU references.
There is no evidence that VRAM exhausted its LOCAL budget. DXGI LOCAL and
NON_LOCAL usage are segment residency numbers and **must not be added** to
the process's Working Set or Private Bytes.

## Other ownership findings and negative evidence

* A's last recorded `VirtualQuery` census (before the GPU-window surge)
  showed the resident title-page views at 2,838 MiB, private process heap
  segments at 1,217 MiB, and write-combined GPU mappings at 1,122 MiB.
  B's last census was at an earlier scene stage, so the raw census sizes
  cannot be used to claim that I4.1 reduced those classes.
* Both tests report a 3,977-MiB title-page pool reserved with **zero
  resident pages**. Its reservation is not four GiB of physical RAM.
* DirectStorage I4 intermediate-live/peak/allocation counts remain **zero**
  in both captures. There is still no evidence to prioritize the optional
  intermediate admission mechanism for this particular scene transition.
* Neither stderr contained a log-level `ERROR`, device-removed signature,
  or observed title panic. Existing warnings include unsupported shader
  translation/root resources, texture re-upload, and unmirrored placed UAV
  views. The direct exit reason is **our memory watchdog**, not a verified
  title exception or a successful rendered frame.
* These runs enabled periodic `VirtualQuery` walks and are not meaningful
  FPS/performance benchmarks.

## Decision and next checkpoint

**I4.1 is confirmed functional but is NOT a solution for 32-GiB RAM hosts.**
The savings opportunity represented by complete containment is too small
to relieve a process reaching roughly 19–20 GiB private bytes under a
2-GiB-free guard. Do not turn I4.1 on by default solely from these logs;
retain the option and its existing Windows/WARP regression test.

Next, scope a separate **CP-02I I4.2 owner-and-fence census** before changing
retirement behavior:

1. Quantify unique window buffers retained by descriptors, active GPU lists,
   unsignaled fences, and idle-but-not-reset lists. Separate overlapping
   owner sets and live bytes from cumulative allocation counters.
2. For each large owner class, identify the last submission fence and
   whether recycling can safely wait for completion. Never free a resource
   that a descriptor or in-flight list can still reference.
3. Profile host texture mirrors/title-page views, staging and pool blocks
   as separate overlapping categories. The title-filled texture-copy path
   reported ~2.1–2.2 GiB late, but many copies are `placed`; their mapped
   title pages must not be mistaken for duplicate committed host allocations.
4. Test any future retirement/reuse mechanism on Windows WARP with a shader
   reading the old resource across recorded-list/submission/fence boundaries,
   and preserve the existing 2-GiB host watchdog in real tests.
5. Control starting free RAM and compare by game loading stage/frame,
   not simply seconds or time to watchdog. An actual RAM win must sustain
   substantially lower Private Bytes/Working Set through the same stage.

Do **not** force-recycle title buffers on a timer, tighten the 2-GiB soft
window cap, alter the title's assets, or move the whole CPU shadow into VRAM
based only on the adapter's unused LOCAL budget. Earlier 1-MiB-grid and
short-retention tests produced overlap/churn, not proven physical savings.
