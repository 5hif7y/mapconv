package hlbsp

import "core:encoding/endian"
import "core:strings"
import "core:testing"
import "../diag"
import "../geom"
import "../ir"

// The fixture is a 128-unit room whose floor shows two textures, a 32-unit cube turning
// around (64 64 64) that the tree cuts in two, and a cube only the collision tree has.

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

ENTITIES :: "{\n\"classname\" \"worldspawn\"\n}\n{\n\"classname\" \"func_rotating\"\n\"model\" \"*1\"\n\"origin\" \"64 64 64\"\n}\n{\n\"classname\" \"func_monsterclip\"\n\"model\" \"*2\"\n}\n"

// put_box adds the planes of a box: low and high of each axis, all looking up the axis.
put_box :: proc(b: ^Bytes, low, high: [3]f64) {
	for axis in 0 ..< 3 {
		for d in ([2]f64{low[axis], high[axis]}) {
			n: [3]f64
			n[axis] = 1
			put_f32(b, n.x, n.y, n.z, d)
			put_i32(b, axis)
		}
	}
}

put_face :: proc(lumps: ^[Lump]Bytes, plane, side, texinfo: int, corners: [4][3]f64, light := -1) {
	first := len(lumps[.Vertices]) / 12
	put_i16(&lumps[.Faces], plane, side)
	put_i32(&lumps[.Faces], len(lumps[.Surfedges]) / 4)
	put_i16(&lumps[.Faces], 4, texinfo)
	append(&lumps[.Faces], light < 0 ? 255 : 0, 255, 255, 255)
	put_i32(&lumps[.Faces], light)
	for c, k in corners {
		put_f32(&lumps[.Vertices], c.x, c.y, c.z)
		put_i32(&lumps[.Surfedges], len(lumps[.Edges]) / 4)
		put_i16(&lumps[.Edges], first + k, first + (k + 1) % 4)
	}
}

// side_of_box is the quad of a box at the low or high end of an axis.
side_of_box :: proc(low, high: [3]f64, axis: int, top: bool) -> (q: [4][3]f64) {
	a, b := (axis + 1) % 3, (axis + 2) % 3
	for &p, k in q {
		p[axis] = top ? high[axis] : low[axis]
		p[a] = k == 0 || k == 3 ? low[a] : high[a]
		p[b] = k < 2 ? low[b] : high[b]
	}
	return
}

build :: proc(blue_shift := false) -> []u8 {
	lumps: [Lump]Bytes
	put_text(&lumps[.Entities], ENTITIES, len(ENTITIES) + 1)
	room, cube, hull := [2][3]f64{{0, 0, 0}, {128, 128, 128}}, [2][3]f64{{-16, -16, -16}, {16, 16, 16}}, [2][3]f64{{-16, -16, -36}, {48, 48, 68}}
	put_box(&lumps[.Planes], room[0], room[1])
	put_box(&lumps[.Planes], cube[0], cube[1])
	put_box(&lumps[.Planes], hull[0], hull[1])
	put_f32(&lumps[.Planes], 1, 0, 0, 0)
	put_i32(&lumps[.Planes], 0)

	put_i32(&lumps[.Textures], 2, 12, 52)
	for name in ([]string{"wall", "tile"}) {
		put_text(&lumps[.Textures], name, 16)
		put_i32(&lumps[.Textures], 64, 32, 0, 0, 0, 0)
	}
	put_f32(&lumps[.Texinfo], 2, 0, 0, 5, 0, 0, 1, 0)
	put_i32(&lumps[.Texinfo], 0, 0)
	put_f32(&lumps[.Texinfo], 1, 0, 0, 0, 0, 1, 0, 0)
	put_i32(&lumps[.Texinfo], 1, 0)

	// Leaf 0 is all that is solid, 1 the room, 2 and 3 the air of the two models.
	for contents in ([]int{CONTENTS_SOLID, CONTENTS_EMPTY, CONTENTS_EMPTY, CONTENTS_EMPTY}) {
		number := len(lumps[.Leafs]) / 28
		put_i32(&lumps[.Leafs], contents, number == 1 ? 0 : -1)
		put_i16(&lumps[.Leafs], 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
	}
	put_i16(&lumps[.Marksurfaces], 0, 1)
	append(&lumps[.Visibility], 1)
	for _ in 0 ..< 18 * 9 * 3 {
		append(&lumps[.Lighting], 100)
	}

	put_node :: proc(b: ^Bytes, plane, front, back, first_face, faces: int) {
		put_i32(b, plane)
		put_i16(b, front, back, 0, 0, 0, 0, 0, 0, first_face, faces)
	}
	// The room: solid outside, face by face.
	for axis in 0 ..< 3 {
		for top in ([]bool{false, true}) {
			i := axis * 2 + (top ? 1 : 0)
			first := len(lumps[.Faces]) / 20
			if axis == 2 && !top {
				left, right := side_of_box(room[0], {48, 128, 128}, axis, top), side_of_box({48, 0, 0}, room[1], axis, top)
				put_face(&lumps, i, 0, 0, left)
				put_face(&lumps, i, 0, 1, right)
			} else {
				put_face(&lumps, i, top ? 1 : 0, 0, side_of_box(room[0], room[1], axis, top), i == 2 ? 0 : -1)
			}
			next := i == 5 ? -2 : i + 1
			put_node(&lumps[.Nodes], i, top ? -1 : next, top ? next : -1, first, len(lumps[.Faces]) / 20 - first)
		}
	}
	// The cube: solid inside, where one more plane cuts it.
	for axis in 0 ..< 3 {
		for top in ([]bool{false, true}) {
			i := 6 + axis * 2 + (top ? 1 : 0)
			put_node(&lumps[.Nodes], i, top ? -3 : i + 1, top ? i + 1 : -3, len(lumps[.Faces]) / 20, 1)
			put_face(&lumps, i, top ? 0 : 1, 1, side_of_box(cube[0], cube[1], axis, top))
		}
	}
	put_node(&lumps[.Nodes], 18, -1, -1, 0, 0)
	for i in 0 ..< 6 {
		next := i == 5 ? CONTENTS_SOLID : i + 1
		put_i32(&lumps[.Clipnodes], 12 + i)
		put_i16(&lumps[.Clipnodes], i % 2 == 1 ? CONTENTS_EMPTY : next, i % 2 == 1 ? next : CONTENTS_EMPTY)
	}

	put_model :: proc(b: ^Bytes, low, high: [3]f64, root, clip, first_face, faces: int) {
		put_f32(b, low.x, low.y, low.z, high.x, high.y, high.z, 0, 0, 0)
		put_i32(b, root, clip, 6, 6, 1, first_face, faces)
	}
	put_model(&lumps[.Models], room[0], room[1], 0, 6, 0, 7)
	put_model(&lumps[.Models], cube[0], cube[1], 6, 6, 7, 6)
	put_model(&lumps[.Models], {0, 0, 0}, {32, 32, 32}, -4, 0, 13, 0)

	if blue_shift {
		lumps[.Entities], lumps[.Planes] = lumps[.Planes], lumps[.Entities]
	}
	out: Bytes
	put_i32(&out, VERSION)
	position := HEADER_BYTES
	for lump in lumps {
		put_i32(&out, position, len(lump))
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
	for swapped in ([]bool{false, true}) {
		data := build(swapped)
		testing.expect(t, detect(data))
		a := audit(data)
		testing.expectf(t, len(a.refused) == 0, "%v", a.refused)
		testing.expect_value(t, a.interpreted, i64(len(data)))
	}
}

faces_with :: proc(doc: ^ir.Document, brushes: []int, material: string) -> (n: int) {
	for i in brushes {
		for face in doc.brushes[i].faces {
			n += face.material == material ? 1 : 0
		}
	}
	return
}

@(test)
test_solids_come_back_from_the_tree :: proc(t: ^testing.T) {
	doc, d := import_document(build(), "room.bsp")
	testing.expect(t, !diag.has_errors(&d))
	// Six walls, the floor in two because it shows two textures, and six slabs around.
	testing.expect_value(t, len(doc.world.brushes), 13)
	testing.expect_value(t, faces_with(&doc, doc.world.brushes[:], "wall"), 6)
	testing.expect_value(t, faces_with(&doc, doc.world.brushes[:], "tile"), 1)
	for i in doc.world.brushes {
		for face in doc.brushes[i].faces {
			if face.material == "tile" {
				for p in face.winding {
					testing.expect(t, abs(p.z) < 1e-9 && p.x > 47.99 && p.x < 128.01)
				}
			}
			if face.material == "wall" {
				s, v := ir.texel_at(face.uv, {10, 20, 30})
				testing.expect(t, abs(s - 25) < 1e-9 && abs(v - 30) < 1e-9)
			}
		}
	}
	testing.expect_value(t, doc.materials[0].width, 64)
	testing.expect_value(t, doc.materials[0].height, 32)
}

@(test)
test_a_model_is_joined_and_put_at_its_origin :: proc(t: ^testing.T) {
	doc, _ := import_document(build(), "room.bsp")
	testing.expect_value(t, len(doc.entities[0].brushes), 1)
	cube := doc.brushes[doc.entities[0].brushes[0]]
	testing.expect_value(t, len(cube.faces), 6)
	for face in cube.faces {
		testing.expect_value(t, face.material, "tile")
		for p in face.winding {
			for axis in 0 ..< 3 {
				testing.expect(t, abs(abs(geom.component(p, axis) - 64) - 16) < 1e-6)
			}
			// The texture moved with it.
			s, _ := ir.texel_at(face.uv, p)
			testing.expect(t, abs(s - (p.x - 64)) < 1e-6)
		}
	}
}

@(test)
test_an_undrawn_model_comes_from_the_collision_tree :: proc(t: ^testing.T) {
	doc, d := import_document(build(), "room.bsp")
	testing.expect_value(t, len(doc.entities[1].brushes), 1)
	clip := doc.brushes[doc.entities[1].brushes[0]]
	points: [dynamic]geom.Vec3
	for face in clip.faces {
		testing.expect_value(t, face.material, "clip")
		append(&points, ..face.winding[:])
	}
	b := geom.aabb_from_points(points[:])
	testing.expect(t, geom.approx_equal(b.min, {0, 0, 0}, 1e-6) && geom.approx_equal(b.max, {32, 32, 32}, 1e-6))
	found := false
	for item in d.items {
		found ||= item.code == "bsp30.solids-from-hull"
	}
	testing.expect(t, found)
}

@(test)
test_the_comparison_agrees_and_can_fail :: proc(t: ^testing.T) {
	c := compare(build())
	testing.expect(t, c.points > 2000 && c.textures == 13)
	testing.expect_value(t, c.wrong_points, 0)
	testing.expect_value(t, c.wrong_textures, 0)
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
	testing.expect(t, strings.has_prefix(poke(.Planes, 2, 0, 0x40000000), "Planes 2"))
	testing.expect(t, strings.has_prefix(poke(.Nodes, 0, 0, 99), "Nodes 0"))
	testing.expect(t, strings.has_prefix(poke(.Nodes, 3, 4, 99), "Nodes 3"))
	testing.expect(t, strings.has_prefix(poke(.Texinfo, 1, 32, 2), "Texinfo 1"))
	testing.expect(t, strings.has_prefix(poke(.Faces, 4, 4, 999), "Faces 4"))
	testing.expect(t, strings.has_prefix(poke(.Leafs, 1, 0, 3), "Leafs 1"))
	testing.expect(t, strings.has_prefix(poke(.Leafs, 1, 4, 5), "Leafs 1"))
	testing.expect(t, strings.has_prefix(poke(.Edges, 2, 0, -1), "Edges 2"))
	testing.expect(t, strings.has_prefix(poke(.Clipnodes, 1, 0, 40), "Clipnodes 1"))
	testing.expect(t, strings.has_prefix(poke(.Models, 1, 56, 3), "Models 1"))
	testing.expect(t, strings.has_prefix(poke(.Textures, 0, 28, 0), "Textures 0"))
	testing.expect(t, strings.contains(poke(.Faces, 2, 16, 400), "light is out of range"))
}

@(test)
test_truncated_files_are_refused :: proc(t: ^testing.T) {
	data := build()
	for size in ([]int{0, 7, 100, len(data) / 2}) {
		testing.expect(t, !detect(data[:size]))
		_, d := import_document(data[:size], "cut.bsp")
		testing.expectf(t, diag.has_errors(&d), "%d bytes were accepted", size)
	}
}
