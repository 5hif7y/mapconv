package convert

import "core:fmt"
import "core:math"
import "../diag"
import "../geom"
import "../ir"

// Unreal keeps a brush as a list of polygons, so it can be concave: a whole building may be
// one. Every other format here describes a solid by its planes alone and needs it convex.
// The polygons themselves divide it: each one splits space, and what ends up behind the
// last polygon of its branch is inside.

CONCAVE_TOLERANCE :: 1.0
// Below this distance a corner counts as lying on a plane.
SPLIT_EPSILON :: 0.01
// How many polygons are tried as the next cut.
SPLIT_CANDIDATES :: 24

@(private = "file")
Piece :: struct {
	winding: []geom.Vec3,
	face:    int,
}

is_concave :: proc(b: ^ir.Brush) -> bool {
	for &face in b.faces {
		if face.winding_source != .Authored || len(face.winding) < 3 {
			return false
		}
	}
	for &face in b.faces {
		for v in face.winding {
			for &other in b.faces {
				if geom.plane_distance(other.plane, v) > CONCAVE_TOLERANCE {
					return true
				}
			}
		}
	}
	return false
}

// polygon_volume is the volume a closed set of polygons encloses.
@(private = "file")
polygon_volume :: proc(b: ^ir.Brush) -> f64 {
	volume := 0.0
	if len(b.faces) == 0 || len(b.faces[0].winding) == 0 {
		return 0
	}
	apex := b.faces[0].winding[0]
	for &face in b.faces {
		if len(face.winding) >= 3 {
			volume += geom.polygon_area(face.winding[:]) * geom.plane_distance(face.plane, apex)
		}
	}
	return -volume / 3
}

@(private = "file")
split_piece :: proc(p: Piece, plane: geom.Plane) -> (front, back: Piece) {
	low, high := 0.0, 0.0
	for v in p.winding {
		d := geom.plane_distance(plane, v)
		low, high = min(low, d), max(high, d)
	}
	if high <= SPLIT_EPSILON {
		return {}, p
	}
	if low >= -SPLIT_EPSILON {
		return p, {}
	}
	flipped := geom.Plane{geom.neg(plane.normal), -plane.dist}
	a, b := geom.clip_winding(p.winding, flipped), geom.clip_winding(p.winding, plane)
	front, back = Piece{a[:], p.face}, Piece{b[:], p.face}
	// Slivers would only divide the solid again.
	if geom.polygon_area(front.winding) < SPLIT_EPSILON {
		front = {}
	}
	if geom.polygon_area(back.winding) < SPLIT_EPSILON {
		back = {}
	}
	return
}

@(private = "file")
on_plane :: proc(p: Piece, plane: geom.Plane) -> bool {
	for v in p.winding {
		if abs(geom.plane_distance(plane, v)) > SPLIT_EPSILON {
			return false
		}
	}
	return true
}

@(private = "file")
best_cut :: proc(b: ^ir.Brush, pieces: []Piece) -> int {
	best, best_cost := 0, max(int)
	step := max(len(pieces) / SPLIT_CANDIDATES, 1)
	for i := 0; i < len(pieces); i += step {
		plane := b.faces[pieces[i].face].plane
		front, back, cut := 0, 0, 0
		for p in pieces {
			low, high := 0.0, 0.0
			for v in p.winding {
				d := geom.plane_distance(plane, v)
				low, high = min(low, d), max(high, d)
			}
			front += high > SPLIT_EPSILON ? 1 : 0
			back += low < -SPLIT_EPSILON ? 1 : 0
			cut += high > SPLIT_EPSILON && low < -SPLIT_EPSILON ? 1 : 0
		}
		if cost := cut * 8 + abs(front - back); cost < best_cost {
			best, best_cost = i, cost
		}
	}
	return best
}

@(private = "file")
divide :: proc(b: ^ir.Brush, pieces: []Piece, path: ^[dynamic]geom.Plane, regions: ^[dynamic][]geom.Plane) {
	cut := best_cut(b, pieces)
	plane := b.faces[pieces[cut].face].plane
	front, back: [dynamic]Piece
	defer delete(front)
	defer delete(back)
	for p, i in pieces {
		// The polygon that cuts is used up even when its corners stray from its plane;
		// otherwise it would come back for ever.
		if i == cut {
			continue
		}
		if on_plane(p, plane) {
			// It bounds this cut, or, facing the other way, the space in front of it.
			if geom.dot(b.faces[p.face].plane.normal, plane.normal) < 0 {
				append(&front, p)
			}
			continue
		}
		a, c := split_piece(p, plane)
		if len(a.winding) >= 3 {
			append(&front, a)
		}
		if len(c.winding) >= 3 {
			append(&back, c)
		}
	}
	append(path, plane)
	if len(back) > 0 {
		divide(b, back[:], path, regions)
	} else {
		region := make([]geom.Plane, len(path))
		copy(region, path[:])
		append(regions, region)
	}
	if len(front) > 0 {
		path[len(path) - 1] = {geom.neg(plane.normal), -plane.dist}
		divide(b, front[:], path, regions)
	}
	pop(path)
}

// shared_area is how much of two polygons on one plane coincides.
@(private = "file")
shared_area :: proc(a, b: []geom.Vec3, normal: geom.Vec3) -> f64 {
	current := make([dynamic]geom.Vec3, 0, len(a), context.temp_allocator)
	append(&current, ..a)
	for v, i in b {
		edge := geom.sub(b[(i + 1) % len(b)], v)
		out, ok := geom.normalize(geom.cross(edge, normal))
		if !ok {
			continue
		}
		next := geom.clip_winding(current[:], {out, geom.dot(out, v)})
		current = next
		if len(current) < 3 {
			return 0
		}
	}
	return geom.polygon_area(current[:])
}

// convex_parts returns the convex solids that make up a concave one, or nothing when its
// polygons do not close a volume.
convex_parts :: proc(b: ^ir.Brush) -> (parts: [dynamic]ir.Brush, ok: bool) {
	want := polygon_volume(b)
	if want < 1 {
		return
	}
	pieces := make([]Piece, len(b.faces))
	defer delete(pieces)
	for &face, i in b.faces {
		pieces[i] = {face.winding[:], i}
	}
	path: [dynamic]geom.Plane
	defer delete(path)
	regions: [dynamic][]geom.Plane
	defer delete(regions)
	divide(b, pieces, &path, &regions)
	bounds := geom.aabb_expand(ir.brush_bounds(b), 1)
	volume := 0.0
	for region in regions {
		part := ir.make_brush(fmt.aprintf("%s-%d", b.id, len(parts) + 1), b.op)
		part.detail = b.detail
		for p in b.props {
			append(&part.props, p)
		}
		for plane, i in region {
			winding := geom.brush_face_winding(region, i, bounds)
			if len(winding) < 3 || geom.polygon_area(winding[:]) < SPLIT_EPSILON {
				continue
			}
			for v in winding {
				if v.x < bounds.min.x - 1 || v.y < bounds.min.y - 1 || v.z < bounds.min.z - 1 || v.x > bounds.max.x + 1 || v.y > bounds.max.y + 1 || v.z > bounds.max.z + 1 {
					return // open: the region runs past the brush
				}
			}
			repeated := false
			for &other in part.faces {
				repeated ||= geom.dot(other.plane.normal, plane.normal) > 0.99999 && abs(other.plane.dist - plane.dist) < SPLIT_EPSILON
			}
			if repeated {
				continue
			}
			// The author's polygon under this side gives its texture; a cut has none.
			best, best_area := -1, SPLIT_EPSILON
			for &face, k in b.faces {
				if geom.dot(face.plane.normal, plane.normal) < 0.9999 || !on_plane({face.winding[:], k}, plane) {
					continue
				}
				if area := shared_area(winding[:], face.winding[:], plane.normal); area > best_area {
					best, best_area = k, area
				}
			}
			side: ir.Face
			if best >= 0 {
				side = ir.make_face(plane, b.faces[best].uv, b.faces[best].material)
				side.flags = b.faces[best].flags
				side.lightmap_scale = b.faces[best].lightmap_scale
				side.smoothing_groups = b.faces[best].smoothing_groups
			} else {
				side = ir.make_face(plane, nodraw_projection(plane.normal), "TOOLS/TOOLSNODRAW")
			}
			side.winding = winding
			side.winding_source = .Derived
			append(&part.faces, side)
		}
		if len(part.faces) < 4 {
			continue
		}
		center := part.faces[0].winding[0]
		size := 0.0
		for &face in part.faces {
			size -= geom.polygon_area(face.winding[:]) * geom.plane_distance(face.plane, center) / 3
		}
		volume += size
		append(&parts, part)
	}
	return parts, len(parts) > 0 && abs(volume - want) <= math.max(want * 0.01, 1)
}

// split_concave replaces every concave brush by its convex parts, in the owner's place.
split_concave :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	split, made, open := 0, 0, 0
	owner :: proc(doc: ^ir.Document, list: ^[dynamic]int, split, made, open: ^int) {
		out := make([dynamic]int, 0, len(list))
		for number in list {
			if !is_concave(&doc.brushes[number]) {
				append(&out, number)
				continue
			}
			parts, ok := convex_parts(&doc.brushes[number])
			if !ok {
				open^ += 1
				append(&out, number)
				continue
			}
			split^ += 1
			made^ += len(parts)
			doc.brushes[number] = parts[0]
			append(&out, number)
			for part in parts[1:] {
				append(&out, ir.add_brush(doc, part))
			}
		}
		list^ = out
	}
	owner(doc, &doc.world.brushes, &split, &made, &open)
	for &e in doc.entities {
		owner(doc, &e.brushes, &split, &made, &open)
	}
	if split > 0 {
		diag.info(dg, "convert.concave-split", fmt.aprintf("%d concave brush(es) became %d convex solids of the same volume", split, made))
	}
	if open > 0 {
		diag.warn(dg, "convert.concave-open", fmt.aprintf("%d concave brush(es) do not close a volume; their planes are written and their shape is lost", open))
	}
}
