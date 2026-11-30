//! The arguments of an indirect mesh dispatch on a host without mesh shaders
//! (`crate::pipeline::host::MeshAsCompute`): from the title's clamped mesh
//! record (groups in x), a compute dispatch of a *slice* of groups that fits
//! the output buffer, and a draw of three vertices for every triangle in
//! that slice. A shader of ours writes both into a small buffer
//! of ours, which the two indirect executions then read; the CPU never sees
//! the group count. Every possible slice is dispatched with GPU-generated
//! zero counts when the title asked for fewer groups (P031).
//! I5.6 optionally lets ExecuteIndirect read a GPU-generated command count
//! from the same argument buffer. Zero-group slices then execute no dispatch
//! or draw instead of interpreting an empty indirect command.
//! I5.8 optionally generates up to 64 consecutive slices' arguments with
//! one GPU shader dispatch and keeps their distinct indirect records readable
//! through the whole batch. The output draw/dispatch order is unchanged.
//! I6.0 optionally emits GPU command counts *in that same batched dispatch*;
//! zero slices then cause both ExecuteIndirect calls to read a zero count.
//! No extra shader dispatch or GPU-to-CPU synchronization is introduced.
//! I7.1 optionally uses 64 GPU threads instead of a serial loop to generate
//! the same I5.8 argument slots. ExecuteIndirect calls and barriers are intact.

use windows::Win32::Graphics::Direct3D::Fxc::D3DCompile;
use windows::Win32::Graphics::Direct3D::ID3DBlob;
use windows::Win32::Graphics::Direct3D12::*;
use windows::core::s;

use crate::host::{HostList, host, transition};

/// Where the dispatch record is in the buffer; the draw record follows it.
pub(crate) const DISPATCH_AT: u64 = 0;
pub(crate) const DRAW_AT: u64 = 16;
pub(crate) const COUNT_AT: u64 = 32;
/// I5.8: two 16-byte indirect records per potential slice.
pub(crate) const BATCH_STRIDE: u64 = 32;
pub(crate) const BATCH_LIMIT: u32 = 64;
/// I6.0: separate 32-bit command counts follow all 64 argument pairs.
pub(crate) const BATCH_COUNTS_AT: u64 = BATCH_STRIDE * BATCH_LIMIT as u64;
pub(crate) const BATCH_COUNT_STRIDE: u64 = 4;

/// I7.0: one indirect API call executes a wave of independent mesh-output
/// partitions. This is not I6.0's one-count-per-slice gate.
pub(crate) const WAVE_LIMIT: u32 = 8;
pub(crate) const WAVE_STRIDE: u64 = 24;
pub(crate) const WAVE_DISPATCH_AT: u64 = 0;
pub(crate) const WAVE_DRAW_AT: u64 = WAVE_STRIDE * WAVE_LIMIT as u64;
pub(crate) const WAVE_COUNT_AT: u64 = WAVE_DRAW_AT + WAVE_STRIDE * WAVE_LIMIT as u64;

pub(crate) fn wave_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        batch_args_on()
            && !batch_count_gate_on()
            && std::env::var_os("VICTORY_MESH_WAVE").is_some_and(|v| v == "1")
    })
}

/// I7.1 changes only how the I5.8 argument records are produced. Never
/// combine it with the unsuccessful counted-command or wave experiments.
pub(crate) fn parallel_batch_args_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        batch_args_on()
            && !batch_count_gate_on()
            && !wave_on()
            && std::env::var_os("VICTORY_MESH_PARALLEL_ARGS").is_some_and(|v| v == "1")
    })
}

pub(crate) fn count_gate_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("VICTORY_MESH_COUNT_GATE").is_some_and(|v| v == "1"))
}

pub(crate) fn batch_args_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        // The experimental I5.6 count buffer uses a different argument
        // layout. If both switches are present, retain the I5.6 behavior.
        !count_gate_on()
            && std::env::var_os("VICTORY_MESH_BATCH_ARGS").is_some_and(|v| v == "1")
    })
}

/// Only meaningful together with the I5.8 batched arguments path.
pub(crate) fn batch_count_gate_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        batch_args_on()
            && std::env::var_os("VICTORY_MESH_BATCH_COUNT_GATE").is_some_and(|v| v == "1")
    })
}

pub(crate) const SOURCE: &str = r#"
#if I70_WAVE
#define RS "RootConstants(num32BitConstants=7, b0), SRV(t0), UAV(u0)"
#elif I58_BATCH_ARGS
#define RS "RootConstants(num32BitConstants=4, b0), SRV(t0), UAV(u0)"
#else
#define RS "RootConstants(num32BitConstants=3, b0), SRV(t0), UAV(u0)"
#endif
cbuffer Mesh : register(b0) {
    uint max_primitives;
    // Groups whose records fit the buffer for them.
    uint capacity;
    // First console mesh group to execute in this slice.
    uint base;
#if I58_BATCH_ARGS || I70_WAVE
    // Number of consecutive slices whose arguments fit our 2-KiB buffer.
    uint slices;
#endif
#if I70_WAVE
    uint output_lo;
    uint output_hi;
    uint slot_stride;
#endif
};
ByteAddressBuffer record : register(t0);
RWByteAddressBuffer args : register(u0);
[RootSignature(RS)]
#if I71_PARALLEL_BATCH_ARGS
[numthreads(64, 1, 1)]
#else
[numthreads(1, 1, 1)]
#endif
void main(uint3 thread_id : SV_GroupThreadID) {
    uint total = record.Load(0);
#if I70_WAVE
    uint active = total > base ? min(slices, (total - base + capacity - 1u) / capacity) : 0u;
    args.Store(384u, active);
    [loop] for (uint i = 0u; i < slices; ++i) {
        uint group_base = base + i * capacity;
        uint groups = total > group_base ? min(total - group_base, capacity) : 0u;
        uint offset = i * slot_stride;
        uint lo = output_lo + offset;
        uint hi = output_hi + (lo < output_lo ? 1u : 0u);
        uint dispatch_at = i * 24u;
        // Root constant (group base) precedes root UAV in the signature.
        args.Store(dispatch_at, group_base);
        args.Store2(dispatch_at + 4u, uint2(lo, hi));
        args.Store3(dispatch_at + 12u, uint3(groups, 1u, 1u));
        uint draw_at = 192u + i * 24u;
        args.Store2(draw_at, uint2(lo, hi));
        args.Store4(draw_at + 8u, uint4(groups * max_primitives * 3u, 1u, 0u, 0u));
    }
#elif I58_BATCH_ARGS
#if I71_PARALLEL_BATCH_ARGS
    // Each thread owns one disjoint pair of 16-byte indirect records.
    // This is the exact I5.8 layout, without its 64-iteration serial loop.
    uint i = thread_id.x;
    if (i < slices) {
#else
    [loop] for (uint i = 0u; i < slices; ++i) {
#endif
        uint group_base = base + i * capacity;
        uint groups = total > group_base ? min(total - group_base, capacity) : 0u;
        uint at = i * 32u;
        args.Store3(at, uint3(groups, 1, 1));
        args.Store4(at + 16u, uint4(groups * max_primitives * 3u, 1, 0, 0));
#if I60_BATCH_COUNT_GATE
        // Offset 2048 is after all 64 pairs of 32-byte argument records.
        args.Store(2048u + i * 4u, groups != 0u ? 1u : 0u);
#endif
    }
#else
    uint groups = total > base ? min(total - base, capacity) : 0u;
    args.Store3(0, uint3(groups, 1, 1));
    args.Store4(16, uint4(groups * max_primitives * 3u, 1, 0, 0));
#if I56_COUNT_GATE
    args.Store(32, groups != 0u ? 1u : 0u);
#endif
#endif
}
"#;

struct Made {
    root: ID3D12RootSignature,
    pso: ID3D12PipelineState,
    args: ID3D12Resource,
}

// SAFETY: D3D12 objects are free-threaded.
unsafe impl Send for Made {}
// SAFETY: as above.
unsafe impl Sync for Made {}

fn made() -> Option<&'static Made> {
    static MADE: std::sync::OnceLock<Option<Made>> = std::sync::OnceLock::new();
    MADE.get_or_init(|| match make(false) {
        Ok(m) => Some(m),
        Err(e) => {
            tracing::warn!(error = %e, "no arguments for indirect mesh dispatches run as compute programs: they are dropped");
            None
        }
    })
    .as_ref()
}

fn wave_made() -> Option<&'static Made> {
    static MADE: std::sync::OnceLock<Option<Made>> = std::sync::OnceLock::new();
    MADE.get_or_init(|| match make(true) {
        Ok(m) => Some(m),
        Err(e) => {
            tracing::warn!(error = %e, "I7.0 wave mesh arguments unavailable; default mesh argument path is unaffected");
            None
        }
    })
    .as_ref()
}

pub(crate) fn wave_ready() -> bool {
    wave_on() && wave_made().is_some()
}

fn make(wave: bool) -> windows::core::Result<Made> {
    let host = host().ok_or_else(windows::core::Error::empty)?;
    let device = &host.device;
    // Keep the original 32-byte single-slice baseline when no opt-in is set.
    let source = if wave {
        format!("#define I70_WAVE 1\n{SOURCE}")
    } else if parallel_batch_args_on() {
        format!("#define I58_BATCH_ARGS 1\n#define I71_PARALLEL_BATCH_ARGS 1\n{SOURCE}")
    } else if batch_count_gate_on() {
        format!("#define I58_BATCH_ARGS 1\n#define I60_BATCH_COUNT_GATE 1\n{SOURCE}")
    } else if batch_args_on() {
        format!("#define I58_BATCH_ARGS 1\n{SOURCE}")
    } else if count_gate_on() {
        format!("#define I56_COUNT_GATE 1\n{SOURCE}")
    } else {
        SOURCE.to_owned()
    };
    let mut code: Option<ID3DBlob> = None;
    let mut errors: Option<ID3DBlob> = None;
    // SAFETY: the source and names live through the call; out pointers ours.
    let compiled = unsafe {
        D3DCompile(
            source.as_ptr().cast(),
            source.len(),
            s!("mesh_args"),
            None,
            None,
            s!("main"),
            s!("cs_5_1"),
            0,
            0,
            &mut code,
            Some(&mut errors),
        )
    };
    if let Err(e) = compiled {
        if let Some(errors) = errors {
            // SAFETY: the blob's own bytes.
            let text = unsafe {
                std::slice::from_raw_parts(errors.GetBufferPointer().cast::<u8>(), errors.GetBufferSize())
            };
            tracing::warn!("mesh arguments: {}", String::from_utf8_lossy(text));
        }
        return Err(e);
    }
    let code = code.ok_or_else(windows::core::Error::empty)?;
    let args = host
        .uav_buffer(if wave {
            WAVE_COUNT_AT + 4
        } else if batch_count_gate_on() {
            BATCH_COUNTS_AT + BATCH_COUNT_STRIDE * u64::from(BATCH_LIMIT)
        } else if batch_args_on() {
            BATCH_COUNTS_AT
        } else if count_gate_on() {
            36
        } else {
            32
        })
        .ok_or_else(windows::core::Error::empty)?;
    // SAFETY: the blob's own bytes; the root signature is inside the shader.
    unsafe {
        let bytes = std::slice::from_raw_parts(code.GetBufferPointer().cast::<u8>(), code.GetBufferSize());
        let root: ID3D12RootSignature = device.CreateRootSignature(0, bytes)?;
        let pso = device.CreateComputePipelineState(&D3D12_COMPUTE_PIPELINE_STATE_DESC {
            pRootSignature: std::mem::transmute_copy(&root),
            CS: D3D12_SHADER_BYTECODE {
                pShaderBytecode: bytes.as_ptr().cast(),
                BytecodeLength: bytes.len(),
            },
            ..Default::default()
        })?;
        crate::host::name(&pso, || "mesh arguments".into());
        Ok(Made { root, pso, args })
    }
}

/// Writes the arguments for the mesh record at `record` (a GPU address in a
/// buffer the list has readable by shaders) and leaves them readable as
/// indirect arguments: dispatch at [`DISPATCH_AT`], draw at [`DRAW_AT`].
/// Our compute root signature and pipeline replace the list's. Call
/// [`done`] after the executions that read them.
pub(crate) fn write(
    list: &HostList,
    record: u64,
    max_primitives: u32,
    capacity: u32,
    base: u32,
) -> Option<&'static ID3D12Resource> {
    debug_assert!(!batch_args_on(), "single-record write is not the I5.8 batched shader");
    write_inner(list, record, max_primitives, capacity, base, 1)
}

/// I5.8: one GPU shader invocation writes separate dispatch/draw arguments
/// for `slices` consecutive potential group slices. The caller transitions
/// `bounded` readable once, executes those slices in order, then calls
/// [`done`]. No CPU readback of the title's group count is involved.
pub(crate) fn write_batch(
    list: &HostList,
    record: u64,
    max_primitives: u32,
    capacity: u32,
    base: u32,
    slices: u32,
) -> Option<&'static ID3D12Resource> {
    debug_assert!(batch_args_on() && !wave_on(), "batched write requires the I5.8 shader");
    if slices == 0 || slices > BATCH_LIMIT {
        return None;
    }
    write_inner(list, record, max_primitives, capacity, base, slices)
}

/// I7.0: GPU-generates one compact count and N compute/draw commands with
/// distinct output addresses. The GPU count never travels to the CPU.
#[allow(clippy::too_many_arguments)]
pub(crate) fn write_wave(
    list: &HostList,
    record: u64,
    max_primitives: u32,
    capacity: u32,
    base: u32,
    slices: u32,
    output_gpu: u64,
    slot_stride: u32,
) -> Option<&'static ID3D12Resource> {
    if !wave_on() || slices == 0 || slices > WAVE_LIMIT || capacity == 0 {
        return None;
    }
    let m = wave_made()?;
    let l = &list.list;
    list.keep(&m.args);
    // SAFETY: the argument resource is in COMMON after done(), and the
    // command list holds it through the GPU fence.
    unsafe {
        l.SetComputeRootSignature(&m.root);
        l.SetPipelineState(&m.pso);
        let constants = [
            max_primitives,
            capacity,
            base,
            slices,
            output_gpu as u32,
            (output_gpu >> 32) as u32,
            slot_stride,
        ];
        l.SetComputeRoot32BitConstants(0, 7, constants.as_ptr().cast(), 0);
        l.SetComputeRootShaderResourceView(1, record);
        l.SetComputeRootUnorderedAccessView(2, m.args.GetGPUVirtualAddress());
        l.Dispatch(1, 1, 1);
        l.ResourceBarrier(&[transition(
            &m.args,
            D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
            D3D12_RESOURCE_STATE_INDIRECT_ARGUMENT,
        )]);
    }
    Some(&m.args)
}

fn write_inner(
    list: &HostList,
    record: u64,
    max_primitives: u32,
    capacity: u32,
    base: u32,
    slices: u32,
) -> Option<&'static ID3D12Resource> {
    let m = made()?;
    let l = &list.list;
    list.keep(&m.args);
    // SAFETY: an open list; our objects live as long as the process. The
    // buffer begins in the common state, which the write promotes.
    unsafe {
        l.SetComputeRootSignature(&m.root);
        l.SetPipelineState(&m.pso);
        if batch_args_on() {
            l.SetComputeRoot32BitConstants(0, 4, [max_primitives, capacity, base, slices].as_ptr().cast(), 0);
        } else {
            l.SetComputeRoot32BitConstants(0, 3, [max_primitives, capacity, base].as_ptr().cast(), 0);
        }
        l.SetComputeRootShaderResourceView(1, record);
        l.SetComputeRootUnorderedAccessView(2, m.args.GetGPUVirtualAddress());
        l.Dispatch(1, 1, 1);
        l.ResourceBarrier(&[transition(
            &m.args,
            D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
            D3D12_RESOURCE_STATE_INDIRECT_ARGUMENT,
        )]);
    }
    Some(&m.args)
}

/// Slice the maximum *clamped* indirect mesh-group count without ever
/// trusting an unbounded title-provided record. The GPU zeroes unused slices.
pub(crate) fn batches(capacity: u32, max_groups: u32) -> impl Iterator<Item = (u32, u32)> {
    let capacity = capacity.max(1);
    (0..max_groups.div_ceil(capacity)).map(move |i| {
        let start = i * capacity;
        (start, (max_groups - start).min(capacity))
    })
}

/// The argument buffer back to the common state, for the next [`write`].
pub(crate) fn done(list: &HostList) {
    let Some(m) = made() else {
        return;
    };
    done_inner(list, m);
}

pub(crate) fn done_wave(list: &HostList) {
    let Some(m) = wave_made() else {
        return;
    };
    done_inner(list, m);
}

fn done_inner(list: &HostList, m: &Made) {
    // SAFETY: an open list; the buffer lives as long as the process.
    unsafe {
        list.list.ResourceBarrier(&[transition(
            &m.args,
            D3D12_RESOURCE_STATE_INDIRECT_ARGUMENT,
            D3D12_RESOURCE_STATE_COMMON,
        )]);
    }
}

#[cfg(test)]
mod tests {
    use super::{
        BATCH_COUNT_STRIDE, BATCH_COUNTS_AT, BATCH_LIMIT, BATCH_STRIDE, COUNT_AT,
        DISPATCH_AT, DRAW_AT, SOURCE, WAVE_COUNT_AT, WAVE_DISPATCH_AT,
        WAVE_DRAW_AT, WAVE_LIMIT, WAVE_STRIDE, batches,
    };

    #[test]
    fn i71_parallel_arg_lanes_match_serial_i58_slots_without_overlap() {
        assert_eq!(BATCH_LIMIT, 64);
        assert!(SOURCE.contains("[numthreads(64, 1, 1)]"));
        assert!(SOURCE.contains("uint i = thread_id.x;"));
        assert!(SOURCE.contains("if (i < slices)"));

        for capacity in [1u32, 3, 512, 16_384, 65_535] {
            for actual_groups in [0u32, 1, 183, 1024, 65_535] {
                for slices in [1u32, 7, 32, BATCH_LIMIT] {
                    let mut stores = Vec::new();
                    for lane in 0..BATCH_LIMIT {
                        if lane >= slices {
                            continue;
                        }
                        let base = lane * capacity;
                        let parallel_groups = actual_groups.saturating_sub(base).min(capacity);
                        let serial_groups = if actual_groups > base {
                            (actual_groups - base).min(capacity)
                        } else {
                            0
                        };
                        assert_eq!(parallel_groups, serial_groups);

                        let dispatch_offset = u64::from(lane) * BATCH_STRIDE + DISPATCH_AT;
                        let draw_offset = u64::from(lane) * BATCH_STRIDE + DRAW_AT;
                        assert_eq!(dispatch_offset % 4, 0);
                        assert_eq!(draw_offset, dispatch_offset + 16);
                        assert!(draw_offset + 16 <= u64::from(BATCH_LIMIT) * BATCH_STRIDE);
                        stores.push((dispatch_offset, draw_offset + 16));
                    }
                    assert_eq!(stores.len(), slices as usize);
                    for pair in stores.windows(2) {
                        assert_eq!(pair[0].1, pair[1].0, "indirect records must never overlap");
                    }
                }
            }
        }
    }

    #[test]
    fn i70_wave_layout_and_gpu_counts_cover_all_clamped_groups() {
        assert_eq!(WAVE_LIMIT, 8);
        assert_eq!(WAVE_STRIDE, 24); // constant + root UAV + dispatch, or root SRV + draw
        assert_eq!(WAVE_DISPATCH_AT, 0);
        assert_eq!(WAVE_DRAW_AT, 192);
        assert_eq!(WAVE_COUNT_AT, 384);
        assert_eq!(WAVE_COUNT_AT % 4, 0);
        assert!(SOURCE.contains("args.Store(384u, active)"));
        // The command count can only omit a trailing suffix of zero-group
        // commands; it must never remove any nonzero slice.
        for capacity in [1u32, 3, 1024, 16_384, 65_535] {
            let all: Vec<_> = batches(capacity, 65_535).collect();
            for chunk in all.chunks(WAVE_LIMIT as usize) {
                let base = chunk[0].0;
                let n = chunk.len() as u32;
                for total in [0, 1, 183, 1024, 65_534, 65_535] {
                    let active = if total > base {
                        ((total - base).div_ceil(capacity)).min(n)
                    } else {
                        0
                    };
                    for (index, &(group_base, _)) in chunk.iter().enumerate() {
                        assert_eq!(group_base, base + (index as u32) * capacity);
                        assert_eq!(total > group_base, (index as u32) < active);
                    }
                }
            }
        }
    }

    #[test]
    fn count_gate_offset_does_not_overlap_indirect_commands() {
        assert_eq!(DISPATCH_AT, 0);
        assert_eq!(DRAW_AT, 16);
        assert_eq!(COUNT_AT, 32);
        assert_eq!(COUNT_AT % 4, 0);
        assert!(SOURCE.contains("args.Store(32, groups != 0u ? 1u : 0u)"));
    }

    #[test]
    fn i60_batched_counts_follow_every_argument_pair_and_are_aligned() {
        assert_eq!(BATCH_COUNTS_AT, 2048);
        assert_eq!(BATCH_COUNT_STRIDE, 4);
        assert_eq!(BATCH_LIMIT, 64);
        assert_eq!(BATCH_COUNTS_AT % 4, 0);
        assert_eq!(BATCH_COUNTS_AT + BATCH_COUNT_STRIDE * (u64::from(BATCH_LIMIT) - 1), 2300);
        assert!(SOURCE.contains("args.Store(2048u + i * 4u, groups != 0u ? 1u : 0u)"));
    }

    #[test]
    fn baseline_count_gate_and_batched_args_shaders_compile_with_d3dcompiler() {
        for mode in ["reference", "count-gate", "batch-args", "parallel-batch-args", "batch-count-gate", "wave"] {
            let code = match mode {
                "count-gate" => format!("#define I56_COUNT_GATE 1\n{SOURCE}"),
                "batch-args" => format!("#define I58_BATCH_ARGS 1\n{SOURCE}"),
                "parallel-batch-args" => format!("#define I58_BATCH_ARGS 1\n#define I71_PARALLEL_BATCH_ARGS 1\n{SOURCE}"),
                "batch-count-gate" => format!("#define I58_BATCH_ARGS 1\n#define I60_BATCH_COUNT_GATE 1\n{SOURCE}"),
                "wave" => format!("#define I70_WAVE 1\n{SOURCE}"),
                _ => SOURCE.to_owned(),
            };
            let mut compiled: Option<super::ID3DBlob> = None;
            let mut errors: Option<super::ID3DBlob> = None;
            // SAFETY: compiler reads `code` for the duration of this call.
            let result = unsafe {
                super::D3DCompile(
                    code.as_ptr().cast(),
                    code.len(),
                    windows::core::s!("mesh_args_test"),
                    None,
                    None,
                    windows::core::s!("main"),
                    windows::core::s!("cs_5_1"),
                    0,
                    0,
                    &mut compiled,
                    Some(&mut errors),
                )
            };
            assert!(result.is_ok(), "mesh args mode={mode}: {result:?}");
            assert!(compiled.is_some());
        }
    }

    #[test]
    fn mesh_group_slices_cover_every_group_without_truncation() {
        let runs: Vec<_> = batches(1024, 65_535).collect();
        assert_eq!(runs.first(), Some(&(0, 1024)));
        assert_eq!(runs.last(), Some(&(65_536 - 1024, 1023)));
        assert_eq!(runs.iter().map(|(_, n)| *n as u64).sum::<u64>(), 65_535);
        for pair in runs.windows(2) {
            assert_eq!(pair[0].0 + pair[0].1, pair[1].0);
        }
        assert_eq!(batches(1024, 0).count(), 0);
        assert_eq!(batches(65_535, 65_535).collect::<Vec<_>>(), vec![(0, 65_535)]);
        assert_eq!(batches(1, 3).collect::<Vec<_>>(), vec![(0, 1), (1, 1), (2, 1)]);
    }

    #[test]
    fn batched_argument_layout_matches_each_individual_slice() {
        // The shader writes the same two 16-byte commands per slice, just
        // at non-overlapping offsets. Try multi-batch worst cases too.
        assert_eq!(BATCH_STRIDE, 32);
        assert_eq!(BATCH_LIMIT, 64);
        for capacity in [1u32, 3, 1024, 16_384, 65_535] {
            let all: Vec<_> = batches(capacity, 65_535).collect();
            for chunk in all.chunks(BATCH_LIMIT as usize) {
                assert!(!chunk.is_empty() && chunk.len() <= BATCH_LIMIT as usize);
                let base = chunk[0].0;
                for (i, &(group_base, _)) in chunk.iter().enumerate() {
                    assert_eq!(group_base, base + i as u32 * capacity);
                    let at = i as u64 * BATCH_STRIDE;
                    assert_eq!(at % 4, 0);
                    assert!(at + DRAW_AT + 16 <= BATCH_STRIDE * u64::from(BATCH_LIMIT));
                    for actual_groups in [0u32, 1, capacity.saturating_sub(1), capacity, 65_535] {
                        let before = actual_groups.saturating_sub(group_base);
                        let batched = before.min(capacity);
                        let individual = if actual_groups > group_base {
                            (actual_groups - group_base).min(capacity)
                        } else {
                            0
                        };
                        assert_eq!(batched, individual);
                        assert_eq!(batched.wrapping_mul(128).wrapping_mul(3), individual.wrapping_mul(128).wrapping_mul(3));
                    }
                }
            }
        }
    }

    #[test]
    fn i61_mesh_boundary_cases_preserve_exact_slice_counts_and_order() {
        // CPU oracle for the same saturating expression used by the GPU
        // argument generator. This does NOT replace a real GPU readback test.
        for capacity in [1u32, 183, 1024, 16_384, 65_535] {
            let bases: Vec<u32> = batches(capacity, 65_535).map(|(base, _)| base).collect();
            let at_capacity_minus_one = capacity.saturating_sub(1);
            for groups in [0, 1, 183, at_capacity_minus_one, capacity, capacity.saturating_add(1), 65_535] {
                let groups = groups.min(65_535);
                let mut recovered = 0u64;
                let mut nonzero_slices = 0u32;
                for &base in &bases {
                    let slice = if groups > base { (groups - base).min(capacity) } else { 0 };
                    if slice > 0 { nonzero_slices += 1; }
                    // No slice may overlap its predecessor or exceed the
                    // allocated output capacity for one mesh dispatch.
                    assert!(slice <= capacity);
                    recovered += u64::from(slice);
                }
                assert_eq!(recovered, u64::from(groups), "capacity={capacity}, groups={groups}");
                assert_eq!(nonzero_slices, groups.div_ceil(capacity), "capacity={capacity}, groups={groups}");
                assert_eq!(bases.len(), 65_535u32.div_ceil(capacity) as usize);
            }
        }
    }
}
