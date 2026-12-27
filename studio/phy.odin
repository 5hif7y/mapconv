package studio

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"

// Collision is a $collisionmodel with $concave: convex pieces in the SMD's
// frame, in inches. Each piece becomes one IVP compact ledge.
Collision :: struct {
	name:        string, // "<mesh>_phys", the solid's name in the text section
	surfaceprop: string,
	pieces:      [][][3]f32,
}

Phy_Stats :: struct {
	pieces:  int, // ledges written
	dropped: int, // pieces with no volume, left out
	points:  int,
	hull_triangles: int, // the hull ledge over all pieces (0 with one piece)
}

Phy_Error :: enum {
	None,
	No_Pieces,       // nothing with a volume
	Too_Many_Points, // IVP point indices are 16-bit
}

// IVP limits: tri_index is 12 bits, start_point_index 16 bits.
MAX_LEDGE_TRIANGLES :: 4095
MAX_POOL_POINTS :: 65535

// IVP works in metres with its own axes; the SMD frame (before studiomdl's
// 90 degree turn) maps as (x, y, z) -> (-y, -z, x) * 0.0254
// (docs/formats/source-model.md, "Units and axes").
smd_to_ivp :: proc(p: [3]f32) -> [3]f64 {
	return {-f64(p.y) * 0.0254, -f64(p.z) * 0.0254, f64(p.x) * 0.0254}
}

@(private)
Ledge :: struct {
	tris:   [dynamic][3]int, // pool indices, wound outward
	lo, hi: [3]f64,
	is_hull: bool,
	at:     int, // offset in the compact surface
}

@(private)
Tree_Node :: struct {
	left, right: int, // node indices; -1 on leaves
	ledge:  int,      // leaf: its ledge; root with a hull: the hull ledge; else -1
	lo, hi: [3]f64,
	at:     int,
}

// compile_collision writes the .phy for one solid: the IVP compact surface
// laid out as studiomdl does (ledges, one shared point pool, the ledge tree)
// followed by the text section. `checksum` is the .mdl's.
compile_collision :: proc(c: Collision, checksum: i32, allocator := context.allocator) -> (out: []u8, stats: Phy_Stats, err: Phy_Error) {
	pool := make([dynamic][3]f64, 0, 256, context.temp_allocator)
	ledges := make([dynamic]Ledge, 0, len(c.pieces) + 1, context.temp_allocator)
	volume := 0.0
	moment1: [3]f64
	for piece in c.pieces {
		pts := make([][3]f64, len(piece), context.temp_allocator)
		for p, i in piece { pts[i] = smd_to_ivp(p) }
		hull, ok := convex_hull(pts, context.temp_allocator)
		if !ok || len(hull) > MAX_LEDGE_TRIANGLES {
			stats.dropped += 1
			continue
		}
		v, centroid := hull_volume(pts, hull)
		if v <= 0 {
			stats.dropped += 1
			continue
		}
		// Pool indices in order of first use, so each piece's points are contiguous.
		remap := make(map[int]int, 16, context.temp_allocator)
		l := Ledge{tris = make([dynamic][3]int, 0, len(hull), context.temp_allocator), lo = max(f64), hi = -max(f64)}
		for t in hull {
			tri: [3]int
			for k in 0..<3 {
				id, seen := remap[t[k]]
				if !seen {
					id = len(pool)
					remap[t[k]] = id
					append(&pool, pts[t[k]])
				}
				tri[k] = id
				for a in 0..<3 {
					l.lo[a] = min(l.lo[a], pts[t[k]][a])
					l.hi[a] = max(l.hi[a], pts[t[k]][a])
				}
			}
			append(&l.tris, tri)
		}
		append(&ledges, l)
		volume += v
		moment1 += centroid * v
	}
	if len(ledges) == 0 {
		return nil, stats, .No_Pieces
	}
	stats.pieces = len(ledges)

	// Several pieces: one more ledge, the convex hull of every point, hung from
	// the tree root (1066 of 1066 measured multi-piece solids have it).
	pieces := len(ledges)
	if pieces > 1 {
		hull, ok := convex_hull(pool[:], context.temp_allocator)
		if !ok || len(hull) > MAX_LEDGE_TRIANGLES {
			hull = box_hull(&pool)
		}
		l := Ledge{tris = make([dynamic][3]int, 0, len(hull), context.temp_allocator), is_hull = true}
		for t in hull { append(&l.tris, t) }
		append(&ledges, l)
		stats.hull_triangles = len(hull)
	}
	if len(pool) > MAX_POOL_POINTS {
		return nil, stats, .Too_Many_Points
	}
	stats.points = len(pool)

	mass_center := moment1 / volume
	inertia := solid_inertia(pool[:], ledges[:pieces], mass_center, volume)
	radius := 0.0
	for p in pool { radius = max(radius, length(p - mass_center)) }

	// Ledge tree over the pieces, median splits on the widest axis.
	nodes := make([dynamic]Tree_Node, 0, 2 * pieces, context.temp_allocator)
	order := make([]int, pieces, context.temp_allocator)
	for i in 0..<pieces { order[i] = i }
	build_tree(&nodes, ledges[:], order)
	if pieces > 1 {
		nodes[0].ledge = pieces // the hull ledge
	}

	// Layout: 48-byte header, ledges (leaf order, hull last), pool, tree.
	at := 48
	leaf_order := make([dynamic]int, 0, pieces, context.temp_allocator)
	for nd in nodes {
		if nd.left < 0 { append(&leaf_order, nd.ledge) }
	}
	if pieces > 1 { append(&leaf_order, pieces) }
	for li in leaf_order {
		ledges[li].at = at
		at += 16 + 16 * len(ledges[li].tris)
	}
	pool_at := at
	at += 16 * len(pool)
	tree_at := at
	for &nd, i in nodes {
		nd.at = tree_at + 28 * i
	}
	byte_size := tree_at + 28 * len(nodes)

	s := make([dynamic]u8, 0, byte_size, context.temp_allocator)
	put_vec(&s, f32v(mass_center))
	put_vec(&s, f32v(inertia))
	put_f32(&s, f32(radius))
	put_u32(&s, u32(byte_size) << 8 | 250) // max_deviation: 250 in 249 of 400 measured files
	put_i32(&s, i32(tree_at))
	put_i32(&s, 0); put_i32(&s, 0)
	append(&s, 'I', 'V', 'P', 'S')

	hull_node_at := nodes[0].at
	for li in leaf_order {
		l := &ledges[li]
		assert(len(s) == l.at)
		write_ledge(&s, l, pool[:], pool_at, hull_node_at)
	}
	for p in pool {
		put_vec(&s, f32v(p))
		put_f32(&s, 0)
	}
	for nd in nodes {
		assert(len(s) == nd.at)
		put_i32(&s, nd.right < 0 ? 0 : i32(nodes[nd.right].at - nd.at))
		put_i32(&s, nd.ledge < 0 ? 0 : i32(ledges[nd.ledge].at - nd.at))
		centre := (nd.lo + nd.hi) * 0.5
		half := (nd.hi - nd.lo) * 0.5
		r := length(half)
		put_vec(&s, f32v(centre))
		put_f32(&s, f32(r))
		for a in 0..<3 {
			// box_sizes: the half extent in 1/250ths of the radius, rounded up
			// (studiomdl rounds up, sometimes one more; one more is safe).
			q := r > 0 ? int(math.ceil(half[a] * 250 / r)) + 1 : 0
			put_u8(&s, u8(clamp(q, 0, 255)))
		}
		put_u8(&s, 0)
	}
	assert(len(s) == byte_size)

	text := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&text, "solid {{\n\"index\" \"0\"\n\"name\" \"%s\"\n\"mass\" \"1.000000\"\n\"surfaceprop\" \"%s\"\n", c.name, c.surfaceprop)
	fmt.sbprintf(&text, "\"damping\" \"0.000000\"\n\"rotdamping\" \"%s\"\n\"inertia\" \"1.000000\"\n", pieces > 1 ? "0.000000" : "1.000000")
	fmt.sbprintf(&text, "\"volume\" \"%.6f\"\n}}\neditparams {{\n\"rootname\" \"\"\n\"totalmass\" \"1.000000\"\n\"concave\" \"1\"\n}}\n", volume / (0.0254 * 0.0254 * 0.0254))

	b := make([dynamic]u8, 0, 16 + 4 + 28 + byte_size + strings.builder_len(text) + 1, allocator)
	put_i32(&b, 16); put_i32(&b, 0); put_i32(&b, 1); put_i32(&b, checksum)
	put_i32(&b, i32(28 + byte_size))
	append(&b, 'V', 'P', 'H', 'Y')
	put_i16(&b, 0x100); put_i16(&b, 0)
	put_i32(&b, i32(byte_size))
	put_f32(&b, 1); put_f32(&b, 1); put_f32(&b, 1) // dragAxisAreas (unused by static props)
	put_i32(&b, 0)                                  // axisMapSize
	append(&b, ..s[:])
	append(&b, ..transmute([]u8)strings.to_string(text))
	put_u8(&b, 0)
	return b[:], stats, .None
}

@(private)
f32v :: proc(v: [3]f64) -> [3]f32 { return {f32(v.x), f32(v.y), f32(v.z)} }

// write_ledge: 16-byte IVP_Compact_Ledge header, then one 16-byte triangle per
// face (its word, three edges). Every edge names the edge running back along
// the same segment, in 4-byte words from itself.
@(private)
write_ledge :: proc(s: ^[dynamic]u8, l: ^Ledge, pool: [][3]f64, pool_at, hull_node_at: int) {
	n := len(l.tris)
	distinct_points := make(map[int]bool, 16, context.temp_allocator)
	owner := make(map[[2]int]int, 3 * n, context.temp_allocator) // directed edge -> word index
	for t, i in l.tris {
		for k in 0..<3 {
			distinct_points[t[k]] = true
			owner[{t[k], t[(k + 1) % 3]}] = i * 4 + 1 + k
		}
	}
	size := 16 + 16 * n + 16 * len(distinct_points)
	put_i32(s, i32(pool_at - l.at))
	put_i32(s, l.is_hull ? i32(hull_node_at - l.at) : 0)
	put_u32(s, u32(size / 16) << 8 | (l.is_hull ? 5 : 4))
	put_i16(s, i16(n))
	put_i16(s, 0)

	normals := make([][3]f64, n, context.temp_allocator)
	for t, i in l.tris {
		normals[i] = normalize(cross64(pool[t[1]] - pool[t[0]], pool[t[2]] - pool[t[0]]))
	}
	for t, i in l.tris {
		// pierce_index: the face looking most the other way (95% of studiomdl's
		// choices on the measured box; IVP's exact rule is not known).
		pierce := 0
		best := 2.0
		for j in 0..<n {
			if j == i { continue }
			if d := dot64(normals[i], normals[j]); d < best {
				best, pierce = d, j
			}
		}
		put_u32(s, u32(i & 0xFFF) | u32(pierce & 0xFFF) << 12)
		for k in 0..<3 {
			self := i * 4 + 1 + k
			back, found := owner[{t[(k + 1) % 3], t[k]}]
			opp := found ? back - self : 0
			put_u32(s, u32(t[k] & 0xFFFF) | (u32(opp) & 0x7FFF) << 16)
		}
	}
}

// hull_volume: signed volume and centroid of a closed, outward-wound hull.
@(private)
hull_volume :: proc(pts: [][3]f64, tris: [][3]int) -> (volume: f64, centroid: [3]f64) {
	o := pts[tris[0][0]]
	for t in tris {
		a, b, c := pts[t[0]] - o, pts[t[1]] - o, pts[t[2]] - o
		v := dot64(a, cross64(b, c)) / 6
		volume += v
		centroid += (a + b + c) * (v / 4)
	}
	if volume != 0 {
		centroid = centroid / volume + o
	}
	return
}

// solid_inertia: the diagonal of the inertia tensor per unit mass about the
// mass centre, for the union of the pieces. studiomdl's values differ (they
// are not the pieces' solid inertia, nor a constant ratio of it); a static
// prop is never simulated, so the engine does not use them.
@(private)
solid_inertia :: proc(pool: [][3]f64, ledges: []Ledge, centre: [3]f64, volume: f64) -> [3]f64 {
	m2: [3]f64 // integrals of x^2, y^2, z^2
	for l in ledges {
		o := pool[l.tris[0][0]] - centre
		for t in l.tris {
			a, b, c := pool[t[0]] - centre, pool[t[1]] - centre, pool[t[2]] - centre
			v := dot64(a - o, cross64(b - o, c - o)) / 6
			for k in 0..<3 {
				s := o[k] + a[k] + b[k] + c[k]
				q := o[k] * o[k] + a[k] * a[k] + b[k] * b[k] + c[k] * c[k]
				m2[k] += v * (s * s + q) / 20
			}
		}
	}
	return {(m2.y + m2.z) / volume, (m2.x + m2.z) / volume, (m2.x + m2.y) / volume}
}

// box_hull: the bounding box as 12 triangles over 8 new pool points, for a
// hull ledge quickhull cannot give within IVP's triangle limit.
@(private)
box_hull :: proc(pool: ^[dynamic][3]f64) -> [][3]int {
	lo, hi := pool[0], pool[0]
	for p in pool {
		for a in 0..<3 {
			lo[a] = min(lo[a], p[a])
			hi[a] = max(hi[a], p[a])
		}
	}
	first := len(pool)
	for i in 0..<8 {
		append(pool, [3]f64{i & 1 != 0 ? hi.x : lo.x, i & 2 != 0 ? hi.y : lo.y, i & 4 != 0 ? hi.z : lo.z})
	}
	corners := pool[first:first + 8]
	tris, _ := convex_hull(corners, context.temp_allocator)
	for &t in tris {
		t += first
	}
	return tris
}

@(private)
build_tree :: proc(nodes: ^[dynamic]Tree_Node, ledges: []Ledge, items: []int) -> int {
	id := len(nodes)
	nd := Tree_Node{left = -1, right = -1, ledge = -1, lo = max(f64), hi = -max(f64)}
	for i in items {
		for a in 0..<3 {
			nd.lo[a] = min(nd.lo[a], ledges[i].lo[a])
			nd.hi[a] = max(nd.hi[a], ledges[i].hi[a])
		}
	}
	append(nodes, nd)
	if len(items) == 1 {
		nodes[id].ledge = items[0]
		return id
	}
	// Split at the median centre along the axis where the centres spread most.
	axis := 0
	spread := -1.0
	for a in 0..<3 {
		mn, mx := max(f64), -max(f64)
		for i in items {
			c := (ledges[i].lo[a] + ledges[i].hi[a]) * 0.5
			mn = min(mn, c)
			mx = max(mx, c)
		}
		if mx - mn > spread {
			spread, axis = mx - mn, a
		}
	}
	Ctx :: struct { ledges: []Ledge, axis: int }
	ctx := Ctx{ledges, axis}
	context.user_ptr = &ctx
	slice.sort_by(items, proc(a, b: int) -> bool {
		c := (^Ctx)(context.user_ptr)
		return c.ledges[a].lo[c.axis] + c.ledges[a].hi[c.axis] < c.ledges[b].lo[c.axis] + c.ledges[b].hi[c.axis]
	})
	half := len(items) / 2
	left := build_tree(nodes, ledges, items[:half])
	right := build_tree(nodes, ledges, items[half:])
	nodes[id].left = left
	nodes[id].right = right
	return id
}
