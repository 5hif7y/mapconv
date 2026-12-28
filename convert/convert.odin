// Package convert orchestrates format adapters: it imports into the canonical
// IR, applies explicit transformations and mapping profiles, serializes through
// the target adapter and collects diagnostics for everything that was
// approximated, kept opaquely or dropped.
package convert

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:sort"
import "core:strings"
import "../bsp"
import "../diag"
import "../geom"
import "../ir"
import "../cod1bsp"
import "../codzone"
import "../d4proc"
import "../hlbsp"
import "../q3bsp"
import "../quake"
import "../profile"
import "../t3d"
import "../ue3"
import "../vmf"
import "../xray"
import "../xform"

Options :: struct {
	// from and to are format overrides; Unknown means "detect".
	from:             ir.Format,
	to:               ir.Format,
	profile_name:     string,
	// keep_source_ids tries to keep authored ids in the output.
	keep_source_ids:  bool,
	// report_materials emits one note per material that was preserved by name.
	report_materials: bool,
	// models turns baked meshes into static props and returns their files.
	models: bool,
	// sizes is a list of "name width height" lines (tools/texture_sizes.py).
	sizes: string,
}

DEFAULT_OPTIONS :: Options {
	keep_source_ids  = true,
	report_materials = true,
}

Result :: struct {
	output:        string,
	doc:           ir.Document,
	diagnostics:   diag.Diagnostics,
	models:        []Model_File, // files that go with the output
	source_format: ir.Format,
	target_format: ir.Format,
	// ok is false only when a hard error prevented producing output.
	ok:            bool,
}

format_from_extension :: proc(path: string) -> ir.Format {
	lower := strings.to_lower(path)
	switch {
	case strings.has_suffix(lower, ".vmf"):
		return .Source_VMF
	case strings.has_suffix(lower, ".bsp"):
		return .Source_BSP
	case strings.has_suffix(lower, ".t3d"):
		return .Unreal_T3D
	case strings.has_suffix(lower, ".ccmap"):
		return .UE3_Package
	case strings.has_suffix(lower, ".ff"):
		return .CoD_Zone
	case strings.has_suffix(lower, ".map"):
		return .Quake3_MAP
	case strings.has_suffix(lower, ".bproc"):
		return .Doom3_PROC
	}
	return .Unknown
}

// detect_format prefers the file extension and falls back to content sniffing so
// that mislabelled files still import (with a note).
detect_format :: proc(path: string, contents: string) -> (format: ir.Format, by_content: bool) {
	by_extension := format_from_extension(path)
	head := contents
	if len(head) > 4096 {
		head = head[:4096]
	}
	if by_extension != .Unknown {
		// A .bsp may still be a Quake or GoldSrc file; the signature decides.
		if by_extension == .Source_BSP {
			if len(contents) >= 4 && contents[:4] == "VBSP" {
				return .Source_BSP, false
			}
			if q3bsp.detect(transmute([]u8)contents) != .None {
				return .Quake3_BSP, false
			}
			if cod1bsp.detect(transmute([]u8)contents) {
				return .CoD1_BSP, false
			}
			if hlbsp.detect(transmute([]u8)contents) {
				return .GoldSrc_BSP, false
			}
			return .Unknown, false
		}
		if by_extension == .Quake3_MAP {
			// The .map dialects share the extension; the first face tells them apart.
			return quake.detect(contents), false
		}
		if by_extension == .UE3_Package {
			// Package tag 0x9E2A83C1, little-endian: C1 83 2A 9E.
			if has_package_tag(contents) {
				return .UE3_Package, false
			}
			return .Unknown, false
		}
		return by_extension, false
	}
	if xray.detect(transmute([]u8)contents) {
		return .XRay_Level, true
	}
	lower := strings.to_lower(head)
	// Content sniffing only runs when the extension says nothing.
	if has_package_tag(contents) {
		return .UE3_Package, true
	}
	if strings.contains(lower, "begin map") {
		return .Unreal_T3D, true
	}
	if strings.contains(lower, "versioninfo") && strings.contains(lower, "world") {
		return .Source_VMF, true
	}
	return .Unknown, false
}

// has_package_tag reports whether the contents start with the UE3 package magic
// (0x9E2A83C1) in little-endian order.
has_package_tag :: proc(contents: string) -> bool {
	if len(contents) < 4 {
		return false
	}
	return contents[0] == 0xC1 && contents[1] == 0x83 && contents[2] == 0x2A && contents[3] == 0x9E
}

SUPPORTED_FORMATS :: []ir.Format{ir.Format.Source_VMF, ir.Format.Source_BSP, ir.Format.Unreal_T3D}

is_supported :: proc(f: ir.Format) -> bool {
	return f != .Unknown
}

// Compiled formats are import-only: mapconv does not contain a BSP compiler.
is_target_supported :: proc(f: ir.Format) -> bool {
	#partial switch f {
	case .Source_VMF, .Unreal_T3D, .Quake3_MAP, .CoD1_MAP, .Valve_220, .Doom3_MAP:
		return true
	}
	return false
}

// Engine groups formats that share an authoring model, so their entity classes and
// properties cross over without mapping.
Engine :: enum {
	Unknown,
	Source,
	Unreal,
	GoldSrc,
	IdTech3,
	IdTech4,
	XRay,
}

engine_of :: proc(f: ir.Format) -> Engine {
	switch f {
	case .Source_VMF, .Source_BSP:
		return .Source
	case .Valve_220, .GoldSrc_BSP:
		return .GoldSrc
	case .Quake3_MAP, .CoD1_MAP, .Quake3_BSP, .CoD1_BSP, .CoD_Zone:
		return .IdTech3
	case .Doom3_MAP, .Doom3_PROC:
		return .IdTech4
	case .Unreal_T3D, .UE3_Package:
		return .Unreal
	case .XRay_Level:
		return .XRay
	case .Unknown:
		return .Unknown
	}
	return .Unknown
}

// frame_of is the coordinate system a target format is written in.
frame_of :: proc(f: ir.Format) -> xform.CoordinateSystem {
	#partial switch f {
	case .Unreal_T3D, .UE3_Package:
		return xform.unreal_3()
	case .Quake3_MAP, .CoD1_MAP, .Valve_220, .Doom3_MAP, .Quake3_BSP:
		return quake.frame_of(f)
	case .GoldSrc_BSP:
		return quake.frame_of(.Valve_220)
	case .CoD1_BSP, .CoD_Zone:
		return quake.frame_of(.Quake3_MAP)
	case .Doom3_PROC:
		return quake.frame_of(.Doom3_MAP)
	case .XRay_Level:
		return xform.x_ray()
	}
	return xform.source_1()
}

// import_only runs the importer for a single format without any target, used by
// `inspect` and `validate` (which must also work for import-only formats).
import_only :: proc(data: []u8, source_path: string, opts: Options) -> (ir.Document, diag.Diagnostics) {
	contents := string(data)
	format := opts.from
	d := diag.init()
	if format == .Unknown {
		detected, _ := detect_format(source_path, contents)
		format = detected
	}
	#partial switch format {
	case .Source_VMF:
		return vmf.import_document(contents, source_path)
	case .Source_BSP:
		return bsp.import_document(data, source_path)
	case .Unreal_T3D:
		return t3d.import_document(contents, source_path)
	case .UE3_Package:
		return ue3.import_document(data, source_path)
	case .Quake3_MAP, .CoD1_MAP, .Valve_220, .Doom3_MAP:
		return quake.import_document(contents, source_path, format)
	case .Quake3_BSP:
		return q3bsp.import_document(data, source_path)
	case .GoldSrc_BSP:
		return hlbsp.import_document(data, source_path)
	case .CoD1_BSP:
		return cod1bsp.import_document(data, source_path)
	case .CoD_Zone:
		return codzone.import_document(data, source_path)
	case .Doom3_PROC:
		return d4proc.import_document(data, source_path)
	case .XRay_Level:
		return xray.import_document(data, source_path)
	case:
		diag.err(&d, "convert.unsupported-source", ir.concat("no importer for format ", ir.format_name(format)), source_path)
		doc := ir.init_document(.Unknown, xform.source_1())
		return doc, d
	}
}

convert_text :: proc(contents, source_path: string, opts: Options) -> Result {
	return convert_bytes(transmute([]u8)contents, source_path, opts)
}

// SEAL_HALF is the inner half size of the skybox shell seal_world builds.
SEAL_HALF :: f64(15000)

// SEAL_ID_PREFIX names the six slabs seal_world adds, so a reader of the result
// can tell them from converted geometry.
SEAL_ID_PREFIX :: "mapconv-seal-"

// drop_outside_world removes point entities whose origin lies outside the
// sealed volume. vbsp reports any of them as a leak, and a leaked map gets no
// portal file, so vvis and vrad never run: industrial01 has 33 such props
// (background buildings, islands, a lighthouse, up to x = 25742), while
// Source's world ends at +/-16384. Source would draw them in a 3D skybox; the
// converter has none yet, so they are dropped and counted.
drop_outside_world :: proc(doc: ^ir.Document, d: ^diag.Diagnostics) -> int {
	kept := 0
	dropped := 0
	for i in 0 ..< len(doc.entities) {
		e := doc.entities[i]
		o := e.origin
		outside := abs(o.x) > SEAL_HALF || abs(o.y) > SEAL_HALF || abs(o.z) > SEAL_HALF
		if outside && len(e.brushes) == 0 {
			dropped += 1
			continue
		}
		doc.entities[kept] = e
		kept += 1
	}
	resize(&doc.entities, kept)
	if dropped > 0 {
		diag.warn(
			d,
			"convert.outside-world",
			fmt.aprintf("dropped %d point entit(ies) outside the +/-%.0f world shell (vbsp would report a leak)", dropped, SEAL_HALF),
		)
	}
	return dropped
}

// convert_bytes is the entry point for binary formats too (BSP).
// Source needs a sealed world; UE3 levels are open and mesh based. Build a
// hollow skybox shell (six slabs) around the converted bounds: a solid box
// would fill the playable space instead of enclosing it.
seal_world :: proc(doc: ^ir.Document, pad: f64) {
	// UE3 levels place most geometry in static meshes, whose extents are not in
	// the brush windings or the actor origins. Sizing the shell from those alone
	// lets it cut through meshes, which shows up as flat surfaces slicing the
	// map. Source's world is limited to +/-16384, so a fixed shell that encloses
	// that volume is always safe.
	half := SEAL_HALF
	add_shell(doc, {-half, -half, -half}, {half, half, half}, pad)
}

// SHELL_ROOM is left between a level and the shell around it, for models whose size is not
// known.
SHELL_ROOM :: f64(1024)

// content_box is the box a shell needs to hold the level. It is no larger than that:
// compilers divide the empty space in blocks, and dmap runs out of stack with 27,000.
content_box :: proc(doc: ^ir.Document) -> (low, high: geom.Vec3) {
	l, h := world_bounds(doc)
	if !(l.x <= h.x && abs(l.x) < 1e9) {
		l, h = {}, {}
		if len(doc.entities) > 0 {
			o := doc.entities[0].origin
			l, h = {o.x, o.y, o.z}, {o.x, o.y, o.z}
		}
	}
	for e in doc.entities {
		for v, axis in ([3]f64{e.origin.x, e.origin.y, e.origin.z}) {
			l[axis], h[axis] = min(l[axis], v), max(h[axis], v)
		}
	}
	return {l.x - SHELL_ROOM, l.y - SHELL_ROOM, l.z - SHELL_ROOM}, {h.x + SHELL_ROOM, h.y + SHELL_ROOM, h.z + SHELL_ROOM}
}

// add_shell builds the six slabs, `pad` thick, around the box from lo to hi.
add_shell :: proc(doc: ^ir.Document, lo, hi: geom.Vec3, pad: f64) {
	add_box :: proc(doc: ^ir.Document, a, b: geom.Vec3) {
		brush := ir.Brush{id = fmt.aprintf("%s%d", SEAL_ID_PREFIX, len(doc.brushes)), op = .Add}
		brush.faces = make([dynamic]ir.Face, 0, 6)
		uy := geom.Vec3{0, 1, 0}; uz := geom.Vec3{0, 0, 1}; ux := geom.Vec3{1, 0, 0}
		add := proc(brush: ^ir.Brush, n: geom.Vec3, d: f64, p0, p1, p2, p3: geom.Vec3, u, v: geom.Vec3) {
			face := ir.Face {
				plane = geom.Plane{normal = n, dist = d},
				material = "TOOLS/TOOLSSKYBOX",
				uv = ir.TexProjection{u = u, v = v, u_scale = 0.25, v_scale = 0.25},
				lightmap_scale = 16,
			}
			face.winding = make([dynamic]geom.Vec3, 0, 4)
			append(&face.winding, p0, p1, p2, p3)
			append(&brush.faces, face)
		}
		add(&brush, {1, 0, 0}, b.x, {b.x, a.y, a.z}, {b.x, b.y, a.z}, {b.x, b.y, b.z}, {b.x, a.y, b.z}, uy, uz)
		add(&brush, {-1, 0, 0}, -a.x, {a.x, b.y, a.z}, {a.x, a.y, a.z}, {a.x, a.y, b.z}, {a.x, b.y, b.z}, uy, uz)
		add(&brush, {0, 1, 0}, b.y, {b.x, b.y, a.z}, {a.x, b.y, a.z}, {a.x, b.y, b.z}, {b.x, b.y, b.z}, ux, uz)
		add(&brush, {0, -1, 0}, -a.y, {a.x, a.y, a.z}, {b.x, a.y, a.z}, {b.x, a.y, b.z}, {a.x, a.y, b.z}, ux, uz)
		add(&brush, {0, 0, 1}, b.z, {a.x, a.y, b.z}, {b.x, a.y, b.z}, {b.x, b.y, b.z}, {a.x, b.y, b.z}, ux, uy)
		add(&brush, {0, 0, -1}, -a.z, {a.x, b.y, a.z}, {b.x, b.y, a.z}, {b.x, a.y, a.z}, {a.x, a.y, a.z}, ux, uy)
		append(&doc.brushes, brush)
		append(&doc.world.brushes, len(doc.brushes) - 1)
	}
	o_lo := geom.Vec3{lo.x - pad, lo.y - pad, lo.z - pad}
	o_hi := geom.Vec3{hi.x + pad, hi.y + pad, hi.z + pad}
	add_box(doc, {o_lo.x, o_lo.y, o_lo.z}, {lo.x, o_hi.y, o_hi.z})
	add_box(doc, {hi.x, o_lo.y, o_lo.z}, {o_hi.x, o_hi.y, o_hi.z})
	add_box(doc, {lo.x, o_lo.y, o_lo.z}, {hi.x, lo.y, o_hi.z})
	add_box(doc, {lo.x, hi.y, o_lo.z}, {hi.x, o_hi.y, o_hi.z})
	add_box(doc, {lo.x, lo.y, o_lo.z}, {hi.x, hi.y, lo.z})
	add_box(doc, {lo.x, lo.y, hi.z}, {hi.x, hi.y, o_hi.z})
}

convert_bytes :: proc(data: []u8, source_path: string, opts: Options) -> Result {
	contents := string(data)
	res: Result
	res.diagnostics = diag.init()
	res.source_format = opts.from
	if res.source_format == .Unknown {
		detected, by_content := detect_format(source_path, contents)
		res.source_format = detected
		if by_content {
			diag.info(
				&res.diagnostics,
				"io.format-sniffed",
				ir.concat("format detected from content: ", ir.format_name(detected)),
				source_path,
			)
		}
	}
	res.target_format = opts.to
	if !is_supported(res.source_format) {
		diag.err(
			&res.diagnostics,
			"convert.unsupported-source",
			ir.concat("no importer for format ", ir.format_name(res.source_format)),
			source_path,
		)
		return res
	}
	if !is_target_supported(res.target_format) {
		diag.err(
			&res.diagnostics,
			"convert.unsupported-target",
			ir.concat("no exporter for format ", ir.format_name(res.target_format)),
			source_path,
		)
		return res
	}

	// 1. Import into the IR.
	#partial switch res.source_format {
	case .Source_VMF:
		res.doc, res.diagnostics = vmf.import_document(contents, source_path)
	case .Source_BSP:
		res.doc, res.diagnostics = bsp.import_document(data, source_path)
	case .Unreal_T3D:
		res.doc, res.diagnostics = t3d.import_document(contents, source_path)
	case .UE3_Package:
		res.doc, res.diagnostics = ue3.import_document(data, source_path)
	case .Quake3_MAP, .CoD1_MAP, .Valve_220, .Doom3_MAP:
		res.doc, res.diagnostics = quake.import_document(contents, source_path, res.source_format)
	case .Quake3_BSP:
		res.doc, res.diagnostics = q3bsp.import_document(data, source_path)
	case .GoldSrc_BSP:
		res.doc, res.diagnostics = hlbsp.import_document(data, source_path)
	case .CoD1_BSP:
		res.doc, res.diagnostics = cod1bsp.import_document(data, source_path)
	case .CoD_Zone:
		res.doc, res.diagnostics = codzone.import_document(data, source_path)
	case .Doom3_PROC:
		res.doc, res.diagnostics = d4proc.import_document(data, source_path)
	case .XRay_Level:
		res.doc, res.diagnostics = xray.import_document(data, source_path)
	case:
		return res
	}
	if diag.has_errors(&res.diagnostics) {
		return res
	}
	if opts.sizes != "" {
		read_sizes(&res.doc, opts.sizes, &res.diagnostics)
	}
	if res.source_format == .UE3_Package {
		add_sublevel_spawns(&res.doc, source_path, &res.diagnostics)
	}

	// 2. Coordinate and unit transformation, only when the frames differ.
	if engine_of(res.source_format) != engine_of(res.target_format) {
		target_cs := frame_of(res.target_format)
		transform, ok := xform.transform_between(res.doc.cs, target_cs)
		if !ok {
			diag.err(&res.diagnostics, "convert.transform", "cannot build a transform between the two coordinate systems", source_path)
			return res
		}
		diag.info(
			&res.diagnostics,
			"convert.transform",
			transform_note(res.doc.cs, target_cs, transform),
			source_path,
		)
		apply_transform(&res.doc, transform, target_cs, &res.diagnostics)
	}

	if res.target_format != .Unreal_T3D {
		split_concave(&res.doc, &res.diagnostics)
	}

	// 3a. Every family but Source and Unreal goes through Source's names.
	source_engine, target_engine := engine_of(res.source_format), engine_of(res.target_format)
	source_family, target_family := family_of(source_engine), family_of(target_engine)
	if res.target_format == .CoD1_MAP {
		target_family = &profile.FAMILY_COD1
	}
	crossing := source_engine != target_engine
	if crossing {
		drop_lost_solids(&res.doc, &res.diagnostics)
	}
	if crossing && source_family != nil {
		to_source(&res.doc, source_family, source_engine, &res.diagnostics)
	}

	// 3. Entity mapping through the profile. With no explicit profile, pick the
	// direction that matches the engines so cross-engine conversions map by
	// default.
	profile_name := opts.profile_name
	if profile_name == "" {
		if source_engine == .Unreal && target_engine != .Unreal {
			profile_name = "unreal3-to-source1"
		} else if source_engine != .Unreal && target_engine == .Unreal {
			profile_name = "source1-to-unreal3"
		}
	}
	prof, found := profile.by_name(profile_name)
	if !found {
		diag.warn(&res.diagnostics, "convert.unknown-profile", ir.concat("unknown profile '", profile_name, "'; no entity mapping applied"), source_path)
	}
	if crossing && (source_engine == .Unreal || target_engine == .Unreal) {
		map_entities(&res.doc, prof, &res.diagnostics)
		// Unreal's properties become Source's; a further family starts from those.
		properties_for := source_engine == .Unreal ? ir.Format.Source_VMF : res.target_format
		map_entity_properties(&res.doc, prof, properties_for, &res.diagnostics)
	}
	if crossing && target_family != nil {
		bring_logic_inside(&res.doc, &res.diagnostics)
		if source_engine == .Unreal || len(res.doc.brushes) == 0 {
			// These levels are not closed by solids, and every compiler here wants them so.
			// Their worlds are larger than Source's, so the shell grows and nothing is dropped.
			low, high := content_box(&res.doc)
			add_shell(&res.doc, low, high, 1024)
		}
		from_source(&res.doc, target_family, target_engine, &res.diagnostics)
	}
	if crossing && (target_engine == .Source || target_engine == .GoldSrc || target_engine == .IdTech3) {
		limit_switched_lights(&res.doc, &res.diagnostics)
	}
	if res.target_format == .Source_VMF && crossing && source_engine != .Unreal {
		center_world(&res.doc, &res.diagnostics)
	}
	if res.target_format == .Valve_220 && crossing {
		// GoldSrc sends places within 4096 units of the middle. A larger map is centered too: its
		// compiler goes further.
		center_world(&res.doc, &res.diagnostics, GOLDSRC_HALF)
	}
	if res.target_format == .Source_VMF && crossing {
		tool_patches_to_brushes(&res.doc, &res.diagnostics)
	}
	if opts.models && res.target_format == .Source_VMF {
		spare_patches_to_meshes(&res.doc, &res.diagnostics)
	}
	if opts.models && len(res.doc.meshes) > 0 && (res.target_format == .Quake3_MAP || res.target_format == .CoD1_MAP || res.target_format == .Doom3_MAP) {
		res.models = meshes_to_ase(&res.doc, source_path, res.target_format, &res.diagnostics)
	}
	if opts.models && res.target_format == .Source_VMF {
		low, high := world_bounds(&res.doc)
		spare: []int
		structural := 0
		if crossing {
			spare, structural = spare_brushes(&res.doc, &res.diagnostics)
		}
		if len(res.doc.meshes) + len(spare) > 0 {
			res.models = meshes_to_models(&res.doc, source_path, &res.diagnostics, spare)
		}
		if structural > 0 && source_engine != .Unreal {
			close_world(&res.doc, low, high, &res.diagnostics)
		}
	}
	if crossing {
		mend_projections(&res.doc, &res.diagnostics)
	}
	fit_target(&res)

	// 3b. Source model paths. UE3 mesh references carry "<package>/<mesh>"; the
	// matching .mdl comes from studiomdl on the QC/SMD pair that `extract`
	// writes. Brush models ("*1") and already-qualified paths are left alone.
	if res.target_format == .Source_VMF {
		for &entity in res.doc.entities {
			for &prop in entity.props {
				if prop.key != "model" {
					continue
				}
				text, is_string := prop.value.(string)
				if !is_string || !strings.contains(text, "/") {
					continue
				}
				// Other engines name their own model file; the converted one keeps its path.
				bare := text
				for extension in ([]string{".lwo", ".ase", ".ma", ".md3", ".mdc", ".mds", ".mdr", ".tik", ".glm"}) {
					if len(bare) > len(extension) && strings.equal_fold(bare[len(bare) - len(extension):], extension) {
						bare = bare[:len(bare) - len(extension)]
					}
				}
				if strings.contains(bare, ".") {
					continue
				}
				if bare != text {
					bare = strings.trim_prefix(bare, "models/")
				}
				path := fmt.aprintf("models/mapconv/%s.mdl", bare)
				prop.value = path
				prop.raw = path
			}
		}
	}

	// 3c. What a compilable Source map needs and a foreign level does not have. A
	// Source map converted to VMF is already sealed, has its own sky, spawns and
	// prop keys, and must come out as authored.
	if res.target_format == .Source_VMF && crossing {
		// vbsp resolves skybox materials from worldspawn's skyname; UE3 maps
		// carry no such key, so pick a sky that ships with the destination.
		has_sky := false
		for prop in res.doc.world.props {
			if prop.key == "skyname" {
				has_sky = true
			}
		}
		if !has_sky {
			append(&res.doc.world.props, ir.Property{key = "skyname", value = "sky_cs15_daylight01_hdr", raw = "sky_cs15_daylight01_hdr"})
		}
		// The other families compile their maps closed, as Source does, but some levels
		// have no solids at all.
		if source_engine == .Unreal || len(res.doc.brushes) == 0 {
			seal_world(&res.doc, 1024)
			drop_outside_world(&res.doc, &res.diagnostics)
		}
		bring_logic_inside(&res.doc, &res.diagnostics)
		assign_team_spawns(&res.doc, &res.diagnostics, source_engine == .Unreal ? SPAWN_LIFT : 0)
		make_props_solid(&res.doc)
	}

	// 4. Validation of what is about to be written.
	validate_document(&res.doc, &res.diagnostics)
	if engine_of(res.source_format) != engine_of(res.target_format) {
		report_surface_loss(&res.doc, res.target_format, &res.diagnostics)
	}

	// 5. Serialize.
	#partial switch res.target_format {
	case .Source_VMF:
		res.output = vmf.export_document(&res.doc, &res.diagnostics)
	case .Unreal_T3D:
		res.output = t3d.export_document(&res.doc, &res.diagnostics)
	case .Quake3_MAP, .CoD1_MAP, .Valve_220, .Doom3_MAP:
		res.output = quake.export_document(&res.doc, &res.diagnostics, res.target_format)
	case:
		return res
	}

	if opts.report_materials {
		report_materials(&res.doc, &res.diagnostics)
	}
	summary_note(&res.doc, res.source_format, res.target_format, &res.diagnostics)
	res.ok = !diag.has_errors(&res.diagnostics)
	return res
}

// LOST is farther than any world of the engines here reaches.
LOST :: 262144.0

// drop_lost_solids leaves out solids of the world that no engine reaches: three maps of
// Doom 3 have one, 1.6 million units away, which their own compiler ignores.
drop_lost_solids :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	sift :: proc(doc: ^ir.Document, list: ^[dynamic]int) -> (dropped: int) {
		kept := 0
		for number in list {
			lost := false
			for &face in doc.brushes[number].faces {
				n := face.plane.normal
				// Behind this plane, everything is past the edge.
				lost ||= max(abs(n.x), abs(n.y), abs(n.z)) > 0.9999 && face.plane.dist < -LOST
			}
			if lost {
				dropped += 1
				continue
			}
			list[kept] = number
			kept += 1
		}
		resize(list, kept)
		return
	}
	n := sift(doc, &doc.world.brushes)
	entities := 0
	for &e in doc.entities {
		dropped := sift(doc, &e.brushes)
		n += dropped
		if dropped > 0 && len(e.brushes) + len(e.patches) + len(e.meshes) == 0 {
			continue // it was nothing else
		}
		doc.entities[entities] = e
		entities += 1
	}
	resize(&doc.entities, entities)
	if n > 0 {
		diag.warn(dg, "convert.lost-solids", fmt.aprintf("%d solid(s) more than %.0f units away were left out", n, LOST))
	}
}

// limit_switched_lights keeps the names of as many lights as the compilers of Source, GoldSrc
// and Quake 3 let the game switch: a light with a name is one, and past the limit they stop.
limit_switched_lights :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	MOST :: 32
	names := make(map[string]bool)
	defer delete(names)
	always_on := 0
	for &e in doc.entities {
		if !strings.has_prefix(e.class_name, "light") || e.class_name == "light_environment" {
			continue
		}
		name, named := ir.property_string(e.props[:], "targetname")
		if !named || name == "" || names[name] {
			continue
		}
		if len(names) < MOST {
			names[name] = true
			continue
		}
		remove_property(&e.props, "targetname")
		always_on += 1
	}
	if always_on > 0 {
		diag.warn(dg, "convert.switched-lights", fmt.aprintf("%d light(s) lost their name and stay on: compilers allow %d that can be switched", always_on, MOST))
	}
}

// bring_logic_inside moves entities whose place means nothing next to a spawn point. Other
// engines let mappers leave them outside the map, and vbsp takes any of those for a leak.
bring_logic_inside :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	inside: geom.Vec3
	found := false
	for e in doc.entities {
		if strings.has_prefix(e.class_name, "info_player_") {
			inside, found = geom.add(e.origin, geom.VEC3_Z), true
			break
		}
	}
	if !found {
		return
	}
	moved := 0
	for &e in doc.entities {
		// Doom 3's compiler skips what is marked "noflood"; no other one knows the mark.
		outside, _ := ir.property_string(e.props[:], "noflood")
		if (strings.has_prefix(e.class_name, "logic_") || strings.has_prefix(e.class_name, "math_") || e.class_name == "multisource" || outside == "1") && len(e.brushes) + len(e.patches) == 0 {
			e.origin = inside
			moved += 1
		}
	}
	if moved > 0 {
		diag.info(dg, "convert.logic-moved", fmt.aprintf("%d logic entit(ies), whose place means nothing, were put next to a spawn point so that none lies outside the map", moved))
	}
}

SOURCE_MAX_BRUSHES :: 8192

// SOURCE_HALF is where Source's world ends on each axis, less some room for the compiler.
SOURCE_HALF :: 16384.0 - 64
GOLDSRC_HALF :: 4096.0

// center_world moves a map that lies past Source's limits to the middle, when it fits.
center_world :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics, limit := SOURCE_HALF) {
	low, high := world_bounds(doc)
	by: [3]f64
	for axis in 0 ..< 3 {
		if low[axis] >= -limit && high[axis] <= limit || low[axis] > high[axis] {
			continue
		}
		if limit == SOURCE_HALF && high[axis] - low[axis] > 2 * limit {
			diag.warn(dg, "convert.world-too-large", fmt.aprintf("the map spans %.0f x %.0f x %.0f units and Source's world has 32768 on each axis; vbsp refuses it or accepts a map that is out of bounds", high.x - low.x, high.y - low.y, high.z - low.z))
			return
		}
		by[axis] = -math.round((low[axis] + high[axis]) / 2 / 64) * 64
	}
	shift := geom.Vec3{by.x, by.y, by.z}
	if shift == geom.VEC3_ZERO {
		return
	}
	ir.move_solids(doc, &doc.world, shift)
	for &instance in doc.instances {
		instance.origin = geom.add(instance.origin, shift)
	}
	for &e in doc.entities {
		ir.move_solids(doc, &e, shift)
		_, placed := ir.find_property(e.props[:], "origin")
		if placed || e.origin != geom.VEC3_ZERO || len(e.brushes) + len(e.patches) + len(e.meshes) == 0 {
			e.origin = geom.add(e.origin, shift)
		}
	}
	diag.warn(dg, "convert.world-moved", fmt.aprintf("the map lay past the target's limits and was moved by (%.0f, %.0f, %.0f)", shift.x, shift.y, shift.z))
}

// fit_target expresses curves, meshes, detail and texture units the way the target
// format can hold them, and reports what it cannot.
fit_target :: proc(res: ^Result) {
	doc, dg := &res.doc, &res.diagnostics
	#partial switch res.target_format {
	case .Source_VMF:
		patches_to_displacements(doc, dg)
		if n := details_to_entity(doc); n > 0 {
			diag.info(dg, "convert.detail-brushes", fmt.aprintf("%d detail brush(es) gathered in one func_detail", n))
		}
		if source := engine_of(res.source_format); source != .Source && source != .Unreal {
			plain_tool_projections(doc)
		}
		texel_projections(doc, dg)
		used := len(doc.world.brushes)
		for e in doc.entities {
			used += len(e.brushes)
		}
		if used > SOURCE_MAX_BRUSHES {
			diag.warn(dg, "convert.too-many-brushes", fmt.aprintf("%d brushes; Source's compiler stops at %d", used, SOURCE_MAX_BRUSHES))
		}
	case .Unreal_T3D:
		texel_projections(doc, dg)
		if len(doc.patches) > 0 {
			diag.warn(dg, "convert.patches-lost", fmt.aprintf("%d curved patch(es) have no T3D spelling and were left out", len(doc.patches)))
		}
		grids := 0
		for &brush in doc.brushes {
			for &face in brush.faces {
				grids += face.grid != nil ? 1 : 0
			}
		}
		if grids > 0 {
			diag.warn(dg, "convert.displacements-lost", fmt.aprintf("%d displacement(s) are written as their flat base", grids))
		}
	case .Quake3_MAP, .CoD1_MAP, .Doom3_MAP, .Valve_220:
		displacements_to_patches(doc, dg)
		if res.target_format == .Quake3_MAP || res.target_format == .CoD1_MAP {
			split_patches(doc, dg)
		}
		if res.target_format == .Valve_220 {
			split_round_solids(doc, dg)
			remove_splinters(doc, dg)
			single_sides(doc, dg)
			one_content(doc, dg)
			short_names(doc, dg)
		}
		if res.target_format != .Doom3_MAP {
			if n := origin_brushes(doc, res.target_format == .Valve_220 ? "origin" : "common/origin"); n > 0 {
				diag.info(dg, "convert.origin-brushes", fmt.aprintf("%d brush entit(ies) carry their pivot as an origin brush", n))
			}
		}
	}
	if len(doc.meshes) > 0 {
		triangles := 0
		for mesh in doc.meshes {
			triangles += len(mesh.indices) / 3
		}
		diag.warn(dg, "convert.meshes-not-written", fmt.aprintf("%d baked mesh(es) with %d triangles are not part of a text map and were left out; --models writes them as models for Source, id Tech 3 and Doom 3", len(doc.meshes), triangles))
	}
}

transform_note :: proc(from, to: xform.CoordinateSystem, t: xform.Transform) -> string {
	b := strings.builder_make()
	strings.write_string(&b, ir.concat(from.name, " -> ", to.name, ": "))
	if t.mirrored {
		strings.write_string(&b, "handedness mirror, ")
	}
	strings.write_string(&b, ir.concat("unit scale ", geom.f64_string(t.scale), " (", to.name, " units per ", from.name, " unit)"))
	return strings.to_string(b)
}

// apply_transform rewrites the document into the target frame. Authored windings
// are transformed; derived windings are cleared so the exporter re-evaluates them
// from the (transformed) authored planes instead of double-approximating.
apply_transform :: proc(doc: ^ir.Document, t: xform.Transform, target: xform.CoordinateSystem, dg: ^diag.Diagnostics) {
	for &brush in doc.brushes {
		for &face in brush.faces {
			if transformed, ok := xform.apply_plane(t, face.plane); ok {
				face.plane = transformed
			} else {
				diag.warn(dg, "convert.degenerate-plane", "plane becomes degenerate under the transform", brush.id)
			}
			uv, ok := xform.apply_tex_projection(t, xform.TexProjection {
				u = face.uv.u,
				v = face.uv.v,
				u_offset = face.uv.u_offset,
				v_offset = face.uv.v_offset,
				u_scale = face.uv.u_scale,
				v_scale = face.uv.v_scale,
				rotation = face.uv.rotation,
			})
			if ok {
				face.uv.u = uv.u
				face.uv.v = uv.v
				face.uv.u_offset = uv.u_offset
				face.uv.v_offset = uv.v_offset
			} else {
				diag.warn(dg, "convert.degenerate-texture-axis", "texture projection becomes degenerate under the transform", brush.id)
			}
			// Windings are affine, so clipping in one frame and transforming the
			// result is equivalent to clipping in the target frame. Transforming
			// keeps the evaluated geometry available and avoids re-deriving it from
			// planes with an estimated bound.
			if len(face.winding) >= 3 {
				face.winding = xform.apply_winding(t, face.winding[:])
			}
			if g := face.grid; g != nil {
				for &p in g.points {
					p = xform.apply_point(t, p)
				}
				for &p in g.base {
					p = xform.apply_point(t, p)
				}
				if t.mirrored {
					// Rows become columns, which turns the front around.
					n := ir.grid_side(g)
					g.base[1], g.base[3] = g.base[3], g.base[1]
					for i in 0 ..< n {
						for j in 0 ..< i {
							g.points[i * n + j], g.points[j * n + i] = g.points[j * n + i], g.points[i * n + j]
							g.alphas[i * n + j], g.alphas[j * n + i] = g.alphas[j * n + i], g.alphas[i * n + j]
						}
					}
				}
			}
		}
	}
	for &patch in doc.patches {
		for &point in patch.points {
			point.position = xform.apply_point(t, point.position)
		}
		if t.mirrored {
			// The front of a patch follows its column and row order.
			for y in 0 ..< patch.height {
				row := patch.points[y * patch.width:][:patch.width]
				for i in 0 ..< patch.width / 2 {
					row[i], row[patch.width - 1 - i] = row[patch.width - 1 - i], row[i]
				}
			}
		}
	}
	for &mesh in doc.meshes {
		for &vertex in mesh.vertices {
			vertex.position = xform.apply_point(t, vertex.position)
			vertex.normal = geom.mat3_apply(t.linear, vertex.normal)
		}
		if t.mirrored {
			for i := 0; i + 2 < len(mesh.indices); i += 3 {
				mesh.indices[i], mesh.indices[i + 2] = mesh.indices[i + 2], mesh.indices[i]
			}
		}
	}
	if inverse, ok := geom.mat3_inverse(t.linear); ok {
		for &instance in doc.instances {
			// The mesh is already in the new frame, so the turn happens there.
			rows := instance.rows
			at :: proc(rows: [3]geom.Vec3, v: geom.Vec3) -> geom.Vec3 {
				return geom.add(geom.add(geom.mul(rows[0], v.x), geom.mul(rows[1], v.y)), geom.mul(rows[2], v.z))
			}
			for axis, i in ([3]geom.Vec3{geom.VEC3_X, geom.VEC3_Y, geom.VEC3_Z}) {
				instance.rows[i] = geom.mat3_apply(t.linear, at(rows, geom.mat3_apply(inverse, axis)))
			}
			instance.origin = xform.apply_point(t, instance.origin)
		}
	}
	// Positions follow the frame change. Angles and rotators are engine semantics,
	// so they are converted by the property mapper, not here.
	transform_entity :: proc(e: ^ir.Entity, t: xform.Transform) {
		e.origin = xform.apply_point(t, e.origin)
	}
	transform_entity(&doc.world, t)
	for &entity in doc.entities {
		transform_entity(&entity, t)
	}
	doc.cs = target
}

map_entities :: proc(doc: ^ir.Document, prof: profile.Profile, dg: ^diag.Diagnostics) {
	// The new slice becomes doc.entities, so it must outlive this call.
	kept := make([dynamic]ir.Entity, 0, len(doc.entities))
	for &entity in doc.entities {
		target, mapped, note := profile.map_class(prof, entity.class_name)
		if !mapped {
				diag.warn(
					dg,
					"convert.unmapped-class",
					ir.concat("no mapping for entity class '", entity.class_name, "'; the class name is preserved"),
					entity.id,
				)
			// An unmapped class is kept as-is: its data is still the best available
			// representation, and the warning records the mismatch.
			append(&kept, entity)
			continue
		}
		if target == "" {
			if len(entity.brushes) > 0 {
				// Geometry-only actors (Unreal brush actors) have no counterpart as
				// an entity, but their solids still belong to the map.
				for brush_index in entity.brushes {
					append(&doc.world.brushes, brush_index)
				}
				diag.info(
					dg,
					"convert.entity-collapsed",
					ir.concat("entity class '", entity.class_name, "' has no target equivalent; its ", int_concat("", len(entity.brushes)), " brush(es) moved to the world"),
					entity.id,
				)
				continue
			}
			diag.info(
				dg,
				"convert.class-without-actor",
				ir.concat("source class '", entity.class_name, "' has no direct actor class: ", note),
				entity.id,
			)
			append(&kept, entity)
			continue
		}
		if target != entity.class_name {
			ir.push_property(&entity.props, "source_class", entity.class_name, entity.class_name)
			diag.info(
				dg,
				"convert.class-mapped",
				ir.concat(entity.class_name, " -> ", target, " (", note, ")"),
				entity.id,
			)
			entity.class_name = target
		}
		append(&kept, entity)
	}
	doc.entities = kept
}

report_materials :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	seen := make(map[string]int, 8)
	defer delete(seen)
	for brush in doc.brushes {
		for face in brush.faces {
			if face.material == "" {
				continue
			}
			seen[face.material] += 1
		}
	}
	names := make([dynamic]string, 0, len(seen))
	defer delete(names)
	for name in seen {
		append(&names, name)
	}
	// Diagnostics must be deterministic: sort the names before reporting.
	plain := names[:]
	sort.sort(sort.slice_interface(&plain))
	for name in names {
		diag.info(
			dg,
			"convert.material-preserved",
			ir.concat(
				"material '",
				name,
				"' kept by name on ",
				int_concat("", seen[name]),
				" face(s); no asset is converted",
			),
			name,
		)
	}
}

summary_note :: proc(doc: ^ir.Document, from, to: ir.Format, dg: ^diag.Diagnostics) {
	faces := 0
	for brush in doc.brushes {
		faces += len(brush.faces)
	}
	diag.info(
		dg,
		"convert.summary",
		ir.concat(
			ir.format_name(from),
			" -> ",
			ir.format_name(to),
			": ",
			int_concat("", len(doc.brushes)),
			" brushes, ",
			int_concat("", faces),
			" faces, ",
			int_concat("", len(doc.entities) + 1),
			" entities",
		),
	)
}

// report_surface_loss records face-level data the target format cannot store. The
// adapters deliberately do not invent equivalents for these values.
report_surface_loss :: proc(doc: ^ir.Document, target: ir.Format, dg: ^diag.Diagnostics) {
	lightmap := 0
	smoothing := 0
	flags := 0
	for brush in doc.brushes {
		for face in brush.faces {
			if face.lightmap_scale != 0 && face.lightmap_scale != 16 {
				lightmap += 1
			}
			if face.smoothing_groups != 0 {
				smoothing += 1
			}
			if face.flags != 0 {
				flags += 1
			}
		}
	}
	#partial switch target {
	case .Unreal_T3D:
		if lightmap > 0 || smoothing > 0 {
			diag.warn(
				dg,
				"convert.surface-settings-dropped",
				fmt.aprintf(
					"%d face(s) with lightmap scale and %d with smoothing groups: T3D stores neither value, so both were dropped",
					lightmap,
					smoothing,
				),
			)
		}
	case .Source_VMF:
		if flags > 0 {
			diag.warn(
				dg,
				"convert.surface-flags-dropped",
				fmt.aprintf("%d face(s) with native surface flags: VMF sides have no flag field, so they were dropped", flags),
			)
		}
	}
}

// int_concat formats an int with an optional prefix.
int_concat :: proc(prefix: string, v: int) -> string {
	return ir.concat(prefix, fmt.aprintf("%d", v))
}

// validate_document collects structural problems that would make the output
// invalid or misleading. It never mutates authored data.
validate_document :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	if len(doc.brushes) == 0 && len(doc.entities) == 0 {
		diag.warn(dg, "validate.empty-map", "the map has no geometry and no entities", doc.metadata.source_path)
	}
	planes := make([dynamic]geom.Plane, 0, 6)
	defer delete(planes)
	for &brush in doc.brushes {
		object := ir.concat("brush[", brush.id, "]")
		if len(brush.faces) < 4 {
			diag.warn(dg, "validate.brush-too-few-faces", "a convex brush needs at least four faces", object)
		}
		resize(&planes, 0)
		for &face in brush.faces {
			if !is_finite(face.plane.normal) || !is_finite_f64(face.plane.dist) {
				diag.err(dg, "validate.non-finite-plane", "plane has a non-finite normal or distance", object)
				continue
			}
			if n, ok := geom.normalize(face.plane.normal); ok {
				face.plane.normal = n
			} else {
				diag.err(dg, "validate.degenerate-plane", "plane normal has zero length", object)
			}
			append(&planes, face.plane)
			if face.material == "" {
				diag.warn(dg, "validate.face-without-material", "face has no material", object)
			}
			if face.winding_source == .Authored && len(face.winding) >= 3 {
				area := geom.polygon_area(face.winding[:])
				if area < geom.GEOM_EPSILON {
					diag.warn(dg, "validate.degenerate-winding", "authored polygon has no area", object)
				}
			}
		}
		// Convexity check on authored vertices: every vertex of the brush has to
		// stay behind every face plane (within tolerance).
		warned_non_convex := false
		for &face in brush.faces {
			if face.winding_source != .Authored || warned_non_convex {
				continue
			}
			for v in face.winding {
				for plane in planes {
					if geom.plane_distance(plane, v) > 1.0 {
						diag.warn(
							dg,
							"validate.non-convex-brush",
							"brush vertices are not inside every face plane; the brush is not a convex solid",
							object,
						)
						warned_non_convex = true
						break
					}
				}
				if warned_non_convex {
					break
				}
			}
		}
	}
	for &entity in doc.entities {
		if entity.class_name == "" {
			diag.err(dg, "validate.entity-without-class", "entity has no class name", entity.id)
		}
		if !is_finite(entity.origin) {
			diag.err(dg, "validate.non-finite-origin", "entity origin is not finite", entity.id)
		}
	}
}

is_finite :: proc(v: geom.Vec3) -> bool {
	return is_finite_f64(v.x) && is_finite_f64(v.y) && is_finite_f64(v.z)
}

is_finite_f64 :: proc(v: f64) -> bool {
	return !math.is_nan(v) && !math.is_inf(v)
}

// SPAWN_SUBLEVELS are the game-mode sublevels a geometry level's spawn points
// live in, in order of preference. CrimeCraft streams arena01.ccmap (geometry)
// with arena01_FFA / _TDM / _CTZ (spawns and mode actors); free-for-all is the
// mode normalised to Source deathmatch, so it comes first. A geometry level
// named <map>_geom (compound04_geom) has its sublevels under <map>.
SPAWN_SUBLEVELS :: []string{"_FFA", "_DM", "_TDM", "_CTF", "_HQ", "_CTZ", "_CTP", "_ROB"}

// add_sublevel_spawns copies the PlayerStart entities of a sibling game-mode
// sublevel when the level itself has none: without a spawn a Source player who
// joins a team is sent back to the menu. Sublevels share the world frame, so
// positions are used as they are.
add_sublevel_spawns :: proc(doc: ^ir.Document, source_path: string, dg: ^diag.Diagnostics) {
	for entity in doc.entities {
		if entity.class_name == "PlayerStart" {
			return
		}
	}
	dir := filepath.dir(source_path)
	ext := filepath.ext(source_path)
	full_stem := filepath.stem(source_path)
	stems := [2]string{full_stem, strings.trim_suffix(full_stem, "_geom")}
	for stem, stem_index in stems {
		if stem_index == 1 && stem == full_stem {
			break
		}
		for suffix in SPAWN_SUBLEVELS {
			path := strings.concatenate({dir, "/", stem, suffix, ext}, context.temp_allocator)
			data, err := os.read_entire_file(path, context.allocator)
			if err != nil {
				continue
			}
			sub, sub_d := ue3.import_document(data, path)
			delete(sub_d.items)
			added := 0
			for entity in sub.entities {
				if entity.class_name == "PlayerStart" {
					append(&doc.entities, entity)
					added += 1
				}
			}
			if added > 0 {
				diag.info(dg, "ue3.sublevel-spawns", fmt.aprintf("%d spawn point(s) taken from the game-mode sublevel %s%s", added, stem, suffix), source_path)
				return
			}
		}
	}
	diag.warn(dg, "ue3.no-spawns", "no PlayerStart in the level or its game-mode sublevels; players cannot spawn", source_path)
}

// SPAWN_LIFT raises Source spawn points off the floor they were placed on.
SPAWN_LIFT :: 16.0

// assign_team_spawns splits Source spawn points between the two teams. Counter-
// Strike spawns a player at its team's info_player_terrorist or
// info_player_counterterrorist and sends the player back to the menu without
// one; deathmatch uses both sets. Spawns alternate T / CT, and the first one is
// also kept as info_player_start for spectators and the server's own checks.
assign_team_spawns :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics, lift := SPAWN_LIFT) {
	count := 0
	first := -1
	for entity in doc.entities {
		// A map with team spawns of its own keeps them.
		if entity.class_name == "info_player_terrorist" || entity.class_name == "info_player_counterterrorist" {
			return
		}
	}
	for &entity, i in doc.entities {
		if entity.class_name != "info_player_start" && entity.class_name != "info_player_deathmatch" {
			continue
		}
		if first < 0 {
			first = i
		}
		entity.class_name = count % 2 == 0 ? "info_player_terrorist" : "info_player_counterterrorist"
		count += 1
	}
	if first < 0 {
		return
	}
	// UE3 puts a PlayerStart's origin where its collision cylinder sits; Source
	// tests the player hull from the origin up and rejects the spawn when it
	// starts in solid. Lifting by SPAWN_LIFT took arena01 from 85 rejected spawns
	// of 164 to 45 (32 units gave 44, so the rest are not a height problem).
	for &entity in doc.entities {
		if entity.class_name == "info_player_terrorist" || entity.class_name == "info_player_counterterrorist" {
			entity.origin.z += lift
		}
	}
	start := doc.entities[first]
	start.class_name = "info_player_start"
	append(&doc.entities, start)
	diag.info(dg, "convert.team-spawns", fmt.aprintf("%d spawn point(s) split between the terrorist and counter-terrorist teams", count), "")
}

// make_props_solid gives every prop_static "solid" "6" (VPhysics) and turns
// off self-shadowing in the light bake. Hammer always
// writes the key; vbsp reads a missing one as 0, SOLID_NONE, so the prop's .phy
// is compiled and shipped but the player walks through it (arena01's floor and
// objects, 2026-11-18).
make_props_solid :: proc(doc: ^ir.Document) {
	for &entity in doc.entities {
		if entity.class_name != "prop_static" {
			continue
		}
		has_solid := false
		for prop in entity.props {
			if prop.key == "solid" {
				has_solid = true
				break
			}
		}
		if !has_solid {
			ir.push_property(&entity.props, "solid", "6", "6")
		}
		// With per-vertex prop lighting (vrad -StaticPropLighting) a solid prop
		// shadows its own vertices: they sit on its collision surface, so every
		// ray to a light starts blocked and arena01's sand floor baked black.
		ir.push_property(&entity.props, "disableselfshadowing", "1", "1")
	}
}

// world_bounds spans the solids, curves, meshes and placed copies.
world_bounds :: proc(doc: ^ir.Document) -> (low, high: [3]f64) {
	low = {math.INF_F64, math.INF_F64, math.INF_F64}
	high = -low
	grow :: proc(low, high: ^[3]f64, p: geom.Vec3) {
		v := [3]f64{p.x, p.y, p.z}
		for axis in 0 ..< 3 {
			low[axis] = min(low[axis], v[axis])
			high[axis] = max(high[axis], v[axis])
		}
	}
	for &brush in doc.brushes {
		for &face in brush.faces {
			for p in face.winding {
				grow(&low, &high, p)
			}
		}
	}
	for &patch in doc.patches {
		for p in patch.points {
			grow(&low, &high, p.position)
		}
	}
	models := ir.instanced(doc)
	defer delete(models)
	for &mesh, i in doc.meshes {
		if models[i] {
			continue
		}
		for v in mesh.vertices {
			grow(&low, &high, v.position)
		}
	}
	for instance in doc.instances {
		grow(&low, &high, instance.origin)
	}
	return
}

// close_world puts a sky shell around a map that gave structural solids to models: those
// closed it, and vbsp writes no portal file for an open one.
close_world :: proc(doc: ^ir.Document, low, high: [3]f64, dg: ^diag.Diagnostics) {
	GAP, WALL :: 64.0, 64.0
	low, high := low, high
	for e in doc.entities {
		o := [3]f64{e.origin.x, e.origin.y, e.origin.z}
		for axis in 0 ..< 3 {
			low[axis] = min(low[axis], o[axis])
			high[axis] = max(high[axis], o[axis])
		}
	}
	for axis in 0 ..< 3 {
		low[axis] = math.floor(low[axis]) - GAP
		high[axis] = math.ceil(high[axis]) + GAP
		if low[axis] - WALL < -SOURCE_HALF || high[axis] + WALL > SOURCE_HALF {
			diag.warn(dg, "convert.world-open", "solids that close the map became models and there is no room for a shell around it; vbsp will report a leak")
			return
		}
	}
	add_shell(doc, {low.x, low.y, low.z}, {high.x, high.y, high.z}, WALL)
	diag.info(dg, "convert.world-closed", "solids that close the map became models, so six sky slabs around everything close it")
}

// mend_projections gives a plain mapping to sides whose texture has no area on them, because
// one axis runs along the normal. Compilers write that on sides nobody draws, others refuse it.
mend_projections :: proc(doc: ^ir.Document, dg: ^diag.Diagnostics) {
	mended := 0
	for &brush in doc.brushes {
		for &face in brush.faces {
			n := face.plane.normal
			area := geom.cross(face.uv.u, face.uv.v)
			if abs(geom.dot(area, n)) > 1e-4 * geom.length(face.uv.u) * geom.length(face.uv.v) {
				continue
			}
			normalized := face.uv.normalized
			switch {
			case abs(n.z) >= max(abs(n.x), abs(n.y)):
				face.uv = {u = {1, 0, 0}, v = {0, -1, 0}}
			case abs(n.x) >= abs(n.y):
				face.uv = {u = {0, 1, 0}, v = {0, 0, -1}}
			case:
				face.uv = {u = {1, 0, 0}, v = {0, 0, -1}}
			}
			scale := normalized ? f64(quake.NOMINAL_TEXTURE_SIZE) : 1
			face.uv.u_scale, face.uv.v_scale, face.uv.normalized = scale, scale, normalized
			mended += 1
		}
	}
	if mended > 0 {
		diag.info(dg, "convert.flat-mappings", fmt.aprintf("%d side(s) had a texture mapping without area on them, mostly hidden ones; they get a plain one", mended))
	}
}
