package convert

import "core:fmt"
import "core:slice"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"

// Curved patches and displacements hold the same kind of surface, a regular grid, so
// each can be written as the other.

// MAX_DISPLACEMENTS is Source's limit per map.
MAX_DISPLACEMENTS :: 2048

// weights of a quadratic Bezier at t.
bezier :: proc(t: f64) -> [3]f64 {
	return {(1 - t) * (1 - t), 2 * t * (1 - t), t * t}
}

// patch_at evaluates a patch at column u and row v, counted in pieces.
patch_at :: proc(p: ^ir.Patch, u, v: f64) -> ir.Patch_Point {
	pieces_x, pieces_y := (p.width - 1) / 2, (p.height - 1) / 2
	px, py := clamp(int(u), 0, pieces_x - 1), clamp(int(v), 0, pieces_y - 1)
	bu, bv := bezier(u - f64(px)), bezier(v - f64(py))
	out: ir.Patch_Point
	for j in 0 ..< 3 {
		for i in 0 ..< 3 {
			c := p.points[(py * 2 + j) * p.width + px * 2 + i]
			w := bu[i] * bv[j]
			out.position = geom.add(out.position, geom.mul(c.position, w))
			out.st += c.st * w
		}
	}
	return out
}

// chunks splits n pieces in runs of `largest`, 2 or 1, so that a grid of eight steps
// always lands on the joints.
chunks :: proc(n, largest: int) -> [dynamic][2]int {
	out := make([dynamic][2]int, 0, n)
	for start := 0; start < n; {
		size := 1
		for size * 2 <= largest && start + size * 2 <= n {
			size *= 2
		}
		append(&out, [2]int{start, size})
		start += size
	}
	return out
}

displacement_count :: proc(doc: ^ir.Document, largest: int) -> int {
	total := 0
	for p in doc.patches {
		a, b := chunks((p.width - 1) / 2, largest), chunks((p.height - 1) / 2, largest)
		total += len(a) * len(b)
		delete(a)
		delete(b)
	}
	return total
}

// patches_to_displacements replaces every patch by brushes with one displaced face.
patches_to_displacements :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	if len(doc.patches) == 0 {
		return
	}
	largest := 1
	for displacement_count(doc, largest) > MAX_DISPLACEMENTS && largest < 8 {
		largest *= 2
	}
	made := 0
	convert_all :: proc(doc: ^ir.Document, e: ^ir.Entity, largest: int, made: ^int) {
		for i in e.patches {
			for index in displace(doc, &doc.patches[i], largest) {
				append(&e.brushes, index)
				made^ += 1
			}
		}
		clear(&e.patches)
	}
	convert_all(doc, &doc.world, largest, &made)
	entity_patches := 0
	for &e in doc.entities {
		// Source has no displacements in brush entities.
		if len(e.patches) > 0 {
			entity_patches += len(e.patches)
			append(&doc.world.patches, ..e.patches[:])
			clear(&e.patches)
		}
	}
	if entity_patches > 0 {
		diag.warn(dg, "convert.entity-patches", fmt.aprintf("%d curved surface(s) of moving entities stay still in the world; Source has no displacements in entities", entity_patches))
		convert_all(doc, &doc.world, largest, &made)
	}
	diag.info(dg, "convert.patches-to-displacements", fmt.aprintf("%d curved patch(es) became %d displacement(s)", len(doc.patches), made))
	if made > MAX_DISPLACEMENTS {
		diag.warn(dg, "convert.too-many-displacements", fmt.aprintf("%d displacements, over Source's limit of %d", made, MAX_DISPLACEMENTS))
	}
	clear(&doc.patches)
}

displace :: proc(doc: ^ir.Document, p: ^ir.Patch, largest: int) -> [dynamic]int {
	out := make([dynamic]int, 0, 4, context.temp_allocator)
	columns, rows := chunks((p.width - 1) / 2, largest), chunks((p.height - 1) / 2, largest)
	defer delete(columns)
	defer delete(rows)
	// Four segments a piece, down to one when eight pieces share a displacement.
	for row in rows {
		for column in columns {
			longest := max(row[1], column[1])
			steps_power := longest == 1 ? 2 : 3
			append(&out, displace_chunk(doc, p, column, row, steps_power))
		}
	}
	return out
}

displace_chunk :: proc(doc: ^ir.Document, p: ^ir.Patch, column, row: [2]int, power: int) -> int {
	steps := 1 << uint(power)
	n := steps + 1
	grid := new(ir.Grid)
	grid.power = power
	grid.points = make([dynamic]geom.Vec3, n * n)
	grid.alphas = make([dynamic]f64, n * n)
	corner_st: [2][2][2]f64
	// Rows of the grid run along the patch's rows and its columns along the columns,
	// which puts the front on the side the patch has it (column direction x row).
	for i in 0 ..< n {
		for j in 0 ..< n {
			at := patch_at(p, f64(column[0]) + f64(column[1]) * f64(j) / f64(steps), f64(row[0]) + f64(row[1]) * f64(i) / f64(steps))
			grid.points[i * n + j] = at.position
			if (i == 0 || i == steps) && (j == 0 || j == steps) {
				corner_st[i / steps][j / steps] = at.st
			}
		}
	}
	p00, p01 := grid.points[0], grid.points[steps]
	p10, p11 := grid.points[steps * n], grid.points[steps * n + steps]
	down := geom.mul(geom.add(geom.sub(p10, p00), geom.sub(p11, p01)), 0.5)
	across := geom.mul(geom.add(geom.sub(p01, p00), geom.sub(p11, p10)), 0.5)
	center := geom.mul(geom.add(geom.add(p00, p01), geom.add(p10, p11)), 0.25)
	down, across = base_axes(grid.points[:], n, down, across)
	origin := geom.sub(center, geom.mul(geom.add(down, across), 0.5))

	separate(grid, down, across)

	normal, _ := geom.normalize(geom.cross(across, down))
	corners := [4]geom.Vec3{origin, geom.add(origin, down), geom.add(geom.add(origin, down), across), geom.add(origin, across)}
	grid.base = corners

	// The texture is flat over the base: s and t along `across` and `down`, by the
	// average change between the corners.
	ds := (corner_st[0][1] - corner_st[0][0] + corner_st[1][1] - corner_st[1][0]) / 2
	dt := (corner_st[1][0] - corner_st[0][0] + corner_st[1][1] - corner_st[0][1]) / 2
	middle := (corner_st[0][0] + corner_st[0][1] + corner_st[1][0] + corner_st[1][1]) / 4
	nn := geom.cross(across, down)
	dual_across := geom.div(geom.cross(down, nn), geom.length_sq(nn))
	dual_down := geom.div(geom.cross(nn, across), geom.length_sq(nn))
	axis :: proc(a, d: geom.Vec3, ga, gd: f64) -> geom.Vec3 {
		return geom.add(geom.mul(a, ga), geom.mul(d, gd))
	}
	u, v := axis(dual_across, dual_down, ds[0], dt[0]), axis(dual_across, dual_down, ds[1], dt[1])
	uv := ir.TexProjection {
		u = u, v = v,
		u_offset = middle[0] - geom.dot(u, center),
		v_offset = middle[1] - geom.dot(v, center),
		u_scale = 1, v_scale = 1,
		normalized = true,
	}
	// A texture that does not change along an axis has no projection the compiler accepts.
	if geom.length(geom.cross(u, v)) < 1e-9 {
		a, _ := geom.normalize(across)
		d, _ := geom.normalize(down)
		uv = {u = a, v = d, u_scale = 0.5, v_scale = 0.5}
	}

	DEPTH :: 8.0
	brush := ir.make_brush("", .Add)
	face := ir.make_face({normal, geom.dot(normal, origin)}, uv, p.material)
	face.grid = grid
	append(&brush.faces, face)
	back := ir.make_face({geom.neg(normal), DEPTH - geom.dot(normal, origin)}, nodraw_projection(normal), "TOOLS/TOOLSNODRAW")
	append(&brush.faces, back)
	for i in 0 ..< 4 {
		edge := geom.sub(corners[(i + 1) % 4], corners[i])
		side, _ := geom.normalize(geom.cross(normal, edge))
		if geom.dot(side, geom.sub(center, corners[i])) > 0 {
			side = geom.neg(side)
		}
		append(&brush.faces, ir.make_face({side, geom.dot(side, corners[i])}, nodraw_projection(side), "TOOLS/TOOLSNODRAW"))
	}
	ir.derive_windings(&brush)
	return ir.add_brush(doc, brush)
}

// MIN_TRIANGLE is the smallest triangle a displacement may have. Curves that close to a
// point have triangles without area, and vbsp stops at the first one: "Displacement has
// bad geometry", "Can't compile displacement physics".
MIN_TRIANGLE :: 0.1

// separate spreads the points of a grid with collapsed triangles along its own rows and
// columns, by the smallest step that gives every triangle an area. Grids without one
// are left alone.
separate :: proc(g: ^ir.Grid, down, across: geom.Vec3) {
	if smallest_triangle(g, g.points[:]) >= MIN_TRIANGLE {
		return
	}
	n := ir.grid_side(g)
	d, _ := geom.normalize(down)
	a, _ := geom.normalize(across)
	middle := f64(n - 1) / 2
	moved := make([]geom.Vec3, len(g.points))
	defer delete(moved)
	for step := 0.0625; step <= 4; step *= 1.5 {
		for i in 0 ..< n {
			for j in 0 ..< n {
				shift := geom.add(geom.mul(d, (f64(i) - middle) * step), geom.mul(a, (f64(j) - middle) * step))
				moved[i * n + j] = geom.add(g.points[i * n + j], shift)
			}
		}
		if smallest_triangle(g, moved) >= MIN_TRIANGLE {
			break
		}
	}
	copy(g.points[:], moved)
}

// smallest_triangle looks at both ways of cutting each cell in two.
smallest_triangle :: proc(g: ^ir.Grid, points: []geom.Vec3) -> f64 {
	n := ir.grid_side(g)
	area :: proc(a, b, c: geom.Vec3) -> f64 {
		return geom.length(geom.cross(geom.sub(b, a), geom.sub(c, a))) / 2
	}
	least := max(f64)
	for i in 0 ..< n - 1 {
		for j in 0 ..< n - 1 {
			a, b := points[i * n + j], points[i * n + j + 1]
			c, d := points[(i + 1) * n + j], points[(i + 1) * n + j + 1]
			least = min(least, area(a, b, c), area(b, c, d), area(a, b, d), area(a, c, d))
		}
	}
	return least
}

// nodraw_projection is any valid mapping for a face nobody sees.
nodraw_projection :: proc(normal: geom.Vec3) -> ir.TexProjection {
	u, v := geom.plane_basis(normal)
	return {u = u, v = v, u_scale = 0.25, v_scale = 0.25}
}

// base_axes makes sure the base quad has an area. A half pipe whose ends meet, or a
// patch collapsed to a line at one side, has corners that do not span one; then the
// base takes the size of the surface itself.
base_axes :: proc(points: []geom.Vec3, n: int, down, across: geom.Vec3) -> (geom.Vec3, geom.Vec3) {
	area := geom.length(geom.cross(across, down))
	if area > 0.05 * geom.length(across) * geom.length(down) && geom.length(across) > 0.5 && geom.length(down) > 0.5 {
		return down, across
	}
	length_across, length_down := 0.0, 0.0
	normal: geom.Vec3
	for i in 0 ..< n - 1 {
		for j in 0 ..< n - 1 {
			a, b, c := points[i * n + j], points[i * n + j + 1], points[(i + 1) * n + j]
			normal = geom.add(normal, geom.cross(geom.sub(b, a), geom.sub(c, a)))
			length_across += geom.length(geom.sub(b, a)) / f64(n - 1)
			length_down += geom.length(geom.sub(c, a)) / f64(n - 1)
		}
	}
	facing, ok := geom.normalize(normal)
	if !ok {
		facing = geom.VEC3_Z
	}
	along: geom.Vec3
	along, ok = geom.normalize(geom.sub(across, geom.mul(facing, geom.dot(across, facing))))
	if !ok || geom.length(across) < 0.5 {
		// across x down must stay on the facing side.
		d, down_ok := geom.normalize(geom.sub(down, geom.mul(facing, geom.dot(down, facing))))
		if down_ok && geom.length(down) >= 0.5 {
			along = geom.cross(d, facing)
		} else {
			along, _ = geom.plane_basis(facing)
		}
	}
	return geom.mul(geom.cross(facing, along), max(length_down, 1)), geom.mul(along, max(length_across, 1))
}

// displacements_to_patches turns displaced faces into patches that pass through every
// vertex: between two of them the middle control point sits at 2m - (a + b) / 2.
displacements_to_patches :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	made := 0
	normalize_displaced(doc)
	convert_entity :: proc(doc: ^ir.Document, e: ^ir.Entity, made: ^int) {
		kept := make([dynamic]int, 0, len(e.brushes))
		for index in e.brushes {
			displaced := false
			for &face in doc.brushes[index].faces {
				if face.grid == nil {
					continue
				}
				displaced = true
				append(&e.patches, ir.add_patch(doc, grid_to_patch(&face, len(doc.patches))))
				made^ += 1
			}
			// The compiler throws the carrier brush away; so does the conversion.
			if !displaced {
				append(&kept, index)
			}
		}
		e.brushes = kept
	}
	convert_entity(doc, &doc.world, &made)
	for &e in doc.entities {
		convert_entity(doc, &e, &made)
	}
	if made > 0 {
		diag.info(dg, "convert.displacements-to-patches", fmt.aprintf("%d displacement(s) became curved patches through the same points", made))
	}
}

// normalize_displaced puts the mapping of displaced faces in whole textures, which is
// what patches store.
normalize_displaced :: proc(doc: ^ir.Document) {
	sizes := make(map[string][2]int)
	defer delete(sizes)
	for m in doc.materials {
		if m.width > 0 && m.height > 0 {
			sizes[m.name] = {m.width, m.height}
		}
	}
	for &brush in doc.brushes {
		for &face in brush.faces {
			if face.grid != nil {
				size, known := sizes[face.material]
				if !known {
					size = {128, 128}
				}
				face.uv = ir.rescale_projection(face.uv, true, size[0], size[1])
			}
		}
	}
}

grid_to_patch :: proc(face: ^ir.Face, number: int) -> ir.Patch {
	g := face.grid
	steps := 1 << uint(g.power)
	n := steps + 1
	p := ir.Patch{id = fmt.aprintf("%d", number + 1), width = n, height = n, material = face.material}
	p.points = make([dynamic]ir.Patch_Point, n * n)
	for i in 0 ..< n {
		for j in 0 ..< n {
			u, v := ir.texel_at(face.uv, ir.grid_base(g, i, j))
			p.points[i * n + j] = {g.points[i * n + j], {u, v}}
		}
	}
	middle :: proc(a, m, b: ir.Patch_Point) -> ir.Patch_Point {
		return {geom.sub(geom.mul(m.position, 2), geom.mul(geom.add(a.position, b.position), 0.5)), m.st * 2 - (a.st + b.st) / 2}
	}
	for i in 0 ..< n {
		for j := 1; j < n; j += 2 {
			p.points[i * n + j] = middle(p.points[i * n + j - 1], p.points[i * n + j], p.points[i * n + j + 1])
		}
	}
	for i := 1; i < n; i += 2 {
		for j in 0 ..< n {
			p.points[i * n + j] = middle(p.points[(i - 1) * n + j], p.points[i * n + j], p.points[(i + 1) * n + j])
		}
	}
	return p
}

// spare_patches_to_meshes tessellates the curves that do not fit in Source's displacement
// limit, starting with those that cover the least for what they cost.
spare_patches_to_meshes :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	total := displacement_count(doc, 1)
	moved := make([]bool, len(doc.patches))
	defer delete(moved)
	strips, count := 0, 0
	for &p, i in doc.patches {
		if is_strip(&p) {
			moved[i] = true
			strips += 1
			total -= (p.width - 1) / 2 * ((p.height - 1) / 2)
		}
	}
	if total <= MAX_DISPLACEMENTS && strips == 0 {
		return
	}
	Cost :: struct {
		patch, pieces: int,
		worth:         f64,
	}
	list := make([]Cost, len(doc.patches))
	defer delete(list)
	for &p, i in doc.patches {
		pieces := (p.width - 1) / 2 * ((p.height - 1) / 2)
		area := 0.0
		for y in 0 ..< p.height - 1 {
			for x in 0 ..< p.width - 1 {
				a, b := p.points[y * p.width + x].position, p.points[y * p.width + x + 1].position
				c, d := p.points[(y + 1) * p.width + x + 1].position, p.points[(y + 1) * p.width + x].position
				area += geom.length(geom.cross(geom.sub(c, a), geom.sub(d, b))) / 2
			}
		}
		list[i] = {i, pieces, area / f64(pieces)}
	}
	slice.sort_by(list, proc(a, b: Cost) -> bool {
		return a.worth != b.worth ? a.worth < b.worth : a.patch < b.patch
	})
	for c in list {
		if total <= MAX_DISPLACEMENTS {
			break
		}
		if moved[c.patch] {
			continue
		}
		moved[c.patch] = true
		total -= c.pieces
		count += 1
	}
	take :: proc(doc: ^ir.Document, e: ^ir.Entity, moved: []bool) {
		kept := 0
		for i in e.patches {
			if !moved[i] {
				e.patches[kept] = i
				kept += 1
				continue
			}
			append(&e.meshes, ir.add_mesh(doc, tessellate(&doc.patches[i])))
		}
		resize(&e.patches, kept)
	}
	take(doc, &doc.world, moved)
	for &e in doc.entities {
		take(doc, &e, moved)
	}
	if count > 0 {
		diag.info(dg, "convert.patches-to-meshes", fmt.aprintf("%d small curve(s) over Source's %d displacements are written as triangles", count, MAX_DISPLACEMENTS))
	}
	if strips > 0 {
		diag.info(dg, "convert.strips-to-meshes", fmt.aprintf("%d long narrow curve(s) are written as triangles: vbsp cannot build their collision", strips))
	}
}

// is_strip: a piece much longer than wide and only a few units wide. vbsp's physics fails
// on such a displacement, and with it the whole map.
is_strip :: proc(p: ^ir.Patch) -> bool {
	for y := 0; y + 2 < p.height; y += 2 {
		for x := 0; x + 2 < p.width; x += 2 {
			a, b, c := p.points[y * p.width + x].position, p.points[y * p.width + x + 2].position, p.points[(y + 2) * p.width + x].position
			across, along := geom.length(geom.sub(b, a)), geom.length(geom.sub(c, a))
			if min(across, along) < 20 && max(across, along) > 12 * min(across, along) {
				return true
			}
		}
	}
	return false
}

// tessellate cuts every piece of a patch in four steps each way.
tessellate :: proc(p: ^ir.Patch) -> ir.Mesh {
	STEPS :: 4
	mesh := ir.Mesh{id = p.id, role = .Both}
	columns, rows := (p.width - 1) / 2 * STEPS, (p.height - 1) / 2 * STEPS
	for y in 0 ..= rows {
		for x in 0 ..= columns {
			u, v := f64(x) / STEPS, f64(y) / STEPS
			at := patch_at(p, u, v)
			E :: 1.0 / 64
			across := geom.sub(patch_at(p, min(u + E, f64(columns) / STEPS), v).position, patch_at(p, max(u - E, 0), v).position)
			along := geom.sub(patch_at(p, u, min(v + E, f64(rows) / STEPS)).position, patch_at(p, u, max(v - E, 0)).position)
			// Zero where the curve closes to a point; the writer then uses the triangle's.
			normal, _ := geom.normalize(geom.cross(across, along))
			append(&mesh.vertices, ir.Mesh_Vertex{at.position, normal, at.st, {255, 255, 255, 255}})
		}
	}
	for y in 0 ..< rows {
		for x in 0 ..< columns {
			a := u32(y * (columns + 1) + x)
			b, c, d := a + 1, a + u32(columns) + 2, a + u32(columns) + 1
			append(&mesh.indices, a, b, c, a, c, d)
		}
	}
	append(&mesh.sections, ir.Mesh_Section{p.material, 0, len(mesh.indices)})
	return mesh
}

// tool_patches_to_brushes replaces the curves with a compiler texture by thin wedges. Nobody
// sees them, they only collide, and vbsp crashes on a displacement with such a texture.
tool_patches_to_brushes :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	STEPS :: 2
	THICK :: 4.0
	curves, wedges, dropped := 0, 0, 0
	convert_all :: proc(doc: ^ir.Document, e: ^ir.Entity, curves, wedges, dropped: ^int) {
		kept := 0
		for i in e.patches {
			p := &doc.patches[i]
			if !strings.has_prefix(p.material, "TOOLS/") {
				e.patches[kept] = i
				kept += 1
				continue
			}
			curves^ += 1
			// A volume without collision or a piece of sky has no use as a surface.
			if p.material == "TOOLS/TOOLSTRIGGER" || p.material == "TOOLS/TOOLSSKYBOX" {
				dropped^ += 1
				continue
			}
			columns, rows := (p.width - 1) / 2 * STEPS, (p.height - 1) / 2 * STEPS
			for y in 0 ..< rows {
				for x in 0 ..< columns {
					at :: proc(p: ^ir.Patch, x, y: int) -> geom.Vec3 {
						return patch_at(p, f64(x) / STEPS, f64(y) / STEPS).position
					}
					a, b, c, d := at(p, x, y), at(p, x + 1, y), at(p, x + 1, y + 1), at(p, x, y + 1)
					for corners in ([2][3]geom.Vec3{{a, b, c}, {a, c, d}}) {
						if brush, ok := wedge(corners, THICK, p.material); ok {
							append(&e.brushes, ir.add_brush(doc, brush))
							wedges^ += 1
						}
					}
				}
			}
		}
		resize(&e.patches, kept)
	}
	convert_all(doc, &doc.world, &curves, &wedges, &dropped)
	for &e in doc.entities {
		convert_all(doc, &e, &curves, &wedges, &dropped)
	}
	if curves > 0 {
		diag.info(dg, "convert.tool-curves", fmt.aprintf("%d curve(s) with a compiler texture became %d invisible wedges; %d had no collision and were left out", curves, wedges, dropped))
	}
}

// wedge is the prism behind a triangle.
wedge :: proc(corners: [3]geom.Vec3, thickness: f64, material: string) -> (brush: ir.Brush, ok: bool) {
	normal := geom.normalize(geom.cross(geom.sub(corners[1], corners[0]), geom.sub(corners[2], corners[0]))) or_return
	// vbsp's physics gives up on needles.
	longest := 0.0
	for p, i in corners {
		longest = max(longest, geom.length(geom.sub(corners[(i + 1) % 3], p)))
	}
	if geom.length(geom.cross(geom.sub(corners[1], corners[0]), geom.sub(corners[2], corners[0]))) < longest {
		return
	}
	brush = ir.make_brush("", .Add)
	brush.detail = true
	add :: proc(brush: ^ir.Brush, normal, point: geom.Vec3, material: string) {
		append(&brush.faces, ir.make_face({normal, geom.dot(normal, point)}, ir.default_tex_projection(), material))
	}
	add(&brush, normal, corners[0], material)
	add(&brush, geom.neg(normal), geom.sub(corners[0], geom.mul(normal, thickness)), material)
	for p, i in corners {
		out := geom.normalize(geom.cross(geom.sub(corners[(i + 1) % 3], p), normal)) or_return
		add(&brush, out, p, material)
	}
	ir.derive_windings(&brush)
	return brush, true
}

// QUAKE3_PATCH is the widest curve q3map2 reads.
QUAKE3_PATCH :: 31

// split_patches cuts wide curves at the points two pieces share, which changes nothing.
split_patches :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	cut := 0
	owner :: proc(doc: ^ir.Document, list: ^[dynamic]int, cut: ^int) {
		out := make([dynamic]int, 0, len(list))
		for number in list {
			whole := doc.patches[number]
			append(&out, number)
			if whole.width <= QUAKE3_PATCH && whole.height <= QUAKE3_PATCH {
				continue
			}
			cut^ += 1
			first := true
			for y := 0; y < whole.height - 1; y += QUAKE3_PATCH - 1 {
				for x := 0; x < whole.width - 1; x += QUAKE3_PATCH - 1 {
					piece := whole
					piece.width = min(QUAKE3_PATCH, whole.width - x)
					piece.height = min(QUAKE3_PATCH, whole.height - y)
					piece.points = make([dynamic]ir.Patch_Point, 0, piece.width * piece.height)
					for row in y ..< y + piece.height {
						append(&piece.points, ..whole.points[row * whole.width + x:][:piece.width])
					}
					if first {
						doc.patches[number] = piece
						first = false
					} else {
						append(&out, ir.add_patch(doc, piece))
					}
				}
			}
		}
		list^ = out
	}
	owner(doc, &doc.world.patches, &cut)
	for &e in doc.entities {
		owner(doc, &e.patches, &cut)
	}
	if cut > 0 {
		diag.info(dg, "convert.wide-curves", fmt.aprintf("%d curve(s) with more than %d points on a side were cut in equal ones", cut, QUAKE3_PATCH))
	}
}
