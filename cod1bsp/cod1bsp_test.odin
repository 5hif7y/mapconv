package cod1bsp

import "core:encoding/endian"
import "core:strings"
import "core:testing"
import "../diag"
import "../geom"
import "../ir"

// The fixture is a 64-unit cube with one cut corner whose top is drawn, a curve, a
// collision triangle that two leaves list, and a drawn triangle on nothing.

Bytes :: [dynamic]u8

put_i32 :: proc(b: ^Bytes, values: ..int) {
	for v in values {
		raw: [4]u8
		_ = endian.put_i32(raw[:], .Little, i32(v))
		append(b, ..raw[:])
	}
}

put_i16 :: proc(b: ^Bytes, values: ..int) {
	for v in values {
		raw: [2]u8
		_ = endian.put_i16(raw[:], .Little, i16(v))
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

ENTITIES :: "{\n\"classname\" \"worldspawn\"\n\"sunlight\" \"1.5\"\n}\n{\n\"classname\" \"light\"\n\"origin\" \"8 8 8\"\n}\n"
SLOPE :: 0.7071067811865476

put_vertex :: proc(b: ^Bytes, p: [3]f64, s, t: f64) {
	put_f32(b, p.x, p.y, p.z, s, t, 0, 0, 0, 0, 1)
	append(b, 255, 255, 255, 255)
}

build :: proc() -> []u8 {
	lumps: [Lump]Bytes
	put_text(&lumps[.Entities], ENTITIES, len(ENTITIES) + 1)
	// The detail brush and its drawing name different records of one material.
	for contents in ([]int{0x8000001, 1}) {
		put_text(&lumps[.Materials], "textures/base/wall", 64)
		put_i32(&lumps[.Materials], 0xd00000, contents)
	}
	put_f32(&lumps[.Planes], SLOPE, 0, SLOPE, 80)
	for d in ([]f64{0, 64, 0, 64, 0, 64}) {
		put_f32(&lumps[.Brush_Sides], d)
		put_i32(&lumps[.Brush_Sides], 0)
	}
	put_i32(&lumps[.Brush_Sides], 0, 0)
	put_i16(&lumps[.Brushes], 7, 0)

	// Clockwise from above: the top of the cube, then a triangle in the air.
	for p in ([][3]f64{{0, 0, 64}, {0, 64, 64}, {40, 64, 64}, {40, 0, 64}, {200, 0, 0}, {200, 64, 0}, {264, 0, 0}}) {
		put_vertex(&lumps[.Vertices], p, p.x / 32, p.y / 64)
	}
	put_i16(&lumps[.Indices], 0, 1, 2, 0, 2, 3, 4, 5, 6)
	put_i16(&lumps[.Surfaces], 1, -1)
	put_i32(&lumps[.Surfaces], 0)
	put_i16(&lumps[.Surfaces], 7, 9)
	put_i32(&lumps[.Surfaces], 0)

	put_i16(&lumps[.Collision], 0, 0, 3, 3)
	put_i32(&lumps[.Collision], 4, 0)
	put_i16(&lumps[.Collision], 1, 1, 3, 3)
	put_i32(&lumps[.Collision], 9, 0)
	for y in 0 ..< 3 {
		for x in 0 ..< 3 {
			put_f32(&lumps[.Collision_Vertices], 300 + f64(x) * 16, f64(y) * 16, x == 1 ? 32 : 0)
		}
	}
	put_f32(&lumps[.Collision_Vertices], 200, 0, 0, 200, 64, 0, 264, 0, 0)
	put_i16(&lumps[.Collision_Indices], 0, 1, 2)
	put_i32(&lumps[.Leaf_Collision], 0, 1, 1)
	put_f32(&lumps[.Models], 0, 0, 0, 340, 64, 64)
	put_i32(&lumps[.Models], 0, 1, 0, 3, 0, 1)

	out: Bytes
	put_text(&out, "IBSP", 4)
	put_i32(&out, VERSION)
	position := HEADER_BYTES
	for lump in lumps {
		put_i32(&out, len(lump), position)
		position += (len(lump) + 3) / 4 * 4
	}
	for lump in lumps {
		append(&out, ..lump[:])
		for len(out) % 4 != 0 {
			append(&out, 0)
		}
	}
	return out[:]
}

@(test)
test_every_byte_is_audited :: proc(t: ^testing.T) {
	data := build()
	testing.expect(t, detect(data))
	a := audit(data)
	testing.expectf(t, len(a.refused) == 0, "%v", a.refused)
	testing.expect_value(t, a.interpreted, i64(len(data)))
}

@(test)
test_brushes_curves_and_triangles_come_apart :: proc(t: ^testing.T) {
	doc, d := import_document(build(), "cube.bsp")
	testing.expect(t, !diag.has_errors(&d))
	testing.expect_value(t, len(doc.brushes), 1)
	cube := doc.brushes[0]
	testing.expect(t, cube.detail)
	testing.expect_value(t, len(cube.faces), 7)
	testing.expect(t, geom.approx_equal(cube.faces[0].plane.normal, {-1, 0, 0}) && cube.faces[0].plane.dist == 0)
	hidden := 0
	for &face, i in cube.faces {
		testing.expect_value(t, face.material, "base/wall")
		_, unseen := ir.find_property(face.props[:], "map.hidden")
		hidden += unseen ? 1 : 0
		if i == 5 {
			testing.expect(t, !unseen, "the top is drawn")
			s, v := ir.texel_at(face.uv, {16, 48, 64})
			testing.expect(t, abs(s - 0.5) < 1e-6 && abs(v - 0.75) < 1e-6)
		}
	}
	testing.expect_value(t, hidden, 6)

	testing.expect_value(t, len(doc.patches), 1)
	testing.expect_value(t, doc.patches[0].points[4].position, geom.Vec3{316, 16, 32})

	// One drawn and one collision triangle, although two leaves list the second.
	testing.expect_value(t, len(doc.meshes), 2)
	for mesh in doc.meshes {
		testing.expect_value(t, len(mesh.indices), 3)
		p :: proc(m: ir.Mesh, k: int) -> geom.Vec3 {
			return m.vertices[m.indices[k]].position
		}
		n := geom.cross(geom.sub(p(mesh, 1), p(mesh, 0)), geom.sub(p(mesh, 2), p(mesh, 0)))
		testing.expect(t, n.z > 0, "triangles are counter-clockwise from the front")
	}
}

@(test)
test_a_wrong_record_is_refused_by_its_lump :: proc(t: ^testing.T) {
	poke :: proc(lump: Lump, record, field: int, value: int) -> string {
		data := build()
		f, _ := open(data)
		_ = endian.put_i32(data[at(&f, lump, record) + field:], .Little, i32(value))
		a := audit(data)
		return len(a.refused) > 0 ? a.refused[0] : ""
	}
	testing.expect(t, strings.has_prefix(poke(.Planes, 0, 0, 0x40000000), "Planes 0"))
	testing.expect(t, strings.has_prefix(poke(.Brush_Sides, 2, 4, 9), "Brush_Sides 2"))
	testing.expect(t, strings.has_prefix(poke(.Brush_Sides, 6, 0, 9), "Brush_Sides 6"))
	testing.expect(t, strings.contains(poke(.Brush_Sides, 1, 0, 0xc2c80000), "inside out"))
	testing.expect(t, strings.has_prefix(poke(.Surfaces, 0, 4, 3), "Surfaces 0"))
	testing.expect(t, strings.has_prefix(poke(.Leaf_Collision, 1, 0, 2), "Leaf_Collision 1"))
	testing.expect(t, strings.has_prefix(poke(.Collision, 1, 8, 8), "Collision 1"))
	testing.expect(t, strings.has_prefix(poke(.Models, 0, 40, 5), "Models 0"))
}

@(test)
test_truncated_files_are_refused :: proc(t: ^testing.T) {
	data := build()
	for size in ([]int{0, 7, 100, len(data) / 2}) {
		_, d := import_document(data[:size], "cut.bsp")
		testing.expectf(t, diag.has_errors(&d), "%d bytes were accepted", size)
	}
}
