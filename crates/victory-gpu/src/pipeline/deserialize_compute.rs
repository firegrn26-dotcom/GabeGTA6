//! Experimental Xbox offline compute PSO deserializer (device slot 0x218).
//!
//! Based on the independently measured ABI and FSPX reconstruction in
//! kotekompotek/VIctory PR #3586, commit 1960fa53e7759e8cfae8e254b66826af668e7d38
//! (GPL-3.0). Adapted here without its incomplete graphics placeholder.
//! This returns a real, reference-counted *lazy* compute pipeline; host PSO
//! creation and actual title dispatches still require separate verification.
#![allow(clippy::not_unsafe_ptr_arg_deref)]

use super::{PIPELINE_IIDS, shader};
use crate::object::{self, E_INVALIDARG, E_NOINTERFACE, E_NOTIMPL, E_POINTER, HRESULT, Iid, This};
use std::ffi::OsStr;
use std::sync::atomic::{AtomicUsize, Ordering};

// I7.5 A/B: an offline FSPX cache hit can bypass the title's ordinary
// CreateComputePipelineState fallback, which handles several native programs
// more successfully. This is opt-in and does NOT change the default ABI.
static OFFLINE_FALLBACK_CALLS: AtomicUsize = AtomicUsize::new(0);

fn offline_fallback_enabled(value: Option<&OsStr>) -> bool {
    value == Some(OsStr::new("1"))
}

const MAX_PAIR: u64 = 16 << 20;
// Four individually valid pairs may otherwise allocate 64 MiB, then copy
// most of it again into FSPX and DXBC before the pipeline is even parsed.
const MAX_TOTAL: usize = 32 << 20;

/// An Xbox ABI pointer and byte length (zero length means absent).
#[repr(C)]
#[derive(Clone, Copy)]
struct Pair {
    data: *const u8,
    size: u64,
}

/// Slot 0x218: root object followed by FSPX subobjects 0, 1, 6 and 7.
#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct ComputeDesc {
    root: This,
    kind0: Pair,
    kind1: Pair,
    kind6: Pair,
    kind7: Pair,
}

const _: () = assert!(size_of::<Pair>() == 0x10);
const _: () = assert!(size_of::<ComputeDesc>() == 0x48);
const _: () = assert!(std::mem::offset_of!(ComputeDesc, kind6) == 0x28);

/// Copies only an explicitly bounded, readable input. On Windows the host's
/// guarded reader uses safe-copy or ReadProcessMemory instead of directly
/// dereferencing arbitrary title pointers (unlike `from_raw_parts`).
fn copy_pair(pair: Pair, budget: &mut usize) -> Result<Option<Vec<u8>>, &'static str> {
    if pair.size == 0 {
        return Ok(None);
    }
    if pair.data.is_null() || pair.size > MAX_PAIR {
        return Err("null pointer or oversized pair");
    }
    let len = usize::try_from(pair.size).map_err(|_| "size overflow")?;
    let total = (*budget).checked_add(len).ok_or("compute descriptor size overflow")?;
    if total > MAX_TOTAL {
        return Err("compute descriptor exceeds total memory budget");
    }
    *budget = total;
    let mut bytes = vec![0; len];
    #[cfg(windows)]
    if !crate::host::read_into(pair.data, &mut bytes) {
        return Err("unreadable pair");
    }
    #[cfg(not(windows))]
    {
        // SAFETY: non-Windows is a unit-test-only implementation of this
        // Xbox ABI. The test passes live readable byte slices.
        unsafe { std::ptr::copy_nonoverlapping(pair.data, bytes.as_mut_ptr(), len) };
    }
    Ok(Some(bytes))
}

struct Parts {
    state: Vec<u8>,
    opaque: Option<Vec<u8>>,
    code: Vec<u8>,
    records: Option<Vec<u8>>,
}

fn parse(desc: &ComputeDesc) -> Result<Parts, &'static str> {
    let mut budget = 0;
    let state = copy_pair(desc.kind0, &mut budget)?.ok_or("missing FSPX state")?;
    let opaque = copy_pair(desc.kind1, &mut budget)?;
    let code = copy_pair(desc.kind6, &mut budget)?.ok_or("missing FSPX machine code")?;
    let records = copy_pair(desc.kind7, &mut budget)?;
    if state.len() < 0x1c {
        return Err("compute state shorter than seven dwords");
    }
    if code.len() % 4 != 0 {
        return Err("machine code is not dword aligned");
    }
    if let Some(record) = &records {
        if record.len() < 0x18 {
            return Err("FSPX record metadata too short");
        }
        let dwords = u32::from_le_bytes(record[8..12].try_into().unwrap()) as usize;
        if dwords != code.len() / 4 {
            return Err("recorded machine-code size does not match code");
        }
    }
    Ok(Parts { state, opaque, code, records })
}

fn put32(out: &mut [u8], at: usize, value: u32) {
    out[at..at + 4].copy_from_slice(&value.to_le_bytes());
}

fn align16(n: usize) -> usize {
    (n + 15) & !15
}

/// FSPX: 16-byte header, 16-byte directory entries, aligned subobjects.
fn fspx(parts: &Parts) -> Vec<u8> {
    let mut blobs: Vec<(u32, &[u8])> = vec![(0, &parts.state)];
    if let Some(opaque) = &parts.opaque {
        blobs.push((1, opaque));
    }
    blobs.push((6, &parts.code));
    if let Some(records) = &parts.records {
        blobs.push((7, records));
    }
    let mut at = align16(16 + blobs.len() * 16);
    let mut offsets = Vec::with_capacity(blobs.len());
    for (_, bytes) in &blobs {
        offsets.push(at);
        at = align16(at + bytes.len());
    }
    let mut out = vec![0u8; at];
    out[..4].copy_from_slice(b"FSPX");
    put32(&mut out, 4, 1);
    put32(&mut out, 8, blobs.len() as u32);
    put32(&mut out, 12, at as u32);
    for (index, ((kind, bytes), offset)) in blobs.iter().zip(&offsets).enumerate() {
        let entry = 16 + index * 16;
        put32(&mut out, entry, *kind);
        put32(&mut out, entry + 4, *offset as u32);
        put32(&mut out, entry + 8, bytes.len() as u32);
        out[*offset..*offset + bytes.len()].copy_from_slice(bytes);
    }
    out
}

/// Standard one-part DXBC container with an ACCC native-program payload.
fn accc(payload: &[u8]) -> Vec<u8> {
    let part = 0x24 + 8;
    let total = part + 8 + payload.len();
    let mut out = vec![0u8; total];
    out[..4].copy_from_slice(b"DXBC");
    put32(&mut out, 20, 1);
    put32(&mut out, 24, total as u32);
    put32(&mut out, 28, 1);
    put32(&mut out, 32, part as u32);
    out[part..part + 4].copy_from_slice(b"ACCC");
    put32(&mut out, part + 4, payload.len() as u32);
    out[part + 8..].copy_from_slice(payload);
    out
}

/// Console vtable 0x218: validate COM arguments, reconstruct a native
/// compute shader container and hand out the usual lazy pipeline object.
pub(crate) extern "system" fn create(
    _: This,
    desc: *const ComputeDesc,
    iid: *const Iid,
    out: *mut This,
) -> HRESULT {
    let fallback = offline_fallback_enabled(
        std::env::var_os("VICTORY_OFFLINE_COMPUTE_FALLBACK").as_deref(),
    );
    create_with_mode(desc, iid, out, fallback)
}

fn create_with_mode(
    desc: *const ComputeDesc,
    iid: *const Iid,
    out: *mut This,
    fallback: bool,
) -> HRESULT {
    if out.is_null() {
        return E_POINTER;
    }
    // SAFETY: Xbox's method contract supplies a writable output pointer.
    unsafe { out.write(std::ptr::null()) };
    if iid.is_null() {
        return E_POINTER;
    }
    if !object::is(iid, &PIPELINE_IIDS) {
        return E_NOINTERFACE;
    }
    if desc.is_null() {
        return E_INVALIDARG;
    }
    if fallback {
        // E_NOTIMPL means "offline cache miss" to the title. Do not read
        // untrusted descriptor pointers or return an unusable S_OK pipeline.
        // The game can subsequently create the compute PSO from its standard
        // container via the already implemented device path.
        let count = OFFLINE_FALLBACK_CALLS.fetch_add(1, Ordering::Relaxed) + 1;
        if count.is_power_of_two() {
            tracing::info!(count, "I7.5 offline compute PSO fallback requested (0x218 E_NOTIMPL)");
        }
        return E_NOTIMPL;
    }
    // Read the fixed-size header safely on Windows; this is essential when
    // a corrupted game pointer reaches this experimental ABI handler.
    #[cfg(windows)]
    let description = {
        let mut bytes = [0u8; size_of::<ComputeDesc>()];
        if !crate::host::read_into(desc.cast(), &mut bytes) {
            tracing::warn!("compute pipeline descriptor is unreadable");
            return E_INVALIDARG;
        }
        // SAFETY: a 0x48-byte copy with the repr(C) layout asserted above.
        unsafe { bytes.as_ptr().cast::<ComputeDesc>().read_unaligned() }
    };
    #[cfg(not(windows))]
    // SAFETY: non-Windows callers are the unit tests with live descriptors.
    let description = unsafe { desc.read_unaligned() };

    let parts = match parse(&description) {
        Ok(parts) => parts,
        Err(reason) => {
            tracing::warn!(reason, "invalid offline compute pipeline");
            return E_INVALIDARG;
        }
    };
    let payload = fspx(&parts);
    let container = accc(&payload);
    let hash = blake3::hash(&container);
    tracing::debug!(
        kind0_size = parts.state.len(),
        kind1_size = parts.opaque.as_ref().map_or(0, Vec::len),
        kind6_size = parts.code.len(),
        kind7_size = parts.records.as_ref().map_or(0, Vec::len),
        hash = %hash,
        "offline compute pipeline reconstructed (host PSO is lazy)"
    );
    super::hand_out(
        vec![shader("compute", &container)],
        #[cfg(windows)]
        None,
        iid,
        out,
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::object::{S_OK, slot};
    use victory_shader::{Container, FourCC, HwStage};

    fn pair(bytes: &[u8]) -> Pair {
        Pair { data: bytes.as_ptr(), size: bytes.len() as u64 }
    }

    fn words(words: &[u32]) -> Vec<u8> {
        words.iter().flat_map(|word| word.to_le_bytes()).collect()
    }

    struct Input {
        state: Vec<u8>,
        opaque: Vec<u8>,
        code: Vec<u8>,
        records: Vec<u8>,
    }

    impl Input {
        fn new() -> Self {
            let state = words(&[0, 0, 0, 32 | (1 << 16), 1 | (0x10 << 16), 1, 0x9c]);
            let code = vec![0x00, 0x00, 0x81, 0xbf]; // GFX10 s_endpgm
            let mut records = words(&[0x403, 0, 1, 0, 0]);
            records.extend_from_slice(&[0x40, 4, 0, 0]);
            let mut hash_record = [0u8; 32];
            hash_record[0] = 0x43;
            records.extend_from_slice(&hash_record);
            let length = records.len() as u32 - 0x14;
            records[4..8].copy_from_slice(&length.to_le_bytes());
            Self { state, opaque: vec![0; 0x14], code, records }
        }

        fn desc(&self) -> ComputeDesc {
            ComputeDesc {
                root: std::ptr::null(),
                kind0: pair(&self.state),
                kind1: pair(&self.opaque),
                kind6: pair(&self.code),
                kind7: pair(&self.records),
            }
        }
    }

    type Create = extern "system" fn(This, *const ComputeDesc, *const Iid, *mut This) -> HRESULT;
    type Release = extern "system" fn(This) -> u32;

    #[test]
    fn offline_compute_fallback_is_opt_in_only() {
        assert!(!offline_fallback_enabled(None));
        assert!(!offline_fallback_enabled(Some(OsStr::new(""))));
        assert!(!offline_fallback_enabled(Some(OsStr::new("0"))));
        assert!(!offline_fallback_enabled(Some(OsStr::new("true"))));
        assert!(offline_fallback_enabled(Some(OsStr::new("1"))));
    }

    #[test]
    fn offline_compute_fallback_preserves_com_failure_contract() {
        let device = crate::device::device();
        // The opt-in path must not dereference the untrusted descriptor.
        let descriptor = std::ptr::dangling::<ComputeDesc>();
        let mut result = device;
        assert_eq!(create_with_mode(descriptor, &PIPELINE_IIDS[0], &mut result, true), E_NOTIMPL);
        assert!(result.is_null());
        let mut result = device;
        assert_eq!(create_with_mode(descriptor, &[0; 16], &mut result, true), E_NOINTERFACE);
        assert!(result.is_null());
        assert_eq!(create_with_mode(descriptor, &PIPELINE_IIDS[0], std::ptr::null_mut(), true), E_POINTER);
        let mut result = device;
        assert_eq!(create_with_mode(std::ptr::null(), &PIPELINE_IIDS[0], &mut result, true), E_INVALIDARG);
        assert!(result.is_null());
    }

    #[test]
    fn compute_slot_accepts_valid_program_and_reuses_cache() {
        let device = crate::device::device();
        let function = slot::<Create>(device, 0x218);
        let input = Input::new();
        let desc = input.desc();
        let mut p = std::ptr::null();
        let mut q = std::ptr::null();
        assert_eq!(function(device, &desc, &PIPELINE_IIDS[0], &mut p), S_OK);
        assert_eq!(function(device, &desc, &PIPELINE_IIDS[0], &mut q), S_OK);
        assert!(!p.is_null() && !q.is_null());
        let shader = &super::super::pipeline(p).shaders[0];
        assert!(std::sync::Arc::ptr_eq(shader, &super::super::pipeline(q).shaders[0]));
        let container = Container::parse(&shader.container).expect("valid DXBC");
        let payload = container.part(FourCC::ACCC).expect("ACCC part");
        let programs = victory_shader::native_programs(payload.data).expect("valid FSPX");
        assert_eq!(programs.len(), 1);
        assert_eq!(programs[0].stage, HwStage::Cs);
        victory_shader::emit::translate(&shader.container).expect("synthetic compute translation");
        let release = slot::<Release>(p, 0x10);
        assert_eq!(release(p), 0);
        assert_eq!(release(q), 0);
    }

    #[test]
    fn malformed_descriptors_fail_without_a_pipeline_object() {
        let input = Input::new();
        let device = crate::device::device();
        let desc = input.desc();
        let mut out = device;
        assert_eq!(create(device, std::ptr::null(), &PIPELINE_IIDS[0], &mut out), E_INVALIDARG);
        assert!(out.is_null());
        let mut out = device;
        assert_eq!(create(device, &desc, &[0; 16], &mut out), E_NOINTERFACE);
        assert!(out.is_null());
        assert_eq!(create(device, &desc, std::ptr::null(), &mut out), E_POINTER);
        assert_eq!(create(device, &desc, &PIPELINE_IIDS[0], std::ptr::null_mut()), E_POINTER);

        let mut bad = desc;
        bad.kind0.size = 0;
        assert_eq!(create(device, &bad, &PIPELINE_IIDS[0], &mut out), E_INVALIDARG);
        let mut bad = desc;
        bad.kind6.size = 3;
        assert_eq!(create(device, &bad, &PIPELINE_IIDS[0], &mut out), E_INVALIDARG);
        let mut bad = desc;
        bad.kind7.size = MAX_PAIR + 1;
        assert_eq!(create(device, &bad, &PIPELINE_IIDS[0], &mut out), E_INVALIDARG);
        let mut bad = desc;
        bad.kind7.data = std::ptr::null();
        assert_eq!(create(device, &bad, &PIPELINE_IIDS[0], &mut out), E_INVALIDARG);
        let mut mismatched_records = input.records.clone();
        mismatched_records[8..12].copy_from_slice(&2u32.to_le_bytes());
        let mut bad = desc;
        bad.kind7 = pair(&mismatched_records);
        assert_eq!(create(device, &bad, &PIPELINE_IIDS[0], &mut out), E_INVALIDARG);
        assert!(out.is_null());
    }

    #[test]
    fn descriptor_pair_budget_rejects_overflow_before_allocation() {
        let bytes = [0x42u8; 4];
        let pair = pair(&bytes);
        let mut budget = MAX_TOTAL - bytes.len();
        assert_eq!(copy_pair(pair, &mut budget).unwrap(), Some(bytes.to_vec()));
        assert_eq!(budget, MAX_TOTAL);
        assert_eq!(
            copy_pair(pair, &mut budget).unwrap_err(),
            "compute descriptor exceeds total memory budget"
        );
        assert_eq!(budget, MAX_TOTAL, "a rejected pair must not charge the budget");
        let mut budget = usize::MAX;
        assert_eq!(
            copy_pair(pair, &mut budget).unwrap_err(),
            "compute descriptor size overflow"
        );
        assert_eq!(budget, usize::MAX);
    }

    #[cfg(windows)]
    #[test]
    fn unreadable_windows_descriptor_pair_is_rejected() {
        let input = Input::new();
        let mut desc = input.desc();
        desc.kind6.data = std::ptr::dangling();
        let mut pipeline = crate::device::device();
        assert_eq!(create(crate::device::device(), &desc, &PIPELINE_IIDS[0], &mut pipeline), E_INVALIDARG);
        assert!(pipeline.is_null());
        let mut pipeline = crate::device::device();
        assert_eq!(
            create(crate::device::device(), std::ptr::dangling(), &PIPELINE_IIDS[0], &mut pipeline),
            E_INVALIDARG
        );
        assert!(pipeline.is_null());
    }
}
