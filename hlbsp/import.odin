package hlbsp

import "core:fmt"
import "core:mem/virtual"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"
import "../quake"

Builder :: struct {
	f:         ^File,
	doc:       ^ir.Document,
	d:         ^diag.Diagnostics,
	materials: map[string]int,
	thin:      int,
	divided:   int,
	joined:    int,
	ambiguous: int,
	hidden:    int,
	from_hull: int,
	empty:     int,
	liquids:   map[int]int, // content -> a texinfo that shows it
}

import_document :: proc(data: []u8, source_path: string) -> (doc: ir.Document, d: diag.Diagnostics) {
	d = diag.init()
	doc = ir.init_document(.GoldSrc_BSP, quake.frame_of(.Valve_220))
	doc.metadata.source_path = source_path
	f, reason := open(data)
	if reason != "" {
		diag.err(&d, "bsp30.header", reason, source_path)
		return
	}
	doc.metadata.variant = f.blue_shift ? "bsp/30 blue shift" : "bsp/30"
	for lump in ([]Lump{.Entities, .Planes, .Textures, .Vertices, .Nodes, .Texinfo, .Faces, .Clipnodes, .Leafs, .Edges, .Surfedges, .Models}) {
		if why, _ := check(&f, lump); why != "" {
			diag.err(&d, "bsp30.bad-lump", why, source_path)
			return
		}
	}
	b := Builder{f = &f, doc = &doc, d = &d}
	embedded := 0
	for i in 0 ..< texture_count(&f) {
		if t, ok := texture(&f, i); ok {
			embedded += t.embedded ? 1 : 0
			if t.name not_in b.materials {
				number := ir.add_material(&doc, &b.materials, t.name)
				doc.materials[number].width = t.width
				doc.materials[number].height = t.height
			}
		}
	}
	defer delete(b.materials)
	defer delete(b.liquids)

	owned := make([]bool, count(&f, .Models))
	defer delete(owned)
	entities := quake.read_entity_text(entity_text(&f), source_path, &d)
	places := make([dynamic]geom.Vec3, 0, len(entities))
	defer delete(places)
	for e in entities {
		append(&places, e.origin)
	}
	for entity, i in entities {
		entity := entity
		number := i == 0 ? 0 : quake.take_model(&entity, len(owned), &d)
		if number >= 0 {
			owned[number] = true
			import_model(&b, number, &entity, number == 0 ? places[:] : nil)
			// A model with an origin brush is stored around it.
			ir.move_solids(&doc, &entity, entity.origin)
		}
		if i == 0 {
			entity.id = ""
			doc.world = entity
		} else {
			ir.add_entity(&doc, entity)
		}
	}
	report(&b, owned, embedded, source_path)
	return
}

report :: proc(b: ^Builder, owned: []bool, embedded: int, path: string) {
	diag.info(b.d, "bsp30.solids-rebuilt", fmt.aprintf("%d solid(s) rebuilt from the drawing tree: %d cuts to separate textures, %d joins; they are not the author's brushes, and six slabs around them close the map", len(b.doc.brushes), b.divided, b.joined), path)
	diag.info(b.d, "bsp30.hidden-sides", fmt.aprintf("%d side(s) nobody sees get a compiler texture; the author's is not in the file", b.hidden), path)
	if b.ambiguous > 0 {
		diag.warn(b.d, "bsp30.side-texture-approximated", fmt.aprintf("%d side(s) show several textures and could not be divided; the largest is used", b.ambiguous), path)
	}
	if b.thin > 0 {
		diag.info(b.d, "bsp30.thin-leaves", fmt.aprintf("%d leaf region(s) thinner than %.2f units were dropped", b.thin, THIN), path)
	}
	if b.from_hull > 0 {
		diag.info(b.d, "bsp30.solids-from-hull", fmt.aprintf("%d undrawn model(s) were rebuilt from the player's collision tree", b.from_hull), path)
	}
	if b.empty > 0 {
		diag.warn(b.d, "bsp30.empty-model", fmt.aprintf("%d brush entit(ies) have a model with no solid in any tree", b.empty), path)
	}
	orphans := 0
	for seen in owned {
		orphans += seen ? 0 : 1
	}
	if orphans > 0 {
		diag.warn(b.d, "bsp30.orphan-models", fmt.aprintf("%d brush model(s) are not used by any entity and were left out", orphans), path)
	}
	diag.info(b.d, "bsp30.clip-brushes", "clip brushes of the world exist only in the enlarged collision trees and are not recovered", path)
	if count(b.f, .Lighting) > 0 {
		diag.info(b.d, "bsp30.lighting", "baked light is not converted; the target compiler lights the map again", path)
	}
	if embedded > 0 {
		diag.info(b.d, "bsp30.embedded-textures", fmt.aprintf("%d texture image(s) are inside the map; only their names and sizes are read", embedded), path)
	}
}

// projection keeps GoldSrc's texel axes as unit vectors with a scale.
projection :: proc(info: Texinfo) -> ir.TexProjection {
	uv := ir.default_tex_projection()
	u, v := vec(info.s), vec(info.t)
	lu, lv := geom.length(u), geom.length(v)
	if lu == 0 || lv == 0 {
		return uv
	}
	return {u = geom.div(u, lu), v = geom.div(v, lv), u_scale = 1 / lu, v_scale = 1 / lv, u_offset = info.s_offset, v_offset = info.t_offset}
}

is_liquid :: proc(contents: int) -> bool {
	return contents <= CONTENTS_WATER && contents >= CONTENTS_LAVA || contents <= CONTENTS_CURRENT_FIRST && contents >= CONTENTS_CURRENT_LAST
}

import_model :: proc(b: ^Builder, number: int, entity: ^ir.Entity, reach: []geom.Vec3) {
	// The cutting makes many short-lived polygons.
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		diag.err(b.d, "bsp30.memory", "out of memory")
		return
	}
	defer virtual.arena_destroy(&arena)
	outer := context.allocator
	context.allocator = virtual.arena_allocator(&arena)
	s := solve(b.f, number, reach)
	hull := false
	if number == 0 {
		for slab in shell(model(b.f, 0), reach) {
			append(&s.regions, slab)
		}
	}
	if len(s.regions) == 0 && number > 0 {
		s = solve_hull(b.f, number)
		hull = len(s.regions) > 0
	}
	context.allocator = outer

	b.from_hull += hull ? 1 : 0
	b.empty += len(s.regions) == 0 ? 1 : 0
	b.thin += s.thin
	b.divided += s.divided
	b.joined += s.joined
	b.ambiguous += s.ambiguous
	for r in s.regions {
		if !is_liquid(r.contents) {
			continue
		}
		for side in r.sides {
			if side.texinfo != HIDDEN && r.contents not_in b.liquids {
				b.liquids[r.contents] = side.texinfo
			}
		}
	}
	for r in s.regions {
		add_solid(b, entity, r, hull)
	}
}

add_solid :: proc(b: ^Builder, entity: ^ir.Entity, r: Region, hull: bool) {
	out := ir.make_brush(fmt.aprintf("%d", len(b.doc.brushes) + 1), .Add)
	// GoldSrc reads what a brush is from its texture, so a side nobody sees must not
	// contradict the rest.
	filler, has_filler := HIDDEN, false
	if is_liquid(r.contents) {
		for side in r.sides {
			if side.texinfo != HIDDEN {
				filler, has_filler = side.texinfo, true
			}
		}
		if !has_filler {
			filler, has_filler = b.liquids[r.contents]
		}
	}
	for side in r.sides {
		number := side.texinfo
		if number == HIDDEN {
			b.hidden += 1
			if has_filler {
				number = filler
			}
		}
		name := r.contents == CONTENTS_SKY ? "sky" : hull ? "clip" : "null"
		uv := quake.classic_projection(side.plane.normal, {0, 0}, 0, {1, 1})
		if number != HIDDEN {
			info := texinfo(b.f, number)
			if t, ok := texture(b.f, info.texture); ok {
				name = t.name
				// Another side's axes can be edge-on here.
				if side.texinfo != HIDDEN {
					uv = projection(info)
				}
			}
		}
		if number == HIDDEN || name not_in b.materials {
			name = strings.clone(name)
			ir.add_material(b.doc, &b.materials, name)
		}
		face := ir.make_face(side.plane, uv, name)
		append(&face.winding, ..side.winding)
		face.winding_source = .Derived
		append(&out.faces, face)
	}
	if r.contents != CONTENTS_SOLID {
		ir.push_property(&out.props, "map.contents", f64(r.contents))
	}
	append(&entity.brushes, ir.add_brush(b.doc, out))
}
