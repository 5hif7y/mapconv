package convert

import "core:strings"
import "core:testing"

// Two long names that end alike, one that looks like water, and a solid that is part
// clip and part wall.
@(private = "file")
SOURCE :: `{
"classname" "worldspawn"
{
( 64 0 0 ) ( 64 0 1 ) ( 64 1 0 ) base_wall/a_very_long_texture_one 0 0 0 1 1 0 0 0
( 0 0 0 ) ( 0 1 0 ) ( 0 0 1 ) base_wall/a_very_long_texture_two 0 0 0 1 1 0 0 0
( 0 64 0 ) ( 1 64 0 ) ( 0 64 1 ) liquids/!wave 0 0 0 1 1 0 0 0
( 0 0 0 ) ( 0 0 1 ) ( 1 0 0 ) common/clip 0 0 0 1 1 0 0 0
( 0 0 64 ) ( 0 1 64 ) ( 1 0 64 ) common/clip 0 0 0 1 1 0 0 0
( 0 0 0 ) ( 2 0 0 ) ( 0 2 0 ) common/clip 0 0 0 1 1 0 0 0
( 0 0 0 ) ( 1 0 0 ) ( 0 1 0 ) common/clip 0 0 0 1 1 0 0 0
}
}
`

@(test)
test_a_map_for_goldsrc_fits_its_compiler :: proc(t: ^testing.T) {
	res := convert_text(SOURCE, "x.map", {to = .Valve_220})
	// One of the seven sides repeats a plane.
	testing.expect_value(t, len(res.doc.brushes[0].faces), 6)
	seen: map[string]int
	defer delete(seen)
	for face in res.doc.brushes[0].faces {
		testing.expect(t, len(face.material) <= GOLDSRC_NAME)
		seen[face.material] += 1
	}
	testing.expect_value(t, seen["null"], 3)
	testing.expect_value(t, seen["x_!wave"], 1)
	testing.expect_value(t, len(seen), 4)
	testing.expect(t, strings.contains(res.output, "is base_wall/a_very_long_texture_two\n"))
}
