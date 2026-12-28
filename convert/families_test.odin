package convert

import "core:strings"
import "core:testing"
import "../diag"
import "../geom"
import "../ir"
import "../profile"
import "../vmf"
import "../xform"

// arch is a 3x3 patch over 64 x 64 units whose middle column rises.
@(private = "file")
arch :: proc() -> ir.Patch {
	p := ir.Patch{id = "1", width = 3, height = 3, material = "base/curve"}
	for y in 0 ..< 3 {
		for x in 0 ..< 3 {
			append(&p.points, ir.Patch_Point{{f64(x) * 32, f64(y) * 32, x == 1 ? 64 : 0}, {f64(x) / 2, f64(y) / 2}})
		}
	}
	return p
}

@(private = "file")
doc_with_arch :: proc() -> ir.Document {
	doc := ir.init_document(.Quake3_MAP, xform.id_tech_3())
	append(&doc.world.patches, ir.add_patch(&doc, arch()))
	return doc
}

@(private = "file")
displaced_face :: proc(doc: ^ir.Document) -> ^ir.Face {
	for &brush in doc.brushes {
		for &face in brush.faces {
			if face.grid != nil {
				return &face
			}
		}
	}
	return nil
}

has_code :: proc(d: ^diag.Diagnostics, code: string) -> bool {
	for item in d.items {
		if item.code == code {
			return true
		}
	}
	return false
}

@(test)
test_patch_becomes_a_displacement_on_the_curve :: proc(t: ^testing.T) {
	doc := doc_with_arch()
	p := arch()
	d := diag.init()
	patches_to_displacements(&doc, &d)
	testing.expect_value(t, len(doc.world.patches), 0)
	testing.expect_value(t, len(doc.world.brushes), 1)
	face := displaced_face(&doc)
	testing.expect(t, face != nil)
	testing.expect(t, geom.dot(face.plane.normal, {0, 0, 1}) > 0.99, "the front is column x row")
	n := ir.grid_side(face.grid)
	for i in 0 ..< n {
		for j in 0 ..< n {
			want := patch_at(&p, f64(j) / f64(n - 1), f64(i) / f64(n - 1))
			testing.expect(t, geom.approx_equal(face.grid.points[i * n + j], want.position, 1e-9))
			s, v := ir.texel_at(face.uv, ir.grid_base(face.grid, i, j))
			testing.expect(t, abs(s - want.st[0]) < 1e-9 && abs(v - want.st[1]) < 1e-9)
		}
	}
	// The curve peaks at half the height of its control point.
	testing.expect(t, abs(face.grid.points[n / 2].z - 32) < 1e-9)
}

// Written as VMF and read back, every vertex of the grid is where it was.
@(test)
test_displacement_survives_vmf :: proc(t: ^testing.T) {
	doc := doc_with_arch()
	d := diag.init()
	patches_to_displacements(&doc, &d)
	texel_projections(&doc, &d)
	text := vmf.export_document(&doc, &d)
	back, back_d := vmf.import_document(text, "arch.vmf")
	testing.expect(t, !diag.has_errors(&back_d))
	a, b := displaced_face(&doc), displaced_face(&back)
	testing.expect(t, b != nil, "the dispinfo was not read")
	if b == nil {
		return
	}
	testing.expect_value(t, b.grid.power, a.grid.power)
	for p, i in a.grid.points {
		testing.expectf(t, geom.approx_equal(p, b.grid.points[i], 1e-3), "vertex %d moved from %v to %v", i, p, b.grid.points[i])
	}
}

@(test)
test_displacement_becomes_a_patch_through_its_vertices :: proc(t: ^testing.T) {
	doc := doc_with_arch()
	d := diag.init()
	patches_to_displacements(&doc, &d)
	grid := displaced_face(&doc).grid
	displacements_to_patches(&doc, &d)
	testing.expect_value(t, len(doc.world.brushes), 0)
	testing.expect_value(t, len(doc.world.patches), 1)
	p := &doc.patches[doc.world.patches[0]]
	n := ir.grid_side(grid)
	for i in 0 ..< n {
		for j in 0 ..< n {
			testing.expect(t, geom.approx_equal(patch_at(p, f64(j) / 2, f64(i) / 2).position, grid.points[i * n + j], 1e-9))
		}
	}
}

// vbsp refuses a displacement with a triangle that has no area.
@(test)
test_a_curve_closed_to_a_point_is_opened :: proc(t: ^testing.T) {
	doc := doc_with_arch()
	for x in 0 ..< 3 {
		doc.patches[0].points[x].position = {32, 0, 0}
	}
	d := diag.init()
	patches_to_displacements(&doc, &d)
	grid := displaced_face(&doc).grid
	testing.expect(t, smallest_triangle(grid, grid.points[:]) >= MIN_TRIANGLE)
	testing.expect(t, geom.length(geom.sub(grid.points[0], {32, 0, 0})) < 4, "the opening must stay small")
}

@(test)
test_chunks_land_on_the_joints :: proc(t: ^testing.T) {
	c := chunks(7, 4)
	defer delete(c)
	testing.expect_value(t, len(c), 3)
	testing.expect_value(t, c[0], [2]int{0, 4})
	testing.expect_value(t, c[1], [2]int{4, 2})
	testing.expect_value(t, c[2], [2]int{6, 1})
}

QUAKE_ENTITIES :: `{
"classname" "worldspawn"
{
( 0 64 64 ) ( 64 64 64 ) ( 64 0 64 ) common/caulk 0 0 0 0.5 0.5 134217728 0 0
( 64 0 0 ) ( 64 64 0 ) ( 0 64 0 ) base/floor 0 0 0 0.5 0.5 134217728 0 0
( 64 0 64 ) ( 64 64 64 ) ( 64 64 0 ) skies/blue 0 0 0 0.5 0.5 134217728 0 0
( 0 0 0 ) ( 0 64 0 ) ( 0 64 64 ) base/wall 0 0 0 0.5 0.5 134217728 0 0
( 64 64 0 ) ( 64 64 64 ) ( 0 64 64 ) base/wall 0 0 0 0.5 0.5 134217728 0 0
( 0 0 64 ) ( 64 0 64 ) ( 64 0 0 ) base/wall 0 0 0 0.5 0.5 134217728 0 0
}
}
{
"classname" "team_CTF_redspawn"
"origin" "0 0 124"
"angle" "90"
}
{
"classname" "light"
"origin" "0 0 128"
"light" "400"
"_color" "1 0.5 0"
}
{
"classname" "light"
"origin" "0 0 128"
"light" "200"
"target" "spot"
"radius" "128"
}
{
"classname" "info_null"
"origin" "0 0 0"
"targetname" "spot"
}
{
"classname" "func_door"
"angle" "-1"
}
{
"classname" "item_quad"
"origin" "8 8 8"
}
`

@(private)
entity_named :: proc(doc: ^ir.Document, class_name: string) -> ^ir.Entity {
	for &e in doc.entities {
		if e.class_name == class_name {
			return &e
		}
	}
	return nil
}

@(private)
expect_key :: proc(t: ^testing.T, e: ^ir.Entity, key, want: string, loc := #caller_location) {
	if e == nil {
		testing.expect(t, false, "the entity is missing", loc = loc)
		return
	}
	value, _ := ir.property_string(e.props[:], key)
	testing.expectf(t, value == want, "%s is %q, not %q", key, value, want, loc = loc)
}

@(test)
test_quake_entities_become_source_entities :: proc(t: ^testing.T) {
	r := convert_text(QUAKE_ENTITIES, "test.map", {to = .Source_VMF})
	testing.expect(t, r.ok)
	spawn := entity_named(&r.doc, "info_player_terrorist")
	testing.expect(t, spawn != nil)
	if spawn != nil {
		// 24 units above the floor in Quake; standing on it, plus one, in Source.
		testing.expect_value(t, spawn.origin.z, 101)
		testing.expect_value(t, spawn.angles.y, 90)
	}
	expect_key(t, entity_named(&r.doc, "light"), "_light", "255 128 0 300")
	spot := entity_named(&r.doc, "light_spot")
	expect_key(t, spot, "pitch", "-90")
	expect_key(t, spot, "_cone", "45")
	expect_key(t, entity_named(&r.doc, "func_door"), "movedir", "-90 0 0")
	testing.expect(t, entity_named(&r.doc, "item_quad") != nil, "an unknown class is kept")
	testing.expect(t, has_code(&r.diagnostics, "convert.unmapped-class"), "and reported")
	testing.expect(t, entity_named(&r.doc, "func_detail") != nil, "the detail bit becomes an entity")
	testing.expect_value(t, r.doc.brushes[0].faces[0].material, "TOOLS/TOOLSNODRAW")
	testing.expect_value(t, r.doc.brushes[0].faces[1].material, "base/floor")
	testing.expect_value(t, r.doc.brushes[0].faces[2].material, "TOOLS/TOOLSSKYBOX")
	_, seals := count_world_brushes(&r.doc)
	testing.expect_value(t, seals, 0)
}

@(test)
test_quake_entities_come_back_from_source :: proc(t: ^testing.T) {
	there := convert_text(QUAKE_ENTITIES, "test.map", {to = .Source_VMF})
	r := convert_text(there.output, "test.vmf", {to = .Quake3_MAP})
	testing.expect(t, r.ok)
	testing.expect(t, r.doc.brushes[0].detail)
	testing.expect_value(t, len(r.doc.world.brushes), 1)
	testing.expect_value(t, r.doc.brushes[0].faces[0].material, "common/caulk")
	spawn := entity_named(&r.doc, "team_CTF_redspawn")
	testing.expect(t, spawn != nil && spawn.origin.z == 125)
	light := entity_named(&r.doc, "light")
	expect_key(t, light, "light", "400")
	expect_key(t, entity_named(&r.doc, "func_door"), "angle", "-1")
	// The spot aims at a point below it again.
	aimed := false
	for e in r.doc.entities {
		if name, ok := ir.property_string(e.props[:], "targetname"); ok && strings.has_prefix(name, "mapconv_spot_") {
			aimed = e.origin.z < 1 && abs(e.origin.x) < 1e-6
		}
	}
	testing.expect(t, aimed)
}

@(test)
test_a_model_made_of_skip_keeps_its_shape :: proc(t: ^testing.T) {
	doc: ir.Document
	context.allocator = context.temp_allocator
	contents := [4]f64{0, 1, 0, 0}
	for c in contents {
		brush: ir.Brush
		ir.push_property(&brush.props, "map.contents", c)
		append(&brush.faces, ir.Face{material = "TOOLS/TOOLSSKIP"})
		append(&doc.brushes, brush)
	}
	append(&doc.brushes[3].faces, ir.Face{material = "base/floor"})
	for class, i in ([4]string{"func_brush", "func_brush", "trigger_once", "func_brush"}) {
		entity := ir.Entity{class_name = class}
		append(&entity.brushes, i)
		append(&doc.entities, entity)
	}
	testing.expect_value(t, models_of_skip(&doc), 3)
	testing.expect_value(t, doc.brushes[0].faces[0].material, "TOOLS/TOOLSNODRAW")
	testing.expect_value(t, doc.brushes[2].faces[0].material, "TOOLS/TOOLSTRIGGER")
	testing.expect_value(t, doc.brushes[3].faces[0].material, "TOOLS/TOOLSSKIP")
	expect_key(t, &doc.entities[0], "Solidity", "1")
	_, set := ir.find_property(doc.entities[1].props[:], "Solidity")
	testing.expect(t, !set, "a solid one stays solid")
}

@(test)
test_an_invisible_brush_with_a_ladder_side_is_all_ladder :: proc(t: ^testing.T) {
	brush, wall: ir.Brush
	defer delete(brush.faces)
	defer delete(wall.faces)
	append(&brush.faces, ir.Face{material = "TOOLS/TOOLSPLAYERCLIP"}, ir.Face{material = "TOOLS/TOOLSINVISIBLELADDER"})
	append(&wall.faces, ir.Face{material = "base/wall"}, ir.Face{material = "TOOLS/TOOLSINVISIBLELADDER"})
	testing.expect(t, ladder_brush(&brush))
	testing.expect_value(t, brush.faces[0].material, "TOOLS/TOOLSINVISIBLELADDER")
	testing.expect(t, !ladder_brush(&brush), "nothing left to do")
	testing.expect(t, !ladder_brush(&wall), "a drawn wall keeps its sides")
	testing.expect_value(t, wall.faces[0].material, "base/wall")
}

// tool_cube is a cube of one texture, as a Source map holds it.
@(private = "file")
tool_text :: proc(t: ^testing.T, tool: string, to: ir.Format) -> string {
	doc := ir.init_document(.Source_VMF, xform.source_1())
	for material, i in ([]string{"BRICK/WALL", tool}) {
		b := ir.make_brush(i == 0 ? "1" : "2", .Add)
		for n in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
			append(&b.faces, ir.make_face({n, 32 + n.x * f64(i) * 128}, ir.default_tex_projection(), material))
		}
		ir.derive_windings(&b)
		append(&doc.world.brushes, ir.add_brush(&doc, b))
	}
	d := diag.init()
	source := vmf.export_document(&doc, &d)
	testing.expect(t, !diag.has_errors(&d))
	r := convert_text(source, "x.vmf", {to = to})
	testing.expect(t, r.ok)
	return r.output
}

@(test)
test_source_tools_get_the_name_with_the_same_meaning :: proc(t: ^testing.T) {
	Row :: struct {
		tool, doom, quake: string,
	}
	for row in ([]Row {
		{"TOOLS/TOOLSSKYBOX", "textures/skies/desert", "skies/blacksky"},
		{"TOOLS/TOOLSPLAYERCLIP", "textures/common/player_clip", "common/clip"},
		{"TOOLS/TOOLSNPCCLIP", "textures/common/monster_clip", "common/clipmonster"},
		{"TOOLS/TOOLSCLIP", "textures/common/full_clip", "common/full_clip"},
		{"TOOLS/TOOLSTRIGGER", "textures/common/trigger", "common/trigger"},
		{"TOOLS/TOOLSNODRAW", "textures/common/caulk", "common/caulk"},
		{"TOOLS/TOOLSINVISIBLE", "textures/common/nodrawsolid", "common/invisible"},
	}) {
		doom, quake := tool_text(t, row.tool, .Doom3_MAP), tool_text(t, row.tool, .Quake3_MAP)
		testing.expectf(t, strings.contains(doom, ir.concat("\"", row.doom, "\"")), "%s in Doom 3", row.tool)
		testing.expectf(t, strings.contains(quake, ir.concat(" ", row.quake, " ")), "%s in Quake 3", row.tool)
	}
	// Doom 3 has nothing like a hint: a wall in its place would close the room.
	testing.expect_value(t, strings.count(tool_text(t, "TOOLS/TOOLSHINT", .Doom3_MAP), "brushDef3"), 1)
	testing.expect_value(t, strings.count(tool_text(t, "TOOLS/TOOLSHINT", .Quake3_MAP), "common/hint"), 6)
}

@(test)
test_a_sky_is_what_the_compiled_map_says :: proc(t: ^testing.T) {
	doc := ir.init_document(.Quake3_BSP, xform.id_tech_3())
	doc.skies_known = true
	doc.skies["mp/s_space"] = true
	b := ir.make_brush("1", .Add)
	for n, i in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
		face := ir.make_face({n, 32}, ir.default_tex_projection(), i == 0 ? "mp/s_space" : i == 1 ? "desert/decal_psky_groove" : "imperial/grate02")
		face.flags = 4 // in Jedi Academy: hollow metal
		append(&b.faces, face)
	}
	append(&doc.world.brushes, ir.add_brush(&doc, b))
	d := diag.init()
	to_source(&doc, family_of(.IdTech3), .IdTech3, &d)
	testing.expect_value(t, doc.brushes[0].faces[0].material, "TOOLS/TOOLSSKYBOX")
	testing.expect_value(t, doc.brushes[0].faces[1].material, "desert/decal_psky_groove")
	testing.expect_value(t, doc.brushes[0].faces[2].material, "imperial/grate02")
	// Without the compiler's word, the name decides.
	testing.expect(t, profile.is_sky(family_of(.IdTech3), "skies/town"))
	testing.expect(t, !profile.is_sky(family_of(.IdTech3), "base_floor/skylight1"))
}

@(test)
test_call_of_duty_faces_end_in_one_more_number :: proc(t: ^testing.T) {
	text := tool_text(t, "TOOLS/TOOLSPLAYERCLIP", .CoD1_MAP)
	testing.expect_value(t, strings.count(text, " common/clipplayer "), 6)
	for line in strings.split_lines(text, context.temp_allocator) {
		if at := strings.index(line, " common/clipplayer "); at >= 0 {
			// name, two shifts, turn, two scales, and four numbers more
			testing.expect_value(t, len(strings.fields(line[at:], context.temp_allocator)), 10)
		}
	}
	testing.expect(t, strings.contains(tool_text(t, "TOOLS/TOOLSCLIP", .CoD1_MAP), " common/clip "))
	again := convert_text(text, "x.map", {to = .Source_VMF})
	testing.expect(t, again.ok)
}

@(test)
test_fog_is_no_wall_and_a_flame_lets_through :: proc(t: ^testing.T) {
	Row :: struct {
		variant:  string,
		contents: f64,
		world, entities: int,
	}
	for row in ([]Row {
		{"ibsp/46", 0x8000040, 0, 0}, // fog
		{"ibsp/46", 0x28000000, 0, 1}, // a flame
		{"ibsp/46", 0x8000001, 1, 0},
		{"ibsp/46", 0x8, 1, 0}, // lava
		{"rbsp/1", 0x8, 0, 0}, // fog there
		{"rbsp/1", 0x8000, 0, 1},
		{"rbsp/1", 0x4, 1, 0}, // water
	}) {
		doc := ir.init_document(.Quake3_BSP, xform.id_tech_3())
		doc.metadata.variant = row.variant
		b := ir.make_brush("1", .Add)
		for n in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
			append(&b.faces, ir.make_face({n, 32}, ir.default_tex_projection(), "sfx/haze"))
		}
		ir.push_property(&b.props, "map.contents", row.contents)
		append(&doc.world.brushes, ir.add_brush(&doc, b))
		d := diag.init()
		passable_solids(&doc, &d)
		testing.expect_value(t, len(doc.world.brushes), row.world)
		testing.expect_value(t, len(doc.entities), row.entities)
	}
}

@(test)
test_players_do_not_start_inside_the_floor :: proc(t: ^testing.T) {
	Row :: struct {
		format:  ir.Format,
		variant: string,
		height:  f64, // of the source's origin over the floor
	}
	for row in ([]Row{{.Quake3_BSP, "ibsp/46", 24}, {.Quake3_BSP, "fakk/12", 0}, {.CoD1_BSP, "", 0}, {.CoD_Zone, "iwff/5", 0}}) {
		doc := ir.init_document(row.format, xform.id_tech_3())
		doc.metadata.variant = row.variant
		e := ir.make_entity("", "info_player_deathmatch")
		e.origin.z = row.height
		ir.add_entity(&doc, e)
		d := diag.init()
		to_source(&doc, family_of(.IdTech3), .IdTech3, &d)
		testing.expect_value(t, doc.entities[0].origin.z, LIFT)
	}
}
