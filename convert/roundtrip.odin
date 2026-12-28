package convert

import "../diag"
import "../geom"
import "../ir"
import "../quake"
import "../t3d"
import "../vmf"

// round_trip writes a document in its own text format, reads it back and compares every
// side that bounds something. Reading a file first and then checking it this way proves
// the file says what its writer meant. Sides are matched by plane, because writers leave
// out the ones that bound nothing.
round_trip :: proc(doc: ^ir.Document, format: ir.Format) -> (r: quake.Round_Trip) {
	d := diag.init()
	back: ir.Document
	back_d: diag.Diagnostics
	#partial switch format {
	case .Source_VMF:
		back, back_d = vmf.import_document(vmf.export_document(doc, &d), "")
	case .Unreal_T3D:
		back, back_d = t3d.import_document(t3d.export_document(doc, &d), "")
	case:
		return quake.round_trip(doc, format)
	}
	if diag.has_errors(&back_d) {
		r.unreadable = true
		return
	}
	compare_solids(doc, &back, &r)
	return
}

@(private = "file")
solids_in_order :: proc(doc: ^ir.Document) -> (order: [dynamic]int) {
	append(&order, ..doc.world.brushes[:])
	for e in doc.entities {
		append(&order, ..e.brushes[:])
	}
	return
}

// compare_solids expects both documents to hold the same solids in the same order.
compare_solids :: proc(doc, back: ^ir.Document, r: ^quake.Round_Trip) {
	before, after := solids_in_order(doc), solids_in_order(back)
	defer delete(before)
	defer delete(after)
	r.lost += abs(len(before) - len(after))
	for source, n in before {
		if n >= len(after) {
			break
		}
		a, b := &doc.brushes[source], &back.brushes[after[n]]
		for &face in a.faces {
			if len(face.winding) < 3 {
				continue
			}
			r.faces += 1
			// An author may repeat a plane with another texture: of the sides on the
			// same plane, the closest texture is the one that was written for this.
			// Between equal textures, the one with the same name.
			best, error, texel_error := -1, f64(1e30), f64(1e30)
			for &other, i in b.faces {
				if geom.dot(other.plane.normal, face.plane.normal) < 0.99 {
					continue
				}
				e, texel := f64(0), f64(0)
				for corner in face.winding {
					e = max(e, abs(geom.plane_distance(other.plane, corner)))
					u0, v0 := ir.texel_at(face.uv, corner)
					u1, v1 := ir.texel_at(other.uv, corner)
					texel = max(texel, abs(u0 - u1), abs(v0 - v1))
				}
				near, near_before := e <= quake.PLANE_TOLERANCE, error <= quake.PLANE_TOLERANCE
				closer := texel < texel_error
				if max(texel, texel_error) <= quake.TEXEL_TOLERANCE {
					closer = b.faces[best].material != face.material && other.material == face.material
				}
				if near && near_before ? closer : e < error {
					best, error, texel_error = i, e, texel
				}
			}
			if best < 0 {
				r.lost += 1
				continue
			}
			r.bad_planes += error > quake.PLANE_TOLERANCE ? 1 : 0
			r.bad_textures += texel_error > quake.TEXEL_TOLERANCE || b.faces[best].material != face.material ? 1 : 0
			r.worst_plane = max(r.worst_plane, error)
			r.worst_texel = max(r.worst_texel, texel_error)
		}
	}
}
