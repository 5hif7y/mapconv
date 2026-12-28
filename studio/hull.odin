package studio

import "core:math"

// convex_hull returns the triangles of the convex hull of `points`, each
// wound counter-clockwise seen from outside (right-hand normal outward), as
// indices into `points`. Points closer than `eps` to a face count as on it, so
// coplanar input yields a triangulated face rather than slivers. ok is false
// when the points span no volume (fewer than four points off a common plane).
convex_hull :: proc(points: [][3]f64, allocator := context.allocator) -> (tris: [][3]int, ok: bool) {
	// Nearly coplanar points can leave quickhull with a surface that is not
	// closed (a directed edge used twice; seen on 3 of 544 compound04 hulls
	// at 1e-7). Each result is checked, and a looser tolerance retried.
	for tolerance in ([4]f64{1e-7, 1e-6, 1e-5, 1e-4}) {
		tris, ok = quickhull(points, tolerance, allocator)
		if !ok {
			return
		}
		if is_closed(tris) {
			return
		}
		delete(tris, allocator)
	}
	return nil, false
}

// is_closed: every directed edge appears once and so does its reverse.
is_closed :: proc(tris: [][3]int) -> bool {
	edges := make(map[[2]int]bool, 3 * len(tris), context.temp_allocator)
	for t in tris {
		for k in 0..<3 {
			e := [2]int{t[k], t[(k + 1) % 3]}
			if e in edges { return false }
			edges[e] = true
		}
	}
	for e in edges {
		back := [2]int{e[1], e[0]}
		if back not_in edges { return false }
	}
	return true
}

@(private)
quickhull :: proc(points: [][3]f64, tolerance: f64, allocator := context.allocator) -> (tris: [][3]int, ok: bool) {
	n := len(points)
	if n < 4 {
		return nil, false
	}
	lo, hi := points[0], points[0]
	for p in points {
		for a in 0..<3 {
			lo[a] = min(lo[a], p[a])
			hi[a] = max(hi[a], p[a])
		}
	}
	extent := max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
	if extent <= 0 {
		return nil, false
	}
	eps := extent * tolerance

	// Initial tetrahedron: the two points farthest apart along an axis, the
	// point farthest from their line, the point farthest from their plane.
	i0, i1 := 0, 0
	best := -1.0
	for a in 0..<3 {
		mn, mx := 0, 0
		for p, i in points {
			if p[a] < points[mn][a] { mn = i }
			if p[a] > points[mx][a] { mx = i }
		}
		if d := length(points[mx] - points[mn]); d > best {
			best, i0, i1 = d, mn, mx
		}
	}
	if best <= eps {
		return nil, false
	}
	dir := (points[i1] - points[i0]) / best
	i2, i3 := -1, -1
	best = eps
	for p, i in points {
		v := p - points[i0]
		if d := length(v - dir * dot64(v, dir)); d > best {
			best, i2 = d, i
		}
	}
	if i2 < 0 {
		return nil, false
	}
	nrm := normalize(cross64(points[i1] - points[i0], points[i2] - points[i0]))
	best = eps
	for p, i in points {
		if d := abs(dot64(p - points[i0], nrm)); d > best {
			best, i3 = d, i
		}
	}
	if i3 < 0 {
		return nil, false
	}

	faces := make([dynamic]Hull_Face, 0, 64, context.temp_allocator)
	edges := make(map[[2]int]int, 64, context.temp_allocator) // directed edge -> face
	add_face :: proc(faces: ^[dynamic]Hull_Face, edges: ^map[[2]int]int, points: [][3]f64, a, b, c: int) -> int {
		nn := normalize(cross64(points[b] - points[a], points[c] - points[a]))
		f := Hull_Face{v = {a, b, c}, normal = nn, offset = dot64(nn, points[a]), alive = true,
		               outside = make([dynamic]int, 0, 0, context.temp_allocator)}
		append(faces, f)
		id := len(faces) - 1
		edges[{a, b}] = id
		edges[{b, c}] = id
		edges[{c, a}] = id
		return id
	}
	// Orient the tetrahedron so every face looks away from the fourth point.
	if dot64(points[i3] - points[i0], nrm) > 0 {
		i1, i2 = i2, i1
	}
	add_face(&faces, &edges, points, i0, i1, i2)
	add_face(&faces, &edges, points, i0, i3, i1)
	add_face(&faces, &edges, points, i1, i3, i2)
	add_face(&faces, &edges, points, i2, i3, i0)

	for p, i in points {
		if i == i0 || i == i1 || i == i2 || i == i3 { continue }
		assign_outside(faces[:], i, p, eps)
	}

	visible := make([dynamic]int, 0, 16, context.temp_allocator)
	stack := make([dynamic]int, 0, 16, context.temp_allocator)
	horizon := make([dynamic][2]int, 0, 16, context.temp_allocator)
	orphans := make([dynamic]int, 0, 16, context.temp_allocator)
	mark := make(map[int]bool, 16, context.temp_allocator)
	for iteration := 0; ; iteration += 1 {
		// A face with points outside it, and its farthest point.
		f := -1
		for face, i in faces {
			if face.alive && len(face.outside) > 0 {
				f = i
				break
			}
		}
		if f < 0 { break }
		if iteration > 4 * n + 64 {
			return nil, false // numerical trouble; never seen, but never loop forever
		}
		eye := -1
		far := -1.0
		for i in faces[f].outside {
			if d := dot64(faces[f].normal, points[i]) - faces[f].offset; d > far {
				far, eye = d, i
			}
		}
		// Faces the eye point sees, flood-filled from f across shared edges.
		clear(&visible)
		clear(&stack)
		clear(&mark)
		append(&stack, f)
		mark[f] = true
		for len(stack) > 0 {
			cur := pop(&stack)
			append(&visible, cur)
			v := faces[cur].v
			for k in 0..<3 {
				nb, found := edges[{v[(k + 1) % 3], v[k]}]
				if !found || mark[nb] || !faces[nb].alive { continue }
				if dot64(faces[nb].normal, points[eye]) - faces[nb].offset > eps {
					mark[nb] = true
					append(&stack, nb)
				}
			}
		}
		// Horizon: edges of visible faces whose neighbour is not visible.
		clear(&horizon)
		for vf in visible {
			v := faces[vf].v
			for k in 0..<3 {
				a, b := v[k], v[(k + 1) % 3]
				nb, found := edges[{b, a}]
				if !found || !mark[nb] {
					append(&horizon, [2]int{a, b})
				}
			}
		}
		clear(&orphans)
		for vf in visible {
			faces[vf].alive = false
			for i in faces[vf].outside {
				if i != eye { append(&orphans, i) }
			}
			clear(&faces[vf].outside)
			v := faces[vf].v
			for k in 0..<3 {
				key := [2]int{v[k], v[(k + 1) % 3]}
				if edges[key] == vf { delete_key(&edges, key) }
			}
		}
		first_new := len(faces)
		for e in horizon {
			add_face(&faces, &edges, points, e[0], e[1], eye)
		}
		for i in orphans {
			assign_outside(faces[first_new:], i, points[i], eps)
		}
	}

	out := make([dynamic][3]int, 0, len(faces), allocator)
	for face in faces {
		if face.alive {
			append(&out, face.v)
		}
	}
	if len(out) < 4 {
		delete(out)
		return nil, false
	}
	return out[:], true
}

@(private)
Hull_Face :: struct {
	v:       [3]int,
	normal:  [3]f64,
	offset:  f64,
	outside: [dynamic]int,
	alive:   bool,
}

@(private)
assign_outside :: proc(faces: []Hull_Face, i: int, p: [3]f64, eps: f64) {
	for &face in faces {
		if face.alive && dot64(face.normal, p) - face.offset > eps {
			append(&face.outside, i)
			return
		}
	}
}

@(private)
dot64 :: proc(a, b: [3]f64) -> f64 { return a.x * b.x + a.y * b.y + a.z * b.z }

@(private)
cross64 :: proc(a, b: [3]f64) -> [3]f64 {
	return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}
}

@(private)
length :: proc(v: [3]f64) -> f64 { return math.sqrt(dot64(v, v)) }

@(private)
normalize :: proc(v: [3]f64) -> [3]f64 {
	l := length(v)
	return l > 0 ? v / l : v
}
