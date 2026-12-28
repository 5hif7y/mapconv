package q3bsp

import "core:encoding/endian"
import "core:strings"
import "core:testing"
import "../diag"
import "../geom"
import "../ir"

// The fixture is one 64-unit cube with its six drawn faces, a brush entity that reuses
// the shape, a 3x3 patch and a triangle mesh, written in any of the four layouts.

Bytes :: [dynamic]u8

put_i32 :: proc(b: ^Bytes, values: ..int) {
	for v in values {
		raw: [4]u8
		_ = endian.put_i32(raw[:], .Little, i32(v))
		append(b, ..raw[:])
	}
}

put_f32 :: proc(b: ^Bytes, values: ..f64) {
	for v in values {
		raw: [4]u8
		_ = endian.put_f32(raw[:], .Little, f32(v))
		append(b, ..raw[:])
	}
}

put_text :: proc(b: ^Bytes, text: string, size: int) {
	append(b, ..transmute([]u8)text)
	for _ in len(text) ..< size {
		append(b, 0)
	}
}

ENTITIES :: "{\n\"classname\" \"worldspawn\"\n}\n{\n\"classname\" \"func_door\"\n\"model\" \"*1\"\n\"angle\" \"-1\"\n}\n{\n\"classname\" \"light\"\n\"origin\" \"8 8 8\"\n\"light\" \"300\"\n}\n"

// Side n has these outward normals: -X +X -Y +Y -Z +Z.
NORMALS := [6][3]f64{{-1, 0, 0}, {1, 0, 0}, {0, -1, 0}, {0, 1, 0}, {0, 0, -1}, {0, 0, 1}}
DISTS := [6]f64{0, 64, 0, 64, 0, 64}

put_vertex :: proc(b: ^Bytes, v: Variant, p: [3]f64, s, t: f64, n: [3]f64) {
	put_f32(b, p.x, p.y, p.z, s, t)
	for _ in 0 ..< (v == .RBSP_1 ? 8 : 2) {
		put_f32(b, 0)
	}
	put_f32(b, n.x, n.y, n.z)
	for _ in 0 ..< (v == .RBSP_1 ? 4 : 1) {
		append(b, 10, 20, 30, 255)
	}
}

put_surface :: proc(b: ^Bytes, v: Variant, shader, kind, first_vertex, vertices, first_index, indices, width, height: int) {
	start := len(b)
	put_i32(b, shader, -1, kind, first_vertex, vertices, first_index, indices)
	size := v == .RBSP_1 ? 148 : v == .FAKK_12 ? 108 : 104
	for len(b) - start < (v == .RBSP_1 ? 140 : 96) {
		append(b, 0)
	}
	put_i32(b, width, height)
	for len(b) - start < size {
		append(b, 0)
	}
}

build :: proc(v: Variant) -> []u8 {
	lumps: [Lump]Bytes
	put_text(&lumps[.Entities], ENTITIES, len(ENTITIES) + 1)
	for name in ([]string{"textures/base/wall", "textures/common/caulk"}) {
		put_text(&lumps[.Shaders], name, 64)
		put_i32(&lumps[.Shaders], 4, 0x8000001)
		if v == .FAKK_12 {
			put_i32(&lumps[.Shaders], 0)
		}
	}
	for n, i in NORMALS {
		put_f32(&lumps[.Planes], n.x, n.y, n.z, DISTS[i])
	}
	put_i32(&lumps[.Nodes], 1, -2, -2, 0, 0, 0, 64, 64, 64)
	put_i32(&lumps[.Leafs], 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
	put_i32(&lumps[.Leafs], 0, 0, 0, 0, 0, 64, 64, 64, 0, 1, 0, 1)
	put_i32(&lumps[.Leaf_Surfaces], 0)
	put_i32(&lumps[.Leaf_Brushes], 0)
	// Two brushes: the world's and the door's, both the same cube.
	for m in 0 ..< 2 {
		put_f32(&lumps[.Models], 0, 0, 0, 64, 64, 64)
		put_i32(&lumps[.Models], m == 0 ? 0 : 8, m == 0 ? 8 : 0, m, 1)
		put_i32(&lumps[.Brushes], m * 6, 6, 0)
		for side in 0 ..< 6 {
			put_i32(&lumps[.Brush_Sides], side, side == 4 ? 1 : 0)
			if v == .RBSP_1 {
				put_i32(&lumps[.Brush_Sides], 0)
			}
		}
	}
	// Six drawn faces: s and t run along two world axes, one repeat every 32 units.
	for n, side in NORMALS {
		axis := side / 2
		a, c := (axis + 1) % 3, (axis + 2) % 3
		first := count_of(&lumps[.Vertices], v)
		for corner in ([4][2]f64{{0, 0}, {64, 0}, {64, 64}, {0, 64}}) {
			p: [3]f64
			p[axis], p[a], p[c] = DISTS[side], corner[0], corner[1]
			put_vertex(&lumps[.Vertices], v, p, p[a] / 32 + 0.25, p[c] / 32, n)
		}
		put_surface(&lumps[.Surfaces], v, 0, 1, first, 4, len(lumps[.Indices]) / 4, 6, 0, 0)
		put_i32(&lumps[.Indices], 0, 2, 1, 0, 3, 2)
	}
	first := count_of(&lumps[.Vertices], v)
	for y in 0 ..< 3 {
		for x in 0 ..< 3 {
			put_vertex(&lumps[.Vertices], v, {f64(x) * 16, f64(y) * 16, x == 1 ? 80 : 64}, f64(x) / 2, f64(y) / 2, {0, 0, 1})
		}
	}
	put_surface(&lumps[.Surfaces], v, 0, 2, first, 9, 0, 0, 3, 3)
	first = count_of(&lumps[.Vertices], v)
	put_vertex(&lumps[.Vertices], v, {0, 0, 70}, 0, 0, {0, 0, 1})
	put_vertex(&lumps[.Vertices], v, {0, 8, 70}, 0, 1, {0, 0, 1})
	put_vertex(&lumps[.Vertices], v, {8, 0, 70}, 1, 0, {0, 0, 1})
	put_surface(&lumps[.Surfaces], v, 0, 3, first, 3, len(lumps[.Indices]) / 4, 3, 0, 0)
	put_i32(&lumps[.Indices], 0, 1, 2)

	if v == .RBSP_1 {
		for _ in 0 ..< 30 {
			append(&lumps[.Light_Grid], 0)
		}
		append(&lumps[.Light_Array], 0, 0, 0, 0, 0, 0, 0, 0)
	} else {
		for _ in 0 ..< (v == .FAKK_12 ? 8 : 32) {
			append(&lumps[.Light_Grid], 0)
		}
	}
	if v == .FAKK_12 {
		put_i32(&lumps[.Entity_Lights_Vis], -1, -1)
		for _ in 0 ..< 8 * 52 {
			append(&lumps[.Light_Defs], 0)
		}
	}

	out: Bytes
	order := IBSP_ORDER[:17]
	magic, version := "IBSP", 46
	#partial switch v {
	case .IBSP_47:
		version = 47
	case .RBSP_1:
		order, magic, version = IBSP_ORDER[:18], "RBSP", 1
	case .FAKK_12:
		order, magic, version = FAKK_ORDER[:], "FAKK", 12
	}
	put_text(&out, magic, 4)
	put_i32(&out, version)
	if v == .FAKK_12 {
		put_i32(&out, 1234)
	}
	position := len(out) + len(order) * 8
	for lump in order {
		put_i32(&out, len(lumps[lump]) == 0 ? 0 : position, len(lumps[lump]))
		position += (len(lumps[lump]) + 3) / 4 * 4
	}
	for lump in order {
		append(&out, ..lumps[lump][:])
		for len(out) % 4 != 0 {
			append(&out, 0)
		}
	}
	return out[:]
}

count_of :: proc(b: ^Bytes, v: Variant) -> int {
	return len(b) / (v == .RBSP_1 ? 80 : 44)
}

VARIANTS := [?]Variant{.IBSP_46, .IBSP_47, .RBSP_1, .FAKK_12}

@(test)
test_every_variant_is_audited_whole :: proc(t: ^testing.T) {
	for v in VARIANTS {
		data := build(v)
		testing.expect_value(t, detect(data), v)
		a := audit(data)
		testing.expectf(t, len(a.refused) == 0, "%v: %v", v, a.refused)
		testing.expect_value(t, a.interpreted, i64(len(data)))
	}
}

@(test)
test_import_keeps_brushes_curves_and_meshes_apart :: proc(t: ^testing.T) {
	for v in VARIANTS {
		doc, d := import_document(build(v), "cube.bsp")
		testing.expectf(t, !diag.has_errors(&d), "%v", v)
		testing.expect_value(t, len(doc.world.brushes), 1)
		testing.expect_value(t, len(doc.world.patches), 1)
		testing.expect_value(t, len(doc.world.meshes), 1)
		testing.expect_value(t, len(doc.entities), 2)
		door := doc.entities[0]
		testing.expect_value(t, door.class_name, "func_door")
		testing.expect_value(t, len(door.brushes), 1)
		testing.expect(t, door.angles == geom.Vec3{-90, 0, 0})
		_, has_model := ir.property_string(door.props[:], "model")
		testing.expect(t, !has_model, "*1 must not leave the compiled map")

		cube := &doc.brushes[doc.world.brushes[0]]
		testing.expect(t, cube.detail)
		testing.expect_value(t, len(cube.faces), 6)
		testing.expect_value(t, cube.faces[0].material, "base/wall")
		testing.expect_value(t, cube.faces[4].material, "common/caulk")
		for &face, i in cube.faces {
			testing.expect_value(t, len(face.winding), 4)
			if i == 4 {
				testing.expect(t, !face.uv.normalized, "the hidden side has no drawn surface")
				continue
			}
			axis := i / 2
			for corner in face.winding {
				s, s2 := ir.texel_at(face.uv, corner)
				a, c := geom.component(corner, (axis + 1) % 3), geom.component(corner, (axis + 2) % 3)
				testing.expectf(t, abs(s - (a / 32 + 0.25)) < 1e-6 && abs(s2 - c / 32) < 1e-6, "%v side %d texture", v, i)
			}
		}
		// The front of the mesh looks up.
		m := doc.meshes[0]
		p :: proc(m: ir.Mesh, k: int) -> geom.Vec3 {
			return m.vertices[m.indices[k]].position
		}
		n := geom.cross(geom.sub(p(m, 1), p(m, 0)), geom.sub(p(m, 2), p(m, 0)))
		testing.expect(t, n.z > 0, "triangles are counter-clockwise from the front")
	}
}

// A brush model without drawn surfaces keeps its shape and says its sides are unmapped.
@(test)
test_undrawn_sides_are_reported :: proc(t: ^testing.T) {
	_, d := import_document(build(.IBSP_46), "cube.bsp")
	found := false
	for item in d.items {
		if item.code == "bsp3.undrawn-sides" {
			found = strings.contains(item.message, "7 of 12")
		}
	}
	testing.expect(t, found)
}

@(test)
test_a_wrong_record_is_refused_by_its_lump :: proc(t: ^testing.T) {
	poke :: proc(lump: Lump, record, field: int, value: int) -> string {
		data := build(.IBSP_46)
		f, _ := open(data)
		_ = endian.put_i32(data[at(&f, lump, record) + field:], .Little, i32(value))
		a := audit(data)
		return len(a.refused) == 1 ? a.refused[0] : ""
	}
	testing.expect(t, strings.has_prefix(poke(.Nodes, 0, 0, 99), "Nodes 0"))
	testing.expect(t, strings.has_prefix(poke(.Nodes, 0, 4, -9), "Nodes 0"))
	testing.expect(t, strings.has_prefix(poke(.Leafs, 0, 36, 9), "Leafs 0"))
	testing.expect(t, strings.has_prefix(poke(.Leaf_Brushes, 0, 0, 2), "Leaf_Brushes 0"))
	testing.expect(t, strings.has_prefix(poke(.Models, 1, 24, 7), "Models 1"))
	testing.expect(t, strings.has_prefix(poke(.Brushes, 1, 8, 2), "Brushes 1"))
	testing.expect(t, strings.has_prefix(poke(.Brush_Sides, 3, 0, -1), "Brush_Sides 3"))
	testing.expect(t, strings.has_prefix(poke(.Planes, 2, 0, 0x40000000), "Planes 2"))
	testing.expect(t, strings.has_prefix(poke(.Vertices, 5, 0, 0x7f800000), "Vertices 5"))
	testing.expect(t, strings.has_prefix(poke(.Indices, 4, 0, 4), "Surfaces 0"))
	testing.expect(t, strings.has_prefix(poke(.Surfaces, 6, 96, 5), "Surfaces 6"))
	testing.expect(t, strings.has_prefix(poke(.Surfaces, 0, 8, 9), "Surfaces 0"))
}

@(test)
test_truncated_files_are_refused :: proc(t: ^testing.T) {
	data := build(.IBSP_46)
	for size in ([]int{0, 7, 100, len(data) / 2}) {
		_, d := import_document(data[:size], "cut.bsp")
		testing.expectf(t, diag.has_errors(&d), "%d bytes were accepted", size)
	}
}

// The compilers clear the detail flag. A solid listed in a leaf with a cluster was detail; one
// that made its leaf solid was not.
@(test)
test_detail_is_told_by_the_leaves :: proc(t: ^testing.T) {
	for v in VARIANTS {
		for cluster in ([]int{0, -1}) {
			data := build(v)
			f, reason := open(data)
			testing.expect_value(t, reason, "")
			for i in 0 ..< count(&f, .Shaders) {
				_ = endian.put_u32(data[at(&f, .Shaders, i) + 64:], .Little, 0) // no sky
				_ = endian.put_u32(data[at(&f, .Shaders, i) + 68:], .Little, 1)
			}
			_ = endian.put_i32(data[at(&f, .Leafs, 1):], .Little, i32(cluster))
			doc, _ := import_document(data, "cube.bsp")
			testing.expect_value(t, doc.brushes[doc.world.brushes[0]].detail, cluster == 0)
			testing.expect(t, !doc.brushes[doc.entities[0].brushes[0]].detail, "a door is no part of the world")
		}
	}
}
