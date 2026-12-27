package q3bsp

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"
import "../quake"

parse_f64 :: proc(s: string) -> (f64, bool) {
	return strconv.parse_f64(s)
}

// Mapping is how one drawn polygon lays its texture, solved from its vertices.
Mapping :: struct {
	uv:     ir.TexProjection,
	center: geom.Vec3, // a point inside the polygon, to match it with a side
	plane:  geom.Plane,
	area:   f64,
	used:   bool,
}

Mapping_Key :: struct {
	shader: int,
	normal: [3]int,
	dist:   int,
}

Builder :: struct {
	f:           ^File,
	doc:         ^ir.Document,
	d:           ^diag.Diagnostics,
	materials:   map[string]int,
	mappings:    map[Mapping_Key][dynamic]Mapping,
	bevels:      int,
	unmapped:    int, // sides with no drawn polygon
	mapped:      int,
	bent:        int, // polygons whose texture is not affine
	flares:      int,
	open_brush:  int,
	bad_surface: int,
}

import_document :: proc(data: []u8, source_path: string) -> (doc: ir.Document, d: diag.Diagnostics) {
	d = diag.init()
	doc = ir.init_document(.Quake3_BSP, quake.frame_of(.Quake3_MAP))
	doc.metadata.source_path = source_path
	f, reason := open(data)
	if reason != "" {
		diag.err(&d, "bsp3.header", reason, source_path)
		return
	}
	doc.metadata.variant = variant_name(f.variant)
	for lump in ([]Lump{.Entities, .Shaders, .Planes, .Models, .Brushes, .Brush_Sides, .Vertices, .Indices, .Surfaces}) {
		if why := check(&f, lump); why != "" {
			diag.err(&d, "bsp3.bad-lump", why, source_path)
			return
		}
	}

	b := Builder{f = &f, doc = &doc, d = &d}
	b.materials = make(map[string]int)
	defer delete(b.materials)
	b.mappings = make(map[Mapping_Key][dynamic]Mapping)
	defer {
		for _, list in b.mappings {
			delete(list)
		}
		delete(b.mappings)
	}
	import_entities(&b, source_path)

	fmt_report :: proc(b: ^Builder, path: string) {
		if b.unmapped > 0 {
			diag.info(b.d, "bsp3.undrawn-sides", fmt.aprintf("%d of %d brush sides have no drawn surface (hidden, clip or tool faces); they keep their material with a default mapping", b.unmapped, b.unmapped + b.mapped), path)
		}
		if b.bevels > 0 {
			diag.info(b.d, "bsp3.bevels-dropped", fmt.aprintf("%d side(s) the compiler added for collision bound nothing and were dropped", b.bevels), path)
		}
		if b.bent > 0 {
			diag.warn(b.d, "bsp3.texture-not-affine", fmt.aprintf("%d polygon(s) bend their texture; the closest flat mapping is used", b.bent), path)
		}
		if b.flares > 0 {
			diag.info(b.d, "bsp3.flares", fmt.aprintf("%d light flare(s) are not converted", b.flares), path)
		}
		if b.open_brush > 0 {
			diag.warn(b.d, "bsp3.open-brush", fmt.aprintf("%d brush(es) do not bound a volume and were dropped", b.open_brush), path)
		}
		if b.bad_surface > 0 {
			diag.warn(b.d, "bsp3.bad-surface", fmt.aprintf("%d surface(s) have no usable geometry and were dropped", b.bad_surface), path)
		}
		n := count(b.f, .Lightmaps)
		if n > 0 || count(b.f, .Light_Grid) > 0 {
			diag.info(b.d, "bsp3.lighting", "baked lightmaps and light grid are not converted; the target compiler lights the map again", path)
		}
		if n := count(b.f, .Fogs); n > 0 {
			diag.info(b.d, "bsp3.fog", fmt.aprintf("%d fog volume(s): their brushes are kept, the fog itself lives in the shader", n), path)
		}
	}
	fmt_report(&b, source_path)
	return
}

import_entities :: proc(b: ^Builder, path: string) {
	lex := quake.Lexer{src = entity_text(b.f), line = 1}
	first := true
	owned := make([]bool, count(b.f, .Models))
	defer delete(owned)
	for quake.next(&lex) {
		if !quake.is(&lex, "{") {
			diag.err(b.d, "bsp3.entities", fmt.aprintf("line %d of the entity text: expected {", lex.line), path)
			return
		}
		entity := ir.make_entity(fmt.aprintf("%d", len(b.doc.entities) + 1), "")
		for {
			if !quake.next(&lex) {
				diag.err(b.d, "bsp3.entities", "the entity text ends inside an entity", path)
				return
			}
			if quake.is(&lex, "}") {
				break
			}
			key := lex.text
			if !quake.next(&lex) {
				break
			}
			quake.set_key(&entity, key, lex.text)
		}
		number := -1
		if first {
			number = 0
		} else if name, ok := ir.property_string(entity.props[:], "model"); ok && strings.has_prefix(name, "*") {
			number, _ = strconv.parse_int(name[1:])
			if number <= 0 || number >= len(owned) {
				diag.warn(b.d, "bsp3.missing-model", ir.concat("model ", name, " does not exist"), entity.class_name)
				number = -1
			} else {
				// "*N" only means something inside the compiled map.
				for p, i in entity.props {
					if p.key == "model" {
						ordered_remove(&entity.props, i)
						break
					}
				}
			}
		}
		if number >= 0 {
			owned[number] = true
			import_model(b, number, &entity)
		}
		if first {
			entity.id = ""
			b.doc.world = entity
			first = false
		} else {
			ir.add_entity(b.doc, entity)
		}
	}
	orphans := 0
	for seen in owned {
		orphans += seen ? 0 : 1
	}
	if orphans > 0 {
		diag.warn(b.d, "bsp3.orphan-models", fmt.aprintf("%d brush model(s) are not used by any entity and were left out", orphans), path)
	}
}

// material_name drops the directory every shader of these games lives in, which is how
// the editor's files spell them.
material_name :: proc(name: string) -> string {
	return strings.trim_prefix(name, "textures/")
}

vec :: proc(v: [3]f64) -> geom.Vec3 {
	return {v.x, v.y, v.z}
}

import_model :: proc(b: ^Builder, number: int, entity: ^ir.Entity) {
	m := model(b.f, number)
	clear(&b.mappings)
	for i in m.first_surface ..< m.first_surface + m.surfaces {
		s := surface(b.f, i)
		switch s.kind {
		case .Planar:
			collect_mapping(b, s)
		case .Patch:
			import_patch(b, s, entity)
		case .Mesh, .Foliage:
			import_mesh(b, s, entity, i)
		case .Flare:
			b.flares += 1
		case .Bad:
			b.bad_surface += 1
		}
	}
	for i in m.first_brush ..< m.first_brush + m.brushes {
		import_brush(b, i, entity)
	}
}

key_of :: proc(shader: int, p: geom.Plane) -> Mapping_Key {
	q :: proc(v, step: f64) -> int {
		return int(math.round(v / step))
	}
	return {shader, {q(p.normal.x, 0.05), q(p.normal.y, 0.05), q(p.normal.z, 0.05)}, q(p.dist, 1)}
}

// collect_mapping solves the texture projection of a drawn polygon. Three corners give
// it; the others say whether the texture really is flat on the polygon.
collect_mapping :: proc(b: ^Builder, s: Surface) {
	best: [3]int
	best_area := 0.0
	for k := 0; k + 2 < s.indices; k += 3 {
		t := [3]int{index(b.f, s.first_index + k), index(b.f, s.first_index + k + 1), index(b.f, s.first_index + k + 2)}
		p0 := vec(vertex(b.f, s.first_vertex + t[0]).position)
		p1 := vec(vertex(b.f, s.first_vertex + t[1]).position)
		p2 := vec(vertex(b.f, s.first_vertex + t[2]).position)
		area := geom.length(geom.cross(geom.sub(p1, p0), geom.sub(p2, p0)))
		if area > best_area {
			best_area, best = area, t
		}
	}
	if best_area < 1e-4 {
		b.bad_surface += 1
		return
	}
	v0 := vertex(b.f, s.first_vertex + best[0])
	v1 := vertex(b.f, s.first_vertex + best[1])
	v2 := vertex(b.f, s.first_vertex + best[2])
	p0, p1, p2 := vec(v0.position), vec(v1.position), vec(v2.position)
	normal, _ := geom.normalize(geom.cross(geom.sub(p1, p0), geom.sub(p2, p0)))
	if geom.dot(normal, vec(v0.normal)) < 0 {
		normal = geom.neg(normal)
	}
	gradient :: proc(e1, e2: geom.Vec3, d1, d2: f64) -> geom.Vec3 {
		n := geom.cross(e1, e2)
		return geom.div(geom.add(geom.mul(geom.cross(e2, n), d1), geom.mul(geom.cross(n, e1), d2)), geom.length_sq(n))
	}
	e1, e2 := geom.sub(p1, p0), geom.sub(p2, p0)
	u := gradient(e1, e2, v1.st[0] - v0.st[0], v2.st[0] - v0.st[0])
	v := gradient(e1, e2, v1.st[1] - v0.st[1], v2.st[1] - v0.st[1])
	mapping := Mapping {
		uv = {
			u = u, v = v,
			u_offset = v0.st[0] - geom.dot(u, p0),
			v_offset = v0.st[1] - geom.dot(v, p0),
			u_scale = 1, v_scale = 1,
			normalized = true,
		},
		center = geom.div(geom.add(geom.add(p0, p1), p2), 3),
		plane = {normal, geom.dot(normal, p0)},
		area = best_area,
	}
	for k in 0 ..< s.vertices {
		w := vertex(b.f, s.first_vertex + k)
		su, sv := ir.texel_at(mapping.uv, vec(w.position))
		if abs(su - w.st[0]) > 0.02 || abs(sv - w.st[1]) > 0.02 {
			b.bent += 1
			break
		}
	}
	key := key_of(s.shader, mapping.plane)
	if key not_in b.mappings {
		b.mappings[key] = make([dynamic]Mapping, 0, 2)
	}
	append(&b.mappings[key], mapping)
}

// find_mapping looks for a drawn polygon with the side's shader and plane whose centre
// lies on the side. Rounding can put it in a neighbouring bucket.
find_mapping :: proc(b: ^Builder, shader: int, face: ^ir.Face) -> ^Mapping {
	base := key_of(shader, face.plane)
	best: ^Mapping
	for dn in 0 ..< 27 {
		for dd in -1 ..= 1 {
			key := base
			key.normal += {dn % 3 - 1, dn / 3 % 3 - 1, dn / 9 - 1}
			key.dist += dd
			list, ok := &b.mappings[key]
			if !ok {
				continue
			}
			for &m in list {
				if geom.dot(m.plane.normal, face.plane.normal) < 0.999 || abs(geom.plane_distance(face.plane, m.center)) > 0.5 {
					continue
				}
				if inside(face, m.center) && (best == nil || m.area > best.area) {
					best = &m
				}
			}
		}
	}
	return best
}

inside :: proc(face: ^ir.Face, p: geom.Vec3) -> bool {
	n := len(face.winding)
	for i in 0 ..< n {
		a, b := face.winding[i], face.winding[(i + 1) % n]
		edge := geom.sub(b, a)
		length := geom.length(edge)
		if length > 1e-6 && geom.dot(geom.cross(edge, geom.sub(p, a)), face.plane.normal) / length < -0.25 {
			return false
		}
	}
	return n >= 3
}

// SLIVER_WIDTH separates faces from edge bevels. A bevel touches its brush along an edge,
// and rounding leaves it a polygon hundredths of a unit wide; in the one map with its
// source at hand, 2575 of the 2618 sides the source does not have are narrower.
SLIVER_WIDTH :: 0.2

// width is roughly the shorter side of a long polygon: twice the area over the length.
width :: proc(w: []geom.Vec3) -> f64 {
	if len(w) < 3 {
		return 0
	}
	perimeter := 0.0
	for p, i in w {
		perimeter += geom.length(geom.sub(w[(i + 1) % len(w)], p))
	}
	return perimeter == 0 ? 0 : 4 * geom.polygon_area(w) / perimeter
}

import_brush :: proc(b: ^Builder, number: int, entity: ^ir.Entity) {
	record := brush(b.f, number)
	out := ir.make_brush(fmt.aprintf("%d", number + 1), .Add)
	shaders := make([dynamic]int, 0, record.sides)
	defer delete(shaders)
	for i in 0 ..< record.sides {
		plane_number, shader_number := brush_side(b.f, record.first_side + i)
		p := plane(b.f, plane_number)
		s := shader(b.f, shader_number)
		normal, _ := geom.normalize(vec(p.normal))
		face := ir.make_face({normal, p.dist}, ir.default_tex_projection(), material_name(s.name))
		face.flags = s.surface
		append(&out.faces, face)
		append(&shaders, shader_number)
	}
	ir.derive_windings(&out)
	// Sides that keep no polygon bound nothing: the compiler adds axial planes and edge
	// bevels to every brush for its box traces.
	kept := 0
	for i in 0 ..< len(out.faces) {
		if width(out.faces[i].winding[:]) < SLIVER_WIDTH {
			b.bevels += 1
			continue
		}
		out.faces[kept] = out.faces[i]
		shaders[kept] = shaders[i]
		kept += 1
	}
	resize(&out.faces, kept)
	if kept < 4 {
		b.open_brush += 1
		return
	}
	contents := shader(b.f, record.shader).contents
	out.detail = contents & quake.DETAIL_CONTENTS != 0
	ir.push_property(&out.props, "map.contents", f64(contents))
	for &face, i in out.faces {
		ir.add_material(b.doc, &b.materials, face.material)
		if m := find_mapping(b, shaders[i], &face); m != nil {
			face.uv = m.uv
			m.used = true
			b.mapped += 1
		} else {
			// Half a unit per texel is what the editors start with.
			face.uv = quake.classic_projection(face.plane.normal, {0, 0}, 0, {0.5, 0.5})
			b.unmapped += 1
		}
		if face.flags != 0 {
			ir.push_property(&face.props, "map.surface", f64(face.flags))
		}
	}
	append(&entity.brushes, ir.add_brush(b.doc, out))
}

import_patch :: proc(b: ^Builder, s: Surface, entity: ^ir.Entity) {
	if s.patch_width < 3 || s.patch_height < 3 || s.patch_width % 2 == 0 || s.patch_height % 2 == 0 {
		b.bad_surface += 1
		return
	}
	record := shader(b.f, s.shader)
	patch := ir.Patch {
		id       = fmt.aprintf("%d", len(b.doc.patches) + 1),
		width    = s.patch_width,
		height   = s.patch_height,
		material = material_name(record.name),
	}
	patch.points = make([dynamic]ir.Patch_Point, s.vertices)
	for i in 0 ..< s.vertices {
		v := vertex(b.f, s.first_vertex + i)
		patch.points[i] = {vec(v.position), v.st}
	}
	ir.add_material(b.doc, &b.materials, patch.material)
	append(&entity.patches, ir.add_patch(b.doc, patch))
}

import_mesh :: proc(b: ^Builder, s: Surface, entity: ^ir.Entity, number: int) {
	if s.indices < 3 {
		b.bad_surface += 1
		return
	}
	record := shader(b.f, s.shader)
	mesh := ir.Mesh{id = fmt.aprintf("%d", number)}
	// The collision of a baked model, when it has any, is a brush of its own.
	mesh.role = .Drawn
	material := material_name(record.name)
	instances := 1
	corners := s.vertices
	if s.kind == .Foliage {
		// patch_height vertices of a small mesh, then one vertex per copy of it.
		corners = s.patch_height
		instances = s.patch_width
		if corners <= 0 || instances <= 0 || corners + instances != s.vertices {
			b.bad_surface += 1
			return
		}
	}
	for copy_number in 0 ..< instances {
		shift: geom.Vec3
		if s.kind == .Foliage {
			shift = vec(vertex(b.f, s.first_vertex + corners + copy_number).position)
		}
		base := u32(len(mesh.vertices))
		for i in 0 ..< corners {
			v := vertex(b.f, s.first_vertex + i)
			append(&mesh.vertices, ir.Mesh_Vertex{geom.add(vec(v.position), shift), vec(v.normal), v.st, v.color})
		}
		for k := 0; k + 2 < s.indices; k += 3 {
			// Clockwise in the file, counter-clockwise in the IR.
			append(&mesh.indices,
				base + u32(index(b.f, s.first_index + k)),
				base + u32(index(b.f, s.first_index + k + 2)),
				base + u32(index(b.f, s.first_index + k + 1)))
		}
	}
	append(&mesh.sections, ir.Mesh_Section{material, 0, len(mesh.indices)})
	ir.add_material(b.doc, &b.materials, material)
	append(&entity.meshes, ir.add_mesh(b.doc, mesh))
}
