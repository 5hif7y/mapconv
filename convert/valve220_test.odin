package convert

import "core:math"
import "core:strings"
import "core:testing"
import "../diag"
import "../geom"
import "../ir"

// Two long names that end alike, one that looks like water, and a solid that is part
// clip and part wall.
@(private = "file")
SOURCE :: `{
"classname" "worldspawn"
{
( 64 0 0 ) ( 64 0 1 ) ( 64 1 0 ) base_wall/a_very_long_texture_one 0 0 0 1 1 0 0 0
( 0 0 0 ) ( 0 1 0 ) ( 0 0 1 ) base_wall/a_very_long_texture_two 0 0 0 1 1 0 0 0
( 0 64 0 ) ( 1 64 0 ) ( 0 64 1 ) liquids/!wave 0 0 0 1 1 0 0 0
( 0 0 0 ) ( 0 0 1 ) ( 1 0 0 ) common/clip 0 0 0 1 1 0 0 0
( 0 0 64 ) ( 0 1 64 ) ( 1 0 64 ) common/clip 0 0 0 1 1 0 0 0
( 0 0 0 ) ( 2 0 0 ) ( 0 2 0 ) common/clip 0 0 0 1 1 0 0 0
( 0 0 0 ) ( 1 0 0 ) ( 0 1 0 ) common/clip 0 0 0 1 1 0 0 0
}
}
`

@(test)
test_a_map_for_goldsrc_fits_its_compiler :: proc(t: ^testing.T) {
	res := convert_text(SOURCE, "x.map", {to = .Valve_220})
	// One of the seven sides repeats a plane.
	testing.expect_value(t, len(res.doc.brushes[0].faces), 6)
	seen: map[string]int
	defer delete(seen)
	for face in res.doc.brushes[0].faces {
		testing.expect(t, len(face.material) <= GOLDSRC_NAME)
		seen[face.material] += 1
	}
	testing.expect_value(t, seen["null"], 3)
	testing.expect_value(t, seen["x_!wave"], 1)
	testing.expect_value(t, len(seen), 4)
	testing.expect(t, strings.contains(res.output, "is base_wall/a_very_long_texture_two\n"))
}

@(test)
test_goldsrc_gets_boxes_for_splinters_and_no_sky_in_doors :: proc(t: ^testing.T) {
	doc := ir.init_document(.Quake3_MAP, frame_of(.Quake3_MAP))
	d := diag.init()
	box :: proc(doc: ^ir.Document, size: geom.Vec3, material: string) -> int {
		b := ir.make_brush("b", .Add)
		for n in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
			at := n.x + n.y + n.z > 0 ? geom.dot(n, size) : 0
			append(&b.faces, ir.make_face({n, at}, ir.default_tex_projection(), n.z > 0 ? material : "wall"))
		}
		ir.derive_windings(&b)
		return ir.add_brush(doc, b)
	}
	append(&doc.world.brushes, box(&doc, {0.3, 0.2, 40}, "wall"), box(&doc, {128, 128, 0.3}, "wall"), box(&doc, {128, 128, 0.1}, "wall"), box(&doc, {64, 64, 64}, "!water"))
	door := ir.make_entity("1", "func_door")
	append(&door.brushes, box(&doc, {64, 64, 64}, "sky"))
	ir.add_entity(&doc, door)
	remove_splinters(&doc, &d)
	one_content(&doc, &d)
	testing.expect_value(t, len(doc.world.brushes), 3)
	size := geom.aabb_size(ir.brush_bounds(&doc.brushes[0]))
	testing.expect_value(t, size, geom.Vec3{1, 1, 40})
	testing.expect_value(t, doc.brushes[0].faces[0].material, "null")
	// A thin plate is no splinter; one of a tenth of a unit is left out.
	testing.expect(t, geom.aabb_size(ir.brush_bounds(&doc.brushes[1])).z < 0.4)
	testing.expect_value(t, doc.brushes[3].faces[4].material, "null")
	testing.expect_value(t, doc.brushes[3].faces[0].material, "wall")
	testing.expect_value(t, doc.brushes[4].faces[4].material, "null")
}

@(test)
test_a_column_is_halved_until_its_caps_are_small :: proc(t: ^testing.T) {
	doc := ir.init_document(.Quake3_MAP, frame_of(.Quake3_MAP))
	d := diag.init()
	b := ir.make_brush("b", .Add)
	for i in 0 ..< 48 {
		a := f64(i) / 48 * math.TAU
		append(&b.faces, ir.make_face({{math.cos(a), math.sin(a), 0}, 64}, ir.default_tex_projection(), "wall"))
	}
	append(&b.faces, ir.make_face({{0, 0, 1}, 64}, ir.default_tex_projection(), "cap"), ir.make_face({{0, 0, -1}, 0}, ir.default_tex_projection(), "cap"))
	ir.derive_windings(&b)
	whole := geom.polygon_area(b.faces[48].winding[:])
	append(&doc.world.brushes, ir.add_brush(&doc, b))
	split_round_solids(&doc, &d)
	area := 0.0
	for i in doc.world.brushes {
		for &face in doc.brushes[i].faces {
			testing.expect(t, len(face.winding) <= GOLDSRC_CORNERS)
			area += face.plane.normal.z > 0.5 ? geom.polygon_area(face.winding[:]) : 0
		}
	}
	testing.expect(t, len(doc.world.brushes) >= 4 && abs(area - whole) < 1e-3)
}

@(test)
test_a_wide_curve_is_cut_where_its_pieces_meet :: proc(t: ^testing.T) {
	doc := ir.init_document(.Doom3_MAP, frame_of(.Doom3_MAP))
	d := diag.init()
	p := ir.Patch{width = 65, height = 3, material = "wall"}
	for i in 0 ..< 65 * 3 {
		append(&p.points, ir.Patch_Point{position = {f64(i % 65), f64(i / 65), 0}})
	}
	append(&doc.world.patches, ir.add_patch(&doc, p))
	split_patches(&doc, &d)
	testing.expect_value(t, len(doc.world.patches), 3)
	last := &doc.patches[doc.world.patches[2]]
	testing.expect(t, last.width == 5 && last.points[0].position.x == 60 && last.points[4].position.x == 64)
}

@(test)
test_an_unreal_level_is_closed_and_keeps_what_is_far :: proc(t: ^testing.T) {
	SRC :: `Begin Map
Begin Level
Begin Actor Class=PointLight Name=Far
Location=(X=40000.000000,Y=0.000000,Z=0.000000)
End Actor
End Level
End Map
`
	res := convert_text(SRC, "x.t3d", {to = .Quake3_MAP})
	testing.expect_value(t, len(res.doc.world.brushes), 6)
	testing.expect_value(t, len(res.doc.entities), 1)
	low, high := world_bounds(&res.doc)
	at := res.doc.entities[0].origin.x
	testing.expect(t, high.x > at && low.x < at && high.x - low.x < 8192, "around the level and no larger than it needs")
}

@(test)
test_a_solid_no_engine_reaches_is_left_out :: proc(t: ^testing.T) {
	doc := ir.init_document(.Doom3_MAP, frame_of(.Doom3_MAP))
	d := diag.init()
	for x in ([]f64{100000, 1618048}) {
		b := ir.make_brush("b", .Add)
		for n in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
			append(&b.faces, ir.make_face({n, geom.dot(n, geom.Vec3{x, 0, 0}) + 32}, ir.default_tex_projection(), "wall"))
		}
		append(&doc.world.brushes, ir.add_brush(&doc, b))
	}
	drop_lost_solids(&doc, &d)
	testing.expect_value(t, len(doc.world.brushes), 1)
	testing.expect_value(t, doc.world.brushes[0], 0)
}

@(test)
test_a_map_off_center_is_moved_for_goldsrc :: proc(t: ^testing.T) {
	doc := ir.init_document(.Quake3_MAP, frame_of(.Quake3_MAP))
	d := diag.init()
	b := ir.make_brush("b", .Add)
	for n in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
		append(&b.faces, ir.make_face({n, geom.dot(n, geom.Vec3{40000, 0, 0}) + 64}, ir.default_tex_projection(), "wall"))
	}
	ir.derive_windings(&b)
	append(&doc.world.brushes, ir.add_brush(&doc, b))
	center_world(&doc, &d, GOLDSRC_HALF)
	low, high := world_bounds(&doc)
	testing.expect(t, abs(low.x + high.x) < 128 && low.y == -64)
}
