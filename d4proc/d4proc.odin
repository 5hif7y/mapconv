// Package d4proc reads the compiled drawing of a Doom 3 BFG map (.bproc): triangles by
// area, portals and the tree that finds an area. Entities, solids and curves are in the
// .map next to it. docs/formats/idtech4.md is the reference.
package d4proc

import "core:encoding/endian"
import "core:fmt"
import "core:math"
import "core:strings"
import "../bin"
import "../diag"
import "../geom"
import "../ir"
import "../quake"

SIGNATURE :: 0x50524F01
MESH_SIGNATURE :: 0x42524D6C

detect :: proc(data: []u8) -> bool {
	if len(data) < 8 {
		return false
	}
	v, _ := endian.get_u32(data, .Big)
	return v == SIGNATURE
}

// Reader walks the file; `failed` sticks once something does not fit.
Reader :: struct {
	data:   []u8,
	at:     int,
	failed: bool,
	reason: string,
}

fail :: proc(r: ^Reader, reason: string) {
	if !r.failed {
		r.failed = true
		r.reason = fmt.aprintf("byte %d: %s", r.at, reason)
	}
}

take :: proc(r: ^Reader, n: int) -> []u8 {
	if r.failed || n < 0 || n > len(r.data) - r.at {
		fail(r, "the file ends inside a record")
		return nil
	}
	r.at += n
	return r.data[r.at - n:r.at]
}

i32_be :: proc(r: ^Reader) -> int {
	b := take(r, 4)
	if b == nil {
		return 0
	}
	v, _ := endian.get_i32(b, .Big)
	return int(v)
}

// size reads a count and refuses one that cannot fit in what is left.
size :: proc(r: ^Reader, stride: int) -> int {
	n := i32_be(r)
	if n < 0 || n * stride > len(r.data) - r.at {
		fail(r, "a count is larger than the file")
		return 0
	}
	return n
}

// flag reads a truth value, which is one byte with 0 or 1.
flag :: proc(r: ^Reader) -> bool {
	b := take(r, 1)
	if b == nil {
		return false
	}
	if b[0] > 1 {
		fail(r, "a truth value is neither 0 nor 1")
	}
	return b[0] == 1
}

// text has a little-endian length, although the numbers around it are big-endian.
text :: proc(r: ^Reader) -> string {
	b := take(r, 4)
	if b == nil {
		return ""
	}
	return string(take(r, bin.int_at(b, 0)))
}

Surface :: struct {
	material: string,
	vertices: []u8, // 32 bytes each
	indices:  []u8, // big-endian u16
}

Model :: struct {
	name:     string,
	shadow:   bool,
	surfaces: [dynamic]Surface,
}

Portal :: struct {
	areas:  [2]int,
	points: []u8,
}

File :: struct {
	name:    string,
	models:  [dynamic]Model,
	areas:   int,
	portals: [dynamic]Portal,
	nodes:   int,
}

STRIDE :: 32

read_model :: proc(r: ^Reader) -> (m: Model) {
	m.name = text(r)
	m.shadow = strings.has_prefix(m.name, "_prelight_")
	if i32_be(r) != MESH_SIGNATURE {
		fail(r, "a model has another signature")
		return
	}
	take(r, 8)
	n := size(r, 5)
	for _ in 0 ..< n {
		if r.failed {
			return
		}
		take(r, 4)
		s := Surface{material = text(r)}
		if !flag(r) {
			append(&m.surfaces, s)
			continue
		}
		take(r, 24 + 4)
		for _ in 0 ..< 4 {
			flag(r)
		}
		vertices := size(r, 0)
		stored := size(r, STRIDE)
		if stored != 0 && stored != vertices {
			fail(r, "a surface stores part of its vertices")
		}
		s.vertices = take(r, stored * STRIDE)
		take(r, size(r, 16) * 16)
		indices := size(r, 2)
		if indices % 3 != 0 {
			fail(r, "the indices are not triangles")
		}
		s.indices = take(r, indices * 2)
		if silhouette := i32_be(r); silhouette != 0 {
			if silhouette != indices {
				fail(r, "the silhouette has another number of indices")
			}
			take(r, indices * 2)
		}
		take(r, size(r, 4) * 4)
		take(r, size(r, 8) * 8)
		take(r, size(r, 8) * 8)
		if flag(r) {
			take(r, vertices * 16)
		}
		take(r, 12)
		if stored > 0 {
			for k in 0 ..< indices {
				if index_at(&s, k) >= stored {
					fail(r, "an index points past its vertices")
					break
				}
			}
		}
		append(&m.surfaces, s)
	}
	take(r, 24 + 12)
	if repeated := text(r); repeated != m.name && !r.failed {
		fail(r, "a model repeats another name")
	}
	for _ in 0 ..< 9 {
		flag(r)
	}
	return
}

index_at :: proc(s: ^Surface, k: int) -> int {
	v, _ := endian.get_u16(s.indices[k * 2:], .Big)
	return int(v)
}

// half turns an IEEE half float into a number.
half :: proc(bits: u16) -> f64 {
	sign := bits & 0x8000 != 0 ? -1.0 : 1.0
	exponent, mantissa := int(bits >> 10 & 31), f64(bits & 1023)
	switch exponent {
	case 0:
		return sign * mantissa * math.pow(f64(2), f64(-24))
	case 31:
		return mantissa == 0 ? sign * math.INF_F64 : math.nan_f64()
	}
	return sign * (1 + mantissa / 1024) * math.pow(f64(2), f64(exponent - 15))
}

vertex :: proc(s: ^Surface, i: int) -> ir.Mesh_Vertex {
	b := s.vertices[i * STRIDE:][:STRIDE]
	p := bin.vec3_at(b, 0)
	u, _ := endian.get_u16(b[12:], .Big)
	v, _ := endian.get_u16(b[14:], .Big)
	out := ir.Mesh_Vertex {
		position = {p.x, p.y, p.z},
		normal   = {f64(b[16]) * 2 / 255 - 1, f64(b[17]) * 2 / 255 - 1, f64(b[18]) * 2 / 255 - 1},
		st       = {half(u), half(v)},
	}
	copy(out.color[:], b[24:28])
	return out
}

read :: proc(data: []u8, allocator := context.allocator) -> (f: File, reason: string) {
	context.allocator = allocator
	if !detect(data) {
		return f, "not a compiled Doom 3 BFG drawing"
	}
	r := Reader{data = data, at = 4}
	parts := i32_be(&r)
	f.name = text(&r)
	take(&r, 8)
	for _ in 0 ..< parts {
		if r.failed {
			break
		}
		kind := text(&r)
		switch strings.to_lower(kind, context.temp_allocator) {
		case "model", "shadowmodel":
			// The game's files call every one of them "shadowmodel"; the name tells.
			append(&f.models, read_model(&r))
		case "interareaportals":
			f.areas = i32_be(&r)
			portals := size(&r, 12)
			for _ in 0 ..< portals {
				points := size(&r, 0)
				p := Portal{areas = {i32_be(&r), i32_be(&r)}}
				p.points = take(&r, points * 12)
				if min(p.areas[0], p.areas[1]) < 0 || max(p.areas[0], p.areas[1]) >= f.areas {
					fail(&r, "a portal joins an area that does not exist")
				}
				append(&f.portals, p)
			}
		case "nodes":
			f.nodes = size(&r, 24)
			for _ in 0 ..< f.nodes {
				take(&r, 16)
				for _ in 0 ..< 2 {
					if child := i32_be(&r); child >= f.nodes || -1 - child >= max(f.areas, 1) {
						fail(&r, "a node has a child that does not exist")
					}
				}
			}
		case:
			fail(&r, "unknown part")
		}
	}
	if !r.failed && r.at != len(data) {
		fail(&r, "bytes after the last part")
	}
	return f, r.reason
}

is_area :: proc(name: string) -> bool {
	return strings.has_prefix(name, "_area")
}

import_document :: proc(data: []u8, source_path: string) -> (doc: ir.Document, d: diag.Diagnostics) {
	d = diag.init()
	doc = ir.init_document(.Doom3_PROC, quake.frame_of(.Doom3_MAP))
	doc.metadata.source_path = source_path
	doc.metadata.variant = "bproc/1"
	f, reason := read(data)
	if reason != "" {
		diag.err(&d, "bproc.unreadable", reason, source_path)
		return
	}
	materials: map[string]int
	defer delete(materials)
	shadows, moving := 0, 0
	for &m in f.models {
		if m.shadow {
			shadows += 1
			continue
		}
		mesh := ir.Mesh{id = m.name, role = .Drawn}
		for &s in m.surfaces {
			if len(s.indices) == 0 || len(s.vertices) == 0 {
				continue
			}
			base := u32(len(mesh.vertices))
			first := len(mesh.indices)
			for i in 0 ..< len(s.vertices) / STRIDE {
				append(&mesh.vertices, vertex(&s, i))
			}
			// Clockwise in the file, counter-clockwise in the IR.
			for k := 0; k + 2 < len(s.indices) / 2; k += 3 {
				append(&mesh.indices, base + u32(index_at(&s, k)), base + u32(index_at(&s, k + 2)), base + u32(index_at(&s, k + 1)))
			}
			append(&mesh.sections, ir.Mesh_Section{s.material, first, len(mesh.indices) - first})
			ir.add_material(&doc, &materials, s.material)
		}
		if len(mesh.indices) == 0 {
			continue
		}
		number := ir.add_mesh(&doc, mesh)
		if is_area(m.name) {
			append(&doc.world.meshes, number)
			continue
		}
		e := ir.make_entity(fmt.aprintf("%d", len(doc.entities) + 1), "func_static")
		ir.push_property(&e.props, "name", m.name, m.name)
		append(&e.meshes, number)
		ir.add_entity(&doc, e)
		moving += 1
	}
	diag.info(&d, "bproc.drawing-only", fmt.aprintf("%d area(s) as triangles; solids, curves, lights and entities are in the .map this file was compiled from", f.areas), source_path)
	if moving > 0 {
		diag.warn(&d, "bproc.unplaced-entities", fmt.aprintf("%d entity shape(s) are stored around their origin, which only the .map tells", moving), source_path)
	}
	if shadows > 0 {
		diag.info(&d, "bproc.shadows", fmt.aprintf("%d precomputed shadow volume(s) are not converted", shadows), source_path)
	}
	return
}
