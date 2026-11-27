//! P032: on adapters without native barycentrics, bridge an ordinary
//! console vertex shader to a pixel shader expecting `VICTORYBARY` or
//! `VICTORYV{1,2}_...` inputs. A triangle geometry shader forwards the
//! vertex outputs and supplies weights (1,0,0), (0,1,0), (0,0,1), plus
//! the values at corners 1 and 2 as constant interpolation inputs.
//!
//! This is deliberately restricted to triangle topologies. A geometry
//! stage cannot synthesize correct weights for points or lines, and the
//! rectangle expansion needs its own combined implementation. Unsupported
//! signatures are refused rather than passing garbage to the pixel shader.

use super::bitcode::{Attr, Term, V};
use super::container::SigElement;
use super::shader::{Geometry, Shader};
use crate::ShaderError;
use crate::dxbc::{Container, FourCC};

#[derive(Clone, Copy)]
enum Source {
    Vertex(usize),
    Corner(usize, u32),
    Weights,
    PrimitiveId,
}

fn signature(dxil: &[u8], part: FourCC) -> Result<Vec<SigElement>, ShaderError> {
    let c = Container::parse(dxil)?;
    match c.part(part) {
        Some(p) => super::signature(p.data),
        None => Ok(Vec::new()),
    }
}

/// `None` when no emulation inputs are needed. The caller must supply
/// triangle topology and must not substitute another stage if this fails.
pub fn barycentric_triangle_gs(vs: &[u8], ps: &[u8]) -> Result<Option<Vec<u8>>, ShaderError> {
    let inputs = signature(ps, FourCC::ISG1)?;
    let wants = inputs.iter().any(|e| {
        e.kind == 0
            && (e.name == super::lower::EMULATED_BARYCENTRICS
                || e.name.starts_with(super::lower::EMULATED_CORNER))
    });
    if !wants {
        return Ok(None);
    }
    let outputs = signature(vs, FourCC::OSG1)?;
    build(outputs, &inputs).map(Some)
}

fn build(mut vertex: Vec<SigElement>, wanted: &[SigElement]) -> Result<Vec<u8>, ShaderError> {
    let unsupported = |what| ShaderError::Unsupported { offset: 0, what };
    if vertex.iter().any(|e| e.row.is_none()) {
        return Err(unsupported("a vertex output without a register for barycentrics emulation"));
    }
    let Some((position, _)) = vertex
        .iter()
        .enumerate()
        .find(|(_, e)| e.kind == 3 && e.comp == 9 && e.cols == 4)
    else {
        return Err(unsupported("a vertex shader without a four-component position"));
    };
    for e in &mut vertex {
        e.interp = match (e.kind, e.comp) {
            (3, _) => 4,
            (0 | 6 | 7, 9) => 2,
            (0, _) => 1,
            _ => 0,
        };
        e.usage = (1 << e.cols) - 1;
    }
    let match_vertex = |e: &SigElement| {
        vertex.iter().position(|v| {
            if e.kind == 0 {
                v.kind == 0 && v.name.eq_ignore_ascii_case(&e.name) && v.index == e.index
            } else {
                v.kind == e.kind && v.index == e.index
            }
        })
    };

    let mut outputs = Vec::new();
    let mut sources = Vec::new();
    for e in wanted.iter().filter(|e| matches!(e.kind, 0 | 3 | 6 | 7 | 10) && e.row.is_some()) {
        let source = if e.kind == 0 && e.name == super::lower::EMULATED_BARYCENTRICS {
            if e.col != 0 || e.cols != 3 || e.comp != 9 {
                return Err(unsupported("unsupported emulated barycentric input"));
            }
            Source::Weights
        } else if e.kind == 0 && e.name.starts_with(super::lower::EMULATED_CORNER) {
            let rest = e.name.strip_prefix(super::lower::EMULATED_CORNER).unwrap_or_default();
            let Some((k, name)) = rest.split_once('_') else {
                return Err(unsupported("unsupported emulated corner name"));
            };
            let Some(corner) = k.parse::<u32>().ok().filter(|&k| k == 1 || k == 2) else {
                return Err(unsupported("unsupported emulated corner index"));
            };
            let original = SigElement { name: name.into(), ..e.clone() };
            let Some(at) = match_vertex(&original) else {
                return Err(unsupported("emulated corner attribute missing from vertex shader"));
            };
            if e.comp != vertex[at].comp
                || e.col < vertex[at].col
                || u16::from(e.col) + u16::from(e.cols) > u16::from(vertex[at].col) + u16::from(vertex[at].cols)
            {
                return Err(unsupported("emulated corner columns absent from vertex shader"));
            }
            Source::Corner(at, corner)
        } else if e.kind == 10 {
            Source::PrimitiveId
        } else {
            let Some(at) = match_vertex(e) else {
                return Err(unsupported("pixel input missing from the vertex shader"));
            };
            if e.comp != vertex[at].comp
                || e.col < vertex[at].col
                || u16::from(e.col) + u16::from(e.cols) > u16::from(vertex[at].col) + u16::from(vertex[at].cols)
            {
                return Err(unsupported("pixel input type or columns do not match vertex output"));
            }
            Source::Vertex(at)
        };
        outputs.push(SigElement { usage: (1 << e.cols) - 1, ..e.clone() });
        sources.push(source);
    }
    if !outputs.iter().any(|e| e.kind == 3) {
        let free = outputs.iter().filter_map(|e| e.row).map(|r| r + 1).max().unwrap_or(0);
        outputs.push(SigElement { row: Some(free), ..vertex[position].clone() });
        sources.push(Source::Vertex(position));
    }
    if outputs.iter().map(|e| u32::from(e.cols)).sum::<u32>() * 3 > 1024 {
        return Err(unsupported("too many geometry output scalars for barycentrics"));
    }
    let mut shader = Shader::new(false);
    shader.geometry = Some(Geometry { max_vertices: 3 });
    shader.inputs = vertex;
    shader.outputs = outputs;
    let b = shader.entry;
    let primitive = sources.iter().any(|source| matches!(source, Source::PrimitiveId))
        .then(|| shader.op(b, "primitiveID.i32", Attr::ReadNone, shader.t.i32, 108, &[]));
    let stream = shader.m.i8(0);
    for corner in 0..3 {
        for (id, source) in sources.iter().copied().enumerate() {
            let output = shader.outputs[id].clone();
            for col in 0..output.cols {
                let value = match source {
                    Source::Weights => shader.m.f32(if u32::from(col) == corner { 1.0f32.to_bits() } else { 0 }),
                    Source::PrimitiveId => primitive.expect("primitive ID requested"),
                    Source::Vertex(at) => load(&mut shader, at, output.col + col, corner),
                    Source::Corner(at, vertex) => load(&mut shader, at, output.col + col, vertex),
                };
                let name = if output.comp == 9 { "storeOutput.f32" } else { "storeOutput.i32" };
                let args = [shader.m.i32(id as u32), shader.m.i32(0), shader.m.i8(col), value];
                shader.op(b, name, Attr::NoUnwind, shader.t.void, 5, &args);
            }
        }
        shader.op(b, "emitStream", Attr::NoUnwind, shader.t.void, 97, &[stream]);
    }
    shader.m.terminate(b, Term::Ret);
    Ok(shader.finish())
}

fn load(s: &mut Shader, id: usize, col: u8, vertex: u32) -> V {
    let (name, ty) = if s.inputs[id].comp == 9 {
        ("loadInput.f32", s.t.f32)
    } else {
        ("loadInput.i32", s.t.i32)
    };
    let args = [s.m.i32(id as u32), s.m.i32(0), s.m.i8(col), s.m.i32(vertex)];
    s.op(s.entry, name, Attr::ReadNone, ty, 4, &args)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn element(name: &str, kind: u8, comp: u8, row: u32, cols: u8, interp: u8) -> SigElement {
        SigElement {
            name: name.into(), index: 0, kind, comp, interp, row: Some(row), col: 0,
            cols, usage: 0, half: false,
        }
    }

    #[test]
    fn triangle_bridge_adds_weights_and_per_vertex_corners() {
        let vs = vec![
            element("SV_Position", 3, 9, 0, 4, 4),
            element("TEXCOORD", 0, 9, 1, 4, 2),
        ];
        let ps = vec![
            element("TEXCOORD", 0, 9, 1, 4, 1),
            element("VICTORYBARY", 0, 9, 2, 3, 2),
            element("VICTORYV1_TEXCOORD", 0, 9, 3, 4, 1),
            element("VICTORYV2_TEXCOORD", 0, 9, 4, 4, 1),
        ];
        let gs = build(vs, &ps).unwrap();
        let c = Container::parse(&gs).unwrap();
        assert_eq!(c.part(FourCC::DXIL).unwrap().data[..4], [0x66, 0, 2, 0]);
        let output = super::signature(&gs, FourCC::OSG1).unwrap();
        assert!(output.iter().any(|e| e.name == "VICTORYBARY" && e.cols == 3));
        for k in 1..=2 {
            assert!(output.iter().any(|e| e.name == format!("VICTORYV{k}_TEXCOORD")));
        }
        assert!(output.iter().any(|e| e.kind == 3));
        #[cfg(windows)]
        match super::super::validator::Validator::load(
            super::super::validator::Validator::default_path().as_deref(),
        ) {
            Ok(mut v) => v.validate(&mut gs.clone()).unwrap(),
            Err(error) => assert!(
                std::env::var_os("GITHUB_ACTIONS").is_none(),
                "P032 Windows CI requires a DXIL validator: {error}"
            ),
        }
    }

    #[test]
    fn triangle_bridge_refuses_missing_or_incompatible_vertex_outputs() {
        let position = element("SV_Position", 3, 9, 0, 4, 4);
        let coord = element("TEXCOORD", 0, 9, 1, 4, 2);
        let bary = element("VICTORYBARY", 0, 9, 2, 3, 2);
        assert!(build(vec![coord.clone()], std::slice::from_ref(&bary)).is_err());
        assert!(build(vec![position.clone()], &[coord.clone(), bary.clone()]).is_err());
        let mut bad = coord;
        bad.comp = 5;
        assert!(build(vec![position, bad], &[element("TEXCOORD", 0, 9, 1, 4, 2), bary]).is_err());
    }
}
