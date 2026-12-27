package ue3

import "core:strings"
import "core:testing"

// Picks a $basetexture the way read_material_texture does, from a name list.
@(private = "file")
pick :: proc(material: string, names: []string) -> string {
	best := ""
	best_score := min(int)
	for name in names {
		if looks_like_normal(name) || looks_like_mask(name) {
			continue
		}
		if score := diffuse_score(material, name); score > best_score {
			best_score = score
			best = name
		}
	}
	return best
}

// Reference lists as arena01 stores them (ReferencedTextures, in order).
@(test)
test_basetexture_skips_detail_noise_and_cubemaps :: proc(t: ^testing.T) {
	testing.expect_value(t, pick("M_stad_ground_sand", {"sand_02_nm", "T_fx_fractal8_n", "floor_mask", "sand_detail", "sand_02", "stadium_grass", "sand_01"}), "sand_02")
	testing.expect_value(t, pick("M_pipe_01", {"T_pipe_01_n", "T_fx_noise2_na", "T_stadium_leaking", "T_pipe_01_cs", "T_generic_polished1_c"}), "T_pipe_01_cs")
	testing.expect_value(t, pick("M_plastic_gray02", {"T_fx_noise2_na", "T_decal_poolM", "plastic_gray", "CUBE_generic_spot1"}), "plastic_gray")
	testing.expect_value(t, pick("m_stadium_celling", {"rust_detail", "stadium_celling"}), "stadium_celling")
	testing.expect_value(t, pick("M_DELOSVILLE", {"rust_detail", "T_plastic_03_ca"}), "T_plastic_03_ca")
}

@(test)
test_na_suffix_is_a_normal_map :: proc(t: ^testing.T) {
	testing.expect(t, looks_like_normal("T_fx_noise2_na"))
	testing.expect(t, !looks_like_normal("T_plastic_03_ca"))
}

// A detail layer reaches the VMT as a multiplied $detail at the material's tiling.
@(test)
test_vmt_carries_the_detail_layer :: proc(t: ^testing.T) {
	info := Material_Texture {
		material_name = "m_stadium_celling",
		texture_name  = "stadium_celling",
		has_texture   = true,
		detail_name   = "rust_detail",
		has_detail    = true,
		detail_scale  = 0.25,
	}
	vmt := material_vmt(info)
	defer delete(vmt)
	testing.expect(t, strings.contains(vmt, "\"$detail\" \"rust_detail\""))
	testing.expect(t, strings.contains(vmt, "\"$detailscale\" \"0.25\""))
	testing.expect(t, strings.contains(vmt, "\"$detailblendmode\" \"8\""))
}
