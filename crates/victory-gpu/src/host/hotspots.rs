//! I5.2/I5.3: bounded GPU-command timing without serializing submissions.
//!
//! Only one out of every 16 host lists records timestamps. The timestamps
//! and their command descriptions are read on `HostList::reset`, after the
//! list's last GPU submission has completed. Normal lists are unchanged.
//! `VICTORY_CARD_HOTSPOTS=1` is diagnostic only: even sampled timestamp
//! commands and building the command descriptions have a measurable cost.
//! I5.3 additionally accumulates intervals by pipeline, since a thousand
//! short calls can dominate a frame without one appearing in the top six.

use std::collections::BTreeMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};

/// Maximum timestamp slots per sampled list, including its closing stamp.
pub(super) const STAMPS: u32 = 1024;
const EVERY: u64 = 16;
const TOP: usize = 6;
const TOP_TOTAL: usize = 8;
/// Bounded across all lists completed in the same reporting window.
const MAX_PIPELINES: usize = 1024;

pub(super) fn on() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("VICTORY_CARD_HOTSPOTS").is_some_and(|v| v == "1"))
}

/// A stable list identifier, sampled on creation (including reused lists).
pub(super) fn sample() -> Option<u64> {
    static NEXT: AtomicU64 = AtomicU64::new(0);
    if !on() {
        return None;
    }
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    id.is_multiple_of(EVERY).then_some(id)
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
}

static WINDOW: Mutex<Window> = Mutex::new(Window {
    lists: 0,
    intervals: 0,
    ticks_ms: 0.0,
    top: Vec::new(),
    by_pipeline: BTreeMap::new(),
    unranked_intervals: 0,
    unranked_ms: 0.0,
});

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
    let kind = if note.starts_with("indirect mesh ") {
        "indirect mesh as compute"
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
        let key = pipeline_key(description);
        if let Some(total) = self.by_pipeline.get_mut(&key) {
            total.calls += 1;
            total.ms += ms;
            total.max_ms = total.max_ms.max(ms);
        } else if self.by_pipeline.len() < MAX_PIPELINES {
            self.by_pipeline.insert(key, Total { calls: 1, ms, max_ms: ms });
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
        "I5.2 sampled GPU command intervals (1/16 host lists, reset after completion; not full-frame GPU time)"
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
    for (rank, (pipeline, total)) in totals.into_iter().take(TOP_TOTAL).enumerate() {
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
}

#[cfg(test)]
mod tests {
    use super::{Slow, Window, compact, keep_top, pipeline_key, MAX_PIPELINES, TOP};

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
