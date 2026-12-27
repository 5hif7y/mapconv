// Package hlbsp reads the compiled maps of GoldSrc (BSP 30). They keep no brushes: the
// solids are rebuilt from the tree the engine draws with (solid.odin).
// docs/formats/goldsrc-bsp.md is the reference.
package hlbsp

import "core:fmt"
import "core:math"
import "core:strings"
import "../bin"
import "../geom"

VERSION :: 30
HEADER_BYTES :: 124

Lump :: enum {
	Entities,
	Planes,
	Textures,
	Vertices,
	Visibility,
	Nodes,
	Texinfo,
	Faces,
	Lighting,
	Clipnodes,
	Leafs,
	Marksurfaces,
	Edges,
	Surfedges,
	Models,
}

STRIDE := [Lump]int {
	.Entities     = 1,
	.Planes       = 20,
	.Textures     = 1,
	.Vertices     = 12,
	.Visibility   = 1,
	.Nodes        = 24,
	.Texinfo      = 40,
	.Faces        = 20,
	.Lighting     = 1,
	.Clipnodes    = 8,
	.Leafs        = 28,
	.Marksurfaces = 2,
	.Edges        = 4,
	.Surfedges    = 4,
	.Models       = 64,
}

CONTENTS_EMPTY :: -1
CONTENTS_SOLID :: -2
CONTENTS_WATER :: -3
CONTENTS_SLIME :: -4
CONTENTS_LAVA :: -5
CONTENTS_SKY :: -6
CONTENTS_CURRENT_FIRST :: -9
CONTENTS_CURRENT_LAST :: -14
CONTENTS_TRANSLUCENT :: -15

Range :: struct {
	offset, length: int,
}

File :: struct {
	data:       []u8,
	lumps:      [Lump]Range,
	// Blue Shift stores the planes first and the entities second.
	blue_shift: bool,
}

// detect: the format has no signature, only its version, so the lumps must fit too.
detect :: proc(data: []u8) -> bool {
	if len(data) < HEADER_BYTES || bin.u32_at(data, 0) != VERSION {
		return false
	}
	_, reason := open(data)
	return reason == ""
}

open :: proc(data: []u8) -> (f: File, reason: string) {
	f.data = data
	if len(data) < HEADER_BYTES || bin.u32_at(data, 0) != VERSION {
		return f, "not a GoldSrc map"
	}
	for lump in Lump {
		o := 4 + int(lump) * 8
		range := Range{bin.int_at(data, o), bin.int_at(data, o + 4)}
		if range.length < 0 || range.offset < 0 || range.offset + range.length > len(data) {
			return f, "a lump lies outside the file"
		}
		f.lumps[lump] = range
	}
	first := strings.trim_left_space(string(data[f.lumps[.Entities].offset:][:f.lumps[.Entities].length]))
	second := strings.trim_left_space(string(data[f.lumps[.Planes].offset:][:f.lumps[.Planes].length]))
	if !strings.has_prefix(first, "{") && strings.has_prefix(second, "{") {
		f.blue_shift = true
		f.lumps[.Entities], f.lumps[.Planes] = f.lumps[.Planes], f.lumps[.Entities]
	}
	for lump in Lump {
		if f.lumps[lump].length % STRIDE[lump] != 0 {
			return f, "a lump is not a whole number of records"
		}
	}
	return f, ""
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

plane :: proc(f: ^File, i: int) -> geom.Plane {
	o := at(f, .Planes, i)
	return {vec(bin.vec3_at(f.data, o)), f64(bin.f32_at(f.data, o + 12))}
}

Node :: struct {
	plane:             int,
	children:          [2]int, // front and back; negative is leaf -1 - child
	first_face, faces: int,
}

node :: proc(f: ^File, i: int) -> Node {
	o := at(f, .Nodes, i)
	return {
		bin.int_at(f.data, o),
		{int(bin.i16_at(f.data, o + 4)), int(bin.i16_at(f.data, o + 6))},
		int(bin.u16_at(f.data, o + 20)),
		int(bin.u16_at(f.data, o + 22)),
	}
}

// clipnode has children too, but a negative one is a content.
clipnode :: proc(f: ^File, i: int) -> (plane: int, children: [2]int) {
	o := at(f, .Clipnodes, i)
	return bin.int_at(f.data, o), {int(bin.i16_at(f.data, o + 4)), int(bin.i16_at(f.data, o + 6))}
}

Face :: struct {
	plane:              int,
	flipped:            bool, // looks against its plane
	first_edge, edges:  int,
	texinfo:            int,
	styles:             [4]u8,
	light:              int,
}

face :: proc(f: ^File, i: int) -> Face {
	o := at(f, .Faces, i)
	out := Face {
		plane      = int(bin.u16_at(f.data, o)),
		flipped    = bin.u16_at(f.data, o + 2) != 0,
		first_edge = bin.int_at(f.data, o + 4),
		edges      = int(bin.u16_at(f.data, o + 8)),
		texinfo    = int(bin.u16_at(f.data, o + 10)),
		light      = bin.int_at(f.data, o + 16),
	}
	copy(out.styles[:], f.data[o + 12:][:4])
	return out
}

vertex :: proc(f: ^File, i: int) -> geom.Vec3 {
	return vec(bin.vec3_at(f.data, at(f, .Vertices, i)))
}

// corner is vertex `k` of a face, walked along its directed edges.
corner :: proc(f: ^File, s: Face, k: int) -> int {
	edge := bin.int_at(f.data, at(f, .Surfedges, s.first_edge + k))
	if edge >= 0 {
		return int(bin.u16_at(f.data, at(f, .Edges, edge)))
	}
	return int(bin.u16_at(f.data, at(f, .Edges, -edge) + 2))
}

// winding is the polygon of a face, counter-clockwise around the side it is seen from.
winding :: proc(f: ^File, s: Face) -> (w: [dynamic]geom.Vec3, normal: geom.Vec3) {
	normal = plane(f, s.plane).normal
	if s.flipped {
		normal = geom.neg(normal)
	}
	w = make([dynamic]geom.Vec3, 0, s.edges)
	for k in 0 ..< s.edges {
		append(&w, vertex(f, corner(f, s, k)))
	}
	geom.orient_winding(w[:], normal)
	return
}

Texinfo :: struct {
	s, t:                 [3]f64,
	s_offset, t_offset:   f64,
	texture:              int,
	special:              bool,
}

texinfo :: proc(f: ^File, i: int) -> Texinfo {
	o := at(f, .Texinfo, i)
	return {
		bin.vec3_at(f.data, o), bin.vec3_at(f.data, o + 16),
		f64(bin.f32_at(f.data, o + 12)), f64(bin.f32_at(f.data, o + 28)),
		bin.int_at(f.data, o + 32), bin.u32_at(f.data, o + 36) & 1 != 0,
	}
}

Texture :: struct {
	name:          string,
	width, height: int,
	embedded:      bool, // the image is in the map, not in a WAD
}

texture_count :: proc(f: ^File) -> int {
	range := f.lumps[.Textures]
	return range.length < 4 ? 0 : bin.int_at(f.data, range.offset)
}

texture :: proc(f: ^File, i: int) -> (t: Texture, ok: bool) {
	range := f.lumps[.Textures]
	if i < 0 || i >= texture_count(f) || 4 + i * 4 + 4 > range.length {
		return
	}
	offset := bin.int_at(f.data, range.offset + 4 + i * 4)
	if offset < 0 || offset + 40 > range.length {
		return
	}
	o := range.offset + offset
	return {bin.text_at(f.data[o:][:16]), bin.int_at(f.data, o + 16), bin.int_at(f.data, o + 20), bin.u32_at(f.data, o + 24) != 0}, true
}

// texture_bytes is what a texture occupies: the header alone, or with its four sizes
// and palette.
texture_bytes :: proc(t: Texture) -> int {
	if !t.embedded {
		return 40
	}
	area := t.width * t.height
	return 40 + area + area / 4 + area / 16 + area / 64 + 2 + 768
}

Model :: struct {
	mins, maxs:        geom.Vec3,
	root:              int,
	clip_roots:        [3]int,
	leafs:             int,
	first_face, faces: int,
}

model :: proc(f: ^File, i: int) -> Model {
	o := at(f, .Models, i)
	i4 :: bin.int_at
	return {
		vec(bin.vec3_at(f.data, o)), vec(bin.vec3_at(f.data, o + 12)), i4(f.data, o + 36),
		{i4(f.data, o + 40), i4(f.data, o + 44), i4(f.data, o + 48)},
		i4(f.data, o + 52), i4(f.data, o + 56), i4(f.data, o + 60),
	}
}

leaf_contents :: proc(f: ^File, i: int) -> int {
	return bin.int_at(f.data, at(f, .Leafs, i))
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
	// Lighting no face points at, and alignment bytes that are not zero.
	unlit:       int,
	dirty:       int,
}

audit_destroy :: proc(a: ^Audit) {
	for r in a.refused {
		delete(r)
	}
	delete(a.refused)
}

audit :: proc(data: []u8) -> (a: Audit) {
	f, reason := open(data)
	if reason != "" {
		append(&a.refused, strings.clone(reason))
		return
	}
	covered := make([]bool, len(data))
	defer delete(covered)
	mark :: proc(covered: []bool, range: Range) {
		for &c in covered[range.offset:][:range.length] {
			c = true
		}
	}
	mark(covered, {0, HEADER_BYTES})
	a.interpreted = HEADER_BYTES
	for lump in Lump {
		range := f.lumps[lump]
		if range.length == 0 {
			continue
		}
		mark(covered, range)
		a.lumps += 1
		why, explained := check(&f, lump)
		if why != "" {
			append(&a.refused, why)
			continue
		}
		if lump == .Lighting {
			a.unlit = range.length - explained
		}
		a.interpreted += i64(explained)
	}
	// Up to three bytes align the next lump, and some hold garbage.
	run := 0
	for c, i in covered {
		if !c {
			run += 1
			if run <= 3 {
				a.interpreted += 1
				a.dirty += data[i] != 0 ? 1 : 0
			}
			continue
		}
		run = 0
	}
	return
}

// check returns why a lump cannot be right, or "" and how many of its bytes are
// explained by the rest of the file.
check :: proc(f: ^File, lump: Lump) -> (reason: string, explained: int) {
	n := count(f, lump)
	explained = f.lumps[lump].length
	bad :: proc(lump: Lump, i: int, what: string) -> (string, int) {
		return fmt.aprintf("%v %d: %s", lump, i, what), 0
	}
	switch lump {
	case .Entities:
		text := strings.trim_space(entity_text(f))
		if !strings.has_prefix(text, "{") || !strings.has_suffix(text, "}") {
			return bad(lump, 0, "the text is not a list of entities")
		}
	case .Planes:
		for i in 0 ..< n {
			p := plane(f, i)
			if !(abs(geom.length(p.normal) - 1) < 0.01) || !bin.finite(p.dist) {
				return bad(lump, i, "the normal is not a unit vector")
			}
			if kind := bin.int_at(f.data, at(f, lump, i) + 16); kind < 0 || kind > 5 {
				return bad(lump, i, "unknown axis type")
			}
		}
	case .Textures:
		used := 4 + texture_count(f) * 4
		for i in 0 ..< texture_count(f) {
			t, ok := texture(f, i)
			if !ok {
				if 4 + i * 4 + 4 <= n && bin.int_at(f.data, f.lumps[lump].offset + 4 + i * 4) == -1 {
					continue
				}
				return bad(lump, i, "lies outside the lump")
			}
			if t.width <= 0 || t.height <= 0 || t.width > 4096 || t.height > 4096 {
				return bad(lump, i, "impossible size")
			}
			used += (texture_bytes(t) + 3) / 4 * 4
		}
		// Each texture starts at a multiple of four; the last may end short of one.
		if used < n || used - n > 3 {
			return bad(lump, 0, fmt.tprintf("the textures take %d bytes of %d", used, n))
		}
	case .Vertices:
		for i in 0 ..< n {
			v := vertex(f, i)
			if !bin.finite(v.x) || !bin.finite(v.y) || !bin.finite(v.z) {
				return bad(lump, i, "a coordinate is not finite")
			}
		}
	case .Visibility:
		used := make([]bool, n)
		defer delete(used)
		if count(f, .Models) == 0 {
			return bad(lump, 0, "there are no models")
		}
		row := (model(f, 0).leafs + 7) / 8
		explained = 0
		for i in 0 ..< count(f, .Leafs) {
			o := bin.int_at(f.data, at(f, .Leafs, i) + 4)
			if o == -1 {
				continue
			}
			if o < 0 || o >= n {
				return bad(.Leafs, i, "its visibility is out of range")
			}
			for out := 0; out < row; {
				if o >= n {
					return bad(.Leafs, i, "its visibility runs past the lump")
				}
				b := f.data[f.lumps[lump].offset + o]
				used[o] = true
				o += 1
				if b != 0 {
					out += 1
					continue
				}
				if o >= n {
					return bad(.Leafs, i, "its visibility runs past the lump")
				}
				out += int(f.data[f.lumps[lump].offset + o])
				used[o] = true
				o += 1
			}
		}
		for u in used {
			explained += u ? 1 : 0
		}
	case .Nodes:
		for i in 0 ..< n {
			r := node(f, i)
			if r.plane < 0 || r.plane >= count(f, .Planes) || !bin.span(r.first_face, r.faces, count(f, .Faces)) {
				return bad(lump, i, "its plane or faces do not exist")
			}
			for child in r.children {
				if child >= n || -1 - child >= count(f, .Leafs) {
					return bad(lump, i, "a child does not exist")
				}
			}
		}
	case .Texinfo:
		for i in 0 ..< n {
			if t := texinfo(f, i).texture; t < 0 || t >= texture_count(f) {
				return bad(lump, i, "the texture does not exist")
			}
		}
	case .Faces:
		for i in 0 ..< n {
			s := face(f, i)
			if s.plane >= count(f, .Planes) || s.texinfo >= count(f, .Texinfo) || s.edges < 3 || !bin.span(s.first_edge, s.edges, count(f, .Surfedges)) {
				return bad(lump, i, "its plane, texture or edges do not exist")
			}
		}
	case .Lighting:
		used := make([]bool, n)
		defer delete(used)
		explained = 0
		for i in 0 ..< count(f, .Faces) {
			s := face(f, i)
			if s.light == -1 {
				continue
			}
			bytes := light_bytes(f, s)
			if !bin.span(s.light, bytes, n) {
				return bad(.Faces, i, "its light is out of range")
			}
			for &u in used[s.light:][:bytes] {
				u = true
			}
		}
		for u in used {
			explained += u ? 1 : 0
		}
	case .Clipnodes:
		for i in 0 ..< n {
			p, children := clipnode(f, i)
			if p < 0 || p >= count(f, .Planes) {
				return bad(lump, i, "the plane does not exist")
			}
			for child in children {
				if child >= n || child < CONTENTS_TRANSLUCENT - 1 {
					return bad(lump, i, "a child does not exist")
				}
			}
		}
	case .Leafs:
		for i in 0 ..< n {
			o := at(f, lump, i)
			if c := leaf_contents(f, i); c >= 0 || c < CONTENTS_TRANSLUCENT - 1 {
				return bad(lump, i, "unknown content")
			}
			if !bin.span(int(bin.u16_at(f.data, o + 20)), int(bin.u16_at(f.data, o + 22)), count(f, .Marksurfaces)) {
				return bad(lump, i, "its faces do not exist")
			}
		}
	case .Marksurfaces:
		for i in 0 ..< n {
			if int(bin.u16_at(f.data, at(f, lump, i))) >= count(f, .Faces) {
				return bad(lump, i, "the face does not exist")
			}
		}
	case .Edges:
		for i in 0 ..< n {
			o := at(f, lump, i)
			if int(bin.u16_at(f.data, o)) >= count(f, .Vertices) || int(bin.u16_at(f.data, o + 2)) >= count(f, .Vertices) {
				return bad(lump, i, "a vertex does not exist")
			}
		}
	case .Surfedges:
		for i in 0 ..< n {
			if e := bin.int_at(f.data, at(f, lump, i)); abs(e) >= count(f, .Edges) {
				return bad(lump, i, "the edge does not exist")
			}
		}
	case .Models:
		faces, leafs := 0, 1
		for i in 0 ..< n {
			m := model(f, i)
			if m.first_face != faces {
				return bad(lump, i, "its faces do not follow the previous model's")
			}
			faces += m.faces
			leafs += m.leafs
			if m.root >= count(f, .Nodes) || -1 - m.root >= count(f, .Leafs) {
				return bad(lump, i, "its tree does not exist")
			}
		}
		if faces != count(f, .Faces) || leafs != count(f, .Leafs) {
			return bad(lump, n, "the models do not cover every face and leaf")
		}
	}
	return
}

// light_bytes is the size of a face's light: one RGB sample every 16 texels, one image
// per style. The compiler measured the texture in single precision, and more precision
// makes some faces a column wider.
light_bytes :: proc(f: ^File, s: Face) -> int {
	info := texinfo(f, s.texinfo)
	low := [2]f32{max(f32), max(f32)}
	high := [2]f32{min(f32), min(f32)}
	for k in 0 ..< s.edges {
		p := vertex(f, corner(f, s, k))
		st := [2]f32 {
			f32(p.x * info.s.x + p.y * info.s.y + p.z * info.s.z + info.s_offset),
			f32(p.x * info.t.x + p.y * info.t.y + p.z * info.t.z + info.t_offset),
		}
		for axis in 0 ..< 2 {
			low[axis] = min(low[axis], st[axis])
			high[axis] = max(high[axis], st[axis])
		}
	}
	images := 0
	for style in s.styles {
		images += style != 255 ? 1 : 0
	}
	width := int(math.ceil(high.x / 16)) - int(math.floor(low.x / 16)) + 1
	height := int(math.ceil(high.y / 16)) - int(math.floor(low.y / 16)) + 1
	return width * height * 3 * images
}
