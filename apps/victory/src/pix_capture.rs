//! I6.7: optional early PIX GPU-capture attach support.
//!
//! PIX must have loaded its matching WinPixGpuCapturer.dll before the first
//! D3D12 call. This is an explicit, diagnostic-only environment switch; it is
//! not used by ordinary FPS runs, and the DLL is never packaged with victory.

use std::ffi::{OsStr, OsString};
use std::os::windows::ffi::OsStrExt;
use std::path::PathBuf;

use anyhow::{bail, Context, Result};
use windows_sys::Win32::System::LibraryLoader::{
    LoadLibraryExW, LOAD_LIBRARY_SEARCH_DEFAULT_DIRS, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR,
};

const CAPTURER_ENV: &str = "VICTORY_PIX_GPU_CAPTURER_DLL";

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
    let Some(path) = selected_capturer(std::env::var_os(CAPTURER_ENV))? else {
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
}
