# CP-02D/6a — bounded console root argument state

Base: `4cf6024462e58e21f937a3bff123d8f29bfa0739` (GPU-produced indirect-count fence diagnostic).
Experimental branch: `diag-cp02d-root-binding-bounds`.

## Audited hazard

`crates/victory-gpu/src/list.rs` receives root descriptor-table slots,
root GPU views, and constant words from the console list. Their state is
stored in `crates/victory-gpu/src/draw.rs` (`Root::Table`, `Root::View`,
`Root::Constants`). The prior `set(roots, slot, root)` resized a vector to
`slot + 1` with no bound. `State::set_constants` similarly grew a constants
vector to `offset + values.len()` without any budget. Malformed or
unrecognized console ABI values could request gigabytes or trigger a panic.

According to the official [D3D12 root-signature limits](https://learn.microsoft.com/en-us/windows/win32/direct3d12/root-signature-limits),
one root signature can have at most **64 DWORDs**. A descriptor table costs
one DWORD, a root descriptor two, and a root constant one. Consequently,
slot indices 64 and greater, or a root constant range ending after word 64,
cannot describe a valid 64-DWORD host root signature.

## Conservative source fix

- Bound root argument slot indexes before `Vec::resize`.
- Check root constants' range with `checked_add`, then bound the end to 64.
- Reject the entire invalid write with a one-time warning; preserve any
  earlier valid root arguments rather than truncating silently.
- Unit-test slot 63, slot 64, `u32::MAX` and a constant range crossing 64.

This change **does not** decode the console's root signature, validate
the semantic stage-to-root mapping, or create a real title graphics PSO.
It only prevents unbounded state growth from invalid root inputs while
preserving the legal upper bound. Windows CI must pass before closing it.
