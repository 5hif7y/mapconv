package convert

import "core:testing"
import "../diag"
import "../geom"
import "../ir"
import "../t3d"
import "../vmf"
import "../xform"

// A thin slanted slab far from the origin: the feet of its planes say nothing about where
// it is. One more plane touches nothing.
@(private = "file")
slab :: proc() -> ir.Document {
	doc := ir.init_document(.Source_VMF, xform.source_1())
	b := ir.make_brush("1", .Add)
	at := geom.Vec3{2300, 760, 143}
	x, _ := geom.normalize({1, -1, 0.16})
	y, _ := geom.normalize(geom.cross({0, 0, 1}, x))
	z := geom.cross(x, y)
	for side in ([]struct{n: geom.Vec3, d: f64}{{x, 60}, {geom.neg(x), 60}, {y, 20}, {geom.neg(y), 20}, {z, 1}, {geom.neg(z), 1}, {{0, 0, 1}, 500}}) {
		append(&b.faces, ir.make_face({side.n, geom.dot(side.n, at) + side.d}, ir.default_tex_projection(), "wall"))
	}
	ir.derive_windings(&b)
	append(&doc.world.brushes, ir.add_brush(&doc, b))
	return doc
}

@(test)
test_a_slanted_solid_far_away_keeps_its_sides :: proc(t: ^testing.T) {
	doc := slab()
	d := diag.init()
	back, _ := vmf.import_document(vmf.export_document(&doc, &d), "")
	for face, i in back.brushes[0].faces {
		testing.expect_value(t, len(face.winding), i < 6 ? 4 : 0)
	}
	r := round_trip(&doc, .Source_VMF)
	testing.expect(t, r.faces == 6 && r.lost + r.bad_planes + r.bad_textures == 0)
}

@(test)
test_a_side_without_polygon_does_not_cost_the_brush :: proc(t: ^testing.T) {
	doc := slab()
	d := diag.init()
	back, _ := t3d.import_document(t3d.export_document(&doc, &d), "")
	testing.expect_value(t, len(back.brushes), 1)
	testing.expect_value(t, len(back.brushes[0].faces), 6)
	r := round_trip(&doc, .Unreal_T3D)
	testing.expect(t, r.faces == 6 && r.lost + r.bad_planes + r.bad_textures == 0)
}
