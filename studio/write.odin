package studio

import "core:math"
import "core:strings"

// Model is what compile turns into .mdl/.vvd/.vtx: the QC fields a static prop
// needs and the SMD's triangles.
Model :: struct {
	name:        string, // $modelname, e.g. "mapconv/City_Bau/BAU_street.mdl"
	body:        string, // SMD file name, kept in mstudiomodel_t.name as studiomdl does
	cdmaterials: string,
	surfaceprop: string,
	triangles:   []Triangle,
	// Collision pieces (SMD frame), when the model has a .phy: studiomdl's
	// hull covers them too (a prism reaching 2 units behind the surface shows
	// as a 2.25 margin over the render bounds).
	collision:   [][][3]f32,
}

// VTX_KINDS are the three hardware variants studiomdl writes; only the header
// constants differ between them (measured, docs/formats/source-model.md).
VTX_KINDS :: [3]string{"dx90", "dx80", "sw"}

Compiled :: struct {
	mdl: []u8,
	vvd: []u8,
	vtx: [3][]u8, // in VTX_KINDS order
	checksum: i32,
	vertices: int,
	meshes:   int,
}

Error :: enum {
	None,
	No_Triangles,
	Too_Many_Vertices, // VTX vertex ids are 16-bit
}

// MAX_VERTICES: Vertex_t.origMeshVertID and the strip indices are u16.
MAX_VERTICES :: 65535

// HULL_PAD: studiomdl's hull is the render and collision bounds widened by
// about 0.25 (float rounding spreads it over 0.23..0.25); the world limit
// clamps it.
HULL_PAD :: f32(0.25)
WORLD_LIMIT :: f32(16384)

compiled_destroy :: proc(c: ^Compiled) {
	delete(c.mdl)
	delete(c.vvd)
	for v in c.vtx { delete(v) }
	c^ = {}
}

@(private)
Out_Vertex :: struct {
	position: [3]f32,
	normal:   [3]f32,
	uv:       [2]f32,
	tangent:  [4]f32,
}

@(private)
Mesh :: struct {
	material: int,
	vertices: [dynamic]Out_Vertex,
	indices:  [dynamic]u16,
	weld:     map[Vertex]u16,
}

// compile writes a static prop the way studiomdl does for the QC extract
// writes ($staticprop, one body, $sequence idle, no LODs). The SMD frame is
// rotated by studiomdl's fixed 90 degrees about Z, (x, y, z) -> (-y, x, z),
// V is flipped and the winding reversed; vertices that are exactly equal are welded (studiomdl also
// welds near-equal normals, so it can end with fewer vertices).
compile :: proc(model: Model, allocator := context.allocator) -> (out: Compiled, err: Error) {
	if len(model.triangles) == 0 {
		return out, .No_Triangles
	}
	context.allocator = allocator

	materials := make([dynamic]string, 0, 4, context.temp_allocator)
	meshes := make([dynamic]Mesh, 0, 4, context.temp_allocator)
	defer for &m in meshes {
		delete(m.vertices)
		delete(m.indices)
		delete(m.weld)
	}
	total := 0
	for tri in model.triangles {
		material := -1
		for name, i in materials {
			if name == tri.material {
				material = i
				break
			}
		}
		if material < 0 {
			material = len(materials)
			append(&materials, tri.material)
			append(&meshes, Mesh{material = material, weld = make(map[Vertex]u16)})
		}
		mesh := &meshes[material]
		// studiomdl reverses the SMD winding (measured: every triangle of a
		// studiomdl model runs the other way round from its SMD).
		for corner in ([3]int{0, 2, 1}) {
			v := tri.vertices[corner]
			key := Vertex{
				position = {-v.position.y, v.position.x, v.position.z},
				normal   = {-v.normal.y, v.normal.x, v.normal.z},
				uv       = {v.uv.x, 1 - v.uv.y},
			}
			index, seen := mesh.weld[key]
			if !seen {
				if len(mesh.vertices) >= MAX_VERTICES || total >= MAX_VERTICES {
					return out, .Too_Many_Vertices
				}
				index = u16(len(mesh.vertices))
				mesh.weld[key] = index
				append(&mesh.vertices, Out_Vertex{position = key.position, normal = key.normal, uv = key.uv})
				total += 1
			}
			append(&mesh.indices, index)
		}
	}
	for &m in meshes {
		compute_tangents(&m)
	}

	lo := [3]f32{max(f32), max(f32), max(f32)}
	hi := [3]f32{-max(f32), -max(f32), -max(f32)}
	for m in meshes {
		for v in m.vertices {
			for a in 0..<3 {
				lo[a] = min(lo[a], v.position[a])
				hi[a] = max(hi[a], v.position[a])
			}
		}
	}

	hull_lo, hull_hi := lo, hi
	for piece in model.collision {
		for p in piece {
			q := [3]f32{-p.y, p.x, p.z}
			for a in 0..<3 {
				hull_lo[a] = min(hull_lo[a], q[a])
				hull_hi[a] = max(hull_hi[a], q[a])
			}
		}
	}

	out.vvd = write_vvd(meshes[:], total)
	out.checksum = checksum(out.vvd)
	put_i32_at(out.vvd, 8, out.checksum)
	out.mdl = write_mdl(model, materials[:], meshes[:], total, lo, hi, hull_lo, hull_hi, out.checksum)
	for kind, i in VTX_KINDS {
		out.vtx[i] = write_vtx(meshes[:], out.checksum, kind)
	}
	out.vertices = total
	out.meshes = len(meshes)
	return out, .None
}

// checksum ties the four files together; the engine only compares the values,
// so any deterministic hash of the content does (FNV-1a over the .vvd).
@(private)
checksum :: proc(data: []u8) -> i32 {
	h := u32(2166136261)
	for b in data {
		h ~= u32(b)
		h *= 16777619
	}
	return i32(h)
}

// compute_tangents gives each vertex the UV-space tangent (Lengyel's method),
// orthogonalised against the normal; w is the bitangent's handedness.
@(private)
compute_tangents :: proc(m: ^Mesh) {
	n := len(m.vertices)
	sdir := make([][3]f32, n, context.temp_allocator)
	tdir := make([][3]f32, n, context.temp_allocator)
	for i := 0; i + 2 < len(m.indices); i += 3 {
		i0, i1, i2 := int(m.indices[i]), int(m.indices[i + 1]), int(m.indices[i + 2])
		v0, v1, v2 := m.vertices[i0], m.vertices[i1], m.vertices[i2]
		x1 := v1.position - v0.position
		x2 := v2.position - v0.position
		s1, s2 := v1.uv.x - v0.uv.x, v2.uv.x - v0.uv.x
		t1, t2 := v1.uv.y - v0.uv.y, v2.uv.y - v0.uv.y
		r := s1 * t2 - s2 * t1
		if abs(r) < 1e-12 {
			continue
		}
		inv := 1 / r
		s := (x1 * t2 - x2 * t1) * inv
		t := (x2 * s1 - x1 * s2) * inv
		for k in ([3]int{i0, i1, i2}) {
			sdir[k] += s
			tdir[k] += t
		}
	}
	for &v, k in m.vertices {
		nn := v.normal
		t := sdir[k] - nn * dot(nn, sdir[k])
		length := math.sqrt(dot(t, t))
		if length < 1e-8 {
			// No usable UV gradient: any unit vector perpendicular to the normal.
			t = abs(nn.x) < 0.9 ? cross(nn, {1, 0, 0}) : cross(nn, {0, 1, 0})
			length = math.sqrt(dot(t, t))
		}
		t /= length
		w := dot(cross(nn, t), tdir[k]) < 0 ? f32(-1) : f32(1)
		v.tangent = {t.x, t.y, t.z, w}
	}
}

@(private)
dot :: proc(a, b: [3]f32) -> f32 { return a.x * b.x + a.y * b.y + a.z * b.z }

@(private)
cross :: proc(a, b: [3]f32) -> [3]f32 {
	return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}
}

// ---------------------------------------------------------------- byte helpers

@(private)
put_u8 :: proc(b: ^[dynamic]u8, v: u8) { append(b, v) }

@(private)
put_u16 :: proc(b: ^[dynamic]u8, v: u16) { append(b, u8(v), u8(v >> 8)) }

@(private)
put_i16 :: proc(b: ^[dynamic]u8, v: i16) { put_u16(b, u16(v)) }

@(private)
put_u32 :: proc(b: ^[dynamic]u8, v: u32) { append(b, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24)) }

@(private)
put_i32 :: proc(b: ^[dynamic]u8, v: i32) { put_u32(b, u32(v)) }

@(private)
put_f32 :: proc(b: ^[dynamic]u8, v: f32) { put_u32(b, transmute(u32)v) }

@(private)
put_vec :: proc(b: ^[dynamic]u8, v: [3]f32) { put_f32(b, v.x); put_f32(b, v.y); put_f32(b, v.z) }

@(private)
put_zeros :: proc(b: ^[dynamic]u8, n: int) { for _ in 0..<n { append(b, 0) } }

@(private)
pad_to :: proc(b: ^[dynamic]u8, alignment: int) {
	for len(b) % alignment != 0 { append(b, 0) }
}

@(private)
put_i32_at :: proc(b: []u8, at: int, v: i32) {
	u := u32(v)
	b[at], b[at + 1], b[at + 2], b[at + 3] = u8(u), u8(u >> 8), u8(u >> 16), u8(u >> 24)
}

@(private)
put_f32_at :: proc(b: []u8, at: int, v: f32) { put_i32_at(b, at, transmute(i32)v) }

@(private)
put_vec_at :: proc(b: []u8, at: int, v: [3]f32) {
	put_f32_at(b, at, v.x); put_f32_at(b, at + 4, v.y); put_f32_at(b, at + 8, v.z)
}

// ---------------------------------------------------------------- .vvd

@(private)
write_vvd :: proc(meshes: []Mesh, total: int) -> []u8 {
	b := make([dynamic]u8, 0, 64 + total * 64)
	append(&b, 'I', 'D', 'S', 'V')
	put_i32(&b, 4)
	put_i32(&b, 0) // checksum, patched by compile
	put_i32(&b, 1) // numLODs
	for _ in 0..<8 { put_i32(&b, i32(total)) }
	put_i32(&b, 0)  // numFixups
	put_i32(&b, 64) // fixupTableStart
	put_i32(&b, 64) // vertexDataStart
	put_i32(&b, i32(64 + total * 48)) // tangentDataStart
	for m in meshes {
		for v in m.vertices {
			put_f32(&b, 1); put_f32(&b, 0); put_f32(&b, 0) // weights
			put_u8(&b, 0); put_u8(&b, 0); put_u8(&b, 0)    // bones
			put_u8(&b, 1)                                  // numbones
			put_vec(&b, v.position)
			put_vec(&b, v.normal)
			put_f32(&b, v.uv.x); put_f32(&b, v.uv.y)
		}
	}
	for m in meshes {
		for v in m.vertices {
			put_f32(&b, v.tangent.x); put_f32(&b, v.tangent.y); put_f32(&b, v.tangent.z); put_f32(&b, v.tangent.w)
		}
	}
	return b[:]
}

// ---------------------------------------------------------------- .vtx

@(private)
write_vtx :: proc(meshes: []Mesh, checksum: i32, kind: string) -> []u8 {
	cache, strip_bones := i32(24), u16(53)
	switch kind {
	case "dx80":
		strip_bones = 16
	case "sw":
		cache, strip_bones = 512, 512
	}
	n := len(meshes)
	// Headers grouped by level, then every strip group's vertices, then every
	// strip group's indices, then 8 bytes per strip (bone state changes, none),
	// then one material replacement list per LOD.
	BODY :: 36
	MODEL :: BODY + 8
	LOD :: MODEL + 8
	MESHES :: LOD + 12
	groups := MESHES + 9 * n
	strips := groups + 25 * n
	verts := strips + 27 * n
	vert_at := make([]int, n, context.temp_allocator)
	at := verts
	for m, i in meshes {
		vert_at[i] = at
		at += 9 * len(m.vertices)
	}
	index_at := make([]int, n, context.temp_allocator)
	for m, i in meshes {
		index_at[i] = at
		at += 2 * len(m.indices)
	}
	state_at := at
	repl := state_at + 8 * n

	b := make([dynamic]u8, 0, repl + 8)
	put_i32(&b, 7)
	put_i32(&b, cache)
	put_u16(&b, strip_bones)
	put_u16(&b, 9) // maxBonesPerTri
	put_i32(&b, 3) // maxBonesPerVert
	put_i32(&b, checksum)
	put_i32(&b, 1) // numLODs
	put_i32(&b, i32(repl))
	put_i32(&b, 1) // numBodyParts
	put_i32(&b, BODY)
	put_i32(&b, 1); put_i32(&b, MODEL - BODY)
	put_i32(&b, 1); put_i32(&b, LOD - MODEL)
	put_i32(&b, i32(n)); put_i32(&b, MESHES - LOD); put_f32(&b, 0)
	for i in 0..<n {
		here := MESHES + 9 * i
		put_i32(&b, 1)
		put_i32(&b, i32(groups + 25 * i - here))
		put_u8(&b, 0)
	}
	for m, i in meshes {
		here := groups + 25 * i
		put_i32(&b, i32(len(m.vertices)))
		put_i32(&b, i32(vert_at[i] - here))
		put_i32(&b, i32(len(m.indices)))
		put_i32(&b, i32(index_at[i] - here))
		put_i32(&b, 1)
		put_i32(&b, i32(strips + 27 * i - here))
		put_u8(&b, 2) // STRIPGROUP_IS_HWSKINNED
	}
	for m, i in meshes {
		here := strips + 27 * i
		put_i32(&b, i32(len(m.indices)))
		put_i32(&b, 0)
		put_i32(&b, i32(len(m.vertices)))
		put_i32(&b, 0)
		put_i16(&b, 0) // numBones
		put_u8(&b, 1)  // STRIP_IS_TRILIST
		put_i32(&b, 0)
		put_i32(&b, i32(state_at + 8 * i - here))
	}
	for m in meshes {
		for k in 0..<len(m.vertices) {
			put_u8(&b, 0); put_u8(&b, 1); put_u8(&b, 2) // boneWeightIndex
			put_u8(&b, 0)                              // numBones, as studiomdl writes it
			put_u16(&b, u16(k))                        // origMeshVertID
			put_u8(&b, 0); put_u8(&b, 0); put_u8(&b, 0) // boneID
		}
	}
	for m in meshes {
		for idx in m.indices { put_u16(&b, idx) }
	}
	put_zeros(&b, 8 * n)
	put_i32(&b, 0); put_i32(&b, 0) // LOD 0: no material replacements
	assert(len(b) == repl + 8)
	return b[:]
}

// ---------------------------------------------------------------- .mdl

@(private)
String_Ref :: struct {
	at, base: int, // field to patch, and the offset it is relative to
	text:     string,
	absolute: bool,
}

@(private)
Mdl_Writer :: struct {
	b:    [dynamic]u8,
	refs: [dynamic]String_Ref,
}

@(private)
ref :: proc(w: ^Mdl_Writer, base: int, text: string) {
	append(&w.refs, String_Ref{at = len(w.b), base = base, text = text})
	put_i32(&w.b, 0)
}

// Header field offsets (studiohdr_t, version 49).
@(private) H_CHECKSUM :: 8
@(private) H_NAME :: 12
@(private) H_LENGTH :: 76
@(private) H_ILLUMPOSITION :: 92
@(private) H_HULL_MIN :: 104
@(private) H_HULL_MAX :: 116
@(private) H_FLAGS :: 152
@(private) H_BONES :: 156
@(private) H_BONECONTROLLERS :: 164
@(private) H_HITBOXSETS :: 172
@(private) H_ANIMS :: 180
@(private) H_SEQS :: 188
@(private) H_TEXTURES :: 204
@(private) H_CDTEXTURES :: 212
@(private) H_SKINS :: 220
@(private) H_BODYPARTS :: 232
@(private) H_ATTACHMENTS :: 240
@(private) H_NODES :: 248
@(private) H_FLEXDESC :: 260
@(private) H_SURFACEPROP :: 308
@(private) H_KEYVALUE :: 312
@(private) H_IKLOCKS :: 320
@(private) H_MASS :: 328
@(private) H_CONTENTS :: 332
@(private) H_INCLUDEMODELS :: 336
@(private) H_ANIMBLOCKNAME :: 348
@(private) H_ANIMBLOCKS :: 352
@(private) H_BONETABLE :: 364
@(private) H_FLEXCONTROLLERUI :: 384
@(private) H_STUDIOHDR2 :: 400
@(private) HEADER_SIZE :: 408
@(private) HEADER2_SIZE :: 256

@(private) STUDIOHDR_FLAGS_AUTOGENERATED_HITBOX :: 0x1
@(private) STUDIOHDR_FLAGS_STATIC_PROP :: 0x10
@(private) BONE_USED_BY_HITBOX :: 0x100
@(private) BONE_USED_BY_VERTEX_LOD0 :: 0x400
@(private) CONTENTS_SOLID :: 1

// Bit patterns studiomdl writes for the single static_prop bone: a quaternion
// and pose matrix one ulp short of identity, and its animation compression
// scales. Copied so a byte comparison with studiomdl's output stays clean.
@(private) BONE_QUAT_W :: u32(0x3F7FFFFE)
@(private) BONE_POSE_DIAG := [3]u32{0x3F7FFFFE, 0x3F7FFFFF, 0x3F7FFFFF}
@(private) BONE_POSSCALE :: u32(0x3B800100)
@(private) BONE_ROTSCALE :: u32(0x3749116D)

@(private)
write_mdl :: proc(model: Model, materials: []string, meshes: []Mesh, total: int, lo, hi, all_lo, all_hi: [3]f32, sum: i32) -> []u8 {
	w := Mdl_Writer{b = make([dynamic]u8, 0, 2048), refs = make([dynamic]String_Ref, 0, 32, context.temp_allocator)}
	b := &w.b
	put_zeros(b, HEADER_SIZE)

	hull_min, hull_max: [3]f32
	for a in 0..<3 {
		// The bone sits at the origin and studiomdl's hull always reaches it
		// (exactly 0, unpadded, on 628 sides of compound04's models).
		hull_min[a] = max(min(all_lo[a] - HULL_PAD, 0), -WORLD_LIMIT)
		hull_max[a] = min(max(all_hi[a] + HULL_PAD, 0), WORLD_LIMIT)
	}
	// studiomdl generates a hitbox from the vertex bounds only when the mesh is
	// wider than one unit on every axis (1093 of 1094 measured models).
	has_hitbox := hi.x - lo.x > 1 && hi.y - lo.y > 1 && hi.z - lo.z > 1

	// studiohdr2_t
	hdr2 := len(b)
	put_i32(b, 0)                       // numsrcbonetransform
	src_bone_at := len(b); put_i32(b, 0) // srcbonetransformindex -> string table
	put_i32(b, 0)                       // illumpositionattachmentindex
	put_f32(b, 0)                       // flMaxEyeDeflection
	put_i32(b, 0)                       // linearboneindex
	ref(&w, hdr2, model.name)           // sznameindex
	put_zeros(b, HEADER2_SIZE - (len(b) - hdr2))

	// bone
	bone := len(b)
	ref(&w, bone, "static_prop")
	put_i32(b, -1)
	for _ in 0..<6 { put_i32(b, -1) }
	put_zeros(b, 12)                                  // pos
	put_zeros(b, 12); put_u32(b, BONE_QUAT_W)         // quat
	put_zeros(b, 12)                                  // rot
	for _ in 0..<3 { put_u32(b, BONE_POSSCALE) }
	for _ in 0..<3 { put_u32(b, BONE_ROTSCALE) }
	// poseToBone, 3x4 row-major; studiomdl writes -0 in the zero slots.
	NEG0 :: u32(0x80000000)
	pose := [12]u32{BONE_POSE_DIAG[0], 0, NEG0, NEG0, 0, BONE_POSE_DIAG[1], 0, NEG0, 0, 0, BONE_POSE_DIAG[2], NEG0}
	for v in pose { put_u32(b, v) }
	put_zeros(b, 16) // qAlignment
	bone_flags := i32(BONE_USED_BY_VERTEX_LOD0)
	if has_hitbox { bone_flags |= BONE_USED_BY_HITBOX }
	put_i32(b, bone_flags)
	put_i32(b, 0); put_i32(b, 0) // proctype, procindex
	put_i32(b, 0)                // physicsbone
	ref(&w, bone, model.surfaceprop)
	put_i32(b, CONTENTS_SOLID)
	put_zeros(b, 32)

	// hitbox set, and its hitbox
	hitboxset := len(b)
	ref(&w, hitboxset, "default")
	put_i32(b, has_hitbox ? 1 : 0)
	put_i32(b, 12)
	if has_hitbox {
		box := len(b)
		put_i32(b, 0); put_i32(b, 0) // bone, group
		put_vec(b, lo); put_vec(b, hi)
		ref(&w, box, "")
		put_zeros(b, 32)
	}

	bonetable := len(b)
	put_u8(b, 0)
	pad_to(b, 4)

	// animation desc, then its data aligned to 16
	anim := len(b)
	put_i32(b, i32(-anim))
	ref(&w, anim, "@idle")
	put_f32(b, 30)
	put_i32(b, 0) // flags
	put_i32(b, 1) // numframes
	put_zeros(b, 4 * 9) // nummovements, movementindex, unused1[6], animblock
	anim_index_at := len(b); put_i32(b, 0)
	put_zeros(b, 100 - (len(b) - anim))
	pad_to(b, 16)
	put_i32_at(b[:], anim_index_at, i32(len(b) - anim))
	put_u8(b, 255); put_u8(b, 0); put_i16(b, 0) // mstudioanim_t: no bones animated

	// sequence desc, then its weight list and animation index
	seq := len(b)
	put_i32(b, i32(-seq))
	ref(&w, seq, "idle")
	ref(&w, seq, "")
	put_i32(b, 0)  // flags
	put_i32(b, -1) // activity
	put_i32(b, 0)  // actweight
	put_i32(b, 0)  // numevents
	put_i32(b, 212)
	put_vec(b, hull_min); put_vec(b, hull_max)
	put_i32(b, 1)   // numblends
	put_i32(b, 216) // animindexindex
	put_i32(b, 0)   // movementindex
	put_i32(b, 1); put_i32(b, 1)   // groupsize
	put_i32(b, -1); put_i32(b, -1) // paramindex
	put_zeros(b, 16)               // paramstart, paramend
	put_i32(b, 0)                  // paramparent
	put_f32(b, 0.2); put_f32(b, 0.2) // fadeintime, fadeouttime
	put_zeros(b, 4 * 10) // entry/exit nodes, nodeflags, phases, lastframe, nextseq, pose, numikrules, numautolayers
	put_i32(b, 212) // autolayerindex
	put_i32(b, 212) // weightlistindex
	put_i32(b, 0); put_i32(b, 0) // posekeyindex, numiklocks
	put_i32(b, 216) // iklockindex
	put_i32(b, 220) // keyvalueindex
	put_i32(b, 0); put_i32(b, 0) // keyvaluesize, cycleposeindex
	put_i32(b, 220) // activitymodifierindex
	put_i32(b, 0)   // numactivitymodifiers
	put_i32(b, 220) // as studiomdl writes the first unused slot
	put_zeros(b, 212 - (len(b) - seq))
	put_f32(b, 1)   // weight list: one bone
	put_i16(b, 0); put_i16(b, 0) // animation index of the single blend, padded

	// body part, model, meshes
	bodypart := len(b)
	ref(&w, bodypart, "body")
	put_i32(b, 1); put_i32(b, 1); put_i32(b, 16)
	mdl_model := len(b)
	name_bytes := transmute([]u8)model.body
	for i in 0..<64 { put_u8(b, i < len(name_bytes) && i < 63 ? name_bytes[i] : 0) }
	put_i32(b, 0); put_f32(b, 0) // type, boundingradius
	put_i32(b, i32(len(meshes))); put_i32(b, 148)
	put_i32(b, i32(total)); put_i32(b, 0); put_i32(b, 0) // numvertices, vertexindex, tangentsindex
	put_i32(b, 0); put_i32(b, 0); put_i32(b, 0)          // attachments, eyeballs
	put_i32(b, i32(148 + 116 * len(meshes)))             // eyeballindex
	put_zeros(b, 8 + 32)
	mesh_start := len(b)
	first := 0
	for m, i in meshes {
		here := len(b)
		put_i32(b, i32(m.material))
		put_i32(b, i32(mdl_model - here))
		put_i32(b, i32(len(m.vertices)))
		put_i32(b, i32(first))
		put_zeros(b, 4 * 4) // flexes, materialtype, materialparam
		put_i32(b, i32(i))  // meshid
		put_zeros(b, 12)    // center
		put_i32(b, 0)       // runtime pointer
		for _ in 0..<8 { put_i32(b, i32(len(m.vertices))) }
		put_zeros(b, 32)
		first += len(m.vertices)
	}

	textures := len(b)
	for name in materials {
		here := len(b)
		ref(&w, here, name)
		put_zeros(b, 60)
	}
	cdtextures := len(b)
	append(&w.refs, String_Ref{at = len(b), text = cd_path(model.cdmaterials), absolute = true})
	put_i32(b, 0)
	skins := len(b)
	for i in 0..<len(materials) { put_i16(b, i16(i)) }
	pad_to(b, 4)

	// String table in studiomdl's order; every name is written once.
	strings_at := len(b)
	order := make([dynamic]string, 0, 16, context.temp_allocator)
	append(&order, "", model.name, model.surfaceprop, "default", "static_prop", "@idle", "idle", "body")
	for name in materials { append(&order, name) }
	append(&order, cd_path(model.cdmaterials))
	where_ := make(map[string]int, 16, context.temp_allocator)
	for text in order {
		if text in where_ { continue }
		where_[text] = len(b)
		append(b, ..transmute([]u8)text)
		put_u8(b, 0)
	}
	// studiomdl pads the file to a multiple of 4.
	pad_to(b, 4)
	for r in w.refs {
		pos := where_[r.text]
		put_i32_at(b[:], r.at, r.absolute ? i32(pos) : i32(pos - r.base))
	}

	h := b[:]
	h[0], h[1], h[2], h[3] = 'I', 'D', 'S', 'T'
	put_i32_at(h, 4, 49)
	put_i32_at(h, H_CHECKSUM, sum)
	// studiohdr_t.name holds 63 characters; studiomdl cuts a longer name there
	// and the full one is in studiohdr2_t.sznameindex.
	name := transmute([]u8)model.name
	copy(h[H_NAME:H_NAME + 63], name)
	put_i32_at(h, H_LENGTH, i32(len(h)))
	// studiomdl lights a static prop from the centre of its bounds.
	put_vec_at(h, H_ILLUMPOSITION, (lo + hi) * 0.5)
	put_vec_at(h, H_HULL_MIN, hull_min)
	put_vec_at(h, H_HULL_MAX, hull_max)
	put_i32_at(h, H_FLAGS, STUDIOHDR_FLAGS_STATIC_PROP | STUDIOHDR_FLAGS_AUTOGENERATED_HITBOX)
	pair :: proc(h: []u8, at: int, count, index: int) {
		put_i32_at(h, at, i32(count))
		put_i32_at(h, at + 4, i32(index))
	}
	pair(h, H_BONES, 1, bone)
	pair(h, H_BONECONTROLLERS, 0, hitboxset)
	pair(h, H_HITBOXSETS, 1, hitboxset)
	pair(h, H_ANIMS, 1, anim)
	pair(h, H_SEQS, 1, seq)
	pair(h, H_TEXTURES, len(materials), textures)
	pair(h, H_CDTEXTURES, 1, cdtextures)
	put_i32_at(h, H_SKINS, i32(len(materials)))
	put_i32_at(h, H_SKINS + 4, 1)
	put_i32_at(h, H_SKINS + 8, i32(skins))
	pair(h, H_BODYPARTS, 1, bodypart)
	pair(h, H_ATTACHMENTS, 0, hitboxset)
	pair(h, H_NODES, 0, bodypart)
	put_i32_at(h, H_NODES + 8, i32(bodypart))
	// flex descs .. pose parameters: six empty count/index pairs at the meshes,
	// where studiomdl leaves them.
	for k in 0..<6 { pair(h, H_FLEXDESC + 8 * k, 0, mesh_start) }
	put_i32_at(h, H_SURFACEPROP, i32(where_[model.surfaceprop]))
	put_i32_at(h, H_KEYVALUE, i32(strings_at)) // keyvalueindex; keyvaluesize stays 0
	pair(h, H_IKLOCKS, 0, mesh_start)
	put_f32_at(h, H_MASS, 1)
	put_i32_at(h, H_CONTENTS, CONTENTS_SOLID)
	pair(h, H_INCLUDEMODELS, 0, textures)
	put_i32_at(h, H_ANIMBLOCKNAME, i32(strings_at))
	pair(h, H_ANIMBLOCKS, 0, textures)
	put_i32_at(h, H_BONETABLE, i32(bonetable))
	pair(h, H_FLEXCONTROLLERUI, 0, mesh_start)
	put_i32_at(h, H_STUDIOHDR2, HEADER_SIZE)
	put_i32_at(h, src_bone_at, i32(strings_at))
	delete(w.refs)
	return h
}

// cd_path is $cdmaterials as studiomdl stores it: backslashes and a trailing one.
@(private)
cd_path :: proc(dir: string) -> string {
	p, _ := strings.replace_all(dir, "/", "\\", context.temp_allocator)
	if !strings.has_suffix(p, "\\") {
		p = strings.concatenate({p, "\\"}, context.temp_allocator)
	}
	return p
}
