package convert

import "core:strings"
import "core:testing"
import "../geom"
import "../ir"

@(private = "file")
MAP :: `Version 2
// entity 0
{
"classname" "worldspawn"
}
// entity 1
{
"classname" "func_static"
"name" "beam"
"model" "beam"
"origin" "100 0 0"
"rotation" "0 1 0 -1 0 0 0 0 1"
{
 brushDef3
 {
  ( -1 0 0 100 ) ( ( 0.0078125 0 0 ) ( 0 0.0078125 0 ) ) "textures/common/nodraw" 0 0 0
  ( 1 0 0 -140 ) ( ( 0.0078125 0 0 ) ( 0 0.0078125 0 ) ) "textures/common/nodraw" 0 0 0
  ( 0 -1 0 0 ) ( ( 0.0078125 0 0 ) ( 0 0.0078125 0 ) ) "textures/common/nodraw" 0 0 0
  ( 0 1 0 -8 ) ( ( 0.0078125 0 0 ) ( 0 0.0078125 0 ) ) "textures/common/nodraw" 0 0 0
  ( 0 0 -1 0 ) ( ( 0.0078125 0 0 ) ( 0 0.0078125 0 ) ) "textures/common/nodraw" 0 0 0
  ( 0 0 1 -8 ) ( ( 0.0078125 0 0 ) ( 0 0.0078125 0 ) ) "textures/common/nodraw" 0 0 0
 }
}
}
// entity 2
{
"classname" "func_static"
"name" "chair"
"model" "models/mapobjects/chair.LWO"
"origin" "0 0 0"
"rotation" "0 1 0 -1 0 0 0 0 1"
}
`

@(test)
test_id_tech_4_rotations_and_models :: proc(t: ^testing.T) {
	res := convert_text(MAP, "x.map", {to = .Source_VMF})
	beam, chair := res.doc.entities[0], res.doc.entities[1]
	testing.expect_value(t, beam.class_name, "func_brush")
	points: [dynamic]geom.Vec3
	for face in res.doc.brushes[beam.brushes[0]].faces {
		append(&points, ..face.winding[:])
		// Nothing on the brush collides, so it is a volume without collision.
		testing.expect_value(t, face.material, "TOOLS/TOOLSTRIGGER")
	}
	// 40 units along x from the origin become 40 along y.
	b := geom.aabb_from_points(points[:])
	testing.expect(t, geom.approx_equal(b.min, {92, 0, 0}, 1e-6) && geom.approx_equal(b.max, {100, 40, 8}, 1e-6))

	testing.expect_value(t, chair.class_name, "prop_static")
	testing.expect_value(t, chair.angles, geom.Vec3{0, 90, 0})
	testing.expect(t, strings.contains(res.output, `"model" "models/mapconv/mapobjects/chair.mdl"`))
}

@(test)
test_rows_become_pitch_yaw_and_roll :: proc(t: ^testing.T) {
	down, _ := parse_rows("0 0 -1 0 1 0 1 0 0")
	testing.expect(t, geom.approx_equal(rows_to_angles(down), {90, 0, 0}, 1e-6))
	rolled, _ := parse_rows("1 0 0 0 0 1 0 -1 0")
	testing.expect(t, geom.approx_equal(rows_to_angles(rolled), {0, 0, 90}, 1e-6))
	_, ok := parse_rows("1 0 0")
	testing.expect(t, !ok)
	_ = ir.Entity{}
}

@(test)
test_a_size_list_turns_repeats_into_texels :: proc(t: ^testing.T) {
	text, _ := strings.replace_all(MAP, "textures/common/nodraw", "textures/base_wall/Panel")
	res := convert_text(text, "x.map", {to = .Source_VMF, sizes = "textures/base_wall/panel 256 64\nbroken line\n"})
	// 0.0078125 repeats a unit are 2 texels of 256 and half a texel of 64.
	face := res.doc.brushes[0].faces[4]
	testing.expect_value(t, face.uv.u_scale, 0.5)
	testing.expect_value(t, face.uv.v_scale, 2)
	for item in res.diagnostics.items {
		testing.expect(t, item.code != "convert.texture-size-unknown")
	}
}
