package d4proc

import "core:encoding/endian"
import "core:strings"
import "core:testing"
import "../diag"
import "../geom"

// The fixture is an area with one triangle, a door, a shadow volume, a portal and a node.

Bytes :: [dynamic]u8

be :: proc(b: ^Bytes, values: ..int) {
	for v in values {
		raw: [4]u8
		_ = endian.put_i32(raw[:], .Big, i32(v))
		append(b, ..raw[:])
	}
}

le_f32 :: proc(b: ^Bytes, values: ..f64) {
	for v in values {
		raw: [4]u8
		_ = endian.put_f32(raw[:], .Little, f32(v))
		append(b, ..raw[:])
	}
}

word :: proc(b: ^Bytes, v: int) {
	raw: [2]u8
	_ = endian.put_u16(raw[:], .Big, u16(v))
	append(b, ..raw[:])
}

name :: proc(b: ^Bytes, s: string) {
	raw: [4]u8
	_ = endian.put_i32(raw[:], .Little, i32(len(s)))
	append(b, ..raw[:])
	append(b, ..transmute([]u8)s)
}

model :: proc(b: ^Bytes, title: string, index := 2) {
	name(b, "shadowmodel")
	name(b, title)
	be(b, MESH_SIGNATURE, 0, 0, 1)
	be(b, 0)
	name(b, "textures/base_wall/a")
	append(b, 1)
	for _ in 0 ..< 7 {
		be(b, 0)
	}
	append(b, 0, 1, 0, 0)
	be(b, 3, 3)
	for p in ([][3]f64{{0, 0, 0}, {0, 64, 0}, {64, 0, 0}}) {
		le_f32(b, p.x, p.y, p.z)
		// 1.0 and 0.5 as half floats.
		word(b, 0x3C00)
		word(b, 0x3800)
		append(b, 128, 128, 255, 0, 255, 128, 128, 255, 1, 2, 3, 4, 0, 0, 0, 0)
	}
	be(b, 0)
	be(b, 3)
	word(b, 0)
	word(b, 1)
	word(b, index)
	be(b, 0, 0, 0, 0)
	append(b, 0)
	be(b, 0, 0, 0)
	for _ in 0 ..< 9 {
		be(b, 0)
	}
	name(b, title)
	append(b, 1, 0, 0, 0, 0, 0, 1, 1, 1)
}

build :: proc(index := 2, area := 1) -> []u8 {
	b: Bytes
	be(&b, SIGNATURE, 5)
	name(&b, "maps/game/x.map")
	be(&b, 0, 0)
	model(&b, "_area0", index)
	model(&b, "door_1")
	model(&b, "_prelight_light_1")
	name(&b, "interAreaPortals")
	be(&b, 2, 1, 3, 0, area)
	for _ in 0 ..< 9 {
		be(&b, 0)
	}
	name(&b, "nodes")
	be(&b, 1, 0, 0, 0, 0, -1, -2)
	return b[:]
}

@(test)
test_the_drawing_is_read_whole :: proc(t: ^testing.T) {
	f, reason := read(build())
	testing.expect_value(t, reason, "")
	testing.expect_value(t, len(f.models), 3)
	testing.expect_value(t, len(f.portals), 1)
	testing.expect_value(t, f.nodes, 1)

	doc, d := import_document(build(), "x.bproc")
	testing.expect(t, !diag.has_errors(&d))
	testing.expect_value(t, len(doc.world.meshes), 1)
	testing.expect_value(t, len(doc.entities), 1)
	m := doc.meshes[doc.world.meshes[0]]
	testing.expect_value(t, m.vertices[0].st, [2]f64{1, 0.5})
	testing.expect_value(t, m.vertices[0].color, [4]u8{1, 2, 3, 4})
	p :: proc(m: $M, k: int) -> geom.Vec3 {
		return m.vertices[m.indices[k]].position
	}
	n := geom.cross(geom.sub(p(m, 1), p(m, 0)), geom.sub(p(m, 2), p(m, 0)))
	testing.expect(t, n.z > 0, "triangles are counter-clockwise from the front")
}

@(test)
test_wrong_files_are_refused :: proc(t: ^testing.T) {
	_, index := read(build(index = 3))
	testing.expect(t, strings.contains(index, "index points past"))
	_, portal := read(build(area = 2))
	testing.expect(t, strings.contains(portal, "portal joins"))
	data := build()
	for size in ([]int{0, 7, 60, len(data) / 2, len(data) - 1}) {
		_, reason := read(data[:size])
		testing.expectf(t, reason != "", "%d bytes were accepted", size)
	}
}

@(test)
test_half_floats :: proc(t: ^testing.T) {
	testing.expect_value(t, half(0x3C00), 1)
	testing.expect_value(t, half(0xC000), -2)
	testing.expect_value(t, half(0x3555), 0.333251953125)
	testing.expect_value(t, half(0), 0)
}
