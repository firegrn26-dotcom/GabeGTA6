//! I6.7: optional early PIX GPU-capture attach support.
//!
//! PIX must have loaded its matching WinPixGpuCapturer.dll before the first
//! D3D12 call. This is an explicit, diagnostic-only environment switch; it is
//! not used by ordinary FPS runs, and the DLL is never packaged with victory.

use std::ffi::{OsStr, OsString};
use std::os::windows::ffi::OsStrExt;
use std::path::PathBuf;
use std::time::Duration;

use anyhow::{bail, Context, Result};
use windows_sys::Win32::System::LibraryLoader::{
    GetProcAddress, LoadLibraryExW, LOAD_LIBRARY_SEARCH_DEFAULT_DIRS, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR,
};

const CAPTURER_ENV: &str = "VICTORY_PIX_GPU_CAPTURER_DLL";
const AUTO_FRAME_ENV: &str = "VICTORY_PIX_AUTO_FRAME_FILE";
const AUTO_DELAY_ENV: &str = "VICTORY_PIX_AUTO_DELAY_SECONDS";

fn requested_auto_frame(file: Option<OsString>, delay: Option<OsString>) -> Result<Option<(PathBuf, u64)>> {
    if file.is_none() && delay.is_none() {
        return Ok(None);
    }
    let file = file.with_context(|| format!("I6.8 PIX auto frame requires {AUTO_FRAME_ENV}"))?;
    let delay = delay.with_context(|| format!("I6.8 PIX auto frame requires {AUTO_DELAY_ENV}"))?;
    let file = PathBuf::from(file);
    if !file.is_absolute() || !file.extension().and_then(OsStr::to_str).is_some_and(|ext| ext.eq_ignore_ascii_case("wpix")) {
        bail!("I6.8 PIX auto capture requires an absolute .wpix output path");
    }
    let seconds = delay
        .to_str()
        .and_then(|raw| raw.parse::<u64>().ok())
        .context("I6.8 PIX auto delay must be an integer number of seconds")?;
    if !(10..=90).contains(&seconds) {
        bail!("I6.8 PIX auto delay must be between 10 and 90 seconds");
    }
    Ok(Some((file, seconds)))
}

fn selected_capturer(raw: Option<OsString>) -> Result<Option<PathBuf>> {
    let Some(raw) = raw else { return Ok(None) };
    let path = PathBuf::from(raw);
    if !path.is_absolute() {
        bail!("I6.7 PIX requires an absolute path in {CAPTURER_ENV}");
    }
    let is_capturer = path
        .file_name()
        .and_then(OsStr::to_str)
        .is_some_and(|name| name.eq_ignore_ascii_case("WinPixGpuCapturer.dll"));
    if !is_capturer {
        bail!("I6.7 PIX requires WinPixGpuCapturer.dll, not an arbitrary library");
    }
    Ok(Some(path))
}

pub(super) fn preload_if_requested() -> Result<()> {
    let auto_frame = requested_auto_frame(
        std::env::var_os(AUTO_FRAME_ENV),
        std::env::var_os(AUTO_DELAY_ENV),
    )?;
    let Some(path) = selected_capturer(std::env::var_os(CAPTURER_ENV))? else {
        if auto_frame.is_some() {
            bail!("I6.8 automatic frame capture requires I6.7 PIX GPU capturer preload");
        }
        return Ok(());
    };
    if !path.is_file() {
        bail!("I6.7 PIX GPU capturer is missing: {}", path.display());
    }
    let absolute = path
        .canonicalize()
        .with_context(|| format!("I6.7 PIX cannot resolve {}", path.display()))?;
    let wide_path: Vec<u16> = absolute
        .as_os_str()
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    // SAFETY: a NUL-terminated, absolute UTF-16 path is supplied. Load the
    // requested system-installed PIX DLL and its same-directory dependencies.
    // Deliberately retain the module for the lifetime of this game process.
    let module = unsafe {
        LoadLibraryExW(
            wide_path.as_ptr(),
            std::ptr::null_mut(),
            LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS,
        )
    };
    if module.is_null() {
        bail!(
            "I6.7 PIX could not load {}: {}",
            absolute.display(),
            std::io::Error::last_os_error()
        );
    }
    eprintln!(
        "I6.7 PIX GPU capturer requested=true loaded=true path={}",
        absolute.display()
    );
    if let Some((output, delay_seconds)) = auto_frame {
        if output.exists() {
            bail!("I6.8 PIX capture would overwrite existing file: {}", output.display());
        }
        if !output.parent().is_some_and(std::path::Path::is_dir) {
            bail!("I6.8 PIX capture directory is missing: {}", output.display());
        }
        // PIX's official WinPixEventRuntime/pix3_win.h implements
        // PIXGpuCaptureNextFrames through this capturer export. Resolve it
        // here, before spawning a timer, so missing PIX API support fails
        // closed instead of silently collecting no capture.
        // SAFETY: module came from the verified on-disk installed PIX DLL.
        let procedure = unsafe { GetProcAddress(module, c"CaptureNextFrame".as_ptr().cast()) };
        let Some(procedure) = procedure else {
            bail!("I6.8 installed PIX capturer does not export CaptureNextFrame");
        };
        // SAFETY: Microsoft WinPixEventRuntime's documented export has the
        // exact signature HRESULT WINAPI CaptureNextFrame(PCWSTR, UINT32).
        let capture_next_frame: unsafe extern "system" fn(*const u16, u32) -> i32 =
            unsafe { std::mem::transmute(procedure) };
        let wide_output: Vec<u16> = output
            .as_os_str()
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        eprintln!(
            "I6.8 PIX auto frame requested=true delay_seconds={delay_seconds} file={}",
            output.display()
        );
        let _capture_timer = std::thread::Builder::new()
            .name("i68-pix-frame-timer".to_owned())
            .spawn(move || {
                std::thread::sleep(Duration::from_secs(delay_seconds));
                // SAFETY: output stays alive for the call, is UTF-16 + NUL,
                // and PIX's loaded DLL stays resident in this process.
                let hr = unsafe { capture_next_frame(wide_output.as_ptr(), 1) };
                if hr < 0 {
                    eprintln!("I6.8 PIX auto frame queued=false hresult=0x{:08X}", hr as u32);
                } else {
                    eprintln!("I6.8 PIX auto frame queued=true hresult=0x{:08X}", hr as u32);
                }
            })
            .context("I6.8 PIX auto frame timer could not be created")?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn i67_pix_preload_is_opt_in_and_rejects_unsafe_library_names() {
        assert!(selected_capturer(None).unwrap().is_none());
        assert!(selected_capturer(Some(OsString::from("WinPixGpuCapturer.dll"))).is_err());
        assert!(selected_capturer(Some(OsString::from(r"C:\Temp\malicious.dll"))).is_err());
        let valid = PathBuf::from(r"C:\Program Files\Microsoft PIX\2611.19\x64\WinPixGpuCapturer.dll");
        assert_eq!(selected_capturer(Some(valid.clone().into_os_string())).unwrap(), Some(valid));
        // Do not actually load a PIX runtime in CI; source-path validation only.
    }

    #[test]
    fn i68_pix_auto_frame_validates_paths_and_delay() {
        assert!(requested_auto_frame(None, None).unwrap().is_none());
        let path = OsString::from(r"C:\captures\private\frame.wpix");
        assert!(requested_auto_frame(Some(path.clone()), None).is_err());
        assert!(requested_auto_frame(None, Some(OsString::from("60"))).is_err());
        assert!(requested_auto_frame(Some(OsString::from("frame.wpix")), Some(OsString::from("60"))).is_err());
        assert!(requested_auto_frame(Some(path.clone()), Some(OsString::from("0"))).is_err());
        assert!(requested_auto_frame(Some(path.clone()), Some(OsString::from("91"))).is_err());
        assert_eq!(
            requested_auto_frame(Some(path.clone()), Some(OsString::from("60"))).unwrap(),
            Some((PathBuf::from(path), 60))
        );
    }
}
