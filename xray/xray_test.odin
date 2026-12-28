package xray

import "core:encoding/endian"
import "core:strings"
import "core:testing"
import "../diag"
import "../geom"
import "../ir"

// The fixture is a level with one triangle, a tree placed twice, a lamp, a collision
// triangle and one object.

Bytes :: [dynamic]u8

put_u32 :: proc(b: ^Bytes, values: ..int) {
	for v in values {
		raw: [4]u8
		_ = endian.put_u32(raw[:], .Little, u32(v))
		append(b, ..raw[:])
	}
}

put_u16 :: proc(b: ^Bytes, values: ..int) {
	for v in values {
		raw: [2]u8
		_ = endian.put_u16(raw[:], .Little, u16(v))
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

put_text :: proc(b: ^Bytes, text: string) {
	append(b, ..transmute([]u8)text)
	append(b, 0)
}

put_chunk :: proc(b: ^Bytes, id: int, content: []u8) {
	put_u32(b, id, len(content))
	append(b, ..content)
}

visual :: proc(kind, material, first_vertex, first_index: int, shift: f64, tree: bool) -> []u8 {
	header, geometry, windows, out: Bytes
	append(&header, 4, u8(kind))
	put_u16(&header, material)
	for _ in 0 ..< 10 {
		put_f32(&header, 0)
	}
	put_chunk(&out, VISUAL_HEADER, header[:])
	put_u32(&geometry, 0, first_vertex, 3, 0, first_index, 6)
	put_chunk(&out, VISUAL_GEOMETRY, geometry[:])
	// The whole shape is the second triangle of its indices.
	put_u32(&windows, 0, 0, 0, 0, 1, 3)
	put_u16(&windows, 1, 3)
	put_chunk(&out, VISUAL_WINDOWS, windows[:])
	if tree {
		place: Bytes
		put_f32(&place, 2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, shift, 5, 0, 1)
		for _ in 0 ..< 10 {
			put_f32(&place, 0)
		}
		put_chunk(&out, VISUAL_TREE, place[:])
	}
	return out[:]
}

level_file :: proc() -> []u8 {
	header, shaders, visuals, lights, out: Bytes
	put_u16(&header, LEVEL_VERSION, 0)
	put_chunk(&out, LEVEL_HEADER, header[:])
	put_u32(&shaders, 3)
	put_text(&shaders, "")
	put_text(&shaders, `default/ston\ston_wall,lmap#1_1,lmap#1_2`)
	put_text(&shaders, `trees/trees\bark`)
	put_chunk(&out, LEVEL_SHADERS, shaders[:])
	put_chunk(&visuals, 0, visual(0, 1, 0, 0, 0, false))
	put_chunk(&visuals, 1, visual(7, 2, 3, 0, 10, true))
	put_chunk(&visuals, 2, visual(7, 2, 3, 0, 20, true))
	put_chunk(&out, LEVEL_VISUALS, visuals[:])
	put_u32(&lights, 0, 1)
	put_f32(&lights, 1, 0.5, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 0, -1, 0, 12, 0, 0, 0, 0, 0, 0)
	put_chunk(&out, LEVEL_LIGHTS, lights[:])
	return out[:]
}

geometry_file :: proc() -> []u8 {
	header, vertices, indices, windows, out: Bytes
	put_u16(&header, LEVEL_VERSION, 0)
	put_chunk(&out, 1, header[:])
	put_u32(&vertices, 1)
	for element in ([][5]int{{0, 0, 2, 0, 0}, {0, 12, 4, 3, 0}, {0, 16, 6, 5, 0}, {255, 0, 17, 0, 0}}) {
		put_u16(&vertices, element[0], element[1])
		append(&vertices, u8(element[2]), 0, u8(element[3]), u8(element[4]))
	}
	put_u32(&vertices, 6)
	for i in 0 ..< 2 {
		for p in ([][3]f64{{0, 0, 0}, {0, 0, 1}, {1, 0, 0}}) {
			put_f32(&vertices, p.x, p.y, p.z)
			append(&vertices, 128, 255, 128, 0)
			put_u16(&vertices, 1024, 512)
		}
	}
	put_chunk(&out, GEOM_VERTICES, vertices[:])
	put_u32(&indices, 1, 6)
	put_u16(&indices, 0, 0, 0, 0, 1, 2)
	put_chunk(&out, GEOM_INDICES, indices[:])
	put_u32(&windows, 0)
	put_chunk(&out, GEOM_WINDOWS, windows[:])
	return out[:]
}

cform_file :: proc(vertex := 2) -> []u8 {
	b: Bytes
	put_u32(&b, CFORM_VERSION, 3, 1)
	put_f32(&b, 0, 0, 0, 1, 1, 1, 0, 0, 0, 0, 0, 1, 1, 0, 0)
	put_u32(&b, 0, 1, vertex, 7)
	return b[:]
}

spawn_file :: proc() -> []u8 {
	packet, b: Bytes
	put_u16(&packet, 1)
	put_text(&packet, "stalker")
	put_text(&packet, "esc_guard")
	append(&packet, 0, 0)
	put_f32(&packet, 1, 2, 3, 0, 1.5707963, 0)
	put_u16(&packet, 0, 1, 2, 3, 0)
	append(&packet, 9, 9, 9)
	put_chunk(&b, 4, packet[:])
	return b[:]
}

@(test)
test_the_four_files_are_audited :: proc(t: ^testing.T) {
	for pair in ([]struct {
			name: string,
			data: []u8,
			rest: int,
		}{{"level", level_file(), 0}, {"level.geom", geometry_file(), 0}, {"level.cform", cform_file(), 0}, {"level.spawn", spawn_file(), 3}}) {
		read, records, reason := audit(pair.name, pair.data)
		testing.expectf(t, reason == "", "%s: %s", pair.name, reason)
		testing.expect_value(t, len(pair.data) - read, pair.rest)
		testing.expect(t, records > 0)
	}
	_, _, reason := audit("level.cform", cform_file(3))
	testing.expect(t, strings.contains(reason, "does not exist"))
}

@(test)
test_a_tree_is_one_mesh_and_many_places :: proc(t: ^testing.T) {
	doc, d := import_level(level_file(), geometry_file(), cform_file(), spawn_file(), "level")
	testing.expect(t, !diag.has_errors(&d))
	testing.expect_value(t, len(doc.instances), 2)
	testing.expect_value(t, doc.instances[0].mesh, doc.instances[1].mesh)
	testing.expect_value(t, doc.instances[1].origin, geom.Vec3{20, 5, 0})
	testing.expect_value(t, doc.instances[0].rows[1], geom.Vec3{0, 2, 0})
	// Wall and collision are the level; the tree is only a model.
	testing.expect_value(t, len(doc.world.meshes), 2)
	wall := doc.meshes[doc.world.meshes[0]]
	testing.expect_value(t, len(wall.indices), 3)
	testing.expect_value(t, wall.sections[0].material, "ston/ston_wall")
	testing.expect_value(t, wall.vertices[0].st, [2]f64{1, 0.5})
	testing.expect_value(t, doc.meshes[doc.instances[0].mesh].vertices[0].st, [2]f64{0.5, 0.25})
	testing.expect_value(t, doc.meshes[doc.world.meshes[1]].role, ir.Mesh_Role.Collision)
	n := geom.cross(geom.sub(wall.vertices[1].position, wall.vertices[0].position), geom.sub(wall.vertices[2].position, wall.vertices[0].position))
	testing.expect(t, geom.dot(n, wall.vertices[0].normal) > 0, "triangles follow their normal")
	testing.expect_value(t, len(doc.entities), 2)
	testing.expect_value(t, doc.entities[1].class_name, "stalker")
	testing.expect_value(t, doc.entities[1].origin, geom.Vec3{1, 2, 3})
}

@(test)
test_missing_neighbours_are_told :: proc(t: ^testing.T) {
	_, no_geometry := import_level(level_file(), nil, nil, nil, "level")
	testing.expect(t, diag.has_errors(&no_geometry))
	_, d := import_level(level_file(), geometry_file(), nil, nil, "level")
	testing.expect(t, !diag.has_errors(&d))
	told := 0
	for item in d.items {
		told += item.code == "xray.collision" || item.code == "xray.spawns" ? 1 : 0
	}
	testing.expect_value(t, told, 2)
}
