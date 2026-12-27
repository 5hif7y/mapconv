package studio

import "core:testing"

@(private = "file")
get_i32 :: proc(b: []u8, at: int) -> i32 {
	return i32(u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24)
}

@(private = "file")
get_f32 :: proc(b: []u8, at: int) -> f32 { return transmute(f32)get_i32(b, at) }

@(private = "file")
get_u16 :: proc(b: []u8, at: int) -> u16 { return u16(b[at]) | u16(b[at + 1]) << 8 }

// A 2x3x4 box corner triangle and its neighbour: enough for frame, winding and
// welding.
@(private = "file")
quad :: proc(material: string) -> [2]Triangle {
	a := Vertex{{0, 0, 0}, {0, 0, 1}, {0, 0}}
	b := Vertex{{2, 0, 0}, {0, 0, 1}, {1, 0}}
	c := Vertex{{2, 3, 4}, {0, 0, 1}, {1, 1}}
	d := Vertex{{0, 3, 4}, {0, 0, 1}, {0, 1}}
	return {{material, {a, b, c}}, {material, {a, c, d}}}
}

@(test)
test_compile_rotates_flips_and_reverses_like_studiomdl :: proc(t: ^testing.T) {
	tris := quad("wall")
	c, err := compile(Model{name = "mapconv/t/box.mdl", body = "box_L0.smd", cdmaterials = "mapconv", surfaceprop = "default", triangles = tris[:]})
	defer compiled_destroy(&c)
	testing.expect_value(t, err, Error.None)
	// Four distinct corners are welded from six.
	testing.expect_value(t, c.vertices, 4)
	testing.expect_value(t, get_i32(c.vvd, 16), 4)
	// SMD (2, 0, 0) -> (-0, 2, 0); (2, 3, 4) -> (-3, 2, 4); V is flipped.
	v1 := 64 + 48 * 2 // b, seen third: a, c, b
	testing.expect_value(t, get_f32(c.vvd, v1 + 16), 0)
	testing.expect_value(t, get_f32(c.vvd, v1 + 20), 2)
	testing.expect_value(t, get_f32(c.vvd, v1 + 44), 1) // v of (1, 0) -> 1
	// The first triangle is written a, c, b: the SMD winding reversed.
	vtx := c.vtx[0]
	sg := 36 + 8 + 8 + 12 + 9
	idx := sg + int(get_i32(vtx, sg + 12))
	testing.expect_value(t, get_u16(vtx, idx), 0)
	testing.expect_value(t, get_u16(vtx, idx + 2), 1) // vertex c was second to be seen
	testing.expect_value(t, get_u16(vtx, idx + 4), 2)
	testing.expect_value(t, get_i32(vtx, sg + 8), 6) // numIndices
}

@(test)
test_compile_files_agree :: proc(t: ^testing.T) {
	tris := quad("wall")
	more := quad("floor")
	all := [4]Triangle{tris[0], tris[1], more[0], more[1]}
	c, err := compile(Model{name = "mapconv/t/box.mdl", body = "box_L0.smd", cdmaterials = "mapconv", surfaceprop = "default", triangles = all[:]})
	defer compiled_destroy(&c)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, c.meshes, 2)
	// One checksum in all four files.
	testing.expect_value(t, get_i32(c.mdl, 8), c.checksum)
	testing.expect_value(t, get_i32(c.vvd, 8), c.checksum)
	for v in c.vtx {
		testing.expect_value(t, get_i32(v, 16), c.checksum)
	}
	// Headers and lengths.
	testing.expect(t, c.mdl[0] == 'I' && c.mdl[1] == 'D' && c.mdl[2] == 'S' && c.mdl[3] == 'T')
	testing.expect_value(t, get_i32(c.mdl, 4), 49)
	testing.expect_value(t, int(get_i32(c.mdl, 76)), len(c.mdl))
	testing.expect_value(t, len(c.mdl) % 4, 0)
	testing.expect_value(t, get_i32(c.mdl, 204), 2) // numtextures
	testing.expect_value(t, get_i32(c.mdl, 400), 408) // studiohdr2index
	// VVD: vertices then tangents end the file.
	testing.expect_value(t, len(c.vvd), 64 + 8 * (48 + 16))
	// VTX: only the header constants differ between the three kinds.
	testing.expect_value(t, len(c.vtx[0]), len(c.vtx[1]))
	testing.expect_value(t, get_u16(c.vtx[1], 8), 16)
	testing.expect_value(t, get_i32(c.vtx[2], 4), 512)
	testing.expect_value(t, int(get_i32(c.vtx[0], 24)), len(c.vtx[0]) - 8) // material replacement list
}

@(test)
test_hitbox_only_for_solid_bounds :: proc(t: ^testing.T) {
	// A flat quad (all z = 0) gets no hitbox, a box with depth gets one.
	flat := [2]Triangle{
		{"m", {{{0, 0, 0}, {0, 0, 1}, {0, 0}}, {{5, 0, 0}, {0, 0, 1}, {1, 0}}, {{5, 5, 0}, {0, 0, 1}, {1, 1}}}},
		{"m", {{{0, 0, 0}, {0, 0, 1}, {0, 0}}, {{5, 5, 0}, {0, 0, 1}, {1, 1}}, {{0, 5, 0}, {0, 0, 1}, {0, 1}}}},
	}
	c, _ := compile(Model{name = "a.mdl", body = "a.smd", cdmaterials = "x", surfaceprop = "default", triangles = flat[:]})
	defer compiled_destroy(&c)
	set := int(get_i32(c.mdl, 176))
	testing.expect_value(t, get_i32(c.mdl, set + 4), 0)
	tris := quad("m")
	d, _ := compile(Model{name = "b.mdl", body = "b.smd", cdmaterials = "x", surfaceprop = "default", triangles = tris[:]})
	defer compiled_destroy(&d)
	set = int(get_i32(d.mdl, 176))
	testing.expect_value(t, get_i32(d.mdl, set + 4), 1)
	// The hitbox is the vertex bounds; the hull adds 0.25 per side.
	testing.expect_value(t, get_f32(d.mdl, set + 12 + 8), -3)      // bbmin.x: x = -y, so -3 .. 0
	testing.expect_value(t, get_f32(d.mdl, set + 12 + 8 + 12), 0) // bbmax.x
	testing.expect_value(t, get_f32(d.mdl, set + 12 + 8 + 20), 4) // bbmax.z
	testing.expect_value(t, get_f32(d.mdl, 104), -3.25)
}

@(test)
test_long_name_is_cut_in_the_header_only :: proc(t: ^testing.T) {
	name := "mapconv/compound04_geom/ind_building03_2_metal_construct1_VX.mdl"
	tris := quad("m")
	c, err := compile(Model{name = name, body = "b.smd", cdmaterials = "x", surfaceprop = "default", triangles = tris[:]})
	defer compiled_destroy(&c)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, string(c.mdl[12:12 + 63]), name[:63])
	testing.expect_value(t, c.mdl[12 + 63], 0)
	hdr2 := 408
	at := hdr2 + int(get_i32(c.mdl, hdr2 + 20))
	testing.expect_value(t, string(c.mdl[at:at + len(name)]), name)
}

@(test)
test_compile_rejects_empty :: proc(t: ^testing.T) {
	_, err := compile(Model{name = "a.mdl"})
	testing.expect_value(t, err, Error.No_Triangles)
}

@(test)
test_parse_qc_and_smd :: proc(t: ^testing.T) {
	qc, ok := parse_qc(`$modelname "mapconv/p/m.mdl"
$body "body" "m_L0.smd"
$cdmaterials "mapconv"
$surfaceprop "default"
$staticprop
$sequence "idle" "m_L0.smd" fps 30
$collisionmodel "m_phys.smd" {
	$concave
}
`)
	testing.expect(t, ok)
	testing.expect_value(t, qc.model_name, "mapconv/p/m.mdl")
	testing.expect_value(t, qc.body, "m_L0.smd")
	testing.expect_value(t, qc.cdmaterials, "mapconv")
	testing.expect_value(t, qc.collision, "m_phys.smd")
	testing.expect(t, qc.has_staticprop)

	tris, smd_ok := parse_smd(`version 1
nodes
0 "static" -1
end
skeleton
time 0
0 0 0 0 0 0 0
end
triangles
wall
0 1.5 2 3 0 0 1 0.25 0.75
0 4 5 6 0 0 1 1 0
0 7 8 9 0 0 1 0 1
end
`)
	defer delete(tris)
	testing.expect(t, smd_ok)
	testing.expect_value(t, len(tris), 1)
	testing.expect_value(t, tris[0].material, "wall")
	testing.expect_value(t, tris[0].vertices[0].position, [3]f32{1.5, 2, 3})
	testing.expect_value(t, tris[0].vertices[0].uv, [2]f32{0.25, 0.75})
}
