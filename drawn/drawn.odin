// Package drawn gives brush sides their texture back. A compiled map keeps the mapping in
// the vertices of what it draws, apart from the solids; a side takes the one of the
// polygon that lies on it.
package drawn

import "core:math"
import "../geom"
import "../ir"

// Mapping is how one drawn polygon lays its texture, solved from its vertices.
Mapping :: struct {
	uv:     ir.TexProjection,
	center: geom.Vec3, // a point inside the polygon, to match it with a side
	plane:  geom.Plane,
	area:   f64,
	tag:    int, // whatever the caller wants to know of the polygon later
}

Mapping_Key :: struct {
	material: int,
	normal: [3]int,
	dist:   int,
}

Corner :: struct {
	position: geom.Vec3,
	normal:   geom.Vec3,
	st:       [2]f64,
}

Mapper :: struct {
	table: map[Mapping_Key][dynamic]Mapping,
	bent:  int, // polygons whose texture is not affine
}

reset :: proc(m: ^Mapper) {
	for _, list in m.table {
		delete(list)
	}
	clear(&m.table)
}

destroy :: proc(m: ^Mapper) {
	reset(m)
	delete(m.table)
}

key_of :: proc(material: int, p: geom.Plane) -> Mapping_Key {
	q :: proc(v, step: f64) -> int {
		return int(math.round(v / step))
	}
	return {material, {q(p.normal.x, 0.05), q(p.normal.y, 0.05), q(p.normal.z, 0.05)}, q(p.dist, 1)}
}

// add solves the texture projection of a flat polygon. Three corners give it; the others
// say whether the texture really is flat on the polygon. False when it has no area.
add :: proc(m: ^Mapper, material: int, corners: []Corner, indices: []int, tag := 0) -> bool {
	best: [3]int
	best_area := 0.0
	for k := 0; k + 2 < len(indices); k += 3 {
		p0 := corners[indices[k]].position
		area := geom.length(geom.cross(geom.sub(corners[indices[k + 1]].position, p0), geom.sub(corners[indices[k + 2]].position, p0)))
		if area > best_area {
			best_area, best = area, {indices[k], indices[k + 1], indices[k + 2]}
		}
	}
	if best_area < 1e-4 {
		return false
	}
	v0, v1, v2 := corners[best[0]], corners[best[1]], corners[best[2]]
	p0, p1, p2 := v0.position, v1.position, v2.position
	normal, _ := geom.normalize(geom.cross(geom.sub(p1, p0), geom.sub(p2, p0)))
	if geom.dot(normal, v0.normal) < 0 {
		normal = geom.neg(normal)
	}
	gradient :: proc(e1, e2: geom.Vec3, d1, d2: f64) -> geom.Vec3 {
		n := geom.cross(e1, e2)
		return geom.div(geom.add(geom.mul(geom.cross(e2, n), d1), geom.mul(geom.cross(n, e1), d2)), geom.length_sq(n))
	}
	e1, e2 := geom.sub(p1, p0), geom.sub(p2, p0)
	u := gradient(e1, e2, v1.st[0] - v0.st[0], v2.st[0] - v0.st[0])
	v := gradient(e1, e2, v1.st[1] - v0.st[1], v2.st[1] - v0.st[1])
	mapping := Mapping {
		uv = {
			u = u, v = v,
			u_offset = v0.st[0] - geom.dot(u, p0),
			v_offset = v0.st[1] - geom.dot(v, p0),
			u_scale = 1, v_scale = 1,
			normalized = true,
		},
		center = geom.div(geom.add(geom.add(p0, p1), p2), 3),
		plane = {normal, geom.dot(normal, p0)},
		area = best_area,
		tag = tag,
	}
	for c in corners {
		su, sv := ir.texel_at(mapping.uv, c.position)
		if abs(su - c.st[0]) > 0.02 || abs(sv - c.st[1]) > 0.02 {
			m.bent += 1
			break
		}
	}
	key := key_of(material, mapping.plane)
	if key not_in m.table {
		m.table[key] = make([dynamic]Mapping, 0, 2)
	}
	append(&m.table[key], mapping)
	return true
}

// find looks for a drawn polygon with the side's material and plane whose centre
// lies on the side. Rounding can put it in a neighbouring bucket.
find :: proc(mapper: ^Mapper, material: int, face: ^ir.Face) -> ^Mapping {
	base := key_of(material, face.plane)
	best: ^Mapping
	for dn in 0 ..< 27 {
		for dd in -1 ..= 1 {
			key := base
			key.normal += {dn % 3 - 1, dn / 3 % 3 - 1, dn / 9 - 1}
			key.dist += dd
			list, ok := &mapper.table[key]
			if !ok {
				continue
			}
			for &m in list {
				if geom.dot(m.plane.normal, face.plane.normal) < 0.999 || abs(geom.plane_distance(face.plane, m.center)) > 0.5 {
					continue
				}
				if inside(face, m.center) && (best == nil || m.area > best.area) {
					best = &m
				}
			}
		}
	}
	return best
}

inside :: proc(face: ^ir.Face, p: geom.Vec3) -> bool {
	n := len(face.winding)
	for i in 0 ..< n {
		a, b := face.winding[i], face.winding[(i + 1) % n]
		edge := geom.sub(b, a)
		length := geom.length(edge)
		if length > 1e-6 && geom.dot(geom.cross(edge, geom.sub(p, a)), face.plane.normal) / length < -0.25 {
			return false
		}
	}
	return n >= 3
}

// SLIVER_WIDTH separates faces from edge bevels. A bevel touches its brush along an edge,
// and rounding leaves it a polygon hundredths of a unit wide; in the one map with its
// source at hand, 2575 of the 2618 sides the source does not have are narrower.
SLIVER_WIDTH :: 0.2

// width is roughly the shorter side of a long polygon: twice the area over the length.
width :: proc(w: []geom.Vec3) -> f64 {
	if len(w) < 3 {
		return 0
	}
	perimeter := 0.0
	for p, i in w {
		perimeter += geom.length(geom.sub(w[(i + 1) % len(w)], p))
	}
	return perimeter == 0 ? 0 : 4 * geom.polygon_area(w) / perimeter
}
