package quake

import "../diag"
import "../geom"
import "../ir"

// Round_Trip compares a document with itself after being written and read back.
Round_Trip :: struct {
	faces:        int, // faces compared
	bad_planes:   int, // moved more than PLANE_TOLERANCE at a corner
	bad_textures: int, // a corner's texel moved more than TEXEL_TOLERANCE
	lost:         int, // brushes, patches or entities missing or changed
	worst_plane:  f64,
	worst_texel:  f64,
	unreadable:   bool,
}

PLANE_TOLERANCE :: 0.01
TEXEL_TOLERANCE :: 0.1

// round_trip writes `doc` as `format`, reads the text back and compares every face at
// the corners of the original.
round_trip :: proc(doc: ^ir.Document, format: ir.Format) -> (r: Round_Trip) {
	d := diag.init()
	text := export_document(doc, &d, format)
	back, back_d := import_document(text, "", format)
	if diag.has_errors(&back_d) {
		r.unreadable = true
		return
	}
	sizes := make(map[string][2]int)
	defer delete(sizes)
	for m in doc.materials {
		if m.width > 0 && m.height > 0 {
			sizes[m.name] = {m.width, m.height}
		}
	}
	r.lost += abs(len(doc.entities) - len(back.entities))
	r.lost += abs(len(doc.brushes) - len(back.brushes))
	if format != .Valve_220 {
		r.lost += abs(len(doc.patches) - len(back.patches))
	}
	// Brushes are written entity by entity, so they come back in that order.
	order := make([dynamic]int)
	defer delete(order)
	append(&order, ..doc.world.brushes[:])
	for e in doc.entities {
		append(&order, ..e.brushes[:])
	}
	for source, n in order {
		if n >= len(back.brushes) {
			break
		}
		a, b := &doc.brushes[source], &back.brushes[n]
		if len(a.faces) != len(b.faces) {
			r.lost += 1
			continue
		}
		for &face, i in a.faces {
			other := &b.faces[i]
			if len(face.winding) < 3 {
				continue
			}
			r.faces += 1
			size, known := sizes[face.material]
			if !known {
				size = {NOMINAL_TEXTURE_SIZE, NOMINAL_TEXTURE_SIZE}
			}
			before := ir.rescale_projection(face.uv, false, size[0], size[1])
			after := ir.rescale_projection(other.uv, false, size[0], size[1])
			plane_error, texel_error: f64
			for corner in face.winding {
				plane_error = max(plane_error, abs(geom.plane_distance(other.plane, corner)))
				u0, v0 := ir.texel_at(before, corner)
				u1, v1 := ir.texel_at(after, corner)
				texel_error = max(texel_error, abs(u0 - u1), abs(v0 - v1))
			}
			if plane_error > PLANE_TOLERANCE {
				r.bad_planes += 1
			}
			if texel_error > TEXEL_TOLERANCE {
				r.bad_textures += 1
			}
			r.worst_plane = max(r.worst_plane, plane_error)
			r.worst_texel = max(r.worst_texel, texel_error)
		}
	}
	return
}
