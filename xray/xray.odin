// Package xray reads the compiled levels of S.T.A.L.K.E.R.: Shadow of Chernobyl. A level is
// a directory: `level` (materials, visuals, lights), `level.geom` (vertices and indices),
// `level.cform` (collision triangles) and `level.spawn` (placed objects). There are no
// solids anywhere. docs/formats/xray-level.md is the reference.
package xray

import "core:fmt"
import "core:strings"
import "../bin"

LEVEL_VERSION :: 14
CFORM_VERSION :: 4
COMPRESSED :: 0x8000_0000

Chunk :: struct {
	id:   u32,
	data: []u8,
}

// next_chunk takes the first chunk of a stream: number, size and content.
next_chunk :: proc(rest: ^[]u8) -> (c: Chunk, ok: bool) {
	if len(rest) < 8 {
		return
	}
	size := int(bin.u32_at(rest^, 4))
	if size > len(rest) - 8 {
		return
	}
	c = {bin.u32_at(rest^, 0), rest[8:][:size]}
	rest^ = rest[8 + size:]
	return c, true
}

find :: proc(data: []u8, id: u32) -> (content: []u8, ok: bool) {
	rest := data
	for c in next_chunk(&rest) {
		if c.id == id {
			return c.data, true
		}
	}
	return
}

// whole says whether a stream is nothing but chunks.
whole :: proc(data: []u8) -> bool {
	rest := data
	for _ in next_chunk(&rest) {
	}
	return len(rest) == 0
}

// ---------------------------------------------------------------------------
// level
// ---------------------------------------------------------------------------

LEVEL_HEADER :: 1
LEVEL_SHADERS :: 2
LEVEL_VISUALS :: 3
LEVEL_PORTALS :: 4
LEVEL_LIGHTS :: 6
LEVEL_GLOWS :: 7
LEVEL_SECTORS :: 8

VISUAL_HEADER :: 1
VISUAL_WINDOWS :: 6
VISUAL_CHILDREN :: 10
VISUAL_LOD :: 11
VISUAL_TREE :: 12
VISUAL_WINDOWS_SHARED :: 20
VISUAL_GEOMETRY :: 21
VISUAL_FAST :: 22

Visual_Kind :: enum u8 {
	Normal           = 0,
	Hierarchy        = 1,
	Progressive      = 2,
	Lod              = 6,
	Tree             = 7,
	Tree_Progressive = 11,
}

detect :: proc(data: []u8) -> bool {
	return len(data) >= 20 && bin.u32_at(data, 0) == LEVEL_HEADER && bin.u32_at(data, 4) == 4 && bin.u16_at(data, 8) == LEVEL_VERSION
}

Material :: struct {
	shader, texture: string,
}

// materials reads "shader/texture,lightmap,..." entries. Number 0 is empty.
materials :: proc(data: []u8) -> (list: [dynamic]Material, ok: bool) {
	if len(data) < 4 {
		return
	}
	n := int(bin.u32_at(data, 0))
	rest := data[4:]
	for _ in 0 ..< n {
		end := strings.index_byte(string(rest), 0)
		if end < 0 {
			return
		}
		entry := string(rest[:end])
		rest = rest[end + 1:]
		m: Material
		if slash := strings.index_byte(entry, '/'); slash >= 0 {
			m.shader = entry[:slash]
			m.texture = entry[slash + 1:]
			if comma := strings.index_byte(m.texture, ','); comma >= 0 {
				m.texture = m.texture[:comma]
			}
		}
		append(&list, m)
	}
	return list, len(rest) == 0
}

Visual :: struct {
	kind:                  Visual_Kind,
	material:              int,
	drawn:                 bool, // it names geometry of its own
	vb, first_vertex:      int,
	vertices:              int,
	ib, first_index:       int,
	indices:               int,
	windows:               []u8, // detail levels of its own
	shared_windows:        int, // or their number in level.geom; -1 without
	placed:                bool,
	rows:                  [4][3]f64, // where x, y, z and the origin go
	children:              []u8,
}

read_visual :: proc(data: []u8) -> (v: Visual, reason: string) {
	v.shared_windows = -1
	header, has_header := find(data, VISUAL_HEADER)
	if !has_header || len(header) != 44 || header[0] != 4 {
		return v, "no version 4 header"
	}
	switch header[1] {
	case 0, 1, 2, 6, 7, 11:
		v.kind = Visual_Kind(header[1])
	case:
		return v, "unknown kind"
	}
	v.material = int(bin.u16_at(header, 2))
	rest := data
	for c in next_chunk(&rest) {
		switch c.id {
		case VISUAL_HEADER, VISUAL_FAST:
		case VISUAL_GEOMETRY:
			if len(c.data) != 24 {
				return v, "its geometry record has another size"
			}
			v.drawn = true
			v.vb, v.first_vertex, v.vertices = bin.int_at(c.data, 0), bin.int_at(c.data, 4), bin.int_at(c.data, 8)
			v.ib, v.first_index, v.indices = bin.int_at(c.data, 12), bin.int_at(c.data, 16), bin.int_at(c.data, 20)
		case VISUAL_WINDOWS:
			if len(c.data) < 20 || 20 + int(bin.u32_at(c.data, 16)) * 8 != len(c.data) {
				return v, "its detail levels do not fill their record"
			}
			v.windows = c.data[20:]
		case VISUAL_WINDOWS_SHARED:
			if len(c.data) != 4 {
				return v, "its detail record has another size"
			}
			v.shared_windows = bin.int_at(c.data, 0)
		case VISUAL_CHILDREN:
			if len(c.data) < 4 || 4 + int(bin.u32_at(c.data, 0)) * 4 != len(c.data) {
				return v, "its children do not fill their record"
			}
			v.children = c.data[4:]
		case VISUAL_LOD:
			if len(c.data) != 896 {
				return v, "its far picture has another size"
			}
		case VISUAL_TREE:
			if len(c.data) != 104 {
				return v, "its placement has another size"
			}
			v.placed = true
			for &row, i in v.rows {
				row = bin.vec3_at(c.data, i * 16)
			}
		case:
			return v, fmt.tprintf("unknown record %d", c.id)
		}
	}
	if len(rest) != 0 {
		return v, "its records do not end where it does"
	}
	return v, ""
}

Light :: struct {
	kind:      int, // 1 point, 2 spot, 3 sun
	color:     [3]f64,
	position:  [3]f64,
	direction: [3]f64,
	range:     f64,
}

LIGHT_BYTES :: 108

light :: proc(data: []u8, i: int) -> Light {
	b := data[i * LIGHT_BYTES:][:LIGHT_BYTES]
	return {bin.int_at(b, 4), bin.vec3_at(b, 8), bin.vec3_at(b, 56), bin.vec3_at(b, 68), f64(bin.f32_at(b, 80))}
}

// ---------------------------------------------------------------------------
// level.geom
// ---------------------------------------------------------------------------

GEOM_VERTICES :: 9
GEOM_INDICES :: 10
GEOM_WINDOWS :: 11

Buffer :: struct {
	data:                      []u8,
	count, stride:             int,
	normal, texture:           int, // where they are in a vertex; -1 without
	wide_texture:              bool, // four shorts instead of two
}

Geometry :: struct {
	vertices: [dynamic]Buffer,
	indices:  [dynamic][]u8,
	windows:  [dynamic][]u8,
}

read_geometry :: proc(data: []u8) -> (g: Geometry, reason: string) {
	version, _ := find(data, 1)
	if len(version) != 4 || bin.u16_at(version, 0) != LEVEL_VERSION || !whole(data) {
		return g, "not the geometry of a level"
	}
	if c, ok := find(data, GEOM_VERTICES); ok && len(c) >= 4 {
		n, o := int(bin.u32_at(c, 0)), 4
		for i in 0 ..< n {
			b := Buffer{normal = -1, texture = -1}
			for {
				if o + 8 > len(c) {
					return g, "the vertex buffers run past their record"
				}
				offset, type, usage, index := int(bin.u16_at(c, o + 2)), c[o + 4], c[o + 6], c[o + 7]
				o += 8
				if type == 17 {
					break
				}
				SIZES := [?]int{4, 8, 12, 16, 4, 4, 4, 8}
				if int(type) >= len(SIZES) {
					return g, fmt.aprintf("vertex buffer %d has an unknown type", i)
				}
				b.stride = max(b.stride, offset + SIZES[type])
				switch usage {
				case 3:
					b.normal = offset
				case 5:
					if index == 0 {
						b.texture = offset
						b.wide_texture = type == 7
					}
				}
			}
			if o + 4 > len(c) {
				return g, "the vertex buffers run past their record"
			}
			b.count = int(bin.u32_at(c, o))
			o += 4
			if b.count < 0 || b.stride < 12 || b.count * b.stride > len(c) - o {
				return g, "the vertex buffers run past their record"
			}
			b.data = c[o:][:b.count * b.stride]
			o += len(b.data)
			append(&g.vertices, b)
		}
		if o != len(c) {
			return g, "bytes after the last vertex buffer"
		}
	}
	if c, ok := find(data, GEOM_INDICES); ok && len(c) >= 4 {
		n, o := int(bin.u32_at(c, 0)), 4
		for _ in 0 ..< n {
			if o + 4 > len(c) || int(bin.u32_at(c, o)) * 2 > len(c) - o - 4 {
				return g, "the index buffers run past their record"
			}
			size := int(bin.u32_at(c, o)) * 2
			append(&g.indices, c[o + 4:][:size])
			o += 4 + size
		}
		if o != len(c) {
			return g, "bytes after the last index buffer"
		}
	}
	if c, ok := find(data, GEOM_WINDOWS); ok && len(c) >= 4 {
		n, o := int(bin.u32_at(c, 0)), 4
		for _ in 0 ..< n {
			if o + 20 > len(c) || int(bin.u32_at(c, o + 16)) * 8 > len(c) - o - 20 {
				return g, "the detail levels run past their record"
			}
			size := int(bin.u32_at(c, o + 16)) * 8
			append(&g.windows, c[o + 20:][:size])
			o += 20 + size
		}
		if o != len(c) {
			return g, "bytes after the last detail level"
		}
	}
	return
}

// span_of returns which indices of a visual draw it whole: the first detail level.
span_of :: proc(g: ^Geometry, v: ^Visual) -> (first, count: int, ok: bool) {
	if v.vb < 0 || v.vb >= len(g.vertices) || v.ib < 0 || v.ib >= len(g.indices) {
		return
	}
	if !bin.span(v.first_vertex, v.vertices, g.vertices[v.vb].count) || !bin.span(v.first_index, v.indices, len(g.indices[v.ib]) / 2) {
		return
	}
	windows := v.windows
	if v.shared_windows >= 0 {
		if v.shared_windows >= len(g.windows) {
			return
		}
		windows = g.windows[v.shared_windows]
	}
	first, count = 0, v.indices
	if len(windows) >= 8 {
		first, count = bin.int_at(windows, 0), int(bin.u16_at(windows, 4)) * 3
	}
	if !bin.span(first, count, v.indices) || count % 3 != 0 {
		return
	}
	return v.first_index + first, count, true
}

// ---------------------------------------------------------------------------
// level.cform and level.spawn
// ---------------------------------------------------------------------------

CFORM_HEADER :: 36

cform :: proc(data: []u8) -> (vertices, faces: int, reason: string) {
	if len(data) < CFORM_HEADER || bin.u32_at(data, 0) != CFORM_VERSION {
		return 0, 0, "not the collision of a level"
	}
	vertices, faces = bin.int_at(data, 4), bin.int_at(data, 8)
	if vertices < 0 || faces < 0 || CFORM_HEADER + vertices * 12 + faces * 16 != len(data) {
		return 0, 0, "its vertices and triangles do not fill the file"
	}
	for i in 0 ..< faces {
		o := CFORM_HEADER + vertices * 12 + i * 16
		for k in 0 ..< 3 {
			if int(bin.u32_at(data, o + k * 4)) >= vertices {
				return 0, 0, fmt.aprintf("triangle %d names a vertex that does not exist", i)
			}
		}
	}
	return
}

Spawn :: struct {
	class, name:       string,
	position, angles:  [3]f64,
	// used is how much of the packet is common to every class; the rest is its state.
	used:              int,
}

spawn :: proc(data: []u8) -> (s: Spawn, ok: bool) {
	if len(data) < 2 || bin.u16_at(data, 0) != 1 {
		return
	}
	rest := data[2:]
	for text in ([]^string{&s.class, &s.name}) {
		end := strings.index_byte(string(rest), 0)
		if end < 0 {
			return
		}
		text^ = string(rest[:end])
		rest = rest[end + 1:]
	}
	if len(rest) < 2 + 24 + 10 {
		return
	}
	s.position, s.angles = bin.vec3_at(rest, 2), bin.vec3_at(rest, 14)
	s.used = len(data) - len(rest) + 36
	return s, true
}

// ---------------------------------------------------------------------------
// Audit: one file at a time, by its name
// ---------------------------------------------------------------------------

FILES := []string{"level", "level.geom", "level.cform", "level.spawn"}

is_level_file :: proc(name: string) -> bool {
	for f in FILES {
		if f == name {
			return true
		}
	}
	return false
}

audit :: proc(name: string, data: []u8) -> (read: int, records: int, reason: string) {
	switch name {
	case "level.geom":
		g: Geometry
		g, reason = read_geometry(data)
		return reason == "" ? len(data) : 0, len(g.vertices) + len(g.indices) + len(g.windows), reason
	case "level.cform":
		_, faces, why := cform(data)
		return why == "" ? len(data) : 0, faces, why
	case "level.spawn":
		rest := data
		for c in next_chunk(&rest) {
			s, ok := spawn(c.data)
			if !ok {
				return read, records, fmt.aprintf("object %d is not a spawn packet", c.id)
			}
			read += 8 + s.used
			records += 1
		}
		return read, records, len(rest) == 0 ? "" : "the objects do not end where the file does"
	case "level":
		return audit_level(data)
	}
	return 0, 0, "not a level file"
}

audit_level :: proc(data: []u8) -> (read: int, records: int, reason: string) {
	if !detect(data) || !whole(data) {
		return 0, 0, "not a level"
	}
	shaders, _ := find(data, LEVEL_SHADERS)
	list, list_ok := materials(shaders)
	if !list_ok {
		return 0, 0, "the material list does not fill its record"
	}
	visuals := 0
	if c, ok := find(data, LEVEL_VISUALS); ok {
		rest := c
		for _ in next_chunk(&rest) {
			visuals += 1
		}
	}
	rest := data
	for c in next_chunk(&rest) {
		why := ""
		switch c.id {
		case LEVEL_HEADER, LEVEL_SHADERS:
		case LEVEL_VISUALS:
			inner := c.data
			for v in next_chunk(&inner) {
				visual, bad := read_visual(v.data)
				if bad == "" && visual.material >= len(list) {
					bad = "its material does not exist"
				}
				for k := 0; k + 4 <= len(visual.children) && bad == ""; k += 4 {
					if int(bin.u32_at(visual.children, k)) >= visuals {
						bad = "a child does not exist"
					}
				}
				if bad != "" {
					why = fmt.aprintf("visual %d: %s", v.id, bad)
					break
				}
				records += 1
			}
			if why == "" && len(inner) != 0 {
				why = "the visuals do not fill their record"
			}
		case LEVEL_PORTALS:
			why = len(c.data) % 80 == 0 ? "" : "portals of another size"
		case LEVEL_LIGHTS:
			why = len(c.data) % LIGHT_BYTES == 0 ? "" : "lights of another size"
		case LEVEL_GLOWS:
			why = len(c.data) % 18 == 0 ? "" : "glows of another size"
		case LEVEL_SECTORS:
			why = whole(c.data) ? "" : "the sectors do not fill their record"
		case:
			why = fmt.aprintf("unknown record %d", c.id)
		}
		if why != "" {
			reason = why
			continue
		}
		read += 8 + len(c.data)
	}
	return
}
