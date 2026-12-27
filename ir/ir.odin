// Package ir is the canonical, engine-independent map representation. It is the
// only type set that format adapters share; no adapter type may leak into it.
//
// Two rules shape this package:
//   - authoring data (brushes, planes, CSG operations, entities, unknown
//     properties) is preserved as authored, and
//   - evaluated data (face windings, polygons) is kept separate and marked as
//     derived, so evaluation never silently replaces the source model.
//
// docs/ir.md documents every field and its provenance.
package ir

import "../geom"
import "../xform"
import "core:strconv"
import "core:strings"

Format :: enum {
	Unknown,
	// Source 1 editable text and compiled binary.
	Source_VMF,
	Source_BSP,
	Unreal_T3D,
	// Cooked Unreal Engine 3 package (.ccmap). Import to the IR is pending;
	// the package tables are readable today (see package ue3).
	UE3_Package,
	// Text .map of the id Tech 3 family: classic or brush-primitive faces, curves.
	Quake3_MAP,
	// Text .map with Valve 220 texture axes (GoldSrc, and what q3map2 also reads).
	Valve_220,
	// Text .map of id Tech 4: brushDef3 planes and full material paths.
	Doom3_MAP,
	// Compiled id Tech 3 and relatives: IBSP 46 and 47, RBSP 1, FAKK 12. Import only.
	Quake3_BSP,
	// Compiled GoldSrc map, BSP 30. Import only.
	GoldSrc_BSP,
	// Compiled Call of Duty map, IBSP 59. Import only.
	CoD1_BSP,
	// Compiled drawing of a Doom 3 BFG map. Import only.
	Doom3_PROC,
	// Compiled S.T.A.L.K.E.R. level: a directory of files, named by its "level". Import only.
	XRay_Level,
}

format_name :: proc(f: Format) -> string {
	switch f {
	case .Unknown:
		return "unknown"
	case .Source_VMF:
		return "source1-vmf"
	case .Source_BSP:
		return "source1-bsp"
	case .Unreal_T3D:
		return "unreal3-t3d"
	case .UE3_Package:
		return "ue3-package"
	case .Quake3_MAP:
		return "idtech3-map"
	case .Valve_220:
		return "valve220"
	case .Doom3_MAP:
		return "idtech4-map"
	case .Quake3_BSP:
		return "idtech3-bsp"
	case .GoldSrc_BSP:
		return "goldsrc-bsp"
	case .CoD1_BSP:
		return "cod1-bsp"
	case .Doom3_PROC:
		return "idtech4-proc"
	case .XRay_Level:
		return "xray-level"
	}
	return "unknown"
}

// Csg_Op is the authoring operation of a brush. Formats that cannot express a
// subtractive brush lose it, and the exporter must say so.
Csg_Op :: enum {
	Add,
	Subtract,
	Intersect,
	// Deintersect keeps the part of the brush that is outside the world.
	Deintersect,
	Replace,
}

csg_op_name :: proc(op: Csg_Op) -> string {
	switch op {
	case .Add:
		return "add"
	case .Subtract:
		return "subtract"
	case .Intersect:
		return "intersect"
	case .Deintersect:
		return "deintersect"
	case .Replace:
		return "replace"
	}
	return "add"
}

Rotation :: struct {
	pitch, yaw, roll: i32,
}

// Struct_Value and Array_Value are ordered so unknown nested properties can be
// re-serialized without inventing semantics for them.
Struct_Value :: struct {
	fields: [dynamic]Property,
}

Array_Value :: struct {
	items: [dynamic]Value,
}

// Raw keeps text the current IR does not interpret. It is never parsed back.
Raw :: struct {
	text: string,
}

Value :: union {
	string,
	f64,
	i64,
	bool,
	geom.Vec3,
	Rotation,
	Struct_Value,
	Array_Value,
	Raw,
}

Property :: struct {
	key:   string,
	value: Value,
	// raw is the exact source text of the value, kept so unsupported fields
	// survive a conversion even when the typed value was not recognised.
	raw:   string,
}

Extension :: struct {
	name: string,
	data: string,
}

Material :: struct {
	name:       string,
	// width and height of the texture in texels; 0 when the asset was not looked at.
	width:      int,
	height:     int,
	extensions: [dynamic]Extension,
}

Resource_Kind :: enum {
	Unknown,
	Texture,
	Material,
	Model,
	Sound,
}

Resource :: struct {
	kind:       Resource_Kind,
	reference:  string,
	resolved:   bool,
	note:       string,
}

// TexProjection is the world-to-texel mapping of a face:
//   texel = (dot(position, u) / u_scale + u_offset,
//            dot(position, v) / v_scale + v_offset)
// u_scale and v_scale only preserve the authored Valve axis scale so a VMF
// round trip stays textually stable; the mapping itself is carried by u and v.
TexProjection :: struct {
	u, v:     geom.Vec3,
	u_offset: f64,
	v_offset: f64,
	u_scale:  f64,
	v_scale:  f64,
	rotation: f64,
	// normalized projections yield whole textures (1 = one repeat) instead of
	// texels. Brush primitives and compiled id Tech maps store them, and turning
	// one into texels needs the size of the texture (Material.width, height).
	normalized: bool,
}

default_tex_projection :: proc() -> TexProjection {
	return {u = geom.VEC3_X, v = geom.VEC3_Y, u_scale = 1, v_scale = 1}
}

// rescale_projection turns a projection from texels into whole textures or back.
rescale_projection :: proc(uv: TexProjection, normalized: bool, width, height: int) -> TexProjection {
	if uv.normalized == normalized {
		return uv
	}
	out := uv
	w, h := f64(width), f64(height)
	us := uv.u_scale == 0 ? 1 : uv.u_scale
	vs := uv.v_scale == 0 ? 1 : uv.v_scale
	if normalized {
		out.u_scale = us * w
		out.v_scale = vs * h
		out.u_offset /= w
		out.v_offset /= h
	} else {
		// Texel axes read better as unit vectors with a scale.
		lu, lv := geom.length(uv.u), geom.length(uv.v)
		if lu > 0 && lv > 0 {
			out.u = geom.div(uv.u, lu)
			out.v = geom.div(uv.v, lv)
			out.u_scale = us / (lu * w)
			out.v_scale = vs / (lv * h)
		}
		out.u_offset *= w
		out.v_offset *= h
	}
	out.normalized = normalized
	return out
}

texel_at :: proc(p: TexProjection, point: geom.Vec3) -> (u, v: f64) {
	us := p.u_scale == 0 ? 1 : p.u_scale
	vs := p.v_scale == 0 ? 1 : p.v_scale
	return geom.dot(point, p.u) / us + p.u_offset, geom.dot(point, p.v) / vs + p.v_offset
}

Winding_Source :: enum {
	// The native format stored explicit vertices (Unreal T3D polygons).
	Authored,
	// The winding was reconstructed by clipping the brush planes.
	Derived,
}

// Grid is a displaced face: (2^power + 1)^2 points over a quad. Row i runs from
// base[0] to base[1] and column j from base[0] to base[3]; the front of the surface is
// on the side of the face normal. Source calls it a displacement.
Grid :: struct {
	power:  int,
	base:   [4]geom.Vec3,
	points: [dynamic]geom.Vec3, // point (i, j) is points[i * (2^power + 1) + j]
	alphas: [dynamic]f64, // blend between the two textures of the material, 0 to 255
}

grid_side :: proc(g: ^Grid) -> int {
	return 1 << uint(g.power) + 1
}

// grid_base is where grid point (i, j) sits before being displaced.
grid_base :: proc(g: ^Grid, i, j: int) -> geom.Vec3 {
	steps := f64(int(1) << uint(g.power))
	a := geom.lerp(g.base[0], g.base[1], f64(i) / steps)
	b := geom.lerp(g.base[3], g.base[2], f64(i) / steps)
	return geom.lerp(a, b, f64(j) / steps)
}

// make_grid lays an undisplaced grid over a four-sided face. `start` picks the corner
// base[0]; the winding is counter-clockwise and the base clockwise.
make_grid :: proc(winding: []geom.Vec3, start: geom.Vec3, power: int) -> (g: ^Grid, ok: bool) {
	if len(winding) != 4 || power < 1 || power > 4 {
		return nil, false
	}
	first := 0
	for p, i in winding {
		if geom.length_sq(geom.sub(p, start)) < geom.length_sq(geom.sub(winding[first], start)) {
			first = i
		}
	}
	g = new(Grid)
	g.power = power
	for i in 0 ..< 4 {
		g.base[i] = winding[(first - i + 4) % 4]
	}
	n := grid_side(g)
	g.points = make([dynamic]geom.Vec3, n * n)
	g.alphas = make([dynamic]f64, n * n)
	for i in 0 ..< n {
		for j in 0 ..< n {
			g.points[i * n + j] = grid_base(g, i, j)
		}
	}
	return g, true
}

// Face is one planar side of a brush. `plane` is authored (or reconstructed
// from authored data); `winding` is evaluated geometry and must never be the
// only record of the face.
Face :: struct {
	plane:           geom.Plane,
	winding:         [dynamic]geom.Vec3,
	winding_source:  Winding_Source,
	uv:              TexProjection,
	material:        string,
	// surface flags as the native format spells them; 0 when not present.
	flags:           u32,
	lightmap_scale:  f64,
	smoothing_groups: int,
	// grid is set on a displaced face; the brush then only carries it.
	grid:            ^Grid,
	props:           [dynamic]Property,
	extensions:      [dynamic]Extension,
}

Brush :: struct {
	id:         string,
	op:         Csg_Op,
	// detail brushes do not split the visibility tree (func_detail in Source, a
	// content bit in id Tech 3).
	detail:     bool,
	faces:      [dynamic]Face,
	props:      [dynamic]Property,
	extensions: [dynamic]Extension,
}

// Patch_Point is one control point of a curved surface. `st` is normalised.
Patch_Point :: struct {
	position: geom.Vec3,
	st:       [2]f64,
}

// Patch is a grid of biquadratic Bezier pieces, one per 3x3 points that start at an
// even column and row; neighbours share their border. The control points are the
// authored curve: evaluating them is the exporter's business.
Patch :: struct {
	id:           string,
	width:        int, // odd, 3 or more
	height:       int, // odd, 3 or more
	points:       [dynamic]Patch_Point, // point (x, y) is points[y * width + x]
	material:     string,
	// subdivisions is the segment count per piece the source fixes (patchDef3);
	// 0 leaves it to the reader.
	subdivisions: [2]int,
	props:        [dynamic]Property,
}

Mesh_Role :: enum {
	// Both is a mesh the player sees and collides with.
	Both,
	Drawn,
	Collision,
}

Mesh_Vertex :: struct {
	position: geom.Vec3,
	normal:   geom.Vec3,
	st:       [2]f64, // normalised texture coordinate
	color:    [4]u8,
}

Mesh_Section :: struct {
	material:    string,
	first_index: int,
	index_count: int,
}

// Mesh is a set of triangles the source stores as triangles: a baked model, a level
// with no solids. It can be open, so it has no inside and never becomes a brush by
// itself. Triangles are counter-clockwise seen from the front, like face windings.
Mesh :: struct {
	id:       string,
	role:     Mesh_Role,
	vertices: [dynamic]Mesh_Vertex,
	indices:  [dynamic]u32,
	sections: [dynamic]Mesh_Section,
	props:    [dynamic]Property,
}

// Instance places a copy of a mesh: a hundred equal trees are one mesh and a hundred of
// these. The rows say where x, y and z of the mesh go, size included.
Instance :: struct {
	mesh:   int,
	rows:   [3]geom.Vec3,
	origin: geom.Vec3,
}

Entity :: struct {
	id:          string,
	class_name:  string,
	origin:      geom.Vec3,
	angles:      geom.Vec3,
	rotation:    Rotation,
	has_rotation: bool,
	props:       [dynamic]Property,
	brushes:     [dynamic]int,
	patches:     [dynamic]int,
	meshes:      [dynamic]int,
	children:    [dynamic]int,
	parent:      int,
	extensions:  [dynamic]Extension,
}

Document :: struct {
	metadata:   Metadata,
	cs:         xform.CoordinateSystem,
	brushes:    [dynamic]Brush,
	patches:    [dynamic]Patch,
	meshes:     [dynamic]Mesh,
	// instances belong to the world. A mesh they use is a model, not part of the level.
	instances:  [dynamic]Instance,
	world:      Entity,
	entities:   [dynamic]Entity,
	materials:  [dynamic]Material,
	resources:  [dynamic]Resource,
	extensions: [dynamic]Extension,
}

Metadata :: struct {
	format:     Format,
	variant:    string,
	source_path: string,
	generator:  string,
	props:      [dynamic]Property,
	notes:      [dynamic]string,
}

GENERATOR :: "mapconv 0.1.0"

init_document :: proc(format: Format, cs: xform.CoordinateSystem) -> Document {
	d := Document {
		cs = cs,
	}
	d.metadata.format = format
	d.metadata.generator = GENERATOR
	d.brushes = make([dynamic]Brush, 0, 8)
	d.entities = make([dynamic]Entity, 0, 8)
	d.materials = make([dynamic]Material, 0, 8)
	d.resources = make([dynamic]Resource, 0, 0)
	d.extensions = make([dynamic]Extension, 0, 0)
	d.metadata.props = make([dynamic]Property, 0, 4)
	d.metadata.notes = make([dynamic]string, 0, 0)
	d.world = make_entity("", "worldspawn")
	return d
}

make_entity :: proc(id, class_name: string) -> Entity {
	e := Entity {
		id         = id,
		class_name = class_name,
		parent     = -1,
	}
	e.props = make([dynamic]Property, 0, 4)
	e.brushes = make([dynamic]int, 0, 2)
	e.children = make([dynamic]int, 0, 0)
	e.extensions = make([dynamic]Extension, 0, 0)
	return e
}

make_brush :: proc(id: string, op: Csg_Op) -> Brush {
	b := Brush {
		id = id,
		op = op,
	}
	b.faces = make([dynamic]Face, 0, 6)
	b.props = make([dynamic]Property, 0, 0)
	b.extensions = make([dynamic]Extension, 0, 0)
	return b
}

make_face :: proc(plane: geom.Plane, uv: TexProjection, material: string) -> Face {
	f := Face {
		plane          = plane,
		uv             = uv,
		material       = material,
		winding_source = .Derived,
		lightmap_scale = 16,
	}
	f.winding = make([dynamic]geom.Vec3, 0, 4)
	f.props = make([dynamic]Property, 0, 0)
	f.extensions = make([dynamic]Extension, 0, 0)
	return f
}

add_brush :: proc(d: ^Document, b: Brush) -> int {
	append(&d.brushes, b)
	return len(d.brushes) - 1
}

add_entity :: proc(d: ^Document, e: Entity) -> int {
	append(&d.entities, e)
	return len(d.entities) - 1
}

add_patch :: proc(d: ^Document, p: Patch) -> int {
	append(&d.patches, p)
	return len(d.patches) - 1
}

add_mesh :: proc(d: ^Document, m: Mesh) -> int {
	append(&d.meshes, m)
	return len(d.meshes) - 1
}

// add_material records a material name once and returns its index.
add_material :: proc(d: ^Document, known: ^map[string]int, name: string) -> int {
	if index, ok := known[name]; ok {
		return index
	}
	append(&d.materials, Material{name = name})
	known[name] = len(d.materials) - 1
	return len(d.materials) - 1
}

// instanced marks the meshes that are placed by instances.
instanced :: proc(d: ^Document) -> []bool {
	out := make([]bool, len(d.meshes))
	for i in d.instances {
		out[i.mesh] = true
	}
	return out
}

// move_solids shifts everything an entity owns, textures included. Compiled maps store
// a model with an origin around that origin.
move_solids :: proc(d: ^Document, e: ^Entity, by: geom.Vec3) {
	if by == geom.VEC3_ZERO {
		return
	}
	for i in e.brushes {
		for &face in d.brushes[i].faces {
			face.plane.dist += geom.dot(face.plane.normal, by)
			for &p in face.winding {
				p = geom.add(p, by)
			}
			u, v := texel_at(face.uv, by)
			face.uv.u_offset = 2 * face.uv.u_offset - u
			face.uv.v_offset = 2 * face.uv.v_offset - v
			if face.grid != nil {
				for &p in face.grid.base {
					p = geom.add(p, by)
				}
				for &p in face.grid.points {
					p = geom.add(p, by)
				}
			}
		}
	}
	for i in e.patches {
		for &p in d.patches[i].points {
			p.position = geom.add(p.position, by)
		}
	}
	for i in e.meshes {
		for &v in d.meshes[i].vertices {
			v.position = geom.add(v.position, by)
		}
	}
}

// WORLD_EXTENT bounds every map this toolkit reads (id Tech 4 allows 131072).
WORLD_EXTENT :: 262144.0

// derive_windings evaluates every face polygon from the brush planes and returns how
// many faces do not survive the clipping (bevels, redundant planes).
derive_windings :: proc(b: ^Brush) -> (clipped: int) {
	planes := brush_planes(b)
	defer delete(planes)
	bounds := geom.Aabb{{-WORLD_EXTENT, -WORLD_EXTENT, -WORLD_EXTENT}, {WORLD_EXTENT, WORLD_EXTENT, WORLD_EXTENT}}
	for &face, i in b.faces {
		face.winding = geom.brush_face_winding(planes[:], i, bounds)
		face.winding_source = .Derived
		if len(face.winding) < 3 {
			clipped += 1
		}
	}
	return
}

// brush_planes returns the outward planes of a brush, one per face.
brush_planes :: proc(b: ^Brush) -> [dynamic]geom.Plane {
	planes := make([dynamic]geom.Plane, 0, len(b.faces))
	for f in b.faces {
		append(&planes, f.plane)
	}
	return planes
}

// brush_bounds derives the bounds from face windings, falling back to the plane
// intersections when a face has no evaluated winding.
brush_bounds :: proc(b: ^Brush, fallback_radius: f64 = 64) -> geom.Aabb {
	points := make([dynamic]geom.Vec3, 0, 16)
	defer delete(points)
	for f in b.faces {
		for v in f.winding {
			append(&points, v)
		}
	}
	if len(points) == 0 {
		// No evaluated geometry: intersect every triple of planes to keep the
		// estimate independent from the face order.
		planes := brush_planes(b)
		defer delete(planes)
		max_dist := 0.0
		for pl in planes {
			max_dist = max(max_dist, abs(pl.dist))
			for i in 0 ..< len(planes) {
				for j in i + 1 ..< len(planes) {
					for k in j + 1 ..< len(planes) {
						if p, ok := plane_intersection(planes[i], planes[j], planes[k]); ok {
							inside := true
							for other in planes {
								if geom.plane_distance(other, p) > 1 {
									inside = false
									break
								}
							}
							if inside {
								append(&points, p)
							}
						}
					}
				}
			}
		}
		if len(points) == 0 {
			// A bound that certainly contains the brush: every plane is at most
			// `max_dist` from the origin along its normal.
			radius := max(max_dist * 4 + 64, fallback_radius)
			return {{-radius, -radius, -radius}, {radius, radius, radius}}
		}
	}
	return geom.aabb_from_points(points[:])
}

plane_intersection :: proc(a, b, c: geom.Plane) -> (geom.Vec3, bool) {
	bc := geom.cross(b.normal, c.normal)
	denom := geom.dot(a.normal, bc)
	if abs(denom) < geom.GEOM_EPSILON {
		return geom.VEC3_ZERO, false
	}
	ca := geom.cross(c.normal, a.normal)
	ab := geom.cross(a.normal, b.normal)
	return geom.div(
		geom.add(geom.add(geom.mul(bc, a.dist), geom.mul(ca, b.dist)), geom.mul(ab, c.dist)),
		denom,
	), true
}

// property helpers -----------------------------------------------------------

push_property :: proc(props: ^[dynamic]Property, key: string, value: Value, raw := "") {
	append(props, Property{key = key, value = value, raw = raw})
}

find_property :: proc(props: []Property, key: string) -> (^Property, bool) {
	for i in 0 ..< len(props) {
		if props[i].key == key {
			return &props[i], true
		}
	}
	return nil, false
}

property_string :: proc(props: []Property, key: string) -> (string, bool) {
	if p, ok := find_property(props, key); ok {
		if s, sok := p.value.(string); sok {
			return s, true
		}
	}
	return "", false
}

property_f64 :: proc(props: []Property, key: string) -> (f64, bool) {
	if p, ok := find_property(props, key); ok {
		#partial switch v in p.value {
		case f64:
			return v, true
		case i64:
			return f64(v), true
		case string:
			return parse_f64_loose(v)
		}
	}
	return 0, false
}

property_vec3 :: proc(props: []Property, key: string) -> (geom.Vec3, bool) {
	if p, ok := find_property(props, key); ok {
		if v, vok := p.value.(geom.Vec3); vok {
			return v, true
		}
		if s, sok := p.value.(string); sok {
			return parse_vec3_loose(s)
		}
	}
	return geom.VEC3_ZERO, false
}

// parse_f64_loose and parse_vec3_loose accept the text shapes both formats use
// for values the adapter did not type ("1,2,3" and "x y z").
parse_f64_loose :: proc(s: string) -> (f64, bool) {
	v, ok := strconv.parse_f64(strings.trim_space(s))
	return v, ok
}

parse_vec3_loose :: proc(s: string) -> (geom.Vec3, bool) {
	text := strings.trim(strings.trim_space(s), "()")
	fields := strings.fields(text, context.temp_allocator)
	if len(fields) < 3 {
		fields = strings.split(text, ",", context.temp_allocator)
	}
	if len(fields) < 3 {
		return geom.VEC3_ZERO, false
	}
	values: [3]f64
	for i in 0 ..< 3 {
		v, ok := strconv.parse_f64(strings.trim_space(fields[i]))
		if !ok {
			return geom.VEC3_ZERO, false
		}
		values[i] = v
	}
	return {values[0], values[1], values[2]}, true
}

document_bounds :: proc(d: ^Document) -> geom.Aabb {
	points := make([dynamic]geom.Vec3, 0, 64)
	defer delete(points)
	for &b in d.brushes {
		a := brush_bounds(&b)
		for c in geom.aabb_corners(a) {
			append(&points, c)
		}
	}
	for patch in d.patches {
		for point in patch.points {
			append(&points, point.position)
		}
	}
	for mesh in d.meshes {
		for vertex in mesh.vertices {
			append(&points, vertex.position)
		}
	}
	if len(points) == 0 {
		return {{0, 0, 0}, {0, 0, 0}}
	}
	return geom.aabb_from_points(points[:])
}

brush_count :: proc(d: ^Document) -> int {
	return len(d.brushes)
}

// entity_class_count counts entities per class name, used by inspect.
entity_class_count :: proc(d: ^Document) -> map[string]int {
	m := make(map[string]int, 8)
	for e in d.entities {
		m[e.class_name] += 1
	}
	m[d.world.class_name] += 1
	return m
}

// concat joins string parts without requiring compile-time constants.
concat :: proc(parts: ..string) -> string {
	return strings.concatenate(parts)
}
