package convert

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"

// What id Tech 4 spells its own way: rotations as matrices, a light away from its entity,
// one class for brush and model decoration, and compiler textures without collision.
id_tech_4_to_source :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	names_to_source(doc)
	still := make([]bool, len(doc.entities))
	defer delete(still)
	for &e, i in doc.entities {
		still[i] = stands_still(&e)
	}
	turned := 0
	for &e in doc.entities {
		if place, ok := ir.property_vec3(e.props[:], "light_origin"); ok {
			e.origin = place
			remove_property(&e.props, "light_origin")
		}
		key := "rotation"
		if strings.equal_fold(e.class_name, "light") {
			if _, has := ir.find_property(e.props[:], "light_rotation"); has {
				key = "light_rotation"
			}
		}
		text, has_rotation := ir.property_string(e.props[:], key)
		rows, ok := parse_rows(text)
		remove_property(&e.props, "rotation")
		remove_property(&e.props, "light_rotation")
		if has_rotation && ok {
			if len(e.brushes) + len(e.patches) + len(e.meshes) > 0 {
				// The file keeps the shape unturned; the game turns it around the origin.
				turn_solids(doc, &e, rows)
				turned += 1
			} else {
				e.angles = rows_to_angles(rows)
				set_text(&e, "angles", geom.vec3_string(e.angles))
			}
		}
		if strings.equal_fold(e.class_name, "func_static") && len(e.brushes) + len(e.patches) + len(e.meshes) == 0 {
			e.class_name = "func_static_model"
		} else if len(e.brushes) + len(e.patches) > 0 {
			// The key repeats the entity's own name.
			remove_property(&e.props, "model")
		}
	}
	if turned > 0 {
		diag.info(dg, "convert.turned-solids", fmt.aprintf("%d brush entit(ies) were turned by their rotation key", turned))
	}
	// Source decides collision by brush: one with nothing but empty textures has none.
	for &brush in doc.brushes {
		empty := len(brush.faces) > 0
		for face in brush.faces {
			switch strings.to_lower(face.material, context.temp_allocator) {
			case "textures/common/nodraw", "textures/common/shadow", "textures/common/shadow2", "textures/common/nodrop":
			case:
				empty = false
			}
		}
		if empty {
			for &face in brush.faces {
				face.material = "textures/common/trigger"
			}
		}
	}
	// What never moves is part of the level. Doom 3 has no other way to write detail.
	kept, merged := 0, 0
	for &e, i in doc.entities {
		if still[i] {
			solids := make([dynamic]int, 0, len(e.brushes))
			for number in e.brushes {
				// Neither seen nor touched: a trigger only inside an entity.
				if len(doc.brushes[number].faces) == 0 || doc.brushes[number].faces[0].material != "textures/common/trigger" {
					doc.brushes[number].detail = true
					append(&solids, number)
				}
			}
			e.brushes = solids
			give_to_world(doc, &e)
			merged += 1
			continue
		}
		doc.entities[kept] = e
		kept += 1
	}
	resize(&doc.entities, kept)
	if merged > 0 {
		diag.info(dg, "convert.still-objects", fmt.aprintf("%d func_static object(s) that nothing moves or names became detail of the level", merged))
	}
}

// stands_still tells a func_static that is only decoration: nobody speaks of it, not even a
// script, which would need a name given by hand, and it has nothing but looks.
stands_still :: proc(e: ^ir.Entity) -> bool {
	if !strings.equal_fold(e.class_name, "func_static") || len(e.brushes) + len(e.patches) == 0 || len(e.meshes) > 0 {
		return false
	}
	for p in e.props {
		text, _ := p.value.(string)
		switch key := strings.to_lower(p.key, context.temp_allocator); {
		case key == "solid":
			if text != "1" {
				return false
			}
		case strings.has_prefix(key, "shaderparm"), strings.has_prefix(key, "editor_"):
		case key == "_color", key == "type", key == "color_demonic", key == "noflood", key == "origin", key == "rotation", key == "classname", key == "model", key == "spawnflags":
		case key == "name_given":
			return false
		case:
			return false
		}
	}
	return true
}

// automatic_name tells the names the editor makes up: func_static_12.
automatic_name :: proc(name: string) -> bool {
	lower := strings.to_lower(name, context.temp_allocator)
	return strings.has_prefix(lower, "func_static") && strings.trim_right(lower[len("func_static"):], "_0123456789") == ""
}

// names_to_source turns the names other entities speak of into Source's targetname. Doom 3
// names every entity, so the rest say nothing. What an entity is bound to is its parent.
names_to_source :: proc(doc: ^ir.Document) {
	spoken := make(map[string]bool)
	defer delete(spoken)
	for e in doc.entities {
		for p in e.props {
			if text, ok := p.value.(string); ok && p.key != "name" && p.key != "model" && p.key != "classname" {
				spoken[strings.to_lower(text, context.temp_allocator)] = true
			}
		}
	}
	for &e in doc.entities {
		name, named := ir.property_string(e.props[:], "name")
		if _, has := ir.find_property(e.props[:], "targetname"); named && !has && spoken[strings.to_lower(name, context.temp_allocator)] {
			ir.push_property(&e.props, "targetname", name, name)
		}
		if to, bound := ir.property_string(e.props[:], "bind"); bound {
			set_text(&e, "parentname", to)
			remove_property(&e.props, "bind")
		}
		if strings.equal_fold(e.class_name, "func_static") && !automatic_name(name) {
			// Given by hand, perhaps for a script to use.
			_, has := ir.find_property(e.props[:], "targetname")
			if !has {
				ir.push_property(&e.props, "targetname", name, name)
			}
		}
		remove_property(&e.props, "name")
	}
}

// names_from_source gives every entity the name Doom 3 asks for: its compiler stops at a
// solid entity without one. Several entities may share a targetname in the other families
// but not here, so whoever pointed at the group points at each of them.
names_from_source :: proc(doc: ^ir.Document) {
	taken := make(map[string]bool)
	defer delete(taken)
	groups := make(map[string][dynamic]string)
	defer delete(groups)
	free_name :: proc(taken: ^map[string]bool, base: string, first: int) -> string {
		for i := first;; i += 1 {
			name := fmt.aprintf("%s_%d", base, i)
			if strings.to_lower(name, context.temp_allocator) not_in taken {
				return name
			}
		}
	}
	key_of :: proc(e: ^ir.Entity) -> (string, bool) {
		if name, ok := ir.property_string(e.props[:], "targetname"); ok && name != "" {
			return name, true
		}
		name, ok := ir.property_string(e.props[:], "name")
		return name, ok && name != ""
	}
	// The names that exist are kept before any is made up.
	names := make([]string, len(doc.entities))
	defer delete(names)
	for &e, i in doc.entities {
		if name, ok := key_of(&e); ok {
			lower := strings.to_lower(name)
			if lower not_in taken {
				taken[lower] = true
				names[i] = name
			}
		}
	}
	next := make(map[string]int)
	defer delete(next)
	for &e, i in doc.entities {
		group, grouped := key_of(&e)
		if names[i] == "" {
			base := grouped ? group : e.class_name == "" ? "entity" : e.class_name
			names[i] = free_name(&taken, base, next[base] + 1)
			next[base] += 1
			taken[strings.to_lower(names[i])] = true
		}
		if grouped {
			lower := strings.to_lower(group)
			if lower not_in groups {
				groups[lower] = make([dynamic]string)
			}
			append(&groups[lower], names[i])
		}
		remove_property(&e.props, "targetname")
		set_text(&e, "name", names[i])
		if len(e.brushes) + len(e.patches) > 0 {
			// Solids of its own: the key names the entity itself.
			set_text(&e, "model", names[i])
		}
		if to, ok := ir.property_string(e.props[:], "parentname"); ok {
			set_text(&e, "bind", to)
			remove_property(&e.props, "parentname")
		}
	}
	for &e in doc.entities {
		to, ok := ir.property_string(e.props[:], "target")
		if !ok {
			continue
		}
		members := groups[strings.to_lower(to, context.temp_allocator)]
		for name, i in members {
			if i == 0 {
				set_text(&e, "target", name)
			} else {
				set_text(&e, fmt.aprintf("target_%d", i), name)
			}
		}
	}
	for _, list in groups {
		delete(list)
	}
}

// parse_rows reads the nine numbers of a rotation: where x, y and z end up.
parse_rows :: proc(text: string) -> (rows: [3]geom.Vec3, ok: bool) {
	fields := strings.fields(text, context.temp_allocator)
	if len(fields) != 9 {
		return
	}
	v: [9]f64
	for field, i in fields {
		v[i] = strconv.parse_f64(field) or_return
	}
	return {{v[0], v[1], v[2]}, {v[3], v[4], v[5]}, {v[6], v[7], v[8]}}, true
}

// rows_to_angles gives Source's pitch, yaw and roll: forward is x, left is y, up is z.
rows_to_angles :: proc(rows: [3]geom.Vec3) -> geom.Vec3 {
	f, l, u := rows[0], rows[1], rows[2]
	flat := math.hypot(f.x, f.y)
	if flat > 1e-4 {
		return {math.to_degrees(math.atan2(-f.z, flat)), math.to_degrees(math.atan2(f.y, f.x)), math.to_degrees(math.atan2(l.z, u.z))}
	}
	// Straight up or down: yaw and roll are the same turn.
	return {f.z > 0 ? -90 : 90, math.to_degrees(math.atan2(-l.x, l.y)), 0}
}

turn_solids :: proc(doc: ^ir.Document, e: ^ir.Entity, rows: [3]geom.Vec3) {
	turn :: proc(rows: [3]geom.Vec3, v: geom.Vec3) -> geom.Vec3 {
		return geom.add(geom.add(geom.mul(rows[0], v.x), geom.mul(rows[1], v.y)), geom.mul(rows[2], v.z))
	}
	around :: proc(rows: [3]geom.Vec3, o, p: geom.Vec3) -> geom.Vec3 {
		return geom.add(o, turn(rows, geom.sub(p, o)))
	}
	o := e.origin
	for i in e.brushes {
		for &face in doc.brushes[i].faces {
			on := around(rows, o, geom.plane_origin(face.plane))
			face.plane.normal = turn(rows, face.plane.normal)
			face.plane.dist = geom.dot(face.plane.normal, on)
			for &p in face.winding {
				p = around(rows, o, p)
			}
			before_u, before_v := ir.texel_at(face.uv, o)
			face.uv.u, face.uv.v = turn(rows, face.uv.u), turn(rows, face.uv.v)
			after_u, after_v := ir.texel_at(face.uv, o)
			face.uv.u_offset += before_u - after_u
			face.uv.v_offset += before_v - after_v
		}
	}
	for i in e.patches {
		for &p in doc.patches[i].points {
			p.position = around(rows, o, p.position)
		}
	}
	for i in e.meshes {
		for &v in doc.meshes[i].vertices {
			v.position = around(rows, o, v.position)
			v.normal = turn(rows, v.normal)
		}
	}
}
