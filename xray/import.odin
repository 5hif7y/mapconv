package xray

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "../bin"
import "../diag"
import "../geom"
import "../ir"
import "../xform"

// One unit of an X-Ray texture coordinate. Level geometry and trees use different steps:
// 2048 is where the coordinates of most trees stop, one whole texture.
LEVEL_TEXEL :: 1.0 / 1024
TREE_TEXEL :: 1.0 / 2048

import_document :: proc(data: []u8, source_path: string) -> (doc: ir.Document, d: diag.Diagnostics) {
	load :: proc(path, name: string) -> []u8 {
		full, _ := filepath.join({filepath.dir(path), name}, context.temp_allocator)
		content, err := os.read_entire_file(full, context.allocator)
		return err == nil ? content : nil
	}
	return import_level(data, load(source_path, "level.geom"), load(source_path, "level.cform"), load(source_path, "level.spawn"), source_path)
}

import_level :: proc(level, geometry, collision, spawns: []u8, source_path: string) -> (doc: ir.Document, d: diag.Diagnostics) {
	d = diag.init()
	doc = ir.init_document(.XRay_Level, xform.x_ray())
	doc.metadata.source_path = source_path
	doc.metadata.variant = "xray/14"
	if !detect(level) {
		diag.err(&d, "xray.level", "not a version 14 level", source_path)
		return
	}
	g, why := read_geometry(geometry)
	if why != "" {
		diag.err(&d, "xray.geometry", ir.concat("level.geom next to the level: ", why), source_path)
		return
	}
	shaders, _ := find(level, LEVEL_SHADERS)
	list, list_ok := materials(shaders)
	if !list_ok {
		diag.err(&d, "xray.materials", "the material list does not fill its record", source_path)
		return
	}
	known: map[string]int
	defer delete(known)
	names := make([]string, len(list))
	for m, i in list {
		names[i], _ = strings.replace_all(m.texture, "\\", "/")
		number := ir.add_material(&doc, &known, names[i])
		if m.shader != "" && len(doc.materials[number].extensions) == 0 {
			append(&doc.materials[number].extensions, ir.Extension{"xray.shader", m.shader})
		}
	}

	Shape :: struct {
		vb, first_vertex, ib, first_index, material: int,
	}
	shapes: map[Shape]int
	defer delete(shapes)
	bad, lods, groups := 0, 0, 0
	visuals, _ := find(level, LEVEL_VISUALS)
	for c in next_chunk(&visuals) {
		v, reason := read_visual(c.data)
		if reason != "" {
			bad += 1
			continue
		}
		#partial switch v.kind {
		case .Lod:
			lods += 1
		case .Hierarchy:
			groups += 1
		}
		if !v.drawn {
			continue
		}
		first, count, ok := span_of(&g, &v)
		if !ok || v.material >= len(names) {
			bad += 1
			continue
		}
		shape := Shape{v.vb, v.first_vertex, v.ib, v.first_index, v.material}
		if v.placed {
			number, seen := shapes[shape]
			if !seen {
				mesh, whole_mesh := build_mesh(&g, &v, first, count, names[v.material], int(c.id))
				if !whole_mesh {
					bad += 1
					continue
				}
				number = ir.add_mesh(&doc, mesh)
				shapes[shape] = number
			}
			append(&doc.instances, ir.Instance{number, {vec(v.rows[0]), vec(v.rows[1]), vec(v.rows[2])}, vec(v.rows[3])})
			continue
		}
		mesh, whole_mesh := build_mesh(&g, &v, first, count, names[v.material], int(c.id))
		if !whole_mesh {
			bad += 1
			continue
		}
		append(&doc.world.meshes, ir.add_mesh(&doc, mesh))
	}
	if bad > 0 {
		diag.warn(&d, "xray.bad-visuals", fmt.aprintf("%d visual(s) point outside the geometry and were dropped", bad), source_path)
	}
	diag.info(&d, "xray.visuals", fmt.aprintf("%d level mesh(es), %d placed copies of %d shape(s); %d far pictures and %d groups are not needed", len(doc.world.meshes), len(doc.instances), len(shapes), lods, groups), source_path)

	import_collision(&doc, &d, collision, source_path)
	import_lights(&doc, level)
	import_spawns(&doc, &d, spawns, source_path)
	portals, _ := find(level, LEVEL_PORTALS)
	diag.info(&d, "xray.visibility", fmt.aprintf("%d portals between sectors only speed drawing up and are not converted", len(portals) / 80), source_path)
	diag.info(&d, "xray.lighting", "baked light is not converted; the target compiler lights the map again", source_path)
	return
}

vec :: proc(v: [3]f64) -> geom.Vec3 {
	return {v.x, v.y, v.z}
}

build_mesh :: proc(g: ^Geometry, v: ^Visual, first, count: int, material: string, number: int) -> (mesh: ir.Mesh, ok: bool) {
	b := &g.vertices[v.vb]
	mesh = ir.Mesh{id = fmt.aprintf("%d", number), role = .Drawn}
	step := v.placed ? TREE_TEXEL : LEVEL_TEXEL
	place := make([]u32, v.vertices)
	defer delete(place)
	for k in 0 ..< count {
		n := int(bin.u16_at(g.indices[v.ib], (first + k) * 2))
		if n >= v.vertices {
			return mesh, false
		}
		if place[n] == 0 {
			o := b.data[(v.first_vertex + n) * b.stride:][:b.stride]
			vertex := ir.Mesh_Vertex{position = vec(bin.vec3_at(o, 0)), color = {255, 255, 255, 255}}
			if b.normal >= 0 {
				// Stored as a colour: blue, green, red.
				vertex.normal = {f64(o[b.normal + 2]) / 127.5 - 1, f64(o[b.normal + 1]) / 127.5 - 1, f64(o[b.normal]) / 127.5 - 1}
			}
			if b.texture >= 0 {
				vertex.st = {f64(bin.i16_at(o, b.texture)) * step, f64(bin.i16_at(o, b.texture + 2)) * step}
			}
			append(&mesh.vertices, vertex)
			place[n] = u32(len(mesh.vertices))
		}
		append(&mesh.indices, place[n] - 1)
	}
	append(&mesh.sections, ir.Mesh_Section{material, 0, len(mesh.indices)})
	return mesh, true
}

// Collision comes in blocks, so that a consumer never needs all of it at once.
COLLISION_BLOCK :: 16384

import_collision :: proc(doc: ^ir.Document, d: ^diag.Diagnostics, data: []u8, path: string) {
	vertices, faces, why := cform(data)
	if why != "" {
		diag.warn(d, "xray.collision", ir.concat("level.cform next to the level: ", why, "; the result has no collision"), path)
		return
	}
	for start := 0; start < faces; start += COLLISION_BLOCK {
		mesh := ir.Mesh{id = fmt.aprintf("collision-%d", start / COLLISION_BLOCK), role = .Collision}
		place: map[u32]u32
		defer delete(place)
		for i in start ..< min(start + COLLISION_BLOCK, faces) {
			o := CFORM_HEADER + vertices * 12 + i * 16
			for k in 0 ..< 3 {
				n := bin.u32_at(data, o + k * 4)
				if n not_in place {
					place[n] = u32(len(mesh.vertices))
					append(&mesh.vertices, ir.Mesh_Vertex{position = vec(bin.vec3_at(data, CFORM_HEADER + int(n) * 12)), color = {255, 255, 255, 255}})
				}
				append(&mesh.indices, place[n])
			}
		}
		append(&mesh.sections, ir.Mesh_Section{"xray/collision", 0, len(mesh.indices)})
		append(&doc.world.meshes, ir.add_mesh(doc, mesh))
	}
	diag.info(d, "xray.collision-materials", fmt.aprintf("%d collision triangles; their sound and penetration material is not converted", faces), path)
}

import_lights :: proc(doc: ^ir.Document, level: []u8) {
	lights, _ := find(level, LEVEL_LIGHTS)
	for i in 0 ..< len(lights) / LIGHT_BYTES {
		l := light(lights, i)
		e := ir.make_entity(fmt.aprintf("%d", len(doc.entities) + 1), l.kind == 3 ? "xray_sun" : "xray_light")
		e.origin = vec(l.position)
		text :: proc(e: ^ir.Entity, key, value: string) {
			ir.push_property(&e.props, key, value, value)
		}
		text(&e, "color", geom.vec3_string(vec(l.color)))
		text(&e, "range", geom.f64_string(l.range))
		text(&e, "direction", geom.vec3_string(vec(l.direction)))
		ir.add_entity(doc, e)
	}
}

import_spawns :: proc(doc: ^ir.Document, d: ^diag.Diagnostics, data: []u8, path: string) {
	if data == nil {
		diag.warn(d, "xray.spawns", "there is no level.spawn next to the level; it has no objects", path)
		return
	}
	rest := data
	state, bad := 0, 0
	for c in next_chunk(&rest) {
		s, ok := spawn(c.data)
		if !ok {
			bad += 1
			continue
		}
		e := ir.make_entity(fmt.aprintf("%d", len(doc.entities) + 1), s.class)
		e.origin = vec(s.position)
		ir.push_property(&e.props, "targetname", s.name, s.name)
		angles := geom.vec3_string(vec(s.angles))
		ir.push_property(&e.props, "xray_angles", angles, angles)
		ir.add_entity(doc, e)
		state += len(c.data) - s.used
	}
	if state > 0 {
		diag.info(d, "xray.spawn-state", fmt.aprintf("%d bytes of class-specific state of the placed objects are not read", state), path)
	}
	if bad > 0 {
		diag.warn(d, "xray.bad-spawns", fmt.aprintf("%d object(s) are not spawn packets and were dropped", bad), path)
	}
}
