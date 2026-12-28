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
	// first is what a relative says its own way when written; its rows win over these.
	first_classes, first_tools: []Mapping,
	// tool_dirs are the directories those textures live in; the first one is written.
	tool_dirs:    []string,
	// sky is the texture written where the map had one, with its directory.
	sky:          string,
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
	{"light_environment", "light_environment", ""},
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
	// Call of Duty.
	{"mp_searchanddestroy_spawn_axis", "info_player_terrorist", "axis spawn of one mode"},
	{"mp_searchanddestroy_spawn_allied", "info_player_counterterrorist", "allied spawn of one mode"},
	{"mp_retrieval_spawn_axis", "info_player_terrorist", "axis spawn of one mode"},
	{"mp_retrieval_spawn_allied", "info_player_counterterrorist", "allied spawn of one mode"},
	{"mp_deathmatch_spawn", "info_player_deathmatch", ""},
	{"mp_teamdeathmatch_spawn", "info_player_deathmatch", "the team is chosen in play"},
	{"mp_deathmatch_intermission", "point_viewcontrol", "intermission camera"},
	{"mp_teamdeathmatch_intermission", "point_viewcontrol", "intermission camera"},
	{"mp_searchanddestroy_intermission", "point_viewcontrol", "intermission camera"},
	{"mp_retrieval_intermission", "point_viewcontrol", "intermission camera"},
	{"script_brushmodel", "func_brush", "scripted motion is not converted"},
	{"script_model", "prop_dynamic", "the model asset is not converted"},
	{"script_origin", "info_target", ""},
	{"trigger_use", "trigger_multiple", "it waits for the use key"},
	{"trigger_lookat", "trigger_look", ""},
	{"trigger_damage", "trigger_multiple", "it waits for damage"},
	// Call of Duty 4.
	{"mp_dm_spawn", "info_player_deathmatch", ""},
	{"mp_tdm_spawn", "info_player_deathmatch", "the team is chosen in play"},
	{"mp_tdm_spawn_axis_start", "info_player_terrorist", "axis spawn at the start"},
	{"mp_tdm_spawn_allies_start", "info_player_counterterrorist", "allied spawn at the start"},
	{"mp_sd_spawn_attacker", "info_player_terrorist", "spawn of one mode"},
	{"mp_sd_spawn_defender", "info_player_counterterrorist", "spawn of one mode"},
	{"mp_global_intermission", "point_viewcontrol", "intermission camera"},
	{"script_struct", "info_target", ""},
	{"trigger_radius", "trigger_multiple", "a cylinder told by its keys"},
	{"trigger_use_touch", "trigger_multiple", "it waits for the use key"},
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
	{"shotonlyclip", "TOOLS/TOOLSBLOCKBULLETS", ""},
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
	{"func_wall_toggle", "func_brush", "GoldSrc toggles it by name"},
	{"func_monsterclip", "", "monster clip in the world"},
	{"func_ladder", "", "ladder brushes in the world"},
	{"func_pendulum", "func_brush", "the swinging motion is not converted"},
	{"func_healthcharger", "func_brush", "the charger is not converted"},
	{"func_recharge", "func_brush", "the charger is not converted"},
	{"func_tank", "func_brush", "the gun is not converted"},
	{"func_tankmortar", "func_brush", "the gun is not converted"},
	{"func_tanklaser", "func_brush", "the gun is not converted"},
	{"func_tankrocket", "func_brush", "the gun is not converted"},
	{"func_guntarget", "func_brush", "the moving target is not converted"},
	{"trigger_relay", "logic_relay", "targets are not converted to outputs"},
	{"env_sprite", "env_sprite", ""},
	{"env_glow", "env_sprite", ""},
	{"cycler", "prop_dynamic", "the model asset is not converted"},
	{"cycler", "prop_static", "GoldSrc has no static model entity"},
	{"cycler_sprite", "env_sprite", ""},
	{"multi_manager", "logic_relay", "targets are not converted to outputs"},
	{"trigger_auto", "logic_auto", "targets are not converted to outputs"},
	{"func_pushable", "func_physbox", ""},
	{"info_bigmomma", "info_target", ""},
	{"infodecal", "infodecal", ""},
	// The same class in both engines: Source inherited it.
	{"light", "light", ""},
	{"light_spot", "light_spot", ""},
	{"light_environment", "light_environment", ""},
	{"func_breakable", "func_breakable", ""},
	{"func_button", "func_button", ""},
	{"func_conveyor", "func_conveyor", ""},
	{"func_door", "func_door", ""},
	{"func_door_rotating", "func_door_rotating", ""},
	{"func_friction", "func_friction", ""},
	{"func_plat", "func_plat", ""},
	{"func_platrot", "func_platrot", ""},
	{"func_rot_button", "func_rot_button", ""},
	{"func_rotating", "func_rotating", ""},
	{"func_trackautochange", "func_trackautochange", ""},
	{"func_trackchange", "func_trackchange", ""},
	{"func_tracktrain", "func_tracktrain", ""},
	{"func_traincontrols", "func_traincontrols", ""},
	{"func_train", "func_train", ""},
	{"func_water", "func_water", ""},
	{"momentary_door", "momentary_door", ""},
	{"momentary_rot_button", "momentary_rot_button", ""},
	{"trigger_autosave", "trigger_autosave", ""},
	{"trigger_changelevel", "trigger_changelevel", ""},
	{"trigger_gravity", "trigger_gravity", ""},
	{"trigger_hurt", "trigger_hurt", ""},
	{"trigger_multiple", "trigger_multiple", ""},
	{"trigger_once", "trigger_once", ""},
	{"trigger_push", "trigger_push", ""},
	{"trigger_teleport", "trigger_teleport", ""},
	{"trigger_transition", "trigger_transition", ""},
	{"ambient_generic", "ambient_generic", ""},
	{"env_beam", "env_beam", ""},
	{"env_bubbles", "env_bubbles", ""},
	{"env_explosion", "env_explosion", ""},
	{"env_fade", "env_fade", ""},
	{"env_global", "env_global", ""},
	{"env_laser", "env_laser", ""},
	{"env_message", "env_message", ""},
	{"env_shake", "env_shake", ""},
	{"env_shooter", "env_shooter", ""},
	{"env_spark", "env_spark", ""},
	{"game_text", "game_text", ""},
	{"gibshooter", "gibshooter", ""},
	{"info_intermission", "info_intermission", ""},
	{"info_landmark", "info_landmark", ""},
	{"info_node", "info_node", ""},
	{"info_node_air", "info_node_air", ""},
	{"info_null", "info_null", ""},
	{"info_target", "info_target", ""},
	{"info_teleport_destination", "info_teleport_destination", ""},
	{"multisource", "multisource", ""},
	{"path_corner", "path_corner", ""},
	{"path_track", "path_track", ""},
	{"scripted_sentence", "scripted_sentence", ""},
	{"scripted_sequence", "scripted_sequence", ""},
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
	{"clip", "TOOLS/TOOLSCLIP", ""},
}

ID_TECH_4_CLASSES := []Mapping {
	{"info_player_start", "info_player_start", ""},
	{"info_player_deathmatch", "info_player_deathmatch", ""},
	{"info_player_team", "info_player_deathmatch", "team spawn"},
	{"light", "light", ""},
	{"func_static", "func_brush", ""},
	// The importer of the family tells both uses of func_static apart.
	{"func_static_model", "prop_static", "a func_static; the model asset is not converted"},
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
	{"path_corner", "path_corner", ""},
	{"trigger_relay", "logic_relay", "targets are not converted to outputs"},
	{"trigger_count", "math_counter", "targets are not converted to outputs"},
	{"trigger_once_entityname", "trigger_once", "it waits for one entity"},
	{"trigger_entityname", "trigger_multiple", "it waits for one entity"},
	{"trigger_touch", "trigger_multiple", ""},
	{"trigger_timer", "logic_timer", "targets are not converted to outputs"},
	{"func_bobbing", "func_brush", "the bobbing motion is not converted"},
	{"func_pendulum", "func_brush", "the swinging motion is not converted"},
	{"func_plat", "func_plat", ""},
	{"func_forcefield", "func_brush", "the force is not converted"},
	{"func_damagable", "func_breakable", ""},
	{"func_splinemover", "func_brush", "scripted motion is not converted"},
	{"func_clipmodel", "func_brush", ""},
	{"func_static", "func_illusionary", ""},
	{"moveable_base", "func_physbox", ""},
	{"moveable_base_brick", "func_physbox", ""},
	{"info_player_teleport", "info_teleport_destination", ""},
	{"speaker", "ambient_generic", "the sound asset is not converted"},
}

ID_TECH_4_TOOLS := []Mapping {
	{"caulk", "TOOLS/TOOLSNODRAW", ""},
	// The first row of a Source texture is the one written. aassolid, aasobstacle and visportal
	// live in textures/editor/; the others in textures/common/.
	{"player_clip", "TOOLS/TOOLSPLAYERCLIP", ""},
	{"monster_clip", "TOOLS/TOOLSNPCCLIP", ""},
	{"full_clip", "TOOLS/TOOLSCLIP", ""},
	{"trigger", "TOOLS/TOOLSTRIGGER", ""},
	{"nodraw", "TOOLS/TOOLSNODRAW", ""},
	{"shadow", "TOOLS/TOOLSNODRAW", "it only casts a shadow"},
	{"shadow2", "TOOLS/TOOLSNODRAW", "it only casts a shadow"},
	{"collision", "TOOLS/TOOLSCLIP", ""},
	{"clip_plusmovables", "TOOLS/TOOLSCLIP", ""},
	{"entitygui", "TOOLS/TOOLSNODRAW", "a screen the entity draws"},
	{"entitygui2", "TOOLS/TOOLSNODRAW", "a screen the entity draws"},
	{"entitygui3", "TOOLS/TOOLSNODRAW", "a screen the entity draws"},
	{"cushion", "TOOLS/TOOLSPLAYERCLIP", "it softens falls"},
	{"slick", "TOOLS/TOOLSPLAYERCLIP", ""},
	{"aassolid", "TOOLS/TOOLSNPCCLIP", "monsters only"},
	{"aasobstacle", "TOOLS/TOOLSTRIGGER", "read by the navigation compiler"},
	{"trigentityname", "TOOLS/TOOLSTRIGGER", ""},
	{"trigentityname_once", "TOOLS/TOOLSTRIGGER", ""},
	{"trigtimer", "TOOLS/TOOLSTRIGGER", ""},
	{"trigrelay", "TOOLS/TOOLSTRIGGER", ""},
	{"trigfade", "TOOLS/TOOLSTRIGGER", ""},
	{"triggui", "TOOLS/TOOLSTRIGGER", ""},
	{"trigair", "TOOLS/TOOLSTRIGGER", ""},
	{"trigflashlight", "TOOLS/TOOLSTRIGGER", ""},
	{"nodrop", "TOOLS/TOOLSTRIGGER", "volume without collision"},
	{"nodrawsolid", "TOOLS/TOOLSINVISIBLE", ""},
	{"nodrawsolid", "TOOLS/TOOLSBLOCKBULLETS", ""},
	{"clip", "TOOLS/TOOLSCLIP", ""},
	{"moveable_clip", "TOOLS/TOOLSTRIGGER", "stops movable objects only"},
	{"ik_clip", "TOOLS/TOOLSTRIGGER", "stops feet only"},
	{"trigonce", "TOOLS/TOOLSTRIGGER", ""},
	{"trigmulti", "TOOLS/TOOLSTRIGGER", ""},
	{"trighurt", "TOOLS/TOOLSTRIGGER", ""},
	{"visportal", "TOOLS/TOOLSHINT", "visibility portal"},
	{"ladder", "TOOLS/TOOLSINVISIBLELADDER", ""},
	{"black", "TOOLS/TOOLSBLACK", ""},
}

FAMILY_ID_TECH_3 := Family {
	name         = "idtech3",
	classes      = ID_TECH_3_CLASSES,
	tools        = ID_TECH_3_TOOLS,
	tool_dirs    = {"common/", "system/"},
	sky          = "skies/blacksky",
	sky_words    = {"skies/", "/sky", "sky_"},
	spawn_height = 24,
}

// What Call of Duty names differently from the rest of the id Tech 3 family. The clips are
// the ones its collision maps use.
COD1_CLASSES := []Mapping {
	{"mp_deathmatch_spawn", "info_player_deathmatch", ""},
	{"mp_searchanddestroy_spawn_axis", "info_player_terrorist", "axis spawn of one mode"},
	{"mp_searchanddestroy_spawn_allied", "info_player_counterterrorist", "allied spawn of one mode"},
}

COD1_TOOLS := []Mapping {
	{"clip", "TOOLS/TOOLSCLIP", ""},
	{"clipplayer", "TOOLS/TOOLSPLAYERCLIP", ""},
	{"clipmonster", "TOOLS/TOOLSNPCCLIP", ""},
	{"clipfull", "TOOLS/TOOLSBLOCKBULLETS", "it stops shots, and everything else"},
	{"nodraw", "TOOLS/TOOLSINVISIBLE", ""},
}

FAMILY_COD1 := Family {
	name          = "cod1",
	classes       = ID_TECH_3_CLASSES,
	first_classes = COD1_CLASSES,
	tools         = ID_TECH_3_TOOLS,
	first_tools   = COD1_TOOLS,
	tool_dirs     = {"common/", "system/"},
	sky           = "sky/pegasusday",
	sky_words     = {"sky/", "skies/"},
	spawn_height  = 24,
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
	sky       = "textures/skies/desert",
	sky_words = {"/skies/", "/portal_sky"},
}

// X-Ray objects are described by scripts and configuration files. Only what a class name
// says by itself is mapped.
X_RAY_CLASSES := []Mapping {
	{"light", "light", ""},
	{"light_environment", "light_environment", ""},
	{"actor", "info_player_start", "where the player begins"},
	{"stalker", "info_target", "a character"},
	{"physic_object", "prop_physics", "the model asset is not converted"},
	{"physic_destroyable_object", "prop_physics", "the model asset is not converted"},
	{"breakable_object", "prop_physics", "the model asset is not converted"},
	{"lights_hanging_lamp", "prop_dynamic", "neither its model nor its light are converted"},
	{"level_changer", "info_target", "a passage to another level"},
	{"space_restrictor", "info_target", "a volume whose shape is not read"},
	{"graph_point", "info_node", ""},
}

FAMILY_X_RAY := Family {
	name      = "xray",
	classes   = X_RAY_CLASSES,
	tool_dirs = {""},
	sky_words = {"sky/sky"},
}

// family_class looks a class up in one direction. `found` with an empty target means the
// entity itself disappears and what it owns goes to the world. Only classes that keep
// both name and meaning in GoldSrc and Source are listed when they change something.
family_class :: proc(f: ^Family, class_name: string, to_source: bool) -> (target, note: string, found: bool) {
	if !to_source {
		for m in f.first_classes {
			if strings.equal_fold(m.target_class, class_name) {
				return m.source_class, m.note, true
			}
		}
	}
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
		// Call of Duty has a clip for each sound a step makes. What it stops is in the
		// contents of the solid, which are read next.
		if f.name == "idtech3" && dir == "common/" {
			for prefix in ([]string{"clip_", "vehicleclip"}) {
				if strings.has_prefix(name, prefix) {
					return "TOOLS/TOOLSCLIP", true
				}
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
	if f.sky != "" && strings.equal_fold(material, "TOOLS/TOOLSSKYBOX") {
		return f.sky, true
	}
	for m in f.first_tools {
		if strings.equal_fold(m.target_class, material) {
			return strings.concatenate({f.tool_dirs[0], m.source_class}), true
		}
	}
	for m in f.tools {
		if strings.equal_fold(m.target_class, material) {
			return strings.concatenate({f.tool_dirs[0], m.source_class}), true
		}
	}
	if strings.has_prefix(strings.to_upper(material, context.temp_allocator), "TOOLS/") {
		return strings.concatenate({f.tool_dirs[0], f.name == "goldsrc" ? "null" : "caulk"}), true
	}
	return "", false
}

is_sky :: proc(f: ^Family, material: string) -> bool {
	lower := strings.to_lower(material, context.temp_allocator)
	// A window in a roof, and what is drawn like the ground of a distant landscape.
	if strings.contains(lower, "skylight") || strings.contains(lower, "psky_") {
		return false
	}
	for word in f.sky_words {
		if strings.contains(lower, word) {
			return true
		}
	}
	return false
}
