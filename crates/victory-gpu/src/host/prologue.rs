//! I5.9 optional human scene markers. The game provides no reliable public
//! chapter/cutscene identifier, and GPU workload transitions cannot be
//! interpreted as story progress. F9/F10 are observation labels only.
//! Nothing is injected into the game or saved except a timestamped log line.

use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::Instant;

use windows_sys::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, VK_F9, VK_F10};
use windows_sys::Win32::UI::WindowsAndMessaging::{GetForegroundWindow, GetWindowThreadProcessId};

static F9_DOWN: AtomicBool = AtomicBool::new(false);
static F10_DOWN: AtomicBool = AtomicBool::new(false);
static MARK: AtomicU64 = AtomicU64::new(0);

fn enabled() -> bool {
    static ON: OnceLock<bool> = OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("VICTORY_PROLOGUE_MARKERS").is_some_and(|v| v == "1"))
}

/// Called at each successful Present, independent of overlay visibility.
pub(super) fn poll() {
    if !enabled() {
        return;
    }
    static START: OnceLock<Instant> = OnceLock::new();
    let start = START.get_or_init(Instant::now);
    let mut process = 0;
    // SAFETY: queries never change focus or consume the key.
    unsafe { GetWindowThreadProcessId(GetForegroundWindow(), &mut process) };
    let focused = process == std::process::id();
    for (key, previous, label) in [
        (VK_F9, &F9_DOWN, "cutscene/title-card/audio cue"),
        (VK_F10, &F10_DOWN, "interactive/gameplay scene"),
    ] {
        // SAFETY: a read-only keyboard state query, no key injection.
        let down = unsafe { GetAsyncKeyState(i32::from(key)) } < 0;
        let was_down = previous.swap(down, Ordering::Relaxed);
        if down && !was_down && focused {
            let sequence = MARK.fetch_add(1, Ordering::Relaxed) + 1;
            tracing::info!(
                marker = sequence,
                observed = label,
                title_frame = crate::frame::current(),
                elapsed_since_first_present_ms = start.elapsed().as_millis() as u64,
                "I5.9 MANUAL PROLOGUE MARK (user observation; F9=cutscene/words/audio, F10=gameplay)"
            );
        }
    }
}
