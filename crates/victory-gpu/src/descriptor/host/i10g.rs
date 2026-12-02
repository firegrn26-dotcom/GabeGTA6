//! I10G: immutable GPU map versions. An Arc retained by the recorded host
//! list pins its root, middle and leaf pages AND the title descriptor
//! versions those pages name. Copy-on-write edits never touch such pages.
//! Dynamic table descriptors retain the existing per-list lifetime rules.
use super::{BoundBuffer, Kept};
use crate::host::{Host, HostList, fail};
use std::collections::{BTreeSet, HashMap};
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
    split_dynamic: bool,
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
            split_dynamic: std::env::var("GABEGTA6_I12_DYNAMIC_SPLIT").as_deref() == Ok("1"),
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

// I12: root and middle contain 512/256 useful bytes, not 4 KiB.
// All links remain byte offsets. Buddy allocation in 256-byte units
// coalesces freed subpages without permanently stranding size classes.
const UNIT: u32 = 256;
const ORDERS: usize = 5;
const ROOT_BYTES: u32 = abi::ROOT_ENTRIES as u32 * 4;
const MID_BYTES: u32 = abi::MID_ENTRIES as u32 * 4;
const PERSISTENT_DYNAMIC: u32 = 4096;
const MISSING_WORDS: [u32; 4] = [abi::MISSING, 0, 0, 0];

#[derive(Default)]
struct ArenaSlots {
    next: u32,
    free: [BTreeSet<u32>; ORDERS],
    live: [u32; ORDERS],
    peak_bytes: u32,
}
impl ArenaSlots {
    fn order(bytes: u32) -> usize {
        assert!((UNIT..=abi::PAGE_BYTES).contains(&bytes) && bytes.is_power_of_two());
        (bytes.trailing_zeros() - UNIT.trailing_zeros()) as usize
    }
    fn live_bytes(&self) -> u32 {
        self.live.iter().enumerate().map(|(i, n)| n * (UNIT << i)).sum()
    }
    fn take(&mut self, bytes: u32, capacity: u32) -> Option<u32> {
        let wanted = Self::order(bytes);
        let mut order = wanted;
        let offset = loop {
            if let Some(offset) = self.free[order].pop_first() { break offset; }
            if order == ORDERS - 1 {
                if self.next.checked_add(abi::PAGE_BYTES)? > capacity { return None; }
                let offset = self.next;
                self.next += abi::PAGE_BYTES;
                break offset;
            }
            order += 1;
        };
        while order > wanted {
            order -= 1;
            self.free[order].insert(offset + (UNIT << order));
        }
        self.live[wanted] += 1;
        self.peak_bytes = self.peak_bytes.max(self.live_bytes());
        Some(offset)
    }
    fn give(&mut self, mut offset: u32, bytes: u32) {
        let mut order = Self::order(bytes);
        self.live[order] -= 1;
        while order < ORDERS - 1 {
            let buddy = offset ^ (UNIT << order);
            if !self.free[order].remove(&buddy) { break; }
            offset = offset.min(buddy);
            order += 1;
        }
        assert!(self.free[order].insert(offset), "I12 double free of map page");
    }
}
struct Arena {
    buffer: ID3D12Resource,
    cpu: usize,
    gpu: u64,
    bytes: u32,
    slots: Mutex<ArenaSlots>,
}
impl Arena {
    fn new(host: &Host, mb: u32) -> Option<Arc<Self>> {
        let bytes = mb << 20;
        let (buffer, data) = host.upload_buffer(u64::from(bytes))?;
        let gpu = unsafe { buffer.GetGPUVirtualAddress() };
        let this = Arc::new(Self {
            buffer, cpu: data as usize, gpu, bytes,
            slots: Mutex::new(ArenaSlots { next: 2 * abi::PAGE_BYTES, ..Default::default() }),
        });
        // Preserve the ABI's default missing leaf and middle offsets.
        unsafe {
            std::ptr::write_bytes(data, 0, (2 * abi::PAGE_BYTES) as usize);
            for i in 0..abi::LEAF_ENTRIES {
                (data as *mut u32).add(4 * i).write(abi::MISSING);
            }
        }
        Some(this)
    }
    fn block(self: &Arc<Self>, bytes: u32) -> Block {
        let mut slots = self.slots.lock().unwrap_or_else(|e| e.into_inner());
        let before = slots.next;
        let Some(offset) = slots.take(bytes, self.bytes) else {
            fail(format_args!("I10G immutable map arena exhausted (I12 {} bytes, live {}, reserved {}, roots {}, middles {}, leaves {}); refusing unsafe reuse",
                self.bytes, slots.live_bytes(), slots.next, slots.live[1], slots.live[0], slots.live[4]));
        };
        if before != slots.next && (slots.next / abi::PAGE_BYTES).is_power_of_two() && slots.next >= 4 << 20 {
            tracing::info!(reserved_bytes = slots.next, live_bytes = slots.live_bytes(), peak_bytes = slots.peak_bytes,
                capacity_bytes = self.bytes, roots = slots.live[1], middles = slots.live[0], leaves = slots.live[4],
                "I12 compact map arena high water");
        }
        Block { arena: self.clone(), offset, bytes }
    }
}
struct Block { arena: Arc<Arena>, offset: u32, bytes: u32 }
impl Block {
    fn offset(&self) -> u32 { self.offset }
    fn ptr(&self) -> *mut u32 { (self.arena.cpu + self.offset as usize) as *mut u32 }
    fn gpu(&self) -> u64 { self.arena.gpu + u64::from(self.offset) }
    fn fill(&mut self, value: u32) {
        for i in 0..(self.bytes / 4) as usize {
            unsafe { self.ptr().add(i).write(value) };
        }
    }
    fn write(&mut self, at: usize, value: u32) {
        assert!(at < (self.bytes / 4) as usize);
        unsafe { self.ptr().add(at).write(value) };
    }
    fn read(&self, at: usize) -> u32 {
        assert!(at < (self.bytes / 4) as usize);
        unsafe { self.ptr().add(at).read() }
    }
    fn copy_default(&mut self) {
        assert_eq!(self.bytes, abi::PAGE_BYTES);
        unsafe { std::ptr::copy_nonoverlapping(self.arena.cpu as *const u8, self.ptr().cast::<u8>(), self.bytes as usize) };
    }
}
impl Clone for Block {
    fn clone(&self) -> Self {
        let other = self.arena.block(self.bytes);
        unsafe { std::ptr::copy_nonoverlapping(self.ptr(), other.ptr(), (self.bytes / 4) as usize) };
        other
    }
}
impl Drop for Block {
    fn drop(&mut self) {
        self.arena.slots.lock().unwrap_or_else(|e| e.into_inner()).give(self.offset, self.bytes);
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
        let mut block = arena.block(abi::PAGE_BYTES);
        block.copy_default();
        Self { block, versions: vec![None; abi::LEAF_ENTRIES] }
    }
}
#[derive(Clone)]
struct Mid { block: Block, leaves: Vec<Option<Arc<Leaf>>> }
impl Mid {
    fn new(arena: &Arc<Arena>) -> Self {
        let mut block = arena.block(MID_BYTES);
        block.fill(0);
        Self { block, leaves: vec![None; abi::MID_ENTRIES] }
    }
}
#[derive(Clone)]
struct Root { block: Block, mids: Vec<Option<Arc<Mid>>> }
impl Root {
    fn new(arena: &Arc<Arena>) -> Self {
        let mut block = arena.block(ROOT_BYTES);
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
    // Only during construction, before any snapshot can reach the GPU.
    fn install_fixed(&mut self, index: u32, leaf: Arc<Leaf>) {
        let (a,b,c) = Self::split(index);
        assert_eq!(c, 0);
        let arena = self.block.arena.clone();
        let mid = Arc::make_mut(self.mids[a].get_or_insert_with(|| Arc::new(Mid::new(&arena))));
        assert!(mid.leaves[b].is_none());
        mid.block.write(b, leaf.block.offset());
        mid.leaves[b] = Some(leaf);
        self.block.write(a, mid.block.offset());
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

struct State {
    root: Arc<Root>, pending: HashMap<u32, Option<Lease>>, writes: u64, misses: u64,
    fixed_written: Vec<bool>, fixed_writes: u64, fixed_clears: u64,
}
pub(super) struct Remap {
    arena: Arc<Arena>,
    pool: Arc<PhysicalPool>,
    state: Mutex<State>,
    count: u32,
    dynamic_at: u32,
    dynamic: u32,
    limit: u32,
    // These entire leaves cover ONLY recording-owned slots, never title
    // descriptors or the long-lived memory directory's dynamic allocation.
    fixed_first: u32,
    fixed_end: u32,
    fixed: Vec<Arc<Leaf>>,
}

impl Remap {
    pub(super) fn new(host: &Host, count: u32, dynamic_at: u32, dynamic: u32) -> Option<Self> {
        let config = config();
        let arena = Arena::new(host, config.arena_mb)?;
        let mut root = Root::new(&arena);
        let width = abi::LEAF_ENTRIES as u32;
        let (fixed_first, fixed_end) = if config.split_dynamic && dynamic > PERSISTENT_DYNAMIC + 2 * width {
            (count.div_ceil(width) * width, (count + dynamic - PERSISTENT_DYNAMIC) / width * width)
        } else { (count + dynamic, count + dynamic) };
        let mut fixed = Vec::new();
        for index in (fixed_first..fixed_end).step_by(abi::LEAF_ENTRIES) {
            let leaf = Arc::new(Leaf::new(&arena));
            root.install_fixed(index, leaf.clone());
            fixed.push(leaf);
        }
        tracing::info!(root_bytes = ROOT_BYTES, middle_bytes = MID_BYTES, leaf_bytes = abi::PAGE_BYTES,
            fixed_first, fixed_end, fixed_leaves = fixed.len(), persistent_slots = count + dynamic - fixed_end,
            "I12 compact map and recording-owned dynamic leaves initialized");
        tracing::info!(count, dynamic_at, dynamic, limit = config.limit, arena_mb = config.arena_mb,
            "I10G immutable map and versioned title descriptor pool initialized");
        Some(Self {
            arena,
            pool: Arc::new(PhysicalPool { end: dynamic_at, slots: Mutex::new(Slots { next: 1, ..Default::default() }) }),
            state: Mutex::new(State { root: Arc::new(root), pending: HashMap::new(), writes: 0, misses: 0,
                fixed_written: vec![false; (fixed_end - fixed_first) as usize], fixed_writes: 0, fixed_clears: 0 }),
            count, dynamic_at, dynamic, limit: config.limit, fixed_first, fixed_end, fixed,
        })
    }

    pub(super) fn buffer(&self) -> (&ID3D12Resource, u32) {
        (&self.arena.buffer, self.arena.bytes / 4)
    }

    pub(super) fn transient_end(&self) -> u32 { self.fixed_end - self.count }
    pub(super) fn persistent_start(&self) -> Option<u32> {
        (!self.fixed.is_empty()).then_some(self.transient_end())
    }
    fn fixed_index(&self, index: u32) -> Option<usize> {
        (self.fixed_first..self.fixed_end).contains(&index).then(|| (index - self.fixed_first) as usize)
    }
    pub(super) fn assert_transient_unpublished(&self, index: u32) {
        if let Some(at) = self.fixed_index(index) {
            let state = self.state.lock().unwrap_or_else(|e| e.into_inner());
            if state.fixed_written[at] {
                fail(format_args!("I12 recording-owned dynamic descriptor {index} rewritten before release"));
            }
        }
    }
    // Callers hold State's mutex. A recording owns its dynamic slots
    // exclusively until reset/drop after GPU completion. Each fixed entry
    // is published once before binding and cleared only after ownership
    // ends. Other entries in the same leaf are independent dwords.
    // Permanent BVH slots remain COW.
    fn write_fixed(&self, at: usize, words: [u32; 4]) {
        let leaf = &self.fixed[at / abi::LEAF_ENTRIES];
        let offset = (at % abi::LEAF_ENTRIES) * 4;
        for (i, word) in words.into_iter().enumerate() {
            unsafe { leaf.block.ptr().add(offset + i).write_volatile(word) };
        }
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
        if let Some(at) = self.fixed_index(index) {
            if state.fixed_written[at] {
                fail(format_args!("I12 recording-owned dynamic descriptor {index} published twice before release"));
            }
            self.write_fixed(at, words);
            state.fixed_written[at] = true;
            state.fixed_writes += 1;
            if state.fixed_writes.is_power_of_two() {
                tracing::info!(writes = state.fixed_writes, clears = state.fixed_clears, cow_writes = state.writes,
                    "I12 recording-owned dynamic map publications (no COW)");
            }
            return;
        }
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
            if let Some(at) = self.fixed_index(index) {
                if state.fixed_written[at] {
                    self.write_fixed(at, MISSING_WORDS);
                    state.fixed_written[at] = false;
                    state.fixed_clears += 1;
                }
            } else if state.root.words(index) != MISSING_WORDS {
                Arc::make_mut(&mut state.root).set(index, MISSING_WORDS, None);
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
    pub(super) fn snapshot_words(&self, list: &HostList, gpu: u64, index: u32) -> Option<[u32; 4]> {
        if index >= self.count + self.dynamic { return None; }
        let root = list.remap_snapshot::<Root>(gpu)?;
        if !Arc::ptr_eq(&root.block.arena, &self.arena) { return None; }
        // Serialize diagnostic CPU reads with fixed-page publications.
        let _held = self.state.lock().unwrap_or_else(|e| e.into_inner());
        Some(root.words(index))
    }

    #[cfg(feature = "diagnostics")]
    pub(super) fn debug_slot(&self, index: u32) -> String {
        let state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        format!("I10G words={:?} writes={} misses={} pending={} I12 fixed_writes={} fixed_clears={}", state.root.words(index), state.writes, state.misses, state.pending.contains_key(&index), state.fixed_writes, state.fixed_clears)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn i12_compact_buddy_recycles_across_size_classes() {
        let mut a = ArenaSlots { next: 2 * abi::PAGE_BYTES, ..Default::default() };
        let cap = 3 * abi::PAGE_BYTES;
        let root = a.take(ROOT_BYTES, cap).unwrap();
        let mid = a.take(MID_BYTES, cap).unwrap();
        assert_eq!(root % ROOT_BYTES, 0);
        assert_eq!(mid % MID_BYTES, 0);
        assert_ne!(root, mid);
        assert_eq!(a.live_bytes(), ROOT_BYTES + MID_BYTES);
        assert_eq!(a.take(abi::PAGE_BYTES, cap), None);
        a.give(root, ROOT_BYTES);
        a.give(mid, MID_BYTES);
        let leaf = a.take(abi::PAGE_BYTES, cap).unwrap();
        assert_eq!(leaf, 2 * abi::PAGE_BYTES);
        a.give(leaf, abi::PAGE_BYTES);
        let offsets: Vec<_> = (0..16).map(|_| a.take(MID_BYTES, cap).unwrap()).collect();
        assert_eq!(a.take(MID_BYTES, cap), None);
        for at in offsets.into_iter().rev() { a.give(at, MID_BYTES); }
        assert_eq!(a.live_bytes(), 0);
        assert_eq!(a.take(abi::PAGE_BYTES, cap), Some(leaf));
    }

    #[test]
    #[ignore = "run alone on Windows WARP with split dynamic enabled"]
    fn i12_dynamic_stress_retains_title_snapshots_on_warp() {
        let host = crate::host::host().expect("WARP");
        // Not leaf-aligned: the first partial page must stay COW.
        let heap = super::super::HostHeap::new(false, 1_245_185).expect("heap");
        let remap = heap.i84_remap.as_ref().and_then(|r| r.v2.as_ref()).expect("V2");
        assert!(!remap.fixed.is_empty());
        let (resource, _) = host.upload_buffer(256).expect("resource");
        let persistent = heap.persistent_dynamic(PERSISTENT_DYNAMIC).expect("permanent BVH allocation");
        assert!(persistent >= remap.fixed_end);
        assert_eq!(remap.fixed_index(persistent), None);
        let pad = remap.fixed_first - remap.count;
        let partial = heap.dynamic(pad).expect("partial page");
        assert_eq!(partial, remap.count);
        let title = 1_200_000;
        let a = remap.stage(title).unwrap();
        remap.publish(title, &Some(resource.clone()), &None, [4, 10, 0], false);
        let original = remap.state.lock().unwrap().root.clone();
        let before = remap.arena.slots.lock().unwrap().live_bytes();
        let mut snapshots = Vec::new();
        // 131,072 publications; retain 32,768 root references. Dynamic-only
        // work must allocate no new COW pages, even with roots retained.
        for _ in 0..4 {
            let first = heap.dynamic(32_768).expect("transient range");
            assert!(first >= remap.fixed_first && first + 32_768 <= remap.fixed_end);
            for index in first..first + 32_768 {
                remap.publish(index, &Some(resource.clone()), &None, [4, index, 0], false);
                if index % 4 == 0 { snapshots.push(remap.state.lock().unwrap().root.clone()); }
            }
            assert_eq!(remap.state.lock().unwrap().root.words(first),
                [remap.dynamic_at + first - remap.count, 4, first, 0]);
            // Simulate end of recording only: no old GPU work is in flight.
            heap.release(first, 32_768);
            assert_eq!(remap.state.lock().unwrap().root.words(first), MISSING_WORDS);
        }
        assert_eq!(remap.arena.slots.lock().unwrap().live_bytes(), before);
        assert_eq!(snapshots.len(), 32_768);
        assert!(snapshots.iter().all(|root| Arc::ptr_eq(root, &original)));
        let b = remap.stage(title).unwrap();
        remap.publish(title, &Some(resource.clone()), &None, [8, 20, 1], false);
        assert_ne!(a, b);
        assert_eq!(original.words(title), [a,4,10,0]);
        assert_eq!(remap.state.lock().unwrap().root.words(title), [b,8,20,1]);
        // Persistent tail and partial page retain original COW semantics.
        for index in [persistent, partial] {
            remap.publish(index, &Some(resource.clone()), &None, [4, 7, 0], false);
            let old = remap.state.lock().unwrap().root.clone();
            remap.publish(index, &Some(resource.clone()), &None, [8, 9, 0], false);
            assert_eq!(old.words(index)[1..], [4, 7, 0]);
        }
        let state = remap.state.lock().unwrap();
        assert_eq!(state.fixed_writes, 131_072);
        assert_eq!(state.fixed_clears, 131_072);
    }

    #[test]
    #[ignore = "run alone on Windows WARP with split dynamic enabled"]
    fn i12_distinct_title_roots_reclaim_compact_pages_on_warp() {
        let host = crate::host::host().expect("WARP");
        let remap = Remap::new(host, 1_245_184, 20_000, 262_144).expect("arena");
        let (resource, _) = host.upload_buffer(256).expect("resource");
        let index = 1_200_000;
        let base = remap.arena.slots.lock().unwrap().live_bytes();
        for _ in 0..2 {
            let mut retained = Vec::new();
            for n in 0..8192u32 {
                let physical = remap.stage(index).expect("physical descriptor lease");
                remap.publish(index, &Some(resource.clone()), &None, [4, n, 0], false);
                retained.push((physical, remap.state.lock().unwrap().root.clone()));
            }
            for (n, (physical, root)) in retained.iter().enumerate() {
                assert_eq!(root.words(index), [*physical, 4, n as u32, 0]);
            }
            let live = remap.arena.slots.lock().unwrap().live_bytes();
            assert!(live <= base + 8192 * (ROOT_BYTES + MID_BYTES + abi::PAGE_BYTES));
            drop(retained);
            assert!(remap.arena.slots.lock().unwrap().live_bytes() <= base + ROOT_BYTES + MID_BYTES + abi::PAGE_BYTES);
        }
    }

    /// Real descriptors and GPU readback, not just metadata bookkeeping.
    /// Two recordings own disjoint slots simultaneously. Re-submit one,
    /// wait/reset, reuse its exact index, and verify the replacement.
    #[test]
    #[ignore = "run alone on Windows WARP with split dynamic enabled"]
    fn i12_fixed_dynamic_gpu_readback_and_reuse_on_warp() {
        let host = crate::host::host().expect("WARP");
        let device = &host.device;
        let heap = super::super::HostHeap::new(false, 1_245_184).expect("heap");
        let remap = heap.i84_remap.as_ref().and_then(|r| r.v2.as_ref()).expect("V2");
        assert!(!remap.fixed.is_empty());
        let _ = host.log_messages();
        let write = |index: u32, value: u32| {
            assert!(remap.fixed_index(index).is_some());
            let (resource, data) = host.upload_buffer(256).expect("source");
            unsafe { data.cast::<u32>().write(value) };
            heap.raw_at(index, &resource, 0, 256);
        };
        const READ_MAP: &str = r#"
#define RS "SRV(t0), SRV(t1), DescriptorTable(SRV(t2, flags=DESCRIPTORS_VOLATILE | DATA_VOLATILE)), UAV(u0), RootConstants(num32BitConstants=1,b0)"
ByteAddressBuffer directory : register(t0);
ByteAddressBuffer pool : register(t1);
ByteAddressBuffer source : register(t2);
RWByteAddressBuffer result : register(u0);
cbuffer Input : register(b0) { uint logical; };
[RootSignature(RS)]
[numthreads(1,1,1)]
void main() {
    uint mid = directory.Load((logical >> 14) * 4);
    uint leaf = pool.Load(mid + ((logical >> 8) & 63) * 4);
    uint4 entry = pool.Load4(leaf + (logical & 255) * 16);
    result.Store4(0, uint4(source.Load(0), entry.x, entry.y, entry.z));
}
"#;
        let shader = crate::host::compile(READ_MAP, windows::core::s!("main"), windows::core::s!("cs_5_1"))
            .expect("compile fixed map consumer");
        let root: ID3D12RootSignature = unsafe { device.CreateRootSignature(0, &shader) }.expect("root");
        let pso: ID3D12PipelineState = unsafe {
            device.CreateComputePipelineState(&D3D12_COMPUTE_PIPELINE_STATE_DESC {
                pRootSignature: std::mem::transmute_copy(&root),
                CS: D3D12_SHADER_BYTECODE { pShaderBytecode: shader.as_ptr().cast(), BytecodeLength: shader.len() },
                ..Default::default()
            })
        }.expect("pipeline");
        let output = host.uav_buffer(256).expect("output");
        let back = host.read_back_buffer(48).expect("readback");
        let record = |index: u32, at: u64| {
            let list = host.new_list().expect("list");
            let gpu = heap.binding_strides_gpu(&list).expect("snapshot");
            list.keep(&heap.heap);
            unsafe {
                list.list.SetDescriptorHeaps(&[Some(heap.heap.clone())]);
                list.list.SetComputeRootSignature(&root);
                list.list.SetPipelineState(&pso);
                list.list.SetComputeRootShaderResourceView(0, gpu);
                list.list.SetComputeRootShaderResourceView(1, remap.arena.gpu);
                list.list.SetComputeRootDescriptorTable(2, heap.gpu_handle(index));
                list.list.SetComputeRootUnorderedAccessView(3, output.GetGPUVirtualAddress());
                list.list.SetComputeRoot32BitConstant(4, index, 0);
                list.list.ResourceBarrier(&[crate::host::transition(&output, D3D12_RESOURCE_STATE_COMMON, D3D12_RESOURCE_STATE_UNORDERED_ACCESS)]);
                list.list.Dispatch(1, 1, 1);
                list.list.ResourceBarrier(&[crate::host::transition(&output, D3D12_RESOURCE_STATE_UNORDERED_ACCESS, D3D12_RESOURCE_STATE_COPY_SOURCE)]);
                list.list.CopyBufferRegion(&back, at, &output, 0, 16);
                list.list.ResourceBarrier(&[crate::host::transition(&output, D3D12_RESOURCE_STATE_COPY_SOURCE, D3D12_RESOURCE_STATE_COMMON)]);
            }
            list.close();
            list
        };
        let a = heap.dynamic(1).expect("first slot");
        write(a, 0x1257_9bdf);
        let first = record(a, 0);
        let b = heap.dynamic(1).expect("second slot");
        assert_ne!(a, b);
        write(b, 0x2468_ace0);
        let second = record(b, 16);
        host.execute(&[&first, &second]);
        host.execute(&[&first]);
        first.reset();
        heap.release(a, 1);
        assert_eq!(remap.state.lock().unwrap().root.words(a), MISSING_WORDS);
        // Force next allocation to reuse A, not merely a different index.
        heap.next.lock().unwrap().0 = a - remap.count;
        let c = heap.dynamic(1).expect("recycled first slot");
        assert_eq!(c, a);
        write(c, 0xdead_beef);
        let third = record(c, 32);
        host.execute(&[&third]);
        unsafe {
            let mut mapped = std::ptr::null_mut();
            back.Map(0, None, Some(&mut mapped)).expect("map");
            let words = std::slice::from_raw_parts(mapped.cast::<u32>(), 12);
            let pa = remap.dynamic_at + a - remap.count;
            let pb = remap.dynamic_at + b - remap.count;
            assert_eq!(words, [0x1257_9bdf, pa, 0, 0, 0x2468_ace0, pb, 0, 0, 0xdead_beef, pa, 0, 0]);
            back.Unmap(0, None);
        }
        assert!(unsafe { device.GetDeviceRemovedReason() }.is_ok());
        assert_eq!(host.log_messages(), None, "D3D12 debug layer reported an error");
        second.reset();
        third.reset();
        heap.release(b, 1);
        heap.release(c, 1);
    }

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
