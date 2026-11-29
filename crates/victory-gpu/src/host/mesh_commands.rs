//! I6.1: opt-in *emitted* mesh-fallback command census. No GPU readback,
//! shader changes, resource-state changes, or F9/F10 markers.
//!
//! Unlike the I5.9 worst-case bounds, these counts include early exits and
//! omitted graphics draws. They cover the mesh-as-compute fallback ONLY;
//! `State::bind` and the title's other D3D12 work are not counted here.

use std::collections::BTreeMap;
use std::hash::{Hash, Hasher};
use std::sync::{LazyLock, Mutex, OnceLock};

const MAX_LOGGED_FRAMES: usize = 512;

#[derive(Default, Clone, Copy)]
struct Totals {
    calls: u64,
    records: u64,
    potential_slices: u64,
    argument_attempts: u64,
    argument_dispatches: u64,
    compute_indirect: u64,
    draw_indirect: u64,
    bounded_barriers: u64,
    argument_barriers: u64,
    output_barriers: u64,
    compute_bind_attempts: u64,
    explicit_root_writes: u64,
    failed_compute_binds: u64,
    failed_draw_prepares: u64,
}

impl Totals {
    fn add(&mut self, other: &Self) {
        self.calls += other.calls;
        self.records += other.records;
        self.potential_slices += other.potential_slices;
        self.argument_attempts += other.argument_attempts;
        self.argument_dispatches += other.argument_dispatches;
        self.compute_indirect += other.compute_indirect;
        self.draw_indirect += other.draw_indirect;
        self.bounded_barriers += other.bounded_barriers;
        self.argument_barriers += other.argument_barriers;
        self.output_barriers += other.output_barriers;
        self.compute_bind_attempts += other.compute_bind_attempts;
        self.explicit_root_writes += other.explicit_root_writes;
        self.failed_compute_binds += other.failed_compute_binds;
        self.failed_draw_prepares += other.failed_draw_prepares;
    }
}

#[derive(Default)]
struct Frame {
    totals: Totals,
    /// Order-independent hash of CPU-side pipeline/record/capacity tuples.
    /// A workload hint, NOT a title progress marker or a pixel hash.
    fingerprint: u64,
}

#[derive(Default)]
struct Window {
    all: Totals,
    frames: BTreeMap<u64, Frame>,
    unframed: Totals,
}

static WINDOW: LazyLock<Mutex<Window>> = LazyLock::new(|| Mutex::new(Window::default()));

pub(super) fn on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var("VICTORY_MESH_COMMAND_CENSUS").as_deref() == Ok("1"))
}

/// Local, stack-only counts until a complete call (or its early return).
/// Its Drop does not touch the GPU and does not modify any command list.
pub(crate) struct Call {
    enabled: bool,
    frame: u64,
    fingerprint: u64,
    totals: Totals,
}

impl Call {
    pub(crate) fn new(pipeline: &str, records: u32, capacity: u32) -> Self {
        let enabled = on();
        let mut fingerprint = 0;
        if enabled {
            let mut hash = std::collections::hash_map::DefaultHasher::new();
            pipeline.hash(&mut hash);
            records.hash(&mut hash);
            capacity.hash(&mut hash);
            fingerprint = hash.finish();
        }
        Self {
            enabled,
            frame: if enabled { crate::frame::current() } else { 0 },
            fingerprint,
            totals: Totals {
                calls: u64::from(enabled),
                records: if enabled { u64::from(records) } else { 0 },
                potential_slices: if enabled && capacity > 0 {
                    u64::from(records) * u64::from(65_535u32.div_ceil(capacity))
                } else { 0 },
                ..Totals::default()
            },
        }
    }

    /// The two bounded-record transitions surround each argument-generator
    /// attempt, even if obtaining the argument resource subsequently fails.
    pub(crate) fn arguments_attempted(&mut self) {
        if self.enabled {
            self.totals.argument_attempts += 1;
            self.totals.bounded_barriers += 2;
        }
    }

    /// A successful write emitted one Dispatch and one args UAV->INDIRECT barrier.
    pub(crate) fn arguments_generated(&mut self) {
        if self.enabled {
            self.totals.argument_dispatches += 1;
            self.totals.argument_barriers += 1;
        }
    }

    pub(crate) fn compute_bind(&mut self, success: bool) {
        if self.enabled {
            self.totals.compute_bind_attempts += 1;
            self.totals.failed_compute_binds += u64::from(!success);
        }
    }

    /// Counts only direct writes visible in this mesh path, not `bind` internals.
    pub(crate) fn slice(&mut self, drawn: bool, compute_roots: u64) {
        if self.enabled {
            self.totals.compute_indirect += 1;
            self.totals.draw_indirect += u64::from(drawn);
            self.totals.output_barriers += 2;
            self.totals.explicit_root_writes += compute_roots + u64::from(drawn);
            self.totals.failed_draw_prepares += u64::from(!drawn);
        }
    }

    pub(crate) fn arguments_done(&mut self) {
        if self.enabled {
            self.totals.argument_barriers += 1;
        }
    }
}

impl Drop for Call {
    fn drop(&mut self) {
        if !self.enabled { return; }
        let mut window = WINDOW.lock().unwrap_or_else(|e| e.into_inner());
        window.all.add(&self.totals);
        // Keep memory bounded on stalled titles with unbounded frame tokens.
        if !window.frames.contains_key(&self.frame) && window.frames.len() >= MAX_LOGGED_FRAMES {
            window.unframed.add(&self.totals);
            return;
        }
        let frame = window.frames.entry(self.frame).or_default();
        frame.totals.add(&self.totals);
        frame.fingerprint = frame.fingerprint.wrapping_add(self.fingerprint);
    }
}

/// One line per observed title frame: automatic approximate prologue/workload
/// landmarks, with no keyboard marking or title data capture.
pub(super) fn line(frames: f64) {
    if !on() { return; }
    let window = {
        let mut guard = WINDOW.lock().unwrap_or_else(|e| e.into_inner());
        std::mem::take(&mut *guard)
    };
    let t = window.all;
    tracing::info!(
        calls = t.calls,
        records = t.records,
        worst_case_slices = t.potential_slices,
        argument_attempts = t.argument_attempts,
        argument_dispatches = t.argument_dispatches,
        execute_indirect_compute = t.compute_indirect,
        execute_indirect_draw = t.draw_indirect,
        record_state_barriers = t.bounded_barriers,
        args_state_barriers = t.argument_barriers,
        mesh_output_barriers = t.output_barriers,
        total_scoped_barriers = t.bounded_barriers + t.argument_barriers + t.output_barriers,
        mesh_indirect_per_present = format_args!("{:.1}", (t.compute_indirect + t.draw_indirect) as f64 / frames),
        pipeline_bind_attempts = t.compute_bind_attempts,
        explicit_root_writes = t.explicit_root_writes,
        failed_compute_binds = t.failed_compute_binds,
        failed_draw_prepares = t.failed_draw_prepares,
        frames_seen = window.frames.len(),
        unframed_calls = window.unframed.calls,
        "I6.1 emitted mesh-fallback D3D12 commands (not all host commands; not GPU time; NOT an FPS benchmark)"
    );
    for (frame, sample) in window.frames {
        let t = sample.totals;
        tracing::info!(
            frame,
            mesh_calls = t.calls,
            mesh_records = t.records,
            potential_slices = t.potential_slices,
            indirect_compute = t.compute_indirect,
            indirect_draw = t.draw_indirect,
            signature = format_args!("{:016x}", sample.fingerprint),
            "I6.1 automatic CPU workload fingerprint (not a game scene identifier)"
        );
    }
}

#[cfg(test)]
mod tests {
    use super::{Call, Totals};

    #[test]
    fn i61_scoped_command_census_counts_state_transitions_and_early_exit() {
        let mut call = Call { enabled: true, frame: 0, fingerprint: 0, totals: Totals::default() };
        call.arguments_attempted();
        call.arguments_generated();
        call.compute_bind(true);
        call.slice(true, 2);
        call.arguments_done();
        call.compute_bind(false);
        assert_eq!(call.totals.argument_dispatches, 1);
        assert_eq!(call.totals.compute_indirect, 1);
        assert_eq!(call.totals.draw_indirect, 1);
        assert_eq!(call.totals.bounded_barriers, 2);
        assert_eq!(call.totals.argument_barriers, 2);
        assert_eq!(call.totals.output_barriers, 2);
        assert_eq!(call.totals.explicit_root_writes, 3);
        assert_eq!(call.totals.failed_compute_binds, 1);
        call.enabled = false; // isolate this test from the global reporting window
    }
}
