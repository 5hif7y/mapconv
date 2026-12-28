package drawn

import "core:math"
import "../geom"
import "../ir"

// Sides finds the brush sides on a plane, to tell which drawn triangles the brushes
// already account for.
Sides :: map[[4]int][dynamic]Side

Side :: struct {
	brush, face: int,
}

sides_destroy :: proc(s: ^Sides) {
	for _, list in s {
		delete(list)
	}
	delete(s^)
}

@(private = "file")
plane_key :: proc(p: geom.Plane) -> [4]int {
	return {int(math.round(p.normal.x * 20)), int(math.round(p.normal.y * 20)), int(math.round(p.normal.z * 20)), int(math.round(p.dist))}
}

add_sides :: proc(s: ^Sides, doc: ^ir.Document, brush: int) {
	for face, i in doc.brushes[brush].faces {
		key := plane_key(face.plane)
		if key not_in s {
			s[key] = make([dynamic]Side, 0, 2)
		}
		append(&s[key], Side{brush, i})
	}
}

// on_side: the middle of the triangle lies on a brush side that looks the same way.
on_side :: proc(s: ^Sides, doc: ^ir.Document, p: [3]geom.Vec3, normal: geom.Vec3) -> bool {
	middle := geom.div(geom.add(geom.add(p[0], p[1]), p[2]), 3)
	base := plane_key({normal, geom.dot(normal, middle)})
	for shift in 0 ..< 81 {
		key := base + {shift % 3 - 1, shift / 3 % 3 - 1, shift / 9 % 3 - 1, shift / 27 - 1}
		for side in s[key] {
			face := &doc.brushes[side.brush].faces[side.face]
			if geom.dot(face.plane.normal, normal) > 0.999 && abs(geom.plane_distance(face.plane, middle)) < 0.25 && inside(face, middle) {
				return true
			}
		}
	}
	return false
}
