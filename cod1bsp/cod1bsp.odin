// Package cod1bsp reads the compiled maps of Call of Duty (IBSP 59): brushes, collision
// curves and meshes, and drawn triangles. docs/formats/cod1-bsp.md is the reference.
package cod1bsp

import "core:fmt"
import "core:strings"
import "../bin"
import "../geom"

VERSION :: 59
LUMPS :: 33
HEADER_BYTES :: 8 + LUMPS * 8

Lump :: enum {
	Materials,
	Lightmaps,
	Planes,
	Brush_Sides,
	Brushes,
	Unused,
	Surfaces,
	Vertices,
	Indices,
	Groups,
	Group_Indices,
	Portal_Vertices,
	Occluders,
	Occluder_Planes,
	Occluder_Edges,
	Occluder_Indices,
	Box_Trees,
	Cells,
	Portals,
	Light_Indices,
	Nodes,
	Leafs,
	Leaf_Brushes,
	Leaf_Collision,
	Collision,
	Collision_Vertices,
	Collision_Indices,
	Models,
	Visibility,
	Entities,
	Lights,
	Paths,
	Light_Grid,
}

STRIDE := [Lump]int {
	.Materials          = 72,
	.Lightmaps          = 512 * 512 * 3,
	.Planes             = 16,
	.Brush_Sides        = 8,
	.Brushes            = 4,
	.Unused             = 1,
	.Surfaces           = 16,
	.Vertices           = 44,
	.Indices            = 2,
	.Groups             = 32,
	.Group_Indices      = 4,
	.Portal_Vertices    = 12,
	.Occluders          = 20,
	.Occluder_Planes    = 4,
	.Occluder_Edges     = 4,
	.Occluder_Indices   = 2,
	.Box_Trees          = 12,
	.Cells              = 52,
	.Portals            = 16,
	.Light_Indices      = 2,
	.Nodes              = 36,
	.Leafs              = 36,
	.Leaf_Brushes       = 4,
	.Leaf_Collision     = 4,
	.Collision          = 16,
	.Collision_Vertices = 12,
	.Collision_Indices  = 2,
	.Models             = 48,
	.Visibility         = 1,
	.Entities           = 1,
	.Lights             = 72,
	.Paths              = 1,
	.Light_Grid         = 12,
}

GRID_SLOTS :: 8192 * 32

SURFACE_SKY :: 0x4
SURFACE_NODRAW :: 0x80
CONTENTS_DETAIL :: 0x8000000

Range :: struct {
	offset, length: int,
}

File :: struct {
	data:        []u8,
	lumps:       [Lump]Range,
	// The first side of each brush is not stored: it is the sum of the counts before it.
	first_sides: []int,
}

detect :: proc(data: []u8) -> bool {
	return len(data) >= 8 && string(data[:4]) == "IBSP" && bin.u32_at(data, 4) == VERSION
}

open :: proc(data: []u8) -> (f: File, reason: string) {
	f.data = data
	if !detect(data) {
		return f, "not a Call of Duty map"
	}
	if len(data) < HEADER_BYTES {
		return f, "the file ends inside its header"
	}
	for lump in Lump {
		o := 8 + int(lump) * 8
		range := Range{bin.int_at(data, o + 4), bin.int_at(data, o)}
		if range.length == 0 {
			continue
		}
		if range.length < 0 || range.offset < 0 || range.offset + range.length > len(data) {
			return f, fmt.aprintf("lump %v lies outside the file", lump)
		}
		if range.length % STRIDE[lump] != 0 {
			return f, fmt.aprintf("lump %v is %d bytes, not a multiple of %d", lump, range.length, STRIDE[lump])
		}
		f.lumps[lump] = range
	}
	f.first_sides = make([]int, count(&f, .Brushes))
	total := 0
	for &first, i in f.first_sides {
		first = total
		total += int(bin.i16_at(data, at(&f, .Brushes, i)))
	}
	return f, ""
}

close :: proc(f: ^File) {
	delete(f.first_sides)
}

count :: proc(f: ^File, lump: Lump) -> int {
	return f.lumps[lump].length / STRIDE[lump]
}

at :: proc(f: ^File, lump: Lump, i: int) -> int {
	return f.lumps[lump].offset + i * STRIDE[lump]
}

vec :: proc(v: [3]f64) -> geom.Vec3 {
	return {v.x, v.y, v.z}
}

Material :: struct {
	name:     string,
	surface:  u32,
	contents: u32,
}

material :: proc(f: ^File, i: int) -> Material {
	o := at(f, .Materials, i)
	return {bin.text_at(f.data[o:][:64]), bin.u32_at(f.data, o + 64), bin.u32_at(f.data, o + 68)}
}

Brush :: struct {
	first_side, sides, material: int,
}

brush :: proc(f: ^File, i: int) -> Brush {
	o := at(f, .Brushes, i)
	return {f.first_sides[i], int(bin.i16_at(f.data, o)), int(bin.i16_at(f.data, o + 2))}
}

// side returns the outward plane of a brush side. The first six are the box: a bare
// coordinate each, low and high of x, y and z.
side :: proc(f: ^File, b: Brush, i: int) -> (p: geom.Plane, material: int) {
	o := at(f, .Brush_Sides, b.first_side + i)
	material = bin.int_at(f.data, o + 4)
	if i < 6 {
		n: [3]f64
		n[i / 2] = i % 2 == 0 ? -1 : 1
		d := f64(bin.f32_at(f.data, o))
		return {vec(n), i % 2 == 0 ? -d : d}, material
	}
	q := at(f, .Planes, bin.int_at(f.data, o))
	return {vec(bin.vec3_at(f.data, q)), f64(bin.f32_at(f.data, q + 12))}, material
}

Surface :: struct {
	material:               int,
	first_vertex, vertices: int,
	first_index, indices:   int,
}

surface :: proc(f: ^File, i: int) -> Surface {
	o := at(f, .Surfaces, i)
	return {int(bin.i16_at(f.data, o)), bin.int_at(f.data, o + 4), int(bin.u16_at(f.data, o + 8)), bin.int_at(f.data, o + 12), int(bin.u16_at(f.data, o + 10))}
}

Vertex :: struct {
	position, normal: geom.Vec3,
	st:               [2]f64,
	color:            [4]u8,
}

vertex :: proc(f: ^File, i: int) -> Vertex {
	o := at(f, .Vertices, i)
	v := Vertex{vec(bin.vec3_at(f.data, o)), vec(bin.vec3_at(f.data, o + 28)), {f64(bin.f32_at(f.data, o + 12)), f64(bin.f32_at(f.data, o + 16))}, {}}
	copy(v.color[:], f.data[o + 40:][:4])
	return v
}

index :: proc(f: ^File, i: int) -> int {
	return int(bin.u16_at(f.data, at(f, .Indices, i)))
}

Collision :: struct {
	material:      int,
	mesh:          bool, // triangles; otherwise a grid of Bezier control points
	width, height: int, // of the grid, or vertices and indices of the mesh
	first_vertex:  int,
	first_index:   int,
}

collision :: proc(f: ^File, i: int) -> Collision {
	o := at(f, .Collision, i)
	c := Collision {
		material = int(bin.i16_at(f.data, o)),
		mesh     = bin.i16_at(f.data, o + 2) == 1,
		width    = int(bin.u16_at(f.data, o + 4)),
		height   = int(bin.u16_at(f.data, o + 6)),
	}
	if c.mesh {
		c.first_vertex, c.first_index = bin.int_at(f.data, o + 8), bin.int_at(f.data, o + 12)
	} else {
		c.first_vertex = bin.int_at(f.data, o + 12)
	}
	return c
}

Model :: struct {
	first_surface, surfaces:     int,
	first_collision, collisions: int, // into Leaf_Collision
	first_brush, brushes:        int,
}

model :: proc(f: ^File, i: int) -> Model {
	o := at(f, .Models, i)
	return {
		bin.int_at(f.data, o + 24), bin.int_at(f.data, o + 28), bin.int_at(f.data, o + 32),
		bin.int_at(f.data, o + 36), bin.int_at(f.data, o + 40), bin.int_at(f.data, o + 44),
	}
}

entity_text :: proc(f: ^File) -> string {
	range := f.lumps[.Entities]
	return bin.text_at(f.data[range.offset:][:range.length])
}

// ---------------------------------------------------------------------------
// Audit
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

audit :: proc(data: []u8) -> (a: Audit) {
	f, reason := open(data)
	defer close(&f)
	if reason != "" {
		append(&a.refused, strings.clone(reason))
		return
	}
	a.interpreted = HEADER_BYTES
	// The lumps follow each other in order, aligned to four bytes with zeros.
	position := HEADER_BYTES
	for lump in Lump {
		range := f.lumps[lump]
		if range.length == 0 {
			continue
		}
		if range.offset != position {
			append(&a.refused, fmt.aprintf("%v starts at %d, not at %d", lump, range.offset, position))
		}
		end := range.offset + range.length
		position = (end + 3) / 4 * 4
		for o in end ..< min(position, len(data)) {
			a.interpreted += data[o] == 0 ? 1 : 0
		}
		a.lumps += 1
		why, explained := check(&f, lump)
		if why != "" {
			append(&a.refused, why)
			continue
		}
		a.interpreted += i64(explained)
	}
	return
}

// check returns why a lump cannot be right, or "" and how many of its bytes are read.
check :: proc(f: ^File, lump: Lump) -> (reason: string, explained: int) {
	n := count(f, lump)
	explained = f.lumps[lump].length
	bad :: proc(lump: Lump, i: int, what: string) -> (string, int) {
		return fmt.aprintf("%v %d: %s", lump, i, what), 0
	}
	i4 :: proc(f: ^File, lump: Lump, i, field: int) -> int {
		return bin.int_at(f.data, at(f, lump, i) + field)
	}
	// pair says whether the "first, amount" at a field fits another lump.
	pair :: proc(f: ^File, lump: Lump, i, field: int, target: Lump) -> bool {
		return bin.span(i4(f, lump, i, field), i4(f, lump, i, field + 4), count(f, target))
	}
	// all checks a lump that is nothing but indices.
	all :: proc(f: ^File, lump, target: Lump) -> int {
		for i in 0 ..< count(f, lump) {
			o := at(f, lump, i)
			v := STRIDE[lump] == 2 ? int(bin.u16_at(f.data, o)) : bin.int_at(f.data, o)
			if (v < 0 || v >= count(f, target)) && !(lump == .Light_Indices && v == 0xffff) {
				return i
			}
		}
		return -1
	}
	switch lump {
	case .Materials:
		for i in 0 ..< n {
			if strings.index_byte(string(f.data[at(f, lump, i):][:64]), 0) < 0 {
				return bad(lump, i, "the name is not terminated")
			}
		}
	case .Lightmaps:
	case .Unused:
		return bad(lump, 0, "nothing is known about its content")
	case .Planes:
		for i in 0 ..< n {
			length := geom.length(vec(bin.vec3_at(f.data, at(f, lump, i))))
			if !(abs(length - 1) < 0.01) || !bin.finite(f64(bin.f32_at(f.data, at(f, lump, i) + 12))) {
				return bad(lump, i, "the normal is not a unit vector")
			}
		}
	case .Brushes:
		total := 0
		for i in 0 ..< n {
			b := brush(f, i)
			total += b.sides
			if b.sides < 6 || b.material < 0 || b.material >= count(f, .Materials) {
				return bad(lump, i, "its sides or material are out of range")
			}
		}
		if total != count(f, .Brush_Sides) {
			return bad(lump, n, "the brushes do not cover every side")
		}
	case .Brush_Sides:
		for i in 0 ..< count(f, .Brushes) {
			b := brush(f, i)
			if !bin.span(b.first_side, b.sides, n) {
				return bad(.Brushes, i, "its sides do not exist")
			}
			for k in 0 ..< b.sides {
				if m := i4(f, lump, b.first_side + k, 4); m < 0 || m >= count(f, .Materials) {
					return bad(lump, b.first_side + k, "its material does not exist")
				}
				if k >= 6 {
					if p := i4(f, lump, b.first_side + k, 0); p < 0 || p >= count(f, .Planes) {
						return bad(lump, b.first_side + k, "its plane does not exist")
					}
				} else if k % 2 == 1 && !(bin.f32_at(f.data, at(f, lump, b.first_side + k)) >= bin.f32_at(f.data, at(f, lump, b.first_side + k - 1))) {
					return bad(.Brushes, i, "its box is inside out")
				}
			}
		}
	case .Surfaces:
		for i in 0 ..< n {
			s := surface(f, i)
			if s.material < 0 || s.material >= count(f, .Materials) || s.indices % 3 != 0 || !bin.span(s.first_vertex, s.vertices, count(f, .Vertices)) || !bin.span(s.first_index, s.indices, count(f, .Indices)) {
				return bad(lump, i, "its material, vertices or indices do not exist")
			}
		}
	case .Vertices:
		for i in 0 ..< n {
			v := vertex(f, i)
			if !bin.finite(v.position.x) || !bin.finite(v.position.y) || !bin.finite(v.position.z) || !bin.finite(v.st.x) || !bin.finite(v.st.y) {
				return bad(lump, i, "a coordinate is not finite")
			}
		}
	case .Indices:
		for i in 0 ..< count(f, .Surfaces) {
			s := surface(f, i)
			if !bin.span(s.first_index, s.indices, n) {
				return bad(.Surfaces, i, "its indices do not exist")
			}
			for k in 0 ..< s.indices {
				if index(f, s.first_index + k) >= s.vertices {
					return bad(.Surfaces, i, "an index points past its vertices")
				}
			}
		}
	case .Groups:
		for i in 0 ..< n {
			if !pair(f, lump, i, 24, .Surfaces) {
				return bad(lump, i, "its surfaces do not exist")
			}
		}
	case .Group_Indices, .Occluder_Planes, .Occluder_Indices, .Leaf_Brushes, .Leaf_Collision, .Light_Indices:
		target := Lump.Groups
		#partial switch lump {
		case .Occluder_Planes:
			target = .Planes
		case .Occluder_Indices:
			target = .Occluders
		case .Leaf_Brushes:
			target = .Brushes
		case .Leaf_Collision:
			target = .Collision
		case .Light_Indices:
			target = .Lights
		}
		if i := all(f, lump, target); i >= 0 {
			return bad(lump, i, "the target does not exist")
		}
	case .Portal_Vertices, .Collision_Vertices:
		for i in 0 ..< n {
			v := bin.vec3_at(f.data, at(f, lump, i))
			if !bin.finite(v.x) || !bin.finite(v.y) || !bin.finite(v.z) {
				return bad(lump, i, "a coordinate is not finite")
			}
		}
	case .Occluders:
		for i in 0 ..< n {
			o := at(f, lump, i)
			if !bin.span(i4(f, lump, i, 0), int(bin.u16_at(f.data, o + 4)), count(f, .Occluder_Planes)) ||
			   !bin.span(i4(f, lump, i, 8), int(bin.u16_at(f.data, o + 6)), count(f, .Occluder_Edges)) ||
			   !bin.span(i4(f, lump, i, 12), int(bin.u16_at(f.data, o + 16)), count(f, .Portal_Vertices)) {
				return bad(lump, i, "its planes, edges or vertices do not exist")
			}
		}
	case .Occluder_Edges:
		for i in 0 ..< n {
			o := at(f, lump, i)
			if f.data[o] > 5 || f.data[o + 1] > 5 {
				return bad(lump, i, "an occluder has six planes")
			}
		}
	case .Box_Trees:
		for i in 0 ..< n {
			if !pair(f, lump, i, 0, .Surfaces) || i4(f, lump, i, 8) < 0 || i4(f, lump, i, 8) >= n {
				return bad(lump, i, "its surfaces or children do not exist")
			}
		}
	case .Cells:
		for i in 0 ..< n {
			root := i4(f, lump, i, 24)
			if root < 0 || root > count(f, .Box_Trees) || !pair(f, lump, i, 28, .Portals) || !pair(f, lump, i, 36, .Group_Indices) || !pair(f, lump, i, 44, .Occluder_Indices) {
				return bad(lump, i, "its tree, portals, groups or occluders do not exist")
			}
		}
	case .Portals:
		for i in 0 ..< n {
			p, c := i4(f, lump, i, 0), i4(f, lump, i, 4)
			if p < 0 || p >= count(f, .Planes) || c < 0 || c >= count(f, .Cells) || !pair(f, lump, i, 8, .Portal_Vertices) {
				return bad(lump, i, "its plane, cell or vertices do not exist")
			}
		}
	case .Nodes:
		for i in 0 ..< n {
			if p := i4(f, lump, i, 0); p < 0 || p >= count(f, .Planes) {
				return bad(lump, i, "the plane does not exist")
			}
			for k in 0 ..< 2 {
				if child := i4(f, lump, i, 4 + k * 4); child >= n || -1 - child >= count(f, .Leafs) {
					return bad(lump, i, "a child does not exist")
				}
			}
		}
	case .Leafs:
		for i in 0 ..< n {
			if !pair(f, lump, i, 8, .Leaf_Collision) || !pair(f, lump, i, 16, .Leaf_Brushes) || !pair(f, lump, i, 28, .Light_Indices) || i4(f, lump, i, 24) >= max(count(f, .Cells), 1) {
				return bad(lump, i, "its collision, brushes, cell or lights do not exist")
			}
		}
	case .Collision, .Collision_Indices:
		vertices, indices := 0, 0
		for i in 0 ..< count(f, .Collision) {
			c := collision(f, i)
			if c.material < 0 || c.material >= count(f, .Materials) || c.first_vertex != vertices {
				return bad(.Collision, i, "its material does not exist or its vertices do not follow the previous ones")
			}
			if !c.mesh {
				if c.width % 2 == 0 || c.height % 2 == 0 || c.width < 3 || c.height < 3 {
					return bad(.Collision, i, "the grid has no whole pieces")
				}
				vertices += c.width * c.height
				continue
			}
			if c.first_index != indices || !bin.span(c.first_index, c.height, count(f, .Collision_Indices)) {
				return bad(.Collision, i, "its indices do not follow the previous ones")
			}
			for k in 0 ..< c.height {
				if int(bin.u16_at(f.data, at(f, .Collision_Indices, c.first_index + k))) >= c.width {
					return bad(.Collision, i, "an index points past its vertices")
				}
			}
			vertices += c.width
			indices += c.height
		}
		if vertices != count(f, .Collision_Vertices) || indices != count(f, .Collision_Indices) {
			return bad(.Collision, n, "the collision surfaces do not cover every vertex and index")
		}
	case .Models:
		for i in 0 ..< n {
			if !pair(f, lump, i, 24, .Surfaces) || !pair(f, lump, i, 32, .Leaf_Collision) || !pair(f, lump, i, 40, .Brushes) {
				return bad(lump, i, "its surfaces, collision or brushes do not exist")
			}
		}
	case .Visibility:
		if n < 8 || 8 + i4(f, lump, 0, 0) * i4(f, lump, 0, 4) != n {
			return bad(lump, 0, "clusters times row size is not the length")
		}
	case .Entities:
		text := strings.trim_space(entity_text(f))
		if !strings.has_prefix(text, "{") || !strings.has_suffix(text, "}") {
			return bad(lump, 0, "the text is not a list of entities")
		}
	case .Lights:
		for i in 0 ..< n {
			if kind := i4(f, lump, i, 0); kind < 1 || kind > 7 {
				return bad(lump, i, "unknown kind")
			}
		}
	case .Paths:
		// The links are read; the packed table after them is not understood.
		start := f.lumps[lump].offset
		if n < 6 || bin.u32_at(f.data, start) != 7 {
			return bad(lump, 0, "unknown version")
		}
		nodes := int(bin.u16_at(f.data, start + 4))
		o := 6
		for i in 0 ..< nodes {
			if o + 2 > n {
				return bad(lump, i, "its links run past the lump")
			}
			links := int(bin.u16_at(f.data, start + o))
			o += 2
			if o + links * 6 > n {
				return bad(lump, i, "its links run past the lump")
			}
			for k in 0 ..< links {
				if int(bin.u16_at(f.data, start + o + k * 6)) >= nodes {
					return bad(lump, i, "a link goes nowhere")
				}
			}
			o += links * 6
		}
		explained = o
	case .Light_Grid:
		if n != GRID_SLOTS {
			return bad(lump, 0, "the table has another size")
		}
		for i in 0 ..< n {
			o := at(f, lump, i)
			if f.data[o + 4] > 2 {
				return bad(lump, i, "unknown kind of point")
			}
		}
	}
	return
}
