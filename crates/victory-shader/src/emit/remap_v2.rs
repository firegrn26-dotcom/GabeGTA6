//! I10G shared descriptor-map ABI. The directory, intermediate tables and
//! leaves live in immutable, fence/list-retained pages of one upload arena.
//! A leaf entry is [physical descriptor, stride/format, address lo, address hi].
pub const PAGE_BYTES: u32 = 4096;
pub const LEAF_BITS: u32 = 8;
pub const MID_BITS: u32 = 6;
pub const LEAF_ENTRIES: usize = 1 << LEAF_BITS;
pub const MID_ENTRIES: usize = 1 << MID_BITS;
pub const ROOT_ENTRIES: usize = 1 << (21 - LEAF_BITS - MID_BITS);
pub const NULL_BASE: u32 = super::shader::VIEW_REMAP_RAW_UAV_NULL - 2048;
pub const RESERVED: u32 = super::shader::VIEW_REMAP_HEAP_COUNT - NULL_BASE + 1;
pub const MISSING: u32 = super::shader::VIEW_REMAP_NULL;
pub const STRUCTURED_BASE: u32 = 320;
pub const CBV_INDEX: u32 = STRUCTURED_BASE + 1024;

/// All currently emitted D3D12-compatible typed dimensions and structured
/// strides. Raw nulls retain the I9.6 slots. Unsupported kinds are deliberately
/// not represented as a live descriptor.
pub fn null_slot(props: (u32, u32)) -> Option<u32> {
    let kind = props.0 & 255;
    let uav = u32::from(props.0 & 0x1000 != 0);
    match kind {
        11 => Some(if uav != 0 { super::shader::VIEW_REMAP_RAW_UAV_NULL } else { super::shader::VIEW_REMAP_RAW_SRV_NULL }),
        12 if (4..=2048).contains(&props.1) && props.1.is_multiple_of(4) =>
            Some(NULL_BASE + STRUCTURED_BASE + uav * 512 + props.1 / 4 - 1),
        13 if uav == 0 => Some(NULL_BASE + CBV_INDEX),
        1..=10 => {
            if uav != 0 && !matches!(kind, 1 | 2 | 4 | 6 | 7 | 10) {
                return None;
            }
            let numeric = match props.1 & 255 {
                2 | 4 | 6 => 1, // signed
                3 | 5 => 2, // unsigned
                7 => 3, // uint64 typed atomic (R32G32_UINT)
                _ => 0, // float/normalized
            };
            let count = (props.1 >> 8 & 255).clamp(1, 4);
            Some(NULL_BASE + ((uav * 10 + kind - 1) * 4 + numeric) * 4 + count - 1)
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn catalog_is_disjoint_and_bounded() {
        let mut seen = std::collections::BTreeSet::new();
        for uav in [0, 0x1000] {
            for kind in 1..=10 {
                for component in [9, 4, 5, 7] {
                    for count in 1..=4 {
                        if let Some(slot) = null_slot((kind | uav, component | count << 8)) {
                            assert!((NULL_BASE..NULL_BASE + STRUCTURED_BASE).contains(&slot));
                            assert!(seen.insert(slot));
                        }
                    }
                }
            }
            for stride in (4..=2048).step_by(4) {
                let slot = null_slot((12 | uav, stride)).unwrap();
                assert!(seen.insert(slot));
            }
        }
        for props in [(11, 0), (0x100b, 0), (13, 65536)] {
            assert!(seen.insert(null_slot(props).unwrap()));
        }
        assert!(seen.iter().all(|s| (NULL_BASE..MISSING).contains(s)));
        assert_eq!(null_slot((12, 3)), None);
        assert_eq!(null_slot((0x1005, 0x409)), None);
        assert_eq!(ROOT_ENTRIES * MID_ENTRIES * LEAF_ENTRIES, 1 << 21);
    }
}
