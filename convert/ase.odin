package convert

import "core:fmt"
import "core:math"
import "core:path/filepath"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"

// The compilers of id Tech 3 and Doom 3 take triangles from a model placed on the map.
// Both read the text export of 3D Studio (.ase), so meshes go there for those targets.

Ase_Triangle :: [3]ir.Mesh_Vertex

Ase_Piece :: struct {
	center:    geom.Vec3,
	solid:     bool,
	materials: [dynamic]string, // in the order they appear
	groups:    [dynamic][dynamic]Ase_Triangle, // one per material
	count:     int,
}

ase_add :: proc(piece: ^Ase_Piece, material: string, t: Ase_Triangle) {
	piece.count += 1
	for name, i in piece.materials {
		if name == material {
			append(&piece.groups[i], t)
			return
		}
	}
	append(&piece.materials, material)
	group := make([dynamic]Ase_Triangle)
	append(&group, t)
	append(&piece.groups, group)
}

// ase_text writes a piece around its center.
ase_text :: proc(piece: ^Ase_Piece) -> []u8 {
	b := strings.builder_make()
	n :: geom.f64_string
	fmt.sbprintf(&b, "*3DSMAX_ASCIIEXPORT\t200\n*COMMENT \"mapconv\"\n*MATERIAL_LIST {{\n\t*MATERIAL_COUNT %d\n", len(piece.materials))
	for name, i in piece.materials {
		path := strings.has_prefix(name, "textures/") || strings.has_prefix(name, "models/") ? name : strings.concatenate({"textures/", name}, context.temp_allocator)
		fmt.sbprintf(&b, "\t*MATERIAL %d {{\n\t\t*MATERIAL_NAME \"%s\"\n\t\t*MATERIAL_CLASS \"Standard\"\n\t\t*MAP_DIFFUSE {{\n\t\t\t*MAP_CLASS \"Bitmap\"\n\t\t\t*BITMAP \"//base/%s.tga\"\n\t\t\t*UVW_U_OFFSET 0.0\n\t\t\t*UVW_V_OFFSET 0.0\n\t\t\t*UVW_U_TILING 1.0\n\t\t\t*UVW_V_TILING 1.0\n\t\t}}\n\t}}\n", i, path, path)
	}
	strings.write_string(&b, "}\n")
	for group, material in piece.groups {
		fmt.sbprintf(&b, "*GEOMOBJECT {{\n\t*NODE_NAME \"mesh_%d\"\n\t*MESH {{\n\t\t*TIMEVALUE 0\n\t\t*MESH_NUMVERTEX %d\n\t\t*MESH_NUMFACES %d\n\t\t*MESH_VERTEX_LIST {{\n", material, len(group) * 3, len(group))
		for t, i in group {
			for v, k in t {
				p := geom.sub(v.position, piece.center)
				fmt.sbprintf(&b, "\t\t\t*MESH_VERTEX %d %s %s %s\n", i * 3 + k, n(p.x), n(p.y), n(p.z))
			}
		}
		strings.write_string(&b, "\t\t}\n\t\t*MESH_FACE_LIST {\n")
		for i in 0 ..< len(group) {
			fmt.sbprintf(&b, "\t\t\t*MESH_FACE %d: A: %d B: %d C: %d AB: 1 BC: 1 CA: 1 *MESH_SMOOTHING 1 *MESH_MTLID 0\n", i, i * 3, i * 3 + 1, i * 3 + 2)
		}
		fmt.sbprintf(&b, "\t\t}}\n\t\t*MESH_NUMTVERTEX %d\n\t\t*MESH_TVERTLIST {{\n", len(group) * 3)
		for t, i in group {
			for v, k in t {
				// The format counts v from the bottom of the picture.
				fmt.sbprintf(&b, "\t\t\t*MESH_TVERT %d %s %s 0\n", i * 3 + k, n(v.st.x), n(1 - v.st.y))
			}
		}
		fmt.sbprintf(&b, "\t\t}}\n\t\t*MESH_NUMTVFACES %d\n\t\t*MESH_TFACELIST {{\n", len(group))
		for i in 0 ..< len(group) {
			fmt.sbprintf(&b, "\t\t\t*MESH_TFACE %d %d %d %d\n", i, i * 3, i * 3 + 1, i * 3 + 2)
		}
		strings.write_string(&b, "\t\t}\n\t\t*MESH_NORMALS {\n")
		for t, i in group {
			flat, _ := geom.normalize(geom.cross(geom.sub(t[1].position, t[0].position), geom.sub(t[2].position, t[0].position)))
			fmt.sbprintf(&b, "\t\t\t*MESH_FACENORMAL %d %s %s %s\n", i, n(flat.x), n(flat.y), n(flat.z))
			for v, k in t {
				at := v.normal == geom.VEC3_ZERO ? flat : v.normal
				fmt.sbprintf(&b, "\t\t\t\t*MESH_VERTEXNORMAL %d %s %s %s\n", i * 3 + k, n(at.x), n(at.y), n(at.z))
			}
		}
		fmt.sbprintf(&b, "\t\t}}\n\t}}\n\t*MATERIAL_REF %d\n}}\n", material)
	}
	return b.buf[:]
}

// meshes_to_ase moves the meshes of the document into models the target's compiler places.
// Collision that is stored apart becomes a model of its own with the clip texture.
meshes_to_ase :: proc(doc: ^ir.Document, source_path: string, target: ir.Format, dg: ^diag.Diagnostics) -> []Model_File {
	Cell :: struct {
		at:    [3]int,
		solid: bool,
	}
	CLIP :: "textures/common/clip"
	pieces := make([dynamic]Ase_Piece)
	cells := make(map[Cell]int)
	defer delete(cells)
	flat, triangles, undrawn := 0, 0, 0
	placed := ir.instanced(doc)
	defer delete(placed)
	for &mesh, number in doc.meshes {
		if placed[number] {
			continue
		}
		solid := mesh.role != .Drawn
		for section in mesh.sections {
			material := mesh.role == .Collision ? CLIP : section.material
			if mesh.role != .Collision && is_sky_or_tool(material) {
				undrawn += section.index_count / 3
				continue
			}
			for k := section.first_index; k + 2 < section.first_index + section.index_count; k += 3 {
				t := Ase_Triangle{mesh.vertices[mesh.indices[k]], mesh.vertices[mesh.indices[k + 1]], mesh.vertices[mesh.indices[k + 2]]}
				normal, ok := geom.normalize(geom.cross(geom.sub(t[1].position, t[0].position), geom.sub(t[2].position, t[0].position)))
				if !ok {
					flat += 1
					continue
				}
				middle := geom.div(geom.add(geom.add(t[0].position, t[1].position), t[2].position), 3)
				cell := Cell{{int(math.floor(middle.x / MODEL_CELL)), int(math.floor(middle.y / MODEL_CELL)), int(math.floor(middle.z / MODEL_CELL))}, solid}
				i, seen := cells[cell]
				if !seen || pieces[i].count >= MODEL_MAX_TRIANGLES {
					i = len(pieces)
					append(&pieces, Ase_Piece{center = geom.add(middle, normal), solid = solid})
					cells[cell] = i
				}
				ase_add(&pieces[i], material, t)
				triangles += 1
			}
		}
	}
	stem := strings.to_lower(filepath.stem(source_path))
	if stem == "level" {
		stem = strings.to_lower(filepath.base(filepath.dir(source_path)))
	}
	files := make([dynamic]Model_File)
	for &piece, i in pieces {
		path := fmt.aprintf("mapconv/%s/mesh_%d.ase", stem, i)
		append(&files, Model_File{path, ase_text(&piece)})
		place_ase(doc, path, target, piece.center, {geom.VEC3_X, geom.VEC3_Y, geom.VEC3_Z}, piece.solid)
	}

	// Copies: a size of a shape is a model, as for Source.
	Key :: struct {
		mesh: int,
		size: [3]int,
	}
	names := make(map[Key]string)
	defer delete(names)
	for instance in doc.instances {
		rows := instance.rows
		size: [3]f64
		key := Key{mesh = instance.mesh}
		for &row, i in rows {
			length := geom.length(row)
			key.size[i] = max(int(math.round(length * SIZE_STEPS)), 1)
			size[i] = f64(key.size[i]) / SIZE_STEPS
			row = length > 0 ? geom.div(row, length) : row
		}
		path, seen := names[key]
		if !seen {
			mesh := &doc.meshes[instance.mesh]
			piece: Ase_Piece
			for section in mesh.sections {
				for k := section.first_index; k + 2 < section.first_index + section.index_count; k += 3 {
					t: Ase_Triangle
					for &v, i in t {
						v = mesh.vertices[mesh.indices[k + i]]
						v.position = {v.position.x * size.x, v.position.y * size.y, v.position.z * size.z}
						v.normal, _ = geom.normalize({v.normal.x / size.x, v.normal.y / size.y, v.normal.z / size.z})
					}
					ase_add(&piece, section.material, t)
				}
			}
			path = fmt.aprintf("mapconv/%s/shape_%d.ase", stem, len(names))
			append(&files, Model_File{path, ase_text(&piece)})
			names[key] = path
		}
		place_ase(doc, path, target, instance.origin, rows, false)
	}
	diag.info(dg, "convert.meshes-to-ase", fmt.aprintf("%d triangles of %d baked mesh(es) became %d model(s), and %d placed copies share %d more", triangles, len(doc.meshes), len(pieces), len(doc.instances), len(names)))
	if undrawn + flat > 0 {
		diag.info(dg, "convert.mesh-triangles-dropped", fmt.aprintf("%d triangle(s) with a compiler or sky texture and %d without area were left out", undrawn, flat))
	}
	clear(&doc.meshes)
	clear(&doc.instances)
	clear(&doc.world.meshes)
	for &e in doc.entities {
		clear(&e.meshes)
	}
	return files[:]
}

is_sky_or_tool :: proc(material: string) -> bool {
	return strings.has_prefix(material, "TOOLS/") || strings.has_prefix(material, "common/") || strings.has_prefix(material, "textures/common/")
}

// place_ase adds the entity that puts a model on the map: misc_model is baked in by
// q3map2, where flag 2 makes it solid; Doom 3 bakes a func_static that names a file.
place_ase :: proc(doc: ^ir.Document, path: string, target: ir.Format, origin: geom.Vec3, rows: [3]geom.Vec3, solid: bool) {
	model := strings.concatenate({"models/", path})
	turned := rows != {geom.VEC3_X, geom.VEC3_Y, geom.VEC3_Z}
	e := ir.make_entity("", target == .Doom3_MAP ? "func_static" : "misc_model")
	e.origin = origin
	if target == .Doom3_MAP {
		name := fmt.aprintf("mapconv_mesh_%d", len(doc.entities))
		ir.push_property(&e.props, "name", name, name)
		if turned {
			text := fmt.aprintf("%s %s %s", geom.vec3_string(rows[0]), geom.vec3_string(rows[1]), geom.vec3_string(rows[2]))
			ir.push_property(&e.props, "rotation", text, text)
		}
		if !solid {
			ir.push_property(&e.props, "solid", "0", "0")
		}
	} else {
		if turned {
			e.angles = rows_to_angles(rows)
			set_text(&e, "angles", geom.vec3_string(e.angles))
		}
		if solid {
			ir.push_property(&e.props, "spawnflags", "2", "2")
		}
	}
	ir.push_property(&e.props, "model", model, model)
	ir.add_entity(doc, e)
}
