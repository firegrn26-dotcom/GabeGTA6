//! I10G: immutable GPU map versions. An Arc retained by the recorded host
//! list pins its root, middle and leaf pages AND the title descriptor
//! versions those pages name. Copy-on-write edits never touch such pages.
//! Dynamic table descriptors retain the existing per-list lifetime rules.
use super::{BoundBuffer, Kept};
use crate::host::{Host, HostList, fail};
use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};
use windows::Win32::Graphics::Direct3D12::*;
use victory_shader::emit::remap_v2 as abi;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(super) enum Mode { Legacy, Identity, Versioned }

pub(super) struct Config {
    pub mode: Mode,
    pub dynamic: u32,
    pub limit: u32,
    pub fresh: u32,
    arena_mb: u32,
}

pub(super) fn config() -> &'static Config {
    static C: OnceLock<Config> = OnceLock::new();
    C.get_or_init(|| {
        let mode = match std::env::var("GABEGTA6_I10G_MODE").as_deref() {
            Ok("identity") => Mode::Identity,
            Ok("v2") => Mode::Versioned,
            _ => Mode::Legacy,
        };
        let number = |name, default, min, max| std::env::var(name).ok()
            .and_then(|s| s.parse::<u32>().ok()).unwrap_or(default).clamp(min, max);
        Config {
            mode,
            dynamic: number("GABEGTA6_I10G_DYNAMIC", super::DYNAMIC, super::DYNAMIC, 499_999),
            limit: number("GABEGTA6_I10G_LIMIT", 1 << 21, 1, 1 << 21),
            fresh: number("GABEGTA6_I10G_FRESH_FROM", 500_000, 0, 1 << 21),
            arena_mb: number("GABEGTA6_I10G_ARENA_MB", 128, 64, 256),
        }
    })
}

#[derive(Default)]
struct Slots { next: u32, free: Vec<u32>, peak: u32 }
impl Slots {
    fn take(&mut self, end: u32) -> Option<u32> {
        if let Some(slot) = self.free.pop() { return Some(slot); }
        if self.next >= end { return None; }
        let slot = self.next;
        self.next += 1;
        self.peak = self.peak.max(self.next);
        Some(slot)
    }
}

struct Arena {
    buffer: ID3D12Resource,
    cpu: usize,
    gpu: u64,
    blocks: u32,
    slots: Mutex<Slots>,
}

impl Arena {
    fn new(host: &Host, mb: u32) -> Option<Arc<Self>> {
        let bytes = u64::from(mb) << 20;
        let (buffer, data) = host.upload_buffer(bytes)?;
        let gpu = unsafe { buffer.GetGPUVirtualAddress() };
        let this = Arc::new(Self {
            buffer, cpu: data as usize, gpu,
            blocks: (bytes / u64::from(abi::PAGE_BYTES)) as u32,
            slots: Mutex::new(Slots { next: 2, ..Default::default() }),
        });
        // Block zero is the default missing leaf. Block one is a directory
        // pointing only to that leaf. These two blocks are never recycled.
        unsafe {
            std::ptr::write_bytes(data, 0, (2 * abi::PAGE_BYTES) as usize);
            for i in 0..abi::LEAF_ENTRIES {
                (data as *mut u32).add(4 * i).write(abi::MISSING);
            }
        }
        Some(this)
    }

    fn block(self: &Arc<Self>) -> Block {
        let mut slots = self.slots.lock().unwrap_or_else(|e| e.into_inner());
        let Some(slot) = slots.take(self.blocks) else {
            fail(format_args!("I10G immutable map arena exhausted ({} blocks); refusing unsafe reuse", self.blocks));
        };
        if slots.next.is_power_of_two() && slots.next >= 1024 && slots.free.is_empty() {
            tracing::info!(allocated_blocks = slots.next, capacity = self.blocks, "I10G map arena high water");
        }
        Block { arena: self.clone(), slot }
    }
}

struct Block { arena: Arc<Arena>, slot: u32 }
impl Block {
    fn offset(&self) -> u32 { self.slot * abi::PAGE_BYTES }
    fn ptr(&self) -> *mut u32 { (self.arena.cpu + self.offset() as usize) as *mut u32 }
    fn gpu(&self) -> u64 { self.arena.gpu + u64::from(self.offset()) }
    fn fill(&mut self, value: u32) {
        for i in 0..(abi::PAGE_BYTES / 4) as usize {
            unsafe { self.ptr().add(i).write(value) };
        }
    }
    fn write(&mut self, at: usize, value: u32) {
        assert!(at < (abi::PAGE_BYTES / 4) as usize);
        unsafe { self.ptr().add(at).write(value) };
    }
    fn read(&self, at: usize) -> u32 {
        assert!(at < (abi::PAGE_BYTES / 4) as usize);
        unsafe { self.ptr().add(at).read() }
    }
    fn copy_default(&mut self) {
        unsafe { std::ptr::copy_nonoverlapping(self.arena.cpu as *const u8, self.ptr().cast::<u8>(), abi::PAGE_BYTES as usize) };
    }
}
impl Clone for Block {
    fn clone(&self) -> Self {
        let other = self.arena.block();
        unsafe { std::ptr::copy_nonoverlapping(self.ptr(), other.ptr(), (abi::PAGE_BYTES / 4) as usize) };
        other
    }
}
impl Drop for Block {
    fn drop(&mut self) {
        self.arena.slots.lock().unwrap_or_else(|e| e.into_inner()).free.push(self.slot);
    }
}

struct PhysicalPool { end: u32, slots: Mutex<Slots> }
struct Lease { pool: Arc<PhysicalPool>, slot: u32 }
impl Drop for Lease {
    fn drop(&mut self) {
        self.pool.slots.lock().unwrap_or_else(|e| e.into_inner()).free.push(self.slot);
    }
}
struct Version {
    lease: Lease,
    _resource: ID3D12Resource,
    _bound: Option<BoundBuffer>,
}
#[derive(Clone)]
struct Leaf {
    block: Block,
    // These versions, not just the resource handles, are held by every
    // recorded binding using this leaf. Their physical slots cannot be
    // returned to the allocator until all those bindings are finished.
    versions: Vec<Option<Arc<Version>>>,
}
impl Leaf {
    fn new(arena: &Arc<Arena>) -> Self {
        let mut block = arena.block();
        block.copy_default();
        Self { block, versions: vec![None; abi::LEAF_ENTRIES] }
    }
}
#[derive(Clone)]
struct Mid { block: Block, leaves: Vec<Option<Arc<Leaf>>> }
impl Mid {
    fn new(arena: &Arc<Arena>) -> Self {
        let mut block = arena.block();
        block.fill(0);
        Self { block, leaves: vec![None; abi::MID_ENTRIES] }
    }
}
#[derive(Clone)]
struct Root { block: Block, mids: Vec<Option<Arc<Mid>>> }
impl Root {
    fn new(arena: &Arc<Arena>) -> Self {
        let mut block = arena.block();
        block.fill(abi::PAGE_BYTES);
        Self { block, mids: vec![None; abi::ROOT_ENTRIES] }
    }
    fn split(index: u32) -> (usize, usize, usize) {
        (index as usize >> (abi::LEAF_BITS + abi::MID_BITS),
         (index as usize >> abi::LEAF_BITS) & (abi::MID_ENTRIES - 1),
         index as usize & (abi::LEAF_ENTRIES - 1))
    }
    fn words(&self, index: u32) -> [u32; 4] {
        let (a,b,c) = Self::split(index);
        self.mids.get(a).and_then(Option::as_ref)
            .and_then(|m| m.leaves[b].as_ref())
            .map_or([abi::MISSING, 0, 0, 0], |l| std::array::from_fn(|w| l.block.read(4*c+w)))
    }
    fn set(&mut self, index: u32, words: [u32; 4], version: Option<Arc<Version>>) {
        let (a,b,c) = Self::split(index);
        let arena = self.block.arena.clone();
        let mid = Arc::make_mut(self.mids[a].get_or_insert_with(|| Arc::new(Mid::new(&arena))));
        let leaf = Arc::make_mut(mid.leaves[b].get_or_insert_with(|| Arc::new(Leaf::new(&arena))));
        for (w, value) in words.into_iter().enumerate() { leaf.block.write(4*c+w, value); }
        leaf.versions[c] = version;
        mid.block.write(b, leaf.block.offset());
        self.block.write(a, mid.block.offset());
    }
}

struct State { root: Arc<Root>, pending: HashMap<u32, Option<Lease>>, writes: u64, misses: u64 }
pub(super) struct Remap {
    arena: Arc<Arena>,
    pool: Arc<PhysicalPool>,
    state: Mutex<State>,
    count: u32,
    dynamic_at: u32,
    dynamic: u32,
    limit: u32,
}

impl Remap {
    pub(super) fn new(host: &Host, count: u32, dynamic_at: u32, dynamic: u32) -> Option<Self> {
        let config = config();
        let arena = Arena::new(host, config.arena_mb)?;
        let root = Arc::new(Root::new(&arena));
        tracing::info!(count, dynamic_at, dynamic, limit = config.limit, arena_mb = config.arena_mb,
            "I10G immutable map and versioned title descriptor pool initialized");
        Some(Self {
            arena,
            pool: Arc::new(PhysicalPool { end: dynamic_at, slots: Mutex::new(Slots { next: 1, ..Default::default() }) }),
            state: Mutex::new(State { root, pending: HashMap::new(), writes: 0, misses: 0 }),
            count, dynamic_at, dynamic, limit: config.limit,
        })
    }

    pub(super) fn buffer(&self) -> (&ID3D12Resource, u32) {
        (&self.arena.buffer, self.arena.blocks * (abi::PAGE_BYTES / 4))
    }

    /// The caller holds the title-slot Made lock. A new descriptor is
    /// written into a new physical position, never into an old version.
    /// No map entry is changed until keep_bound commits the owner/metadata.
    pub(super) fn stage(&self, index: u32) -> Option<u32> {
        if index >= self.count { return None; }
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        let lease = if index < self.limit {
            self.pool.slots.lock().unwrap_or_else(|e| e.into_inner()).take(self.pool.end)
                .map(|slot| Lease { pool: self.pool.clone(), slot })
        } else { None };
        let physical = lease.as_ref().map(|l| l.slot);
        if physical.is_none() {
            state.misses += 1;
            if state.misses.is_power_of_two() {
                tracing::warn!(index, misses = state.misses, limit = self.limit, pool_end = self.pool.end,
                    "I10G descriptor allocation or range limit: binding a typed null");
            }
        }
        state.pending.insert(index, lease);
        physical
    }

    pub(super) fn publish(&self, index: u32, resource: &Kept, bound: &Option<BoundBuffer>, metadata: [u32;3], address_only: bool) {
        if index >= self.count + self.dynamic { return; }
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        let version = if index < self.count {
            let lease = state.pending.remove(&index).flatten();
            lease.zip(resource.as_ref()).map(|(lease, resource)| Arc::new(Version {
                lease, _resource: resource.clone(), _bound: bound.clone(),
            }))
        } else { None };
        let physical = if let Some(v) = &version { v.lease.slot }
            else if index >= self.count && resource.is_some() { self.dynamic_at + index - self.count }
            else { abi::MISSING };
        let words = if physical != abi::MISSING {
            [physical, metadata[0], metadata[1], metadata[2]]
        } else if address_only {
            // Software traversal uses the title address separately from
            // the host descriptor. Do not expose a fabricated stride.
            [physical, 0, metadata[1], metadata[2]]
        } else {
            [physical, 0, 0, 0]
        };
        if state.root.words(index) != words || version.is_some() {
            Arc::make_mut(&mut state.root).set(index, words, version);
            state.writes += 1;
            if state.writes.is_power_of_two() {
                tracing::info!(writes = state.writes, misses = state.misses, "I10G committed descriptor-map versions");
            }
        }
    }

    pub(super) fn existing(&self, index: u32) -> Option<u32> {
        let p = self.state.lock().unwrap_or_else(|e| e.into_inner()).root.words(index)[0];
        (p < abi::NULL_BASE && p != 0).then_some(p)
    }

    pub(super) fn clear_dynamic(&self, first: u32, n: u32) {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        for index in first.max(self.count)..first.saturating_add(n).min(self.count + self.dynamic) {
            if state.root.words(index) != [abi::MISSING, 0, 0, 0] {
                Arc::make_mut(&mut state.root).set(index, [abi::MISSING,0,0,0], None);
            }
        }
    }

    pub(super) fn snapshot(&self, list: &HostList) -> u64 {
        let root = self.state.lock().unwrap_or_else(|e| e.into_inner()).root.clone();
        let gpu = root.block.gpu();
        list.keep_remap_snapshot(gpu, root);
        static SAID: std::sync::Once = std::sync::Once::new();
        SAID.call_once(|| tracing::info!("I10G immutable GPU map snapshot retained by recorded list"));
        gpu
    }

    #[cfg(feature = "diagnostics")]
    pub(super) fn debug_slot(&self, index: u32) -> String {
        let state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        format!("I10G words={:?} writes={} misses={} pending={}", state.root.words(index), state.writes, state.misses, state.pending.contains_key(&index))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bounded_slot_pool_never_overlaps() {
        let mut slots = Slots { next: 1, ..Default::default() };
        assert_eq!(slots.take(3), Some(1));
        assert_eq!(slots.take(3), Some(2));
        assert_eq!(slots.take(3), None);
        slots.free.push(1);
        assert_eq!(slots.take(3), Some(1));
        assert_eq!(slots.take(3), None);
    }

    #[test]
    #[ignore = "run alone on Windows WARP"]
    fn i10g_immutable_pages_and_physical_versions_on_warp() {
        let host = crate::host::host().expect("WARP");
        let remap = Remap::new(host, 1_245_184, 4, 262_144).expect("arena");
        let (resource, _) = host.upload_buffer(256).expect("resource");
        let index = 1_200_000;
        let a = remap.stage(index).expect("first physical slot");
        remap.publish(index, &Some(resource.clone()), &None, [4, 10, 0], false);
        let old = remap.state.lock().unwrap().root.clone();
        let b = remap.stage(index).expect("second physical slot");
        assert_ne!(a, b);
        remap.publish(index, &Some(resource.clone()), &None, [8, 20, 1], false);
        let new = remap.state.lock().unwrap().root.clone();
        assert_eq!(old.words(index), [a,4,10,0]);
        assert_eq!(new.words(index), [b,8,20,1]);
        assert_ne!(old.block.offset(), new.block.offset());
        let c = remap.stage(7).expect("last free slot");
        assert_ne!(a,c);
        assert_ne!(b,c);
        assert_eq!(remap.stage(8), None);
        drop(old);
        assert_eq!(remap.stage(8), Some(a), "old physical slot returns only after last snapshot");
        remap.publish(index, &None, &None, [0;3], false);
        assert_eq!(remap.existing(index), None);
        assert_eq!(new.words(index), [b,8,20,1]);
        assert_eq!(remap.stage(9), None, "cleared slot still owned by snapshot");
        drop(new);
        assert_eq!(remap.stage(9), Some(b));
    }
    #[test]
    #[ignore = "run alone on Windows WARP with V2 enabled"]
    fn i10g_real_heap_catalog_and_cow_publication_on_warp() {
        let host = crate::host::host().expect("WARP");
        let heap = super::super::HostHeap::new(false, 1_245_184).expect("versioned heap");
        let remap = heap.i84_remap.as_ref().and_then(|r| r.v2.as_ref()).expect("V2");
        let index = 1_200_000;
        let (a, _) = host.upload_buffer(256).expect("first resource");
        let (b, _) = host.upload_buffer(256).expect("second resource");
        let write = |resource: &ID3D12Resource| {
            let desc = D3D12_SHADER_RESOURCE_VIEW_DESC {
                Format: windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_R32_TYPELESS,
                ViewDimension: D3D12_SRV_DIMENSION_BUFFER,
                Shader4ComponentMapping: D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING,
                Anonymous: D3D12_SHADER_RESOURCE_VIEW_DESC_0 {
                    Buffer: D3D12_BUFFER_SRV { NumElements: 64, Flags: D3D12_BUFFER_SRV_FLAG_RAW, ..Default::default() },
                },
            };
            unsafe { host.device.CreateShaderResourceView(Some(resource), Some(&desc), heap.at(index)) };
            heap.put(index);
            heap.keep(index, Some(resource.clone()));
        };
        write(&a);
        let old = remap.state.lock().unwrap().root.clone();
        let physical_a = old.words(index)[0];
        assert!((1..abi::NULL_BASE).contains(&physical_a));
        write(&b);
        let new = remap.state.lock().unwrap().root.clone();
        let physical_b = new.words(index)[0];
        assert!((1..abi::NULL_BASE).contains(&physical_b));
        assert_ne!(physical_a, physical_b);
        heap.make_null(index);
        assert_eq!(remap.existing(index), None);
        assert_eq!(old.words(index)[0], physical_a);
        assert_eq!(new.words(index)[0], physical_b);
    }

    #[test]
    #[ignore = "run alone on Windows WARP with V2 enabled"]
    fn i11_dynamic_descriptor_metadata_and_clear_on_warp() {
        let host = crate::host::host().expect("WARP");
        let heap = super::super::HostHeap::new(false, 1_245_184).expect("versioned heap");
        let remap = heap.i84_remap.as_ref().and_then(|r| r.v2.as_ref()).expect("V2");
        let index = heap.dynamic(1).expect("dynamic slot");
        let (resource, _) = host.upload_buffer(256).expect("resource");
        // Metadata for a title address is copied into the real dynamic
        // entry, not kept at zero. Use a structure view as a pure address
        // fixture (no dereference of title memory).
        let mut desc = [0u32; 10];
        desc[1] = D3D12_SRV_DIMENSION_RAYTRACING_ACCELERATION_STRUCTURE.0 as u32;
        desc[4] = 0x1234_5600;
        desc[5] = 0x42;
        let view = crate::descriptor::View::Shader(0, Some(desc));
        heap.i11_dynamic_metadata(index, Some(&view));
        heap.keep(index, Some(resource.clone()));
        let physical = remap.dynamic_at + index - remap.count;
        let old = remap.state.lock().unwrap().root.clone();
        assert_eq!(old.words(index), [physical, 0, 0x1234_5600, 0x42]);
        // A real constant-buffer write must clear previous metadata.
        let gpu = unsafe { resource.GetGPUVirtualAddress() };
        heap.constant_at(index, &resource, gpu, 256);
        assert_eq!(remap.state.lock().unwrap().root.words(index), [physical, 0, 0, 0]);
        assert_eq!(old.words(index), [physical, 0, 0x1234_5600, 0x42]);
        // Address-only records must be visible to software traversal,
        // without pointing descriptor reads at a nonexistent RTAS.
        heap.i11_dynamic_metadata(index, Some(&view));
        heap.keep_bound(index, None, None, true);
        assert_eq!(remap.state.lock().unwrap().root.words(index), [abi::MISSING, 0, 0x1234_5600, 0x42]);
        heap.release(index, 1);
        assert_eq!(remap.state.lock().unwrap().root.words(index), [abi::MISSING, 0, 0, 0]);
    }

    /// Unlike the synthetic translator fixture, this reads the real host
    /// heap, root snapshots retained by HostList, and old/new physical
    /// descriptors after CPU replacement. The HLSL independently encodes
    /// the documented paged ABI; this is not a full State::bind test.
    #[test]
    #[ignore = "run alone on Windows WARP with V2 enabled"]
    fn i11_host_list_paged_map_gpu_readback_on_warp() {
        use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_R32_TYPELESS;
        let host = crate::host::host().expect("WARP");
        let device = &host.device;
        let heap = super::super::HostHeap::new(false, 1_245_184).expect("versioned heap");
        let remap = heap.i84_remap.as_ref().and_then(|r| r.v2.as_ref()).expect("V2");
        let _ = host.log_messages();
        let index = 1_200_000;
        let write = |value: u32| {
            let (resource, data) = host.upload_buffer(256).expect("source");
            unsafe {
                data.cast::<u32>().write(value);
                let desc = D3D12_SHADER_RESOURCE_VIEW_DESC {
                    Format: DXGI_FORMAT_R32_TYPELESS,
                    ViewDimension: D3D12_SRV_DIMENSION_BUFFER,
                    Shader4ComponentMapping: D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING,
                    Anonymous: D3D12_SHADER_RESOURCE_VIEW_DESC_0 {
                        Buffer: D3D12_BUFFER_SRV { NumElements: 64, Flags: D3D12_BUFFER_SRV_FLAG_RAW, ..Default::default() },
                    },
                };
                device.CreateShaderResourceView(&resource, Some(&desc), heap.at(index));
            }
            heap.put(index);
            heap.keep(index, Some(resource));
            remap.existing(index).expect("published physical descriptor")
        };
        // Bounded 64-entry SRV array contains the map and both test
        // physical slots; the title index is intentionally far above 1M.
        const READ_MAP: &str = r#"
#define RS "SRV(t0), DescriptorTable(SRV(t0, space=1, numDescriptors=64, flags=DESCRIPTORS_VOLATILE | DATA_VOLATILE)), UAV(u0), RootConstants(num32BitConstants=1,b0)"
ByteAddressBuffer directory : register(t0);
ByteAddressBuffer views[64] : register(t0, space1);
RWByteAddressBuffer result : register(u0);
cbuffer Input : register(b0) { uint logical; };
[RootSignature(RS)]
[numthreads(1,1,1)]
void main() {
    uint mid = directory.Load((logical >> 14) * 4);
    uint leaf = views[0].Load(mid + ((logical >> 8) & 63) * 4);
    uint4 entry = views[0].Load4(leaf + (logical & 255) * 16);
    uint value = views[entry.x].Load(0);
    result.Store4(0, uint4(value, entry.x, entry.y, entry.z));
}
"#;
        let shader = crate::host::compile(READ_MAP, windows::core::s!("main"), windows::core::s!("cs_5_1"))
            .expect("compile independent paged-map consumer");
        let root: ID3D12RootSignature = unsafe { device.CreateRootSignature(0, &shader) }.expect("root");
        let pso: ID3D12PipelineState = unsafe {
            device.CreateComputePipelineState(&D3D12_COMPUTE_PIPELINE_STATE_DESC {
                pRootSignature: std::mem::transmute_copy(&root),
                CS: D3D12_SHADER_BYTECODE { pShaderBytecode: shader.as_ptr().cast(), BytecodeLength: shader.len() },
                ..Default::default()
            })
        }.expect("pipeline");
        let output = host.uav_buffer(256).expect("output");
        let back = host.read_back_buffer(32).expect("readback");
        let record = |at: u64| {
            let list = host.new_list().expect("host list");
            let gpu = heap.binding_strides_gpu(&list).expect("snapshot binding");
            list.keep(&heap.heap);
            unsafe {
                list.list.SetDescriptorHeaps(&[Some(heap.heap.clone())]);
                list.list.SetComputeRootSignature(&root);
                list.list.SetPipelineState(&pso);
                list.list.SetComputeRootShaderResourceView(0, gpu);
                list.list.SetComputeRootDescriptorTable(1, heap.heap.GetGPUDescriptorHandleForHeapStart());
                list.list.SetComputeRootUnorderedAccessView(2, output.GetGPUVirtualAddress());
                list.list.SetComputeRoot32BitConstant(3, index, 0);
                list.list.ResourceBarrier(&[crate::host::transition(&output, D3D12_RESOURCE_STATE_COMMON, D3D12_RESOURCE_STATE_UNORDERED_ACCESS)]);
                list.list.Dispatch(1, 1, 1);
                list.list.ResourceBarrier(&[crate::host::transition(&output, D3D12_RESOURCE_STATE_UNORDERED_ACCESS, D3D12_RESOURCE_STATE_COPY_SOURCE)]);
                list.list.CopyBufferRegion(&back, at, &output, 0, 16);
                list.list.ResourceBarrier(&[crate::host::transition(&output, D3D12_RESOURCE_STATE_COPY_SOURCE, D3D12_RESOURCE_STATE_COMMON)]);
            }
            list.close();
            list
        };
        let a = write(0x1257_9bdf);
        let first = record(0);
        let b = write(0x2468_ace0);
        assert_ne!(a, b);
        assert!((1..64).contains(&a) && (1..64).contains(&b));
        let second = record(16);
        // No explicit Arc of the old root is kept by the test. The actual
        // HostList snapshots are responsible for both resources remaining.
        heap.make_null(index);
        assert_eq!(remap.existing(index), None);
        host.execute(&[&first, &second]);
        unsafe {
            let mut mapped = std::ptr::null_mut();
            back.Map(0, None, Some(&mut mapped)).expect("map");
            let words = std::slice::from_raw_parts(mapped.cast::<u32>(), 8);
            assert_eq!(words, [0x1257_9bdf, a, 0, 0, 0x2468_ace0, b, 0, 0]);
            back.Unmap(0, None);
        }
        assert!(unsafe { device.GetDeviceRemovedReason() }.is_ok());
        assert_eq!(host.log_messages(), None, "D3D12 debug layer reported an error");
        first.reset();
        second.reset();
    }

}
