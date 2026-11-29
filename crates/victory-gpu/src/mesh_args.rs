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

use windows::Win32::Graphics::Direct3D::Fxc::D3DCompile;
use windows::Win32::Graphics::Direct3D::ID3DBlob;
use windows::Win32::Graphics::Direct3D12::*;
use windows::core::s;

use crate::host::{HostList, host, transition};

/// Where the dispatch record is in the buffer; the draw record follows it.
pub(crate) const DISPATCH_AT: u64 = 0;
pub(crate) const DRAW_AT: u64 = 16;
pub(crate) const COUNT_AT: u64 = 32;

pub(crate) fn count_gate_on() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("VICTORY_MESH_COUNT_GATE").is_some_and(|v| v == "1"))
}

pub(crate) const SOURCE: &str = r#"
#define RS "RootConstants(num32BitConstants=3, b0), SRV(t0), UAV(u0)"
cbuffer Mesh : register(b0) {
    uint max_primitives;
    // Groups whose records fit the buffer for them.
    uint capacity;
    // First console mesh group to execute in this slice.
    uint base;
};
ByteAddressBuffer record : register(t0);
RWByteAddressBuffer args : register(u0);
[RootSignature(RS)]
[numthreads(1, 1, 1)]
void main() {
    uint total = record.Load(0);
    uint groups = total > base ? min(total - base, capacity) : 0u;
    args.Store3(0, uint3(groups, 1, 1));
    args.Store4(16, uint4(groups * max_primitives * 3u, 1, 0, 0));
#if I56_COUNT_GATE
    args.Store(32, groups != 0u ? 1u : 0u);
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
    MADE.get_or_init(|| match make() {
        Ok(m) => Some(m),
        Err(e) => {
            tracing::warn!(error = %e, "no arguments for indirect mesh dispatches run as compute programs: they are dropped");
            None
        }
    })
    .as_ref()
}

fn make() -> windows::core::Result<Made> {
    let host = host().ok_or_else(windows::core::Error::empty)?;
    let device = &host.device;
    // Keep the unmodified 32-byte baseline when the opt-in is absent.
    let source = if count_gate_on() {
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
        .uav_buffer(if count_gate_on() { 36 } else { 32 })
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
    let m = made()?;
    let l = &list.list;
    list.keep(&m.args);
    // SAFETY: an open list; our objects live as long as the process. The
    // buffer begins in the common state, which the write promotes.
    unsafe {
        l.SetComputeRootSignature(&m.root);
        l.SetPipelineState(&m.pso);
        l.SetComputeRoot32BitConstants(0, 3, [max_primitives, capacity, base].as_ptr().cast(), 0);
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
    use super::{COUNT_AT, DISPATCH_AT, DRAW_AT, SOURCE, batches};

    #[test]
    fn count_gate_offset_does_not_overlap_indirect_commands() {
        assert_eq!(DISPATCH_AT, 0);
        assert_eq!(DRAW_AT, 16);
        assert_eq!(COUNT_AT, 32);
        assert_eq!(COUNT_AT % 4, 0);
        assert!(SOURCE.contains("args.Store(32, groups != 0u ? 1u : 0u)"));
    }

    #[test]
    fn baseline_and_count_gate_shader_compile_with_d3dcompiler() {
        for enabled in [false, true] {
            let code = if enabled {
                format!("#define I56_COUNT_GATE 1\n{SOURCE}")
            } else {
                SOURCE.to_owned()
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
            assert!(result.is_ok(), "mesh args count gate enabled={enabled}: {result:?}");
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
}
