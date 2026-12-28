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
