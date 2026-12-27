// Package q3bsp reads the compiled maps of id Tech 3 and its closest relatives: IBSP 46
// (Quake 3), IBSP 47 (RTCW, Enemy Territory), RBSP 1 (Jedi Academy, Jedi Outcast) and
// FAKK 12 (F.A.K.K. 2). They hold the same tables under different numbers, and four
// records change size. docs/formats/idtech3-bsp.md is the reference.
package q3bsp

import "core:encoding/endian"
import "core:fmt"
import "core:math"
import "core:strings"

Variant :: enum {
	None,
	IBSP_46,
	IBSP_47,
	RBSP_1,
	FAKK_12,
}

Lump :: enum {
	Entities,
	Shaders,
	Planes,
	Nodes,
	Leafs,
	Leaf_Surfaces,
	Leaf_Brushes,
	Models,
	Brushes,
	Brush_Sides,
	Vertices,
	Indices,
	Fogs,
	Surfaces,
	Lightmaps,
	Light_Grid,
	Visibility,
	Light_Array,
	Entity_Lights,
	Entity_Lights_Vis,
	Light_Defs,
}

IBSP_ORDER := [?]Lump{.Entities, .Shaders, .Planes, .Nodes, .Leafs, .Leaf_Surfaces, .Leaf_Brushes, .Models, .Brushes, .Brush_Sides, .Vertices, .Indices, .Fogs, .Surfaces, .Lightmaps, .Light_Grid, .Visibility, .Light_Array}

FAKK_ORDER := [?]Lump{.Shaders, .Planes, .Lightmaps, .Surfaces, .Vertices, .Indices, .Leaf_Brushes, .Leaf_Surfaces, .Leafs, .Nodes, .Brush_Sides, .Brushes, .Fogs, .Models, .Entities, .Visibility, .Light_Grid, .Entity_Lights, .Entity_Lights_Vis, .Light_Defs}

Range :: struct {
	offset, length: int,
}

File :: struct {
	data:         []u8,
	variant:      Variant,
	version:      int,
	header_bytes: int,
	order:        []Lump,
	lumps:        [Lump]Range,
	stride:       [Lump]int,
}

detect :: proc(data: []u8) -> Variant {
	if len(data) < 8 {
		return .None
	}
	version := u32_at(data, 4)
	switch string(data[:4]) {
	case "IBSP":
		switch version {
		case 46:
			return .IBSP_46
		case 47:
			return .IBSP_47
		}
	case "RBSP":
		return version == 1 ? .RBSP_1 : .None
	case "FAKK":
		return version == 12 ? .FAKK_12 : .None
	}
	return .None
}

variant_name :: proc(v: Variant) -> string {
	switch v {
	case .IBSP_46:
		return "ibsp/46"
	case .IBSP_47:
		return "ibsp/47"
	case .RBSP_1:
		return "rbsp/1"
	case .FAKK_12:
		return "fakk/12"
	case .None:
	}
	return "unknown"
}

// open reads the header and checks that every lump lies in the file. Records are read
// from the data on demand through the accessors below.
open :: proc(data: []u8) -> (f: File, reason: string) {
	f.data = data
	f.variant = detect(data)
	directory := 8
	f.order = IBSP_ORDER[:17]
	switch f.variant {
	case .None:
		return f, "not an id Tech 3 map"
	case .RBSP_1:
		f.order = IBSP_ORDER[:18]
	case .FAKK_12:
		f.order = FAKK_ORDER[:]
		directory = 12
	case .IBSP_46, .IBSP_47:
	}
	f.version = int(u32_at(data, 4))
	f.header_bytes = directory + len(f.order) * 8
	if len(data) < f.header_bytes {
		return f, "the file ends inside its header"
	}
	f.stride = {
		.Entities          = 1,
		.Shaders           = 72,
		.Planes            = 16,
		.Nodes             = 36,
		.Leafs             = 48,
		.Leaf_Surfaces     = 4,
		.Leaf_Brushes      = 4,
		.Models            = 40,
		.Brushes           = 12,
		.Brush_Sides       = 8,
		.Vertices          = 44,
		.Indices           = 4,
		.Fogs              = 72,
		.Surfaces          = 104,
		.Lightmaps         = 128 * 128 * 3,
		.Light_Grid        = 8,
		.Visibility        = 1,
		.Light_Array       = 2,
		.Entity_Lights     = 56,
		.Entity_Lights_Vis = 4,
		.Light_Defs        = 52,
	}
	#partial switch f.variant {
	case .RBSP_1:
		f.stride[.Brush_Sides] = 12
		f.stride[.Vertices] = 80
		f.stride[.Surfaces] = 148
		f.stride[.Light_Grid] = 30
	case .FAKK_12:
		f.stride[.Shaders] = 76
		f.stride[.Surfaces] = 108
	}
	for lump, i in f.order {
		range := Range{int(i32_at(data, directory + i * 8)), int(i32_at(data, directory + i * 8 + 4))}
		if range.length < 0 || range.offset < 0 || range.offset + range.length > len(data) {
			return f, fmt.aprintf("lump %v lies outside the file", lump)
		}
		if range.length % f.stride[lump] != 0 {
			return f, fmt.aprintf("lump %v is %d bytes, not a multiple of %d", lump, range.length, f.stride[lump])
		}
		f.lumps[lump] = range
	}
	return f, ""
}

count :: proc(f: ^File, lump: Lump) -> int {
	return f.lumps[lump].length / f.stride[lump]
}

// at is the file position of record `i`.
at :: proc(f: ^File, lump: Lump, i: int) -> int {
	return f.lumps[lump].offset + i * f.stride[lump]
}

Plane :: struct {
	normal: [3]f64,
	dist:   f64,
}

Shader :: struct {
	name:     string,
	surface:  u32,
	contents: u32,
}

Model :: struct {
	mins, maxs:    [3]f64,
	first_surface: int,
	surfaces:      int,
	first_brush:   int,
	brushes:       int,
}

Brush :: struct {
	first_side, sides, shader: int,
}

Surface_Kind :: enum {
	Bad     = 0,
	Planar  = 1,
	Patch   = 2,
	Mesh    = 3,
	Flare   = 4,
	Foliage = 5,
}

Surface :: struct {
	shader, fog:            int,
	kind:                   Surface_Kind,
	first_vertex, vertices: int,
	first_index, indices:   int,
	patch_width:            int,
	patch_height:           int,
	subdivisions:           f64, // FAKK only
}

Vertex :: struct {
	position: [3]f64,
	st:       [2]f64,
	normal:   [3]f64,
	color:    [4]u8,
}

plane :: proc(f: ^File, i: int) -> Plane {
	o := at(f, .Planes, i)
	return {vec3_at(f.data, o), f64(f32_at(f.data, o + 12))}
}

shader :: proc(f: ^File, i: int) -> Shader {
	o := at(f, .Shaders, i)
	return {text_at(f.data[o:][:64]), u32_at(f.data, o + 64), u32_at(f.data, o + 68)}
}

model :: proc(f: ^File, i: int) -> Model {
	o := at(f, .Models, i)
	return {vec3_at(f.data, o), vec3_at(f.data, o + 12), int_at(f.data, o + 24), int_at(f.data, o + 28), int_at(f.data, o + 32), int_at(f.data, o + 36)}
}

brush :: proc(f: ^File, i: int) -> Brush {
	o := at(f, .Brushes, i)
	return {int_at(f.data, o), int_at(f.data, o + 4), int_at(f.data, o + 8)}
}

brush_side :: proc(f: ^File, i: int) -> (plane, shader: int) {
	o := at(f, .Brush_Sides, i)
	return int_at(f.data, o), int_at(f.data, o + 4)
}

surface :: proc(f: ^File, i: int) -> Surface {
	o := at(f, .Surfaces, i)
	s := Surface {
		shader       = int_at(f.data, o),
		fog          = int_at(f.data, o + 4),
		first_vertex = int_at(f.data, o + 12),
		vertices     = int_at(f.data, o + 16),
		first_index  = int_at(f.data, o + 20),
		indices      = int_at(f.data, o + 24),
	}
	if kind := int_at(f.data, o + 8); kind >= 1 && kind <= 5 {
		s.kind = Surface_Kind(kind)
	}
	patch := f.variant == .RBSP_1 ? 140 : 96
	s.patch_width = int_at(f.data, o + patch)
	s.patch_height = int_at(f.data, o + patch + 4)
	if f.variant == .FAKK_12 {
		s.subdivisions = f64(f32_at(f.data, o + 104))
	}
	return s
}

vertex :: proc(f: ^File, i: int) -> Vertex {
	o := at(f, .Vertices, i)
	normal, color := 28, 40
	if f.variant == .RBSP_1 {
		normal, color = 52, 64
	}
	v := Vertex {
		position = vec3_at(f.data, o),
		st       = {f64(f32_at(f.data, o + 12)), f64(f32_at(f.data, o + 16))},
		normal   = vec3_at(f.data, o + normal),
	}
	copy(v.color[:], f.data[o + color:][:4])
	return v
}

index :: proc(f: ^File, i: int) -> int {
	return int_at(f.data, at(f, .Indices, i))
}

entity_text :: proc(f: ^File) -> string {
	range := f.lumps[.Entities]
	return text_at(f.data[range.offset:][:range.length])
}

// ---------------------------------------------------------------------------
// Audit: every lump against the others
// ---------------------------------------------------------------------------

Audit :: struct {
	lumps:       int,
	interpreted: i64,
	refused:     [dynamic]string,
}

audit_destroy :: proc(a: ^Audit) {
	for r in a.refused {
		delete(r)
	}
	delete(a.refused)
}

// audit credits the header, the lumps whose content agrees with the rest of the file,
// zero alignment, and the compiler's banner after the header.
audit :: proc(data: []u8) -> (a: Audit) {
	f, reason := open(data)
	if reason != "" {
		append(&a.refused, strings.clone(reason))
		return
	}
	a.interpreted = i64(f.header_bytes)
	first := len(data)
	for lump in f.order {
		range := f.lumps[lump]
		if range.length == 0 {
			continue
		}
		first = min(first, range.offset)
		a.lumps += 1
		if why := check(&f, lump); why != "" {
			append(&a.refused, why)
			continue
		}
		a.interpreted += i64(range.length)
	}
	// Between lumps: up to three bytes of alignment, all zero.
	for start := first; start < len(data); {
		end := 0
		next_start := len(data)
		for lump in f.order {
			range := f.lumps[lump]
			if range.length == 0 {
				continue
			}
			if range.offset <= start && range.offset + range.length > start {
				end = max(end, range.offset + range.length)
			}
			if range.offset > start {
				next_start = min(next_start, range.offset)
			}
		}
		if end > 0 {
			start = end
			continue
		}
		gap := data[start:next_start]
		zero := len(gap) <= 3
		for b in gap {
			zero &&= b == 0
		}
		if zero {
			a.interpreted += i64(len(gap))
		} else {
			append(&a.refused, fmt.aprintf("%d bytes at %d belong to no lump", len(gap), start))
		}
		start = next_start
	}
	// q3map2 signs its maps between the header and the first lump.
	if banner := data[f.header_bytes:first]; len(banner) > 0 {
		if strings.has_prefix(string(banner), "I LOVE MY Q3MAP2") {
			a.interpreted += i64(len(banner))
		} else {
			append(&a.refused, fmt.aprintf("%d unknown bytes after the header", len(banner)))
		}
	}
	return
}

// check returns why a lump cannot be right, or "".
check :: proc(f: ^File, lump: Lump) -> string {
	n := count(f, lump)
	bad :: proc(lump: Lump, i: int, what: string) -> string {
		return fmt.aprintf("%v %d: %s", lump, i, what)
	}
	span :: proc(first, amount, total: int) -> bool {
		return first >= 0 && amount >= 0 && first + amount <= total
	}
	switch lump {
	case .Entities:
		text := strings.trim_space(entity_text(f))
		if !strings.has_prefix(text, "{") || !strings.has_suffix(text, "}") {
			return bad(lump, 0, "the text is not a list of entities")
		}
	case .Shaders:
		for i in 0 ..< n {
			o := at(f, lump, i)
			if strings.index_byte(string(f.data[o:][:64]), 0) < 0 {
				return bad(lump, i, "the name is not terminated")
			}
		}
	case .Planes:
		for i in 0 ..< n {
			p := plane(f, i)
			length := math.sqrt(p.normal.x * p.normal.x + p.normal.y * p.normal.y + p.normal.z * p.normal.z)
			if !(abs(length - 1) < 0.02) || !finite(p.dist) {
				return bad(lump, i, "the normal is not a unit vector")
			}
		}
	case .Nodes:
		for i in 0 ..< n {
			o := at(f, lump, i)
			if p := int_at(f.data, o); p < 0 || p >= count(f, .Planes) {
				return bad(lump, i, "the plane does not exist")
			}
			for k in 0 ..< 2 {
				child := int_at(f.data, o + 4 + k * 4)
				if child >= n || -child - 1 >= count(f, .Leafs) {
					return bad(lump, i, "a child does not exist")
				}
			}
		}
	case .Leafs:
		for i in 0 ..< n {
			o := at(f, lump, i)
			if !span(int_at(f.data, o + 32), int_at(f.data, o + 36), count(f, .Leaf_Surfaces)) ||
			   !span(int_at(f.data, o + 40), int_at(f.data, o + 44), count(f, .Leaf_Brushes)) {
				return bad(lump, i, "its surfaces or brushes are out of range")
			}
		}
	case .Leaf_Surfaces, .Leaf_Brushes:
		limit := count(f, lump == .Leaf_Surfaces ? .Surfaces : .Brushes)
		for i in 0 ..< n {
			if v := int_at(f.data, at(f, lump, i)); v < 0 || v >= limit {
				return bad(lump, i, "the target does not exist")
			}
		}
	case .Models:
		surfaces, brushes := 0, 0
		for i in 0 ..< n {
			m := model(f, i)
			if m.first_surface != surfaces || m.first_brush != brushes {
				return bad(lump, i, "its range does not follow the previous model")
			}
			surfaces += m.surfaces
			brushes += m.brushes
		}
		if surfaces != count(f, .Surfaces) || brushes != count(f, .Brushes) {
			return bad(lump, n, "the models do not cover every surface and brush")
		}
	case .Brushes:
		for i in 0 ..< n {
			b := brush(f, i)
			if !span(b.first_side, b.sides, count(f, .Brush_Sides)) || b.shader < 0 || b.shader >= count(f, .Shaders) {
				return bad(lump, i, "its sides or shader are out of range")
			}
		}
	case .Brush_Sides:
		for i in 0 ..< n {
			p, s := brush_side(f, i)
			if p < 0 || p >= count(f, .Planes) || s < 0 || s >= count(f, .Shaders) {
				return bad(lump, i, "its plane or shader does not exist")
			}
		}
	case .Vertices:
		for i in 0 ..< n {
			v := vertex(f, i)
			if !finite(v.position.x) || !finite(v.position.y) || !finite(v.position.z) || !finite(v.st.x) || !finite(v.st.y) {
				return bad(lump, i, "a coordinate is not finite")
			}
		}
	case .Indices:
		for i in 0 ..< count(f, .Surfaces) {
			s := surface(f, i)
			if s.kind == .Patch || s.kind == .Flare || !span(s.first_index, s.indices, n) {
				continue
			}
			for k in 0 ..< s.indices {
				if v := index(f, s.first_index + k); v < 0 || v >= s.vertices {
					return bad(.Surfaces, i, "an index points past its vertices")
				}
			}
		}
	case .Fogs:
		for i in 0 ..< n {
			if b := int_at(f.data, at(f, lump, i) + 64); b < -1 || b >= count(f, .Brushes) {
				return bad(lump, i, "its brush does not exist")
			}
		}
	case .Surfaces:
		for i in 0 ..< n {
			s := surface(f, i)
			if s.kind == .Bad {
				return bad(lump, i, "unknown kind")
			}
			if s.shader < 0 || s.shader >= count(f, .Shaders) || !span(s.first_vertex, s.vertices, count(f, .Vertices)) {
				return bad(lump, i, "its shader or vertices do not exist")
			}
			if s.kind == .Patch && s.patch_width * s.patch_height != s.vertices {
				return bad(lump, i, "the patch size does not match its vertices")
			}
			if s.kind != .Patch && !span(s.first_index, s.indices, count(f, .Indices)) {
				return bad(lump, i, "its indices do not exist")
			}
		}
	case .Lightmaps, .Entity_Lights:
	case .Light_Grid, .Light_Array:
		cells := grid_cells(f)
		// RBSP keeps a list of distinct points and an index per cell.
		if f.variant == .RBSP_1 {
			if lump == .Light_Array && n != cells {
				return bad(lump, 0, fmt.tprintf("%d cells, the grid has %d", n, cells))
			}
			if lump == .Light_Array {
				for i in 0 ..< n {
					if v := int(u16_at(f.data, at(f, lump, i))); v >= count(f, .Light_Grid) {
						return bad(lump, i, "the point does not exist")
					}
				}
			}
		} else if n != cells {
			return bad(lump, 0, fmt.tprintf("%d cells, the grid has %d", n, cells))
		}
	case .Visibility:
		o := f.lumps[lump].offset
		if n < 8 || 8 + int_at(f.data, o) * int_at(f.data, o + 4) != n {
			return bad(lump, 0, "clusters times row size is not the length")
		}
	case .Entity_Lights_Vis:
		ends := 0
		for i in 0 ..< n {
			v := int_at(f.data, at(f, lump, i))
			if v < -1 || v >= count(f, .Entity_Lights) {
				return bad(lump, i, "the light does not exist")
			}
			ends += v == -1 ? 1 : 0
		}
		if ends != count(f, .Leafs) {
			return bad(lump, n, "there is not one list per leaf")
		}
	case .Light_Defs:
		if n != count(f, .Surfaces) {
			return bad(lump, n, "there is not one record per surface")
		}
	}
	return ""
}

// grid_cells is how many light grid points the box of the world holds.
grid_cells :: proc(f: ^File) -> int {
	cell := [3]f64{64, 64, 128}
	if f.variant == .FAKK_12 {
		cell = {192, 192, 320}
	}
	text := entity_text(f)
	if end := strings.index_byte(text, '}'); end > 0 {
		if value, ok := key_in(text[:end], "gridsize"); ok {
			fields := strings.fields(value, context.temp_allocator)
			if len(fields) == 3 {
				for field, k in fields {
					if v, parsed := parse_f64(field); parsed && v > 0 {
						cell[k] = v
					}
				}
			}
		}
	}
	if count(f, .Models) == 0 {
		return 0
	}
	m := model(f, 0)
	total := 1
	for k in 0 ..< 3 {
		total *= max(int(math.floor(m.maxs[k] / cell[k]) - math.ceil(m.mins[k] / cell[k])) + 1, 0)
	}
	return total
}

key_in :: proc(entity, key: string) -> (string, bool) {
	needle := strings.concatenate({"\"", key, "\""}, context.temp_allocator)
	start := strings.index(entity, needle)
	if start < 0 {
		return "", false
	}
	rest := entity[start + len(needle):]
	open := strings.index_byte(rest, '"')
	if open < 0 {
		return "", false
	}
	rest = rest[open + 1:]
	close := strings.index_byte(rest, '"')
	return close < 0 ? "" : rest[:close], close >= 0
}

finite :: proc(v: f64) -> bool {
	return !math.is_nan(v) && !math.is_inf(v)
}

text_at :: proc(bytes: []u8) -> string {
	end := strings.index_byte(string(bytes), 0)
	return string(end < 0 ? bytes : bytes[:end])
}

u16_at :: proc(data: []u8, o: int) -> u16 {
	v, _ := endian.get_u16(data[o:], .Little)
	return v
}

u32_at :: proc(data: []u8, o: int) -> u32 {
	v, _ := endian.get_u32(data[o:], .Little)
	return v
}

i32_at :: proc(data: []u8, o: int) -> i32 {
	return i32(u32_at(data, o))
}

int_at :: proc(data: []u8, o: int) -> int {
	return int(i32_at(data, o))
}

f32_at :: proc(data: []u8, o: int) -> f32 {
	return transmute(f32)u32_at(data, o)
}

vec3_at :: proc(data: []u8, o: int) -> [3]f64 {
	return {f64(f32_at(data, o)), f64(f32_at(data, o + 4)), f64(f32_at(data, o + 8))}
}
