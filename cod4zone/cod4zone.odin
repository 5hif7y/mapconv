// Package cod4zone reads the level inside a compiled Call of Duty 4 zone (`.ff`, version 5):
// its solids, its collision triangles and its entities.
//
// A zone is the game's memory, deflated: thousands of records one behind the other, and
// nothing says how long each is. The game walks them all in order. This reader goes straight
// to the collision world, which has a shape nothing else in a zone has, and checks what it
// finds against itself. docs/COD4_ZONE_SPEC.md has the records and what was measured.
package cod4zone

import "core:bytes"
import "core:compress/zlib"
import "core:fmt"
import "../bin"
import "../geom"

SIGNATURE :: "IWffu100"
VERSION :: 5

// INLINE marks a pointer whose target comes next in the file; INLINE_KEPT, the same and
// the game keeps the pointer for later. Any other value that is not 0 is a place in memory.
INLINE :: 0xFFFFFFFF
INLINE_KEPT :: 0xFFFFFFFE

WORLD_SIZE :: 284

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
	Triangles,
	Walkable_Edges,
	Borders,
	Partitions,
	Trees,
	Models,
	Brushes,
	Visibility,
}

STRIDE := [Table]int {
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
	.Triangles        = 6,
	.Walkable_Edges   = 4,
	.Borders          = 28,
	.Partitions       = 12,
	.Trees            = 32,
	.Models           = 72,
	.Brushes          = 80,
	.Visibility       = 1,
}

PLANE_SIZE :: 20

World :: struct {
	data:         []u8, // the inflated zone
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

detect :: proc(data: []u8) -> bool {
	return len(data) >= 12 && string(data[:8]) == SIGNATURE && bin.u32_at(data, 8) == VERSION
}

// open inflates a zone and finds its level. reason says what is wrong, or is empty.
open :: proc(file: []u8) -> (w: World, reason: string) {
	if !detect(file) {
		return w, "not a Call of Duty 4 zone of version 5"
	}
	buffer: bytes.Buffer
	if err := zlib.inflate(file[12:], &buffer); err != nil {
		return w, "the zone does not inflate"
	}
	return read(buffer.buf[:])
}

destroy :: proc(w: ^World) {
	delete(w.data)
	delete(w.lists)
}

// read finds the level in an inflated zone.
read :: proc(zone: []u8) -> (w: World, reason: string) {
	w.data = zone
	for at := 0; at + WORLD_SIZE <= len(zone); at += 1 {
		if !looks_like_world(zone, at) {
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

// looks_like_world knows the collision world by its pointers: a dozen of its tables come
// right behind it, each announced by a count and the inline mark.
looks_like_world :: proc(d: []u8, at: int) -> bool {
	if d[at + 28] != 0xFF || d[at + 36] != 0xFF || d[at + 144] != 0xFF {
		return false
	}
	for o in ([?]int{28, 36, 44, 52, 60, 68, 76, 92, 100, 104, 128, 136, 144}) {
		if bin.u32_at(d, at + o) != INLINE {
			return false
		}
	}
	for o in ([?]int{8, 24, 32, 40, 48, 56, 64, 72, 88, 96, 124, 132}) {
		if n := bin.i32_at(d, at + o); n <= 0 || n > 1 << 24 {
			return false
		}
	}
	return bin.u16_at(d, at + 140) > 0 && bin.u32_at(d, at + 164) >= INLINE_KEPT
}

lay_out :: proc(w: ^World) -> bool {
	d := w.data
	o := w.at + WORLD_SIZE
	n :: proc(w: ^World, field: int) -> int {
		return max(0, bin.int_at(w.data, w.at + field))
	}
	take :: proc(w: ^World, o: ^int, t: Table, count: int) -> bool {
		w.start[t], w.count[t] = o^, count
		o^ += count * STRIDE[t]
		return o^ <= len(w.data)
	}
	w.plane_count = n(w, 8)
	w.plane_base = int(bin.u32_at(d, w.at + 12))
	if u32(w.plane_base) == INLINE {
		o += w.plane_count * PLANE_SIZE
	}
	triangles := n(w, 96)
	take(w, &o, .Static_Models, n(w, 16)) or_return
	take(w, &o, .Materials, n(w, 24)) or_return
	take(w, &o, .Sides, n(w, 32)) or_return
	take(w, &o, .Edges, n(w, 40)) or_return
	take(w, &o, .Nodes, n(w, 48)) or_return
	take(w, &o, .Leafs, n(w, 56)) or_return
	take(w, &o, .Leaf_Brushes, n(w, 72)) or_return
	take(w, &o, .Leaf_Brush_Nodes, n(w, 64)) or_return
	// A node of leaves either points into the table above or brings its own list, which
	// comes behind all the nodes.
	w.lists = make([]int, w.count[.Leaf_Brush_Nodes])
	lowest := max(int)
	for i in 0 ..< len(w.lists) {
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
	take(w, &o, .Leaf_Surfaces, n(w, 80)) or_return
	take(w, &o, .Vertices, n(w, 88)) or_return
	take(w, &o, .Triangles, triangles) or_return
	take(w, &o, .Walkable_Edges, (3 * triangles + 31) / 32) or_return
	take(w, &o, .Borders, n(w, 108)) or_return
	take(w, &o, .Partitions, n(w, 116)) or_return
	take(w, &o, .Trees, n(w, 124)) or_return
	take(w, &o, .Models, n(w, 132)) or_return
	take(w, &o, .Brushes, int(bin.u16_at(d, w.at + 140))) or_return
	visible := bin.u32_at(d, w.at + 156) >= INLINE_KEPT ? n(w, 148) * n(w, 152) : 0
	take(w, &o, .Visibility, visible) or_return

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
			end = max(end, (b.first_side - w.side_base) / STRIDE[.Sides] + b.sides)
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
	if u32(w.plane_base) == INLINE {
		w.planes, w.plane_base = w.at + WORLD_SIZE, 0
		return false // never seen: pointers to it could not be told apart
	}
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
	return w.start[t] + i * STRIDE[t]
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

Brush :: struct {
	mins, maxs:        [3]f64,
	contents:          u32,
	sides, first_side: int,
	// box is the material of the six sides of the box: the lower three, then the upper.
	box:               [6]int,
}

brush :: proc(w: ^World, i: int) -> (b: Brush) {
	o := place(w, .Brushes, i)
	b.mins, b.contents = bin.vec3_at(w.data, o), bin.u32_at(w.data, o + 12)
	b.maxs, b.sides = bin.vec3_at(w.data, o + 16), bin.int_at(w.data, o + 28)
	b.first_side = int(bin.u32_at(w.data, o + 32))
	for &m, k in b.box {
		m = int(bin.i16_at(w.data, o + 36 + 2 * k))
	}
	return
}

// side returns one of the sides of a brush that do not belong to its box.
side :: proc(w: ^World, b: Brush, i: int) -> (p: geom.Plane, material: int, ok: bool) {
	o := place(w, .Sides, (b.first_side - w.side_base) / STRIDE[.Sides] + i)
	number := int(bin.u32_at(w.data, o)) - w.plane_base
	if number < 0 || number % PLANE_SIZE != 0 || number / PLANE_SIZE >= w.plane_count {
		return
	}
	at := w.planes + number
	n := bin.vec3_at(w.data, at)
	return {{n.x, n.y, n.z}, f64(bin.f32_at(w.data, at + 12))}, bin.int_at(w.data, o + 4), true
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
	return {int(bin.u16_at(w.data, o + 24)), int(bin.u16_at(w.data, o + 26)), bin.int_at(w.data, o + 28)}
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
