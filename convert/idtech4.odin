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
