// Actor properties: the transforms every map needs.
//
// With the state-frame prelude understood (see object.odin), an actor's tagged
// properties are finally reachable: Location is a Vector struct, Rotation a
// Rotator struct (three 32-bit angle units), DrawScale a float. Mesh references
// live in the actor's component, which is a second object.
package ue3

import "core:fmt"
import "core:strings"
import "../diag"

Actor_Info :: struct {
	export_index: int,
	class_name:   string,
	location:     [3]f32,
	rotation:     [3]i32, // Pitch, Yaw, Roll in UE3 rotator units
	draw_scale:   f32,
	has_location: bool,
	has_rotation: bool,
	has_draw_scale: bool,
	// scale is the mesh-local scale the engine draws with: DrawScale times
	// DrawScale3D on the actor, times Scale and Scale3D on its component.
	scale:          [3]f32,
	// StaticMeshComponent or another component reference, when present.
	component_index: i32,
	has_component:   bool,
	// Mesh asset name resolved through the component, when it has one.
	mesh_name:       string,
	// Import index of that mesh (negative FPackageIndex) and the content package
	// its outer chain points at, used to fetch the geometry.
	mesh_import:     i32,
	mesh_package:    string,
	// Light data, from the component or (as a fallback) the actor itself.
	brightness:      f32,
	light_color:     [4]u8, // FColor is stored B, G, R, A
	has_brightness:  bool,
	has_light_color: bool,
	radius:          f32,
	inner_cone:      f32, // radians, as Unreal stores it
	outer_cone:      f32,
	has_radius:      bool,
	has_inner_cone:  bool,
	has_outer_cone:  bool,
}

read_actor_info :: proc(
	pkg: ^Package,
	export_index: int,
	allocator := context.allocator,
) -> (info: Actor_Info, d: diag.Diagnostics) {
	d = diag.init()
	info.export_index = export_index
	if export_index < 0 || export_index >= len(pkg.exports) {
		diag.err(&d, "ue3.bad-export", fmt.aprintf("export index %d out of range", export_index))
		return
	}
	e := pkg.exports[export_index]
	info.class_name = export_class_name(pkg, e)
	head, head_d := read_object_head(pkg, e, allocator)
	if diag.has_errors(&head_d) {
		// Ownership of the items moves to the caller: deleting them here and
		// again in the caller is a double free that kills the process.
		d = head_d
		return
	}
	defer delete(head_d.items)

	if tag, ok := find_tag(pkg, head.tags, "Location"); ok {
		if value, ok2 := tag_vec3(pkg, tag); ok2 {
			info.location = value
			info.has_location = true
		}
	}
	if tag, ok := find_tag(pkg, head.tags, "Rotation"); ok {
		if value, ok2 := tag_rotator(pkg, tag); ok2 {
			info.rotation = value
			info.has_rotation = true
		}
	}
	if tag, ok := find_tag(pkg, head.tags, "DrawScale"); ok {
		if value, ok2 := tag_f32(pkg, tag); ok2 {
			info.draw_scale = value
			info.has_draw_scale = true
		}
	}
	actor_scale3d := [3]f32{1, 1, 1}
	if tag, ok := find_tag(pkg, head.tags, "DrawScale3D"); ok {
		if value, ok2 := tag_vec3(pkg, tag); ok2 {
			actor_scale3d = value
		}
	}
	component_scale := f32(1)
	component_scale3d := [3]f32{1, 1, 1}
	for name in ([]string{"StaticMeshComponent", "BrushComponent", "LightComponent", "ParticleSystemComponent"}) {
		if tag, ok := find_tag(pkg, head.tags, name); ok {
			if value, ok2 := tag_i32(pkg, tag); ok2 && value != 0 {
				info.component_index = value
				info.has_component = true
				break
			}
		}
	}
	if info.has_component && package_index_kind(info.component_index) == .Export {
		component := int(info.component_index) - 1
		if component >= 0 && component < len(pkg.exports) {
			comp_head, comp_d := read_object_head(pkg, pkg.exports[component], allocator)
			defer delete(comp_d.items)
			if !diag.has_errors(&comp_d) {
				for name in ([]string{"StaticMesh", "SkeletalMesh", "ParticleSystem"}) {
					if tag, ok := find_tag(pkg, comp_head.tags, name); ok {
						if value, ok2 := tag_i32(pkg, tag); ok2 && value != 0 {
							info.mesh_name = package_index_name(pkg, value)
							info.mesh_import = value
							info.mesh_package, _ = import_package(pkg, value)
							break
						}
					}
				}
				read_light_properties(pkg, comp_head.tags[:], &info)
				if tag, ok := find_tag(pkg, comp_head.tags, "Scale"); ok {
					if value, ok2 := tag_f32(pkg, tag); ok2 {
						component_scale *= value
					}
				}
				if tag, ok := find_tag(pkg, comp_head.tags, "Scale3D"); ok {
					if value, ok2 := tag_vec3(pkg, tag); ok2 {
						component_scale3d = value
					}
				}
			}
		}
	}
	// Some light classes keep the values on the actor itself.
	if !info.has_brightness || !info.has_light_color {
		read_light_properties(pkg, head.tags[:], &info)
	}
	if !info.has_draw_scale {
		info.draw_scale = 1
	}
	for axis in 0..<3 {
		info.scale[axis] = info.draw_scale * actor_scale3d[axis] * component_scale * component_scale3d[axis]
	}
	return
}

// scale_is_identity reports a scale the converter can leave to the base model.
scale_is_identity :: proc(scale: [3]f32) -> bool {
	for v in scale {
		if abs(v - 1) > 0.001 {
			return false
		}
	}
	return true
}

// scale_suffix names the model variant that bakes a scale in: "" for no scale,
// "_s2" for a uniform 2, "_s1p05_1p05_0p5" per axis, "m" for a minus sign. The
// name has no '.', which the VMF model rewrite reads as "already a file path".
scale_suffix :: proc(scale: [3]f32, allocator := context.allocator) -> string {
	if scale_is_identity(scale) {
		return ""
	}
	part :: proc(v: f32) -> string {
		rounded := f32(i64(v * 1000 + (v < 0 ? -0.5 : 0.5))) / 1000
		text := fmt.tprintf("%g", rounded)
		text, _ = strings.replace_all(text, ".", "p", context.temp_allocator)
		text, _ = strings.replace_all(text, "-", "m", context.temp_allocator)
		return text
	}
	if abs(scale[0] - scale[1]) < 0.001 && abs(scale[0] - scale[2]) < 0.001 {
		return fmt.aprintf("_s%s", part(scale[0]), allocator = allocator)
	}
	return fmt.aprintf("_s%s_%s_%s", part(scale[0]), part(scale[1]), part(scale[2]), allocator = allocator)
}

// read_light_properties pulls Brightness and LightColor out of a tag list.
// LightColor is an FColor: four bytes stored B, G, R, A.
read_light_properties :: proc(pkg: ^Package, tags: []Property_Tag, info: ^Actor_Info) {
	if tag, ok := find_tag(pkg, tags, "Brightness"); ok {
		if value, ok2 := tag_f32(pkg, tag); ok2 {
			info.brightness = value
			info.has_brightness = true
		}
	}
	if tag, ok := find_tag(pkg, tags, "AttenuationRadius"); ok {
		if value, ok2 := tag_f32(pkg, tag); ok2 && value > 0 {
			info.radius = value
			info.has_radius = true
		}
	}
	if tag, ok := find_tag(pkg, tags, "InnerConeAngle"); ok {
		if value, ok2 := tag_f32(pkg, tag); ok2 && value > 0 {
			info.inner_cone = value
			info.has_inner_cone = true
		}
	}
	if tag, ok := find_tag(pkg, tags, "OuterConeAngle"); ok {
		if value, ok2 := tag_f32(pkg, tag); ok2 && value > 0 {
			info.outer_cone = value
			info.has_outer_cone = true
		}
	}
	if tag, ok := find_tag(pkg, tags, "LightColor"); ok {
		bytes := tag_bytes(pkg, tag)
		if len(bytes) >= 4 {
			info.light_color = [4]u8{bytes[0], bytes[1], bytes[2], bytes[3]}
			info.has_light_color = true
		}
	}
	return
}
