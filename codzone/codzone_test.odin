package codzone

import "core:testing"
import "../diag"
import "../geom"
import "../ir"

@(private = "file")
u32_to :: proc(b: ^[dynamic]u8, values: ..u32) {
	for v in values {
		append(b, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
	}
}

@(private = "file")
f32_to :: proc(b: ^[dynamic]u8, values: ..f32) {
	for v in values {
		u32_to(b, transmute(u32)v)
	}
}

@(private = "file")
u16_to :: proc(b: ^[dynamic]u8, values: ..int) {
	for v in values {
		append(b, u8(v), u8(v >> 8))
	}
}

// level is an inflated zone: some of another record, the planes, more of others, and a
// collision world of two solids, one with its corner cut and the other of a door, and two
// triangles that two trees share. Everything is made up here.
@(private = "file")
level :: proc() -> []u8 {
	PLANES, SIDES, LEAF_BRUSHES :: 0x40001001, 0x40002001, 0x40003001
	TEXT :: "{\n\"classname\" \"worldspawn\"\n}\n{\n\"classname\" \"script_brushmodel\"\n\"model\" \"*1\"\n\"origin\" \"100 0 0\"\n}\n\x00"
	b := make([dynamic]u8)
	for i in 0 ..< 77 {
		append(&b, u8(i * 37))
	}
	r :: 0.70710678
	f32_to(&b, 1, 0, 0, 5); append(&b, 0, 0, 0, 0)
	f32_to(&b, r, r, 0, 60); append(&b, 3, 0, 0, 0)
	for i in 0 ..< 33 {
		append(&b, u8(255 - i))
	}
	IN :: u32(INLINE)
	u32_to(&b, 0x40000001, 0, 2, PLANES)
	u32_to(&b, 0, 0, 3, IN, 1, IN, 3, IN, 1, IN, 1, IN, 2, IN, 1, IN, 0, 0, 3, IN, 2, IN, IN) // to 104
	u32_to(&b, 0, 0, 1, IN, 2, IN, 2, IN, 2, IN, 0, 0, 0, 0, u32(INLINE_KEPT), 0)
	for len(b) < 77 + 40 + 33 + 284 {
		append(&b, 0)
	}
	name :: proc(b: ^[dynamic]u8, text: string, surface, contents: u32) {
		start := len(b)
		append(b, text)
		resize(b, start + 64)
		u32_to(b, surface, contents)
	}
	name(&b, "wall", 0, 1)
	name(&b, "clip_player", 0x440a0, 0x10000)
	name(&b, "sky_test", 0x34, 0x800)
	u32_to(&b, PLANES + 20, 0, 0) // the side
	append(&b, 1, 2, 3) // edges
	u32_to(&b, PLANES, 0) // node
	for i in 0 ..< 11 { u32_to(&b, 0) } // leaf
	u16_to(&b, 0) // leaf brushes: the first solid
	append(&b, 0, 0); u16_to(&b, 1); u32_to(&b, 0, LEAF_BRUSHES, 0, 0)
	append(&b, 0, 0); u16_to(&b, 1); u32_to(&b, 0, IN, 0, 0)
	u16_to(&b, 1) // the list the second node brings
	f32_to(&b, 0, 0, 0, 64, 0, 0, 0, 64, 0)
	u16_to(&b, 0, 2, 1, 0, 1, 2)
	u32_to(&b, 0) // walkable edges
	append(&b, 2, 0, 0, 0); u32_to(&b, 0, 0) // partition
	for i in 0 ..< 2 {
		f32_to(&b, 0, 0, 0, 1, 1, 1); u16_to(&b, 0, 0); u32_to(&b, 0)
	}
	for i in 0 ..< 2 { // models
		f32_to(&b, 0, 0, 0, 0, 0, 0, 0)
		u16_to(&b, 0, 0); u32_to(&b, 0, 0); f32_to(&b, 0, 0, 0, 0, 0, 0); u32_to(&b, u32(i), 0)
	}
	for i in 0 ..< 2 { // solids
		start := len(b)
		f32_to(&b, 0, 0, 0); u32_to(&b, i == 0 ? 0x8000001 : 0x10000); f32_to(&b, 64, 64, 64)
		u32_to(&b, i == 0 ? 1 : 0, i == 0 ? SIDES : 0)
		u16_to(&b, i, i, i, i, i, i == 0 ? 2 : i)
		resize(&b, start + 80)
	}
	u32_to(&b, 0x40000001, IN, u32(len(TEXT)))
	append(&b, TEXT)
	return b[:]
}

@(test)
test_the_level_is_found_and_read :: proc(t: ^testing.T) {
	w, reason := read(level(), &LAYOUTS[0])
	testing.expect_value(t, reason, "")
	doc := ir.init_document(.CoD_Zone, {})
	d := diag.init()
	build(&w, &doc, &d, "x.ff")
	testing.expect(t, !diag.has_errors(&d))
	testing.expect_value(t, len(doc.world.brushes), 1)
	corner := &doc.brushes[doc.world.brushes[0]]
	testing.expect_value(t, len(corner.faces), 7)
	testing.expect(t, corner.detail)
	testing.expect_value(t, corner.faces[0].material, "wall")
	testing.expect_value(t, corner.faces[5].material, "sky_test")
	testing.expect(t, doc.skies["sky_test"] && !doc.skies["wall"])
	testing.expect(t, abs(corner.faces[6].plane.dist - 60) < 1e-3)

	testing.expect_value(t, len(doc.entities), 1)
	door := doc.entities[0]
	testing.expect_value(t, len(door.brushes), 1)
	moved := &doc.brushes[door.brushes[0]]
	testing.expect_value(t, moved.faces[0].material, "common/clip_player")
	low := geom.aabb_from_points(moved.faces[0].winding[:])
	testing.expect_value(t, low.min.x, 100)

	// Two trees hold the same two triangles.
	testing.expect_value(t, len(doc.meshes), 1)
	testing.expect_value(t, len(doc.meshes[0].indices), 6)
}

@(test)
test_a_zone_without_a_level_says_so :: proc(t: ^testing.T) {
	whole := level()
	for cut in ([]int{0, 40, 200, len(whole) - 30}) {
		_, reason := read(whole[:cut], &LAYOUTS[0])
		testing.expectf(t, reason != "", "cut at %d", cut)
	}
	testing.expect(t, !detect(whole))
}

// drawn_level is the same level with what it draws: the side of the first solid at x = 0,
// a triangle in the air above it, and a surface of the door. The names are made up too.
@(private = "file")
drawn_level :: proc() -> []u8 {
	l := &DRAWING_COD4
	b := make([dynamic]u8)
	append(&b, 9, 9, 9)
	at := len(b)
	resize(&b, at + l.size)
	put :: proc(b: ^[dynamic]u8, o: int, v: u32) {
		b[o], b[o + 1], b[o + 2], b[o + 3] = u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24)
	}
	put(&b, at, 0x40000001)
	for o in l.inline {
		put(&b, at + o, INLINE)
	}
	put(&b, at + l.planes, 2)
	put(&b, at + l.index_count, 9)
	put(&b, at + l.surface_count, 5)
	put(&b, at + l.vertex_count, 9)
	put(&b, at + l.layer_bytes, 5)
	put(&b, at + l.model_count, 2)
	put(&b, at + l.material_count, 4)
	for axis in 0 ..< 3 {
		put(&b, at + l.mins + 4 * axis, transmute(u32)f32(-200))
		put(&b, at + l.maxs + 4 * axis, transmute(u32)f32(200))
	}
	append(&b, "level\x00")
	u16_to(&b, 0, 1, 2, 0, 1, 2, 0, 1, 2)
	append(&b, 77, 77) // cells, lights: something of unknown length
	for m in ([?][2]int{{2, 0}, {1, 2}}) { // models: two surfaces, one
		start := len(b)
		resize(&b, start + l.model_surfaces)
		u16_to(&b, m[0], m[1])
		resize(&b, start + l.model_size)
	}
	u32_to(&b, INLINE, 500, INLINE, 600, 0x40000100, 700, INLINE, 800) // the list of materials
	for name in ([?]string{"wc/wall\x00", "*1n_2(wc/clip_player:wc/moss)\x00"}) {
		start := len(b)
		resize(&b, start + l.material_size)
		put(&b, start, INLINE)
		b[start + l.texture_count] = 1
		put(&b, start + l.techniques, INLINE)
		append(&b, name)
		append(&b, 1, 2, 3)
	}
	{ // one of another zone
		start := len(b)
		resize(&b, start + l.material_size)
		put(&b, start, INLINE)
		append(&b, ",wc/elsewhere\x00")
	}
	corner :: proc(b: ^[dynamic]u8, x, y, z: f32) {
		f32_to(b, x, y, z, 1)
		append(b, 3, 2, 1, 255)
		f32_to(b, y / 32, -z / 64, 0, 0)
		append(b, 0, 127, 127, 63, 127, 127, 127, 63) // looks at -x
	}
	corner(&b, 0, 4, 60); corner(&b, 0, 4, 4); corner(&b, 0, 60, 4)
	corner(&b, 0, 4, 160); corner(&b, 0, 4, 104); corner(&b, 0, 60, 104)
	corner(&b, 0, 4, 60); corner(&b, 0, 4, 4); corner(&b, 0, 60, 4)
	append(&b, 5, 5, 5, 5, 5, 8, 8, 8)
	for number in 0 ..< 5 { // the last two are of no model
		i := min(number, 2)
		start := len(b)
		u32_to(&b, 0, u32(3 * i)); u16_to(&b, 3, 1)
		u32_to(&b, u32(3 * i), number == 3 ? 0x40000100 : 0x40005001 + 8 * u32(number < 2 ? 0 : number - 1))
		resize(&b, start + l.surface_size)
	}
	append(&b, ..level())
	return b[:]
}

@(test)
test_sides_take_the_texture_of_what_is_drawn_on_them :: proc(t: ^testing.T) {
	w, reason := read(drawn_level(), &LAYOUTS[0])
	testing.expect_value(t, reason, "")
	g, missing := find_drawing(&w)
	testing.expect_value(t, missing, "")
	testing.expect_value(t, g.materials[1], "*1n_2(wc/clip_player:wc/moss)")
	testing.expect_value(t, g.materials[2], "")
	testing.expect_value(t, surface(w.data, &g, 3).material, 2)
	testing.expect_value(t, surface(w.data, &g, 4).material, 3)
	testing.expect_value(t, g.materials[3], "wc/elsewhere")
	doc := ir.init_document(.CoD_Zone, {})
	d := diag.init()
	build(&w, &doc, &d, "x.ff")
	testing.expect(t, !diag.has_errors(&d))

	mapped := 0
	for face in doc.brushes[doc.world.brushes[0]].faces {
		if _, unseen := ir.find_property(face.props[:], "map.hidden"); unseen {
			continue
		}
		mapped += 1
		testing.expect(t, face.plane.normal.x < -0.99)
		u, v := ir.texel_at(face.uv, {0, 16, 32})
		testing.expect(t, abs(u - 0.5) < 1e-6 && abs(v + 0.5) < 1e-6)
	}
	testing.expect_value(t, mapped, 1)

	// The triangle in the air is a mesh. The one of the door is on the door.
	air := 0
	for mesh in doc.meshes {
		if mesh.role != .Drawn {
			continue
		}
		air += 1
		testing.expect_value(t, mesh.sections[0].material, "wall")
		testing.expect_value(t, mesh.vertices[0].color, [4]u8{1, 2, 3, 255})
		testing.expect(t, mesh.vertices[0].position.z > 100)
	}
	testing.expect_value(t, air, 1)
}

@(test)
test_names_of_drawn_materials :: proc(t: ^testing.T) {
	testing.expect_value(t, base_material("wc/brick"), "brick")
	testing.expect_value(t, base_material("*1n_2(wc/x:wc/y)"), "x")
	testing.expect_value(t, solid_material("*1n_2(wc/x:wc/y)"), "*1n_2")
	testing.expect_value(t, solid_material("wc/brick"), "brick")
}
