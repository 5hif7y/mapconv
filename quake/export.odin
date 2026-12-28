package quake

import "core:fmt"
import "core:math"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"

// Dialect is how the faces of one file are spelled. A compiler reads one per file.
Dialect :: enum {
	Classic,
	Valve,
	Primitive,
	Primitive3,
}

// NOMINAL_TEXTURE_SIZE stands in for a texture nobody measured when texels and whole
// textures have to be exchanged. Each use is counted in map.texture-size-unknown.
NOMINAL_TEXTURE_SIZE :: 128

Writer :: struct {
	b:            strings.Builder,
	doc:          ^ir.Document,
	d:            ^diag.Diagnostics,
	dialect:      Dialect,
	format:       ir.Format,
	sizes:        map[string][2]int,
	unknown_size: map[string]bool,
	alien:        int,
	sheared:      int,
	patches_lost: int,
	csg:          int,
}

export_document :: proc(doc: ^ir.Document, d: ^diag.Diagnostics, format: ir.Format) -> string {
	w := Writer{doc = doc, d = d, format = format}
	strings.builder_init(&w.b)
	w.sizes = make(map[string][2]int)
	defer delete(w.sizes)
	w.unknown_size = make(map[string]bool)
	defer delete(w.unknown_size)
	for m in doc.materials {
		if m.width > 0 && m.height > 0 {
			w.sizes[m.name] = {m.width, m.height}
		}
	}
	w.dialect = choose_dialect(doc, format, w.sizes)
	if w.dialect == .Valve && format == .Quake3_MAP {
		diag.info(d, "map.valve-axes", "some textures are sheared for the classic form; faces are written with Valve 220 axes, which q3map2 and current editors read", "")
	}
	if format == .Doom3_MAP {
		strings.write_string(&w.b, "Version 2\n")
	}
	for m in doc.materials {
		for x in m.extensions {
			if x.name == "map.original-name" {
				fmt.sbprintf(&w.b, "// texture %s is %s\n", m.name, x.data)
			}
		}
	}
	write_entity(&w, &doc.world, 0)
	for &entity, i in doc.entities {
		write_entity(&w, &entity, i + 1)
	}

	if w.alien > 0 {
		diag.info(d, "map.foreign-surface-data", fmt.aprintf("%d surface attribute(s) of another format have no .map spelling and were dropped", w.alien))
	}
	if len(w.unknown_size) > 0 {
		diag.warn(d, "map.texture-size-unknown", fmt.aprintf("the size of %d texture(s) is unknown; their mapping assumes %d x %d texels", len(w.unknown_size), NOMINAL_TEXTURE_SIZE, NOMINAL_TEXTURE_SIZE))
	}
	if w.patches_lost > 0 {
		diag.warn(d, "map.patches-lost", fmt.aprintf("%d curved surface(s) have no Valve 220 spelling and were left out", w.patches_lost))
	}
	if w.sheared > 0 {
		diag.warn(d, "map.sheared-textures", fmt.aprintf("%d face(s) have a sheared texture, which the classic form cannot say; each keeps the closest mapping", w.sheared))
	}
	if w.csg > 0 {
		diag.warn(d, "map.csg-op-unsupported", fmt.aprintf("%d brush(es) with a CSG operation other than add are written as solid geometry", w.csg))
	}
	return strings.to_string(w.b)
}

// choose_dialect picks the plainest spelling that keeps every texture where it is.
choose_dialect :: proc(doc: ^ir.Document, format: ir.Format, sizes: map[string][2]int) -> Dialect {
	#partial switch format {
	case .Valve_220:
		return .Valve
	case .Doom3_MAP:
		return .Primitive3
	case .CoD1_MAP:
		// The only spelling seen in the game's own files.
		return .Classic
	}
	classic := true
	for &brush in doc.brushes {
		for &face in brush.faces {
			if face.uv.normalized && face.material not_in sizes {
				return .Primitive
			}
			if classic {
				_, classic = to_classic(face.plane, face.uv)
			}
		}
	}
	return classic ? .Classic : .Valve
}

write_entity :: proc(w: ^Writer, e: ^ir.Entity, index: int) {
	fmt.sbprintf(&w.b, "// entity %d\n{{\n", index)
	pair(w, "classname", e.class_name)
	if index == 0 && w.dialect == .Valve {
		// Without it GoldSrc's compiler expects the classic faces and stops at the first one.
		pair(w, "mapversion", "220")
	}
	// 0 0 0 is where an entity without the key is. The compilers of Quake take it for one that
	// has no place; dmap takes it at its word, and finds the entity outside of the level.
	if e.origin != geom.VEC3_ZERO || w.format != .Doom3_MAP && has_key(e.props[:], "origin") {
		pair(w, "origin", geom.vec3_string(e.origin))
	}
	// "angle" alone is kept: movers and spawn points read it as a direction.
	if has_key(e.props[:], "angle") && !has_key(e.props[:], "angles") {
		value, _ := ir.property_string(e.props[:], "angle")
		pair(w, "angle", value)
	} else if e.angles != geom.VEC3_ZERO || has_key(e.props[:], "angles") {
		pair(w, "angles", geom.vec3_string(e.angles))
	}
	for p in e.props {
		switch p.key {
		case "classname", "origin", "angles", "angle", "id":
			continue
		}
		if strings.has_prefix(p.key, "source_") || index == 0 && p.key == "mapversion" {
			continue
		}
		pair(w, p.key, value_text(p))
	}
	number := 0
	for i in e.brushes {
		fmt.sbprintf(&w.b, "// brush %d\n", number)
		write_brush(w, &w.doc.brushes[i], index > 0 ? e.origin : geom.VEC3_ZERO)
		number += 1
	}
	for i in e.patches {
		if w.dialect == .Valve && w.format == .Valve_220 {
			w.patches_lost += 1
			continue
		}
		fmt.sbprintf(&w.b, "// brush %d\n", number)
		write_patch(w, &w.doc.patches[i])
		number += 1
	}
	strings.write_string(&w.b, "}\n")
}

has_key :: proc(props: []ir.Property, key: string) -> bool {
	_, ok := ir.find_property(props, key)
	return ok
}

// pair writes a key and a value. The format has no escapes: a quote inside a value
// becomes an apostrophe.
pair :: proc(w: ^Writer, key, value: string) {
	clean, _ := strings.replace_all(value, "\"", "'", context.temp_allocator)
	fmt.sbprintf(&w.b, "\"%s\" \"%s\"\n", key, clean)
}

value_text :: proc(p: ir.Property) -> string {
	if p.raw != "" {
		return p.raw
	}
	#partial switch v in p.value {
	case string:
		return v
	case f64:
		return geom.f64_string(v)
	case i64:
		return fmt.aprintf("%d", v)
	case bool:
		return v ? "1" : "0"
	case geom.Vec3:
		return geom.vec3_string(v)
	case ir.Raw:
		return v.text
	}
	return ""
}

// write_brush takes the origin of the entity: brushDef3 is written around it, every other
// spelling in world coordinates.
write_brush :: proc(w: ^Writer, b: ^ir.Brush, origin: geom.Vec3) {
	if b.op != .Add {
		w.csg += 1
	}
	strings.write_string(&w.b, "{\n")
	#partial switch w.dialect {
	case .Primitive:
		strings.write_string(&w.b, "brushDef\n{\n")
	case .Primitive3:
		strings.write_string(&w.b, "brushDef3\n{\n")
	}
	twins: map[int]bool
	defer delete(twins)
	if w.dialect == .Primitive3 {
		twins = find_twins(b)
	}
	for &face, i in b.faces {
		if w.dialect != .Primitive3 {
			write_face(w, &face, b.detail)
			continue
		}
		if twins[i] {
			continue
		}
		local := face
		local.plane = level(face.plane, face.winding[:])
		local.plane.dist -= geom.dot(local.plane.normal, origin)
		local.uv.u_offset, local.uv.v_offset = ir.texel_at(face.uv, origin)
		write_face(w, &local, b.detail)
	}
	if w.dialect == .Primitive || w.dialect == .Primitive3 {
		strings.write_string(&w.b, "}\n")
	}
	strings.write_string(&w.b, "}\n")
}

// TWIN_GROWTH is how far a solid may grow when one of two sides that nearly coincide is left out.
TWIN_GROWTH :: 0.01

// find_twins returns the sides that repeat another one of the same solid. The compilers of id
// Tech 3 leave such sides in their maps, a few thousandths of a unit apart, and dmap loses the
// solid between them: the level leaks through it.
find_twins :: proc(b: ^ir.Brush) -> (twins: map[int]bool) {
	planes: [dynamic]geom.Plane
	defer delete(planes)
	bounds := geom.Aabb{{-ir.WORLD_EXTENT, -ir.WORLD_EXTENT, -ir.WORLD_EXTENT}, {ir.WORLD_EXTENT, ir.WORLD_EXTENT, ir.WORLD_EXTENT}}
	// Sides without a polygon go first: the one that shows its texture is the one to keep.
	for pass in 0 ..< 2 {
		for &face, i in b.faces {
			if (len(face.winding) >= 3) != (pass == 1) {
				continue
			}
			paired := false
			for &other, j in b.faces {
				if j != i && !twins[j] && geom.dot(face.plane.normal, other.plane.normal) > 1 - 1e-6 {
					paired = true
				}
			}
			if !paired {
				continue
			}
			clear(&planes)
			for &other, j in b.faces {
				if j != i && !twins[j] {
					append(&planes, other.plane)
				}
			}
			same := true
			corners := 0
			for _, k in planes {
				winding := geom.brush_face_winding(planes[:], k, bounds)
				defer delete(winding)
				corners += len(winding)
				for p in winding {
					if geom.dot(face.plane.normal, p) - face.plane.dist > TWIN_GROWTH {
						same = false
					}
				}
			}
			if same && corners > 0 {
				twins[i] = true
			}
		}
	}
	return
}

// level straightens a floor that is off by a hundred-thousandth: the yaw of its normal,
// which turns the axes of a brush primitive, would not survive the decimals of the text.
level :: proc(plane: geom.Plane, winding: []geom.Vec3) -> geom.Plane {
	if len(winding) == 0 || math.hypot(plane.normal.x, plane.normal.y) >= 1e-5 {
		return plane
	}
	n := geom.Vec3{0, 0, plane.normal.z > 0 ? 1 : -1}
	height := f64(0)
	for p in winding {
		height += p.z / f64(len(winding))
	}
	return {n, n.z * height}
}

write_face :: proc(w: ^Writer, f: ^ir.Face, detail: bool) {
	material := material_name(f.material)
	// written is the plane a reader will compute, after rounding.
	written := f.plane
	if w.dialect == .Primitive3 {
		n := f.plane.normal
		fmt.sbprintf(&w.b, "( %s %s %s %s ) ", precise(n.x), precise(n.y), precise(n.z), precise(-f.plane.dist))
	} else {
		points := geom.map_points(f.winding[:], f.plane)
		for p in points {
			fmt.sbprintf(&w.b, "( %s ) ", geom.vec3_string(p))
		}
		round6 :: proc(p: geom.Vec3) -> geom.Vec3 {
			return {math.round(p.x * 1e6) / 1e6, math.round(p.y * 1e6) / 1e6, math.round(p.z * 1e6) / 1e6}
		}
		if p, ok := geom.plane_from_points(round6(points[0]), round6(points[1]), round6(points[2])); ok {
			written = p
		}
	}
	switch w.dialect {
	case .Classic:
		c, ok := to_classic(f.plane, texels(w, f))
		if !ok {
			w.sheared += 1
			middle: geom.Vec3
			for p in f.winding {
				middle = geom.add(middle, geom.mul(p, 1 / f64(len(f.winding))))
			}
			c = nearest_classic(written, texels(w, f), middle)
		}
		fmt.sbprintf(&w.b, "%s %s %s %s %s %s", material, geom.f64_string(c.shift[0]), geom.f64_string(c.shift[1]), geom.f64_string(c.rotate), precise(c.scale[0]), precise(c.scale[1]))
	case .Valve:
		uv := texels(w, f)
		fmt.sbprintf(
			&w.b,
			"%s [ %s %s %s %s ] [ %s %s %s %s ] %s %s %s",
			material,
			precise(uv.u.x), precise(uv.u.y), precise(uv.u.z), geom.f64_string(uv.u_offset),
			precise(uv.v.x), precise(uv.v.y), precise(uv.v.z), geom.f64_string(uv.v_offset),
			geom.f64_string(uv.rotation), precise(uv.u_scale), precise(uv.v_scale),
		)
	case .Primitive, .Primitive3:
		uv := f.uv
		if !uv.normalized {
			size := texture_size(w, f.material)
			uv = ir.rescale_projection(uv, true, size[0], size[1])
		}
		// The axes turn with the normal's yaw, which means nothing on a floor that is off
		// level by a millionth: take them from the plane the reader will see.
		m := to_primitive(written, uv)
		fmt.sbprintf(&w.b, "( ( %s %s %s ) ( %s %s %s ) ) ", precise(m[0]), precise(m[1]), precise(m[2]), precise(m[3]), precise(m[4]), precise(m[5]))
		if w.dialect == .Primitive3 {
			fmt.sbprintf(&w.b, "\"%s\"", material)
		} else {
			strings.write_string(&w.b, material)
		}
	}
	// GoldSrc's compiler reads nothing after the scales.
	if w.format != .Valve_220 {
		contents := flag(f.props[:], "map.contents")
		if detail {
			contents |= DETAIL_CONTENTS
		}
		fmt.sbprintf(&w.b, " %d %d %d", contents, flag(f.props[:], "map.surface"), flag(f.props[:], "map.value"))
		if w.format == .CoD1_MAP {
			strings.write_string(&w.b, " 0")
		}
	}
	for p in f.props {
		if !strings.has_prefix(p.key, "map.") {
			w.alien += 1
		}
	}
	strings.write_string(&w.b, "\n")
}

texels :: proc(w: ^Writer, f: ^ir.Face) -> ir.TexProjection {
	if !f.uv.normalized {
		return f.uv
	}
	size := texture_size(w, f.material)
	return ir.rescale_projection(f.uv, false, size[0], size[1])
}

texture_size :: proc(w: ^Writer, material: string) -> [2]int {
	if size, ok := w.sizes[material]; ok {
		return size
	}
	w.unknown_size[material] = true
	return {NOMINAL_TEXTURE_SIZE, NOMINAL_TEXTURE_SIZE}
}

flag :: proc(props: []ir.Property, key: string) -> u32 {
	value, _ := ir.property_f64(props, key)
	return u32(i64(value))
}

// material_name keeps the token readable: the format ends a texture at a blank.
material_name :: proc(name: string) -> string {
	if name == "" {
		return "common/caulk"
	}
	if !strings.contains_any(name, " \t") {
		return name
	}
	clean, _ := strings.replace_all(name, " ", "_", context.temp_allocator)
	return clean
}

write_patch :: proc(w: ^Writer, p: ^ir.Patch) {
	fixed := w.format == .Doom3_MAP && p.subdivisions[0] > 0 && p.subdivisions[1] > 0
	fmt.sbprintf(&w.b, "{{\n%s\n{{\n", fixed ? "patchDef3" : "patchDef2")
	if w.format == .Doom3_MAP {
		fmt.sbprintf(&w.b, "\"%s\"\n", material_name(p.material))
	} else {
		fmt.sbprintf(&w.b, "%s\n", material_name(p.material))
	}
	fmt.sbprintf(&w.b, "( %d %d ", p.width, p.height)
	if fixed {
		fmt.sbprintf(&w.b, "%d %d ", p.subdivisions[0], p.subdivisions[1])
	}
	fmt.sbprintf(&w.b, "%d %d %d )\n(\n", flag(p.props[:], "map.contents"), flag(p.props[:], "map.surface"), flag(p.props[:], "map.value"))
	for x in 0 ..< p.width {
		strings.write_string(&w.b, "( ")
		for y in 0 ..< p.height {
			c := p.points[y * p.width + x]
			fmt.sbprintf(&w.b, "( %s %s %s ) ", geom.vec3_string(c.position), precise(c.st[0]), precise(c.st[1]))
		}
		strings.write_string(&w.b, ")\n")
	}
	strings.write_string(&w.b, ")\n}\n}\n")
}

// precise renders a number with ten decimals and no trailing zeros. Texture matrices
// multiply world coordinates, so the six decimals of f64_string would show.
precise :: proc(v: f64) -> string {
	text := fmt.tprintf("%.10f", v)
	text = strings.trim_right(text, "0")
	text = strings.trim_suffix(text, ".")
	return text == "-0" || text == "" ? "0" : text
}
