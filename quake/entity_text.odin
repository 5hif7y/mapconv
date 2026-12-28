package quake

import "core:fmt"
import "core:strconv"
import "core:strings"
import "../diag"
import "../ir"

// read_entity_text reads the entity list of a compiled map; the first is the world.
read_entity_text :: proc(text, path: string, d: ^diag.Diagnostics) -> []ir.Entity {
	out := make([dynamic]ir.Entity, 0, 256)
	lex := Lexer{src = text, line = 1}
	for next(&lex) {
		if !is(&lex, "{") {
			diag.err(d, "map.entity-text", fmt.aprintf("line %d of the entity text: expected {", lex.line), path)
			break
		}
		entity := ir.make_entity(fmt.aprintf("%d", len(out) + 1), "")
		for {
			if !next(&lex) {
				diag.err(d, "map.entity-text", "the entity text ends inside an entity", path)
				return out[:]
			}
			if is(&lex, "}") {
				break
			}
			key := lex.text
			if !next(&lex) {
				break
			}
			set_key(&entity, key, lex.text)
		}
		append(&out, entity)
	}
	return out[:]
}

// take_model returns the number in "model" "*N" and drops the key, which only means
// something inside the compiled map; -1 when the entity has no brush model.
take_model :: proc(e: ^ir.Entity, models: int, d: ^diag.Diagnostics) -> int {
	name, ok := ir.property_string(e.props[:], "model")
	if !ok || !strings.has_prefix(name, "*") {
		return -1
	}
	number, _ := strconv.parse_int(name[1:])
	if number <= 0 || number >= models {
		diag.warn(d, "map.missing-model", ir.concat("model ", name, " does not exist"), e.class_name)
		return -1
	}
	for p, i in e.props {
		if p.key == "model" {
			ordered_remove(&e.props, i)
			break
		}
	}
	return number
}
