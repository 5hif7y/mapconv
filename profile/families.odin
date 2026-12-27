package profile

import "core:strings"

// Family tables connect the names of one engine family with Source 1's, which is the
// common language: a conversion between two other families goes through it.
Family :: struct {
	name:         string,
	// classes: the first row with a given Source class is the one used on the way back.
	classes:      []Mapping,
	// tools: textures with a meaning to the compiler, without a directory.
	tools:        []Mapping,
	// tool_dirs are the directories those textures live in; the first one is written.
	tool_dirs:    []string,
	// sky_words mark a sky texture when they appear in its name.
	sky_words:    []string,
	// spawn_height is how far above the floor a spawn point's origin sits. Source and
	// its descendants stand the player on the origin.
	spawn_height: f64,
}

ID_TECH_3_CLASSES := []Mapping {
	{"info_player_deathmatch", "info_player_deathmatch", ""},
	{"info_player_start", "info_player_start", ""},
	{"team_CTF_redspawn", "info_player_terrorist", "red team spawn"},
	{"team_CTF_bluespawn", "info_player_counterterrorist", "blue team spawn"},
	{"team_CTF_redplayer", "info_player_terrorist", "red team initial spawn"},
	{"team_CTF_blueplayer", "info_player_counterterrorist", "blue team initial spawn"},
	{"info_player_siegeteam1", "info_player_terrorist", "first siege team"},
	{"info_player_siegeteam2", "info_player_counterterrorist", "second siege team"},
	{"info_player_intermission", "point_viewcontrol", "intermission camera"},
	{"light", "light", ""},
	{"lightJunior", "light", "RTCW light that only affects models"},
	{"dlight", "light", "dynamic light"},
	{"misc_model", "prop_static", "the model asset is not converted"},
	{"misc_model_static", "prop_static", "the model asset is not converted"},
	{"misc_gamemodel", "prop_static", "the model asset is not converted"},
	{"misc_model_breakable", "prop_dynamic", "the model asset is not converted"},
	{"func_group", "", "editor grouping"},
	{"func_static", "func_brush", ""},
	{"func_wall", "func_brush", ""},
	{"func_door", "func_door", ""},
	{"func_door_rotating", "func_door_rotating", ""},
	{"func_rotatingdoor", "func_door_rotating", ""},
	{"func_button", "func_button", ""},
	{"func_plat", "func_plat", ""},
	{"func_train", "func_train", ""},
	{"func_rotating", "func_rotating", ""},
	{"func_bobbing", "func_brush", "the bobbing motion is not converted"},
	{"func_pendulum", "func_brush", "the swinging motion is not converted"},
	{"func_breakable", "func_breakable", ""},
	{"func_glass", "func_breakable", "glass"},
	{"func_explosive", "func_breakable", "the explosion is not converted"},
	{"func_explodeobject", "func_breakable", "the explosion is not converted"},
	{"script_mover", "func_brush", "scripted motion is not converted"},
	{"script_object", "func_brush", "scripted motion is not converted"},
	{"func_usable", "func_brush", "the use action is not converted"},
	{"func_timer", "logic_timer", "targets are not converted to outputs"},
	{"trigger_multiple", "trigger_multiple", ""},
	{"trigger_once", "trigger_once", ""},
	{"trigger_hurt", "trigger_hurt", ""},
	{"trigger_push", "trigger_push", "Quake aims it at a target, Source gives it a direction and a speed"},
	{"trigger_teleport", "trigger_teleport", ""},
	{"trigger_always", "logic_auto", "targets are not converted to outputs"},
	{"misc_teleporter_dest", "info_teleport_destination", ""},
	{"target_position", "info_target", ""},
	{"info_notnull", "info_target", ""},
	{"info_null", "info_null", ""},
	{"target_speaker", "ambient_generic", "the sound asset is not converted"},
	{"target_relay", "logic_relay", "targets are not converted to outputs"},
	{"path_corner", "path_corner", ""},
	{"props_skyportal", "sky_camera", "3D skybox origin"},
	{"misc_skyportal", "sky_camera", "3D skybox origin"},
}

ID_TECH_3_TOOLS := []Mapping {
	{"caulk", "TOOLS/TOOLSNODRAW", ""},
	{"nodraw", "TOOLS/TOOLSNODRAW", ""},
	{"nodrawnonsolid", "TOOLS/TOOLSNODRAW", ""},
	{"nodraw_solid", "TOOLS/TOOLSNODRAW", ""},
	{"caulk_nonsolid", "TOOLS/TOOLSNODRAW", ""},
	{"invisible", "TOOLS/TOOLSINVISIBLE", ""},
	{"clip", "TOOLS/TOOLSPLAYERCLIP", ""},
	{"full_clip", "TOOLS/TOOLSCLIP", ""},
	{"physics_clip", "TOOLS/TOOLSCLIP", ""},
	{"clip_metal", "TOOLS/TOOLSPLAYERCLIP", ""},
	{"blockplayer", "TOOLS/TOOLSPLAYERCLIP", ""},
	{"slick", "TOOLS/TOOLSPLAYERCLIP", ""},
	{"clipmonster", "TOOLS/TOOLSNPCCLIP", ""},
	{"monster", "TOOLS/TOOLSNPCCLIP", ""},
	{"blocknpc", "TOOLS/TOOLSNPCCLIP", ""},
	{"do_not_enter", "TOOLS/TOOLSNPCCLIP", ""},
	{"donotenter", "TOOLS/TOOLSNPCCLIP", ""},
	{"weapclip", "TOOLS/TOOLSBLOCKBULLETS", ""},
	{"clipweap", "TOOLS/TOOLSBLOCKBULLETS", ""},
	{"clipweap_metal", "TOOLS/TOOLSBLOCKBULLETS", ""},
	{"clipweap_wood", "TOOLS/TOOLSBLOCKBULLETS", ""},
	{"clipmissile", "TOOLS/TOOLSBLOCKBULLETS", ""},
	{"missileclip", "TOOLS/TOOLSBLOCKBULLETS", ""},
	{"ladder", "TOOLS/TOOLSINVISIBLELADDER", ""},
	{"trigger", "TOOLS/TOOLSTRIGGER", ""},
	{"hint", "TOOLS/TOOLSHINT", ""},
	{"skip", "TOOLS/TOOLSSKIP", ""},
	{"origin", "TOOLS/TOOLSORIGIN", ""},
	{"areaportal", "TOOLS/TOOLSAREAPORTAL", ""},
	{"ai_nosight", "TOOLS/TOOLSBLOCK_LOS", ""},
	// These are read by the bot tools, the light compiler or the game code only.
	{"nodrop", "TOOLS/TOOLSTRIGGER", "volume without collision"},
	{"clusterportal", "TOOLS/TOOLSTRIGGER", "volume without collision"},
	{"lightgrid", "TOOLS/TOOLSTRIGGER", "volume without collision"},
	{"weatherzone", "TOOLS/TOOLSTRIGGER", "volume without collision"},
	{"inside", "TOOLS/TOOLSTRIGGER", "volume without collision"},
	{"camera", "TOOLS/TOOLSTRIGGER", "volume without collision"},
}

GOLDSRC_CLASSES := []Mapping {
	{"info_player_deathmatch", "info_player_deathmatch", ""},
	{"info_player_start", "info_player_start", ""},
	{"info_player_deathmatch", "info_player_terrorist", "Counter-Strike's terrorist spawn"},
	{"info_player_start", "info_player_counterterrorist", "Counter-Strike's counter-terrorist spawn"},
	{"func_wall", "func_brush", ""},
	{"func_wall", "func_wall", ""},
	{"func_illusionary", "func_illusionary", ""},
	{"func_monsterclip", "func_clip_vphysics", "stops monsters only in GoldSrc"},
	{"env_glow", "env_sprite", ""},
	{"cycler", "prop_dynamic", "the model asset is not converted"},
	{"cycler", "prop_static", "GoldSrc has no static model entity"},
	{"cycler_sprite", "env_sprite", ""},
	{"multi_manager", "logic_relay", "targets are not converted to outputs"},
	{"trigger_auto", "logic_auto", "targets are not converted to outputs"},
	{"func_pushable", "func_physbox", ""},
	{"info_bigmomma", "info_target", ""},
	{"infodecal", "infodecal", ""},
}

GOLDSRC_TOOLS := []Mapping {
	{"null", "TOOLS/TOOLSNODRAW", ""},
	{"bevel", "TOOLS/TOOLSNODRAW", ""},
	{"clip", "TOOLS/TOOLSPLAYERCLIP", ""},
	{"aaatrigger", "TOOLS/TOOLSTRIGGER", ""},
	{"hint", "TOOLS/TOOLSHINT", ""},
	{"skip", "TOOLS/TOOLSSKIP", ""},
	{"origin", "TOOLS/TOOLSORIGIN", ""},
	{"sky", "TOOLS/TOOLSSKYBOX", ""},
	{"black", "TOOLS/TOOLSBLACK", ""},
}

ID_TECH_4_CLASSES := []Mapping {
	{"info_player_start", "info_player_start", ""},
	{"info_player_deathmatch", "info_player_deathmatch", ""},
	{"info_player_team", "info_player_deathmatch", "team spawn"},
	{"light", "light", ""},
	{"func_static", "func_brush", ""},
	{"func_static", "prop_static", "the model asset is not converted"},
	{"func_door", "func_door", ""},
	{"func_mover", "func_brush", "scripted motion is not converted"},
	{"func_rotating", "func_rotating", ""},
	{"func_fracture", "func_breakable", ""},
	{"trigger_multiple", "trigger_multiple", ""},
	{"trigger_once", "trigger_once", ""},
	{"trigger_hurt", "trigger_hurt", ""},
	{"trigger_teleporter", "trigger_teleport", ""},
	{"info_null", "info_null", ""},
	{"target_null", "info_target", ""},
	{"target_relay", "logic_relay", "targets are not converted to outputs"},
	{"speaker", "ambient_generic", "the sound asset is not converted"},
}

ID_TECH_4_TOOLS := []Mapping {
	{"caulk", "TOOLS/TOOLSNODRAW", ""},
	{"nodraw", "TOOLS/TOOLSNODRAW", ""},
	{"nodrawsolid", "TOOLS/TOOLSNODRAW", ""},
	{"clip", "TOOLS/TOOLSCLIP", ""},
	{"player_clip", "TOOLS/TOOLSPLAYERCLIP", ""},
	{"monster_clip", "TOOLS/TOOLSNPCCLIP", ""},
	{"full_clip", "TOOLS/TOOLSCLIP", ""},
	{"moveable_clip", "TOOLS/TOOLSTRIGGER", "stops movable objects only"},
	{"ik_clip", "TOOLS/TOOLSTRIGGER", "stops feet only"},
	{"trigger", "TOOLS/TOOLSTRIGGER", ""},
	{"trigonce", "TOOLS/TOOLSTRIGGER", ""},
	{"trigmulti", "TOOLS/TOOLSTRIGGER", ""},
	{"trighurt", "TOOLS/TOOLSTRIGGER", ""},
	{"visportal", "TOOLS/TOOLSHINT", "visibility portal"},
	{"ladder", "TOOLS/TOOLSINVISIBLELADDER", ""},
	{"black", "TOOLS/TOOLSBLACK", ""},
	{"skybox", "TOOLS/TOOLSSKYBOX", ""},
}

FAMILY_ID_TECH_3 := Family {
	name         = "idtech3",
	classes      = ID_TECH_3_CLASSES,
	tools        = ID_TECH_3_TOOLS,
	tool_dirs    = {"common/", "system/"},
	sky_words    = {"skies/", "/sky", "sky_"},
	spawn_height = 24,
}

FAMILY_GOLDSRC := Family {
	name         = "goldsrc",
	classes      = GOLDSRC_CLASSES,
	tools        = GOLDSRC_TOOLS,
	tool_dirs    = {""},
	spawn_height = 36,
}

FAMILY_ID_TECH_4 := Family {
	name      = "idtech4",
	classes   = ID_TECH_4_CLASSES,
	tools     = ID_TECH_4_TOOLS,
	tool_dirs = {"textures/common/", "textures/editor/"},
	sky_words = {"/skies/"},
}

// family_class looks a class up in one direction. `found` with an empty target means the
// entity itself disappears and what it owns goes to the world. Only classes that keep
// both name and meaning in GoldSrc and Source are listed when they change something.
family_class :: proc(f: ^Family, class_name: string, to_source: bool) -> (target, note: string, found: bool) {
	for m in f.classes {
		if to_source && strings.equal_fold(m.source_class, class_name) {
			return m.target_class, m.note, true
		}
		if !to_source && strings.equal_fold(m.target_class, class_name) {
			return m.source_class, m.note, true
		}
	}
	return "", "", false
}

// family_tool_to_source returns the Source tool texture a native one stands for.
family_tool_to_source :: proc(f: ^Family, material: string) -> (string, bool) {
	for dir in f.tool_dirs {
		if len(material) <= len(dir) || !strings.equal_fold(material[:len(dir)], dir) {
			continue
		}
		name := material[len(dir):]
		for m in f.tools {
			if strings.equal_fold(m.source_class, name) {
				return m.target_class, true
			}
		}
		// Quake 3 ladders and one-way clips carry a direction in the name.
		if f.name == "idtech3" && strings.has_prefix(name, "slip_") {
			return "TOOLS/TOOLSPLAYERCLIP", true
		}
	}
	return "", false
}

family_tool_from_source :: proc(f: ^Family, material: string) -> (string, bool) {
	for m in f.tools {
		if strings.equal_fold(m.target_class, material) {
			return strings.concatenate({f.tool_dirs[0], m.source_class}), true
		}
	}
	if strings.has_prefix(strings.to_upper(material, context.temp_allocator), "TOOLS/") && f.name != "goldsrc" {
		return strings.concatenate({f.tool_dirs[0], "caulk"}), true
	}
	return "", false
}

is_sky :: proc(f: ^Family, material: string) -> bool {
	lower := strings.to_lower(material, context.temp_allocator)
	for word in f.sky_words {
		if strings.contains(lower, word) {
			return true
		}
	}
	return false
}
