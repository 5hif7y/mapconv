// studio: compiled Source 1 models (.mdl, .vvd, .vtx) written without
// studiomdl. See docs/formats/source-model.md for the layouts and how they were
// measured against studiomdl's own output.
package studio

import "core:strconv"
import "core:strings"

// Vertex is one SMD vertex: position and normal in the SMD's frame, UV as the
// SMD stores it (V up). compile applies studiomdl's frame change itself.
Vertex :: struct {
	position: [3]f32,
	normal:   [3]f32,
	uv:       [2]f32,
}

Triangle :: struct {
	material: string,
	vertices: [3]Vertex,
}

// Qc holds the QC commands this writer understands; everything else in the
// file is ignored (and reported by the caller when it matters).
Qc :: struct {
	model_name:     string, // $modelname
	body:           string, // SMD named by $body
	cdmaterials:    string,
	surfaceprop:    string,
	collision:      string, // SMD named by $collisionmodel, not compiled here
	has_staticprop: bool,
}

// parse_qc reads the subset of QC that extract writes. Strings are slices of
// `text`.
parse_qc :: proc(text: string) -> (qc: Qc, ok: bool) {
	qc.surfaceprop = "default"
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		fields := quoted_fields(strings.trim_space(line), context.temp_allocator)
		if len(fields) == 0 {
			continue
		}
		switch strings.to_lower(fields[0], context.temp_allocator) {
		case "$modelname":
			if len(fields) > 1 { qc.model_name = fields[1] }
		case "$body":
			if len(fields) > 2 { qc.body = fields[2] }
		case "$cdmaterials":
			if len(fields) > 1 { qc.cdmaterials = fields[1] }
		case "$surfaceprop":
			if len(fields) > 1 { qc.surfaceprop = fields[1] }
		case "$collisionmodel":
			if len(fields) > 1 { qc.collision = fields[1] }
		case "$staticprop":
			qc.has_staticprop = true
		}
	}
	return qc, qc.model_name != "" && qc.body != ""
}

// quoted_fields splits a QC line on whitespace, keeping "quoted strings" whole.
@(private)
quoted_fields :: proc(line: string, allocator := context.allocator) -> []string {
	out := make([dynamic]string, 0, 4, allocator)
	i := 0
	for i < len(line) {
		for i < len(line) && (line[i] == ' ' || line[i] == '\t') { i += 1 }
		if i >= len(line) { break }
		if line[i] == '"' {
			j := i + 1
			for j < len(line) && line[j] != '"' { j += 1 }
			append(&out, line[i + 1:j])
			i = j + 1
		} else {
			j := i
			for j < len(line) && line[j] != ' ' && line[j] != '\t' { j += 1 }
			append(&out, line[i:j])
			i = j
		}
	}
	return out[:]
}

// parse_smd reads the triangles block of a reference SMD. Bone links are
// ignored: every vertex belongs to the single static_prop bone. Material names
// are slices of `text`.
parse_smd :: proc(text: string, allocator := context.allocator) -> (triangles: []Triangle, ok: bool) {
	out := make([dynamic]Triangle, 0, 256, allocator)
	rest := text
	in_triangles := false
	for line in strings.split_lines_iterator(&rest) {
		trimmed := strings.trim_space(line)
		if !in_triangles {
			if trimmed == "triangles" { in_triangles = true }
			continue
		}
		if trimmed == "end" { break }
		if trimmed == "" { continue }
		tri := Triangle{material = trimmed}
		for k in 0..<3 {
			vline, more := strings.split_lines_iterator(&rest)
			if !more {
				delete(out)
				return nil, false
			}
			values: [9]f32
			n := 0
			fields := vline
			for field in strings.fields_iterator(&fields) {
				if n >= 9 { break }
				v, parsed := strconv.parse_f32(field)
				if !parsed {
					delete(out)
					return nil, false
				}
				values[n] = v
				n += 1
			}
			if n < 9 {
				delete(out)
				return nil, false
			}
			tri.vertices[k] = Vertex{
				position = {values[1], values[2], values[3]},
				normal   = {values[4], values[5], values[6]},
				uv       = {values[7], values[8]},
			}
		}
		append(&out, tri)
	}
	return out[:], in_triangles
}

// smd_pieces groups a collision SMD's triangles into convex pieces: triangles
// that share a position belong to the same piece (extract insets every prism
// so that two pieces never share one). Each piece is its distinct positions.
smd_pieces :: proc(triangles: []Triangle, allocator := context.allocator) -> [][][3]f32 {
	parent := make(map[[3]f32][3]f32, 4 * len(triangles), context.temp_allocator)
	find :: proc(parent: ^map[[3]f32][3]f32, p: [3]f32) -> [3]f32 {
		r := p
		for {
			up, ok := parent[r]
			if !ok || up == r { break }
			r = up
		}
		// Path compression keeps long chains short.
		q := p
		for q != r {
			up := parent[q]
			parent[q] = r
			q = up
		}
		return r
	}
	for t in triangles {
		for v in t.vertices {
			if v.position not_in parent { parent[v.position] = v.position }
		}
		r0 := find(&parent, t.vertices[0].position)
		for k in 1..<3 {
			rk := find(&parent, t.vertices[k].position)
			if rk != r0 { parent[rk] = r0 }
		}
	}
	index := make(map[[3]f32]int, 64, context.temp_allocator)
	groups := make([dynamic][dynamic][3]f32, 0, 64, context.temp_allocator)
	seen := make(map[[3]f32]bool, 4 * len(triangles), context.temp_allocator)
	for t in triangles {
		for v in t.vertices {
			if seen[v.position] { continue }
			seen[v.position] = true
			root := find(&parent, v.position)
			g, ok := index[root]
			if !ok {
				g = len(groups)
				index[root] = g
				append(&groups, make([dynamic][3]f32, 0, 8, context.temp_allocator))
			}
			append(&groups[g], v.position)
		}
	}
	out := make([][][3]f32, len(groups), allocator)
	for g, i in groups {
		out[i] = make([][3]f32, len(g), allocator)
		copy(out[i], g[:])
	}
	return out
}
