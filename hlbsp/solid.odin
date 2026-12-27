package hlbsp

import "core:math"
import "../geom"

// Solids from a tree. Every non-empty leaf is the convex region behind the planes on the
// path to it. The compiler cut the mapper's brushes along those planes, so the regions
// are first divided where one side shows two textures, and then joined back wherever two
// of them form a convex solid again.

HIDDEN :: -1

// NEAR is the distance under which two planes, or a point and a plane, are the same.
// The compiler rounds vertices to about that.
NEAR :: 0.02

// THIN is the width under which a region is a rounding leftover.
THIN :: 0.05

Side :: struct {
	plane:   geom.Plane, // outward
	node:    int, // whose plane it is; -1 for the box around the model
	winding: []geom.Vec3,
	texinfo: int, // HIDDEN when no face lies on it
}

Region :: struct {
	contents: int,
	sides:    []Side,
	dead:     bool,
}

Solver :: struct {
	f:         ^File,
	regions:   [dynamic]Region,
	thin:      int,
	divided:   int, // cuts made to separate textures
	joined:    int,
	simplified: int, // hidden sides dropped
	ambiguous: int, // sides that still show more than one texture
}

box :: proc(mins, maxs: geom.Vec3, margin: f64) -> Region {
	sides := make([]Side, 6)
	for axis in 0 ..< 3 {
		n: [3]f64
		n[axis] = 1
		sides[axis * 2] = {{vec(n), geom.component(maxs, axis) + margin}, -1, nil, HIDDEN}
		sides[axis * 2 + 1] = {{geom.neg(vec(n)), margin - geom.component(mins, axis)}, -1, nil, HIDDEN}
	}
	r := Region{sides = sides}
	rebuild(&r)
	return r
}

// rebuild recomputes the polygons from the planes and drops the sides that vanish.
rebuild :: proc(r: ^Region) {
	planes := make([]geom.Plane, len(r.sides))
	for s, i in r.sides {
		planes[i] = s.plane
	}
	bounds := geom.Aabb{{-32768, -32768, -32768}, {32768, 32768, 32768}}
	kept := 0
	for i in 0 ..< len(r.sides) {
		w := geom.brush_face_winding(planes, i, bounds)
		if len(w) < 3 || geom.polygon_area(w[:]) < 1e-6 {
			continue
		}
		r.sides[kept] = r.sides[i]
		r.sides[kept].winding = w[:]
		kept += 1
	}
	r.sides = r.sides[:kept]
}

// split cuts a region; either half is empty when the plane misses it.
split :: proc(r: ^Region, p: geom.Plane, node: int) -> (front, back: Region) {
	EPS :: 1e-4
	inside, outside := false, false
	for s in r.sides {
		for v in s.winding {
			d := geom.plane_distance(p, v)
			outside ||= d > EPS
			inside ||= d < -EPS
		}
	}
	if !outside {
		back = r^
		return
	}
	if !inside {
		front = r^
		return
	}
	half :: proc(r: ^Region, p: geom.Plane, node: int) -> Region {
		sides := make([dynamic]Side, 0, len(r.sides) + 1)
		for s in r.sides {
			w := geom.clip_winding(s.winding, p)
			if len(w) >= 3 && geom.polygon_area(w[:]) > 1e-6 {
				append(&sides, Side{s.plane, s.node, w[:], s.texinfo})
			}
		}
		radius := 0.0
		center := geom.plane_origin(p)
		for s in r.sides {
			for v in s.winding {
				radius = max(radius, geom.length(geom.sub(v, center)))
			}
		}
		cap := geom.base_winding(p, radius * 2 + 64)
		for s in r.sides {
			cap = geom.clip_winding(cap[:], s.plane)
		}
		if len(cap) >= 3 {
			geom.orient_winding(cap[:], p.normal)
			append(&sides, Side{p, node, cap[:], HIDDEN})
		}
		return {contents = r.contents, sides = sides[:]}
	}
	return half(r, geom.plane_flip(p), node), half(r, p, node)
}

// thickness is the smallest extent of the region along its own side normals.
thickness :: proc(r: ^Region) -> f64 {
	least := math.INF_F64
	for s in r.sides {
		deepest := 0.0
		for other in r.sides {
			for v in other.winding {
				deepest = max(deepest, -geom.plane_distance(s.plane, v))
			}
		}
		least = min(least, deepest)
	}
	return len(r.sides) < 4 ? 0 : least
}

add_region :: proc(s: ^Solver, r: Region, contents: int) {
	r := r
	r.contents = contents
	if thickness(&r) < THIN {
		s.thin += 1
		return
	}
	append(&s.regions, r)
}

// walk follows the drawing tree from `at`, a node or, when negative, a leaf.
walk :: proc(s: ^Solver, at: int, r: Region, depth := 0) {
	r := r
	if len(r.sides) == 0 || depth > 2048 {
		return
	}
	if at < 0 {
		if contents := leaf_contents(s.f, -1 - at); contents != CONTENTS_EMPTY {
			add_region(s, r, contents)
		}
		return
	}
	n := node(s.f, at)
	front, back := split(&r, plane(s.f, n.plane), at)
	walk(s, n.children[0], front, depth + 1)
	walk(s, n.children[1], back, depth + 1)
}

// walk_hull is the same over one of the collision trees.
walk_hull :: proc(s: ^Solver, at: int, r: Region, depth := 0) {
	r := r
	if len(r.sides) == 0 || depth > 2048 {
		return
	}
	if at < 0 {
		if at != CONTENTS_EMPTY {
			add_region(s, r, at)
		}
		return
	}
	p, children := clipnode(s.f, at)
	front, back := split(&r, plane(s.f, p), -1)
	walk_hull(s, children[0], front, depth + 1)
	walk_hull(s, children[1], back, depth + 1)
}

Patch_Of_Texture :: struct {
	winding: []geom.Vec3,
	texinfo: int,
	area:    f64,
}

// shown lists the drawn polygons that lie on a side, cut to it.
shown :: proc(s: ^Solver, r: ^Region, side: ^Side) -> [dynamic]Patch_Of_Texture {
	out := make([dynamic]Patch_Of_Texture, 0, 2)
	if side.node < 0 {
		return out
	}
	n := node(s.f, side.node)
	for i in n.first_face ..< n.first_face + n.faces {
		record := face(s.f, i)
		w, normal := winding(s.f, record)
		if geom.dot(normal, side.plane.normal) < 0.9 {
			continue
		}
		for &other in r.sides {
			if &other != side {
				w = geom.clip_winding(w[:], other.plane)
			}
		}
		if len(w) < 3 {
			continue
		}
		if area := geom.polygon_area(w[:]); area > 0.5 {
			append(&out, Patch_Of_Texture{w[:], record.texinfo, area})
		}
	}
	return out
}

// divider picks a plane along an edge of one of the polygons that leaves different
// textures on its two sides, cutting as few polygons as it can.
divider :: proc(side: ^Side, list: []Patch_Of_Texture) -> (best: geom.Plane, ok: bool) {
	best_score := math.INF_F64
	for p in list {
		for a, k in p.winding {
			b := p.winding[(k + 1) % len(p.winding)]
			normal, unit := geom.normalize(geom.cross(geom.sub(b, a), side.plane.normal))
			if !unit {
				continue
			}
			candidate := geom.Plane{normal, geom.dot(normal, a)}
			cuts, front, back := 0, 0.0, 0.0
			front_texture, back_texture := HIDDEN, HIDDEN
			mixed := 0
			for q in list {
				deep, high := 0.0, 0.0
				for v in q.winding {
					d := geom.plane_distance(candidate, v)
					deep = min(deep, d)
					high = max(high, d)
				}
				if high > 0.1 {
					front += q.area
					mixed += front_texture != HIDDEN && front_texture != q.texinfo ? 1 : 0
					front_texture = q.texinfo
				}
				if deep < -0.1 {
					back += q.area
					mixed += back_texture != HIDDEN && back_texture != q.texinfo ? 1 : 0
					back_texture = q.texinfo
				}
				cuts += high > 0.1 && deep < -0.1 ? 1 : 0
			}
			if front == 0 || back == 0 {
				continue
			}
			score := f64(cuts * 4 + mixed) + abs(front - back) / (front + back)
			if score < best_score {
				best_score, best, ok = score, candidate, true
			}
		}
	}
	return
}

// paint gives every side its texture, dividing the region while a side shows two.
paint :: proc(s: ^Solver, r: Region, out: ^[dynamic]Region, depth := 0) {
	r := r
	for &side in r.sides {
		list := shown(s, &r, &side)
		side.texinfo = HIDDEN
		largest := 0.0
		several := false
		for p in list {
			several ||= p.texinfo != list[0].texinfo
			if p.area > largest {
				largest, side.texinfo = p.area, p.texinfo
			}
		}
		if !several {
			continue
		}
		if p, ok := divider(&side, list[:]); ok && depth < 64 {
			front, back := split(&r, p, -1)
			if len(front.sides) >= 4 && len(back.sides) >= 4 && thickness(&front) >= THIN && thickness(&back) >= THIN {
				s.divided += 1
				paint(s, front, out, depth + 1)
				paint(s, back, out, depth + 1)
				return
			}
		}
		s.ambiguous += 1
	}
	append(out, r)
}

same_plane :: proc(a, b: geom.Plane) -> bool {
	return geom.dot(a.normal, b.normal) > 0.999999 && abs(a.dist - b.dist) < NEAR
}

contains :: proc(planes: []Side, skip: int, r: ^Region) -> bool {
	for s, i in planes {
		if i == skip {
			continue
		}
		for other in r.sides {
			for v in other.winding {
				if geom.plane_distance(s.plane, v) > NEAR {
					return false
				}
			}
		}
	}
	return true
}

// join tries to make one region of two that meet at sides i and j. When each lies behind
// every other plane of its neighbour, their union is exactly the intersection of those
// planes.
join :: proc(a, b: ^Region, i, j: int) -> (out: Region, ok: bool) {
	if a.contents != b.contents || !contains(a.sides, i, b) || !contains(b.sides, j, a) {
		return
	}
	sides := make([dynamic]Side, 0, len(a.sides) + len(b.sides))
	for s, k in a.sides {
		if k != i {
			append(&sides, s)
		}
	}
	next_side: for s, k in b.sides {
		if k == j {
			continue
		}
		for &t in sides {
			if !same_plane(s.plane, t.plane) {
				continue
			}
			if s.texinfo != HIDDEN && t.texinfo != HIDDEN && s.texinfo != t.texinfo {
				return
			}
			if t.texinfo == HIDDEN {
				t.texinfo = s.texinfo
				t.node = s.node
			}
			continue next_side
		}
		append(&sides, s)
	}
	out = {contents = a.contents, sides = sides[:]}
	rebuild(&out)
	return out, len(out.sides) >= 4
}

// simplify drops hidden sides that hardly shape the region. Compilers lose solids with
// two almost parallel sides, and behind a hidden side there is more solid anyway.
simplify :: proc(s: ^Solver, r: ^Region) {
	for i := len(r.sides) - 1; i >= 0; i -= 1 {
		side := r.sides[i]
		if side.texinfo != HIDDEN || len(r.sides) <= 4 {
			continue
		}
		allowed := 0.1
		rest := make([dynamic]Side, 0, len(r.sides))
		for other, k in r.sides {
			if k == i {
				continue
			}
			append(&rest, other)
			if geom.dot(other.plane.normal, side.plane.normal) > 0.999 {
				allowed = 0.5
			}
		}
		grown := Region{contents = r.contents, sides = rest[:]}
		rebuild(&grown)
		reach := 0.0
		for other in grown.sides {
			for v in other.winding {
				reach = max(reach, geom.plane_distance(side.plane, v))
			}
		}
		if reach <= allowed && len(grown.sides) >= 4 {
			r^ = grown
			s.simplified += 1
			i = min(i, len(r.sides))
		}
	}
}

Plane_Key :: [4]int

plane_key :: proc(p: geom.Plane) -> Plane_Key {
	return {int(math.round(p.normal.x * 512)), int(math.round(p.normal.y * 512)), int(math.round(p.normal.z * 512)), int(math.round(p.dist))}
}

join_all :: proc(s: ^Solver) {
	// Regions by the plane of each side, so neighbours are found without comparing all.
	table := make(map[Plane_Key][dynamic]int)
	enter :: proc(table: ^map[Plane_Key][dynamic]int, r: ^Region, number: int) {
		for side in r.sides {
			key := plane_key(side.plane)
			if key not_in table {
				table[key] = make([dynamic]int, 0, 4)
			}
			append(&table[key], number)
		}
	}
	for &r, i in s.regions {
		enter(&table, &r, i)
	}
	for i := 0; i < len(s.regions); i += 1 {
		if s.regions[i].dead {
			continue
		}
		search: for k in 0 ..< len(s.regions[i].sides) {
			side := s.regions[i].sides[k]
			key := plane_key(geom.plane_flip(side.plane))
			for shift in -1 ..= 1 {
				near := key
				near[3] += shift
				for number in table[near] {
					if number == i || s.regions[number].dead {
						continue
					}
					other := &s.regions[number]
					for t, j in other.sides {
						if !same_plane(t.plane, geom.plane_flip(side.plane)) {
							continue
						}
						if merged, ok := join(&s.regions[i], other, k, j); ok {
							s.regions[i].dead = true
							other.dead = true
							append(&s.regions, merged)
							enter(&table, &merged, len(s.regions) - 1)
							s.joined += 1
							break search
						}
					}
				}
			}
		}
	}
}

// MARGIN: solid ground around the world goes on for ever; this much of it closes the map.
MARGIN :: 16

reached :: proc(m: Model, reach: []geom.Vec3) -> (low, high: geom.Vec3) {
	low, high = m.mins, m.maxs
	for p in reach {
		low = {min(low.x, p.x), min(low.y, p.y), min(low.z, p.z)}
		high = {max(high.x, p.x), max(high.y, p.y), max(high.z, p.z)}
	}
	return
}

// shell is six slabs around everything solve returns for the world. In some maps air
// reaches the edge of the box, and vbsp can lose a solid; either opens the map.
shell :: proc(m: Model, reach: []geom.Vec3) -> (slabs: [6]Region) {
	low, high := reached(m, reach)
	for &slab, i in slabs {
		a := [3]f64{low.x - MARGIN * 2, low.y - MARGIN * 2, low.z - MARGIN * 2}
		b := [3]f64{high.x + MARGIN * 2, high.y + MARGIN * 2, high.z + MARGIN * 2}
		if i % 2 == 0 {
			b[i / 2] = a[i / 2] + MARGIN
		} else {
			a[i / 2] = b[i / 2] - MARGIN
		}
		slab = box(vec(a), vec(b), 0)
		slab.contents = CONTENTS_SOLID
	}
	return
}

// solve returns the solids of a model.
// `reach` lists points the box must hold too: an entity in the solid ground outside the
// map's box would otherwise stand in the open.
solve :: proc(f: ^File, number: int, reach: []geom.Vec3 = nil) -> Solver {
	m := model(f, number)
	s := Solver{f = f}
	low, high := reached(m, reach)
	walk(&s, m.root, box(low, high, MARGIN))
	painted := make([dynamic]Region, 0, len(s.regions))
	for r in s.regions {
		paint(&s, r, &painted)
	}
	s.regions = painted
	join_all(&s)
	kept := 0
	for &r in s.regions {
		if !r.dead {
			simplify(&s, &r)
			s.regions[kept] = r
			kept += 1
		}
	}
	resize(&s.regions, kept)
	return s
}

// HULL_HALF is half the box of hull 1, a standing player. Its middle is the origin.
HULL_HALF := geom.Vec3{16, 16, 36}

// solve_hull rebuilds a model nobody draws from its collision tree, whose planes the
// compiler moved out by the box of a standing player.
solve_hull :: proc(f: ^File, number: int) -> Solver {
	m := model(f, number)
	s := Solver{f = f}
	root := m.clip_roots[0]
	if root < 0 || root >= count(f, .Clipnodes) {
		return s
	}
	walk_hull(&s, root, box(m.mins, m.maxs, 128))
	join_all(&s)
	kept := 0
	for &r in s.regions {
		if r.dead {
			continue
		}
		for &side in r.sides {
			n := side.plane.normal
			side.plane.dist -= abs(n.x) * HULL_HALF.x + abs(n.y) * HULL_HALF.y + abs(n.z) * HULL_HALF.z
		}
		rebuild(&r)
		if thickness(&r) < THIN {
			s.thin += 1
			continue
		}
		s.regions[kept] = r
		kept += 1
	}
	resize(&s.regions, kept)
	return s
}
