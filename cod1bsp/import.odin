package cod1bsp

import "core:fmt"
import "core:math"
import "core:strings"
import "../bin"
import "../diag"
import "../drawn"
import "../geom"
import "../ir"
import "../quake"

Corner_Key :: struct {
	material: int,
	position: [3]int,
}

Builder :: struct {
	f:          ^File,
	doc:        ^ir.Document,
	d:          ^diag.Diagnostics,
	materials:  map[string]int,
	mapper:     drawn.Mapper,
	corners:    map[Corner_Key][dynamic][2]f64, // texture coordinates of the drawn vertices
	// The compiler lists a material once per content, so a detail brush and its drawing
	// name different records; same[i] is the first one with the name of i.
	same:       []int,
	taken:      map[int]bool, // collision surfaces already read: every leaf lists its own
	bevels:     int,
	mapped:     int,
	unmapped:   int,
	open_brush: int,
	bad_curve:  int,
	guessed_st: int, // control points whose texture coordinate is estimated
	curve_st:   int,
	loose:      int, // drawn triangles on no brush and no curve
	triangles:  int,
}

import_document :: proc(data: []u8, source_path: string) -> (doc: ir.Document, d: diag.Diagnostics) {
	d = diag.init()
	doc = ir.init_document(.CoD1_BSP, quake.frame_of(.Quake3_MAP))
	doc.metadata.source_path = source_path
	doc.metadata.variant = "ibsp/59"
	f, reason := open(data)
	defer close(&f)
	if reason != "" {
		diag.err(&d, "bsp59.header", reason, source_path)
		return
	}
	for lump in ([]Lump{.Materials, .Planes, .Brush_Sides, .Brushes, .Surfaces, .Vertices, .Indices, .Leaf_Collision, .Collision, .Collision_Vertices, .Models, .Entities}) {
		if why, _ := check(&f, lump); why != "" {
			diag.err(&d, "bsp59.bad-lump", why, source_path)
			return
		}
	}
	b := Builder{f = &f, doc = &doc, d = &d}
	defer delete(b.materials)
	defer drawn.destroy(&b.mapper)
	defer {
		clear_corners(&b)
		delete(b.corners)
	}
	defer delete(b.taken)
	b.same = make([]int, count(&f, .Materials))
	defer delete(b.same)
	first := make(map[string]int)
	defer delete(first)
	for &number, i in b.same {
		name := material(&f, i).name
		if name not_in first {
			first[name] = i
		}
		number = first[name]
		if material(&f, i).surface & SKY != 0 {
			doc.skies[material_name(name)] = true
		}
	}
	doc.skies_known = true
	owned := make([]bool, count(&f, .Models))
	defer delete(owned)
	for entity, i in quake.read_entity_text(entity_text(&f), source_path, &d) {
		entity := entity
		number := i == 0 ? 0 : quake.take_model(&entity, len(owned), &d)
		if number >= 0 {
			owned[number] = true
			import_model(&b, number, &entity)
			ir.move_solids(&doc, &entity, entity.origin)
		}
		if i == 0 {
			entity.id = ""
			doc.world = entity
		} else {
			ir.add_entity(&doc, entity)
		}
	}
	report(&b, owned, source_path)
	return
}

report :: proc(b: ^Builder, owned: []bool, path: string) {
	diag.info(b.d, "bsp59.undrawn-sides", fmt.aprintf("%d of %d brush sides have no drawn surface (hidden, clip or tool faces); they keep their material with a default mapping", b.unmapped, b.unmapped + b.mapped), path)
	if b.bevels > 0 {
		diag.info(b.d, "bsp59.bevels-dropped", fmt.aprintf("%d box side(s) bound nothing and were dropped", b.bevels), path)
	}
	if b.mapper.bent > 0 {
		diag.warn(b.d, "bsp59.texture-not-affine", fmt.aprintf("%d polygon(s) bend their texture; the closest flat mapping is used", b.mapper.bent), path)
	}
	if b.open_brush > 0 {
		diag.warn(b.d, "bsp59.open-brush", fmt.aprintf("%d brush(es) do not bound a volume and were dropped", b.open_brush), path)
	}
	if b.bad_curve > 0 {
		diag.warn(b.d, "bsp59.bad-curve", fmt.aprintf("%d curve(s) have a size no patch can have and were dropped", b.bad_curve), path)
	}
	if b.curve_st > 0 {
		diag.info(b.d, "bsp59.curve-texture", fmt.aprintf("curves are stored without texture: %d of %d points on them take it from the drawn vertices; the others get a plain projection", b.curve_st - b.guessed_st, b.curve_st), path)
	}
	diag.info(b.d, "bsp59.loose-triangles", fmt.aprintf("%d of %d drawn triangles belong to no brush or curve (terrain, baked shapes) and became meshes", b.loose, b.triangles), path)
	orphans := 0
	for seen in owned {
		orphans += seen ? 0 : 1
	}
	if orphans > 0 {
		diag.warn(b.d, "bsp59.orphan-models", fmt.aprintf("%d brush model(s) are not used by any entity and were left out", orphans), path)
	}
	if count(b.f, .Lightmaps) > 0 {
		diag.info(b.d, "bsp59.lighting", "baked light is not converted; the target compiler lights the map again", path)
	}
	if count(b.f, .Portals) > 0 || count(b.f, .Occluders) > 0 {
		diag.info(b.d, "bsp59.portals", fmt.aprintf("%d portals and %d occluders only speed drawing up and are not converted", count(b.f, .Portals), count(b.f, .Occluders)), path)
	}
}

// SKY is the surface flag of a sky.
SKY :: 0x4

material_name :: proc(name: string) -> string {
	return strings.trim_prefix(name, "textures/")
}

corner_key :: proc(material: int, p: geom.Vec3) -> Corner_Key {
	return {material, {int(math.round(p.x * 4)), int(math.round(p.y * 4)), int(math.round(p.z * 4))}}
}

clear_corners :: proc(b: ^Builder) {
	for _, list in b.corners {
		delete(list)
	}
	clear(&b.corners)
}

// drawn_st is the texture coordinate of the drawn vertex at a point. Where a seam leaves
// several, the closest to `near` continues the texture.
drawn_st :: proc(b: ^Builder, material: int, p: geom.Vec3, near: [2]f64, has_near: bool) -> (st: [2]f64, ok: bool) {
	list := b.corners[corner_key(material, p)]
	best := math.INF_F64
	for c in list {
		d := has_near ? (c.x - near.x) * (c.x - near.x) + (c.y - near.y) * (c.y - near.y) : 0
		if d < best {
			best, st, ok = d, c, true
		}
	}
	return
}

import_model :: proc(b: ^Builder, number: int, entity: ^ir.Entity) {
	m := model(b.f, number)
	drawn.reset(&b.mapper)
	clear_corners(b)
	for i in m.first_surface ..< m.first_surface + m.surfaces {
		s := surface(b.f, i)
		for k := 0; k + 2 < s.indices; k += 3 {
			corners: [3]drawn.Corner
			for &c, j in corners {
				v := vertex(b.f, s.first_vertex + index(b.f, s.first_index + k + j))
				c = {v.position, v.normal, v.st}
				key := corner_key(b.same[s.material], v.position)
				if key not_in b.corners {
					b.corners[key] = make([dynamic][2]f64, 0, 1)
				}
				seen := false
				for old in b.corners[key] {
					seen ||= old == v.st
				}
				if !seen {
					append(&b.corners[key], v.st)
				}
			}
			drawn.add(&b.mapper, b.same[s.material], corners[:], {0, 1, 2})
		}
	}
	on: Owners
	defer owners_destroy(&on)
	for i in m.first_brush ..< m.first_brush + m.brushes {
		import_brush(b, i, entity, &on)
	}
	for i in m.first_collision ..< m.first_collision + m.collisions {
		import_collision(b, bin.int_at(b.f.data, at(b.f, .Leaf_Collision, i)), entity, &on)
	}
	for i in m.first_surface ..< m.first_surface + m.surfaces {
		import_loose(b, i, entity, &on)
	}
}

import_brush :: proc(b: ^Builder, number: int, entity: ^ir.Entity, on: ^Owners) {
	record := brush(b.f, number)
	out := ir.make_brush(fmt.aprintf("%d", number + 1), .Add)
	numbers := make([dynamic]int, 0, record.sides)
	defer delete(numbers)
	for i in 0 ..< record.sides {
		p, m := side(b.f, record, i)
		s := material(b.f, m)
		p.normal, _ = geom.normalize(p.normal)
		face := ir.make_face(p, ir.default_tex_projection(), material_name(s.name))
		face.flags = s.surface
		append(&out.faces, face)
		append(&numbers, b.same[m])
	}
	ir.derive_windings(&out)
	kept := 0
	for i in 0 ..< len(out.faces) {
		if drawn.width(out.faces[i].winding[:]) < drawn.SLIVER_WIDTH {
			b.bevels += 1
			continue
		}
		out.faces[kept] = out.faces[i]
		numbers[kept] = numbers[i]
		kept += 1
	}
	resize(&out.faces, kept)
	if kept < 4 {
		b.open_brush += 1
		return
	}
	contents := material(b.f, record.material).contents
	out.detail = contents & CONTENTS_DETAIL != 0
	ir.push_property(&out.props, "map.contents", f64(contents))
	for &face, i in out.faces {
		ir.add_material(b.doc, &b.materials, face.material)
		if m := drawn.find(&b.mapper, numbers[i], &face); m != nil {
			face.uv = m.uv
			b.mapped += 1
		} else {
			face.uv = quake.classic_projection(face.plane.normal, {0, 0}, 0, {0.5, 0.5})
			b.unmapped += 1
			ir.push_property(&face.props, "map.hidden", f64(1))
		}
		if face.flags != 0 {
			ir.push_property(&face.props, "map.surface", f64(face.flags))
		}
	}
	at := ir.add_brush(b.doc, out)
	append(&entity.brushes, at)
	for i in 0 ..< len(out.faces) {
		add_owner(on, b.doc, at, i)
	}
}

import_collision :: proc(b: ^Builder, number: int, entity: ^ir.Entity, on: ^Owners) {
	if number in b.taken {
		return
	}
	b.taken[number] = true
	c := collision(b.f, number)
	name := material_name(material(b.f, c.material).name)
	corner :: proc(b: ^Builder, i: int) -> geom.Vec3 {
		return vec(bin.vec3_at(b.f.data, at(b.f, .Collision_Vertices, i)))
	}
	ir.add_material(b.doc, &b.materials, name)
	if c.mesh {
		mesh := ir.Mesh{id = fmt.aprintf("collision-%d", number), role = .Collision}
		for i in 0 ..< c.width {
			append(&mesh.vertices, ir.Mesh_Vertex{position = corner(b, c.first_vertex + i), color = {255, 255, 255, 255}})
		}
		for k := 0; k + 2 < c.height; k += 3 {
			for j in ([3]int{0, 2, 1}) {
				append(&mesh.indices, u32(bin.u16_at(b.f.data, at(b.f, .Collision_Indices, c.first_index + k + j))))
			}
		}
		append(&mesh.sections, ir.Mesh_Section{name, 0, len(mesh.indices)})
		append(&entity.meshes, ir.add_mesh(b.doc, mesh))
		return
	}
	patch := ir.Patch {
		id       = fmt.aprintf("%d", len(b.doc.patches) + 1),
		width    = c.width,
		height   = c.height,
		material = name,
	}
	patch.points = make([dynamic]ir.Patch_Point, c.width * c.height)
	for &p, i in patch.points {
		p.position = corner(b, c.first_vertex + i)
	}
	texture_curve(b, &patch, b.same[c.material])
	at := ir.add_patch(b.doc, patch)
	append(&entity.patches, at)
	add_curve(on, &b.doc.patches[at], c.material)
}

// texture_curve looks the coordinates of the control points up in the drawn mesh. Points
// at even places lie on the curve, where the drawing has a vertex; an odd one is halfway
// between its neighbours, as the editor lays textures.
texture_curve :: proc(b: ^Builder, p: ^ir.Patch, number: int) {
	known := make([]bool, len(p.points))
	defer delete(known)
	last: [2]f64
	has_last := false
	for y := 0; y < p.height; y += 2 {
		for x := 0; x < p.width; x += 2 {
			i := y * p.width + x
			p.points[i].st, known[i] = drawn_st(b, number, p.points[i].position, last, has_last)
			if known[i] {
				last, has_last = p.points[i].st, true
			}
		}
	}
	found, asked := 0, 0
	for y := 0; y < p.height; y += 2 {
		for x := 0; x < p.width; x += 2 {
			asked += 1
			found += known[y * p.width + x] ? 1 : 0
		}
	}
	b.curve_st += asked
	b.guessed_st += asked - found
	// A corner nothing draws gets a plain projection.
	normal := geom.cross(geom.sub(p.points[p.width - 1].position, p.points[0].position), geom.sub(p.points[len(p.points) - 1].position, p.points[0].position))
	n, ok := geom.normalize(normal)
	flat := quake.classic_projection(ok ? n : geom.VEC3_Z, {0, 0}, 0, {1, 1})
	for y := 0; y < p.height; y += 2 {
		for x := 0; x < p.width; x += 2 {
			i := y * p.width + x
			if !known[i] {
				u, v := ir.texel_at(flat, p.points[i].position)
				p.points[i].st = {u / 128, v / 128}
			}
		}
	}
	for y := 0; y < p.height; y += 2 {
		for x := 1; x < p.width; x += 2 {
			i := y * p.width + x
			p.points[i].st = (p.points[i - 1].st + p.points[i + 1].st) / 2
		}
	}
	for y := 1; y < p.height; y += 2 {
		for x in 0 ..< p.width {
			i := y * p.width + x
			p.points[i].st = (p.points[i - p.width].st + p.points[i + p.width].st) / 2
		}
	}
}

// ---------------------------------------------------------------------------
// Which drawn triangles the brushes and curves already account for
// ---------------------------------------------------------------------------

Plane_Key :: [4]int
Cell_Key :: [3]int

Owner :: struct {
	brush, face: int,
}

Curve :: struct {
	bounds:   geom.Aabb,
	points:   []geom.Vec3,
	material: int,
}

Owners :: struct {
	sides:  map[Plane_Key][dynamic]Owner,
	curves: [dynamic]Curve,
}

owners_destroy :: proc(o: ^Owners) {
	for _, list in o.sides {
		delete(list)
	}
	delete(o.sides)
	for c in o.curves {
		delete(c.points)
	}
	delete(o.curves)
}

plane_key :: proc(p: geom.Plane) -> Plane_Key {
	return {int(math.round(p.normal.x * 20)), int(math.round(p.normal.y * 20)), int(math.round(p.normal.z * 20)), int(math.round(p.dist))}
}

add_owner :: proc(o: ^Owners, doc: ^ir.Document, brush, face: int) {
	key := plane_key(doc.brushes[brush].faces[face].plane)
	if key not_in o.sides {
		o.sides[key] = make([dynamic]Owner, 0, 2)
	}
	append(&o.sides[key], Owner{brush, face})
}

CURVE_STEPS :: 12

add_curve :: proc(o: ^Owners, p: ^ir.Patch, material: int) {
	points := make([dynamic]geom.Vec3, 0, 512)
	for y := 0; y + 2 < p.height; y += 2 {
		for x := 0; x + 2 < p.width; x += 2 {
			for i in 0 ..= CURVE_STEPS {
				for j in 0 ..= CURVE_STEPS {
					s, t := f64(i) / CURVE_STEPS, f64(j) / CURVE_STEPS
					bs := [3]f64{(1 - s) * (1 - s), 2 * s * (1 - s), s * s}
					bt := [3]f64{(1 - t) * (1 - t), 2 * t * (1 - t), t * t}
					sum: geom.Vec3
					for a in 0 ..< 3 {
						for c in 0 ..< 3 {
							sum = geom.add(sum, geom.mul(p.points[(y + c) * p.width + x + a].position, bs[a] * bt[c]))
						}
					}
					append(&points, sum)
				}
			}
		}
	}
	append(&o.curves, Curve{geom.aabb_expand(geom.aabb_from_points(points[:]), 1), points[:], material})
}

within :: proc(b: geom.Aabb, p: geom.Vec3) -> bool {
	return p.x >= b.min.x && p.y >= b.min.y && p.z >= b.min.z && p.x <= b.max.x && p.y <= b.max.y && p.z <= b.max.z
}

// on_brush: the middle of the triangle lies on a brush side that looks the same way.
on_brush :: proc(b: ^Builder, on: ^Owners, p: [3]geom.Vec3, normal: geom.Vec3) -> bool {
	middle := geom.div(geom.add(geom.add(p[0], p[1]), p[2]), 3)
	base := plane_key({normal, geom.dot(normal, middle)})
	for shift in 0 ..< 81 {
		key := base + {shift % 3 - 1, shift / 3 % 3 - 1, shift / 9 % 3 - 1, shift / 27 - 1}
		for owner in on.sides[key] {
			face := &b.doc.brushes[owner.brush].faces[owner.face]
			if geom.dot(face.plane.normal, normal) > 0.999 && abs(geom.plane_distance(face.plane, middle)) < 0.25 && drawn.inside(face, middle) {
				return true
			}
		}
	}
	return false
}

// on_curve: the three corners lie on a curve.
on_curve :: proc(on: ^Owners, p: [3]geom.Vec3) -> bool {
	for &c in on.curves {
		if !within(c.bounds, p[0]) || !within(c.bounds, p[1]) || !within(c.bounds, p[2]) {
			continue
		}
		// The samples are this far apart at most, so a point of the curve is near one.
		size := geom.sub(c.bounds.max, c.bounds.min)
		reach := max(geom.length(size) / CURVE_STEPS, 2)
		near := 0
		for corner in p {
			for s in c.points {
				if geom.length_sq(geom.sub(s, corner)) < reach * reach {
					near += 1
					break
				}
			}
		}
		if near == 3 {
			return true
		}
	}
	return false
}

import_loose :: proc(b: ^Builder, number: int, entity: ^ir.Entity, on: ^Owners) {
	s := surface(b.f, number)
	mesh := ir.Mesh{role = .Drawn}
	place := make(map[int]u32)
	defer delete(place)
	for k := 0; k + 2 < s.indices; k += 3 {
		b.triangles += 1
		numbers := [3]int{index(b.f, s.first_index + k), index(b.f, s.first_index + k + 1), index(b.f, s.first_index + k + 2)}
		p: [3]geom.Vec3
		for n, j in numbers {
			p[j] = vertex(b.f, s.first_vertex + n).position
		}
		// Clockwise from the front.
		normal, ok := geom.normalize(geom.cross(geom.sub(p[2], p[0]), geom.sub(p[1], p[0])))
		if !ok || on_brush(b, on, p, normal) || on_curve(on, p) {
			continue
		}
		b.loose += 1
		for j in ([3]int{0, 2, 1}) {
			n := numbers[j]
			if n not_in place {
				v := vertex(b.f, s.first_vertex + n)
				place[n] = u32(len(mesh.vertices))
				append(&mesh.vertices, ir.Mesh_Vertex{v.position, v.normal, v.st, v.color})
			}
			append(&mesh.indices, place[n])
		}
	}
	if len(mesh.indices) == 0 {
		return
	}
	name := material_name(material(b.f, s.material).name)
	mesh.id = fmt.aprintf("%d", number)
	append(&mesh.sections, ir.Mesh_Section{name, 0, len(mesh.indices)})
	ir.add_material(b.doc, &b.materials, name)
	append(&entity.meshes, ir.add_mesh(b.doc, mesh))
}
