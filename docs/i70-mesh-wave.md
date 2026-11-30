# I7.0: experimental GPU-indirect mesh waves (GTX 1080 Ti)

This branch changes only the opt-in mesh fallback, and preserves I5.8 by
default. Do not mistake this for the already disproven I5.6 `MeshCountGate`
or I6.0 `MeshBatchCountGate` experiments.

## Prior evidence (do not repeat unchanged controls)

- I5.6 single-slice count gate: regressed heavily.
- I6.0 per-slice batched count gate: previously regressed; recent matched
  45–115-second A/B: 8.215 vs 6.965 title presents per second, and GPU wait
  median 94.9 vs 129.7 ms (lower is better). **Not enabled.**
- I6.6 combined argument read state: no improvement.
- I5.8 batching: modest benefit; remains the reference.
- I5.9 GPU census: 92.44% sampled records had zero mesh groups, but a
  maximum observed count is **not** a safe bound on future title data.
- I6.8 PIX capture contained 11,953 ExecuteIndirect calls in a frame, with
  substantial zero-work and barriers; frame capture affects performance.
- GPUView's EOP timeline is not a proof of compute occupancy or stalls.

## New algorithm

With `-MeshWave` (which requires `-MeshBatchArgs`), the existing 512-MiB
mesh-output buffer is divided into eight disjoint lanes. A small shader writes
eight dispatch records, eight draw records, and **one** GPU-written active
command count per wave. D3D12 `ExecuteIndirect` interprets a counted array,
changing a root constant and root UAV per compute command, and root SRV per
draw command. One output-state barrier separates all compute commands from
their corresponding draws. Every clamped group (up to 65,535) is covered.

This trades smaller per-command capacity for fewer root rebinding and output
barrier operations. It may still be slower on Pascal: GPU indirect processing,
memory dependencies, and other mesh shader side effects are not validated by
the compile-time tests. Do not treat this as an established optimization.

## Test protocol

Only after Windows CI passes, run once each, ordinary **non-admin** PowerShell
(game only, no PIX/WPR/ETW):

- A (I5.8 reference): `-DredFaults -MeshBatchArgs -MeshOutputMB 512 -MaxSeconds 120`
- B (I7.0): same plus `-MeshWave`

Use the **same** save/prologue and compare 45–115 seconds, title present rate,
GPU wait median, p95 frame time, crashes and graphic correctness. Default
returns to A without changing any environment variables.

Keep the existing 500-MiB/1-s RAM watchdog in both runs. It is not a guarantee
against system instability. The game binary and raw ETL/PIX assets stay local.
