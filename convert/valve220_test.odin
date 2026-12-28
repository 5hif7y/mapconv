package convert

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
