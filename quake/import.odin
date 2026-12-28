package quake

import "core:fmt"
import "core:strconv"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"
import "../xform"

// DETAIL_CONTENTS is the content bit the compiler reads from a face; the brush is
// detail when any of its faces has it.
DETAIL_CONTENTS :: 0x8000000

Importer :: struct {
	lex:                                   Lexer,
	doc:                                   ^ir.Document,
	d:                                     ^diag.Diagnostics,
	path:                                  string,
	materials:                             map[string]int,
	// counts of the face spellings seen, for the variant and its consistency.
	classic, valve, primitive, primitive3: int,
	degenerate, clipped:                   int,
}

// detect tells the dialects of a .map apart by the first face or patch it meets.
detect :: proc(src: string) -> ir.Format {
	lex := Lexer{src = src, line = 1}
	depth := 0
	seen := false
	for next(&lex) {
		if lex.quoted {
			if depth == 0 {
				return .Unknown
			}
			continue
		}
		switch lex.text {
		case "Version", "brushDef3", "patchDef3":
			return .Doom3_MAP
		case "brushDef", "patchDef2":
			return .Quake3_MAP
		case "{":
			depth += 1
			seen = true
		case "}":
			depth -= 1
		case "(":
			if depth != 2 {
				// Inside a primitive this package does not read.
				return depth > 2 ? .Quake3_MAP : .Unknown
			}
			// ( x y z ) three times, the texture, then either [ or a number.
			point: [3]f64
			numbers_rest(&lex, point[:])
			for _ in 0 ..< 2 {
				if !numbers(&lex, point[:]) {
					return .Unknown
				}
			}
			next(&lex, true)
			return peek_is(&lex, "[") ? .Valve_220 : .Quake3_MAP
		case:
			if depth == 0 {
				return .Unknown
			}
		}
	}
	return seen && depth == 0 ? .Quake3_MAP : .Unknown
}

frame_of :: proc(format: ir.Format) -> xform.CoordinateSystem {
	#partial switch format {
	case .Valve_220:
		return xform.goldsrc()
	case .Doom3_MAP:
		return xform.id_tech_4()
	}
	return xform.id_tech_3()
}

import_document :: proc(src, source_path: string, format := ir.Format.Unknown) -> (doc: ir.Document, d: diag.Diagnostics) {
	format := format
	if format == .Unknown {
		format = detect(src)
	}
	d = diag.init()
	doc = ir.init_document(format, frame_of(format))
	doc.metadata.source_path = source_path
	if format == .Unknown {
		diag.err(&d, "map.not-a-map", "no entity block found; not a .map file", source_path)
		return
	}
	im := Importer{lex = {src = src, line = 1}, doc = &doc, d = &d, path = source_path}
	im.materials = make(map[string]int)
	defer delete(im.materials)

	first := true
	for next(&im.lex) {
		switch {
		case is(&im.lex, "Version"):
			next(&im.lex)
			ir.push_property(&doc.metadata.props, "map.version", im.lex.text, im.lex.text)
		case is(&im.lex, "{"):
			if !import_entity(&im, first) {
				fail(&im)
				return
			}
			first = false
		case:
			fail(&im)
			return
		}
	}
	report(&im)
	return
}

fail :: proc(im: ^Importer) {
	text := im.lex.eof ? "end of file" : im.lex.text
	if len(text) > 40 {
		text = text[:40]
	}
	diag.err(im.d, "map.syntax", fmt.aprintf("line %d: unexpected %q", im.lex.line, text), im.path)
}

report :: proc(im: ^Importer) {
	kinds := 0
	variant := "map/empty"
	if im.classic > 0 {
		kinds += 1
		variant = "map/classic"
	}
	if im.valve > 0 {
		kinds += 1
		variant = "map/valve220"
	}
	if im.primitive > 0 {
		kinds += 1
		variant = "map/brushDef"
	}
	if im.primitive3 > 0 {
		kinds += 1
		variant = "map/brushDef3"
	}
	im.doc.metadata.variant = kinds > 1 ? "map/mixed" : variant
	if kinds > 1 {
		diag.warn(im.d, "map.mixed-faces", "the file mixes face spellings; the game's compiler accepts only one per file", im.path)
	}
	if im.degenerate > 0 {
		diag.warn(im.d, "map.degenerate-plane", fmt.aprintf("%d face(s) whose three points do not span a plane were dropped", im.degenerate), im.path)
	}
	if im.clipped > 0 {
		diag.info(im.d, "map.face-clipped-away", fmt.aprintf("%d face(s) do not touch their brush; they are kept as planes only", im.clipped), im.path)
	}
}

import_entity :: proc(im: ^Importer, first: bool) -> bool {
	entity := ir.make_entity(fmt.aprintf("%d", len(im.doc.entities) + 1), "")
	local := make([dynamic]int)
	defer delete(local)
	for {
		if !next(&im.lex) {
			return false
		}
		if im.lex.quoted {
			key := im.lex.text
			if !next(&im.lex) || !im.lex.quoted {
				return false
			}
			set_key(&entity, key, im.lex.text)
			continue
		}
		if is(&im.lex, "}") {
			break
		}
		if !is(&im.lex, "{") {
			return false
		}
		before := im.primitive3
		import_primitive(im, &entity) or_return
		if im.primitive3 > before && len(entity.brushes) > 0 {
			append(&local, entity.brushes[len(entity.brushes) - 1])
		}
	}
	if !first && len(local) > 0 {
		// The planes of brushDef3 are relative to the entity; its patches are not.
		ir.move_solids(im.doc, &ir.Entity{brushes = local}, entity.origin)
	}
	if entity.class_name == "" {
		entity.class_name = first ? "worldspawn" : "unknown"
		diag.warn(im.d, "map.entity-without-classname", "entity has no classname", entity.id)
	}
	if first && entity.class_name == "worldspawn" {
		entity.id = ""
		im.doc.world = entity
	} else {
		if entity.class_name == "worldspawn" {
			diag.warn(im.d, "map.second-worldspawn", "a second worldspawn is kept as a regular entity", entity.id)
		}
		ir.add_entity(im.doc, entity)
	}
	return true
}

// set_key stores a pair and fills the typed fields that place an entity. The entity
// text inside compiled maps uses it too.
set_key :: proc(e: ^ir.Entity, key, value: string) {
	switch key {
	case "classname":
		e.class_name = value
		return
	case "origin":
		e.origin, _ = ir.parse_vec3_loose(value)
	case "angles":
		e.angles, _ = ir.parse_vec3_loose(value)
	case "angle":
		if yaw, ok := strconv.parse_f64(strings.trim_space(value)); ok {
			// -1 and -2 are the editor's "up" and "down".
			switch yaw {
			case -1:
				e.angles = {-90, 0, 0}
			case -2:
				e.angles = {90, 0, 0}
			case:
				e.angles = {0, yaw, 0}
			}
		}
	}
	ir.push_property(&e.props, key, value, value)
}

import_primitive :: proc(im: ^Importer, entity: ^ir.Entity) -> bool {
	lex := &im.lex
	brush := ir.make_brush(fmt.aprintf("%d", len(im.doc.brushes) + 1), .Add)
	for {
		if !next(lex) {
			return false
		}
		if lex.quoted {
			// Editors keep their own pairs inside a brush.
			key := lex.text
			next(lex) or_return
			ir.push_property(&brush.props, ir.concat("map.", key), lex.text, lex.text)
			continue
		}
		switch lex.text {
		case "}":
			if len(brush.faces) == 0 {
				diag.warn(im.d, "map.empty-brush", "brush without faces dropped", brush.id)
				return true
			}
			if len(brush.faces) < 4 {
				diag.warn(im.d, "map.open-brush", "brush has fewer than four faces; it cannot bound a volume", brush.id)
			}
			im.clipped += ir.derive_windings(&brush)
			append(&entity.brushes, ir.add_brush(im.doc, brush))
			return true
		case "(":
			face := import_face(im) or_return
			add_face(im, &brush, face)
		case "brushDef", "brushDef3":
			id_tech_4 := lex.text == "brushDef3"
			expect(lex, "{") or_return
			for {
				if !next(lex) {
					return false
				}
				if lex.quoted {
					key := lex.text
					next(lex) or_return
					ir.push_property(&brush.props, ir.concat("map.", key), lex.text, lex.text)
					continue
				}
				if is(lex, "}") {
					break
				}
				if !is(lex, "(") {
					return false
				}
				face := import_primitive_face(im, id_tech_4) or_return
				add_face(im, &brush, face)
			}
		case "patchDef2", "patchDef3":
			patch := import_patch(im, lex.text == "patchDef3") or_return
			append(&entity.patches, ir.add_patch(im.doc, patch))
			for next(lex) && lex.quoted {
				// Editor pairs may follow the patch; they describe no geometry.
				next(lex) or_return
			}
			return is(lex, "}")
		case:
			name := lex.text
			if !peek_is(lex, "{") {
				return false
			}
			start := lex.pos
			skip_block(lex) or_return
			append(&entity.extensions, ir.Extension{name = ir.concat("map.block:", name), data = lex.src[start:lex.pos]})
			diag.warn(im.d, "map.unknown-primitive", ir.concat("'", name, "' is not read; its geometry is missing from the result"), entity.class_name)
			return expect(lex, "}")
		}
	}
}

add_face :: proc(im: ^Importer, brush: ^ir.Brush, face: ir.Face) {
	if face.plane.normal == geom.VEC3_ZERO {
		im.degenerate += 1
		return
	}
	if contents, ok := ir.property_f64(face.props[:], "map.contents"); ok && u32(i64(contents)) & DETAIL_CONTENTS != 0 {
		brush.detail = true
	}
	ir.add_material(im.doc, &im.materials, face.material)
	append(&brush.faces, face)
}

// import_face reads a classic or Valve 220 face; the first ( is already consumed.
import_face :: proc(im: ^Importer) -> (face: ir.Face, ok: bool) {
	lex := &im.lex
	p: [3][3]f64
	numbers_rest(lex, p[0][:]) or_return
	numbers(lex, p[1][:]) or_return
	numbers(lex, p[2][:]) or_return
	plane, _ := geom.plane_from_points(vec(p[0]), vec(p[1]), vec(p[2]))
	next(lex, true) or_return
	material := lex.text
	uv: ir.TexProjection
	if peek_is(lex, "[") {
		im.valve += 1
		u, v: [4]f64
		numbers(lex, u[:], "[", "]") or_return
		numbers(lex, v[:], "[", "]") or_return
		rest: [3]f64
		for &r in rest {
			r = number(lex) or_return
		}
		uv = {
			u        = {u[0], u[1], u[2]},
			v        = {v[0], v[1], v[2]},
			u_offset = u[3],
			v_offset = v[3],
			rotation = rest[0],
			u_scale  = rest[1] == 0 ? 1 : rest[1],
			v_scale  = rest[2] == 0 ? 1 : rest[2],
		}
	} else {
		im.classic += 1
		values: [5]f64
		for &v in values {
			v = number(lex) or_return
		}
		uv = classic_projection(plane.normal, {values[0], values[1]}, values[2], {values[3], values[4]})
	}
	face = ir.make_face(plane, uv, material)
	read_flags(lex, &face)
	return face, true
}

// FLAG_KEYS name the numbers after the texture. Call of Duty writes a fourth, always 0.
FLAG_KEYS := [?]string{"map.contents", "map.surface", "map.value", "map.extra"}

read_flags :: proc(lex: ^Lexer, face: ^ir.Face) {
	for key in FLAG_KEYS {
		ahead := lex^
		if !next(&ahead) || ahead.quoted {
			return
		}
		value, is_number := strconv.parse_f64(ahead.text)
		if !is_number {
			return
		}
		lex^ = ahead
		ir.push_property(&face.props, key, value, lex.text)
		if key == "map.surface" {
			face.flags = u32(i64(value))
		}
	}
}

// import_primitive_face reads "( p ) ( p ) ( p ) ( ( a b c ) ( d e f ) ) texture flags",
// or with id_tech_4 a plane "( a b c d )" in place of the points.
import_primitive_face :: proc(im: ^Importer, id_tech_4: bool) -> (face: ir.Face, ok: bool) {
	lex := &im.lex
	plane: geom.Plane
	if id_tech_4 {
		im.primitive3 += 1
		p: [4]f64
		numbers_rest(lex, p[:]) or_return
		n := geom.Vec3{p[0], p[1], p[2]}
		if length := geom.length(n); length > geom.GEOM_EPSILON {
			// The file stores a x + b y + c z + d = 0.
			plane = {geom.div(n, length), -p[3] / length}
		}
	} else {
		im.primitive += 1
		p: [3][3]f64
		numbers_rest(lex, p[0][:]) or_return
		numbers(lex, p[1][:]) or_return
		numbers(lex, p[2][:]) or_return
		plane, _ = geom.plane_from_points(vec(p[0]), vec(p[1]), vec(p[2]))
	}
	m: [6]f64
	expect(lex, "(") or_return
	numbers(lex, m[0:3]) or_return
	numbers(lex, m[3:6]) or_return
	expect(lex, ")") or_return
	next(lex, true) or_return
	face = ir.make_face(plane, primitive_projection(plane.normal, m), lex.text)
	read_flags(lex, &face)
	return face, true
}

import_patch :: proc(im: ^Importer, id_tech_4: bool) -> (patch: ir.Patch, ok: bool) {
	lex := &im.lex
	expect(lex, "{") or_return
	next(lex, true) or_return
	patch.material = lex.text
	patch.id = fmt.aprintf("%d", len(im.doc.patches) + 1)
	// ( width height contents surface value ), with two subdivision counts after the
	// size in patchDef3.
	head: [7]f64
	count := id_tech_4 ? 7 : 5
	numbers(lex, head[:count]) or_return
	patch.width, patch.height = int(head[0]), int(head[1])
	if patch.width < 3 || patch.height < 3 || patch.width % 2 == 0 || patch.height % 2 == 0 || patch.width > 255 || patch.height > 255 {
		diag.err(im.d, "map.patch-size", fmt.aprintf("line %d: a patch of %d x %d control points is not valid", lex.line, patch.width, patch.height), im.path)
		return patch, false
	}
	if id_tech_4 {
		patch.subdivisions = {int(head[2]), int(head[3])}
	}
	for key, i in FLAG_KEYS[:3] {
		ir.push_property(&patch.props, key, head[count - 3 + i])
	}
	patch.points = make([dynamic]ir.Patch_Point, patch.width * patch.height)
	expect(lex, "(") or_return
	for x in 0 ..< patch.width {
		expect(lex, "(") or_return
		for y in 0 ..< patch.height {
			p: [5]f64
			numbers(lex, p[:]) or_return
			patch.points[y * patch.width + x] = {{p[0], p[1], p[2]}, {p[3], p[4]}}
		}
		expect(lex, ")") or_return
	}
	expect(lex, ")") or_return
	expect(lex, "}") or_return
	ir.add_material(im.doc, &im.materials, patch.material)
	return patch, true
}

vec :: proc(p: [3]f64) -> geom.Vec3 {
	return {p[0], p[1], p[2]}
}
