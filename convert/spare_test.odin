package convert

import "core:testing"
import "../diag"
import "../geom"
import "../ir"
import "../xform"

@(private = "file")
cube :: proc(at, size: f64, material: string) -> ir.Brush {
	b := ir.make_brush("", .Add)
	for n in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
		face := ir.make_face({n, geom.dot(n, {at, 0, 0}) + size / 2}, ir.default_tex_projection(), material)
		append(&b.faces, face)
	}
	ir.derive_windings(&b)
	return b
}

@(test)
test_a_slanted_brush_costs_its_bevels :: proc(t: ^testing.T) {
	box := cube(0, 64, "wall")
	_, sides := stored_planes(&box)
	testing.expect_value(t, sides, 6)
	// Cut one edge at 45 degrees: the new edges run along an axis, so only the box is added.
	n, _ := geom.normalize({1, 0, 1})
	append(&box.faces, ir.make_face({n, 40}, ir.default_tex_projection(), "wall"))
	ir.derive_windings(&box)
	_, sides = stored_planes(&box)
	testing.expect_value(t, sides, 13)
	// The box repeats planes the brush has: seven different ones.
	table: Table
	enter(&table, &box, 1)
	testing.expect_value(t, len(table.uses), 7)
	enter(&table, &box, -1)
	testing.expect_value(t, len(table.uses), 0)
}

@(test)
test_small_solids_leave_a_map_that_is_too_large :: proc(t: ^testing.T) {
	doc := ir.init_document(.Quake3_BSP, xform.id_tech_3())
	for i in 0 ..< BRUSH_BUDGET + 20 {
		// Ten small ones, an invisible wall and water among large solids.
		size := i < 10 ? 8.0 : 128.0
		material := i == 5 ? "TOOLS/TOOLSTRIGGER" : i == 6 ? "TOOLS/TOOLSPLAYERCLIP" : "wall"
		append(&doc.world.brushes, ir.add_brush(&doc, cube(f64(i) * 256, size, material)))
	}
	d := diag.init()
	low, high := world_bounds(&doc)
	out, structural := spare_brushes(&doc, &d)
	testing.expect_value(t, len(out), 20)
	testing.expect_value(t, structural, 20)
	testing.expect_value(t, len(doc.world.brushes), BRUSH_BUDGET)
	for i in out {
		testing.expect(t, i != 5 && i != 6)
	}
	files := meshes_to_models(&doc, "big.bsp", &d, out[:8])
	testing.expect_value(t, len(files) % 6, 0)
	testing.expect_value(t, doc.entities[0].class_name, "prop_static")

	small := ir.init_document(.Quake3_BSP, xform.id_tech_3())
	append(&small.world.brushes, ir.add_brush(&small, cube(0, 8, "wall")))
	none, _ := spare_brushes(&small, &d)
	testing.expect_value(t, len(none), 0)

	// What closed the map is gone: a shell takes its place where one fits.
	close_world(&doc, low, high, &d)
	testing.expect_value(t, len(doc.world.brushes), BRUSH_BUDGET)
	testing.expect(t, has_code(&d, "convert.world-open"))
	close_world(&small, {-100, -100, -100}, {100, 100, 100}, &d)
	testing.expect_value(t, len(small.world.brushes), 7)
	testing.expect(t, has_code(&d, "convert.world-closed"))
}

@(test)
test_an_invisible_brush_stops_what_its_contents_say :: proc(t: ^testing.T) {
	doc := ir.init_document(.CoD1_BSP, xform.id_tech_3())
	for contents in ([]int{0x1, 0x10000, 0x28031640, 0x2080, 0x20}) {
		b := cube(0, 64, "TOOLS/TOOLSNODRAW")
		ir.push_property(&b.props, "map.contents", f64(contents))
		append(&doc.world.brushes, ir.add_brush(&doc, b))
	}
	testing.expect_value(t, walls_by_contents(&doc), 3)
	for name, i in ([]string{"NODRAW", "PLAYERCLIP", "CLIP", "BLOCKBULLETS", "NODRAW"}) {
		testing.expect_value(t, doc.brushes[i].faces[0].material[len("TOOLS/TOOLS"):], name)
	}
}
