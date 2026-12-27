package convert

import "core:math"
import "core:strings"
import "../diag"
import "../geom"
import "../ir"
import "../xform"

// xray_to_source turns lights, the sun and the angles of placed objects. Positions are
// already in Source's frame: X-Ray's east, up and north are Source's x, z and y.
xray_to_source :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	kept := make([dynamic]ir.Entity, 0, len(doc.entities))
	suns := 0
	for &e in doc.entities {
		switch e.class_name {
		case "xray_light", "xray_sun":
			color, _ := property_vector(&e, "color")
			peak := max(color.x, color.y, color.z)
			if peak <= 0 {
				continue
			}
			sun := e.class_name == "xray_sun"
			// The colour is linear with 1 as full; a lamp also says how far it reaches.
			set_text(&e, "_light", light_text(geom.div(color, peak), min(peak, 4) * (sun ? 255 : 200)))
			if sun {
				suns += 1
				if suns > 1 {
					continue
				}
				d, _ := property_vector(&e, "direction")
				e.angles = {0, math.to_degrees(math.atan2(d.z, d.x)), 0}
				set_text(&e, "angles", geom.vec3_string(e.angles))
				set_text(&e, "pitch", geom.f64_string(math.to_degrees(math.atan2(d.y, math.hypot(d.x, d.z)))))
				e.class_name = "light_environment"
			} else {
				reach := parse_number(text_of(&e, "range")) * xform.SOURCE_UNITS_PER_METER
				set_text(&e, "_zero_percent_distance", geom.f64_string(math.round(reach)))
				set_text(&e, "_fifty_percent_distance", geom.f64_string(math.round(reach / 2)))
				e.class_name = "light"
			}
			for key in ([]string{"color", "range", "direction"}) {
				remove_property(&e.props, key)
			}
		case:
			if turn, ok := property_vector(&e, "xray_angles"); ok {
				// Radians: tilt, heading, roll. Heading 0 looks north and grows to the west.
				e.angles = {-math.to_degrees(turn.x), math.to_degrees(turn.y) + 90, math.to_degrees(turn.z)}
				set_text(&e, "angles", geom.vec3_string(e.angles))
				remove_property(&e.props, "xray_angles")
			}
		}
		append(&kept, e)
	}
	doc.entities = kept
}

text_of :: proc(e: ^ir.Entity, key: string) -> string {
	text, _ := ir.property_string(e.props[:], key)
	return strings.trim_space(text)
}

property_vector :: proc(e: ^ir.Entity, key: string) -> (geom.Vec3, bool) {
	text, ok := ir.property_string(e.props[:], key)
	if !ok {
		return {}, false
	}
	return ir.parse_vec3_loose(text)
}
