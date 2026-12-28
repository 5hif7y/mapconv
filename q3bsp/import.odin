package q3bsp

import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"
import "../diag"
import "../drawn"
import "../geom"
import "../ir"
import "../quake"

parse_f64 :: proc(s: string) -> (f64, bool) {
	return strconv.parse_f64(s)
}

Builder :: struct {
	f:           ^File,
	doc:         ^ir.Document,
	d:           ^diag.Diagnostics,
	materials:   map[string]int,
	mapper:      drawn.Mapper,
	bevels:      int,
	unmapped:    int, // sides with no drawn polygon
	mapped:      int,
	flares:      int,
	open_brush:  int,
	bad_surface: int,
	open_air:    []bool, // by brush: listed in a leaf the player can be in
	details:     int,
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
	for lump in ([]Lump{.Entities, .Shaders, .Planes, .Leafs, .Leaf_Brushes, .Models, .Brushes, .Brush_Sides, .Vertices, .Indices, .Surfaces}) {
		if why := check(&f, lump); why != "" {
			diag.err(&d, "bsp3.bad-lump", why, source_path)
			return
		}
	}

	doc.skies_known = true
	for i in 0 ..< count(&f, .Shaders) {
		if s := shader(&f, i); s.surface & sky_flag(f.variant) != 0 {
			doc.skies[material_name(s.name)] = true
		}
	}

	b := Builder{f = &f, doc = &doc, d = &d}
	b.materials = make(map[string]int)
	defer delete(b.materials)
	defer drawn.destroy(&b.mapper)
	b.open_air = brushes_in_open_air(&f)
	defer delete(b.open_air)
	import_entities(&b, source_path)

	fmt_report :: proc(b: ^Builder, path: string) {
		if b.unmapped > 0 {
			diag.info(b.d, "bsp3.undrawn-sides", fmt.aprintf("%d of %d brush sides have no drawn surface (hidden, clip or tool faces); they keep their material with a default mapping", b.unmapped, b.unmapped + b.mapped), path)
		}
		if b.details > 0 {
			diag.info(b.d, "bsp3.detail", fmt.aprintf("%d solid(s) lie where the player can be, so they were detail; the compiled map does not say it", b.details), path)
		}
		if b.bevels > 0 {
			diag.info(b.d, "bsp3.bevels-dropped", fmt.aprintf("%d side(s) the compiler added for collision bound nothing and were dropped", b.bevels), path)
		}
		if b.mapper.bent > 0 {
			diag.warn(b.d, "bsp3.texture-not-affine", fmt.aprintf("%d polygon(s) bend their texture; the closest flat mapping is used", b.mapper.bent), path)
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
	owned := make([]bool, count(b.f, .Models))
	defer delete(owned)
	for entity, i in quake.read_entity_text(entity_text(b.f), path, b.d) {
		entity := entity
		number := i == 0 ? 0 : quake.take_model(&entity, len(owned), b.d)
		if number >= 0 {
			owned[number] = true
			import_model(b, number, &entity)
			// A model with an origin brush is stored around it.
			ir.move_solids(b.doc, &entity, entity.origin)
		}
		if i == 0 {
			entity.id = ""
			b.doc.world = entity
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
// sky_flag is the surface flag of a sky. In Jedi Academy the low five bits number the
// kind of surface, so 4 is part of what a grate or a floor is made of.
sky_flag :: proc(v: Variant) -> u32 {
	return v == .RBSP_1 ? 0x2000 : 0x4
}

material_name :: proc(name: string) -> string {
	return strings.trim_prefix(name, "textures/")
}

vec :: proc(v: [3]f64) -> geom.Vec3 {
	return {v.x, v.y, v.z}
}

import_model :: proc(b: ^Builder, number: int, entity: ^ir.Entity) {
	m := model(b.f, number)
	drawn.reset(&b.mapper)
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

// collect_mapping hands a drawn polygon to the mapper.
collect_mapping :: proc(b: ^Builder, s: Surface) {
	corners := make([]drawn.Corner, s.vertices, context.temp_allocator)
	for &c, i in corners {
		v := vertex(b.f, s.first_vertex + i)
		c = {vec(v.position), vec(v.normal), v.st}
	}
	indices := make([]int, s.indices, context.temp_allocator)
	for &n, i in indices {
		n = index(b.f, s.first_index + i)
	}
	if !drawn.add(&b.mapper, s.shader, corners, indices) {
		b.bad_surface += 1
	}
}

CONTENTS_SOLID :: 1

// brushes_in_open_air finds the detail brushes. The compilers clear the flag that says so, but
// not what it did: only the other solids close a leaf, so one that is listed in a leaf where the
// player can be was detail.
brushes_in_open_air :: proc(f: ^File) -> []bool {
	open_air := make([]bool, count(f, .Brushes))
	for i in 1 ..< count(f, .Leafs) {
		cluster, first, brushes := leaf(f, i)
		if cluster < 0 {
			continue
		}
		for n in first ..< first + brushes {
			open_air[leaf_brush(f, n)] = true
		}
	}
	return open_air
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
		if drawn.width(out.faces[i].winding[:]) < drawn.SLIVER_WIDTH {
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
	if !out.detail && contents & CONTENTS_SOLID != 0 && b.open_air[number] {
		sky := false
		for face in out.faces {
			sky ||= face.flags & sky_flag(b.f.variant) != 0
		}
		out.detail = !sky
		b.details += sky ? 0 : 1
	}
	ir.push_property(&out.props, "map.contents", f64(contents))
	for &face, i in out.faces {
		ir.add_material(b.doc, &b.materials, face.material)
		if m := drawn.find(&b.mapper, shaders[i], &face); m != nil {
			face.uv = m.uv
			b.mapped += 1
		} else {
			// Half a unit per texel is what the editors start with.
			face.uv = quake.classic_projection(face.plane.normal, {0, 0}, 0, {0.5, 0.5})
			b.unmapped += 1
			ir.push_property(&face.props, "map.hidden", f64(1))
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
