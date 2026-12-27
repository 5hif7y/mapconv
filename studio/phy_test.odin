package studio

import "core:strings"
import "core:testing"

@(private = "file")
rd_i32 :: proc(b: []u8, at: int) -> i32 {
	return i32(u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24)
}

@(private = "file")
rd_f32 :: proc(b: []u8, at: int) -> f32 { return transmute(f32)rd_i32(b, at) }

@(private = "file")
cube :: proc(lo, size: f64) -> [8][3]f64 {
	out: [8][3]f64
	for i in 0..<8 {
		out[i] = {lo + (i & 1 != 0 ? size : 0), lo + (i & 2 != 0 ? size : 0), lo + (i & 4 != 0 ? size : 0)}
	}
	return out
}

@(test)
test_hull_of_a_cube_is_twelve_outward_triangles :: proc(t: ^testing.T) {
	c := cube(0, 1)
	pts := make([dynamic][3]f64, 0, 16, context.temp_allocator)
	append(&pts, ..c[:])
	append(&pts, [3]f64{0.5, 0.5, 0.5}) // interior: not a hull vertex
	append(&pts, [3]f64{0.5, 0.5, 1})   // on a face: coplanar, not a vertex
	tris, ok := convex_hull(pts[:], context.temp_allocator)
	testing.expect(t, ok)
	testing.expect_value(t, len(tris), 12)
	vol, centre := hull_volume(pts[:], tris)
	testing.expect(t, abs(vol - 1) < 1e-9)
	testing.expect(t, abs(centre.x - 0.5) < 1e-9 && abs(centre.y - 0.5) < 1e-9 && abs(centre.z - 0.5) < 1e-9)
	for tri in tris {
		for k in tri {
			testing.expect(t, k < 8) // neither extra point is used
		}
	}
	// Every directed edge has its reverse: a closed surface.
	edges := make(map[[2]int]bool, 64, context.temp_allocator)
	for tri in tris {
		for k in 0..<3 { edges[{tri[k], tri[(k + 1) % 3]}] = true }
	}
	for e in edges {
		testing.expect(t, [2]int{e[1], e[0]} in edges)
	}
}

@(test)
test_hull_rejects_flat_points :: proc(t: ^testing.T) {
	flat := [4][3]f64{{0, 0, 0}, {1, 0, 0}, {0, 1, 0}, {1, 1, 0}}
	_, ok := convex_hull(flat[:], context.temp_allocator)
	testing.expect(t, !ok)
}

@(private = "file")
smd_cube :: proc(lo, size: f32) -> [8][3]f32 {
	out: [8][3]f32
	for i in 0..<8 {
		out[i] = {lo + (i & 1 != 0 ? size : 0), lo + (i & 2 != 0 ? size : 0), lo + (i & 4 != 0 ? size : 0)}
	}
	return out
}

@(test)
test_collision_layout :: proc(t: ^testing.T) {
	a := smd_cube(0, 10)
	b := smd_cube(20, 10)
	flat := [4][3]f32{{0, 0, 50}, {1, 0, 50}, {0, 1, 50}, {1, 1, 50}}
	pieces := [3][][3]f32{a[:], b[:], flat[:]}
	phy, stats, err := compile_collision(Collision{name = "box_phys", surfaceprop = "default", pieces = pieces[:]}, 1234)
	defer delete(phy)
	testing.expect_value(t, err, Phy_Error.None)
	testing.expect_value(t, stats.pieces, 2)
	testing.expect_value(t, stats.dropped, 1) // the flat piece has no volume
	testing.expect_value(t, stats.points, 16)

	testing.expect_value(t, rd_i32(phy, 0), 16)
	testing.expect_value(t, rd_i32(phy, 8), 1)
	testing.expect_value(t, rd_i32(phy, 12), 1234)
	size := int(rd_i32(phy, 16))
	testing.expect_value(t, string(phy[20:24]), "VPHY")
	surface := int(rd_i32(phy, 28))
	testing.expect_value(t, size, surface + 28)
	cs := 48
	bits := u32(rd_i32(phy, cs + 28))
	testing.expect_value(t, int(bits >> 8), surface)
	testing.expect_value(t, string(phy[cs + 44:cs + 48]), "IVPS")

	// Two cube ledges of 12 triangles, then the hull ledge, then 16 points,
	// then three tree nodes.
	first := cs + 48
	testing.expect_value(t, int(rd_i32(phy, first + 12) & 0xFFFF), 12)
	second := first + 16 + 16 * 12
	hull := second + 16 + 16 * 12
	testing.expect_value(t, u32(rd_i32(phy, hull + 8)) & 0xFF, 5) // is_compact | has_children
	pool := first + int(rd_i32(phy, first))
	testing.expect_value(t, pool, hull + 16 + 16 * stats.hull_triangles) // the pool follows the last ledge
	testing.expect_value(t, second + int(rd_i32(phy, second)), pool)
	testing.expect_value(t, hull + int(rd_i32(phy, hull)), pool)
	root := cs + int(rd_i32(phy, cs + 32))
	testing.expect_value(t, root, pool + 16 * 16)
	testing.expect_value(t, root + 3 * 28, cs + surface)
	// The root names the hull, and the hull points back at the root.
	testing.expect_value(t, root + int(rd_i32(phy, root + 4)), hull)
	testing.expect_value(t, hull + int(rd_i32(phy, hull + 4)), root)
	// The SMD corner (10, 0, 0) is one of the first cube's points: IVP (0, 0, 0.254).
	found := false
	for i in 0..<8 {
		p := pool + 16 * i
		if rd_f32(phy, p) == 0 && rd_f32(phy, p + 4) == 0 && abs(rd_f32(phy, p + 8) - 0.254) < 1e-6 && rd_f32(phy, p + 12) == 0 {
			found = true
		}
	}
	testing.expect(t, found)

	// Mass centre between the cubes: SMD (15, 15, 15) -> IVP (-y, -z, x) * 0.0254.
	testing.expect(t, abs(rd_f32(phy, cs) + 0.381) < 1e-5)
	testing.expect(t, abs(rd_f32(phy, cs + 8) - 0.381) < 1e-5)

	text := string(phy[20 + size:])
	testing.expect(t, strings.contains(text, "\"name\" \"box_phys\""))
	testing.expect(t, strings.contains(text, "\"volume\" \"2000.0"))
	testing.expect(t, strings.has_suffix(text, "}\n\x00"))
}

@(test)
test_smd_pieces_split_on_shared_positions :: proc(t: ^testing.T) {
	v :: proc(x, y, z: f32) -> Vertex { return Vertex{position = {x, y, z}} }
	tris := [3]Triangle{
		{"phy", {v(0, 0, 0), v(1, 0, 0), v(0, 1, 0)}},
		{"phy", {v(1, 0, 0), v(0, 1, 0), v(0, 0, 1)}}, // shares with the first
		{"phy", {v(5, 5, 5), v(6, 5, 5), v(5, 6, 5)}}, // its own piece
	}
	pieces := smd_pieces(tris[:], context.temp_allocator)
	testing.expect_value(t, len(pieces), 2)
	testing.expect_value(t, len(pieces[0]), 4)
	testing.expect_value(t, len(pieces[1]), 3)
}
