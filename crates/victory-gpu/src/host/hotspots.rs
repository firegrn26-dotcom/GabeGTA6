//! I5.2/I5.3: bounded GPU-command timing without serializing submissions.
//!
//! Only one out of every 16 host lists records timestamps. The timestamps
//! and their command descriptions are read on `HostList::reset`, after the
//! list's last GPU submission has completed. Normal lists are unchanged.
//! `VICTORY_CARD_HOTSPOTS=1` is diagnostic only: even sampled timestamp
//! commands and building the command descriptions have a measurable cost.
//! I5.3 additionally accumulates intervals by pipeline, since a thousand
//! short calls can dominate a frame without one appearing in the top six.
//! I5.5 also reports the three I5.4 mesh phases independently of that
//! top-eight ranking; otherwise even a completed phase sample can be hidden.

use std::collections::BTreeMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};

/// Maximum timestamp slots per sampled list, including its closing stamp.
pub(super) const STAMPS: u32 = 1024;
const DEFAULT_EVERY: u64 = 16;
const TOP: usize = 6;
const TOP_TOTAL: usize = 8;
const TOP_PHASE_PIPELINES: usize = 3;
/// Bounded across all lists completed in the same reporting window.
const MAX_PIPELINES: usize = 1024;
/// I5.4: at most two extra GPU timestamps per profiled mesh slice. The rest
/// retain the original unsplit I5.3 command interval.
const MAX_MESH_PHASE_SLICES: u32 = 64;

pub(super) fn on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("VICTORY_CARD_HOTSPOTS").is_some_and(|v| v == "1"))
}

/// I5.4 is a separate opt-in atop I5.3. Without it, the recorded command
/// sequence, timestamps and aggregate groups are exactly the I5.3 path.
pub(super) fn mesh_phases_on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| on() && std::env::var_os("VICTORY_MESH_PHASES").is_some_and(|v| v == "1"))
}

/// I6.1: opt-in 1/4 deep sampling. The reference 1/16 sampling remains the
/// default; this setting never changes unsampled command list execution.
pub(super) fn every() -> u64 {
    static EVERY: OnceLock<u64> = OnceLock::new();
    *EVERY.get_or_init(|| match std::env::var("VICTORY_CARD_HOTSPOTS_EVERY").as_deref() {
        Ok("4") => 4,
        _ => DEFAULT_EVERY,
    })
}

/// I6.2: only the requested runtime compute hash is bracketed by two GPU
/// timestamps. An invalid value disables the probe; it never enables all
/// shaders. The ordinary I5.3 sample rate remains unchanged.
pub(super) fn target_dispatch_matches(hash: &str) -> bool {
    static TARGET: OnceLock<Option<String>> = OnceLock::new();
    TARGET
        .get_or_init(|| {
            std::env::var("VICTORY_TARGET_DISPATCH_HASH")
                .ok()
                .filter(|s| s.len() == 16 && s.bytes().all(|b| b.is_ascii_hexdigit()))
        })
        .as_deref()
        .is_some_and(|target| target.eq_ignore_ascii_case(hash))
}

pub(super) fn target_dispatch_on() -> bool {
    std::env::var_os("VICTORY_TARGET_DISPATCH_HASH").is_some()
}

/// I6.4: two adjacent timestamp-only intervals around each sampled target
/// Dispatch. No extra draw or Dispatch is submitted, and the title's
/// command stream is unchanged apart from diagnostic timestamp queries.
pub(super) fn empty_controls_on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| {
        on() && target_dispatch_on() && std::env::var_os("VICTORY_GPU_EMPTY_CONTROLS").is_some_and(|v| v == "1")
    })
}

/// I6.5: opt-in one-group resource-free compute Dispatch immediately after
/// each sampled target. Unlike the I6.4 empty timestamps, this exercises a
/// real compute pipeline, but never reads or writes title resources.
pub(super) fn null_compute_on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| {
        on() && target_dispatch_on() && std::env::var_os("VICTORY_GPU_NULL_COMPUTE").is_some_and(|v| v == "1")
    })
}

/// Leave room for all markers of one target call, plus the final timestamp.
/// Never partially bracket a Dispatch near the per-list query-heap limit.
pub(super) fn target_note_room(notes: usize, empty_controls: bool, null_compute: bool) -> bool {
    let markers = 2 + usize::from(empty_controls) * 2 + usize::from(null_compute) * 3;
    notes < STAMPS as usize - markers
}

/// Reserve the *entire* indirect mesh call before splitting it. Do not
/// partially instrument a multi-slice call and charge its unmarked tail to
/// a draw or setup stage. Rejected calls keep their original whole interval.
pub(super) fn reserve_mesh_slices(used: &std::sync::atomic::AtomicU32, slices: u32) -> bool {
    slices > 0
        && used
            .fetch_update(Ordering::Relaxed, Ordering::Relaxed, |n| {
                n.checked_add(slices).filter(|&total| total <= MAX_MESH_PHASE_SLICES)
            })
            .is_ok()
}

/// A stable list identifier, sampled on creation (including reused lists).
pub(super) fn sample() -> Option<u64> {
    static NEXT: AtomicU64 = AtomicU64::new(0);
    if !on() {
        return None;
    }
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    id.is_multiple_of(every()).then_some(id)
}

#[derive(Default)]
struct Window {
    lists: u64,
    intervals: u64,
    ticks_ms: f64,
    top: Vec<Slow>,
    by_pipeline: BTreeMap<String, Total>,
    unranked_intervals: u64,
    unranked_ms: f64,
    mesh_phases: [Total; 3],
    target_dispatch: Total,
    after_target: Total,
    empty_before: Total,
    empty_after: Total,
    null_setup: Total,
    null_compute: Total,
    null_restore: Total,
}

#[derive(Clone)]
struct Slow {
    ms: f64,
    list: u64,
    command: String,
}

#[derive(Default)]
struct Total {
    calls: u64,
    ms: f64,
    max_ms: f64,
    over_2ms: u64,
}

static WINDOW: Mutex<Window> = Mutex::new(Window {
    lists: 0,
    intervals: 0,
    ticks_ms: 0.0,
    top: Vec::new(),
    by_pipeline: BTreeMap::new(),
    unranked_intervals: 0,
    unranked_ms: 0.0,
    mesh_phases: [const { Total { calls: 0, ms: 0.0, max_ms: 0.0, over_2ms: 0 } }; 3],
    target_dispatch: Total { calls: 0, ms: 0.0, max_ms: 0.0, over_2ms: 0 },
    after_target: Total { calls: 0, ms: 0.0, max_ms: 0.0, over_2ms: 0 },
    empty_before: Total { calls: 0, ms: 0.0, max_ms: 0.0, over_2ms: 0 },
    empty_after: Total { calls: 0, ms: 0.0, max_ms: 0.0, over_2ms: 0 },
    null_setup: Total { calls: 0, ms: 0.0, max_ms: 0.0, over_2ms: 0 },
    null_compute: Total { calls: 0, ms: 0.0, max_ms: 0.0, over_2ms: 0 },
    null_restore: Total { calls: 0, ms: 0.0, max_ms: 0.0, over_2ms: 0 },
});

const MESH_PHASE_NAMES: [&str; 3] = ["arguments", "compute", "draw"];
const MESH_PHASE_PREFIXES: [&str; 3] = [
    "phase mesh arguments [",
    "phase mesh compute [",
    "phase mesh draw [",
];

fn mesh_phase(note: &str) -> Option<usize> {
    if note.starts_with("phase mesh args ") || note.starts_with("phase batched mesh args ") {
        Some(0)
    } else if note.starts_with("phase mesh compute ") {
        Some(1)
    } else if note.starts_with("phase mesh draw ") {
        Some(2)
    } else {
        None
    }
}

fn compact(note: &str) -> String {
    // `op_text` can also contain a large set of root-descriptor values. The
    // prefix holds the command and pipeline/shader hashes; omit the target
    // resource addresses as well as root values from shareable logs.
    note.split(" | ").next().unwrap_or(note).split(" targets ").next().unwrap_or(note).chars().take(220).collect()
}

/// Group by operation class and shader pipeline, not dispatch dimensions,
/// resource addresses or root descriptors. Two dispatch sizes of the same
/// shader contribute to one aggregate and remain separate from a mesh pass.
fn pipeline_key(note: &str) -> String {
    let short = compact(note);
    let kind = if note.starts_with("phase mesh args ") || note.starts_with("phase batched mesh args ") {
        "phase mesh arguments"
    } else if note.starts_with("phase mesh compute ") {
        "phase mesh compute"
    } else if note.starts_with("phase mesh draw ") {
        "phase mesh draw"
    } else if note.starts_with("indirect mesh ") {
        "indirect mesh as compute"
    } else if note.starts_with("indirect batched mesh ") {
        "indirect batched mesh as compute"
    } else if note.starts_with("I62 target compute dispatch ") {
        "I62 target compute dispatch"
    } else if note.starts_with("I62 after target compute dispatch ") {
        "I62 after target compute dispatch"
    } else if note.starts_with("I64 empty before target dispatch ") {
        "I64 empty before target dispatch"
    } else if note.starts_with("I64 empty after target dispatch ") {
        "I64 empty after target dispatch"
    } else if note.starts_with("I65 null compute setup ") {
        "I65 null compute setup"
    } else if note.starts_with("I65 null compute dispatch ") {
        "I65 null compute dispatch"
    } else if note.starts_with("I65 null compute restore ") {
        "I65 null compute restore"
    } else if note.starts_with("mesh ") {
        "mesh as compute"
    } else if note.starts_with("dispatch ") {
        "dispatch"
    } else if note.starts_with("indirect kind ") {
        "indirect"
    } else if note.starts_with("indexed ") {
        "indexed"
    } else if note.starts_with("draw ") {
        "draw"
    } else if note.starts_with("alias copy ") {
        return "alias copy".into();
    } else if note.starts_with("copy resource ") {
        return "copy resource".into();
    } else {
        return short.chars().take(90).collect();
    };
    if let Some(start) = short.find('[')
        && let Some(end) = short[start..].find(']')
    {
        return format!("{kind} {}", &short[start..=start + end]);
    }
    kind.into()
}

fn keep_top(top: &mut Vec<Slow>, slow: Slow) {
    if top.len() < TOP {
        top.push(slow);
    } else if let Some(last) = top.last_mut()
        && slow.ms > last.ms
    {
        *last = slow;
    } else {
        return;
    }
    top.sort_by(|a, b| b.ms.total_cmp(&a.ms));
}

impl Window {
    fn add(&mut self, list: u64, ms: f64, description: &str) {
        if !ms.is_finite() || ms < 0.0 {
            return;
        }
        self.intervals += 1;
        self.ticks_ms += ms;
        if let Some(phase) = mesh_phase(description) {
            let total = &mut self.mesh_phases[phase];
            total.calls += 1;
            total.ms += ms;
            total.max_ms = total.max_ms.max(ms);
            total.over_2ms += u64::from(ms >= 2.0);
        }
        let target = if description.starts_with("I62 target compute dispatch ") {
            Some(&mut self.target_dispatch)
        } else if description.starts_with("I62 after target compute dispatch ") {
            Some(&mut self.after_target)
        } else if description.starts_with("I64 empty before target dispatch ") {
            Some(&mut self.empty_before)
        } else if description.starts_with("I64 empty after target dispatch ") {
            Some(&mut self.empty_after)
        } else if description.starts_with("I65 null compute setup ") {
            Some(&mut self.null_setup)
        } else if description.starts_with("I65 null compute dispatch ") {
            Some(&mut self.null_compute)
        } else if description.starts_with("I65 null compute restore ") {
            Some(&mut self.null_restore)
        } else {
            None
        };
        if let Some(total) = target {
            total.calls += 1;
            total.ms += ms;
            total.max_ms = total.max_ms.max(ms);
            total.over_2ms += u64::from(ms >= 2.0);
        }
        let key = pipeline_key(description);
        if let Some(total) = self.by_pipeline.get_mut(&key) {
            total.calls += 1;
            total.ms += ms;
            total.max_ms = total.max_ms.max(ms);
            total.over_2ms += u64::from(ms >= 2.0);
        } else if self.by_pipeline.len() < MAX_PIPELINES {
            self.by_pipeline.insert(key, Total { calls: 1, ms, max_ms: ms, over_2ms: u64::from(ms >= 2.0) });
        } else {
            // Keep the overall denominator even if cardinality exceeds the
            // bound; never silently give unattributed time to one pipeline.
            self.unranked_intervals += 1;
            self.unranked_ms += ms;
        }
        keep_top(&mut self.top, Slow { ms, list, command: compact(description) });
    }
}

/// The command intervals of one sampled list, with a completed GPU fence.
pub(super) fn recorded(id: u64, commands: Vec<(f64, String)>) {
    let mut window = WINDOW.lock().unwrap_or_else(|e| e.into_inner());
    window.lists += 1;
    for (ms, description) in commands {
        window.add(id, ms, &description);
    }
}

/// Emits at most six high-duration command intervals per existing frame line.
/// These are sampled host-list intervals, not all GPU work or rendered FPS.
pub(super) fn line() {
    if !on() {
        return;
    }
    let window = {
        let mut current = WINDOW.lock().unwrap_or_else(|e| e.into_inner());
        std::mem::take(&mut *current)
    };
    tracing::info!(
        lists = window.lists,
        command_intervals = window.intervals,
        sampled_gpu_ms = format_args!("{:.1}", window.ticks_ms),
        every = every(),
        "I5.2/I6.1 sampled GPU command intervals (1/every host lists, reset after completion; not full-frame GPU time)"
    );
    for slow in window.top {
        tracing::info!(
            list = slow.list,
            gpu_ms = format_args!("{:.2}", slow.ms),
            command = %slow.command,
            "I5.2 hot GPU command interval"
        );
    }
    // I5.3: cumulative cost of repeated short commands matters more than
    // one slowest interval. This is a share of *sampled intervals*, never a
    // percentage of a whole GPU frame or title FPS.
    tracing::info!(
        grouped_pipelines = window.by_pipeline.len(),
        unranked_intervals = window.unranked_intervals,
        unranked_gpu_ms = format_args!("{:.1}", window.unranked_ms),
        "I5.3 sampled GPU pipeline totals (top eight by summed GPU time; not all GPU work)"
    );
    let mut totals: Vec<_> = window.by_pipeline.into_iter().collect();
    totals.sort_by(|a, b| b.1.ms.total_cmp(&a.1.ms).then_with(|| a.0.cmp(&b.0)));
    for (rank, (pipeline, total)) in totals.iter().take(TOP_TOTAL).enumerate() {
        tracing::info!(
            rank = rank + 1,
            calls = total.calls,
            gpu_ms_sum = format_args!("{:.2}", total.ms),
            gpu_ms_max = format_args!("{:.2}", total.max_ms),
            sampled_share_pct = format_args!("{:.1}", 100.0 * total.ms / window.ticks_ms.max(f64::MIN_POSITIVE)),
            pipeline = %pipeline,
            "I5.3 aggregate GPU pipeline"
        );
    }
    if target_dispatch_on() {
        tracing::info!(
            exact_dispatch_calls = window.target_dispatch.calls,
            exact_dispatch_gpu_ms = format_args!("{:.3}", window.target_dispatch.ms),
            exact_dispatch_max_gpu_ms = format_args!("{:.3}", window.target_dispatch.max_ms),
            exact_dispatch_over_2ms = window.target_dispatch.over_2ms,
            after_dispatch_calls = window.after_target.calls,
            after_dispatch_gpu_ms = format_args!("{:.3}", window.after_target.ms),
            after_dispatch_max_gpu_ms = format_args!("{:.3}", window.after_target.max_ms),
            "I6.2 target compute GPU intervals (exact Dispatch bracket vs following unmarked commands; sampled lists only)"
        );
    }
    if empty_controls_on() {
        tracing::info!(
            before_calls = window.empty_before.calls,
            before_gpu_ms = format_args!("{:.3}", window.empty_before.ms),
            before_max_gpu_ms = format_args!("{:.3}", window.empty_before.max_ms),
            before_over_2ms = window.empty_before.over_2ms,
            after_calls = window.empty_after.calls,
            after_gpu_ms = format_args!("{:.3}", window.empty_after.ms),
            after_max_gpu_ms = format_args!("{:.3}", window.empty_after.max_ms),
            after_over_2ms = window.empty_after.over_2ms,
            "I6.4 empty GPU timestamp intervals around target Dispatch (zero commands between each adjacent timestamp pair)"
        );
    }
    if null_compute_on() {
        tracing::info!(
            null_calls = window.null_compute.calls,
            null_gpu_ms = format_args!("{:.3}", window.null_compute.ms),
            null_max_gpu_ms = format_args!("{:.3}", window.null_compute.max_ms),
            null_over_2ms = window.null_compute.over_2ms,
            setup_calls = window.null_setup.calls,
            setup_gpu_ms = format_args!("{:.3}", window.null_setup.ms),
            restore_calls = window.null_restore.calls,
            restore_gpu_ms = format_args!("{:.3}", window.null_restore.ms),
            "I6.5 resource-free compute Dispatch control (PSO switch and restore measured separately)"
        );
    }
    if mesh_phases_on() {
        let [args, compute, draw] = &window.mesh_phases;
        tracing::info!(
            arguments_calls = args.calls,
            arguments_gpu_ms = format_args!("{:.3}", args.ms),
            compute_calls = compute.calls,
            compute_gpu_ms = format_args!("{:.3}", compute.ms),
            draw_calls = draw.calls,
            draw_gpu_ms = format_args!("{:.3}", draw.ms),
            "I5.5 all sampled indirect mesh phases (independent of top eight; GPU time includes barriers)"
        );
        for (phase, prefix) in MESH_PHASE_PREFIXES.iter().enumerate() {
            for (rank, (pipeline, total)) in totals
                .iter()
                .filter(|(pipeline, _)| pipeline.starts_with(prefix))
                .take(TOP_PHASE_PIPELINES)
                .enumerate()
            {
                tracing::info!(
                    stage = MESH_PHASE_NAMES[phase],
                    rank = rank + 1,
                    calls = total.calls,
                    gpu_ms_sum = format_args!("{:.3}", total.ms),
                    gpu_ms_max = format_args!("{:.3}", total.max_ms),
                    pipeline = %pipeline,
                    "I5.5 top sampled mesh phase pipeline (top three per stage)"
                );
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{Slow, Window, compact, keep_top, pipeline_key, reserve_mesh_slices, target_note_room, MAX_PIPELINES, STAMPS, TOP, TOP_TOTAL};
    use std::sync::atomic::{AtomicU32, Ordering};

    #[test]
    fn top_intervals_are_bounded_and_sorted() {
        let mut top = Vec::new();
        for i in 0..20 {
            keep_top(&mut top, Slow { ms: i as f64, list: i, command: format!("shader{i}") });
        }
        assert_eq!(top.len(), TOP);
        assert_eq!(top[0].ms, 19.0);
        assert_eq!(top[TOP - 1].ms, 14.0);
        keep_top(&mut top, Slow { ms: 1.0, list: 100, command: "cold".into() });
        assert_eq!(top[TOP - 1].ms, 14.0);
    }

    #[test]
    fn descriptions_omit_root_values_and_are_bounded() {
        let s = format!("dispatch shader-123 {} | root title bytes", "x".repeat(300));
        let reduced = compact(&s);
        assert_eq!(reduced.chars().count(), 220);
        assert!(!reduced.contains("title bytes"));
        assert_eq!(compact("draw 2x1 [shader-a, shader-b] targets [0x123] depth 0x456 | root title bytes"), "draw 2x1 [shader-a, shader-b]");
    }

    #[test]
    fn pipeline_totals_merge_dispatch_sizes_without_exposing_title_resources() {
        let mut w = Window::default();
        w.add(1, 2.5, "dispatch 1x1x1 [compute abcdef0012345678] | root=title data");
        w.add(16, 1.25, "dispatch 80x45x1 [compute abcdef0012345678] | root=other data");
        w.add(32, 0.5, "mesh 1 as compute [mesh abcdef0012345678, pixel 1234]");
        let sum = &w.by_pipeline["dispatch [compute abcdef0012345678]"];
        assert_eq!((sum.calls, sum.ms, sum.max_ms), (2, 3.75, 2.5));
        assert_eq!(w.by_pipeline.len(), 2);
        assert_eq!(w.intervals, 3);
        assert_eq!(w.ticks_ms, 4.25);
        assert!(!w.by_pipeline.keys().any(|key| key.contains("title data")));
        assert_eq!(pipeline_key("alias copy of 0x123 into 0x456"), "alias copy");
    }

    #[test]
    fn mesh_phase_buckets_separate_arguments_compute_and_draw_for_one_shader() {
        let mut w = Window::default();
        let shader = "[mesh 792314eae4f7da77, pixel 7bdefdfde461f6e3]";
        for (stage, ms) in [("args", 0.5), ("compute", 2.0), ("draw", 3.0)] {
            w.add(0, ms, &format!("phase mesh {stage} 1 as compute {shader} | root address=0x123"));
        }
        assert_eq!(w.by_pipeline.len(), 3);
        assert_eq!(w.by_pipeline[&format!("phase mesh arguments {shader}")].ms, 0.5);
        assert_eq!(w.by_pipeline[&format!("phase mesh compute {shader}")].ms, 2.0);
        assert_eq!(w.by_pipeline[&format!("phase mesh draw {shader}")].ms, 3.0);
        assert_eq!(w.ticks_ms, 5.5);
        assert_eq!(w.mesh_phases[0].ms, 0.5);
        assert_eq!(w.mesh_phases[1].ms, 2.0);
        assert_eq!(w.mesh_phases[2].ms, 3.0);
        assert!(!w.by_pipeline.keys().any(|key| key.contains("root address")));
    }

    #[test]
    fn batched_mesh_arguments_are_not_lost_and_share_the_arguments_bucket() {
        let mut w = Window::default();
        let shader = "[mesh 792314eae4f7da77, pixel 7bdefdfde461f6e3]";
        w.add(0, 0.75, &format!("phase batched mesh args 8 as compute {shader}"));
        w.add(0, 0.25, &format!("phase mesh args 8 as compute {shader}"));
        assert_eq!(w.mesh_phases[0].calls, 2);
        assert_eq!(w.mesh_phases[0].ms, 1.0);
        assert_eq!(w.by_pipeline[&format!("phase mesh arguments {shader}")].calls, 2);
        assert_eq!(w.by_pipeline[&format!("phase mesh arguments {shader}")].ms, 1.0);
    }

    #[test]
    fn target_dispatch_is_distinct_from_the_following_gpu_gap() {
        let mut w = Window::default();
        let shader = "[compute a33242afca01d943]";
        w.add(1, 0.125, &format!("I62 target compute dispatch 1x1x1 {shader}"));
        w.add(1, 2.675, &format!("I62 after target compute dispatch {shader}"));
        assert_eq!(w.target_dispatch.calls, 1);
        assert_eq!(w.target_dispatch.ms, 0.125);
        assert_eq!(w.after_target.calls, 1);
        assert_eq!(w.after_target.ms, 2.675);
        assert_eq!(w.ticks_ms, 2.8);
        assert_eq!(w.by_pipeline.len(), 2);
    }

    #[test]
    fn empty_timestamp_controls_do_not_hide_target_or_following_gpu_work() {
        let mut w = Window::default();
        let shader = "[compute a33242afca01d943]";
        w.add(16, 0.002, &format!("I64 empty before target dispatch {shader}"));
        w.add(16, 2.800, &format!("I62 target compute dispatch 1x1x1 {shader}"));
        w.add(16, 0.003, &format!("I64 empty after target dispatch {shader}"));
        w.add(16, 0.125, &format!("I62 after target compute dispatch {shader}"));
        assert_eq!((w.empty_before.calls, w.empty_before.ms), (1, 0.002));
        assert_eq!((w.empty_after.calls, w.empty_after.ms), (1, 0.003));
        assert_eq!((w.target_dispatch.calls, w.target_dispatch.ms), (1, 2.800));
        assert_eq!(w.target_dispatch.over_2ms, 1);
        assert_eq!(w.empty_before.over_2ms + w.empty_after.over_2ms, 0);
        assert_eq!((w.after_target.calls, w.after_target.ms), (1, 0.125));
        assert_eq!(w.intervals, 4);
        assert!((w.ticks_ms - 2.930).abs() < 1e-9);
    }

    #[test]
    fn control_timestamp_budget_reserves_all_four_markers_and_the_closing_stamp() {
        assert!(target_note_room(STAMPS as usize - 5, true, false));
        assert!(!target_note_room(STAMPS as usize - 4, true, false));
        assert!(target_note_room(STAMPS as usize - 3, false, false));
        assert!(!target_note_room(STAMPS as usize - 2, false, false));
        assert!(target_note_room(STAMPS as usize - 8, true, true));
        assert!(!target_note_room(STAMPS as usize - 7, true, true));
        assert!(target_note_room(STAMPS as usize - 6, false, true));
        assert!(!target_note_room(STAMPS as usize - 5, false, true));
    }

    #[test]
    fn real_null_compute_is_separate_from_pso_setup_and_title_dispatch() {
        let mut w = Window::default();
        let hash = "[compute a33242afca01d943]";
        w.add(16, 0.0, &format!("I64 empty before target dispatch {hash}"));
        w.add(16, 2.80, &format!("I62 target compute dispatch 1x1x1 {hash}"));
        w.add(16, 0.05, &format!("I65 null compute setup {hash}"));
        w.add(16, 0.008, &format!("I65 null compute dispatch {hash}"));
        w.add(16, 0.06, &format!("I65 null compute restore {hash}"));
        w.add(16, 0.0, &format!("I64 empty after target dispatch {hash}"));
        w.add(16, 0.0, &format!("I62 after target compute dispatch {hash}"));
        assert_eq!((w.target_dispatch.calls, w.target_dispatch.over_2ms), (1, 1));
        assert_eq!((w.null_compute.calls, w.null_compute.ms), (1, 0.008));
        assert_eq!((w.null_setup.calls, w.null_setup.ms), (1, 0.05));
        assert_eq!((w.null_restore.calls, w.null_restore.ms), (1, 0.06));
        assert_eq!((w.empty_before.calls, w.empty_after.calls), (1, 1));
    }

    #[test]
    fn phase_totals_survive_many_more_expensive_non_mesh_pipelines() {
        let mut w = Window::default();
        for i in 0..20 {
            w.add(i, 100.0, &format!("dispatch 1x1x1 [compute {i:016x}]"));
        }
        w.add(99, 0.25, "phase mesh args 1 [mesh aaaa, pixel bbbb]");
        w.add(99, 0.5, "phase mesh compute 1 [mesh aaaa, pixel bbbb]");
        w.add(99, 0.75, "phase mesh draw 1 [mesh aaaa, pixel bbbb]");
        assert_eq!(w.mesh_phases.iter().map(|x| x.calls).collect::<Vec<_>>(), [1, 1, 1]);
        assert_eq!(w.mesh_phases.iter().map(|x| x.ms).collect::<Vec<_>>(), [0.25, 0.5, 0.75]);
        assert!(w.by_pipeline.values().filter(|v| v.ms > 1.0).count() > TOP_TOTAL);
    }

    #[test]
    fn mesh_phase_budget_never_partially_reserves_large_calls() {
        let used = AtomicU32::new(0);
        assert!(!reserve_mesh_slices(&used, 0));
        assert!(!reserve_mesh_slices(&used, 65));
        assert_eq!(used.load(Ordering::Relaxed), 0);
        assert!(reserve_mesh_slices(&used, 63));
        assert!(!reserve_mesh_slices(&used, 2));
        assert!(reserve_mesh_slices(&used, 1));
        assert_eq!(used.load(Ordering::Relaxed), 64);
    }

    #[test]
    fn more_than_the_cardinality_limit_is_attributed_to_an_unranked_bucket() {
        let mut w = Window::default();
        for i in 0..=MAX_PIPELINES {
            w.add(0, 1.0, &format!("dispatch 1x1x1 [compute {i:016x}]"));
        }
        assert_eq!(w.by_pipeline.len(), MAX_PIPELINES);
        assert_eq!(w.unranked_intervals, 1);
        assert_eq!(w.unranked_ms, 1.0);
        assert_eq!(w.intervals, (MAX_PIPELINES + 1) as u64);
    }
}
