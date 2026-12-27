package convert

import "core:testing"
import "../diag"
import "../geom"
import "../ir"

// Four spawns become two per team plus one info_player_start.
@(test)
test_team_spawns_alternate :: proc(t: ^testing.T) {
	doc: ir.Document
	entities := make([dynamic]ir.Entity, 0, 8)
	for _ in 0..<4 {
		append(&entities, ir.make_entity("", "info_player_start"))
	}
	append(&entities, ir.make_entity("", "prop_static"))
	doc.entities = entities
	dg := diag.init()
	assign_team_spawns(&doc, &dg)
	counts := map[string]int{}
	defer delete(counts)
	for e in doc.entities {
		counts[e.class_name] += 1
	}
	testing.expect_value(t, counts["info_player_terrorist"], 2)
	testing.expect_value(t, counts["info_player_counterterrorist"], 2)
	testing.expect_value(t, counts["info_player_start"], 1)
	testing.expect_value(t, counts["prop_static"], 1)
}

// A point light loses its rotation (Source "light" has no angles key); a spot
// light keeps it because the angles aim its cone.
@(test)
test_point_light_drops_angles :: proc(t: ^testing.T) {
	dg := diag.init()
	defer delete(dg.items)
	point := ir.make_entity("", "light")
	point.rotation = ir.Rotation{yaw = 16384}
	point.has_rotation = true
	emit_source_angles(&point, &dg)
	testing.expect(t, !point.has_rotation, "point light still has a rotation")
	testing.expect(t, point.angles == geom.VEC3_ZERO, "point light got angles")

	spot := ir.make_entity("", "light_spot")
	spot.rotation = ir.Rotation{yaw = 16384}
	spot.has_rotation = true
	emit_source_angles(&spot, &dg)
	testing.expect(t, spot.angles != geom.VEC3_ZERO, "spot light lost its angles")
}
