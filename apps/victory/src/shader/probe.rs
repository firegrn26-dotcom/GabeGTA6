//! I6.3: offline, metadata-only inspection of the exact native compute shader
//! privately captured by I6.2.  Never show raw code, operands, paths or DXIL.

use std::collections::BTreeMap;
use std::path::Path;

use anyhow::{Context, Result, anyhow, bail};
use victory_shader::gfx10::{self, Encoding, Instruction};
use victory_shader::native::StageIo;
use victory_shader::{Container, FourCC, native_programs};

const MAX_CAPTURE_BYTES: u64 = 16 << 20;

pub fn run(file: &Path) -> Result<()> {
    let size = std::fs::metadata(file)
        .context("cannot inspect local shader file metadata")?
        .len();
    if size > MAX_CAPTURE_BYTES {
        bail!("captured shader exceeds the 16 MiB offline-inspection limit");
    }
    let bytes = std::fs::read(file).context("cannot read local shader file")?;
    let container = Container::parse(&bytes).context("not a valid captured DXBC container")?;
    let part = container
        .part(FourCC::DXIL)
        .or_else(|| container.part(FourCC::ACCC))
        .ok_or_else(|| anyhow!("captured container has no native-program part"))?;
    let programs = native_programs(part.data).context("cannot decode native-program metadata")?;
    if programs.is_empty() {
        bail!("capture contains no native GFX program; use the original .cdxil, not the host .dxil");
    }

    println!("I6.3 local shader report (metadata only; no game assets or shader code)");
    println!("container_bytes: {}", bytes.len());
    println!("native_programs: {}", programs.len());
    for (number, program) in programs.iter().enumerate() {
        println!("program: {} stage={:?} wave_lanes={} vgprs_allocated={}",
            number + 1, program.stage, if program.wave64 { 64 } else { 32 }, program.vgprs);
        if let StageIo::Cs(io) = &program.io {
            println!("  threads_per_group: {}x{}x{}", io.threads[0], io.threads[1], io.threads[2]);
            println!("  user_sgprs: {}", io.user_sgprs());
            println!("  lds_bytes_per_group: {}", io.lds_bytes());
        }
        let mut kinds = BTreeMap::<String, usize>::new();
        for resource in &program.used {
            *kinds.entry(format!("{:?}", resource.kind)).or_default() += 1;
        }
        println!("  declared_resources: {}", program.used.len());
        for (kind, count) in kinds {
            println!("    resource_kind: {} count={}", kind, count);
        }
        println!("  native_code_bytes: {}", program.code.len());
        let instructions = match gfx10::decode(&program.code) {
            Ok(instructions) => instructions,
            Err(error) => {
                // The native metadata above is still useful even if this
                // title uses an instruction encoding the decoder lacks.
                println!("  instruction_decode: unavailable ({error})");
                continue;
            }
        };
        let summary = summarize(&instructions);
        println!("  reachable_static_instructions: {}", instructions.len());
        println!("  unknown_opcodes: {}", summary.unknown);
        println!("  memory_instructions: {}", summary.memory);
        println!("  memory_loads: {}", summary.loads);
        println!("  memory_stores: {}", summary.stores);
        println!("  atomic_named_instructions: {}", summary.atomics);
        println!("  wait_instructions: {}", summary.waits);
        println!("  barrier_instructions: {}", summary.barriers);
        println!("  sleep_instructions: {}", summary.sleeps);
        println!("  conditional_branches: {}", summary.conditional);
        println!("  unconditional_branches: {}", summary.unconditional);
        println!("  indirect_setpc_instructions: {}", summary.indirect);
        println!("  backward_branch_loop_candidates: {}", summary.loops.len());
        for (index, loop_candidate) in summary.loops.iter().take(16).enumerate() {
            println!(
                "    loop_candidate_{}: body_instructions={} memory_instructions={} wait_instructions={} barrier_instructions={} conditional={}",
                index + 1, loop_candidate.body, loop_candidate.memory, loop_candidate.waits,
                loop_candidate.barriers, loop_candidate.conditional
            );
        }
        if summary.loops.len() > 16 {
            println!("    additional_loop_candidates: {}", summary.loops.len() - 16);
        }
        let mut ranked: Vec<_> = summary.opcodes.into_iter().collect();
        ranked.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        println!("  top_opcodes:");
        for (name, count) in ranked.iter().take(24) {
            println!("    {name}: {count}");
        }
    }
    println!("interpretation: counts are static reachable instructions, not GPU execution counts");
    println!("interpretation: backward branches suggest possible loops; execution frequency and Dispatch GPU stalls are not inferred");
    println!("privacy: this report contains no bytecode, instruction operands, shader constants, or private file paths");
    Ok(())
}

#[derive(Default)]
struct Summary {
    opcodes: BTreeMap<&'static str, usize>,
    unknown: usize,
    memory: usize,
    loads: usize,
    stores: usize,
    atomics: usize,
    waits: usize,
    barriers: usize,
    sleeps: usize,
    conditional: usize,
    unconditional: usize,
    indirect: usize,
    loops: Vec<LoopCandidate>,
}

struct LoopCandidate {
    body: usize,
    memory: usize,
    waits: usize,
    barriers: usize,
    conditional: bool,
}

fn is_memory(inst: &Instruction) -> bool {
    matches!(inst.encoding,
        Encoding::Smem | Encoding::Ds | Encoding::Mubuf | Encoding::Mtbuf |
        Encoding::Mimg | Encoding::Flat | Encoding::Global | Encoding::Scratch)
}

fn is_wait(name: &str) -> bool {
    name.starts_with("s_waitcnt")
}

fn is_barrier(name: &str) -> bool {
    name == "s_barrier" || name.contains("_barrier")
}

fn branch_target(inst: &Instruction) -> Option<usize> {
    let name = inst.name()?;
    let relative = match inst.encoding {
        Encoding::Sopp if name == "s_branch" || name.starts_with("s_cbranch_") => true,
        Encoding::Sopk if name == "s_call_b64" => true,
        _ => false,
    };
    if !relative { return None; }
    let next = inst.offset.checked_add(inst.words.len() * 4)?;
    let delta = i64::from(inst.words[0] as u16 as i16) * 4;
    usize::try_from(i64::try_from(next).ok()? + delta).ok()
}

fn summarize(insts: &[Instruction]) -> Summary {
    let mut summary = Summary::default();
    for inst in insts {
        let name = inst.name().unwrap_or("unknown");
        *summary.opcodes.entry(name).or_default() += 1;
        summary.unknown += usize::from(inst.name().is_none());
        summary.memory += usize::from(is_memory(inst));
        summary.loads += usize::from(name.contains("load"));
        summary.stores += usize::from(name.contains("store"));
        summary.atomics += usize::from(name.contains("atomic"));
        summary.waits += usize::from(is_wait(name));
        summary.barriers += usize::from(is_barrier(name));
        summary.sleeps += usize::from(name == "s_sleep");
        summary.conditional += usize::from(name.starts_with("s_cbranch_") || name == "s_call_b64");
        summary.unconditional += usize::from(name == "s_branch");
        summary.indirect += usize::from(name == "s_setpc_b64");
        if let Some(target) = branch_target(inst)
            && target <= inst.offset
        {
            let body: Vec<_> = insts.iter().filter(|other| other.offset >= target && other.offset <= inst.offset).collect();
            summary.loops.push(LoopCandidate {
                body: body.len(),
                memory: body.iter().filter(|other| is_memory(other)).count(),
                waits: body.iter().filter(|other| is_wait(other.name().unwrap_or(""))).count(),
                barriers: body.iter().filter(|other| is_barrier(other.name().unwrap_or(""))).count(),
                conditional: name != "s_branch",
            });
        }
    }
    summary
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(raw: &[u32]) -> Vec<u8> {
        raw.iter().flat_map(|word| word.to_le_bytes()).collect()
    }

    #[test]
    fn recognizes_a_conditional_backward_loop_without_disclosing_operands() {
        // v_nop; s_cbranch_scc0 -2; s_endpgm
        let insts = gfx10::decode(&words(&[0x7E00_0000, 0xBF84_FFFE, 0xBF81_0000])).unwrap();
        let result = summarize(&insts);
        assert_eq!(result.conditional, 1);
        assert_eq!(result.loops.len(), 1);
        assert_eq!(result.loops[0].body, 2);
        assert_eq!(result.loops[0].memory, 0);
        assert_eq!(result.waits, 0);
        assert_eq!(result.opcodes["s_cbranch_scc0"], 1);
    }

    #[test]
    fn straight_line_program_has_no_loop() {
        let insts = gfx10::decode(&words(&[0x7E00_0000, 0xBF81_0000])).unwrap();
        let result = summarize(&insts);
        assert_eq!(result.loops.len(), 0);
        assert_eq!(result.unknown, 0);
    }
}
