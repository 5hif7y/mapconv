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
meshes_to_models :: proc(doc: ^ir.Document, source_path: string, dg: ^diag.Diagnostics) -> []Model_File {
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
	collision_only := 0
	flat, undrawn, blended := 0, 0, 0
	for pass in 0 ..< 2 {
		for &mesh in doc.meshes {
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

	stem := strings.to_lower(filepath.stem(source_path))
	files := make([dynamic]Model_File)
	props, triangles, solids, failed := 0, 0, 0, 0
	for &piece, number in pieces {
		if len(piece.drawn) == 0 {
			// A model needs something to draw.
			collision_only += len(piece.collision)
			continue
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
	diag.info(dg, "convert.meshes-to-models", fmt.aprintf("%d triangles of %d baked mesh(es) became %d static prop(s) with %d collision pieces", triangles, len(doc.meshes), props, solids))
	if blended > 0 {
		diag.warn(dg, "convert.mesh-blend-lost", fmt.aprintf("%d triangle(s) fade with their vertex alpha; a model draws them whole", blended))
	}
	if collision_only > 0 {
		diag.warn(dg, "convert.mesh-collision-lost", fmt.aprintf("%d collision triangle(s) have nothing drawn near them to ride on and were left out", collision_only))
	}
	if undrawn + flat > 0 {
		diag.info(dg, "convert.mesh-triangles-dropped", fmt.aprintf("%d triangle(s) with a compiler or sky texture and %d without area were left out", undrawn, flat))
	}
	if failed > 0 {
		diag.warn(dg, "convert.mesh-model-failed", fmt.aprintf("%d triangle(s) did not fit in a model", failed))
	}
	clear(&doc.meshes)
	clear(&doc.world.meshes)
	for &e in doc.entities {
		clear(&e.meshes)
	}
	return files[:]
}
