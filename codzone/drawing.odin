package codzone

import "core:strings"
import "../bin"
import "../geom"

// Drawing_Layout says where the record of the drawn world has each thing.
Drawing_Layout :: struct {
	size:             int,
	// inline are pointers no level goes without, each to something behind the record.
	inline:           []int,
	planes:           int,
	index_count:      int,
	surface_count:    int,
	vertex_count:     int,
	layer_bytes:      int, // of the texture layers behind the vertices
	model_count:      int,
	mins, maxs:       int, // of the level
	material_count:   int,
	// indices_first: the triangles come right behind the record and its names. Otherwise
	// they come behind the texture layers.
	indices_first:    bool,
	surface_size:     int,
	first_vertex:     int, // in a surface; counts and first index follow it
	surface_material: int,
	model_size:       int,
	model_surfaces:   int, // in a model: how many surfaces, and then the first
	model_wide:       bool, // those two are u32 and not u16
	material_size:    int,
	texture_count:    int, // in a material
	techniques:       int,
}

DRAWING_COD4 := Drawing_Layout {
	size = 732,
	inline = {4, 20, 52, 340, 376, 660},
	planes = 8,
	index_count = 16,
	surface_count = 24,
	vertex_count = 48,
	layer_bytes = 60,
	model_count = 336,
	mins = 344,
	maxs = 356,
	material_count = 372,
	indices_first = true,
	surface_size = 48,
	first_vertex = 4,
	surface_material = 16,
	model_size = 56,
	model_surfaces = 48,
	material_size = 80,
	texture_count = 58,
	techniques = 64,
}

DRAWING_BLACK_OPS := Drawing_Layout {
	size = 1084,
	inline = {504, 516, 532, 596, 632, 924},
	planes = 8,
	index_count = 528,
	surface_count = 16,
	vertex_count = 500,
	layer_bytes = 512,
	model_count = 592,
	mins = 600,
	maxs = 612,
	material_count = 628,
	surface_size = 80,
	first_vertex = 28,
	surface_material = 48,
	model_size = 60,
	model_surfaces = 52,
	model_wide = true,
	material_size = 192,
	texture_count = 170,
	techniques = 176,
}

VERTEX_SIZE :: 44

Drawing :: struct {
	layout:                                 ^Drawing_Layout,
	at:                                     int,
	indices, index_count:                   int,
	vertices, vertex_count:                 int,
	surfaces, surface_count:                int,
	models, model_count:                    int,
	materials:                              []string, // names, as the zone spells them
	material_base:                          int, // place in memory of the first one's slot
	borrowed:                               map[int]int, // place of a material loaded before, to its number
}

Surface :: struct {
	first_vertex, vertices: int,
	triangles, first_index: int,
	material:               int,
}

Vertex :: struct {
	position, normal: geom.Vec3,
	st:               [2]f64,
	color:            [4]u8,
}

drawing_destroy :: proc(g: ^Drawing) {
	delete(g.materials)
	delete(g.borrowed)
}

// find_drawing looks for the drawn world of the level. missing says what it did not find.
//
// Its record is known by its pointers. What hangs from it is not all of a known length, so
// each table is found by what its records look like and checked against the counts.
find_drawing :: proc(w: ^World) -> (g: Drawing, missing: string) {
	d, l := w.data, w.layout.drawing
	missing = "record"
	search: for at := 0; at + l.size <= len(d); at += 1 {
		if d[at + l.inline[0]] != 0xFF || d[at + l.inline[1]] != 0xFF {
			continue
		}
		for o in l.inline {
			if bin.u32_at(d, at + o) != INLINE {
				continue search
			}
		}
		counts := [?]int{l.planes, l.index_count, l.surface_count, l.vertex_count, l.material_count, l.model_count}
		for o in counts {
			if n := bin.i32_at(d, at + o); n <= 0 || n >= 1 << 24 {
				continue search
			}
		}
		drawing_destroy(&g)
		g = Drawing {
			layout        = l,
			at            = at,
			index_count   = bin.int_at(d, at + l.index_count),
			surface_count = bin.int_at(d, at + l.surface_count),
			vertex_count  = bin.int_at(d, at + l.vertex_count),
			model_count   = bin.int_at(d, at + l.model_count),
		}
		if missing = lay_out_drawing(d, &g); missing == "" {
			return
		}
	}
	return
}

@(private = "file")
lay_out_drawing :: proc(d: []u8, g: ^Drawing) -> (missing: string) {
	l := g.layout
	if !find_materials(d, g) {
		return "materials"
	}
	if !find_vertices(d, g) {
		return "vertices"
	}
	behind := g.vertices + g.vertex_count * VERTEX_SIZE + max(0, bin.int_at(d, g.at + l.layer_bytes))
	g.indices = behind
	if l.indices_first {
		g.indices = g.at + l.size
		for name in ([?]int{0, 4}) {
			if bin.u32_at(d, g.at + name) < INLINE_KEPT {
				continue
			}
			for g.indices < len(d) && d[g.indices] != 0 {
				g.indices += 1
			}
			g.indices += 1
		}
	} else {
		behind += 2 * g.index_count
	}
	if g.indices + 2 * g.index_count > len(d) || behind > len(d) {
		return "triangles"
	}
	if !find_surfaces(d, g, behind) {
		return "surfaces"
	}
	return ""
}

// find_materials: the list of the level's materials is a pointer and a size for each, and
// those that are inline follow. The few others were loaded before, and get no name here.
// The models of the drawn world end where the list starts.
@(private = "file")
find_materials :: proc(d: []u8, g: ^Drawing) -> bool {
	l := g.layout
	n := bin.int_at(d, g.at + l.material_count)
	record :: proc(d: []u8, o: int, l: ^Drawing_Layout) -> (name: string, size: int, ok: bool) {
		if o + l.material_size + 5 > len(d) || bin.u32_at(d, o) != INLINE {
			return
		}
		at := o + l.material_size
		if d[at] == ',' {
			// A material of another zone: only its name is here.
			for b in d[o + 4:at] {
				if b != 0 {
					return
				}
			}
			at += 1
		} else if textures := d[o + l.texture_count]; textures == 0 || textures > 31 || bin.u32_at(d, o + l.techniques) == 0 {
			return
		}
		if d[at] != '*' && string(d[at:][:3]) != "wc/" {
			return
		}
		end := at
		for end < len(d) && d[end] > ' ' && d[end] < 127 {
			end += 1
		}
		if end >= len(d) || d[end] != 0 {
			return
		}
		name = string(d[at:end])
		size = end + 1 - o
		return name, size, d[at] != '*' || strings.contains(name, "(wc/") && d[end - 1] == ')'
	}
	is_list :: proc(d: []u8, o, n: int) -> bool {
		inline := 0
		for i in 0 ..< n {
			to, bytes := bin.u32_at(d, o + 8 * i), bin.u32_at(d, o + 8 * i + 4)
			if to < 1 << 28 || bytes == 0 || bytes >= 1 << 28 {
				return false
			}
			inline += to == INLINE ? 1 : 0
		}
		return 2 * inline > n
	}
	start := -1
	for o := g.at + l.size + 8 * n; o + l.material_size < len(d); o += 1 {
		if d[o] != 0xFF {
			continue
		}
		if _, _, ok := record(d, o, l); ok && is_list(d, o - 8 * n, n) {
			start = o
			break
		}
	}
	if start < 0 {
		return false
	}
	g.models = start - 8 * n - g.model_count * l.model_size
	g.materials = make([]string, n)
	o := start
	for &name, i in g.materials {
		if to := bin.u32_at(d, start - 8 * n + 8 * i); to != INLINE {
			g.borrowed[int(to)] = i
			continue
		}
		size: int
		ok := false
		for o + l.material_size < len(d) {
			if name, size, ok = record(d, o, l); ok {
				break
			}
			o += 1
		}
		if !ok {
			return false
		}
		// What the record holds can look like another one.
		o += size
	}
	return g.models > g.at
}

@(private = "file")
find_vertices :: proc(d: []u8, g: ^Drawing) -> bool {
	l := g.layout
	mins, maxs := bin.vec3_at(d, g.at + l.mins), bin.vec3_at(d, g.at + l.maxs)
	is_vertex :: proc(d: []u8, o: int, mins, maxs: [3]f64) -> bool {
		if sign := bin.u32_at(d, o + 12); sign &~ (1 << 31) != 0x3F800000 {
			return false
		}
		p := bin.vec3_at(d, o)
		for axis in 0 ..< 3 {
			// Written so that something that is not a number fails.
			if !(p[axis] >= mins[axis] - 1 && p[axis] <= maxs[axis] + 1) {
				return false
			}
		}
		return true
	}
	seen: [VERTEX_SIZE]int
	for o := g.at + l.size; o + g.vertex_count * VERTEX_SIZE <= len(d); o += 1 {
		if d[o + 14] != 0x80 || o < seen[o % VERTEX_SIZE] || !is_vertex(d, o, mins, maxs) {
			continue
		}
		end := o
		for end + VERTEX_SIZE <= len(d) && is_vertex(d, end, mins, maxs) {
			end += VERTEX_SIZE
		}
		seen[o % VERTEX_SIZE] = end
		if end - o >= g.vertex_count * VERTEX_SIZE {
			g.vertices = o
			return true
		}
	}
	return false
}

// find_surfaces: every surface fits in the vertices and the triangles, and names one of
// the materials by the place in memory of its slot in the list.
@(private = "file")
find_surfaces :: proc(d: []u8, g: ^Drawing, from: int) -> bool {
	l := g.layout
	n := g.surface_count
	fits :: proc(d: []u8, g: ^Drawing, o: int) -> bool {
		at := o + g.layout.first_vertex
		first, vertices := int(bin.u32_at(d, at)), int(bin.u16_at(d, at + 4))
		triangles, index := int(bin.u16_at(d, at + 6)), int(bin.u32_at(d, at + 8))
		return vertices >= 3 && triangles > 0 && first + vertices <= g.vertex_count && index + 3 * triangles <= g.index_count
	}
	search: for o := from; o + n * l.surface_size <= len(d); o += 1 {
		if !fits(d, g, o) || !fits(d, g, o + (n - 1) * l.surface_size) {
			continue
		}
		low, high := max(int), 0
		for i in 0 ..< n {
			at := o + i * l.surface_size
			if !fits(d, g, at) {
				continue search
			}
			if slot := int(bin.u32_at(d, at + l.surface_material)); slot not_in g.borrowed {
				low, high = min(low, slot), max(high, slot)
			}
		}
		// Every material is of some surface, or it would not be in the list. Those of a
		// borrowed one name its first place and not its slot.
		first, last := -1, 0
		for name, i in g.materials {
			if name != "" {
				first, last = first < 0 ? i : first, i
			}
		}
		if high - low != 8 * (last - first) {
			continue
		}
		g.surfaces, g.material_base = o, low - 8 * first
		for i in 0 ..< n {
			s := surface(d, g, i)
			for k in 0 ..< 3 * s.triangles {
				if index(d, g, s.first_index + k) >= s.vertices {
					continue search
				}
			}
		}
		return true
	}
	return false
}

surface :: proc(d: []u8, g: ^Drawing, i: int) -> Surface {
	o := g.surfaces + i * g.layout.surface_size
	at := o + g.layout.first_vertex
	slot := int(bin.u32_at(d, o + g.layout.surface_material))
	material := g.borrowed[slot] or_else (slot - g.material_base) / 8
	return {int(bin.u32_at(d, at)), int(bin.u16_at(d, at + 4)), int(bin.u16_at(d, at + 6)), int(bin.u32_at(d, at + 8)), material}
}

index :: proc(d: []u8, g: ^Drawing, i: int) -> int {
	return int(bin.u16_at(d, g.indices + 2 * i))
}

drawn_vertex :: proc(d: []u8, g: ^Drawing, i: int) -> (v: Vertex) {
	o := g.vertices + i * VERTEX_SIZE
	p := bin.vec3_at(d, o)
	v.position = {p.x, p.y, p.z}
	v.color = {d[o + 18], d[o + 17], d[o + 16], d[o + 19]}
	v.st = {f64(bin.f32_at(d, o + 20)), f64(bin.f32_at(d, o + 24))}
	unpack :: proc(b: u8) -> f64 {
		return (f64(b) - 127) / 127
	}
	v.normal, _ = geom.normalize({unpack(d[o + 36]), unpack(d[o + 37]), unpack(d[o + 38])})
	return
}

// model_surfaces says which surfaces a model of the drawn world has. They are the same
// models, in the same order, as those of the collision world.
model_surfaces :: proc(d: []u8, g: ^Drawing, i: int) -> (first, count: int) {
	if i < 0 || i >= g.model_count {
		return
	}
	o := g.models + i * g.layout.model_size + g.layout.model_surfaces
	if g.layout.model_wide {
		count, first = int(bin.u32_at(d, o)), int(bin.u32_at(d, o + 4))
	} else {
		count, first = int(bin.u16_at(d, o)), int(bin.u16_at(d, o + 2))
	}
	if first + count > g.surface_count {
		return 0, 0
	}
	return
}

// base_material is the name of the lowest layer, as the solids spell it: wc/x is x, and
// *1n_2(wc/x:wc/y) is x with y painted over it.
base_material :: proc(name: string) -> string {
	name := name
	if open := strings.index(name, "("); strings.has_prefix(name, "*") && open >= 0 {
		name = strings.trim_suffix(name[open + 1:], ")")
		if next := strings.index(name, ":"); next >= 0 {
			name = name[:next]
		}
	}
	return strings.trim_prefix(name, "wc/")
}

// solid_material is the name a drawn material has in the list of the solids: that of
// several layers has only their numbers there.
solid_material :: proc(name: string) -> string {
	if open := strings.index(name, "("); strings.has_prefix(name, "*") && open >= 0 {
		return name[:open]
	}
	return strings.trim_prefix(name, "wc/")
}
