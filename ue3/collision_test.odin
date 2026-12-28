package ue3

import "core:strings"
import "core:testing"
import "../xform"

// A mesh made by hand: positions, triangles and sections, LOD 0 only.
@(private = "file")
hand_mesh :: proc(positions: []Vec3, indices: []u16, sections: []Static_Mesh_Section) -> Static_Mesh {
	lod := Static_Mesh_Lod {
		num_vertices = i32(len(positions)),
		positions    = positions,
		indices      = indices,
		sections     = sections,
	}
	lods := make([]Static_Mesh_Lod, 1)
	lods[0] = lod
	return Static_Mesh{lods = lods}
}

// Two triangles of one square share an edge and a plane: one piece, not two.
@(test)
test_collision_merges_coplanar_triangles :: proc(t: ^testing.T) {
	positions := []Vec3{{0, 0, 0}, {100, 0, 0}, {100, 100, 0}, {0, 100, 0}}
	indices := []u16{0, 1, 2, 0, 2, 3}
	sections := []Static_Mesh_Section{{first_index = 0, num_triangles = 2, enable_collision = true}}
	mesh := hand_mesh(positions, indices, sections)
	defer delete(mesh.lods)
	smd, pieces, dropped := static_mesh_collision_smd(&mesh, xform.IDENTITY)
	defer delete(smd)
	testing.expect_value(t, pieces, 1)
	testing.expect_value(t, dropped, 0)
	// A quad prism: 2 caps of 2 triangles and 4 sides of 2 triangles.
	testing.expect_value(t, strings.count(smd, "phy\n"), 12)
}

// An L of two squares at a right angle does not merge: the union is not planar.
@(test)
test_collision_keeps_planes_apart :: proc(t: ^testing.T) {
	positions := []Vec3{{0, 0, 0}, {100, 0, 0}, {100, 100, 0}, {0, 100, 0}, {100, 0, 100}, {100, 100, 100}}
	indices := []u16{0, 1, 2, 0, 2, 3, 1, 4, 5, 1, 5, 2}
	sections := []Static_Mesh_Section{{first_index = 0, num_triangles = 4, enable_collision = true}}
	mesh := hand_mesh(positions, indices, sections)
	defer delete(mesh.lods)
	smd, pieces, _ := static_mesh_collision_smd(&mesh, xform.IDENTITY)
	defer delete(smd)
	testing.expect_value(t, pieces, 2)
}

// A section the game does not collide with gives no collision at all.
@(test)
test_collision_respects_enable_collision :: proc(t: ^testing.T) {
	positions := []Vec3{{0, 0, 0}, {100, 0, 0}, {100, 100, 0}}
	indices := []u16{0, 1, 2}
	sections := []Static_Mesh_Section{{first_index = 0, num_triangles = 1, enable_collision = false}}
	mesh := hand_mesh(positions, indices, sections)
	defer delete(mesh.lods)
	smd, pieces, _ := static_mesh_collision_smd(&mesh, xform.IDENTITY)
	defer delete(smd)
	testing.expect_value(t, pieces, 0)
}

// A ground-sized triangle still gets a unit normal: the old Newton square root
// returned length 0.24 for a squared length near 1e8.
@(test)
test_normal_of_a_large_triangle_is_unit :: proc(t: ^testing.T) {
	n := vec3_normalize(vec3_cross(Vec3{10000, 0, 0}, Vec3{0, 10000, 0}))
	length := sqrt_f32(n.x * n.x + n.y * n.y + n.z * n.z)
	testing.expect(t, length > 0.999 && length < 1.001, "normal is not unit length")
}

// A sky dome is not a prop: S_sky_dome2 is skipped, an ordinary mesh is not.
@(test)
test_sky_dome_is_a_helper :: proc(t: ^testing.T) {
	testing.expect(t, is_sky_mesh("s_sky_dome2"), "sky dome kept")
	testing.expect(t, is_sky_mesh("sm_skydome"), "skydome kept")
	testing.expect(t, is_sky_mesh("sky_city01_dome1"), "compound04's dome kept")
	testing.expect(t, !is_sky_mesh("sky_bridge_01"), "a sky_ name without a dome dropped")
	testing.expect(t, !is_sky_mesh("s_skyscraper_01"), "skyscraper dropped")
	testing.expect(t, !is_sky_mesh("s_tribune_01"), "tribune dropped")
}

// Variant names: none for 1, one number for a uniform scale, three otherwise.
@(test)
test_scale_suffix_names :: proc(t: ^testing.T) {
	testing.expect_value(t, scale_suffix({1, 1, 1}, context.temp_allocator), "")
	testing.expect_value(t, scale_suffix({2, 2, 2}, context.temp_allocator), "_s2")
	testing.expect_value(t, scale_suffix({0.5, 0.5, 0.5}, context.temp_allocator), "_s0p5")
	testing.expect_value(t, scale_suffix({-2, 2, 2}, context.temp_allocator), "_sm2_2_2")
}

// A scale moves positions; a mirror also reverses each triangle.
@(test)
test_scaled_mesh_mirrors_winding :: proc(t: ^testing.T) {
	positions := []Vec3{{0, 0, 0}, {100, 0, 0}, {100, 100, 0}}
	indices := []u16{0, 1, 2}
	sections := []Static_Mesh_Section{{first_index = 0, num_triangles = 1, enable_collision = true}}
	mesh := hand_mesh(positions, indices, sections)
	defer delete(mesh.lods)
	scaled := static_mesh_scaled(&mesh, {-2, 2, 2})
	defer static_mesh_scaled_destroy(&scaled)
	testing.expect_value(t, scaled.lods[0].positions[1].x, f32(-200))
	testing.expect_value(t, scaled.lods[0].indices[1], u16(2))
	testing.expect_value(t, mesh.lods[0].positions[1].x, f32(100))
}
