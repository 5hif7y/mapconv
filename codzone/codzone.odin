// Package codzone reads the level inside a compiled zone (`.ff`) of Call of Duty 4 (version 5)
// or Black Ops (version 473): its solids, its collision triangles, its entities and the
// triangles it draws.
//
// A zone is the game's memory, deflated: thousands of records one behind the other, and
// nothing says how long each is. The game walks them all in order. This reader goes straight
// to the collision world, which has a shape nothing else in a zone has, and checks what it
// finds against itself. docs/COD4_ZONE_SPEC.md and
// docs/T5_ZONE_SPEC.md have the records and what was measured.
package codzone

import "core:bytes"
import "core:compress/zlib"
import "core:fmt"
import "../bin"
import "../geom"

SIGNATURE :: "IWffu100"

// INLINE marks a pointer whose target comes next in the file; INLINE_KEPT, the same and
// the game keeps the pointer for later. Any other value that is not 0 is a place in memory.
INLINE :: 0xFFFFFFFF
INLINE_KEPT :: 0xFFFFFFFE

Table :: enum {
	Static_Models,
	Materials,
	Sides,
	Edges,
	Nodes,
	Leafs,
	Leaf_Brushes,
	Leaf_Brush_Nodes,
	Leaf_Surfaces,
	Vertices,
	Brush_Vertices,
	Corner_Indices,
	Triangles,
	Walkable_Edges,
	Borders,
	Partitions,
	Trees,
	Models,
	Brushes,
	Visibility,
}

// Layout says where a version of the game has each thing. The tables follow the collision
// world in the order of Table.
Layout :: struct {
	version:       u32,
	name:          string,
	size:          int, // of the collision world
	// count and pointer are places in it, 0 for a table this version has not. Triangles are
	// counted once for the two tables that depend on them.
	count:         [Table]int,
	pointer:       [Table]int,
	stride:        [Table]int,
	cluster_bytes: int,
	entities:      int,
	// Where a tree has its material, its count of children and the first of them.
	tree:          [3]int,
	// named: brushes say which material each side has. Without it they only say its flags.
	named:         bool,
	drawing:       ^Drawing_Layout,
}

STRIDE :: [Table]int {
	.Static_Models    = 80,
	.Materials        = 72,
	.Sides            = 12,
	.Edges            = 1,
	.Nodes            = 8,
	.Leafs            = 44,
	.Leaf_Brushes     = 2,
	.Leaf_Brush_Nodes = 20,
	.Leaf_Surfaces    = 4,
	.Vertices         = 12,
	.Brush_Vertices   = 12,
	.Corner_Indices   = 2,
	.Triangles        = 6,
	.Walkable_Edges   = 4,
	.Borders          = 28,
	.Partitions       = 12,
	.Trees            = 32,
	.Models           = 72,
	.Brushes          = 80,
	.Visibility       = 1,
}

STRIDE_BLACK_OPS :: [Table]int {
	.Static_Models    = 80,
	.Materials        = 72,
	.Sides            = 12,
	.Edges            = 1,
	.Nodes            = 8,
	.Leafs            = 44,
	.Leaf_Brushes     = 2,
	.Leaf_Brush_Nodes = 20,
	.Leaf_Surfaces    = 4,
	.Vertices         = 12,
	.Brush_Vertices   = 12,
	.Corner_Indices   = 2,
	.Triangles        = 6,
	.Walkable_Edges   = 4,
	.Borders          = 28,
	.Partitions       = 20,
	.Trees            = 32,
	.Models           = 72,
	.Brushes          = 96,
	.Visibility       = 1,
}

LAYOUTS := [?]Layout {
	{
		version = 5,
		name = "Call of Duty 4",
		size = 284,
		count = #partial {.Static_Models = 16, .Materials = 24, .Sides = 32, .Edges = 40, .Nodes = 48, .Leafs = 56, .Leaf_Brush_Nodes = 64, .Leaf_Brushes = 72, .Leaf_Surfaces = 80, .Vertices = 88, .Triangles = 96, .Borders = 108, .Partitions = 116, .Trees = 124, .Models = 132, .Brushes = 140, .Visibility = 148},
		pointer = #partial {.Static_Models = 20, .Materials = 28, .Sides = 36, .Edges = 44, .Nodes = 52, .Leafs = 60, .Leaf_Brush_Nodes = 68, .Leaf_Brushes = 76, .Leaf_Surfaces = 84, .Vertices = 92, .Triangles = 100, .Walkable_Edges = 104, .Borders = 112, .Partitions = 120, .Trees = 128, .Models = 136, .Brushes = 144, .Visibility = 156},
		stride = STRIDE,
		cluster_bytes = 152,
		entities = 164,
		tree = {24, 26, 28},
		named = true,
		drawing = &DRAWING_COD4,
	},
	{
		version = 473,
		name = "Black Ops",
		size = 332,
		count = #partial {.Static_Models = 16, .Materials = 24, .Sides = 32, .Nodes = 40, .Leafs = 48, .Leaf_Brush_Nodes = 56, .Leaf_Brushes = 64, .Leaf_Surfaces = 72, .Vertices = 80, .Brush_Vertices = 88, .Corner_Indices = 96, .Triangles = 104, .Borders = 116, .Partitions = 124, .Trees = 132, .Models = 140, .Brushes = 148, .Visibility = 156},
		pointer = #partial {.Static_Models = 20, .Materials = 28, .Sides = 36, .Nodes = 44, .Leafs = 52, .Leaf_Brush_Nodes = 60, .Leaf_Brushes = 68, .Leaf_Surfaces = 76, .Vertices = 84, .Brush_Vertices = 92, .Corner_Indices = 100, .Triangles = 108, .Walkable_Edges = 112, .Borders = 120, .Partitions = 128, .Trees = 136, .Models = 144, .Brushes = 152, .Visibility = 164},
		stride = STRIDE_BLACK_OPS,
		cluster_bytes = 160,
		entities = 172,
		tree = {12, 14, 28},
		drawing = &DRAWING_BLACK_OPS,
	},
}

PLANE_SIZE :: 20

World :: struct {
	data:         []u8, // the inflated zone
	layout:       ^Layout,
	at:           int, // the collision world in it
	start:        [Table]int,
	count:        [Table]int,
	planes:       int, // file position of the first plane
	plane_count:  int,
	plane_base:   int, // place in memory of the first plane, as pointers spell it
	side_base:    int,
	leaf_base:    int, // of the first leaf brush
	// lists is where the brushes of a leaf brush node are in the file, 0 for a node with children.
	lists:        []int,
	entity_text:  string,
}

// layout_of returns nil for a file that is not a zone of a version known here.
layout_of :: proc(data: []u8) -> ^Layout {
	if len(data) < 12 || string(data[:8]) != SIGNATURE {
		return nil
	}
	for &l in LAYOUTS {
		if l.version == bin.u32_at(data, 8) {
			return &l
		}
	}
	return nil
}

detect :: proc(data: []u8) -> bool {
	return layout_of(data) != nil
}

// open inflates a zone and finds its level. reason says what is wrong, or is empty.
open :: proc(file: []u8) -> (w: World, reason: string) {
	layout := layout_of(file)
	if layout == nil {
		return w, "not a zone of Call of Duty 4 (version 5) or Black Ops (version 473)"
	}
	buffer: bytes.Buffer
	if err := zlib.inflate(file[12:], &buffer); err != nil {
		return w, "the zone does not inflate"
	}
	return read(buffer.buf[:], layout)
}

destroy :: proc(w: ^World) {
	delete(w.data)
	delete(w.lists)
}

// read finds the level in an inflated zone.
read :: proc(zone: []u8, layout: ^Layout) -> (w: World, reason: string) {
	w.data, w.layout = zone, layout
	for at := 0; at + layout.size <= len(zone); at += 1 {
		if !looks_like_world(zone, at, layout) {
			continue
		}
		w.at = at
		if lay_out(&w) && find_planes(&w) {
			return w, ""
		}
		delete(w.lists)
		w.lists = nil
	}
	return w, "no collision world: this zone is not a level"
}

// looks_like_world knows the collision world by its pointers: its tables come right behind
// it, each announced by a count and the inline mark. A table with a count of 0 has none.
looks_like_world :: proc(d: []u8, at: int, l: ^Layout) -> bool {
	if d[at + l.pointer[.Nodes]] != 0xFF || d[at + l.pointer[.Leafs]] != 0xFF || d[at + l.pointer[.Brushes]] != 0xFF {
		return false
	}
	// No level goes without these.
	for t in ([?]Table{.Materials, .Nodes, .Leafs, .Leaf_Brushes, .Leaf_Brush_Nodes, .Models, .Brushes}) {
		if bin.u32_at(d, at + l.pointer[t]) != INLINE {
			return false
		}
	}
	for t in Table {
		if l.count[t] == 0 || t == .Brushes || t == .Visibility {
			continue
		}
		n, to := bin.i32_at(d, at + l.count[t]), bin.u32_at(d, at + l.pointer[t])
		if n < 0 || n > 1 << 24 || (n > 0) != (to == INLINE) {
			return false
		}
	}
	planes := bin.i32_at(d, at + 8)
	return planes > 0 && planes < 1 << 24 && bin.u16_at(d, at + l.count[.Brushes]) > 0 && bin.u32_at(d, at + l.entities) >= INLINE_KEPT
}

lay_out :: proc(w: ^World) -> bool {
	d, l := w.data, w.layout
	o := w.at + l.size
	w.plane_count = bin.int_at(d, w.at + 8)
	w.plane_base = int(bin.u32_at(d, w.at + 12))
	if u32(w.plane_base) >= INLINE_KEPT {
		return false // never seen: pointers to the planes could not be told apart
	}
	lowest := max(int)
	for t in Table {
		n := l.count[t] == 0 ? 0 : max(0, bin.int_at(d, w.at + l.count[t]))
		#partial switch t {
		case .Walkable_Edges:
			n = (3 * w.count[.Triangles] + 31) / 32
		case .Brushes:
			n = int(bin.u16_at(d, w.at + l.count[t]))
		case .Visibility:
			n = bin.u32_at(d, w.at + l.pointer[t]) >= INLINE_KEPT ? n * max(0, bin.int_at(d, w.at + l.cluster_bytes)) : 0
		}
		w.start[t], w.count[t] = o, n
		o += n * l.stride[t]
		if n < 0 || o > len(d) {
			return false
		}
		if t != .Leaf_Brush_Nodes {
			continue
		}
		// A node of leaves either points into the table of leaf brushes or brings its own
		// list, which comes behind all the nodes.
		w.lists = make([]int, n)
		for i in 0 ..< n {
			at := place(w, .Leaf_Brush_Nodes, i)
			count, to := int(bin.i16_at(d, at + 2)), bin.u32_at(d, at + 8)
			if count <= 0 {
				continue
			}
			if to >= INLINE_KEPT {
				w.lists[i] = o
				o += 2 * count
			} else {
				lowest = min(lowest, int(to))
			}
		}
	}

	// The sides of the brushes fill the table of sides exactly, which tells where in
	// memory it starts.
	w.side_base = max(int)
	for i in 0 ..< w.count[.Brushes] {
		if b := brush(w, i); b.sides > 0 {
			w.side_base = min(w.side_base, b.first_side)
		}
	}
	end := 0
	for i in 0 ..< w.count[.Brushes] {
		if b := brush(w, i); b.sides > 0 {
			end = max(end, (b.first_side - w.side_base) / w.layout.stride[.Sides] + b.sides)
		}
	}
	if end != w.count[.Sides] {
		return false
	}
	w.leaf_base = lowest
	for i in 0 ..< len(w.lists) {
		at := place(w, .Leaf_Brush_Nodes, i)
		count := int(bin.i16_at(d, at + 2))
		if count <= 0 || w.lists[i] != 0 {
			continue
		}
		first := (int(bin.u32_at(d, at + 8)) - lowest) / 2
		if first + count > w.count[.Leaf_Brushes] {
			return false
		}
		w.lists[i] = place(w, .Leaf_Brushes, first)
	}

	// The entities close it: a record of three fields, and the text.
	if o + 12 > len(d) {
		return false
	}
	name, text, length := bin.u32_at(d, o), bin.u32_at(d, o + 4), bin.int_at(d, o + 8)
	o += 12
	if text < INLINE_KEPT || length <= 0 {
		return false
	}
	if name >= INLINE_KEPT {
		for o < len(d) && d[o] != 0 {
			o += 1
		}
		o += 1
	}
	if o + length > len(d) || d[o] != '{' {
		return false
	}
	w.entity_text = bin.text_at(d[o:][:length])
	return true
}

// find_planes looks for the table of planes, which an earlier record of the zone brought:
// that many unit vectors in a row, and every side of every brush has to touch its brush.
find_planes :: proc(w: ^World) -> bool {
	d := w.data
	is_plane :: proc(d: []u8, o: int) -> bool {
		if d[o + 16] > 3 || d[o + 17] > 7 || d[o + 18] != 0 || d[o + 19] != 0 {
			return false
		}
		n := bin.vec3_at(d, o)
		return abs(n.x * n.x + n.y * n.y + n.z * n.z - 1) < 1e-3
	}
	// seen holds, for each of the ways to divide the file in records, how far it was read.
	seen: [PLANE_SIZE]int
	for o := 0; o + w.plane_count * PLANE_SIZE <= len(d); o += 1 {
		if o < seen[o % PLANE_SIZE] || !is_plane(d, o) {
			continue
		}
		end := o
		for end + PLANE_SIZE <= len(d) && is_plane(d, end) {
			end += PLANE_SIZE
		}
		seen[o % PLANE_SIZE] = end
		for at := o; at + w.plane_count * PLANE_SIZE <= end; at += PLANE_SIZE {
			w.planes = at
			if sides_touch(w) {
				return true
			}
		}
	}
	return false
}

// sides_touch tells whether the plane of each side passes through the box of its brush.
sides_touch :: proc(w: ^World) -> bool {
	asked, missed := 0, 0
	for i in 0 ..< w.count[.Brushes] {
		b := brush(w, i)
		for k in 0 ..< b.sides {
			p, _, ok := side(w, b, k)
			if !ok {
				return false
			}
			low, high := -p.dist, -p.dist
			for axis in 0 ..< 3 {
				n := geom.component(p.normal, axis)
				low += min(n * b.mins[axis], n * b.maxs[axis])
				high += max(n * b.mins[axis], n * b.maxs[axis])
			}
			asked += 1
			missed += low < 0.5 && high > -0.5 ? 0 : 1
		}
		if asked > 200 && missed * 20 > asked {
			return false
		}
	}
	return missed * 100 <= asked
}

place :: proc(w: ^World, t: Table, i: int) -> int {
	return w.start[t] + i * w.layout.stride[t]
}

Material :: struct {
	name:              string,
	surface, contents: u32,
}

material :: proc(w: ^World, i: int) -> Material {
	if i < 0 || i >= w.count[.Materials] {
		return {}
	}
	o := place(w, .Materials, i)
	return {bin.text_at(w.data[o:][:64]), bin.u32_at(w.data, o + 64), bin.u32_at(w.data, o + 68)}
}

// Substance is what a side is made of: a material, or only flags when it is -1.
Substance :: struct {
	material:          int,
	surface, contents: u32,
}

Brush :: struct {
	mins, maxs:        [3]f64,
	contents:          u32,
	sides, first_side: int,
	// box is what the six sides of the box are made of: the lower three, then the upper.
	box:               [6]Substance,
}

brush :: proc(w: ^World, i: int) -> (b: Brush) {
	o := place(w, .Brushes, i)
	b.mins, b.contents = bin.vec3_at(w.data, o), bin.u32_at(w.data, o + 12)
	b.maxs, b.sides = bin.vec3_at(w.data, o + 16), bin.int_at(w.data, o + 28)
	b.first_side = int(bin.u32_at(w.data, o + 32))
	for &m, k in b.box {
		if w.layout.named {
			m = {material = int(bin.i16_at(w.data, o + 36 + 2 * k))}
		} else {
			m = {-1, bin.u32_at(w.data, o + 60 + 4 * k), bin.u32_at(w.data, o + 36 + 4 * k)}
		}
	}
	return
}

// side returns one of the sides of a brush that do not belong to its box.
side :: proc(w: ^World, b: Brush, i: int) -> (p: geom.Plane, of: Substance, ok: bool) {
	o := place(w, .Sides, (b.first_side - w.side_base) / w.layout.stride[.Sides] + i)
	number := int(bin.u32_at(w.data, o)) - w.plane_base
	if number < 0 || number % PLANE_SIZE != 0 || number / PLANE_SIZE >= w.plane_count {
		return
	}
	at := w.planes + number
	n := bin.vec3_at(w.data, at)
	of = w.layout.named ? {material = bin.int_at(w.data, o + 4)} : {-1, bin.u32_at(w.data, o + 8), bin.u32_at(w.data, o + 4)}
	return {{n.x, n.y, n.z}, f64(bin.f32_at(w.data, at + 12))}, of, true
}

Leaf :: struct {
	first_tree, trees: int,
	brush_node:        int,
}

// model_leaf says what model `i` is made of. The world is model 0.
model_leaf :: proc(w: ^World, i: int) -> Leaf {
	o := place(w, .Models, i) + 28
	return {int(bin.u16_at(w.data, o)), int(bin.u16_at(w.data, o + 2)), bin.int_at(w.data, o + 36)}
}

// collect_brushes adds the brushes under a leaf brush node.
collect_brushes :: proc(w: ^World, node: int, into: ^[dynamic]int, depth := 0) {
	if node < 0 || node >= w.count[.Leaf_Brush_Nodes] || depth > 64 {
		return
	}
	o := place(w, .Leaf_Brush_Nodes, node)
	count := int(bin.i16_at(w.data, o + 2))
	if count > 0 {
		for i in 0 ..< count {
			append(into, int(bin.u16_at(w.data, w.lists[node] + 2 * i)))
		}
		return
	}
	for k in 0 ..< 2 {
		if step := int(bin.u16_at(w.data, o + 16 + 2 * k)); step > 0 {
			collect_brushes(w, node + step, into, depth + 1)
		}
	}
}

Tree :: struct {
	material, children: int,
	// first is the first child, or the partition of a tree without children.
	first:              int,
}

tree :: proc(w: ^World, i: int) -> Tree {
	o := place(w, .Trees, i)
	at := w.layout.tree
	return {int(bin.u16_at(w.data, o + at[0])), int(bin.u16_at(w.data, o + at[1])), bin.int_at(w.data, o + at[2])}
}

// partition returns a run of triangles.
partition :: proc(w: ^World, i: int) -> (first, count: int) {
	if i < 0 || i >= w.count[.Partitions] {
		return
	}
	o := place(w, .Partitions, i)
	first, count = bin.int_at(w.data, o + 4), int(w.data[o])
	if first < 0 || first + count > w.count[.Triangles] {
		return 0, 0
	}
	return
}

triangle :: proc(w: ^World, i: int) -> (corners: [3]int, ok: bool) {
	o := place(w, .Triangles, i)
	for &c, k in corners {
		c = int(bin.u16_at(w.data, o + 2 * k))
		if c >= w.count[.Vertices] {
			return
		}
	}
	return corners, true
}

vertex :: proc(w: ^World, i: int) -> geom.Vec3 {
	v := bin.vec3_at(w.data, place(w, .Vertices, i))
	return {v.x, v.y, v.z}
}

describe :: proc(w: ^World) -> string {
	return fmt.aprintf("%d solids, %d triangles, %d models, %d materials", w.count[.Brushes], w.count[.Triangles], w.count[.Models], w.count[.Materials])
}
