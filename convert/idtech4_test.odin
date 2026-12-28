package convert

import "core:fmt"
import "core:strings"
import "core:testing"
import "../diag"
import "../geom"
import "../ir"
import "../quake"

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
  ( -1 0 0 0 ) ( ( 0.0078125 0 0 ) ( 0 0.0078125 0 ) ) "textures/common/nodraw" 0 0 0
  ( 1 0 0 -40 ) ( ( 0.0078125 0 0 ) ( 0 0.0078125 0 ) ) "textures/common/nodraw" 0 0 0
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

@(test)
test_entities_are_linked_by_name_both_ways :: proc(t: ^testing.T) {
	SOURCE :: `world { "id" "1" "classname" "worldspawn" }
entity { "id" "2" "classname" "info_target" "targetname" "Spot" "origin" "0 0 0" }
entity { "id" "3" "classname" "info_target" "targetname" "spot" "origin" "8 0 0" }
entity { "id" "4" "classname" "trigger_look" "target" "spot" "parentname" "spot" "origin" "16 0 0" }
`
	there := convert_text(SOURCE, "x.vmf", {to = .Doom3_MAP})
	testing.expect(t, there.ok)
	names := make(map[string]bool)
	defer delete(names)
	for e in there.doc.entities {
		name, ok := ir.property_string(e.props[:], "name")
		testing.expect(t, ok && name not_in names, "every entity has a name of its own")
		names[name] = true
	}
	look := entity_named(&there.doc, "trigger_look")
	expect_key(t, look, "target", "Spot")
	expect_key(t, look, "target_1", "spot_1")
	expect_key(t, look, "bind", "spot")

	back := convert_text(there.output, "x.map", {to = .Source_VMF})
	testing.expect(t, back.ok)
	named := 0
	for e in back.doc.entities {
		_, has := ir.find_property(e.props[:], "targetname")
		named += has ? 1 : 0
	}
	testing.expect_value(t, named, 2)
	expect_key(t, entity_named(&back.doc, "trigger_look"), "parentname", "spot")
}

@(test)
test_a_still_object_is_part_of_the_level :: proc(t: ^testing.T) {
	object :: proc(name, keys: string) -> ir.Entity {
		e := ir.make_entity("", "func_static")
		ir.push_property(&e.props, "name", name, name)
		if keys != "" {
			ir.push_property(&e.props, keys, "1", "1")
		}
		return e
	}
	doc := ir.init_document(.Doom3_MAP, quake.frame_of(.Doom3_MAP))
	for row in ([][2]string{{"func_static_1", ""}, {"func_static_2", "noclipmodel"}, {"secret_wall", ""}, {"func_static_3", "_color"}, {"func_static_4", ""}}) {
		e := object(row[0], row[1])
		b := ir.make_brush("1", .Add)
		for n in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
			append(&b.faces, ir.make_face({n, 8}, ir.default_tex_projection(), "textures/base_wall/panel"))
		}
		append(&e.brushes, ir.add_brush(&doc, b))
		ir.add_entity(&doc, e)
	}
	button := ir.make_entity("", "trigger_once")
	ir.push_property(&button.props, "target0", "func_static_4", "func_static_4")
	ir.add_entity(&doc, button)
	d := diag.init()
	id_tech_4_to_source(&doc, &d)
	testing.expect_value(t, len(doc.world.brushes), 2)
	testing.expect_value(t, len(doc.entities), 4)
	testing.expect(t, doc.brushes[0].detail && !doc.brushes[1].detail)
	expect_key(t, &doc.entities[1], "targetname", "secret_wall")
	expect_key(t, &doc.entities[2], "targetname", "func_static_4")
}

@(test)
test_only_so_many_lights_can_be_switched :: proc(t: ^testing.T) {
	doc := ir.init_document(.Source_VMF, quake.frame_of(.Doom3_MAP))
	for i in 0 ..< 40 {
		e := ir.make_entity("", i == 39 ? "light_spot" : "light")
		// The last one shares the name of the first.
		name := fmt.tprintf("lamp%d", i == 39 ? 0 : i)
		ir.push_property(&e.props, "targetname", name, name)
		ir.add_entity(&doc, e)
	}
	d := diag.init()
	limit_switched_lights(&doc, &d)
	named := 0
	for e in doc.entities {
		_, has := ir.find_property(e.props[:], "targetname")
		named += has ? 1 : 0
	}
	testing.expect_value(t, named, 33)
	testing.expect(t, has_code(&d, "convert.switched-lights"))
}

// dmap floods the level from every entity with an origin, 0 0 0 included.
@(test)
test_an_entity_without_a_place_has_no_origin_in_doom_3 :: proc(t: ^testing.T) {
	SRC :: "{\n\"classname\" \"worldspawn\"\n}\n{\n\"classname\" \"info_null\"\n\"origin\" \"0 0 0\"\n}\n{\n\"classname\" \"info_null\"\n\"origin\" \"0 0 8\"\n}\n"
	there := convert_text(SRC, "x.map", {to = .Doom3_MAP})
	testing.expect(t, !strings.contains(there.output, "\"0 0 0\""))
	testing.expect(t, strings.contains(there.output, "\"origin\" \"0 0 8\""))
	same := convert_text(SRC, "x.map", {to = .Quake3_MAP})
	testing.expect(t, strings.contains(same.output, "\"origin\" \"0 0 0\""))
}

// Two sides a few thousandths of a unit apart make dmap lose the solid: one is written. Of two,
// the one that shows its texture stays, and a side that cuts the solid is never left out.
@(test)
test_a_side_that_repeats_another_is_not_written_for_doom_3 :: proc(t: ^testing.T) {
	SRC :: "{\n\"classname\" \"worldspawn\"\n{\n( 0 0 64 ) ( 0 64 64 ) ( 64 0 64 ) base/top 0 0 0 1 1\n( 0 0 0 ) ( 64 0 0 ) ( 0 64 0 ) base/low 0 0 0 1 1\n( 0 0 0 ) ( 0 0 64 ) ( 64 0 0 ) base/a 0 0 0 1 1\n( 0 64 0 ) ( 64 64 0 ) ( 0 64 64 ) base/b 0 0 0 1 1\n( 0 0 0 ) ( 0 64 0 ) ( 0 0 64 ) base/c 0 0 0 1 1\n( 64 0 0 ) ( 64 0 64 ) ( 64 64 0 ) base/d 0 0 0 1 1\n"
	near := strings.concatenate({SRC, "( 64.005 0 0 ) ( 64.005 0 64 ) ( 64.005 64 0 ) common/caulk 0 0 0 1 1\n", "}\n}\n"}, context.temp_allocator)
	far := strings.concatenate({SRC, "( 0 0 0 ) ( 64 0 32 ) ( 0 64 0 ) base/slope 0 0 0 1 1\n", "}\n}\n"}, context.temp_allocator)
	count :: proc(s: string) -> int {
		return strings.count(s, ") ) \"")
	}
	there := convert_text(near, "x.map", {to = .Doom3_MAP})
	testing.expect_value(t, count(there.output), 6)
	testing.expect(t, !strings.contains(there.output, "caulk"))
	testing.expect(t, strings.contains(there.output, "base/d"))
	testing.expect_value(t, count(convert_text(far, "x.map", {to = .Doom3_MAP}).output), 7)
	testing.expect(t, strings.contains(convert_text(near, "x.map", {to = .Quake3_MAP}).output, "caulk"))
}

// Doom 3 has no detail: it leaves the world, one object for each block of it, and comes back
// as detail.
@(test)
test_detail_becomes_objects_in_doom_3_and_comes_back :: proc(t: ^testing.T) {
	doc := ir.init_document(.Source_VMF, quake.frame_of(.Doom3_MAP))
	for x, i in ([]f64{0, 100, 200, 5000}) {
		b := ir.make_brush("", .Add)
		for axis in ([]geom.Vec3{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}) {
			append(&b.faces, ir.make_face({axis, axis.x * x + 16}, ir.default_tex_projection(), "base/a"))
			append(&b.faces, ir.make_face({geom.mul(axis, -1), -axis.x * x + 16}, ir.default_tex_projection(), "base/a"))
		}
		ir.derive_windings(&b)
		b.detail = i > 0
		append(&doc.world.brushes, ir.add_brush(&doc, b))
	}
	solids, objects := details_to_objects(&doc)
	testing.expect_value(t, solids, 3)
	testing.expect_value(t, objects, 2)
	testing.expect_value(t, len(doc.world.brushes), 1)
	testing.expect_value(t, len(doc.entities[0].brushes), 2)
	names_from_source(&doc)
	d := diag.init()
	id_tech_4_to_source(&doc, &d)
	testing.expect_value(t, len(doc.world.brushes), 4)
	testing.expect(t, !doc.brushes[0].detail && doc.brushes[3].detail)
}
