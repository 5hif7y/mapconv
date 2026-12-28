package convert

import "core:fmt"
import "core:math"
import "core:sort"
import "core:strconv"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"
import "../profile"
import "../quake"

family_of :: proc(e: Engine) -> ^profile.Family {
	#partial switch e {
	case .IdTech3:
		return &profile.FAMILY_ID_TECH_3
	case .GoldSrc:
		return &profile.FAMILY_GOLDSRC
	case .IdTech4:
		return &profile.FAMILY_ID_TECH_4
	case .XRay:
		return &profile.FAMILY_X_RAY
	}
	return nil
}

// QUAKE_TO_SOURCE_LIGHT turns a Quake light value into Source brightness. Quake 3 lights
// a point at distance d with 7500 * light / d^2; Source gives the brightness as the
// value at 100 units, falling with d^2 too.
QUAKE_TO_SOURCE_LIGHT :: 7500.0 / (100.0 * 100.0)

QUAKE_DEFAULT_LIGHT :: 300.0

// LIFT keeps a spawn's hull clear of the floor.
LIFT :: 1.0

Tally :: struct {
	mapped:   map[string]int, // "a -> b (note)"
	unmapped: map[string]int,
}

// to_source rewrites the entities, lights and tool textures of a family as Source 1.
to_source :: proc(doc: ^ir.Document, f: ^profile.Family, engine: Engine, dg: ^diag.Diagnostics) {
	places := make(map[string]geom.Vec3)
	defer delete(places)
	for e in doc.entities {
		if name, ok := ir.property_string(e.props[:], "targetname"); ok {
			places[name] = e.origin
		}
	}
	if engine == .IdTech3 {
		sun_to_source(doc, dg)
	}
	if engine == .IdTech4 {
		id_tech_4_to_source(doc, dg)
	}
	if engine == .XRay {
		xray_to_source(doc, dg)
	}
	tally: Tally
	kept := make([dynamic]ir.Entity, 0, len(doc.entities))
	if engine == .GoldSrc {
		// The list of texture files on the author's disk.
		remove_property(&doc.world.props, "wad")
	}
	for &entity in doc.entities {
		if engine == .GoldSrc && strings.equal_fold(entity.class_name, "func_ladder") {
			retexture(doc, &entity, "TOOLS/TOOLSINVISIBLELADDER")
		} else if engine == .GoldSrc && strings.equal_fold(entity.class_name, "func_monsterclip") {
			retexture(doc, &entity, "TOOLS/TOOLSNPCCLIP")
		}
		if engine == .XRay {
			// Its lights are ready.
		} else if strings.equal_fold(entity.class_name, "light") || (engine == .GoldSrc && strings.has_prefix(entity.class_name, "light_")) || strings.equal_fold(entity.class_name, "lightJunior") || strings.equal_fold(entity.class_name, "dlight") {
			light_to_source(&entity, engine, places)
		}
		if rename(doc, f, &entity, true, &tally) {
			continue
		}
		if strings.has_prefix(entity.class_name, "info_player_") {
			entity.origin.z -= spawn_height(doc, f) - LIFT
		}
		direction_to_source(&entity)
		append(&kept, entity)
	}
	doc.entities = kept
	report_tally(&tally, dg)

	changed := 0
	swap_material :: proc(doc: ^ir.Document, f: ^profile.Family, material: ^string) -> bool {
		if doc.skies_known ? doc.skies[material^] : profile.is_sky(f, material^) {
			material^ = "TOOLS/TOOLSSKYBOX"
			return true
		}
		if tool, ok := profile.family_tool_to_source(f, material^); ok {
			material^ = tool
			return true
		}
		return false
	}
	hidden := 0
	for &brush in doc.brushes {
		for &face in brush.faces {
			if swap_material(doc, f, &face.material) {
				changed += 1
			} else if _, unseen := ir.find_property(face.props[:], "map.hidden"); unseen {
				// The source compiler found that nobody can see it.
				face.material = "TOOLS/TOOLSNODRAW"
				hidden += 1
			}
		}
	}
	if engine == .IdTech3 {
		if n := walls_by_contents(doc); n > 0 {
			diag.info(dg, "convert.invisible-walls", fmt.aprintf("%d invisible brush(es) stop only what their contents say, or are climbed on every side if one was a ladder", n))
		}
	}
	if engine == .IdTech3 {
		passable_solids(doc, dg)
	}
	if n := models_of_skip(doc); n > 0 {
		diag.info(dg, "convert.skip-models", fmt.aprintf("%d moving object(s) made only of invisible brushes keep their shape as trigger or nodraw brushes", n))
	}
	if n := drop_unseen_volumes(doc); n > 0 {
		diag.info(dg, "convert.unseen-volumes", fmt.aprintf("%d solid(s) of the level that neither show nor stop anything were left out", n))
	}
	if hidden > 0 {
		diag.info(dg, "convert.hidden-sides", fmt.aprintf("%d brush side(s) the source map does not draw get the nodraw texture", hidden))
	}
	for &patch in doc.patches {
		changed += swap_material(doc, f, &patch.material) ? 1 : 0
	}
	for &mesh in doc.meshes {
		for &section in mesh.sections {
			changed += swap_material(doc, f, &section.material) ? 1 : 0
		}
	}
	if changed > 0 {
		diag.info(dg, "convert.tool-textures", fmt.aprintf("%d face(s) with compiler or sky textures renamed to Source's", changed))
	}
}

// spawn_height is how far above the floor a map of this game puts its players. F.A.K.K. 2
// stands them on their origin, unlike the rest of the family. Call of Duty drops them, from
// anywhere between the floor and a few units up, so its places are taken as they are.
spawn_height :: proc(doc: ^ir.Document, f: ^profile.Family) -> f64 {
	if is_call_of_duty(doc) || strings.has_prefix(doc.metadata.variant, "fakk") {
		return 0
	}
	return f.spawn_height
}

is_call_of_duty :: proc(doc: ^ir.Document) -> bool {
	return doc.metadata.format == .CoD1_BSP || doc.metadata.format == .CoD_Zone
}

// walls_by_contents reads what an invisible brush of a compiled map stops. The name of its
// texture says it too, but every game adds names of its own.
walls_by_contents :: proc(doc: ^ir.Document) -> (changed: int) {
	SOLID :: 0x1
	players, monsters, shots: u32 = 0x10000, 0x20000, 0
	switch {
	case is_call_of_duty(doc):
		shots = 0x80 | 0x2000 // things thrown, and shots
	case strings.has_prefix(doc.metadata.variant, "rbsp"):
		players, monsters, shots = 0x10, 0x20, 0x80
	}
	next_brush: for &brush in doc.brushes {
		value, known := ir.property_f64(brush.props[:], "map.contents")
		contents := u32(i64(value))
		if ladder_brush(&brush) {
			changed += 1
			continue
		}
		if !known || contents & SOLID != 0 {
			continue
		}
		wall := ""
		switch {
		case contents & players != 0 && contents & monsters != 0:
			wall = "TOOLS/TOOLSCLIP"
		case contents & players != 0:
			wall = "TOOLS/TOOLSPLAYERCLIP"
		case contents & monsters != 0:
			wall = "TOOLS/TOOLSNPCCLIP"
		case contents & shots != 0:
			wall = "TOOLS/TOOLSBLOCKBULLETS"
		case:
			continue
		}
		same := true
		for face in brush.faces {
			if !strings.has_prefix(face.material, "TOOLS/") || face.material == "TOOLS/TOOLSINVISIBLELADDER" {
				continue next_brush
			}
			same &&= face.material == wall
		}
		if same {
			continue
		}
		for &face in brush.faces {
			face.material = wall
		}
		changed += 1
	}
	return
}

// passable_solids takes care of the solids of a compiled map that stop nothing. The contents
// say so, and other engines go by the texture or by the entity: fog would fill its room with
// a wall, and a flame would be one.
passable_solids :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	// What says nothing about stopping: detail, structure, translucency, and who opens it.
	SILENT :: 0xF8000000
	fog_bit, opaque: u32 = 0x40, 0
	if strings.has_prefix(doc.metadata.variant, "rbsp") {
		// Jedi Academy marks what light does not cross.
		fog_bit, opaque = 0x8, 0x8000
	}
	kept, fogs, shown := 0, 0, 0
	for number in doc.world.brushes {
		brush := &doc.brushes[number]
		value, known := ir.property_f64(brush.props[:], "map.contents")
		contents := u32(i64(value)) & ~u32(SILENT)
		drawn := false
		for face in brush.faces {
			drawn ||= !strings.has_prefix(face.material, "TOOLS/")
		}
		if known && drawn && contents & fog_bit != 0 && contents & 1 == 0 && !is_call_of_duty(doc) {
			fogs += 1
			continue
		}
		if known && drawn && contents & ~opaque == 0 {
			brush.detail = false
			e := ir.make_entity("", "func_illusionary")
			append(&e.brushes, number)
			ir.add_entity(doc, e)
			shown += 1
			continue
		}
		doc.world.brushes[kept] = number
		kept += 1
	}
	resize(&doc.world.brushes, kept)
	if fogs > 0 {
		diag.warn(dg, "convert.fog-dropped", fmt.aprintf("%d fog volume(s) were left out; no other engine has fog inside a solid", fogs))
	}
	if shown > 0 {
		diag.info(dg, "convert.passable-solids", fmt.aprintf("%d solid(s) that are drawn and stop nobody became func_illusionary", shown))
	}
}

// ladder_brush makes a whole invisible brush a ladder when one side is: vbsp stops at a
// detail brush whose sides disagree on it ("Bad detail brush side").
ladder_brush :: proc(brush: ^ir.Brush) -> bool {
	LADDER :: "TOOLS/TOOLSINVISIBLELADDER"
	ladders := 0
	for face in brush.faces {
		if !strings.has_prefix(face.material, "TOOLS/") {
			return false
		}
		ladders += face.material == LADDER ? 1 : 0
	}
	if ladders == 0 || ladders == len(brush.faces) {
		return false
	}
	for &face in brush.faces {
		face.material = LADDER
	}
	return true
}

// drop_unseen_volumes takes out the solids of the level that nobody sees or touches: they
// spoke to the game or to a compiler. Outside an entity another engine makes them walls.
drop_unseen_volumes :: proc(doc: ^ir.Document) -> (dropped: int) {
	kept := 0
	for number in doc.world.brushes {
		brush := &doc.brushes[number]
		value, known := ir.property_f64(brush.props[:], "map.contents")
		// Solid, and what the clips of each game stop, liquids included.
		inert := known && u32(i64(value)) & ~u32(0xF8000000) == 0
		tools := len(brush.faces) > 0
		triggers := tools
		for face in brush.faces {
			tools &&= strings.has_prefix(face.material, "TOOLS/") || strings.has_prefix(face.material, "common/")
			triggers &&= face.material == "TOOLS/TOOLSTRIGGER"
			// These speak to Source's compiler too.
			switch face.material {
			case "TOOLS/TOOLSHINT", "TOOLS/TOOLSSKIP", "TOOLS/TOOLSAREAPORTAL", "TOOLS/TOOLSINVISIBLELADDER", "TOOLS/TOOLSSKYBOX":
				tools = false
			}
		}
		if triggers || inert && tools {
			dropped += 1
			continue
		}
		doc.world.brushes[kept] = number
		kept += 1
	}
	resize(&doc.world.brushes, kept)
	return
}

// models_of_skip repaints the entities whose brushes are all skip or hint. vbsp throws
// those brushes away and then stops, because the entity has no model left ("has no head node").
models_of_skip :: proc(doc: ^ir.Document) -> (changed: int) {
	next_entity: for &entity in doc.entities {
		if len(entity.brushes) == 0 {
			continue
		}
		solid := false
		for i in entity.brushes {
			for face in doc.brushes[i].faces {
				if face.material != "TOOLS/TOOLSSKIP" && face.material != "TOOLS/TOOLSHINT" {
					continue next_entity
				}
			}
			value, known := ir.property_f64(doc.brushes[i].props[:], "map.contents")
			solid ||= !known || u32(i64(value)) & 0x1 != 0
		}
		trigger := strings.has_prefix(entity.class_name, "trigger_")
		for i in entity.brushes {
			for &face in doc.brushes[i].faces {
				face.material = trigger ? "TOOLS/TOOLSTRIGGER" : "TOOLS/TOOLSNODRAW"
			}
		}
		if _, set := ir.find_property(entity.props[:], "Solidity"); !solid && !set && entity.class_name == "func_brush" {
			// 1: never solid.
			ir.push_property(&entity.props, "Solidity", "1")
		}
		changed += 1
	}
	return
}

// from_source is the way back.
from_source :: proc(doc: ^ir.Document, f: ^profile.Family, engine: Engine, dg: ^diag.Diagnostics) {
	if engine == .IdTech4 {
		drop_compiler_solids(doc, dg)
	}
	tally: Tally
	kept := make([dynamic]ir.Entity, 0, len(doc.entities))
	outputs := 0
	for &entity in doc.entities {
		if strings.equal_fold(entity.class_name, "func_detail") {
			for i in entity.brushes {
				doc.brushes[i].detail = true
			}
			give_to_world(doc, &entity)
			continue
		}
		for x in entity.extensions {
			outputs += x.name == "vmf.block:connections" ? 1 : 0
		}
		if strings.has_prefix(entity.class_name, "light") {
			light_from_source(&entity, engine, doc, &kept)
		}
		if strings.has_prefix(entity.class_name, "info_player_") {
			entity.origin.z += f.spawn_height
		}
		if engine == .IdTech4 && strings.equal_fold(entity.class_name, "func_illusionary") {
			set_text(&entity, "solid", "0")
		}
		if rename(doc, f, &entity, false, &tally) {
			continue
		}
		direction_from_source(&entity)
		append(&kept, entity)
	}
	doc.entities = kept
	report_tally(&tally, dg)
	if outputs > 0 {
		diag.warn(dg, "convert.outputs-dropped", fmt.aprintf("%d entit(ies) lose their Source outputs; the target family links entities by name only", outputs))
	}
	changed := 0
	for &brush in doc.brushes {
		for &face in brush.faces {
			if tool, ok := profile.family_tool_from_source(f, face.material); ok {
				face.material = tool
				changed += 1
			}
		}
	}
	for &patch in doc.patches {
		if tool, ok := profile.family_tool_from_source(f, patch.material); ok {
			patch.material = tool
			changed += 1
		}
	}
	if changed > 0 {
		diag.info(dg, "convert.tool-textures", fmt.aprintf("%d face(s) with compiler textures renamed to the target's", changed))
	}
	if engine == .IdTech4 {
		if n, objects := details_to_objects(doc); n > 0 {
			diag.info(dg, "convert.detail-objects", fmt.aprintf("%d detail solid(s) became %d func_static object(s): Doom 3 has no detail, and as solids of the world they would divide it", n, objects))
		}
		names_from_source(doc)
	}
}

// DETAIL_CELL is the side of the blocks of the world whose detail makes one object, so that
// what is far away is not drawn with what is near.
DETAIL_CELL :: 1024.0

// details_to_objects takes the detail out of the solids that divide and close the level, as
// the authors of Doom 3 do.
details_to_objects :: proc(doc: ^ir.Document) -> (solids, objects: int) {
	cells := make(map[[3]int]int)
	defer delete(cells)
	kept := make([dynamic]int, 0, len(doc.world.brushes))
	for number in doc.world.brushes {
		brush := &doc.brushes[number]
		if !brush.detail {
			append(&kept, number)
			continue
		}
		box := ir.brush_bounds(brush)
		middle := geom.mul(geom.add(box.min, box.max), 0.5 / DETAIL_CELL)
		cell := [3]int{int(math.floor(middle.x)), int(math.floor(middle.y)), int(math.floor(middle.z))}
		at, seen := cells[cell]
		if !seen {
			at = len(doc.entities)
			cells[cell] = at
			ir.add_entity(doc, ir.make_entity("", "func_static"))
			objects += 1
		}
		brush.detail = false
		append(&doc.entities[at].brushes, number)
		solids += 1
	}
	delete(doc.world.brushes)
	doc.world.brushes = kept
	return
}

// drop_compiler_solids leaves out the solids that only direct Source's compiler. Doom 3 has
// no texture for them, and any other one would make them walls.
drop_compiler_solids :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	directs :: proc(brush: ^ir.Brush) -> bool {
		named := false
		for face in brush.faces {
			switch face.material {
			case "TOOLS/TOOLSHINT", "TOOLS/TOOLSSKIP", "TOOLS/TOOLSAREAPORTAL", "TOOLS/TOOLSORIGIN", "TOOLS/TOOLSBLOCK_LOS":
				named = true
			case "TOOLS/TOOLSNODRAW":
			case:
				return false
			}
		}
		return named
	}
	left_out := 0
	sift :: proc(doc: ^ir.Document, list: ^[dynamic]int) -> (dropped: int) {
		kept := 0
		for number in list {
			if directs(&doc.brushes[number]) {
				dropped += 1
				continue
			}
			list[kept] = number
			kept += 1
		}
		resize(list, kept)
		return
	}
	left_out += sift(doc, &doc.world.brushes)
	entities := 0
	for &e in doc.entities {
		n := sift(doc, &e.brushes)
		left_out += n
		if n > 0 && len(e.brushes) + len(e.patches) + len(e.meshes) == 0 {
			continue // nothing else described it
		}
		doc.entities[entities] = e
		entities += 1
	}
	resize(&doc.entities, entities)
	if left_out > 0 {
		diag.info(dg, "convert.compiler-solids", fmt.aprintf("%d hint, skip, area portal and origin solid(s) were left out; Doom 3 divides its maps with visportal textures, which have to be placed by hand", left_out))
	}
}

// retexture turns an entity's solids into world detail of one compiler texture.
retexture :: proc(doc: ^ir.Document, e: ^ir.Entity, material: string) {
	for i in e.brushes {
		doc.brushes[i].detail = true
		for &face in doc.brushes[i].faces {
			face.material = material
		}
	}
}

// origin_brushes moves the pivot of each brush entity into a small brush, which is how
// the Quake family writes it; an "origin" key would displace the entity there.
origin_brushes :: proc(doc: ^ir.Document, material: string) -> (added: int) {
	HALF :: 8.0
	next_entity: for &e in doc.entities {
		if e.origin == geom.VEC3_ZERO || len(e.brushes) + len(e.patches) == 0 {
			continue
		}
		origin := e.origin
		e.origin = geom.VEC3_ZERO
		remove_property(&e.props, "origin")
		for i in e.brushes {
			if len(doc.brushes[i].faces) > 0 && strings.equal_fold(doc.brushes[i].faces[0].material, material) {
				continue next_entity
			}
		}
		brush := ir.make_brush(fmt.aprintf("%d", len(doc.brushes) + 1), .Add)
		for n in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
			append(&brush.faces, ir.make_face({n, geom.dot(n, origin) + HALF}, quake.classic_projection(n, {0, 0}, 0, {1, 1}), material))
		}
		ir.derive_windings(&brush)
		append(&e.brushes, ir.add_brush(doc, brush))
		added += 1
	}
	return
}

give_to_world :: proc(doc: ^ir.Document, e: ^ir.Entity) {
	append(&doc.world.brushes, ..e.brushes[:])
	append(&doc.world.patches, ..e.patches[:])
	append(&doc.world.meshes, ..e.meshes[:])
}

// rename maps the class and returns true when the entity is gone.
rename :: proc(doc: ^ir.Document, f: ^profile.Family, e: ^ir.Entity, to_source: bool, tally: ^Tally) -> bool {
	target, note, found := profile.family_class(f, e.class_name, to_source)
	if !found {
		tally.unmapped[e.class_name] += 1
		return false
	}
	if target == e.class_name {
		return false
	}
	if target == "" {
		give_to_world(doc, e)
		tally.mapped[fmt.aprintf("%s -> world%s%s", e.class_name, note == "" ? "" : ": ", note)] += 1
		return true
	}
	tally.mapped[fmt.aprintf("%s -> %s%s%s", e.class_name, target, note == "" ? "" : ": ", note)] += 1
	e.class_name = target
	return false
}

report_tally :: proc(t: ^Tally, dg: ^diag.Diagnostics) {
	sorted :: proc(m: map[string]int) -> []string {
		keys := make([dynamic]string, 0, len(m))
		for k in m {
			append(&keys, k)
		}
		sort.quick_sort(keys[:])
		return keys[:]
	}
	for k in sorted(t.mapped) {
		diag.info(dg, "convert.class-mapped", fmt.aprintf("%d x %s", t.mapped[k], k))
	}
	for k in sorted(t.unmapped) {
		diag.warn(dg, "convert.unmapped-class", fmt.aprintf("%d x '%s' has no counterpart; the class name is kept", t.unmapped[k], k))
	}
	delete(t.mapped)
	delete(t.unmapped)
}

remove_property :: proc(props: ^[dynamic]ir.Property, key: string) {
	for i := len(props) - 1; i >= 0; i -= 1 {
		if strings.equal_fold(props[i].key, key) {
			ordered_remove(props, i)
		}
	}
}

set_text :: proc(e: ^ir.Entity, key, value: string) {
	remove_property(&e.props, key)
	ir.push_property(&e.props, key, value, value)
}

MOVERS := []string{"func_door", "func_button", "trigger_push", "func_water", "func_conveyor", "momentary_door"}

is_mover :: proc(class_name: string) -> bool {
	for m in MOVERS {
		if strings.equal_fold(m, class_name) {
			return true
		}
	}
	return false
}

// direction_to_source: Quake gives movers and actors one "angle". Source movers read
// "movedir", and everything else "angles".
direction_to_source :: proc(e: ^ir.Entity) {
	angle, has_angle := ir.find_property(e.props[:], "angle")
	_, has_angles := ir.find_property(e.props[:], "angles")
	if !has_angle && !has_angles {
		return
	}
	_ = angle
	if is_mover(e.class_name) {
		set_text(e, "movedir", geom.vec3_string(e.angles))
		remove_property(&e.props, "angles")
		e.angles = geom.VEC3_ZERO
	}
	remove_property(&e.props, "angle")
}

direction_from_source :: proc(e: ^ir.Entity) {
	text, ok := ir.property_string(e.props[:], "movedir")
	if !ok {
		return
	}
	direction, _ := ir.parse_vec3_loose(text)
	remove_property(&e.props, "movedir")
	remove_property(&e.props, "angles")
	e.angles = geom.VEC3_ZERO
	value := geom.f64_string(direction.y)
	if direction.x == -90 {
		value = "-1"
	} else if direction.x == 90 {
		value = "-2"
	}
	set_text(e, "angle", value)
}

// sun_to_source reads Call of Duty's sun, which its world carries, as light_environment.
// "sundirection" aims at the sun. The strengths are lightmap values where 1 is full
// white; `diffusefraction` of the sun comes from the whole sky.
sun_to_source :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	props := doc.world.props[:]
	aim, has_sun := ir.property_string(props, "sundirection")
	if !has_sun {
		return
	}
	angles, _ := ir.parse_vec3_loose(aim)
	number :: proc(props: []ir.Property, key: string, missing: f64) -> f64 {
		text, ok := ir.property_string(props, key)
		return ok ? parse_number(text) : missing
	}
	strength := number(props, "sunlight", 1)
	ambient := number(props, "ambient", 0)
	diffuse := clamp(number(props, "diffusefraction", 0), 0, 1)
	color :: proc(props: []ir.Property, key: string, missing: geom.Vec3) -> geom.Vec3 {
		c := missing
		if text, ok := ir.property_string(props, key); ok {
			c, _ = ir.parse_vec3_loose(text)
		}
		peak := max(c.x, c.y, c.z)
		return peak > 0 ? geom.div(c, peak) : {1, 1, 1}
	}
	sun := color(props, "suncolor", {1, 1, 1})
	sky := color(props, "sundiffusecolor", sun)
	e := ir.make_entity("", "light_environment")
	// Anywhere inside the map: the spawn points are.
	for other in doc.entities {
		if strings.has_prefix(other.class_name, "info_player_") || strings.has_prefix(other.class_name, "mp_") {
			e.origin = other.origin
			break
		}
	}
	// The light travels away from the sun.
	e.angles = {0, math.mod(angles.y + 180, 360), 0}
	set_text(&e, "angles", geom.vec3_string(e.angles))
	set_text(&e, "pitch", geom.f64_string(angles.x))
	set_text(&e, "_light", light_text(sun, strength * (1 - diffuse) * 255))
	set_text(&e, "_ambient", light_text(sky, (ambient + strength * diffuse) * 255))
	ir.add_entity(doc, e)
	diag.info(dg, "convert.sun", "the sun of the world became light_environment; its brightness is an estimate")
}

// light_text is Source's "red green blue brightness" of a colour from 0 to 1.
light_text :: proc(c: geom.Vec3, brightness: f64) -> string {
	return fmt.aprintf("%d %d %d %d", clamp_byte(c.x * 255), clamp_byte(c.y * 255), clamp_byte(c.z * 255), int(math.round(brightness)))
}

light_to_source :: proc(e: ^ir.Entity, engine: Engine, places: map[string]geom.Vec3) {
	if engine == .GoldSrc {
		// Same meaning, but one number alone is a white light and three carry no
		// brightness, which then is 255.
		if text, ok := ir.property_string(e.props[:], "_light"); ok {
			text = strings.trim_space(text)
			switch len(strings.fields(text, context.temp_allocator)) {
			case 1:
				set_text(e, "_light", fmt.aprintf("255 255 255 %s", text))
			case 3:
				set_text(e, "_light", fmt.aprintf("%s 255", text))
			}
		}
		// GoldSrc's _cone is the inner cone and _cone2 the outer one.
		if inner, ok := ir.property_string(e.props[:], "_cone"); ok {
			outer, has_outer := ir.property_string(e.props[:], "_cone2")
			// The compiler takes an outer cone narrower than the inner one as equal.
			if !has_outer || parse_number(outer) < parse_number(inner) {
				outer = inner
			}
			set_text(e, "_inner_cone", inner)
			set_text(e, "_cone", outer)
			remove_property(&e.props, "_cone2")
		}
		return
	}
	color := geom.Vec3{1, 1, 1}
	if c, ok := ir.property_vec3(e.props[:], "_color"); ok {
		color = c
	}
	if peak := max(color.x, color.y, color.z); peak > 0 {
		color = geom.div(color, peak)
	}
	brightness: f64
	if engine == .IdTech4 {
		// id Tech 4 lights a box and the material sets the falloff: use the box as reach.
		radius := geom.Vec3{300, 300, 300}
		if r, ok := ir.property_vec3(e.props[:], "light_radius"); ok {
			radius = r
		}
		reach := (abs(radius.x) + abs(radius.y) + abs(radius.z)) / 3
		brightness = reach
		set_text(e, "_zero_percent_distance", geom.f64_string(math.round(reach)))
		set_text(e, "_fifty_percent_distance", geom.f64_string(math.round(reach / 2)))
		remove_property(&e.props, "light_radius")
	} else {
		value, ok := ir.property_f64(e.props[:], "light")
		if !ok || value == 0 {
			value = QUAKE_DEFAULT_LIGHT
		}
		brightness = value * QUAKE_TO_SOURCE_LIGHT
		remove_property(&e.props, "light")
	}
	set_text(e, "_light", fmt.aprintf("%d %d %d %d", clamp_byte(color.x * 255), clamp_byte(color.y * 255), clamp_byte(color.z * 255), int(math.round(brightness))))
	remove_property(&e.props, "_color")
	target, has_target := ir.property_string(e.props[:], "target")
	if !has_target || engine != .IdTech3 {
		return
	}
	aim, found := places[target]
	if !found {
		return
	}
	// A Quake light with a target is a spot; "radius" is the cone's at the target.
	d := geom.sub(aim, e.origin)
	flat := math.hypot(d.x, d.y)
	distance := geom.length(d)
	if distance < 1 {
		return
	}
	radius, has_radius := ir.property_f64(e.props[:], "radius")
	if !has_radius || radius == 0 {
		radius = 64
	}
	cone := math.to_degrees(math.atan2(radius, distance))
	e.class_name = "light_spot"
	e.angles = {0, math.to_degrees(math.atan2(d.y, d.x)), 0}
	set_text(e, "angles", geom.vec3_string(e.angles))
	// The light compiler reads pitch as elevation: -90 looks down.
	set_text(e, "pitch", geom.f64_string(math.to_degrees(math.atan2(d.z, flat))))
	set_text(e, "_cone", geom.f64_string(math.round(cone)))
	set_text(e, "_inner_cone", geom.f64_string(math.round(cone * 0.8)))
	remove_property(&e.props, "radius")
	remove_property(&e.props, "target")
}

light_from_source :: proc(e: ^ir.Entity, engine: Engine, doc: ^ir.Document, extra: ^[dynamic]ir.Entity) {
	if engine == .GoldSrc {
		if inner, ok := ir.property_string(e.props[:], "_inner_cone"); ok {
			outer, has_outer := ir.property_string(e.props[:], "_cone")
			set_text(e, "_cone", inner)
			set_text(e, "_cone2", has_outer ? outer : inner)
			remove_property(&e.props, "_inner_cone")
		}
		return
	}
	text, ok := ir.property_string(e.props[:], "_light")
	if !ok {
		return
	}
	color, brightness, parsed := parse_source_light(text)
	if !parsed {
		return
	}
	peak := max(color.x, color.y, color.z, 1)
	set_text(e, "_color", geom.vec3_string(geom.div(color, peak)))
	remove_property(&e.props, "_light")
	if engine == .IdTech4 {
		reach := brightness
		if zero, has := ir.property_f64(e.props[:], "_zero_percent_distance"); has && zero > 0 {
			reach = zero
		}
		r := geom.f64_string(math.round(max(reach, 32)))
		set_text(e, "light_radius", strings.concatenate({r, " ", r, " ", r}))
	} else {
		set_text(e, "light", geom.f64_string(math.round(brightness / QUAKE_TO_SOURCE_LIGHT)))
	}
	if !strings.equal_fold(e.class_name, "light_spot") {
		return
	}
	e.class_name = "light"
	if engine != .IdTech3 {
		return
	}
	pitch, has_pitch := ir.property_f64(e.props[:], "pitch")
	if !has_pitch {
		pitch = e.angles.x
	}
	cone, has_cone := ir.property_f64(e.props[:], "_cone")
	if !has_cone {
		cone = 45
	}
	DISTANCE :: 128.0
	p, y := math.to_radians(pitch), math.to_radians(e.angles.y)
	direction := geom.Vec3{math.cos(p) * math.cos(y), math.cos(p) * math.sin(y), math.sin(p)}
	name := fmt.aprintf("mapconv_spot_%d", len(extra))
	aim := ir.make_entity("", "info_null")
	aim.origin = geom.add(e.origin, geom.mul(direction, DISTANCE))
	set_text(&aim, "targetname", name)
	append(extra, aim)
	set_text(e, "target", name)
	set_text(e, "radius", geom.f64_string(math.round(DISTANCE * math.tan(math.to_radians(min(cone, 80))))))
	for key in ([]string{"pitch", "_cone", "_inner_cone", "angles"}) {
		remove_property(&e.props, key)
	}
	e.angles = geom.VEC3_ZERO
}

// read_sizes gives the materials of the document the texture sizes of a list. Maps leave
// out the "textures/" directory, so both spellings are looked up.
read_sizes :: proc(doc: ^ir.Document, list: string, dg: ^diag.Diagnostics) {
	sizes := make(map[string][2]int)
	defer delete(sizes)
	rest := list
	for line in strings.split_lines_iterator(&rest) {
		fields := strings.fields(line, context.temp_allocator)
		if len(fields) != 3 {
			continue
		}
		width, width_ok := strconv.parse_int(fields[1])
		height, height_ok := strconv.parse_int(fields[2])
		if width_ok && height_ok && width > 0 && height > 0 {
			sizes[strings.trim_prefix(fields[0], "textures/")] = {width, height}
		}
	}
	known := 0
	for &m in doc.materials {
		lower := strings.to_lower(m.name, context.temp_allocator)
		size, ok := sizes[strings.trim_prefix(lower, "textures/")]
		if ok && m.width == 0 {
			m.width, m.height = size[0], size[1]
		}
		known += m.width > 0 ? 1 : 0
	}
	diag.info(dg, "convert.texture-sizes", fmt.aprintf("the size of %d of %d textures is known", known, len(doc.materials)))
}

// texel_projections gives every face a projection in texels, for formats that have no
// other kind, and says how many textures had to be guessed.
texel_projections :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	NOMINAL :: 128
	sizes := make(map[string][2]int)
	defer delete(sizes)
	guessed := make(map[string]bool)
	defer delete(guessed)
	for m in doc.materials {
		if m.width > 0 && m.height > 0 {
			sizes[m.name] = {m.width, m.height}
		}
	}
	for &brush in doc.brushes {
		for &face in brush.faces {
			if !face.uv.normalized {
				continue
			}
			size, known := sizes[face.material]
			if !known {
				size = {NOMINAL, NOMINAL}
				guessed[face.material] = true
			}
			face.uv = ir.rescale_projection(face.uv, false, size[0], size[1])
			// Whole repeats change nothing, and Source counts each offset as another
			// projection. A hundredth of a texel is finer than any of them.
			wrap :: proc(offset: f64, size: int) -> f64 {
				rounded := math.round(offset * 100) / 100
				return rounded - math.floor(rounded / f64(size)) * f64(size)
			}
			face.uv.u_offset = wrap(face.uv.u_offset, size[0])
			face.uv.v_offset = wrap(face.uv.v_offset, size[1])
		}
	}
	if len(guessed) > 0 {
		diag.warn(dg, "convert.texture-size-unknown", fmt.aprintf("the size of %d texture(s) is unknown; their mapping assumes %d x %d texels", len(guessed), NOMINAL, NOMINAL))
	}
}

// plain_tool_projections gives compiler textures one projection per axis. Nobody sees
// them, and every different one takes a place in a table that Source limits.
plain_tool_projections :: proc(doc: ^ir.Document) {
	for &brush in doc.brushes {
		for &face in brush.faces {
			if face.grid == nil && strings.has_prefix(face.material, "TOOLS/") {
				face.uv = quake.classic_projection(face.plane.normal, {0, 0}, 0, {1, 1})
			}
		}
	}
}

// details_to_entity gathers the world's detail brushes in one func_detail, which is how
// Source spells the bit.
details_to_entity :: proc(doc: ^ir.Document) -> int {
	detail := ir.make_entity("", "func_detail")
	kept := make([dynamic]int, 0, len(doc.world.brushes))
	for i in doc.world.brushes {
		append(doc.brushes[i].detail ? &detail.brushes : &kept, i)
	}
	if len(detail.brushes) == 0 {
		delete(kept)
		return 0
	}
	doc.world.brushes = kept
	ir.add_entity(doc, detail)
	return len(detail.brushes)
}

// parse_number reads a loose number, 0 when there is none.
parse_number :: proc(s: string) -> f64 {
	v, _ := strconv.parse_f64(strings.trim_space(s))
	return v
}
