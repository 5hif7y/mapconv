package convert

import "core:testing"
import "../diag"
import "../geom"
import "../ir"
import "../xform"

// corner is an L seen from above, 64 units tall: Unreal keeps it as one brush.
@(private = "file")
corner :: proc(skip := -1) -> ir.Document {
	doc := ir.init_document(.Unreal_T3D, xform.source_1())
	b := ir.make_brush("L", .Add)
	add :: proc(b: ^ir.Brush, points: []geom.Vec3, material: string) {
		normal, _ := geom.winding_normal(points)
		face := ir.make_face({normal, geom.dot(normal, points[0])}, ir.default_tex_projection(), material)
		append(&face.winding, ..points)
		face.winding_source = .Authored
		append(&b.faces, face)
	}
	outline := [][2]f64{{0, 0}, {128, 0}, {128, 64}, {64, 64}, {64, 128}, {0, 128}}
	for p, i in outline {
		q := outline[(i + 1) % len(outline)]
		if i != skip {
			add(&b, {{p.x, p.y, 0}, {q.x, q.y, 0}, {q.x, q.y, 64}, {p.x, p.y, 64}}, i == 3 ? "inner" : "wall")
		}
	}
	for h in ([]f64{0, 64}) {
		one := []geom.Vec3{{0, 0, h}, {128, 0, h}, {128, 64, h}, {0, 64, h}}
		two := []geom.Vec3{{0, 64, h}, {64, 64, h}, {64, 128, h}, {0, 128, h}}
		if h == 0 {
			one = {one[3], one[2], one[1], one[0]}
			two = {two[3], two[2], two[1], two[0]}
		}
		add(&b, one, "cap")
		add(&b, two, "cap")
	}
	append(&doc.world.brushes, ir.add_brush(&doc, b))
	return doc
}

@(test)
test_a_concave_brush_becomes_convex_solids :: proc(t: ^testing.T) {
	doc := corner()
	d := diag.init()
	testing.expect(t, is_concave(&doc.brushes[0]))
	split_concave(&doc, &d)
	testing.expect_value(t, len(doc.world.brushes), 2)
	area: map[string]f64
	defer delete(area)
	for n in doc.world.brushes {
		b := &doc.brushes[n]
		testing.expect_value(t, len(b.faces), 6)
		for &face in b.faces {
			area[face.material] += geom.polygon_area(face.winding[:])
			for v in face.winding {
				for &other in b.faces {
					testing.expect(t, geom.plane_distance(other.plane, v) < 1e-6)
				}
			}
		}
	}
	// The cut continues one wall, so that solid's side is drawn on half of it; the other
	// solid's side of the cut is new and nobody sees it.
	testing.expect_value(t, area["cap"], 2 * 3 * 64.0 * 64)
	testing.expect_value(t, area["inner"], 64.0 * 64)
	testing.expect_value(t, area["wall"], 8 * 64.0 * 64)
	testing.expect_value(t, area["TOOLS/TOOLSNODRAW"], 64.0 * 64)
}

@(test)
test_a_concave_brush_with_a_hole_is_reported :: proc(t: ^testing.T) {
	doc := corner(skip = 0)
	d := diag.init()
	split_concave(&doc, &d)
	testing.expect_value(t, len(doc.world.brushes), 1)
	testing.expect_value(t, diag.count(&d, .Warning), 1)
}

// Real brushes have corners that stray from the plane their polygon declares.
@(test)
test_a_warped_polygon_does_not_divide_for_ever :: proc(t: ^testing.T) {
	doc := corner()
	d := diag.init()
	for &face in doc.brushes[0].faces {
		face.winding[1] = geom.add(face.winding[1], geom.mul(face.plane.normal, 0.05))
	}
	split_concave(&doc, &d)
	testing.expect(t, len(doc.world.brushes) >= 1)
}
