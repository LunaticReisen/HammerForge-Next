@tool
class_name HFBlendMaterialHelper
extends RefCounted
## Helper for creating, inspecting, and editing Source 2-style 4-layer
## vertex-color blend ShaderMaterials (`Base + R/G/B` with Height Blend).

const SHADER_PATH := "res://addons/hammerforge/shaders/hf_vertex_blend.gdshader"
const SLOT_KEYS := ["base", "r", "g", "b"]
const SLOT_LABELS := ["Base", "R", "G", "B"]
const META_SLOT_PATHS := "hf_blend_slot_paths"
const META_EPHEMERAL := &"hf_blend_ephemeral"
const META_AUTO_CREATED := &"hf_blend_auto_created"
const META_USER_RENAMED := &"hf_blend_user_renamed"
const META_PROPOSED_NAME := &"hf_blend_proposed_name"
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


static func create_blend_material(
	save_path: String = "", slots: Array = [], defer_save: bool = false
) -> ShaderMaterial:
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
	var is_auto := final_path == ""
	if is_auto:
		final_path = pick_default_save_path()
	if is_auto:
		mat.set_meta(META_AUTO_CREATED, true)
	if defer_save:
		var proposed_name := final_path.get_file().get_basename()
		mat.resource_name = proposed_name
		mat.set_meta(META_EPHEMERAL, true)
		mat.set_meta(META_PROPOSED_NAME, proposed_name)
		return mat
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


static func is_ephemeral(mat: Material) -> bool:
	if not (mat is ShaderMaterial):
		return false
	if not bool((mat as ShaderMaterial).get_meta(META_EPHEMERAL, false)):
		return false
	var mp := mat.resource_path
	if mp != "" and mp.ends_with(".tres") and FileAccess.file_exists(ProjectSettings.globalize_path(mp)):
		return false
	return true


static func uses_default_shader(mat: ShaderMaterial) -> bool:
	if mat == null or mat.shader == null:
		return false
	var sp := mat.shader.resource_path
	return sp == SHADER_PATH or sp.ends_with("/hf_vertex_blend.gdshader")


static func filled_slot_count(mat: ShaderMaterial) -> int:
	if mat == null:
		return 0
	var paths := _get_slot_paths(mat)
	var count := 0
	for i in range(SLOT_KEYS.size()):
		var key := str(SLOT_KEYS[i])
		var has_tex: bool = mat.get_shader_parameter("albedo_%s" % key) is Texture2D
		var has_path: bool = str(paths[i]).strip_edges() != ""
		if has_tex or has_path:
			count += 1
	return count


static func _sanitize_basename(raw_name: String) -> String:
	var s := raw_name.strip_edges()
	if s.to_lower().ends_with(".tres"):
		s = s.substr(0, s.length() - 5).strip_edges()
	var bad_chars := ['/', '\\', ':', '*', '?', '"', '<', '>', '|']
	for ch in bad_chars:
		s = s.replace(ch, "_")
	s = s.strip_edges().trim_prefix(".").trim_suffix(".")
	return s


static func _blend_dir_for(mat: ShaderMaterial) -> String:
	if mat != null and mat.resource_path != "":
		return mat.resource_path.get_base_dir()
	return pick_default_save_path().get_base_dir()


static func ensure_persisted(mat: ShaderMaterial) -> String:
	if mat == null:
		return ""
	if not is_ephemeral(mat) and mat.resource_path != "":
		return mat.resource_path
	var final_path := mat.resource_path
	if final_path == "":
		var dir_path := _blend_dir_for(mat)
		var proposed := _sanitize_basename(str(mat.get_meta(META_PROPOSED_NAME, mat.resource_name)))
		if proposed != "":
			var candidate := dir_path.path_join(proposed + ".tres")
			if not ResourceLoader.exists(candidate) and not FileAccess.file_exists(candidate):
				final_path = candidate
		if final_path == "":
			final_path = pick_default_save_path()
	var abs_dir := ProjectSettings.globalize_path(final_path.get_base_dir())
	if not DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.make_dir_recursive_absolute(abs_dir)
	var prev_debug: Variant = mat.get_shader_parameter("debug_weight_preview")
	var had_debug := prev_debug is float and float(prev_debug) > 0.0
	if had_debug:
		mat.set_shader_parameter("debug_weight_preview", 0.0)
	var had_ephemeral := mat.has_meta(META_EPHEMERAL)
	if had_ephemeral:
		mat.remove_meta(META_EPHEMERAL)
	var err := ResourceSaver.save(mat, final_path)
	if had_debug:
		mat.set_shader_parameter("debug_weight_preview", prev_debug)
	if err == OK:
		mat.take_over_path(final_path)
		if Engine.is_editor_hint():
			var fs := EditorInterface.get_resource_filesystem()
			if fs:
				fs.scan()
		return final_path
	if had_ephemeral:
		mat.set_meta(META_EPHEMERAL, true)
	push_warning("HFBlendMaterialHelper: could not persist %s (err=%d)" % [final_path, err])
	return ""


static func rename_blend_material(mat: ShaderMaterial, raw_new_name: String) -> Dictionary:
	if mat == null:
		return {"ok": false, "path": "", "name": "", "error": "Material is null"}
	var clean := _sanitize_basename(raw_new_name)
	if clean == "":
		return {"ok": false, "path": mat.resource_path, "name": "", "error": "Name cannot be empty"}
	var dir_path := _blend_dir_for(mat)
	var new_path := dir_path.path_join(clean + ".tres")
	var old_path := mat.resource_path
	if not is_ephemeral(mat) and old_path == new_path:
		mat.resource_name = clean
		mat.set_meta(META_USER_RENAMED, true)
		_save_if_project_resource(mat)
		return {"ok": true, "path": new_path, "name": clean, "error": ""}
	if ResourceLoader.exists(new_path) or FileAccess.file_exists(new_path):
		return {
			"ok": false,
			"path": old_path,
			"name": clean,
			"error": "File already exists: %s.tres" % clean,
		}
	mat.resource_name = clean
	mat.set_meta(META_USER_RENAMED, true)
	mat.set_meta(META_PROPOSED_NAME, clean)
	if is_ephemeral(mat) or old_path == "":
		var saved := ensure_persisted(mat)
		if saved == "":
			return {"ok": false, "path": "", "name": clean, "error": "Failed to save renamed material"}
		return {"ok": true, "path": saved, "name": clean, "error": ""}
	var abs_old := ProjectSettings.globalize_path(old_path)
	var abs_new := ProjectSettings.globalize_path(new_path)
	var err := DirAccess.rename_absolute(abs_old, abs_new)
	if err != OK:
		return {"ok": false, "path": old_path, "name": clean, "error": "Rename failed (err=%d)" % err}
	var abs_old_uid := abs_old + ".uid"
	var abs_new_uid := abs_new + ".uid"
	if FileAccess.file_exists(abs_old_uid):
		DirAccess.rename_absolute(abs_old_uid, abs_new_uid)
	mat.take_over_path(new_path)
	_save_if_project_resource(mat)
	if Engine.is_editor_hint():
		var fs := EditorInterface.get_resource_filesystem()
		if fs:
			fs.scan()
	return {"ok": true, "path": new_path, "name": clean, "error": ""}


static func _matches_auto_filename(path: String) -> bool:
	var base := path.get_file().get_basename()
	var rx := RegEx.new()
	rx.compile("^blend_mat_\\d+$")
	return rx.search(base) != null


static func should_auto_cleanup(mat: Material, use_count: int, is_editing: bool) -> bool:
	if not is_blend_material(mat) or is_editing:
		return false
	if use_count > 0:
		return false
	# Only clean up unsaved in-memory drafts automatically.
	# Never auto-trash persisted `.tres` files, or open/other scenes will hit
	# dangling ExtResource references that wipe typed Array[Material] slots.
	return is_ephemeral(mat)


static func delete_blend_material_file(mat: ShaderMaterial) -> bool:
	if mat == null:
		return false
	var p := mat.resource_path
	if p == "" or is_ephemeral(mat):
		return true
	return delete_blend_material_path(p)


static func delete_blend_material_path(p: String) -> bool:
	if p == "":
		return true
	if p.begins_with("res://addons/"):
		return false
	var abs_p := ProjectSettings.globalize_path(p)
	var ok := true
	if FileAccess.file_exists(abs_p):
		ok = OS.move_to_trash(abs_p) == OK
	var abs_uid := abs_p + ".uid"
	if FileAccess.file_exists(abs_uid):
		OS.move_to_trash(abs_uid)
	if Engine.is_editor_hint():
		var fs := EditorInterface.get_resource_filesystem()
		if fs:
			fs.scan()
	return ok


static func capture_recipe_snapshot(blend_mat: ShaderMaterial) -> Dictionary:
	if blend_mat == null:
		return {}
	var slots: Dictionary = {}
	for i in range(SLOT_KEYS.size()):
		var key := str(SLOT_KEYS[i])
		slots[key] = {
			"albedo": blend_mat.get_shader_parameter("albedo_%s" % key),
			"tint": blend_mat.get_shader_parameter("tint_%s" % key),
			"normal": blend_mat.get_shader_parameter("normal_%s" % key),
			"normal_strength": blend_mat.get_shader_parameter("normal_strength_%s" % key),
			"roughness_tex": blend_mat.get_shader_parameter("roughness_tex_%s" % key),
			"roughness": blend_mat.get_shader_parameter("roughness_%s" % key),
			"height": blend_mat.get_shader_parameter("height_%s" % key),
			"use_height_tex": blend_mat.get_shader_parameter("use_height_tex_%s" % key),
			"uv_scale": blend_mat.get_shader_parameter("uv_scale_%s" % key),
		}
	return {
		"height_contrast": blend_mat.get_shader_parameter("height_contrast"),
		"slot_paths": _get_slot_paths(blend_mat).duplicate(),
		"slots": slots,
	}


static func restore_recipe_snapshot(
	blend_mat: ShaderMaterial, snap: Dictionary, auto_save: bool = true
) -> bool:
	if blend_mat == null or snap.is_empty():
		return false
	if snap.has("height_contrast") and snap["height_contrast"] != null:
		blend_mat.set_shader_parameter("height_contrast", snap["height_contrast"])
	var slots_v: Variant = snap.get("slots", {})
	if slots_v is Dictionary:
		var slots := slots_v as Dictionary
		for i in range(SLOT_KEYS.size()):
			var key := str(SLOT_KEYS[i])
			if not slots.has(key) or not (slots[key] is Dictionary):
				continue
			var sd := slots[key] as Dictionary
			blend_mat.set_shader_parameter("albedo_%s" % key, sd.get("albedo"))
			blend_mat.set_shader_parameter("tint_%s" % key, sd.get("tint", DEFAULT_TINTS[i]))
			blend_mat.set_shader_parameter("normal_%s" % key, sd.get("normal"))
			blend_mat.set_shader_parameter("normal_strength_%s" % key, sd.get("normal_strength", 0.0))
			blend_mat.set_shader_parameter("roughness_tex_%s" % key, sd.get("roughness_tex"))
			blend_mat.set_shader_parameter("roughness_%s" % key, sd.get("roughness", 0.85))
			blend_mat.set_shader_parameter("height_%s" % key, sd.get("height"))
			blend_mat.set_shader_parameter("use_height_tex_%s" % key, sd.get("use_height_tex", false))
			blend_mat.set_shader_parameter("uv_scale_%s" % key, sd.get("uv_scale", 1.0))
	var paths_v: Variant = snap.get("slot_paths", null)
	if paths_v is Array:
		var out_paths: Array = ["", "", "", ""]
		var src_paths := paths_v as Array
		for i in range(mini(src_paths.size(), 4)):
			out_paths[i] = str(src_paths[i])
		blend_mat.set_meta(META_SLOT_PATHS, out_paths)
	if auto_save and not is_ephemeral(blend_mat):
		_save_if_project_resource(blend_mat)
	return true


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
		if is_ephemeral(blend_mat):
			if filled_slot_count(blend_mat) >= 2:
				ensure_persisted(blend_mat)
		else:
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


static func build_composite_thumbnail(blend_mat: ShaderMaterial, px: int = 64) -> ImageTexture:
	if blend_mat == null:
		return null
	var size_px := maxi(8, px)
	var layers: Array[Image] = []
	for i in range(SLOT_KEYS.size()):
		var key := str(SLOT_KEYS[i])
		var tex_v: Variant = blend_mat.get_shader_parameter("albedo_%s" % key)
		if not (tex_v is Texture2D):
			continue
		var tex := tex_v as Texture2D
		var src_img := tex.get_image()
		if src_img == null or src_img.is_empty():
			continue
		var img := src_img.duplicate() as Image
		if img == null or img.is_empty():
			continue
		if img.is_compressed():
			if img.decompress() != OK:
				continue
		if img.has_mipmaps():
			img.clear_mipmaps()
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		if img.get_width() != size_px or img.get_height() != size_px:
			img.resize(size_px, size_px, Image.INTERPOLATE_BILINEAR)
		var tint_v: Variant = blend_mat.get_shader_parameter("tint_%s" % key)
		var tint: Color = tint_v as Color if tint_v is Color else DEFAULT_TINTS[i]
		if (
			not is_equal_approx(tint.r, 1.0)
			or not is_equal_approx(tint.g, 1.0)
			or not is_equal_approx(tint.b, 1.0)
		):
			for y in range(size_px):
				for x in range(size_px):
					var c := img.get_pixel(x, y)
					img.set_pixel(x, y, Color(c.r * tint.r, c.g * tint.g, c.b * tint.b, c.a))
		layers.append(img)

	var count := layers.size()
	if count == 0:
		return null
	if count == 1:
		return ImageTexture.create_from_image(layers[0])

	var out := Image.create(size_px, size_px, false, Image.FORMAT_RGBA8)
	var inv_size := 1.0 / float(size_px)
	if count == 2:
		var img0 := layers[0]
		var img1 := layers[1]
		for y in range(size_px):
			var v := (float(y) + 0.5) * inv_size
			for x in range(size_px):
				var u := (float(x) + 0.5) * inv_size
				var t := smoothstep(0.38, 0.62, (u + v) * 0.5)
				out.set_pixel(x, y, img0.get_pixel(x, y).lerp(img1.get_pixel(x, y), t))
	elif count == 3:
		var img0 := layers[0]
		var img1 := layers[1]
		var img2 := layers[2]
		for y in range(size_px):
			var v := (float(y) + 0.5) * inv_size
			var wy := smoothstep(0.38, 0.62, v)
			for x in range(size_px):
				var u := (float(x) + 0.5) * inv_size
				var wx := smoothstep(0.38, 0.62, u)
				var bottom := img1.get_pixel(x, y).lerp(img2.get_pixel(x, y), wx)
				out.set_pixel(x, y, img0.get_pixel(x, y).lerp(bottom, wy))
	else:
		var img0 := layers[0]
		var img1 := layers[1]
		var img2 := layers[2]
		var img3 := layers[3]
		for y in range(size_px):
			var v := (float(y) + 0.5) * inv_size
			var wy := smoothstep(0.38, 0.62, v)
			for x in range(size_px):
				var u := (float(x) + 0.5) * inv_size
				var wx := smoothstep(0.38, 0.62, u)
				var top := img0.get_pixel(x, y).lerp(img1.get_pixel(x, y), wx)
				var bottom := img2.get_pixel(x, y).lerp(img3.get_pixel(x, y), wx)
				out.set_pixel(x, y, top.lerp(bottom, wy))
	return ImageTexture.create_from_image(out)


static func get_thumbnail_texture(blend_mat: ShaderMaterial) -> Texture2D:
	if blend_mat == null:
		return null
	return build_composite_thumbnail(blend_mat)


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
		if is_ephemeral(blend_mat):
			ensure_persisted(blend_mat)
		else:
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
