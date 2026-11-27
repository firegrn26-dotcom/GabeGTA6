#![cfg(windows)]

use std::process::Command;

/// P029: `gpu` and offline shader warm-up must honor the same explicit
/// DXGI adapter policy as `run`, not silently fall back to the default
/// (potentially Ryzen 7000 iGPU) when an NVIDIA adapter was requested.
#[test]
fn invalid_explicit_adapter_is_never_silently_replaced() {
    let root = tempfile::tempdir().unwrap();
    let exe = env!("CARGO_BIN_EXE_victory");
    let run = |command: &[&str]| {
        Command::new(exe)
            .current_dir(root.path())
            .env_remove("VICTORY_CONFIG")
            .env("VICTORY_D3D12_ADAPTER", u32::MAX.to_string())
            .env("VICTORY_D3D12_WARP", "0")
            .env("VICTORY_CACHE_DIR", root.path().join("cache"))
            .env("VICTORY_DATA_DIR", root.path().join("data"))
            .args(command)
            .output()
            .unwrap()
    };
    let gpu_output = run(&["gpu"]);
    assert!(gpu_output.status.success(), "{gpu_output:?}");
    let gpu = String::from_utf8_lossy(&gpu_output.stdout);
    assert!(gpu.contains("no selected D3D12 device"), "{gpu}");
    assert!(gpu.contains("VICTORY_D3D12_ADAPTER"), "{gpu}");
    // With zero game files, warm may exit with a missing-input-path error;
    // the adapter was nevertheless selected first and must not fall back.
    let warm_output = run(&["warm", "--limit", "0"]);
    let warm = String::from_utf8_lossy(&warm_output.stderr);
    assert!(warm.contains("no host D3D12 device"), "{warm_output:?}");
    assert!(warm.contains("VICTORY_D3D12_ADAPTER"), "{warm_output:?}");
}
