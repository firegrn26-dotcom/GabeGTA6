//! The observed Xbox offline graphics-pipeline descriptor (device slot 0x1c8).
//!
//! PR Marvisak/VIctory #3586, commit 1960fa53e7759e8cfae8e254b66826af668e7d38
//! (GPL-3.0), measured the 0x108-byte layout and two fixed-state blob
//! shapes. This independent adapter adds guarded Windows memory reads and
//! bounded diagnostic evidence. **No Xbox fixed-state decoder exists yet.**
//! A structurally valid descriptor therefore still returns E_NOTIMPL; a
//! fake S_OK/lazy empty graphics object would silently drop title draws.
#![allow(clippy::not_unsafe_ptr_arg_deref)]

use std::sync::atomic::{AtomicU32, Ordering};

use super::PIPELINE_IIDS;
use crate::object::{self, E_INVALIDARG, E_NOINTERFACE, E_NOTIMPL, E_POINTER, HRESULT, Iid, This};

const MAX_PAIR: u64 = 16 << 20;
const MAX_TOTAL: usize = 32 << 20;
static CALLS: AtomicU32 = AtomicU32::new(0);

#[repr(C)]
#[derive(Clone, Copy)]
struct Pair {
    data: *const u8,
    size: u64,
}

#[repr(C)]
#[derive(Clone, Copy)]
struct StageDesc {
    code: Pair,
    records: Pair,
}

/// Root object, two driver-state pairs, seven stage code/records pairs.
#[repr(C)]
#[derive(Clone, Copy)]
pub(crate) struct GraphicsDesc {
    root: This,
    state_a: Pair,
    state_b: Pair,
    stages: [StageDesc; 7],
}

const _: () = assert!(size_of::<Pair>() == 0x10);
const _: () = assert!(size_of::<StageDesc>() == 0x20);
const _: () = assert!(size_of::<GraphicsDesc>() == 0x108);
const _: () = assert!(std::mem::offset_of!(GraphicsDesc, stages) == 0x28);

struct Parts {
    state_a: Option<Vec<u8>>,
    state_b: Vec<u8>,
    stages: [Option<(Option<Vec<u8>>, Option<Vec<u8>>)>; 7],
}

/// Title-supplied pointers are never followed directly on Windows. A
/// finite total budget prevents a valid sequence of individual 16-MiB
/// blobs from exhausting memory during a single pipeline creation call.
fn copy(pair: Pair, budget: &mut usize) -> Result<Option<Vec<u8>>, &'static str> {
    if pair.size == 0 {
        return Ok(None);
    }
    if pair.data.is_null() || pair.size > MAX_PAIR {
        return Err("null pointer or oversized state pair");
    }
    let len = usize::try_from(pair.size).map_err(|_| "state pair size overflow")?;
    *budget = budget.checked_add(len).ok_or("state size overflow")?;
    if *budget > MAX_TOTAL {
        return Err("graphics descriptor exceeds memory budget");
    }
    let mut bytes = vec![0u8; len];
    #[cfg(windows)]
    if !crate::host::read_into(pair.data, &mut bytes) {
        return Err("unreadable graphics state pair");
    }
    #[cfg(not(windows))]
    {
        // SAFETY: the non-Windows implementation is exercised only by the
        // tests, whose descriptions point into live owned vectors.
        unsafe { std::ptr::copy_nonoverlapping(pair.data, bytes.as_mut_ptr(), len) };
    }
    Ok(Some(bytes))
}

fn state_a_shape(blob: &[u8]) -> bool {
    let len = blob.len();
    let measured = (380..=420).contains(&len) && (len - 380).is_multiple_of(8)
        || (464..=520).contains(&len) && (len - 464).is_multiple_of(8);
    measured
        && u32::from_le_bytes(blob[..4].try_into().unwrap()) & !0x18 == 0x4005_d800
}

fn parse(desc: &GraphicsDesc) -> Result<Parts, &'static str> {
    let mut budget = 0usize;
    let state_a = copy(desc.state_a, &mut budget)?;
    let state_b = copy(desc.state_b, &mut budget)?.ok_or("missing graphics state B")?;
    if state_a.as_deref().is_some_and(|a| !state_a_shape(a)) {
        return Err("graphics state A does not have a measured shape and tag");
    }
    if state_b.len() < 0x50 {
        return Err("graphics state B is shorter than 0x50 bytes");
    }
    let mut stages = std::array::from_fn(|_| None);
    let mut present = 0;
    for (index, stage) in desc.stages.iter().enumerate() {
        let code = copy(stage.code, &mut budget)?;
        let records = copy(stage.records, &mut budget)?;
        if code.as_ref().is_some_and(|c| !c.len().is_multiple_of(4)) {
            return Err("graphics shader code is not dword-aligned");
        }
        if code.is_some() || records.is_some() {
            stages[index] = Some((code, records));
            present += 1;
        }
    }
    if present == 0 {
        return Err("graphics descriptor contains no shader stages");
    }
    Ok(Parts { state_a, state_b, stages })
}

fn digest(bytes: Option<&[u8]>) -> String {
    bytes.map_or_else(|| "-".to_owned(), |b| blake3::hash(b).to_hex()[..16].to_owned())
}

/// Validates the 0x108-byte ABI but deliberately does not manufacture a
/// renderable D3D12 graphics PSO from opaque console fixed-function state.
pub(crate) extern "system" fn create(
    _: This,
    desc: *const GraphicsDesc,
    iid: *const Iid,
    out: *mut This,
) -> HRESULT {
    if out.is_null() {
        return E_POINTER;
    }
    // SAFETY: COM callers supply storage for the output interface pointer.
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
    #[cfg(windows)]
    let description = {
        let mut bytes = [0u8; size_of::<GraphicsDesc>()];
        if !crate::host::read_into(desc.cast(), &mut bytes) {
            return E_INVALIDARG;
        }
        // SAFETY: repr(C) size/offset are asserted, and the source was
        // copied into an ordinary local byte array before this read.
        unsafe { bytes.as_ptr().cast::<GraphicsDesc>().read_unaligned() }
    };
    #[cfg(not(windows))]
    // SAFETY: non-Windows users of this console ABI are unit tests only.
    let description = unsafe { desc.read_unaligned() };

    let parts = match parse(&description) {
        Ok(p) => p,
        Err(reason) => {
            tracing::debug!(reason, "offline graphics descriptor rejected");
            return E_INVALIDARG;
        }
    };
    let calls = CALLS.fetch_add(1, Ordering::Relaxed) + 1;
    if calls <= 4 || calls.is_power_of_two() {
        let stages = parts
            .stages
            .iter()
            .enumerate()
            .filter_map(|(i, s)| {
                let (code, records) = s.as_ref()?;
                Some(format!(
                    "{i}:{}:{}:{}:{}",
                    code.as_ref().map_or(0, Vec::len),
                    digest(code.as_deref()),
                    records.as_ref().map_or(0, Vec::len),
                    digest(records.as_deref()),
                ))
            })
            .collect::<Vec<_>>()
            .join(",");
        tracing::warn!(
            calls,
            state_a_size = parts.state_a.as_ref().map_or(0, Vec::len),
            state_a_hash = %digest(parts.state_a.as_deref()),
            state_b_size = parts.state_b.len(),
            state_b_hash = %digest(Some(&parts.state_b)),
            %stages,
            "graphics ABI parsed, but fixed state and host PSO are not decoded; E_NOTIMPL"
        );
    }
    E_NOTIMPL
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::object::slot;

    fn pair(bytes: &[u8]) -> Pair {
        Pair { data: bytes.as_ptr(), size: bytes.len() as u64 }
    }

    struct Input {
        state_a: Vec<u8>,
        state_b: Vec<u8>,
        code: Vec<u8>,
        records: Vec<u8>,
    }

    impl Input {
        fn new() -> Self {
            let mut state_a = vec![0u8; 380];
            state_a[..4].copy_from_slice(&0x4005_d800u32.to_le_bytes());
            Self {
                state_a,
                state_b: vec![0u8; 0x50],
                code: vec![0x00, 0x00, 0x81, 0xbf],
                records: vec![0x43; 32],
            }
        }

        fn desc(&self) -> GraphicsDesc {
            let absent = Pair { data: std::ptr::null(), size: 0 };
            let mut stages = [StageDesc { code: absent, records: absent }; 7];
            stages[0] = StageDesc { code: pair(&self.code), records: pair(&self.records) };
            GraphicsDesc {
                root: std::ptr::null(),
                state_a: pair(&self.state_a),
                state_b: pair(&self.state_b),
                stages,
            }
        }
    }

    type Create = extern "system" fn(This, *const GraphicsDesc, *const Iid, *mut This) -> HRESULT;

    #[test]
    fn graphics_slot_parses_abi_but_does_not_fake_a_renderable_pipeline() {
        let input = Input::new();
        let desc = input.desc();
        let p = parse(&desc).expect("measured graphics shape");
        assert_eq!(p.state_a.as_ref().map(Vec::len), Some(380));
        assert_eq!(p.state_b.len(), 0x50);
        assert_eq!(p.stages[0].as_ref().unwrap().0.as_deref(), Some(input.code.as_slice()));
        assert!(p.stages[1..].iter().all(Option::is_none));
        let device = crate::device::device();
        let f = slot::<Create>(device, 0x1c8);
        let mut output = device;
        assert_eq!(f(device, &desc, &PIPELINE_IIDS[0], &mut output), E_NOTIMPL);
        assert!(output.is_null(), "an empty graphics pipeline would drop title draws");
    }

    #[test]
    fn measured_state_a_shapes_and_absent_pairs() {
        let input = Input::new();
        for n in [380, 388, 420, 464, 472, 520] {
            let mut state = vec![0u8; n];
            state[..4].copy_from_slice(&0x4005_d818u32.to_le_bytes());
            assert!(state_a_shape(&state), "state A size {n}");
        }
        for n in [379, 421, 463, 521] {
            let mut state = vec![0u8; n];
            state[..4].copy_from_slice(&0x4005_d800u32.to_le_bytes());
            assert!(!state_a_shape(&state), "state A size {n}");
        }
        let mut desc = input.desc();
        desc.state_a = Pair { data: std::ptr::dangling(), size: 0 };
        assert!(parse(&desc).unwrap().state_a.is_none());
        let mut desc = input.desc();
        desc.stages[0].records = Pair { data: std::ptr::dangling(), size: 0 };
        assert!(parse(&desc).unwrap().stages[0].as_ref().unwrap().1.is_none());
    }

    #[test]
    fn rejects_malformed_graphics_descriptors_and_com_arguments() {
        let input = Input::new();
        let device = crate::device::device();
        let desc = input.desc();
        let mut output = device;
        assert_eq!(create(device, std::ptr::null(), &PIPELINE_IIDS[0], &mut output), E_INVALIDARG);
        assert!(output.is_null());
        assert_eq!(create(device, &desc, std::ptr::null(), &mut output), E_POINTER);
        assert_eq!(create(device, &desc, &[0; 16], &mut output), E_NOINTERFACE);
        assert_eq!(create(device, &desc, &PIPELINE_IIDS[0], std::ptr::null_mut()), E_POINTER);

        let rejected = |bad: &GraphicsDesc| {
            assert!(parse(bad).is_err());
            let mut out = device;
            assert_eq!(create(device, bad, &PIPELINE_IIDS[0], &mut out), E_INVALIDARG);
            assert!(out.is_null());
        };
        let mut bad = desc;
        bad.state_b.size = 0;
        rejected(&bad);
        let mut bad = desc;
        bad.state_b.size = 0x4f;
        rejected(&bad);
        let mut bad = desc;
        bad.state_a.size = 379;
        rejected(&bad);
        let mut bad = desc;
        bad.stages[0].code.size = 3;
        rejected(&bad);
        let mut bad = desc;
        bad.stages[0].code.size = 0;
        bad.stages[0].records.size = 0;
        rejected(&bad);
        let mut bad = desc;
        bad.stages[0].code.size = MAX_PAIR + 1;
        rejected(&bad);
        let mut bad = desc;
        bad.stages[0].records.data = std::ptr::null();
        rejected(&bad);
    }

    #[cfg(windows)]
    #[test]
    fn unreadable_title_descriptor_memory_fails_safely() {
        let input = Input::new();
        let device = crate::device::device();
        let mut out = device;
        assert_eq!(create(device, std::ptr::dangling(), &PIPELINE_IIDS[0], &mut out), E_INVALIDARG);
        assert!(out.is_null());
        let mut desc = input.desc();
        desc.stages[0].code.data = std::ptr::dangling();
        assert_eq!(create(device, &desc, &PIPELINE_IIDS[0], &mut out), E_INVALIDARG);
        assert!(out.is_null());
    }
}
