package convert

import "core:fmt"
import "core:math"
import "core:slice"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"

// Source holds 8192 brushes and 65536 sides and planes, counting the bevels vbsp adds to
// every slanted edge. Larger maps keep their big solids and hand the small ones to models,
// which draw the same faces and collide with the same convex shape.

BRUSH_BUDGET :: 7600
SIDE_BUDGET :: 60000
// vbsp keeps up to a quarter more planes than stored_planes counts: 48000 became 59810 in one map.
PLANE_BUDGET :: 44000

Plane_Key :: [4]int

// Table counts how many brushes use each plane: vbsp stores one once, with its opposite.
Table :: struct {
	uses:          map[Plane_Key]int,
	sides, count:  int,
}

plane_key :: proc(p: geom.Plane) -> Plane_Key {
	q := p
	n := p.normal
	// A plane and its opposite share the key.
	if n.x < -1e-6 || abs(n.x) <= 1e-6 && (n.y < -1e-6 || abs(n.y) <= 1e-6 && n.z < 0) {
		q = geom.plane_flip(p)
	}
	return {int(math.round(q.normal.x * 100000)), int(math.round(q.normal.y * 100000)), int(math.round(q.normal.z * 100000)), int(math.round(q.dist * 100))}
}

enter :: proc(t: ^Table, b: ^ir.Brush, sign: int) {
	planes, sides := stored_planes(b)
	t.sides += sides * sign
	t.count += sign
	for p in planes {
		key := plane_key(p)
		t.uses[key] += sign
		if t.uses[key] <= 0 {
			delete_key(&t.uses, key)
		}
	}
}

// stored_planes is what vbsp keeps of a brush. To trace boxes against a slanted solid it
// adds the six sides of its bounds, and for each slanted edge a plane through it along
// each axis, whenever the whole solid stays behind.
stored_planes :: proc(b: ^ir.Brush) -> (added: [dynamic]geom.Plane, sides: int) {
	AXES := [3]geom.Vec3{geom.VEC3_X, geom.VEC3_Y, geom.VEC3_Z}
	slanted := 0
	points := make([dynamic]geom.Vec3, 0, 32, context.temp_allocator)
	for &face in b.faces {
		n := face.plane.normal
		slanted += max(abs(n.x), abs(n.y), abs(n.z)) < 0.99999 ? 1 : 0
		append(&points, ..face.winding[:])
	}
	added = make([dynamic]geom.Plane, 0, 32, context.temp_allocator)
	for &face in b.faces {
		append(&added, face.plane)
	}
	if slanted == 0 {
		return added, len(added)
	}
	bounds := geom.aabb_from_points(points[:])
	for axis in AXES {
		append(&added, geom.Plane{axis, geom.dot(axis, bounds.max)}, geom.Plane{geom.neg(axis), -geom.dot(axis, bounds.min)})
	}
	for &face in b.faces {
		for p, i in face.winding {
			edge, ok := geom.normalize(geom.sub(p, face.winding[(i + 1) % len(face.winding)]))
			if !ok || max(abs(edge.x), abs(edge.y), abs(edge.z)) > 0.99999 {
				continue
			}
			for axis in AXES {
				for sign in ([2]f64{-1, 1}) {
					across := geom.cross(edge, geom.mul(axis, sign))
					if geom.length(across) < 0.5 {
						continue
					}
					normal, _ := geom.normalize(across)
					plane := geom.Plane{normal, geom.dot(normal, p)}
					behind := true
					for q in points {
						if geom.plane_distance(plane, q) > 0.1 {
							behind = false
							break
						}
					}
					if !behind {
						continue
					}
					known := false
					for other in added {
						known ||= geom.dot(other.normal, normal) > 0.99999 && abs(other.dist - plane.dist) < 0.01
					}
					if !known {
						append(&added, plane)
					}
				}
			}
		}
	}
	return added, len(added)
}

// spare_brushes picks the world brushes that go to models, smallest first and detail
// before structure, and takes them out of the world.
spare_brushes :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) -> (out: []int, structural: int) {
	table: Table
	defer delete(table.uses)
	for i in doc.world.brushes {
		enter(&table, &doc.brushes[i], 1)
	}
	for e in doc.entities {
		for i in e.brushes {
			enter(&table, &doc.brushes[i], 1)
		}
	}
	// Every curve becomes displacements, each on a slanted brush of its own.
	displacements := displacement_count(doc, 1)
	table.count += displacements
	table.sides += displacements * 25
	over :: proc(t: ^Table, displacements: int) -> bool {
		return t.count > BRUSH_BUDGET || t.sides > SIDE_BUDGET || len(t.uses) * 2 + displacements * 40 > PLANE_BUDGET
	}
	if !over(&table, displacements) {
		return
	}
	Candidate :: struct {
		brush: int,
		rank:  int, // 0 detail, 1 small structure, 2 the rest, 3 invisible walls
		size:  f64,
	}
	list := make([dynamic]Candidate, 0, len(doc.world.brushes))
	defer delete(list)
	next_brush: for i in doc.world.brushes {
		b := &doc.brushes[i]
		clip := false
		low, high := geom.Vec3{1e9, 1e9, 1e9}, geom.Vec3{-1e9, -1e9, -1e9}
		for &face in b.faces {
			// A model cannot be water, sky or an empty volume.
			switch {
			case face.grid != nil:
				continue next_brush
			case face.material == "TOOLS/TOOLSPLAYERCLIP", face.material == "TOOLS/TOOLSCLIP", face.material == "TOOLS/TOOLSBLOCKBULLETS":
				clip = true
			case strings.has_prefix(face.material, "TOOLS/") && face.material != "TOOLS/TOOLSNODRAW":
				continue next_brush
			}
			for p in face.winding {
				low = {min(low.x, p.x), min(low.y, p.y), min(low.z, p.z)}
				high = {max(high.x, p.x), max(high.y, p.y), max(high.z, p.z)}
			}
		}
		if _, special := ir.find_property(b.props[:], "map.contents"); special && !clip && !plain_contents(b) {
			continue
		}
		size := geom.sub(high, low)
		longest := max(size.x, size.y, size.z)
		// A large structural solid may be what closes the map: those go last.
		append(&list, Candidate{i, clip ? 3 : b.detail ? 0 : longest <= 256 ? 1 : 2, longest})
	}
	slice.sort_by(list[:], proc(a, b: Candidate) -> bool {
		if a.rank != b.rank {
			return a.rank < b.rank
		}
		return a.size != b.size ? a.size < b.size : a.brush < b.brush
	})
	taken := make(map[int]bool)
	defer delete(taken)
	picked := make([dynamic]int, 0, 1024)
	walls := 0
	for c in list {
		if !over(&table, displacements) {
			break
		}
		enter(&table, &doc.brushes[c.brush], -1)
		structural += c.rank == 1 || c.rank == 2 ? 1 : 0
		walls += c.rank == 3 ? 1 : 0
		taken[c.brush] = true
		append(&picked, c.brush)
	}
	kept := 0
	for i in doc.world.brushes {
		if !taken[i] {
			doc.world.brushes[kept] = i
			kept += 1
		}
	}
	resize(&doc.world.brushes, kept)
	diag.warn(dg, "convert.brushes-to-models", fmt.aprintf("the map has more solids than Source holds: %d small ones became models, %d of them structural; models are lit by vertex and have no lightmap", len(picked), structural))
	if walls > 0 {
		diag.warn(dg, "convert.clips-to-models", fmt.aprintf("%d of them are invisible walls for players or for shots; as models they stop both", walls))
	}
	if over(&table, displacements) {
		diag.warn(dg, "convert.over-limits", fmt.aprintf("still about %d solids, %d sides and %d planes; vbsp may refuse the map", table.count, table.sides, len(table.uses) * 2 + displacements * 40))
	}
	return picked[:], structural
}

// plain_contents: solid or glass-free matter in the id Tech 3 family, solid in GoldSrc.
plain_contents :: proc(b: ^ir.Brush) -> bool {
	contents, _ := ir.property_f64(b.props[:], "map.contents")
	return contents >= 0 && u32(i64(contents)) & 1 != 0
}
