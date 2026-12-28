package hlbsp

import "core:mem/virtual"
import "../geom"

// Comparison checks the rebuilt solids against the tree they come from.
Comparison :: struct {
	points:         int, // places looked up in both
	wrong_points:   int,
	textures:       int, // drawn faces with something solid or liquid behind
	wrong_textures: int,
	largest:        int, // most solids in one model
	solids:         int,
}

contents_at :: proc(f: ^File, root: int, p: geom.Vec3) -> int {
	at := root
	for at >= 0 {
		n := node(f, at)
		at = n.children[geom.plane_distance(plane(f, n.plane), p) > 0 ? 0 : 1]
	}
	return leaf_contents(f, -1 - at)
}

Placed :: struct {
	bounds: geom.Aabb,
	region: Region,
}

holds :: proc(r: ^Placed, p: geom.Vec3, slack: f64) -> bool {
	b := r.bounds
	if p.x < b.min.x - slack || p.y < b.min.y - slack || p.z < b.min.z - slack || p.x > b.max.x + slack || p.y > b.max.y + slack || p.z > b.max.z + slack {
		return false
	}
	for s in r.region.sides {
		if geom.plane_distance(s.plane, p) > slack {
			return false
		}
	}
	return true
}

compare :: proc(data: []u8) -> (c: Comparison) {
	f, reason := open(data)
	if reason != "" {
		return
	}
	for number in 0 ..< count(&f, .Models) {
		arena: virtual.Arena
		if virtual.arena_init_growing(&arena) != nil {
			return
		}
		defer virtual.arena_destroy(&arena)
		context.allocator = virtual.arena_allocator(&arena)
		compare_model(&f, number, &c)
	}
	return
}

compare_model :: proc(f: ^File, number: int, c: ^Comparison) {
	m := model(f, number)
	s := solve(f, number)
	c.solids += len(s.regions)
	c.largest = max(c.largest, len(s.regions))
	placed := make([]Placed, len(s.regions))
	for r, i in s.regions {
		corners := make([dynamic]geom.Vec3)
		for side in r.sides {
			append(&corners, ..side.winding)
		}
		placed[i] = {geom.aabb_from_points(corners[:]), r}
	}
	probe :: proc(f: ^File, root: int, placed: []Placed, c: ^Comparison, p: geom.Vec3) {
		c.points += 1
		expected := contents_at(f, root, p)
		for &r in placed {
			if holds(&r, p, 0) {
				c.wrong_points += r.region.contents != expected ? 1 : 0
				return
			}
		}
		c.wrong_points += expected != CONTENTS_EMPTY ? 1 : 0
	}
	for i in m.first_face ..< m.first_face + m.faces {
		record := face(f, i)
		w, normal := winding(f, record)
		middle: geom.Vec3
		for v in w {
			middle = geom.add(middle, geom.div(v, f64(len(w))))
		}
		behind := geom.sub(middle, geom.mul(normal, 0.5))
		probe(f, m.root, placed, c, behind)
		probe(f, m.root, placed, c, geom.add(middle, geom.mul(normal, 0.5)))
		if contents_at(f, m.root, behind) == CONTENTS_EMPTY {
			continue
		}
		c.textures += 1
		found := false
		search: for &r in placed {
			if !holds(&r, middle, 0.1) {
				continue
			}
			for side in r.region.sides {
				if side.texinfo == record.texinfo && geom.dot(side.plane.normal, normal) > 0.999 && abs(geom.plane_distance(side.plane, middle)) < 0.1 {
					found = true
					break search
				}
			}
		}
		c.wrong_textures += found ? 0 : 1
	}
	// A regular scatter over the whole box, off the integer planes maps are built on.
	STEPS :: 14
	size := geom.sub(m.maxs, m.mins)
	if number > 0 {
		return
	}
	for i in 0 ..< STEPS * STEPS * STEPS {
		t := [3]f64{f64(i % STEPS), f64(i / STEPS % STEPS), f64(i / STEPS / STEPS)}
		t = (t + 0.4137) / STEPS
		probe(f, m.root, placed, c, geom.add(m.mins, geom.Vec3{size.x * t.x, size.y * t.y, size.z * t.z}))
	}
}
