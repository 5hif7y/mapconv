package quake

import "core:math"
import "core:strings"
import "core:testing"
import "../diag"
import "../geom"
import "../ir"

// A 64-unit cube with one rotated and scaled face, a detail bit, and a 3x3 patch.
CLASSIC_MAP :: `// entity 0
{
"classname" "worldspawn"
"message" "a // slash is not a comment here"
// brush 0
{
( 0 64 64 ) ( 64 64 64 ) ( 64 0 64 ) base/floor 16 8 30 0.5 0.25 134217728 0 0
( 64 0 0 ) ( 64 64 0 ) ( 0 64 0 ) base/floor 0 0 0 0.5 0.5 134217728 4 100
( 64 0 64 ) ( 64 64 64 ) ( 64 64 0 ) base/wall 0 0 -180 0.5 -0.5 134217728 0 0
( 0 0 0 ) ( 0 64 0 ) ( 0 64 64 ) base/wall 0 0 0 1 1 134217728 0 0
( 64 64 0 ) ( 64 64 64 ) ( 0 64 64 ) base/wall 0 0 45 1 1 134217728 0 0
( 0 0 64 ) ( 64 0 64 ) ( 64 0 0 ) base/wall 3 5 90 2 1 134217728 0 0
}
// brush 1
{
patchDef2
{
base/curve
( 3 3 0 0 0 )
(
( ( 0 0 0 0 0 ) ( 0 32 0 0 0.5 ) ( 0 64 0 0 1 ) )
( ( 32 0 32 0.5 0 ) ( 32 32 32 0.5 0.5 ) ( 32 64 32 0.5 1 ) )
( ( 64 0 0 1 0 ) ( 64 32 0 1 0.5 ) ( 64 64 0 1 1 ) )
)
}
}
}
// entity 1
{
"classname" "info_player_deathmatch"
"origin" "32 32 100"
"angle" "90"
}
`

@(private)
cube :: proc(t: ^testing.T) -> ir.Document {
	doc, d := import_document(CLASSIC_MAP, "cube.map")
	testing.expect(t, !diag.has_errors(&d))
	return doc
}

@(test)
test_classic_import :: proc(t: ^testing.T) {
	doc := cube(t)
	testing.expect_value(t, doc.metadata.format, ir.Format.Quake3_MAP)
	testing.expect_value(t, doc.metadata.variant, "map/classic")
	testing.expect_value(t, len(doc.brushes), 1)
	testing.expect_value(t, len(doc.world.brushes), 1)
	testing.expect_value(t, len(doc.world.patches), 1)
	testing.expect_value(t, len(doc.entities), 1)
	brush := &doc.brushes[0]
	testing.expect(t, brush.detail)
	testing.expect_value(t, len(brush.faces), 6)
	testing.expect(t, geom.approx_equal(brush.faces[0].plane.normal, {0, 0, 1}), "the first face looks up")
	testing.expect(t, abs(brush.faces[0].plane.dist - 64) < 1e-9)
	testing.expect_value(t, brush.faces[1].flags, u32(4))
	for face in brush.faces {
		testing.expect_value(t, len(face.winding), 4)
	}
	testing.expect(t, doc.entities[0].angles == geom.Vec3{0, 90, 0})
	message, _ := ir.property_string(doc.world.props[:], "message")
	testing.expect_value(t, message, "a // slash is not a comment here")
}

@(test)
test_patch_points_are_stored_by_row :: proc(t: ^testing.T) {
	doc := cube(t)
	patch := doc.patches[0]
	testing.expect_value(t, patch.width, 3)
	// Column 1, row 2 is the third point of the second list.
	testing.expect(t, patch.points[2 * 3 + 1].position == geom.Vec3{32, 64, 32})
	testing.expect_value(t, patch.points[2 * 3 + 1].st, [2]f64{0.5, 1})
}

// Every spelling must put the same texel on the same corner.
@(test)
test_every_dialect_keeps_the_texture :: proc(t: ^testing.T) {
	for format in ([]ir.Format{.Quake3_MAP, .Valve_220, .Doom3_MAP}) {
		doc := cube(t)
		for name in ([]string{"base/floor", "base/wall"}) {
			for &m in doc.materials {
				if m.name == name {
					m.width, m.height = 64, 32
				}
			}
		}
		d := diag.init()
		text := export_document(&doc, &d, format)
		back, bd := import_document(text, "back.map")
		testing.expectf(t, !diag.has_errors(&bd), "%v does not read back", format)
		testing.expect_value(t, back.metadata.format, format)
		testing.expect_value(t, len(back.patches), format == .Valve_220 ? 0 : 1)
		for &face, i in doc.brushes[0].faces {
			other := &back.brushes[0].faces[i]
			testing.expectf(t, geom.approx_equal(face.plane.normal, other.plane.normal, 1e-6), "%v face %d normal", format, i)
			for corner in face.winding {
				u, v := ir.texel_at(face.uv, corner)
				ou, ov := ir.texel_at(other.uv, corner)
				if other.uv.normalized {
					ou *= 64
					ov *= 32
				}
				testing.expectf(t, abs(u - ou) < 1e-3 && abs(v - ov) < 1e-3, "%v face %d: (%f %f) became (%f %f)", format, i, u, v, ou, ov)
			}
		}
	}
}

@(test)
test_classic_values_survive_a_round_trip :: proc(t: ^testing.T) {
	doc := cube(t)
	d := diag.init()
	text := export_document(&doc, &d, .Quake3_MAP)
	testing.expect(t, strings.contains(text, "base/floor 16 8 30 0.5 0.25 134217728 0 0"))
	testing.expect(t, strings.contains(text, "base/wall 3 5 90 2 1 134217728 0 0"))
	testing.expect(t, strings.contains(text, "base/floor 0 0 0 0.5 0.5 134217728 4 100"))
	testing.expect(t, strings.contains(text, "\"angle\" \"90\""))
}

@(test)
test_sheared_texture_leaves_the_classic_form :: proc(t: ^testing.T) {
	doc := cube(t)
	doc.brushes[0].faces[0].uv = {u = {1, 0, 0}, v = {0.5, -1, 0}, u_scale = 1, v_scale = 1}
	d := diag.init()
	text := export_document(&doc, &d, .Quake3_MAP)
	back, _ := import_document(text, "sheared.map")
	testing.expect_value(t, back.metadata.variant, "map/valve220")
	found := false
	for item in d.items {
		found ||= item.code == "map.valve-axes"
	}
	testing.expect(t, found, "the change of spelling must be reported")
}

@(test)
test_valve_texture_name_can_start_with_a_brace :: proc(t: ^testing.T) {
	src := `{
"classname" "worldspawn"
"mapversion" "220"
{
( 0 64 64 ) ( 64 64 64 ) ( 64 0 64 ) {fence [ 1 0 0 0 ] [ 0 -1 0 0 ] 0 1 1
( 64 0 0 ) ( 64 64 0 ) ( 0 64 0 ) {fence [ 1 0 0 0 ] [ 0 -1 0 0 ] 0 1 1
( 64 0 64 ) ( 64 64 64 ) ( 64 64 0 ) {fence [ 0 1 0 0 ] [ 0 0 -1 0 ] 0 1 1
( 0 0 0 ) ( 0 64 0 ) ( 0 64 64 ) {fence [ 0 1 0 0 ] [ 0 0 -1 0 ] 0 1 1
( 64 64 0 ) ( 64 64 64 ) ( 0 64 64 ) {fence [ 1 0 0 0 ] [ 0 0 -1 0 ] 0 1 1
( 0 0 64 ) ( 64 0 64 ) ( 64 0 0 ) {fence [ 1 0 0 0 ] [ 0 0 -1 0 ] 0 1 1
}
}`
	doc, d := import_document(src, "fence.map")
	testing.expect(t, !diag.has_errors(&d))
	testing.expect_value(t, doc.metadata.format, ir.Format.Valve_220)
	testing.expect_value(t, len(doc.brushes[0].faces), 6)
	testing.expect_value(t, doc.brushes[0].faces[0].material, "{fence")
}

@(test)
test_id_tech_4_import :: proc(t: ^testing.T) {
	src := `Version 2
// entity 0
{
"classname" "worldspawn"
// primitive 0
{
 brushDef3
 {
  ( 0 0 1 -64 ) ( ( 0.015625 0 0 ) ( 0 0.015625 0 ) ) "textures/base/floor" 0 0 0
  ( 0 0 -1 0 ) ( ( 0.015625 0 0 ) ( 0 0.015625 0 ) ) "textures/base/floor" 0 0 0
  ( 1 0 0 -64 ) ( ( 0.015625 0 0 ) ( 0 0.015625 0 ) ) "textures/base/wall" 0 0 0
  ( -1 0 0 0 ) ( ( 0.015625 0 0 ) ( 0 0.015625 0 ) ) "textures/base/wall" 0 0 0
  ( 0 1 0 -64 ) ( ( 0.015625 0 0 ) ( 0 0.015625 0 ) ) "textures/base/wall" 0 0 0
  ( 0 -1 0 0 ) ( ( 0.015625 0 0 ) ( 0 0.015625 0 ) ) "textures/base/wall" 0 0 0
 }
}
// primitive 1
{
 patchDef3
 {
  "textures/base/pipe"
  ( 3 3 4 8 0 0 0 )
  (
   ( ( 0 0 0 0 0 ) ( 0 1 0 0 1 ) ( 0 2 0 0 2 ) )
   ( ( 1 0 0 1 0 ) ( 1 1 0 1 1 ) ( 1 2 0 1 2 ) )
   ( ( 2 0 0 2 0 ) ( 2 1 0 2 1 ) ( 2 2 0 2 2 ) )
  )
 }
}
}`
	doc, d := import_document(src, "d3.map")
	testing.expect(t, !diag.has_errors(&d))
	testing.expect_value(t, doc.metadata.format, ir.Format.Doom3_MAP)
	testing.expect(t, abs(doc.brushes[0].faces[0].plane.dist - 64) < 1e-9)
	testing.expect_value(t, len(doc.brushes[0].faces[0].winding), 4)
	testing.expect_value(t, doc.patches[0].subdivisions, [2]int{4, 8})
	testing.expect_value(t, doc.patches[0].material, "textures/base/pipe")
}

@(test)
test_broken_maps_are_refused :: proc(t: ^testing.T) {
	broken := []string {
		"",
		"plain words",
		"{\n\"classname\" \"worldspawn\"\n",
		"{\n\"classname\" \"worldspawn\"\n{\n( 0 0 0 ) ( 1 0 0 ) ( 0 1 x ) t 0 0 0 1 1\n}\n}",
		"{\n\"classname\" \"worldspawn\"\n{\npatchDef2\n{\nt\n( 4 3 0 0 0 )\n(\n)\n}\n}\n}",
		"{\n\"classname\" \"worldspawn\"\n{\nterrainDef\n{\n",
	}
	for src, i in broken {
		_, d := import_document(src, "broken.map")
		testing.expectf(t, diag.has_errors(&d), "case %d was accepted", i)
	}
}

@(test)
test_unknown_primitive_is_reported :: proc(t: ^testing.T) {
	src := "{\n\"classname\" \"worldspawn\"\n{\nterrainDef\n{\n( 1 2 { 3 } )\n}\n}\n}"
	doc, d := import_document(src, "terrain.map")
	testing.expect(t, !diag.has_errors(&d))
	testing.expect_value(t, len(doc.world.extensions), 1)
	testing.expect_value(t, d.counts[int(diag.Severity.Warning)], 1)
}

@(test)
test_primitive_axes_match_the_angle_formula :: proc(t: ^testing.T) {
	for n in ([]geom.Vec3{{0, 0, 1}, {0, 0, -1}, {1, 0, 0}, {0, -1, 0}, {0.6, 0, 0.8}, {-0.48, 0.64, -0.6}}) {
		ry := -math.atan2(n.z, math.hypot(n.x, n.y))
		rz := math.atan2(n.y, n.x)
		want_x := geom.Vec3{-math.sin(rz), math.cos(rz), 0}
		want_y := geom.Vec3{-math.sin(ry) * math.cos(rz), -math.sin(ry) * math.sin(rz), -math.cos(ry)}
		x, y := primitive_axes(n)
		testing.expectf(t, geom.approx_equal(x, want_x, 1e-9) && geom.approx_equal(y, want_y, 1e-9), "axes of %v", n)
	}
}

// A floor a millionth off level has no stable yaw: the matrix must be written for the
// plane the reader computes from the rounded points. Real maps lost their texture here.
@(test)
test_almost_level_floor_keeps_its_brush_primitive :: proc(t: ^testing.T) {
	doc := cube(t)
	face := &doc.brushes[0].faces[0]
	face.uv = {u = {0.05, 0, 0}, v = {0, 0.05, 0}, u_scale = 1, v_scale = 1, normalized = true}
	// The second becomes level once its ten decimals are written.
	for tilt in ([]geom.Vec3{{1.037e-6, -0.719e-6, 1}, {0.70712e-6, 0.70712e-6, 1}}) {
		normal, _ := geom.normalize(tilt)
		face.plane = {normal, 64}
		ir.derive_windings(&doc.brushes[0])
		for format in ([]ir.Format{.Quake3_MAP, .Doom3_MAP}) {
			r := round_trip(&doc, format)
			testing.expect_value(t, r.bad_textures, 0)
			testing.expect_value(t, r.bad_planes, 0)
		}
	}
}

@(test)
test_entity_planes_of_brushdef3_are_around_its_origin :: proc(t: ^testing.T) {
	SRC :: `Version 2
{
"classname" "worldspawn"
}
{
"classname" "trigger_once"
"origin" "1000 200 30"
{
 brushDef3
 {
  ( -1 0 0 -8 ) ( ( 0.0625 0 0.25 ) ( 0 0.0625 0 ) ) "textures/common/trigonce" 0 0 0
  ( 1 0 0 -8 ) ( ( 0.0625 0 0.25 ) ( 0 0.0625 0 ) ) "textures/common/trigonce" 0 0 0
  ( 0 -1 0 -8 ) ( ( 0.0625 0 0.25 ) ( 0 0.0625 0 ) ) "textures/common/trigonce" 0 0 0
  ( 0 1 0 -8 ) ( ( 0.0625 0 0.25 ) ( 0 0.0625 0 ) ) "textures/common/trigonce" 0 0 0
  ( 0 0 -1 -8 ) ( ( 0.0625 0 0.25 ) ( 0 0.0625 0 ) ) "textures/common/trigonce" 0 0 0
  ( 0 0 1 -8 ) ( ( 0.0625 0 0.25 ) ( 0 0.0625 0 ) ) "textures/common/trigonce" 0 0 0
 }
}
}
`
	doc, _ := import_document(SRC, "")
	points: [dynamic]geom.Vec3
	for face in doc.brushes[0].faces {
		append(&points, ..face.winding[:])
	}
	b := geom.aabb_from_points(points[:])
	testing.expect(t, geom.approx_equal(b.min, {992, 192, 22}, 1e-6) && geom.approx_equal(b.max, {1008, 208, 38}, 1e-6))
	// The file is written the same way, and the other spellings in world coordinates.
	d := diag.init()
	testing.expect(t, strings.contains(export_document(&doc, &d, .Doom3_MAP), "( 1 0 0 -8 ) ( ( 0.0625 0 0.25 ) ( 0 0.0625 0 ) )"))
	for format in ([2]ir.Format{.Doom3_MAP, .Valve_220}) {
		r := round_trip(&doc, format)
		testing.expect(t, r.faces == 6 && r.bad_planes + r.bad_textures + r.lost == 0)
	}
}

// GoldSrc's compiler tells the format by this key, not by looking at the faces.
@(test)
test_valve_220_declares_its_version_once :: proc(t: ^testing.T) {
	doc := cube(t)
	ir.push_property(&doc.world.props, "mapversion", "220", "220")
	d := diag.init()
	testing.expect_value(t, strings.count(export_document(&doc, &d, .Valve_220), "\"mapversion\" \"220\""), 1)
	testing.expect_value(t, strings.count(export_document(&doc, &d, .Quake3_MAP), "mapversion"), 0)
}

@(test)
test_a_sheared_texture_gets_the_nearest_classic_one :: proc(t: ^testing.T) {
	n, _ := geom.normalize(geom.Vec3{0.3, 0.2, 1})
	plane := geom.Plane{n, 40}
	middle := geom.mul(n, 40)
	s := f64(math.SQRT_TWO) / 2
	for v in ([]geom.Vec3{{s, s, 0}, {-s, -s, 0}, {1, 0, 0}}) {
		uv := ir.TexProjection{u = {1, 0, 0}, v = v, u_scale = 0.5, v_scale = 0.25, u_offset = 7, v_offset = 9}
		_, ok := to_classic(plane, uv)
		testing.expect(t, !ok)
		c := nearest_classic(plane, uv, middle)
		testing.expect(t, c.scale[0] != 0 && c.scale[1] != 0)
		near := classic_projection(plane.normal, c.shift, c.rotate, c.scale)
		a, b := ir.texel_at(uv, middle)
		p, q := ir.texel_at(near, middle)
		testing.expectf(t, abs(a - p) < 1e-3 && abs(b - q) < 1e-3, "%v %v, %v %v", a, b, p, q)
	}
}
