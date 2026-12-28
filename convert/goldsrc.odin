package convert

import "core:fmt"
import "core:math"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"
import "../quake"

// What GoldSrc's compiler demands of a map beyond its grammar.

// A texture name in a WAD has sixteen bytes and the last one is zero.
GOLDSRC_NAME :: 15

ORIGINAL_NAME :: "map.original-name"

// A name that begins like this means something to the compiler or to the game.
@(private = "file")
SPECIAL := []string{"sky", "clip", "origin", "hint", "skip", "null", "bevel", "noclip", "solidhint", "splitface", "aaatrigger", "translucent", "content", "scroll", "black_hidden", "!", "*", "{", "+", "-", "~", "@"}

// short_names gives every texture a name that fits a WAD. The exporter lists the pairs
// at the top of the map.
short_names :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	taken: map[string]bool
	defer delete(taken)
	renamed: map[string]string
	defer delete(renamed)
	fits :: proc(name: string) -> bool {
		return len(name) <= GOLDSRC_NAME && !strings.contains_any(name, "/\\ ")
	}
	for &m in doc.materials {
		if fits(m.name) {
			taken[strings.to_lower(m.name, context.temp_allocator)] = true
		}
	}
	shorten :: proc(name: string, taken: ^map[string]bool) -> string {
		slash := max(strings.last_index_byte(name, '/'), strings.last_index_byte(name, '\\'))
		base := strings.to_lower(name[slash + 1:], context.temp_allocator)
		base, _ = strings.replace_all(base, " ", "_", context.temp_allocator)
		for word in SPECIAL {
			if strings.has_prefix(base, word) {
				base = strings.concatenate({"x_", base}, context.temp_allocator)
				break
			}
		}
		if base == "" {
			base = "x"
		}
		candidate := base[:min(len(base), GOLDSRC_NAME)]
		for n := 2; (candidate in taken); n += 1 {
			tail := fmt.tprintf("_%d", n)
			candidate = strings.concatenate({base[:min(len(base), GOLDSRC_NAME - len(tail))], tail}, context.temp_allocator)
		}
		candidate = strings.clone(candidate)
		taken[candidate] = true
		return candidate
	}
	rename :: proc(name: string, renamed: ^map[string]string, taken: ^map[string]bool) -> string {
		// The compiler does not tell capitals apart.
		key := strings.to_lower(name)
		if short, ok := renamed[key]; ok {
			return short
		}
		short := shorten(name, taken)
		renamed[key] = short
		return short
	}
	for &m in doc.materials {
		if !fits(m.name) {
			append(&m.extensions, ir.Extension{ORIGINAL_NAME, m.name})
			m.name = rename(m.name, &renamed, &taken)
		}
	}
	for &brush in doc.brushes {
		for &face in brush.faces {
			if face.material != "" && !fits(face.material) {
				face.material = rename(face.material, &renamed, &taken)
			}
		}
	}
	if len(renamed) > 0 {
		diag.warn(dg, "convert.short-names", fmt.aprintf("%d texture(s) have names longer than the %d letters of a WAD, or with a folder, and got short ones; the map lists them in its first lines", len(renamed), GOLDSRC_NAME))
	}
}

// one_content makes every side of a solid agree on what it is: GoldSrc refuses a solid
// that is part clip and part wall, or part hint and part null.
one_content :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	clips, skies, moving := 0, 0, 0
	for e in doc.entities {
		for i in e.brushes {
			found := false
			for &face in doc.brushes[i].faces {
				if strings.equal_fold(face.material, "sky") {
					face.material = "null"
					found = true
				}
			}
			moving += found ? 1 : 0
		}
	}
	for &brush in doc.brushes {
		hint, clip := false, false
		sky, drawn, liquid := 0.0, 0.0, 0.0
		for &face in brush.faces {
			area := len(face.winding) >= 3 ? geom.polygon_area(face.winding[:]) : 0
			switch strings.to_lower(face.material, context.temp_allocator) {
			case "hint", "skip":
				hint = true
			case "clip":
				clip = true
			case "sky":
				sky += area
			case "", "null", "bevel":
			case:
				if is_liquid(face.material) {
					liquid += area
				} else {
					drawn += area
				}
			}
		}
		swap :: proc(brush: ^ir.Brush, from, to: string) {
			for &face in brush.faces {
				if strings.equal_fold(face.material, from) {
					face.material = to
				}
			}
		}
		if liquid > 0 && drawn + sky > 0 {
			// The sides of real water are all liquid: this is a wall that touches it.
			for &face in brush.faces {
				if is_liquid(face.material) {
					face.material = "null"
				}
			}
		}
		switch {
		case hint && drawn == 0 && sky == 0 && !clip:
			swap(&brush, "null", "skip")
			swap(&brush, "bevel", "skip")
		case clip && drawn + sky > 0:
			swap(&brush, "clip", "null")
			clips += 1
		case clip:
			for &face in brush.faces {
				face.material = "clip"
			}
		case sky > 0 && drawn > 0:
			skies += 1
			if sky > drawn {
				for &face in brush.faces {
					face.material = "sky"
				}
			} else {
				swap(&brush, "sky", "null")
			}
		case hint:
			swap(&brush, "hint", "null")
			swap(&brush, "skip", "null")
		}
	}
	if clips > 0 {
		diag.info(dg, "convert.clip-solids", fmt.aprintf("%d invisible wall(s) with a drawn side become solid for everything, shots too", clips))
	}
	if moving > 0 {
		diag.info(dg, "convert.sky-objects", fmt.aprintf("%d solid(s) of moving objects lose their sky, which GoldSrc allows only in the world", moving))
	}
	if skies > 0 {
		diag.warn(dg, "convert.sky-solids", fmt.aprintf("%d solid(s) were part sky and part wall, which GoldSrc does not allow; each became what most of it was", skies))
	}
}

@(private = "file")
is_liquid :: proc(name: string) -> bool {
	return len(name) > 0 && (name[0] == '!' || name[0] == '*')
}

// SPLINTER is the size under which the compiler loses the shape of a solid when two of its
// dimensions are smaller, and FILM when one is.
SPLINTER :: 1.0
FILM :: 0.2

// remove_splinters deals with the crumbs that rebuilding solids from a tree leaves behind: the
// compiler stretches them to the edge of the world and stops. One that lies along the axes
// becomes a box of whole units that nobody sees, and so leaves no crack. A slanted one,
// whose box would stand in the way, is left out.
remove_splinters :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	Tally :: struct {
		boxed, dropped: int,
	}
	clean :: proc(doc: ^ir.Document, list: ^[dynamic]int, tally: ^Tally) {
		out := make([dynamic]int, 0, len(list))
		for number in list {
			brush := &doc.brushes[number]
			points := make([dynamic]geom.Vec3, context.temp_allocator)
			for &face in brush.faces {
				append(&points, ..face.winding[:])
			}
			if len(points) == 0 {
				append(&out, number)
				continue
			}
			// The least width between a side and the corner farthest from it, the volume, and
			// the length: what is left of the volume is the width in the third direction.
			width, volume := f64(1e30), 0.0
			for &face in brush.faces {
				if len(face.winding) < 3 {
					continue
				}
				depth := 0.0
				for v in points {
					depth = max(depth, -geom.plane_distance(face.plane, v))
				}
				width = min(width, depth)
				volume -= geom.polygon_area(face.winding[:]) * geom.plane_distance(face.plane, points[0]) / 3
			}
			box := geom.aabb_from_points(points[:])
			size := geom.sub(box.max, box.min)
			across := volume / max(width * geom.length(size), 1e-9)
			if width >= FILM && (width >= SPLINTER || across >= SPLINTER) {
				append(&out, number)
				continue
			}
			if int(size.x < SPLINTER) + int(size.y < SPLINTER) + int(size.z < SPLINTER) < 2 {
				tally.dropped += 1
				continue
			}
			low := geom.Vec3{math.floor(box.min.x), math.floor(box.min.y), math.floor(box.min.z)}
			high := geom.Vec3{math.ceil(box.max.x), math.ceil(box.max.y), math.ceil(box.max.z)}
			clear(&brush.faces)
			for n in ([]geom.Vec3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) {
				corner := n.x + n.y + n.z > 0 ? high : low
				append(&brush.faces, ir.make_face({n, geom.dot(n, corner)}, quake.classic_projection(n, {0, 0}, 0, {1, 1}), "null"))
			}
			ir.derive_windings(brush)
			tally.boxed += 1
			append(&out, number)
		}
		// An object needs a solid, whatever its size.
		if len(out) > 0 {
			list^ = out
		}
	}
	tally: Tally
	clean(doc, &doc.world.brushes, &tally)
	for &e in doc.entities {
		clean(doc, &e.brushes, &tally)
	}
	if tally.boxed + tally.dropped > 0 {
		diag.info(dg, "convert.splinters", fmt.aprintf("%d crumb(s) too thin for the compiler became invisible boxes of whole units and %d were left out", tally.boxed, tally.dropped))
	}
}

// single_sides drops the sides that add nothing: those without a polygon and those that
// repeat a plane, which GoldSrc's compiler refuses. Of two on a plane the drawn one stays.
single_sides :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	dropped := 0
	for &brush in doc.brushes {
		faces := make([dynamic]ir.Face, 0, len(brush.faces))
		next: for &face in brush.faces {
			if len(face.winding) < 3 {
				continue
			}
			for &other in faces {
				if geom.dot(other.plane.normal, face.plane.normal) > 0.9999 && on_same_plane(&other, &face) {
					if strings.equal_fold(other.material, "null") {
						other.material, other.uv = face.material, face.uv
					}
					continue next
				}
			}
			append(&faces, face)
		}
		if len(faces) < 4 || len(faces) == len(brush.faces) {
			delete(faces)
			continue
		}
		dropped += len(brush.faces) - len(faces)
		brush.faces = faces
		ir.derive_windings(&brush)
	}
	if dropped > 0 {
		diag.info(dg, "convert.repeated-sides", fmt.aprintf("%d side(s) that repeat a plane or never touch their solid were left out", dropped))
	}
}

@(private = "file")
on_same_plane :: proc(a, b: ^ir.Face) -> bool {
	for v in b.winding {
		if abs(geom.plane_distance(a.plane, v)) > 0.05 {
			return false
		}
	}
	return true
}

// GOLDSRC_CORNERS leaves room under the 28 or so corners a polygon may have in the compiler,
// which adds more where other solids touch it.
GOLDSRC_CORNERS :: 20

// split_round_solids halves the solids with a side of too many corners, such as columns.
split_round_solids :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	cut := 0
	owner :: proc(doc: ^ir.Document, list: ^[dynamic]int, cut: ^int) {
		for at := 0; at < len(list); at += 1 {
			round: ^ir.Face
			for &face in doc.brushes[list[at]].faces {
				if len(face.winding) > GOLDSRC_CORNERS {
					round = &face
					break
				}
			}
			if round == nil {
				continue
			}
			a, b := round.winding[0], round.winding[len(round.winding) / 2]
			normal, ok := geom.normalize(geom.cross(round.plane.normal, geom.sub(b, a)))
			if !ok {
				continue
			}
			whole := doc.brushes[list[at]]
			halves: [2]ir.Brush
			for &half, side in halves {
				n := side == 0 ? normal : geom.neg(normal)
				half = whole
				half.faces = make([dynamic]ir.Face, 0, len(whole.faces) + 1)
				for face in whole.faces {
					append(&half.faces, ir.make_face(face.plane, face.uv, face.material))
				}
				append(&half.faces, ir.make_face({n, geom.dot(n, a)}, quake.classic_projection(n, {0, 0}, 0, {1, 1}), "null"))
				ir.derive_windings(&half)
				for k := len(half.faces) - 1; k >= 0; k -= 1 {
					if len(half.faces[k].winding) < 3 {
						ordered_remove(&half.faces, k)
					}
				}
			}
			if len(halves[0].faces) < 4 || len(halves[1].faces) < 4 {
				continue
			}
			doc.brushes[list[at]] = halves[0]
			append(list, ir.add_brush(doc, halves[1]))
			cut^ += 1
			at -= 1 // a half may still be too round
		}
	}
	owner(doc, &doc.world.brushes, &cut)
	for &e in doc.entities {
		owner(doc, &e.brushes, &cut)
	}
	if cut > 0 {
		diag.info(dg, "convert.round-solids", fmt.aprintf("%d cut(s) through solids with a side of more than %d corners", cut, GOLDSRC_CORNERS))
	}
}
