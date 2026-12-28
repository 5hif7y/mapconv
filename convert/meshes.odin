package convert

import "core:fmt"
import "core:math"
import "core:path/filepath"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"
import "../studio"

// Model_File is a file that goes with the map, relative to the game's models directory.
Model_File :: struct {
	path: string,
	data: []u8,
}

// Baked triangles become static props. They are cut by a grid, so each piece is lit and
// culled on its own.
MODEL_CELL :: 1024.0

// Collision keeps one thin prism per triangle: 6 points, of 65535 a model can have.
MODEL_MAX_TRIANGLES :: 8000
PRISM_DEPTH :: 2.0

Piece :: struct {
	center:    geom.Vec3,
	drawn:     [dynamic]studio.Triangle,
	collision: [dynamic][][3]f32,
}

// meshes_to_models moves the meshes of the document into static props.
meshes_to_models :: proc(doc: ^ir.Document, source_path: string, dg: ^diag.Diagnostics, solids_too: []int = nil) -> []Model_File {
	pieces: [dynamic]Piece
	cells := make(map[[3]int]int) // the piece a cell is filling
	defer delete(cells)
	// A prop outside the sealed world leaks, so its origin is just in front of a triangle.
	piece_for :: proc(pieces: ^[dynamic]Piece, cells: ^map[[3]int]int, p, normal: geom.Vec3) -> ^Piece {
		cell := [3]int{int(math.floor(p.x / MODEL_CELL)), int(math.floor(p.y / MODEL_CELL)), int(math.floor(p.z / MODEL_CELL))}
		i, ok := cells[cell]
		if !ok || len(pieces[i].drawn) >= MODEL_MAX_TRIANGLES || len(pieces[i].collision) >= MODEL_MAX_TRIANGLES {
			i = len(pieces)
			append(pieces, Piece{center = geom.add(p, normal)})
			cells[cell] = i
		}
		return &pieces[i]
	}
	// studiomdl's frame is turned a quarter; this undoes it.
	turn :: proc(v: geom.Vec3) -> [3]f32 {
		return {f32(v.y), f32(-v.x), f32(v.z)}
	}
	// Drawn triangles first, so that collision finds pieces to join.
	collision_only, hidden := 0, 0
	flat, undrawn, blended := 0, 0, 0
	models := ir.instanced(doc)
	defer delete(models)
	for pass in 0 ..< 2 {
		for &mesh, mesh_number in doc.meshes {
			if models[mesh_number] {
				continue
			}
			if pass == 0 && mesh.role == .Collision || pass == 1 && mesh.role == .Drawn {
				continue
			}
			for section in mesh.sections {
				tool := strings.has_prefix(section.material, "TOOLS/")
				for k := section.first_index; k + 2 < section.first_index + section.index_count; k += 3 {
					v := [3]ir.Mesh_Vertex{mesh.vertices[mesh.indices[k]], mesh.vertices[mesh.indices[k + 1]], mesh.vertices[mesh.indices[k + 2]]}
					normal, ok := geom.normalize(geom.cross(geom.sub(v[1].position, v[0].position), geom.sub(v[2].position, v[0].position)))
					if !ok {
						flat += 1
						continue
					}
					middle := geom.div(geom.add(geom.add(v[0].position, v[1].position), v[2].position), 3)
					if pass == 0 {
						if tool {
							undrawn += 1
							continue
						}
						blended += v[0].color[3] != 255 || v[1].color[3] != 255 || v[2].color[3] != 255 ? 1 : 0
						piece := piece_for(&pieces, &cells, middle, normal)
						t := studio.Triangle{material = section.material}
						for corner, i in v {
							n := corner.normal == geom.VEC3_ZERO ? normal : corner.normal
							t.vertices[i] = {turn(geom.sub(corner.position, piece.center)), turn(n), {f32(corner.st.x), f32(1 - corner.st.y)}}
						}
						append(&piece.drawn, t)
						continue
					}
					piece := piece_for(&pieces, &cells, middle, normal)
					prism := make([][3]f32, 6)
					for corner, i in v {
						p := geom.sub(corner.position, piece.center)
						prism[i] = turn(p)
						prism[i + 3] = turn(geom.sub(p, geom.mul(normal, PRISM_DEPTH)))
					}
					append(&piece.collision, prism)
				}
			}
		}
	}

	sizes := make(map[string][2]f64)
	defer delete(sizes)
	for m in doc.materials {
		sizes[m.name] = m.width > 0 && m.height > 0 ? {f64(m.width), f64(m.height)} : {128, 128}
	}
	for index in solids_too {
		brush := &doc.brushes[index]
		points := make([dynamic]geom.Vec3, 0, 24, context.temp_allocator)
		for &face in brush.faces {
			next_point: for p in face.winding {
				for q in points {
					if geom.approx_equal(p, q, 0.01) {
						continue next_point
					}
				}
				append(&points, p)
			}
		}
		if len(points) < 4 {
			continue
		}
		middle: geom.Vec3
		for p in points {
			middle = geom.add(middle, geom.div(p, f64(len(points))))
		}
		// The origin goes in front of a side somebody sees.
		front := 0
		for &f, i in brush.faces {
			if !strings.has_prefix(f.material, "TOOLS/") && len(f.winding) >= 3 {
				front = i
				break
			}
		}
		center: geom.Vec3
		for p in brush.faces[front].winding {
			center = geom.add(center, geom.div(p, f64(len(brush.faces[front].winding))))
		}
		center = geom.add(center, brush.faces[front].plane.normal)
		piece := piece_for(&pieces, &cells, middle, geom.sub(center, middle))
		hull := make([][3]f32, len(points))
		for p, i in points {
			hull[i] = turn(geom.sub(p, piece.center))
		}
		append(&piece.collision, hull)
		for &f in brush.faces {
			if strings.has_prefix(f.material, "TOOLS/") || len(f.winding) < 3 {
				continue
			}
			size, known := sizes[f.material]
			if !known {
				size = {128, 128}
			}
			corner :: proc(f: ^ir.Face, p, center: geom.Vec3, size: [2]f64) -> studio.Vertex {
				u, v := ir.texel_at(f.uv, p)
				if !f.uv.normalized {
					u, v = u / size.x, v / size.y
				}
				at, n := geom.sub(p, center), f.plane.normal
				return {{f32(at.y), f32(-at.x), f32(at.z)}, {f32(n.y), f32(-n.x), f32(n.z)}, {f32(u), f32(1 - v)}}
			}
			for k in 1 ..< len(f.winding) - 1 {
				append(&piece.drawn, studio.Triangle{f.material, {corner(&f, f.winding[0], piece.center, size), corner(&f, f.winding[k], piece.center, size), corner(&f, f.winding[k + 1], piece.center, size)}})
			}
		}
	}

	stem := strings.to_lower(filepath.stem(source_path))
	if stem == "level" {
		// Every X-Ray level has that name; its directory tells them apart.
		stem = strings.to_lower(filepath.base(filepath.dir(source_path)))
	}
	files := make([dynamic]Model_File)
	props, triangles, solids, failed := 0, 0, 0, 0
	for &piece, number in pieces {
		if len(piece.drawn) == 0 {
			// A model needs something to draw: a speck, nowhere near visible.
			speck := studio.Triangle{material = "nodraw"}
			for &v, i in speck.vertices {
				v = {{i == 1 ? 0.01 : 0, i == 2 ? 0.01 : 0, 0}, {0, 0, 1}, {}}
			}
			append(&piece.drawn, speck)
			hidden += 1
		}
		name := fmt.aprintf("mapconv/%s/mesh_%d", stem, number)
		compiled, err := studio.compile({
			name        = strings.concatenate({name, ".mdl"}),
			body        = fmt.aprintf("mesh_%d.smd", number),
			cdmaterials = "mapconv",
			surfaceprop = "default",
			triangles   = piece.drawn[:],
			collision   = piece.collision[:],
		})
		if err != .None {
			failed += len(piece.drawn)
			continue
		}
		append(&files, Model_File{strings.concatenate({name, ".mdl"}), compiled.mdl})
		append(&files, Model_File{strings.concatenate({name, ".vvd"}), compiled.vvd})
		for kind, i in studio.VTX_KINDS {
			append(&files, Model_File{strings.concatenate({name, ".", kind, ".vtx"}), compiled.vtx[i]})
		}
		solid := "0"
		if len(piece.collision) > 0 {
			phy, stats, phy_err := studio.compile_collision({name = "mesh_phys", surfaceprop = "default", pieces = piece.collision[:]}, compiled.checksum)
			if phy_err == .None {
				append(&files, Model_File{strings.concatenate({name, ".phy"}), phy})
				solids += stats.pieces
				solid = "6"
			} else {
				collision_only += len(piece.collision)
			}
		}
		prop := ir.make_entity("", "prop_static")
		prop.origin = piece.center
		model := strings.concatenate({"models/", name, ".mdl"})
		ir.push_property(&prop.props, "model", model, model)
		ir.push_property(&prop.props, "solid", solid, solid)
		ir.add_entity(doc, prop)
		props += 1
		triangles += len(piece.drawn)
	}
	copies, shapes := instances_to_props(doc, stem, &files, &failed)
	if copies > 0 {
		diag.info(dg, "convert.instances-to-props", fmt.aprintf("%d placed copies became props of %d models; their sizes are rounded to a sixteenth", copies, shapes))
	}
	if hidden > 0 {
		diag.info(dg, "convert.collision-props", fmt.aprintf("%d prop(s) only collide: nothing is drawn near them", hidden))
	}
	diag.info(dg, "convert.meshes-to-models", fmt.aprintf("%d triangles of %d baked mesh(es) became %d static prop(s) with %d collision pieces", triangles, len(doc.meshes), props, solids))
	if blended > 0 {
		diag.warn(dg, "convert.mesh-blend-lost", fmt.aprintf("%d triangle(s) fade with their vertex alpha; a model draws them whole", blended))
	}
	if collision_only > 0 {
		diag.warn(dg, "convert.mesh-collision-lost", fmt.aprintf("%d collision triangle(s) did not fit in a model and were left out", collision_only))
	}
	if undrawn + flat > 0 {
		diag.info(dg, "convert.mesh-triangles-dropped", fmt.aprintf("%d triangle(s) with a compiler or sky texture and %d without area were left out", undrawn, flat))
	}
	if failed > 0 {
		diag.warn(dg, "convert.mesh-model-failed", fmt.aprintf("%d triangle(s) did not fit in a model", failed))
	}
	clear(&doc.meshes)
	clear(&doc.instances)
	clear(&doc.world.meshes)
	for &e in doc.entities {
		clear(&e.meshes)
	}
	return files[:]
}

// SIZE_STEPS: a prop has no size of its own, so each size of a shape is another model.
SIZE_STEPS :: 16.0

// instances_to_props writes one model per shape and size, and a prop per copy.
instances_to_props :: proc(doc: ^ir.Document, stem: string, files: ^[dynamic]Model_File, failed: ^int) -> (copies, shapes: int) {
	Key :: struct {
		mesh: int,
		size: [3]int,
	}
	names: map[Key]string
	defer delete(names)
	for instance in doc.instances {
		rows := instance.rows
		size: [3]f64
		steps: [3]int
		for &row, i in rows {
			length := geom.length(row)
			steps[i] = max(int(math.round(length * SIZE_STEPS)), 1)
			size[i] = f64(steps[i]) / SIZE_STEPS
			row = length > 0 ? geom.div(row, length) : row
		}
		key := Key{instance.mesh, steps}
		name, seen := names[key]
		if !seen {
			mesh := &doc.meshes[instance.mesh]
			triangles := make([dynamic]studio.Triangle, 0, len(mesh.indices) / 3)
			defer delete(triangles)
			for section in mesh.sections {
				for k := section.first_index; k + 2 < section.first_index + section.index_count; k += 3 {
					t := studio.Triangle{material = section.material}
					for &v, i in t.vertices {
						c := mesh.vertices[mesh.indices[k + i]]
						p := geom.Vec3{c.position.x * size.x, c.position.y * size.y, c.position.z * size.z}
						n, _ := geom.normalize({c.normal.x / size.x, c.normal.y / size.y, c.normal.z / size.z})
						// The same quarter turn as every other model.
						v = {{f32(p.y), f32(-p.x), f32(p.z)}, {f32(n.y), f32(-n.x), f32(n.z)}, {f32(c.st.x), f32(1 - c.st.y)}}
					}
					append(&triangles, t)
				}
			}
			name = fmt.aprintf("mapconv/%s/shape_%d", stem, len(names))
			compiled, err := studio.compile({
				name        = strings.concatenate({name, ".mdl"}),
				body        = fmt.aprintf("shape_%d.smd", len(names)),
				cdmaterials = "mapconv",
				surfaceprop = "default",
				triangles   = triangles[:],
			})
			if err != .None {
				failed^ += len(triangles)
				name = ""
			} else {
				append(files, Model_File{strings.concatenate({name, ".mdl"}), compiled.mdl})
				append(files, Model_File{strings.concatenate({name, ".vvd"}), compiled.vvd})
				for kind, i in studio.VTX_KINDS {
					append(files, Model_File{strings.concatenate({name, ".", kind, ".vtx"}), compiled.vtx[i]})
				}
				shapes += 1
			}
			names[key] = name
		}
		if name == "" {
			continue
		}
		prop := ir.make_entity("", "prop_static")
		prop.origin = instance.origin
		prop.angles = rows_to_angles(rows)
		set_text(&prop, "angles", geom.vec3_string(prop.angles))
		model := strings.concatenate({"models/", name, ".mdl"})
		ir.push_property(&prop.props, "model", model, model)
		ir.push_property(&prop.props, "solid", "0", "0")
		ir.add_entity(doc, prop)
		copies += 1
	}
	return
}
