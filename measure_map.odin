package main

import "core:fmt"
import "core:mem/virtual"
import "core:strings"

import "convert"
import "diag"
import "hlbsp"
import "ir"
import "quake"

// The IR does not free itself, so a corpus walk gives every file its own arena.

// measure_map credits a text map whole or not at all: the parser accounts for every
// token, and a file it stops in is a file it does not read.
measure_map :: proc(data: []u8, measure: ^Measure) {
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		return
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	doc, d := quake.import_document(string(data), "")
	defer free_all(context.temp_allocator)
	if diag.has_errors(&d) || unread_blocks(&doc) > 0 {
		measure.uninterpreted = measure.bytes
		return
	}
	measure.interpreted = measure.bytes
	measure.objects = i64(len(doc.brushes) + len(doc.patches))
	classes := ir.entity_class_count(&doc)
	measure.classes = i64(len(classes))
}

// unread_blocks counts primitives kept as opaque text.
unread_blocks :: proc(doc: ^ir.Document) -> int {
	count := 0
	tally :: proc(e: ir.Entity) -> int {
		n := 0
		for x in e.extensions {
			if strings.has_prefix(x.name, "map.block:") {
				n += 1
			}
		}
		return n
	}
	count += tally(doc.world)
	for e in doc.entities {
		count += tally(e)
	}
	return count
}

// verify_map checks the claim a text map can make: written in each dialect and read
// back, every face keeps its plane and its texture.
verify_map :: proc(path: string, data: []u8) -> Verify_Report {
	report := Verify_Report{path = path, kind = "map round trip", bytes = i64(len(data))}
	outer := context.allocator
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil {
		return report
	}
	defer virtual.arena_destroy(&arena)
	context.allocator = virtual.arena_allocator(&arena)
	defer free_all(context.temp_allocator)
	doc, d := convert.import_only(data, path, {})
	if diag.has_errors(&d) {
		report.failed = 1
		report.detail = strings.clone(diag.summary(&d), outer)
		return report
	}
	b := strings.builder_make()
	formats := []ir.Format{.Quake3_MAP, .Valve_220, .Doom3_MAP}
	if doc.metadata.format == .Source_VMF || doc.metadata.format == .Unreal_T3D {
		// These two have features the others lack: each answers for itself.
		formats = {doc.metadata.format}
	}
	for format in formats {
		r := convert.round_trip(&doc, format)
		bad := r.bad_planes + r.bad_textures + r.lost + int(r.unreadable)
		report.entries += r.faces
		report.failed += bad
		report.verified += max(r.faces - r.bad_planes - r.bad_textures, 0)
		if bad > 0 {
			fmt.sbprintf(&b, "%s: %d plane(s), %d texture(s), %d lost, worst %.4f units and %.4f texels%s; ",
				ir.format_name(format), r.bad_planes, r.bad_textures, r.lost, r.worst_plane, r.worst_texel, r.unreadable ? ", unreadable" : "")
		}
	}
	if hlbsp.detect(data) {
		// These solids are rebuilt, so they answer to the tree they come from.
		c := hlbsp.compare(data)
		report.entries += c.points + c.textures
		report.failed += c.wrong_points + c.wrong_textures
		report.verified += c.points + c.textures - c.wrong_points - c.wrong_textures
		fmt.sbprintf(&b, "%d solids, %d in one model", c.solids, c.largest)
		if c.wrong_points + c.wrong_textures > 0 {
			fmt.sbprintf(&b, "; against the tree: %d of %d points, %d of %d textures differ", c.wrong_points, c.points, c.wrong_textures, c.textures)
		}
	}
	report.detail = strings.clone(strings.to_string(b), outer)
	return report
}
