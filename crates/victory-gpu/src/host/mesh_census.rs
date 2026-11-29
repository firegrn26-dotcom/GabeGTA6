//! I5.9 diagnostic-only indirect mesh census. The host never guesses the
//! title's GPU-generated mesh counts: a few already-clamped argument words
//! are copied into each list's own small READBACK buffer and examined only
//! when the list has finished on the GPU (`HostList::reset`).
//!
//! GPU samples are intentionally sparse and have copy/barrier overhead; the
//! resulting FPS is not a benchmark. No title/game assets or GPU buffers are
//! uploaded or persisted. The census does not affect any indirect count.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};

use windows::Win32::Graphics::Direct3D12::*;
use windows::Win32::Graphics::Dxgi::Common::*;

use super::{HostList, host, transition};

const SAMPLE_EVERY: u64 = 16;
const RECORDS_PER_CALL: u32 = 8;
const MAX_RECORDS_PER_LIST: usize = 128;

static NEXT_CALL: AtomicU64 = AtomicU64::new(0);
static CALLS: AtomicU64 = AtomicU64::new(0);
static RECORDS: AtomicU64 = AtomicU64::new(0);
static POTENTIAL: AtomicU64 = AtomicU64::new(0);
static GENERATORS: AtomicU64 = AtomicU64::new(0);
static MAX_SLICES: AtomicU64 = AtomicU64::new(0);
static SAMPLED: AtomicU64 = AtomicU64::new(0);
static SAMPLED_POTENTIAL: AtomicU64 = AtomicU64::new(0);
static SAMPLED_REAL: AtomicU64 = AtomicU64::new(0);
static SAMPLED_EMPTY: AtomicU64 = AtomicU64::new(0);
static SAMPLED_ZERO_RECORDS: AtomicU64 = AtomicU64::new(0);
static SAMPLED_GROUPS: AtomicU64 = AtomicU64::new(0);
static MAX_REAL_GROUPS: AtomicU64 = AtomicU64::new(0);
static MISSED: AtomicU64 = AtomicU64::new(0);

pub(super) fn on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("VICTORY_MESH_WORK_CENSUS").is_some_and(|v| v == "1"))
}

pub(super) fn cpu_bounds(records: u32, capacity: u32, batched: bool) {
    if !on() || capacity == 0 || records == 0 {
        return;
    }
    let slices = 65_535u32.div_ceil(capacity);
    let potential = u64::from(records) * u64::from(slices);
    let argument_dispatches = u64::from(records)
        * u64::from(if batched { slices.div_ceil(crate::mesh_args::BATCH_LIMIT) } else { slices });
    CALLS.fetch_add(1, Ordering::Relaxed);
    RECORDS.fetch_add(u64::from(records), Ordering::Relaxed);
    POTENTIAL.fetch_add(potential, Ordering::Relaxed);
    GENERATORS.fetch_add(argument_dispatches, Ordering::Relaxed);
    MAX_SLICES.fetch_max(u64::from(slices), Ordering::Relaxed);
}

/// The same ceiling the mesh shader implements, but evaluated on completed
/// GPU-side records, not the 65,535-group host-side maximum.
fn actual_slices(groups: u32, capacity: u32) -> u32 {
    groups.min(65_535).div_ceil(capacity.max(1))
}

#[derive(Clone, Copy)]
struct Probe {
    /// The record's word in the readback buffer (4 bytes per sample).
    index: usize,
    capacity: u32,
    potential: u32,
}

pub(super) struct Readback {
    buffer: ID3D12Resource,
    probes: Vec<Probe>,
}

impl Readback {
    fn new() -> Option<Self> {
        let device = &host()?.device;
        let props = D3D12_HEAP_PROPERTIES { Type: D3D12_HEAP_TYPE_READBACK, ..Default::default() };
        let desc = D3D12_RESOURCE_DESC {
            Dimension: D3D12_RESOURCE_DIMENSION_BUFFER,
            Width: (MAX_RECORDS_PER_LIST * 4) as u64,
            Height: 1,
            DepthOrArraySize: 1,
            MipLevels: 1,
            SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
            Layout: D3D12_TEXTURE_LAYOUT_ROW_MAJOR,
            ..Default::default()
        };
        let mut buffer = None;
        // SAFETY: an ordinary, bounded readback allocation (512 bytes).
        unsafe {
            device
                .CreateCommittedResource(&props, D3D12_HEAP_FLAG_NONE, &desc, D3D12_RESOURCE_STATE_COPY_DEST, None, &mut buffer)
                .ok()?;
        }
        Some(Self { buffer: buffer?, probes: Vec::new() })
    }

    fn completed(&mut self) {
        if self.probes.is_empty() {
            return;
        }
        let mut data = std::ptr::null_mut();
        let range = D3D12_RANGE { Begin: 0, End: self.probes.len() * 4 };
        // SAFETY: HostList::reset runs only after the list's GPU completion.
        unsafe {
            if self.buffer.Map(0, Some(&range), Some(&mut data)).is_err() || data.is_null() {
                MISSED.fetch_add(self.probes.len() as u64, Ordering::Relaxed);
                self.probes.clear();
                return;
            }
            let words = std::slice::from_raw_parts(data.cast::<u32>(), self.probes.len());
            for probe in &self.probes {
                let groups = words[probe.index].min(65_535);
                let real = actual_slices(groups, probe.capacity);
                SAMPLED.fetch_add(1, Ordering::Relaxed);
                SAMPLED_POTENTIAL.fetch_add(u64::from(probe.potential), Ordering::Relaxed);
                SAMPLED_REAL.fetch_add(u64::from(real), Ordering::Relaxed);
                SAMPLED_EMPTY.fetch_add(u64::from(probe.potential.saturating_sub(real)), Ordering::Relaxed);
                SAMPLED_ZERO_RECORDS.fetch_add(u64::from(groups == 0), Ordering::Relaxed);
                SAMPLED_GROUPS.fetch_add(u64::from(groups), Ordering::Relaxed);
                MAX_REAL_GROUPS.fetch_max(u64::from(groups), Ordering::Relaxed);
            }
            self.buffer.Unmap(0, None);
        }
        self.probes.clear();
    }
}

/// Kept in one HostList (never shared between concurrently executing lists).
/// A selected indirect call samples at most eight evenly spaced records.
pub(super) type Slot = Mutex<Option<Readback>>;

pub(super) fn probe(
    list: &HostList,
    slot: &Slot,
    bounded: &ID3D12Resource,
    at: u64,
    stride: u32,
    records: u32,
    capacity: u32,
) {
    if !on() || records == 0 || capacity == 0 {
        return;
    }
    if !NEXT_CALL.fetch_add(1, Ordering::Relaxed).is_multiple_of(SAMPLE_EVERY) {
        return;
    }
    let mut lock = slot.lock().unwrap_or_else(|e| e.into_inner());
    if lock.is_none() {
        *lock = Readback::new();
    }
    let Some(back) = lock.as_mut() else {
        MISSED.fetch_add(1, Ordering::Relaxed);
        return;
    };
    let remaining = MAX_RECORDS_PER_LIST - back.probes.len();
    let take = (records as usize).min(RECORDS_PER_CALL as usize).min(remaining);
    if take == 0 {
        MISSED.fetch_add(1, Ordering::Relaxed);
        return;
    }
    let potential = 65_535u32.div_ceil(capacity);
    let limit = unsafe { bounded.GetDesc().Width };
    let mut positions = Vec::with_capacity(take);
    for i in 0..take {
        let record_index = (i as u64 * u64::from(records) / take as u64) as u32;
        let source_at = at.saturating_add(u64::from(record_index) * u64::from(stride));
        if source_at.checked_add(4).is_none_or(|end| end > limit) {
            MISSED.fetch_add(1, Ordering::Relaxed);
            continue;
        }
        positions.push(source_at);
    }
    if positions.is_empty() {
        return;
    }
    let l = &list.list;
    // SAFETY: the clamp's records are in INDIRECT_ARGUMENT state, as they
    // already are before every mesh-as-compute stage. Copying does not mutate
    // them; the original state is restored before the indirect execution.
    unsafe {
        l.ResourceBarrier(&[transition(bounded, D3D12_RESOURCE_STATE_INDIRECT_ARGUMENT, D3D12_RESOURCE_STATE_COPY_SOURCE)]);
        for source_at in positions {
            let index = back.probes.len();
            l.CopyBufferRegion(&back.buffer, (index * 4) as u64, bounded, source_at, 4);
            back.probes.push(Probe { index, capacity, potential });
        }
        l.ResourceBarrier(&[transition(bounded, D3D12_RESOURCE_STATE_COPY_SOURCE, D3D12_RESOURCE_STATE_INDIRECT_ARGUMENT)]);
    }
}

pub(super) fn completed(slot: &Slot) {
    if !on() {
        return;
    }
    if let Some(back) = slot.lock().unwrap_or_else(|e| e.into_inner()).as_mut() {
        back.completed();
    }
}

/// Emitted by the existing five-second host meter. GPU sample readings lag
/// until a command list is reused; do not treat these as exact frame windows.
pub(super) fn line(frames: f64) {
    if !on() {
        return;
    }
    let take = |a: &AtomicU64| a.swap(0, Ordering::Relaxed);
    let calls = take(&CALLS);
    let records = take(&RECORDS);
    let potential = take(&POTENTIAL);
    let generators = take(&GENERATORS);
    let max_slices = take(&MAX_SLICES);
    let sampled = take(&SAMPLED);
    let sample_potential = take(&SAMPLED_POTENTIAL);
    let real = take(&SAMPLED_REAL);
    let empty = take(&SAMPLED_EMPTY);
    let zero_records = take(&SAMPLED_ZERO_RECORDS);
    let groups = take(&SAMPLED_GROUPS);
    let max_groups = take(&MAX_REAL_GROUPS);
    let missed = take(&MISSED);
    tracing::info!(
        calls,
        records,
        potential_slices = potential,
        potential_slices_per_frame = format_args!("{:.1}", potential as f64 / frames.max(1.0)),
        possible_execute_indirect_commands = potential.saturating_mul(2),
        argument_generator_dispatches = generators,
        max_slices_per_record = max_slices,
        "I5.9 mesh CPU bounds (all host lists; counts are worst-case, NOT actual GPU groups)"
    );
    tracing::info!(
        sampled_gpu_records = sampled,
        sample_potential_slices = sample_potential,
        sample_nonzero_slices = real,
        sample_empty_slices = empty,
        sample_empty_percent = format_args!("{:.1}", if sample_potential > 0 { empty as f64 * 100.0 / sample_potential as f64 } else { 0.0 }),
        sample_zero_group_records = zero_records,
        sample_total_gpu_groups = groups,
        sample_largest_gpu_group_count = max_groups,
        probe_failures_or_budget_skips = missed,
        "I5.9 mesh GPU readback (1/16 calls, up to 8 records/call, delayed to completed list reuse; diagnostic ONLY)"
    );
}

#[cfg(test)]
mod tests {
    use super::actual_slices;

    #[test]
    fn zero_groups_are_empty_and_groups_round_up_to_capacity() {
        assert_eq!(actual_slices(0, 4), 0);
        assert_eq!(actual_slices(1, 4), 1);
        assert_eq!(actual_slices(4, 4), 1);
        assert_eq!(actual_slices(5, 4), 2);
        assert_eq!(actual_slices(183, 64), 3);
        assert_eq!(actual_slices(65535, 64), 1024);
        assert_eq!(actual_slices(100000, 64), 1024);
    }
}
