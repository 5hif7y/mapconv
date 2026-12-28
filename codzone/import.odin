package codzone

import "core:fmt"
import "core:strings"
import "../diag"
import "../drawn"
import "../geom"
import "../ir"
import "../quake"

// Surface flags. A side the game does not draw is one of the editor's tools.
SKY :: 0x4
UNDRAWN :: 0x80

CONTENTS_DETAIL :: 0x8000000

Builder :: struct {
	w:         ^World,
	doc:       ^ir.Document,
	d:         ^diag.Diagnostics,
	materials: map[string]int,
	open:      int,
	// alike are the materials by their flags, for the version that names none in its brushes.
	alike:     map[[2]u32]int,
	unlike:    int, // sides whose flags no material has
	// used are the triangles already imported: several trees share a run of them.
	used:      []bool,
}

import_document :: proc(data: []u8, source_path: string) -> (doc: ir.Document, d: diag.Diagnostics) {
	d = diag.init()
	doc = ir.init_document(.CoD_Zone, quake.frame_of(.Quake3_MAP))
	doc.metadata.source_path = source_path
	w, reason := open(data)
	defer destroy(&w)
	if reason != "" {
		diag.err(&d, "zone.zone", reason, source_path)
		return
	}
	doc.metadata.variant = fmt.aprintf("iwff/%d", w.layout.version)
	build(&w, &doc, &d, source_path)
	return
}

build :: proc(w: ^World, doc: ^ir.Document, d: ^diag.Diagnostics, path: string) {
	b := Builder{w = w, doc = doc, d = d, materials = make(map[string]int)}
	defer delete(b.materials)
	b.used = make([]bool, w.count[.Triangles])
	defer delete(b.used)
	doc.skies_known = true
	doc.skies["sky"] = true
	for i in 0 ..< w.count[.Materials] {
		if m := material(w, i); m.surface & SKY != 0 {
			doc.skies[material_name(m)] = true
		}
	}
	defer delete(b.alike)
	if !w.layout.named {
		for i in 0 ..< w.count[.Materials] {
			m := material(w, i)
			if key := ([2]u32{m.surface, m.contents &~ CONTENTS_DETAIL}); key not_in b.alike {
				b.alike[key] = i
			}
		}
	}
	// Brushes and triangles of the other models; what is left over is the world's.
	taken := make([]bool, w.count[.Brushes])
	defer delete(taken)
	trees_taken := make([]bool, w.count[.Trees])
	defer delete(trees_taken)
	lists := make([][dynamic]int, w.count[.Models])
	defer {
		for l in lists {
			delete(l)
		}
		delete(lists)
	}
	for i in 1 ..< w.count[.Models] {
		leaf := model_leaf(w, i)
		collect_brushes(w, leaf.brush_node, &lists[i])
		for number in lists[i] {
			if number < len(taken) {
				taken[number] = true
			}
		}
		for t in leaf.first_tree ..< min(leaf.first_tree + leaf.trees, len(trees_taken)) {
			claim(w, t, trees_taken)
		}
	}
	unplaced := 0
	placed := make([]bool, w.count[.Models])
	defer delete(placed)
	for entity, i in quake.read_entity_text(strings.clone(w.entity_text), path, d) {
		entity := entity
		if i == 0 {
			entity.id = ""
			for number in 0 ..< w.count[.Brushes] {
				if !taken[number] {
					import_brush(&b, number, &entity)
				}
			}
			world_trees(&b, &entity, trees_taken)
			doc.world = entity
			continue
		}
		if number := quake.take_model(&entity, w.count[.Models], d); number > 0 {
			placed[number] = true
			for at in lists[number] {
				if at < w.count[.Brushes] {
					import_brush(&b, at, &entity)
				}
			}
			leaf := model_leaf(w, number)
			for t in leaf.first_tree ..< min(leaf.first_tree + leaf.trees, w.count[.Trees]) {
				import_tree(&b, t, &entity)
			}
			ir.move_solids(doc, &entity, entity.origin)
		}
		ir.add_entity(doc, entity)
	}
	for p, i in placed {
		unplaced += i > 0 && !p && len(lists[i]) > 0 ? 1 : 0
	}
	diag.info(d, "zone.level", describe(w), path)
	diag.warn(d, "zone.drawing-not-read", "the drawn world is not read yet: textures keep their names with a default mapping, and the terrain is the collision mesh", path)
	if !w.layout.named {
		diag.warn(d, "zone.sides-without-name", fmt.aprintf("the solids of this game do not say their texture; each side has the first one with the same flags, and %d side(s) have none like them", b.unlike), path)
	}
	if n := w.count[.Static_Models]; n > 0 {
		diag.info(d, "zone.models-left-out", fmt.aprintf("%d placed model(s) of the level are not read", n), path)
	}
	lost := 0
	for u in b.used {
		lost += u ? 0 : 1
	}
	if lost > 0 {
		diag.warn(d, "zone.triangles-left-out", fmt.aprintf("%d of %d collision triangle(s) are in no tree that is part of the level", lost, len(b.used)), path)
	}
	if unplaced > 0 {
		diag.info(d, "zone.unplaced-models", fmt.aprintf("%d model(s) with solids belong to no entity: the game places them itself, or their entity was taken out when the level was compiled", unplaced), path)
	}
	if b.open > 0 {
		diag.warn(d, "zone.open-brush", fmt.aprintf("%d brush(es) enclose no volume and were dropped", b.open), path)
	}
}

// claim marks a tree and all under it.
claim :: proc(w: ^World, number: int, taken: []bool) {
	if number < 0 || number >= len(taken) || taken[number] {
		return
	}
	taken[number] = true
	t := tree(w, number)
	for i in 0 ..< t.children {
		claim(w, t.first + i, taken)
	}
}

// world_trees imports every tree nobody owns that is not under another one.
world_trees :: proc(b: ^Builder, entity: ^ir.Entity, taken: []bool) {
	child := make([]bool, len(taken))
	defer delete(child)
	for i in 0 ..< len(taken) {
		t := tree(b.w, i)
		for k in 0 ..< t.children {
			if at := t.first + k; at >= 0 && at < len(child) {
				child[at] = true
			}
		}
	}
	for i in 0 ..< len(taken) {
		if !taken[i] && !child[i] {
			import_tree(b, i, entity)
		}
	}
}

// material_name puts the editor's tools in the directory the rest of the family has them in.
material_name :: proc(m: Material) -> string {
	if m.name == "" {
		return "common/caulk"
	}
	if m.surface & UNDRAWN != 0 && m.surface & SKY == 0 {
		return strings.concatenate({"common/", m.name})
	}
	return strings.clone(m.name)
}

// material_of finds what a side is made of. Black Ops keeps the flags of a side and not its
// name; the first material with the same flags sounds and stops alike, and may look different.
material_of :: proc(b: ^Builder, of: Substance) -> Material {
	if of.material >= 0 {
		return material(b.w, of.material)
	}
	if i, ok := b.alike[{of.surface, of.contents &~ CONTENTS_DETAIL}]; ok {
		return material(b.w, i)
	}
	b.unlike += 1
	return {of.surface & SKY != 0 ? "sky" : "unnamed", of.surface, of.contents}
}

import_brush :: proc(b: ^Builder, number: int, entity: ^ir.Entity) {
	record := brush(b.w, number)
	out := ir.make_brush(fmt.aprintf("%d", number + 1), .Add)
	add :: proc(b: ^Builder, out: ^ir.Brush, p: geom.Plane, of: Substance) {
		m := material_of(b, of)
		face := ir.make_face(p, quake.classic_projection(p.normal, {0, 0}, 0, {0.5, 0.5}), material_name(m))
		face.flags = m.surface
		append(&out.faces, face)
	}
	for k in 0 ..< 6 {
		n: [3]f64
		n[k % 3] = k < 3 ? -1 : 1
		add(b, &out, {{n.x, n.y, n.z}, k < 3 ? -record.mins[k] : record.maxs[k - 3]}, record.box[k])
	}
	for k in 0 ..< record.sides {
		if p, m, ok := side(b.w, record, k); ok {
			p.normal, _ = geom.normalize(p.normal)
			add(b, &out, p, m)
		}
	}
	ir.derive_windings(&out)
	// The box is always there; most of the time another side cuts it off.
	kept := 0
	for i in 0 ..< len(out.faces) {
		if drawn.width(out.faces[i].winding[:]) >= drawn.SLIVER_WIDTH {
			out.faces[kept] = out.faces[i]
			kept += 1
		}
	}
	resize(&out.faces, kept)
	if kept < 4 {
		b.open += 1
		return
	}
	out.detail = record.contents & CONTENTS_DETAIL != 0
	ir.push_property(&out.props, "map.contents", f64(record.contents))
	for &face in out.faces {
		ir.add_material(b.doc, &b.materials, face.material)
		if face.flags != 0 {
			ir.push_property(&face.props, "map.surface", f64(face.flags))
		}
	}
	append(&entity.brushes, ir.add_brush(b.doc, out))
}

import_tree :: proc(b: ^Builder, number: int, entity: ^ir.Entity) {
	mesh := ir.Mesh{id = fmt.aprintf("collision-%d", number), role = .Collision}
	local := make(map[int]u32)
	defer delete(local)
	walk :: proc(b: ^Builder, mesh: ^ir.Mesh, local: ^map[int]u32, number, depth: int) {
		if number < 0 || number >= b.w.count[.Trees] || depth > 64 {
			return
		}
		t := tree(b.w, number)
		if t.children > 0 {
			for i in 0 ..< t.children {
				walk(b, mesh, local, t.first + i, depth + 1)
			}
			return
		}
		first, count := partition(b.w, t.first)
		start := len(mesh.indices)
		name := material_name(material(b.w, t.material))
		for i in first ..< first + count {
			corners, ok := triangle(b.w, i)
			if !ok || b.used[i] {
				continue
			}
			b.used[i] = true
			for k in ([3]int{0, 2, 1}) {
				at := corners[k]
				if at not_in local {
					p := vertex(b.w, at)
					local[at] = u32(len(mesh.vertices))
					append(&mesh.vertices, ir.Mesh_Vertex{position = p, st = {p.x / 128, p.y / 128}, color = {255, 255, 255, 255}})
				}
				append(&mesh.indices, local[at])
			}
		}
		if len(mesh.indices) == start {
			return
		}
		ir.add_material(b.doc, &b.materials, name)
		if n := len(mesh.sections); n > 0 && mesh.sections[n - 1].material == name {
			mesh.sections[n - 1].index_count = len(mesh.indices) - mesh.sections[n - 1].first_index
		} else {
			append(&mesh.sections, ir.Mesh_Section{name, start, len(mesh.indices) - start})
		}
	}
	walk(b, &mesh, &local, number, 0)
	if len(mesh.indices) > 0 {
		append(&entity.meshes, ir.add_mesh(b.doc, mesh))
	}
}
