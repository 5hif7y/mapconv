package main

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "studio"

// run_model compiles one QC written by extract into .mdl/.vvd/.vtx under
// --output (a game's models directory), replacing studiomdl for the render
// mesh and, for $collisionmodel, the .phy.
run_model :: proc(args: Args, text: string) {
	qc, ok := studio.parse_qc(text)
	if !ok {
		fmt.eprintfln("mapconv: %q: no $modelname or $body", args.input)
		os.exit(2)
	}
	smd_path, _ := filepath.join({filepath.dir(args.input), qc.body}, context.temp_allocator)
	smd_text, read_err := os.read_entire_file(smd_path, context.allocator)
	if read_err != nil {
		fmt.eprintfln("mapconv: cannot read %q", smd_path)
		os.exit(2)
	}
	triangles, smd_ok := studio.parse_smd(string(smd_text))
	if !smd_ok {
		fmt.eprintfln("mapconv: %q: not a reference SMD", smd_path)
		os.exit(2)
	}
	// $collisionmodel ($concave): one IVP ledge per convex piece of the SMD.
	pieces: [][][3]f32
	if qc.collision != "" {
		phys_path, _ := filepath.join({filepath.dir(args.input), qc.collision}, context.temp_allocator)
		phys_text, phys_err := os.read_entire_file(phys_path, context.temp_allocator)
		phys_tris, phys_ok := studio.parse_smd(string(phys_text), context.temp_allocator)
		if phys_err != nil || !phys_ok {
			fmt.eprintfln("mapconv: cannot read collision SMD %q; the model has no collision", phys_path)
		} else {
			pieces = studio.smd_pieces(phys_tris, context.temp_allocator)
		}
	}
	compiled, err := studio.compile(studio.Model{
		name        = qc.model_name,
		body        = qc.body,
		cdmaterials = qc.cdmaterials,
		surfaceprop = qc.surfaceprop,
		triangles   = triangles,
		collision   = pieces,
	})
	if err != .None {
		fmt.eprintfln("mapconv: %q: cannot compile: %v", args.input, err)
		os.exit(1)
	}
	defer studio.compiled_destroy(&compiled)

	stem := qc.model_name
	if strings.has_suffix(strings.to_lower(stem, context.temp_allocator), ".mdl") {
		stem = stem[:len(stem) - 4]
	}
	base, _ := filepath.join({args.output, stem}, context.temp_allocator)
	_ = os.make_directory_all(filepath.dir(base))
	write :: proc(path: string, data: []u8) {
		if os.write_entire_file(path, data) != nil {
			fmt.eprintfln("mapconv: cannot write %q", path)
			os.exit(2)
		}
	}
	write(fmt.tprintf("%s.mdl", base), compiled.mdl)
	write(fmt.tprintf("%s.vvd", base), compiled.vvd)
	for kind, i in studio.VTX_KINDS {
		write(fmt.tprintf("%s.%s.vtx", base, kind), compiled.vtx[i])
	}

	phy_note := ""
	if len(pieces) > 0 {
		phy, stats, perr := studio.compile_collision(studio.Collision{
			name        = filepath.stem(qc.collision),
			surfaceprop = qc.surfaceprop,
			pieces      = pieces,
		}, compiled.checksum)
		if perr != .None {
			fmt.eprintfln("mapconv: %q: no collision: %v", qc.collision, perr)
		} else {
			write(fmt.tprintf("%s.phy", base), phy)
			delete(phy)
			phy_note = fmt.tprintf(", collision %d pieces (%d dropped), %d points", stats.pieces, stats.dropped, stats.points)
		}
	}
	if !args.quiet {
		fmt.printfln("wrote %s.mdl: %d vertices, %d meshes, %d triangles%s", base, compiled.vertices, compiled.meshes, len(triangles), phy_note)
	}
}
