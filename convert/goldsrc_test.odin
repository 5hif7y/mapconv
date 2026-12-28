package convert

import "core:strings"
import "core:testing"
import "../ir"

@(private = "file")
MAP :: `{
"classname" "worldspawn"
"wad" "\somewhere\halflife.wad"
"mapversion" "220"
}
{
"classname" "light_spot"
"origin" "0 0 0"
"_light" "255 200 100"
"_cone" "30"
"_cone2" "45"
}
{
"classname" "func_ladder"
{
( 0 0 0 ) ( 0 1 0 ) ( 0 0 1 ) aaatrigger [ 0 1 0 0 ] [ 0 0 -1 0 ] 0 1 1
( 64 0 0 ) ( 64 0 1 ) ( 64 1 0 ) aaatrigger [ 0 1 0 0 ] [ 0 0 -1 0 ] 0 1 1
( 0 0 0 ) ( 0 0 1 ) ( 1 0 0 ) aaatrigger [ 1 0 0 0 ] [ 0 0 -1 0 ] 0 1 1
( 0 64 0 ) ( 1 64 0 ) ( 0 64 1 ) aaatrigger [ 1 0 0 0 ] [ 0 0 -1 0 ] 0 1 1
( 0 0 0 ) ( 1 0 0 ) ( 0 1 0 ) aaatrigger [ 1 0 0 0 ] [ 0 -1 0 0 ] 0 1 1
( 0 0 64 ) ( 0 1 64 ) ( 1 0 64 ) aaatrigger [ 1 0 0 0 ] [ 0 -1 0 0 ] 0 1 1
}
}
`

@(test)
test_goldsrc_lights_and_ladders_become_source :: proc(t: ^testing.T) {
	res := convert_text(MAP, "x.map", {to = .Source_VMF})
	spot := res.doc.entities[0]
	light, _ := ir.property_string(spot.props[:], "_light")
	inner, _ := ir.property_string(spot.props[:], "_inner_cone")
	outer, _ := ir.property_string(spot.props[:], "_cone")
	testing.expect_value(t, light, "255 200 100 255")
	testing.expect_value(t, inner, "30")
	testing.expect_value(t, outer, "45")
	testing.expect(t, !strings.contains(res.output, "halflife.wad"))
	testing.expect(t, !strings.contains(res.output, "func_ladder"))
	testing.expect_value(t, strings.count(res.output, "TOOLS/TOOLSINVISIBLELADDER"), 6)

	back := convert_text(res.output, "x.vmf", {to = .Valve_220})
	for e in back.doc.entities {
		if e.class_name == "light_spot" {
			cone, _ := ir.property_string(e.props[:], "_cone")
			cone2, _ := ir.property_string(e.props[:], "_cone2")
			testing.expect_value(t, cone, "30")
			testing.expect_value(t, cone2, "45")
		}
	}
}

@(test)
test_a_pivot_becomes_an_origin_brush :: proc(t: ^testing.T) {
	text, _ := strings.replace(MAP, `"classname" "func_ladder"`, `"classname" "func_rotating"
"origin" "32 32 32"`, 1)
	res := convert_text(text, "x.map", {to = .Quake3_MAP})
	for e in res.doc.entities {
		if e.class_name == "func_rotating" {
			testing.expect_value(t, len(e.brushes), 2)
		}
	}
	testing.expect_value(t, strings.count(res.output, "common/origin"), 6)
	testing.expect(t, !strings.contains(res.output, `"origin" "32 32 32"`))
}
