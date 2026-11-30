# I8.3: opt-in wave32 LDS address-provenance retry

## Why

The verified I7.8 Pascal reference can present the title, but three compute
pipelines still receive D3D12 `E_INVALIDARG` on a host with only 32-lane waves.
I8.2 buffer-state transitions did not materially improve FPS or remove those
refusals. This experiment targets shader translation, not command scheduling.

Source: [fxceless/victory-fork PR #158](https://github.com/fxceless/victory-fork/pull/158)
reported one formerly refused compute pipeline created on NVIDIA by allowing
32-lane host waves when LDS addresses could be traced to per-lane inputs.
Reports in [issue #953](https://github.com/fxceless/victory-fork/issues/953)
also caution that a looser LDS fallback can change image quality; no result
on the GTX 1080 Ti should be inferred from those GPU runs.

## Design and safety

- Stable I7.8 translation is unchanged unless `VICTORY_I83_LDS_PRIVATE=1`.
- Even with the switch, the retry is considered only when the existing exact
  LDS group barrier/meeting logic *failed* to permit a Wave32 program.
- A finite SSA provenance walk checks every ordinary LDS read/write address.
  Unknown values, loads from memory or LDS, atomics, divergent lane reads,
  and uniform-only addresses refuse this retry.
- The provenance test does **not** prove two lanes cannot address the same
  word. This is a bounded visual-correctness experiment, not yet a general
  semantic-equivalence guarantee. BVH remains disabled as in I7.8.
- The flag is part of the on-disk shader-cache key, so existing I7.8 shader
  translations cannot silently defeat the A/B switch.
- A startup line `I83-LDS-PRIVATE enabled` in stderr is mandatory evidence
  that B actually reached the opt-in code. Individual candidates are logged
  with `I83-LDS-PRIVATE candidate`.

## Validation gate

1. Windows CI: `victory-shader` and `victory-gpu` unit tests, Clippy, and
   PowerShell launcher self-tests must pass; package a diagnostic executable.
2. The user's existing I7.8 host is the A control. B uses the new diagnostic
   executable and `-I83LdsPrivate`, both otherwise in the Safe 120-second
   renderer profile (500 MiB free RAM watchdog, checked every second).
3. Examine visual changes, per-hash PSO creation/refusal, device loss, and
   title-present FPS separately. Successful PSO creation alone does not prove
   correct rendering or greater performance.
4. Do not merge the opt-in fallback into the stable branch without a clean
   real-hardware comparison. No title EXE, RPF, shader binaries, or GPU captures
   belong in GitHub or the shareable logs.
