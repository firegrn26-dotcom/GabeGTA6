//! I5.2: bounded GPU-command timing without serializing host submissions.
//!
//! Only one out of every 16 host lists records timestamps. The timestamps
//! and their command descriptions are read on `HostList::reset`, after the
//! list's last GPU submission has completed. Normal lists are unchanged.
//! `VICTORY_CARD_HOTSPOTS=1` is diagnostic only: even sampled timestamp
//! commands and building the command descriptions have a measurable cost.

use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};

/// Maximum timestamp slots per sampled list, including its closing stamp.
pub(super) const STAMPS: u32 = 1024;
const EVERY: u64 = 16;
const TOP: usize = 6;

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
}

#[derive(Clone)]
struct Slow {
    ms: f64,
    list: u64,
    command: String,
}

static WINDOW: Mutex<Window> = Mutex::new(Window { lists: 0, intervals: 0, ticks_ms: 0.0, top: Vec::new() });

fn compact(note: &str) -> String {
    // `op_text` can also contain a large set of root-descriptor values. The
    // prefix holds the command and pipeline/shader hashes; omit the target
    // resource addresses as well as root values from shareable logs.
    note.split(" | ").next().unwrap_or(note).split(" targets ").next().unwrap_or(note).chars().take(220).collect()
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

/// The command intervals of one sampled list, with a completed GPU fence.
pub(super) fn recorded(id: u64, commands: Vec<(f64, String)>) {
    let mut window = WINDOW.lock().unwrap_or_else(|e| e.into_inner());
    window.lists += 1;
    for (ms, description) in commands {
        if !ms.is_finite() || ms < 0.0 {
            continue;
        }
        window.intervals += 1;
        window.ticks_ms += ms;
        keep_top(&mut window.top, Slow { ms, list: id, command: compact(&description) });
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
}

#[cfg(test)]
mod tests {
    use super::{Slow, compact, keep_top, TOP};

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
}
