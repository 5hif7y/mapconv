package convert

import "core:strings"
import "core:testing"
import "../diag"
import "../geom"
import "../ir"
import "../xform"

@(private = "file")
triangle :: proc(role: ir.Mesh_Role, x: f64) -> ir.Mesh {
	m := ir.Mesh{id = "t", role = role}
	for p in ([]geom.Vec3{{x, 0, 8}, {x + 64, 0, 8}, {x, 64, 8}}) {
		append(&m.vertices, ir.Mesh_Vertex{position = p, st = {p.x / 64, p.y / 64}, color = {255, 255, 255, 255}})
	}
	append(&m.indices, 0, 1, 2)
	append(&m.sections, ir.Mesh_Section{"base/dirt", 0, 3})
	return m
}

@(private = "file")
has :: proc(d: ^diag.Diagnostics, code: string) -> bool {
	for item in d.items {
		if item.code == code {
			return true
		}
	}
	return false
}

@(test)
test_meshes_become_props_with_collision :: proc(t: ^testing.T) {
	doc := ir.init_document(.CoD1_BSP, xform.id_tech_3())
	append(&doc.world.meshes, ir.add_mesh(&doc, triangle(.Drawn, 0)))
	append(&doc.world.meshes, ir.add_mesh(&doc, triangle(.Collision, 0)))
	append(&doc.world.meshes, ir.add_mesh(&doc, triangle(.Drawn, 3000)))
	append(&doc.world.meshes, ir.add_mesh(&doc, triangle(.Collision, -5000)))
	d := diag.init()
	files := meshes_to_models(&doc, "maps/Field.bsp", &d)
	testing.expect_value(t, len(doc.entities), 3)
	testing.expect_value(t, len(doc.meshes), 0)
	// Six files for the ones that collide, five for the other.
	testing.expect_value(t, len(files), 17)
	testing.expect_value(t, files[0].path, "mapconv/field/mesh_0.mdl")
	solid, _ := ir.property_string(doc.entities[0].props[:], "solid")
	loose, _ := ir.property_string(doc.entities[1].props[:], "solid")
	testing.expect_value(t, solid, "6")
	testing.expect_value(t, loose, "0")
	// The origin is in front of the surface, so inside the world.
	testing.expect_value(t, doc.entities[0].origin.z, 9)
	testing.expect(t, has(&d, "convert.collision-props"), "the far collision has nothing drawn near it")
	model, _ := ir.property_string(doc.entities[0].props[:], "model")
	testing.expect(t, strings.has_prefix(model, "models/mapconv/field/"))
}

@(test)
test_a_map_past_the_limits_is_centered :: proc(t: ^testing.T) {
	doc := ir.init_document(.CoD1_BSP, xform.id_tech_3())
	append(&doc.world.meshes, ir.add_mesh(&doc, triangle(.Drawn, 20000)))
	lamp := ir.make_entity("1", "light")
	lamp.origin = {20000, 0, 50}
	ir.add_entity(&doc, lamp)
	d := diag.init()
	center_world(&doc, &d)
	testing.expect_value(t, doc.meshes[0].vertices[0].position.x, -32)
	testing.expect_value(t, doc.entities[0].origin, geom.Vec3{-32, 0, 50})
	testing.expect(t, has(&d, "convert.world-moved"))
}

@(test)
test_the_sun_of_call_of_duty_becomes_light_environment :: proc(t: ^testing.T) {
	doc := ir.init_document(.CoD1_BSP, xform.id_tech_3())
	for pair in ([][2]string{{"sundirection", "-45 330 0"}, {"sunlight", "2"}, {"ambient", ".1"}, {"diffusefraction", ".5"}, {"suncolor", "1 .5 0"}}) {
		set_text(&doc.world, pair[0], pair[1])
	}
	d := diag.init()
	sun_to_source(&doc, &d)
	sun := doc.entities[0]
	testing.expect_value(t, sun.class_name, "light_environment")
	testing.expect_value(t, sun.angles.y, 150)
	pitch, _ := ir.property_string(sun.props[:], "pitch")
	light, _ := ir.property_string(sun.props[:], "_light")
	sky, _ := ir.property_string(sun.props[:], "_ambient")
	testing.expect_value(t, pitch, "-45")
	testing.expect_value(t, light, "255 128 0 255")
	testing.expect_value(t, sky, "255 128 0 281")
}

@(test)
test_curves_over_the_limit_become_triangles :: proc(t: ^testing.T) {
	doc := ir.init_document(.Doom3_MAP, xform.id_tech_4())
	for i in 0 ..< MAX_DISPLACEMENTS + 5 {
		p := ir.Patch{id = "p", width = 3, height = 3, material = "base/trim"}
		size := i < 5 ? 1.0 : 32.0
		for y in 0 ..< 3 {
			for x in 0 ..< 3 {
				append(&p.points, ir.Patch_Point{{f64(x) * size, f64(y) * size, 0}, {f64(x) / 2, f64(y) / 2}})
			}
		}
		append(&doc.world.patches, ir.add_patch(&doc, p))
	}
	d := diag.init()
	spare_patches_to_meshes(&doc, &d)
	testing.expect_value(t, len(doc.world.patches), MAX_DISPLACEMENTS)
	testing.expect_value(t, len(doc.world.meshes), 5)
	mesh := doc.meshes[0]
	testing.expect_value(t, len(mesh.indices), 4 * 4 * 6)
	// The small ones go, and the front of a patch stays the front.
	testing.expect_value(t, mesh.vertices[24].position, geom.Vec3{2, 2, 0})
	testing.expect_value(t, mesh.vertices[0].normal, geom.Vec3{0, 0, 1})
	a, b, c := mesh.vertices[mesh.indices[0]].position, mesh.vertices[mesh.indices[1]].position, mesh.vertices[mesh.indices[2]].position
	testing.expect(t, geom.cross(geom.sub(b, a), geom.sub(c, a)).z > 0)
}

@(test)
test_copies_of_one_size_share_a_model :: proc(t: ^testing.T) {
	doc := ir.init_document(.XRay_Level, xform.x_ray())
	tree := ir.add_mesh(&doc, triangle(.Drawn, 0))
	for size, i in ([]f64{1, 1.01, 2}) {
		append(&doc.instances, ir.Instance{tree, {{size, 0, 0}, {0, size, 0}, {0, 0, size}}, {f64(i) * 10, 1, 5}})
	}
	transform, _ := xform.transform_between(doc.cs, xform.source_1())
	d := diag.init()
	apply_transform(&doc, transform, xform.source_1(), &d)
	// Metres, height second, become inches, height third.
	testing.expect(t, geom.approx_equal(doc.instances[1].origin, {10 / 0.0254, 5 / 0.0254, 1 / 0.0254}, 1e-6))
	testing.expect(t, geom.approx_equal(doc.instances[2].rows[2], {0, 0, 2}, 1e-9))
	files := meshes_to_models(&doc, "l01/level", &d)
	testing.expect_value(t, len(doc.entities), 3)
	testing.expect_value(t, len(files), 10)
	a, _ := ir.property_string(doc.entities[0].props[:], "model")
	b, _ := ir.property_string(doc.entities[1].props[:], "model")
	c, _ := ir.property_string(doc.entities[2].props[:], "model")
	testing.expect(t, a == b && a != c)
	testing.expect_value(t, a, "models/mapconv/l01/shape_0.mdl")
}

// vbsp crashes on a displacement with a compiler texture.
@(test)
test_a_clip_curve_becomes_wedges :: proc(t: ^testing.T) {
	doc := ir.init_document(.Quake3_MAP, xform.id_tech_3())
	for material in ([]string{"TOOLS/TOOLSPLAYERCLIP", "TOOLS/TOOLSTRIGGER", "base/wall"}) {
		p := ir.Patch{id = "p", width = 3, height = 3, material = material}
		for y in 0 ..< 3 {
			for x in 0 ..< 3 {
				append(&p.points, ir.Patch_Point{{f64(x) * 32, f64(y) * 32, x == 1 ? 32 : 0}, {}})
			}
		}
		append(&doc.world.patches, ir.add_patch(&doc, p))
	}
	d := diag.init()
	tool_patches_to_brushes(&doc, &d)
	testing.expect_value(t, len(doc.world.patches), 1)
	testing.expect_value(t, len(doc.world.brushes), 8)
	for i in doc.world.brushes {
		testing.expect(t, doc.brushes[i].detail)
		for face in doc.brushes[i].faces {
			testing.expect_value(t, face.material, "TOOLS/TOOLSPLAYERCLIP")
			testing.expect(t, len(face.winding) >= 3)
		}
	}
}

@(test)
test_meshes_become_ase_models :: proc(t: ^testing.T) {
	for target in ([2]ir.Format{.Quake3_MAP, .Doom3_MAP}) {
		doc := ir.init_document(.CoD1_BSP, xform.id_tech_3())
		append(&doc.world.meshes, ir.add_mesh(&doc, triangle(.Drawn, 0)))
		append(&doc.world.meshes, ir.add_mesh(&doc, triangle(.Collision, 0)))
		tree := ir.add_mesh(&doc, triangle(.Drawn, 0))
		// Two copies of one size, turned a quarter; one twice as large.
		for size, i in ([3]f64{1, 1, 2}) {
			append(&doc.instances, ir.Instance{mesh = tree, rows = {{0, size, 0}, {-size, 0, 0}, {0, 0, size}}, origin = {f64(i) * 500, 0, 0}})
		}
		d := diag.init()
		files := meshes_to_ase(&doc, "maps/Field.bsp", target, &d)
		testing.expect_value(t, len(files), 4)
		testing.expect_value(t, len(doc.entities), 5)
		text := string(files[0].data)
		testing.expect_value(t, files[0].path, "mapconv/field/mesh_0.ase")
		testing.expect(t, strings.contains(text, "*BITMAP \"//base/textures/base/dirt.tga\""))
		// Around the center, which is in front of the triangle.
		testing.expect(t, strings.contains(text, "*MESH_VERTEX 1 42.666667 -21.333333 -1\n"))
		testing.expect(t, strings.contains(text, "*MESH_TVERT 0 0 1 0\n"))
		testing.expect(t, strings.contains(string(files[1].data), "textures/common/clip"))
		if target == .Quake3_MAP {
			testing.expect_value(t, doc.entities[0].class_name, "misc_model")
			flags, _ := ir.property_string(doc.entities[1].props[:], "spawnflags")
			testing.expect_value(t, flags, "2")
			testing.expect_value(t, doc.entities[2].angles, geom.Vec3{0, 90, 0})
		} else {
			testing.expect_value(t, doc.entities[0].class_name, "func_static")
			rotation, _ := ir.property_string(doc.entities[2].props[:], "rotation")
			testing.expect_value(t, rotation, "0 1 0 -1 0 0 0 0 1")
		}
	}
}
