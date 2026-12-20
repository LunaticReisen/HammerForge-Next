@tool
class_name HFBlendMaterialHelper
extends RefCounted
## Helper for creating, inspecting, and editing Source 2-style 4-layer
## vertex-color blend ShaderMaterials (`Base + R/G/B` with Height Blend).

const SHADER_PATH := "res://addons/hammerforge/shaders/hf_vertex_blend.gdshader"
const SLOT_KEYS := ["base", "r", "g", "b"]
const SLOT_LABELS := ["Base", "R", "G", "B"]
const META_SLOT_PATHS := "hf_blend_slot_paths"
const DEFAULT_TINTS := [
	Color(1.0, 1.0, 1.0, 1.0),
	Color(0.85, 0.72, 0.58, 1.0),
	Color(0.55, 0.70, 0.45, 1.0),
	Color(0.48, 0.60, 0.75, 1.0),
]


static func is_blend_material(mat: Material) -> bool:
	if not (mat is ShaderMaterial):
		return false
	var sm := mat as ShaderMaterial
	if sm.has_meta(META_SLOT_PATHS):
		return true
	if sm.shader == null:
		return false
	if sm.shader.resource_path == SHADER_PATH:
		return true
	if sm.shader.resource_path.ends_with("/hf_vertex_blend.gdshader"):
		return true
	return sm.get_shader_parameter("albedo_base") != null


static func pick_default_save_path() -> String:
	var target_dir := "res://materials/blend"
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://materials")):
		if DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://textures")):
			target_dir = "res://textures/blend"
	var abs_dir := ProjectSettings.globalize_path(target_dir)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	for i in range(1, 999):
		var candidate := "%s/blend_mat_%02d.tres" % [target_dir, i]
		if not ResourceLoader.exists(candidate) and not FileAccess.file_exists(candidate):
			return candidate
	return "%s/blend_mat_%d.tres" % [target_dir, int(Time.get_unix_time_from_system())]


static func create_blend_material(save_path: String = "", slots: Array = []) -> ShaderMaterial:
	var shader := ResourceLoader.load(SHADER_PATH) as Shader
	if shader == null:
		push_error("HFBlendMaterialHelper: failed to load shader %s" % SHADER_PATH)
		return null
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("height_contrast", 0.65)
	mat.set_shader_parameter("debug_weight_preview", 0.0)
	mat.set_meta(META_SLOT_PATHS, ["", "", "", ""])
	for i in range(mini(slots.size(), 4)):
		if slots[i] != null:
			apply_source_to_slot(mat, i, slots[i], false)
	var final_path := save_path.strip_edges()
	if final_path == "":
		final_path = pick_default_save_path()
	var dir_path := final_path.get_base_dir()
	var abs_dir := ProjectSettings.globalize_path(dir_path)
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	var err := ResourceSaver.save(mat, final_path)
	if err == OK:
		mat.take_over_path(final_path)
		if Engine.is_editor_hint():
			var fs := EditorInterface.get_resource_filesystem()
			if fs:
				fs.scan()
	else:
		push_warning("HFBlendMaterialHelper: could not save %s (err=%d)" % [final_path, err])
	return mat


static func clear_slot(blend_mat: ShaderMaterial, slot_idx: int, auto_save: bool = true) -> bool:
	if blend_mat == null or slot_idx < 0 or slot_idx >= SLOT_KEYS.size():
		return false
	var key := str(SLOT_KEYS[slot_idx])
	blend_mat.set_shader_parameter("albedo_%s" % key, null)
	blend_mat.set_shader_parameter("tint_%s" % key, DEFAULT_TINTS[slot_idx])
	blend_mat.set_shader_parameter("normal_%s" % key, null)
	blend_mat.set_shader_parameter("normal_strength_%s" % key, 0.0)
	blend_mat.set_shader_parameter("roughness_tex_%s" % key, null)
	blend_mat.set_shader_parameter("roughness_%s" % key, 0.85)
	blend_mat.set_shader_parameter("height_%s" % key, null)
	blend_mat.set_shader_parameter("use_height_tex_%s" % key, false)
	blend_mat.set_shader_parameter("uv_scale_%s" % key, 1.0)
	var paths := _get_slot_paths(blend_mat)
	paths[slot_idx] = ""
	blend_mat.set_meta(META_SLOT_PATHS, paths)
	if auto_save:
		_save_if_project_resource(blend_mat)
	return true


static func apply_source_to_slot(
	blend_mat: ShaderMaterial, slot_idx: int, src: Variant, auto_save: bool = true
) -> bool:
	if blend_mat == null or slot_idx < 0 or slot_idx >= SLOT_KEYS.size():
		return false
	var resolved: Resource = null
	var src_path := ""
	if src is String:
		src_path = str(src).strip_edges()
		if src_path == "":
			return clear_slot(blend_mat, slot_idx, auto_save)
		if ResourceLoader.exists(src_path):
			resolved = ResourceLoader.load(src_path)
	elif src is Resource:
		resolved = src as Resource
		src_path = resolved.resource_path
	else:
		return false
	if resolved == null:
		return false

	var key := str(SLOT_KEYS[slot_idx])
	if resolved is StandardMaterial3D:
		var sm := resolved as StandardMaterial3D
		blend_mat.set_shader_parameter("albedo_%s" % key, sm.albedo_texture)
		blend_mat.set_shader_parameter("tint_%s" % key, sm.albedo_color)
		var has_normal := sm.normal_enabled and sm.normal_texture != null
		blend_mat.set_shader_parameter("normal_%s" % key, sm.normal_texture if has_normal else null)
		blend_mat.set_shader_parameter(
			"normal_strength_%s" % key, sm.normal_scale if has_normal else 0.0
		)
		blend_mat.set_shader_parameter("roughness_tex_%s" % key, sm.roughness_texture)
		blend_mat.set_shader_parameter("roughness_%s" % key, sm.roughness)
		var has_height := sm.heightmap_enabled and sm.heightmap_texture != null
		blend_mat.set_shader_parameter("height_%s" % key, sm.heightmap_texture if has_height else null)
		blend_mat.set_shader_parameter("use_height_tex_%s" % key, has_height)
		blend_mat.set_shader_parameter("uv_scale_%s" % key, clampf(sm.uv1_scale.x, 0.05, 32.0))
	elif resolved is ORMMaterial3D:
		var om := resolved as ORMMaterial3D
		blend_mat.set_shader_parameter("albedo_%s" % key, om.albedo_texture)
		blend_mat.set_shader_parameter("tint_%s" % key, om.albedo_color)
		var has_normal_o := om.normal_enabled and om.normal_texture != null
		blend_mat.set_shader_parameter(
			"normal_%s" % key, om.normal_texture if has_normal_o else null
		)
		blend_mat.set_shader_parameter(
			"normal_strength_%s" % key, om.normal_scale if has_normal_o else 0.0
		)
		blend_mat.set_shader_parameter("roughness_tex_%s" % key, om.orm_texture)
		blend_mat.set_shader_parameter("roughness_%s" % key, 0.85)
		blend_mat.set_shader_parameter("height_%s" % key, null)
		blend_mat.set_shader_parameter("use_height_tex_%s" % key, false)
		blend_mat.set_shader_parameter("uv_scale_%s" % key, clampf(om.uv1_scale.x, 0.05, 32.0))
	elif resolved is ShaderMaterial:
		var shm := resolved as ShaderMaterial
		var tex: Texture2D = null
		for param in ["albedo_texture", "albedo_base", "texture_albedo", "main_tex"]:
			var v: Variant = shm.get_shader_parameter(param)
			if v is Texture2D:
				tex = v as Texture2D
				break
		if tex == null:
			return false
		blend_mat.set_shader_parameter("albedo_%s" % key, tex)
		blend_mat.set_shader_parameter("tint_%s" % key, Color.WHITE)
		blend_mat.set_shader_parameter("normal_%s" % key, null)
		blend_mat.set_shader_parameter("normal_strength_%s" % key, 0.0)
		blend_mat.set_shader_parameter("roughness_tex_%s" % key, null)
		blend_mat.set_shader_parameter("roughness_%s" % key, 0.85)
		blend_mat.set_shader_parameter("height_%s" % key, null)
		blend_mat.set_shader_parameter("use_height_tex_%s" % key, false)
	elif resolved is Texture2D:
		blend_mat.set_shader_parameter("albedo_%s" % key, resolved as Texture2D)
		blend_mat.set_shader_parameter("tint_%s" % key, Color.WHITE)
		blend_mat.set_shader_parameter("normal_%s" % key, null)
		blend_mat.set_shader_parameter("normal_strength_%s" % key, 0.0)
		blend_mat.set_shader_parameter("roughness_tex_%s" % key, null)
		blend_mat.set_shader_parameter("roughness_%s" % key, 0.85)
		blend_mat.set_shader_parameter("height_%s" % key, null)
		blend_mat.set_shader_parameter("use_height_tex_%s" % key, false)
	else:
		return false

	var paths := _get_slot_paths(blend_mat)
	paths[slot_idx] = src_path
	blend_mat.set_meta(META_SLOT_PATHS, paths)
	if auto_save:
		_save_if_project_resource(blend_mat)
	return true


static func get_slot_info(blend_mat: ShaderMaterial, slot_idx: int) -> Dictionary:
	if blend_mat == null or slot_idx < 0 or slot_idx >= SLOT_KEYS.size():
		return {}
	var key := str(SLOT_KEYS[slot_idx])
	var paths := _get_slot_paths(blend_mat)
	var src_path := str(paths[slot_idx])
	var tex_v: Variant = blend_mat.get_shader_parameter("albedo_%s" % key)
	var tex: Texture2D = tex_v as Texture2D if tex_v is Texture2D else null
	var tint_v: Variant = blend_mat.get_shader_parameter("tint_%s" % key)
	var tint: Color = tint_v as Color if tint_v is Color else DEFAULT_TINTS[slot_idx]
	var label := ""
	if src_path != "":
		label = src_path.get_file().get_basename()
	elif tex != null and tex.resource_path != "":
		label = tex.resource_path.get_file().get_basename()
	else:
		label = "(empty)"
	return {
		"slot": slot_idx,
		"key": key,
		"label": SLOT_LABELS[slot_idx],
		"name": label,
		"path": src_path,
		"texture": tex,
		"tint": tint,
	}


static func get_all_slot_infos(blend_mat: ShaderMaterial) -> Array:
	var out: Array = []
	for i in range(SLOT_KEYS.size()):
		out.append(get_slot_info(blend_mat, i))
	return out


static func get_thumbnail_texture(blend_mat: ShaderMaterial) -> Texture2D:
	if blend_mat == null:
		return null
	for key in SLOT_KEYS:
		var v: Variant = blend_mat.get_shader_parameter("albedo_%s" % key)
		if v is Texture2D:
			return v as Texture2D
	return null


static func get_height_contrast(blend_mat: ShaderMaterial) -> float:
	if blend_mat == null:
		return 0.65
	var v: Variant = blend_mat.get_shader_parameter("height_contrast")
	if v is float or v is int:
		return clampf(float(v), 0.0, 1.0)
	return 0.65


static func set_height_contrast(
	blend_mat: ShaderMaterial, value: float, auto_save: bool = true
) -> void:
	if blend_mat == null:
		return
	blend_mat.set_shader_parameter("height_contrast", clampf(value, 0.0, 1.0))
	if auto_save:
		_save_if_project_resource(blend_mat)


static func set_weight_preview_on_materials(materials: Array, enabled: bool) -> void:
	var v := 1.0 if enabled else 0.0
	for m in materials:
		if m is ShaderMaterial and is_blend_material(m as Material):
			(m as ShaderMaterial).set_shader_parameter("debug_weight_preview", v)


static func _get_slot_paths(blend_mat: ShaderMaterial) -> Array:
	var raw: Variant = blend_mat.get_meta(META_SLOT_PATHS, [])
	var out: Array = ["", "", "", ""]
	if raw is Array:
		for i in range(mini((raw as Array).size(), 4)):
			out[i] = str((raw as Array)[i])
	return out


static func _save_if_project_resource(mat: ShaderMaterial) -> void:
	var p := mat.resource_path
	if p == "" or p.begins_with("res://addons/"):
		return
	# Never persist temporary weight-preview debug state into the saved asset.
	var prev_debug: Variant = mat.get_shader_parameter("debug_weight_preview")
	var had_debug := prev_debug is float and float(prev_debug) > 0.0
	if had_debug:
		mat.set_shader_parameter("debug_weight_preview", 0.0)
	ResourceSaver.save(mat, p)
	if had_debug:
		mat.set_shader_parameter("debug_weight_preview", prev_debug)
