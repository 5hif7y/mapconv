package quake

import "core:math"
import "../geom"
import "../ir"

// base_axes picks the axis plane a classic face projects its texture along. The first
// of floor, ceiling, +X, -X, +Y, -Y wins a tie.
base_axes :: proc(normal: geom.Vec3) -> (s, t: geom.Vec3, axis: int) {
	TIE :: 0.0001
	best := abs(normal.z)
	s, t, axis = {1, 0, 0}, {0, -1, 0}, 2
	if abs(normal.x) > best + TIE {
		best = abs(normal.x)
		s, t, axis = {0, 1, 0}, {0, 0, -1}, 0
	}
	if abs(normal.y) > best + TIE {
		s, t, axis = {1, 0, 0}, {0, 0, -1}, 1
	}
	return
}

// classic_projection builds the texel mapping of "shift shift rotate scale scale".
classic_projection :: proc(normal: geom.Vec3, shift: [2]f64, rotate: f64, scale: [2]f64) -> ir.TexProjection {
	s, t, _ := base_axes(normal)
	sin, cos := sin_cos_degrees(rotate)
	return {
		u        = geom.sub(geom.mul(s, cos), geom.mul(t, sin)),
		v        = geom.add(geom.mul(s, sin), geom.mul(t, cos)),
		u_offset = shift[0],
		v_offset = shift[1],
		u_scale  = scale[0] == 0 ? 1 : scale[0],
		v_scale  = scale[1] == 0 ? 1 : scale[1],
		rotation = rotate,
	}
}

// sin_cos_degrees is exact at quarter turns, which is what most faces use.
sin_cos_degrees :: proc(degrees: f64) -> (sin, cos: f64) {
	turn := math.mod(degrees, 360)
	if turn < 0 {
		turn += 360
	}
	switch turn {
	case 0:
		return 0, 1
	case 90:
		return 1, 0
	case 180:
		return 0, -1
	case 270:
		return -1, 0
	}
	return math.sin(math.to_radians(turn)), math.cos(math.to_radians(turn))
}

Classic :: struct {
	shift:  [2]f64,
	rotate: f64,
	scale:  [2]f64,
}

// flatten moves a texture vector into the axis plane. Points of a face satisfy
// normal . p = dist, so adding a multiple of the normal only moves the offset.
flatten :: proc(plane: geom.Plane, axis: int, vector: geom.Vec3, scale, offset: f64) -> (geom.Vec3, f64) {
	v := geom.div(vector, scale == 0 ? 1 : scale)
	k := geom.component(v, axis) / geom.component(plane.normal, axis)
	return geom.sub(v, geom.mul(plane.normal, k)), offset + k * plane.dist
}

// to_classic expresses a texel projection as shift, rotation and scale. It fails when
// the texture is sheared in the axis plane the classic form projects along.
to_classic :: proc(plane: geom.Plane, uv: ir.TexProjection) -> (out: Classic, ok: bool) {
	s, t, axis := base_axes(plane.normal)
	if abs(geom.component(plane.normal, axis)) < geom.GEOM_EPSILON {
		return {}, false
	}
	u, u_offset := flatten(plane, axis, uv.u, uv.u_scale, uv.u_offset)
	v, v_offset := flatten(plane, axis, uv.v, uv.v_scale, uv.v_offset)
	us, ut := geom.dot(u, s), geom.dot(u, t)
	vs, vt := geom.dot(v, s), geom.dot(v, t)
	ul, vl := math.hypot(us, ut), math.hypot(vs, vt)
	if ul < 1e-9 || vl < 1e-9 || abs(us * vs + ut * vt) > 1e-4 * ul * vl {
		return {}, false
	}
	// u = (cos, -sin) / scale_x and v = (sin, cos) / scale_y. Half a turn can also be
	// spelled with negative scales; keep the authored rotation when it fits.
	rotate := math.to_degrees(math.atan2(-ut, us))
	sx := 1 / ul
	if turned := math.mod(rotate - uv.rotation, 360); abs(abs(turned) - 180) < 1e-3 {
		rotate += 180
		sx = -sx
	}
	if whole := math.round(rotate); abs(whole - rotate) < 1e-4 {
		rotate = whole
	}
	rotate = math.mod(rotate, 360)
	sin, cos := sin_cos_degrees(rotate)
	sy := (vs * sin + vt * cos) >= 0 ? 1 / vl : -1 / vl
	return {shift = {u_offset, v_offset}, rotate = rotate, scale = {sx, sy}}, true
}

// nearest_classic straightens a sheared texture: u keeps its direction and size, v the part
// of it square to u, and both keep their value in the middle of the face.
nearest_classic :: proc(plane: geom.Plane, uv: ir.TexProjection, middle: geom.Vec3) -> Classic {
	s, t, axis := base_axes(plane.normal)
	u, _ := flatten(plane, axis, uv.u, uv.u_scale, uv.u_offset)
	v, _ := flatten(plane, axis, uv.v, uv.v_scale, uv.v_offset)
	us, ut := geom.dot(u, s), geom.dot(u, t)
	ul := math.hypot(us, ut)
	if ul < 1e-9 {
		return {scale = {0.5, 0.5}}
	}
	across := (geom.dot(v, t) * us - geom.dot(v, s) * ut) / ul
	if abs(across) < 1e-9 {
		across = ul
	}
	straight := uv
	straight.u = geom.mul(geom.add(geom.mul(s, us), geom.mul(t, ut)), 1 / ul)
	straight.v = geom.mul(geom.add(geom.mul(s, -ut), geom.mul(t, us)), 1 / ul)
	straight.u_scale, straight.v_scale = 1 / ul, 1 / across
	straight.u_offset, straight.v_offset = 0, 0
	a, b := ir.texel_at(uv, middle)
	c, d := ir.texel_at(straight, middle)
	straight.u_offset, straight.v_offset = a - c, b - d
	out, _ := to_classic(plane, straight)
	return out
}

// primitive_axes are the face axes a brush primitive's 2x3 matrix is written in.
primitive_axes :: proc(n: geom.Vec3) -> (x, y: geom.Vec3) {
	flat := math.hypot(n.x, n.y)
	if flat < 1e-6 {
		// The yaw of a floor or a ceiling is zero.
		return {0, 1, 0}, {n.z > 0 ? 1 : -1, 0, 0}
	}
	cz, sz := n.x / flat, n.y / flat
	return {-sz, cz, 0}, {n.z * cz, n.z * sz, -flat}
}

// primitive_projection builds the normalised mapping of "( ( a b c ) ( d e f ) )".
primitive_projection :: proc(normal: geom.Vec3, m: [6]f64) -> ir.TexProjection {
	x, y := primitive_axes(normal)
	return {
		u          = geom.add(geom.mul(x, m[0]), geom.mul(y, m[1])),
		v          = geom.add(geom.mul(x, m[3]), geom.mul(y, m[4])),
		u_offset   = m[2],
		v_offset   = m[5],
		u_scale    = 1,
		v_scale    = 1,
		normalized = true,
	}
}

to_primitive :: proc(plane: geom.Plane, uv: ir.TexProjection) -> [6]f64 {
	x, y := primitive_axes(plane.normal)
	row :: proc(plane: geom.Plane, x, y, vector: geom.Vec3, scale, offset: f64) -> [3]f64 {
		v := geom.div(vector, scale == 0 ? 1 : scale)
		// The part along the normal is constant over the face.
		return {geom.dot(v, x), geom.dot(v, y), offset + geom.dot(v, plane.normal) * plane.dist}
	}
	u := row(plane, x, y, uv.u, uv.u_scale, uv.u_offset)
	v := row(plane, x, y, uv.v, uv.v_scale, uv.v_offset)
	return {u[0], u[1], u[2], v[0], v[1], v[2]}
}
