@tool
extends RefCounted

## HammerForge 关卡内置的 LightmapGI 一键预设与烘焙桥接工具（不依赖任何项目文件，可随插件导出）。
## 若项目配置了 ProjectSettings "hammerforge/lightmap/presets_dir" 且存在 draft/preview/final.tres，
## 则优先读取项目本地的 .tres；否则回退到内置默认值。

const SETTING_DIR := "hammerforge/lightmap/presets_dir"
const KEYS := ["draft", "preview", "final"]

const BUILTIN := {
	"draft": {
		"quality": 0,
		"bounces": 1,
		"bounce_indirect_energy": 1.0,
		"texel_scale": 0.25,
		"directional": false,
		"use_denoiser": true,
		"shadowmask_mode": 1,
		"generate_probes_subdiv": 0,
		"max_texture_size": 2048,
	},
	"preview": {
		"quality": 1,
		"bounces": 2,
		"bounce_indirect_energy": 1.0,
		"texel_scale": 0.5,
		"directional": true,
		"use_denoiser": true,
		"shadowmask_mode": 1,
		"generate_probes_subdiv": 0,
		"max_texture_size": 4096,
	},
	"final": {
		"quality": 2,
		"bounces": 3,
		"bounce_indirect_energy": 1.0,
		"texel_scale": 1.0,
		"directional": true,
		"use_denoiser": true,
		"shadowmask_mode": 1,
		"generate_probes_subdiv": 0,
		"max_texture_size": 4096,
	},
}


static func find_all(scene_root: Node) -> Array:
	var out: Array = []
	if scene_root == null:
		return out
	if scene_root is LightmapGI:
		out.append(scene_root)
	for child in scene_root.find_children("*", "LightmapGI", true, false):
		if child is LightmapGI and not out.has(child):
			out.append(child)
	return out


static func preset_values(key: String) -> Dictionary:
	var base: Dictionary = BUILTIN.get(key, BUILTIN["preview"]).duplicate()
	var dir := str(ProjectSettings.get_setting(SETTING_DIR, "")).strip_edges()
	if dir != "":
		var res_path := dir.path_join(key + ".tres")
		if ResourceLoader.exists(res_path):
			var res := ResourceLoader.load(res_path)
			if res != null:
				for k in base.keys():
					if k in res:
						base[k] = res.get(k)
				for extra in ["supersampling", "supersampling_factor"]:
					if extra in res:
						base[extra] = res.get(extra)
	return base


static func apply_preset(lgi: LightmapGI, key: String) -> void:
	if lgi == null:
		return
	var vals := preset_values(key)
	var ur := EditorInterface.get_editor_undo_redo()
	if ur:
		ur.create_action("Apply LightmapGI preset (%s)" % key, UndoRedo.MERGE_DISABLE, lgi)
		for k in vals.keys():
			if k in lgi:
				ur.add_do_property(lgi, k, vals[k])
				ur.add_undo_property(lgi, k, lgi.get(k))
		var preset_idx := KEYS.find(key)
		if preset_idx >= 0 and "preset" in lgi:
			ur.add_do_property(lgi, "preset", preset_idx)
			ur.add_undo_property(lgi, "preset", lgi.get("preset"))
		ur.commit_action()
	else:
		for k in vals.keys():
			if k in lgi:
				lgi.set(k, vals[k])
		var preset_idx := KEYS.find(key)
		if preset_idx >= 0 and "preset" in lgi:
			lgi.set("preset", preset_idx)


static func create_for(level_root: Node, scene_root: Node) -> LightmapGI:
	var parent: Node = scene_root
	if level_root != null and level_root.get_parent() != null:
		parent = level_root.get_parent()
	if parent == null:
		return null
	var lgi := LightmapGI.new()
	lgi.name = "LightmapGI"
	var ur := EditorInterface.get_editor_undo_redo()
	if ur:
		ur.create_action("Add LightmapGI", UndoRedo.MERGE_DISABLE, parent)
		ur.add_do_method(parent, "add_child", lgi)
		if scene_root != null:
			ur.add_do_method(lgi, "set_owner", scene_root)
		ur.add_do_reference(lgi)
		ur.add_undo_method(parent, "remove_child", lgi)
		ur.commit_action()
	else:
		parent.add_child(lgi)
		if scene_root != null:
			lgi.owner = scene_root
	return lgi


static func scene_warnings(scene_root: Node) -> PackedStringArray:
	var warnings := PackedStringArray()
	if scene_root == null:
		return warnings
	var dir_lights: Array = []
	if scene_root is DirectionalLight3D:
		dir_lights.append(scene_root)
	for child in scene_root.find_children("*", "DirectionalLight3D", true, false):
		if child is DirectionalLight3D:
			dir_lights.append(child)
	if dir_lights.size() > 1:
		warnings.append(
			"More than one DirectionalLight3D: only the first Dynamic one gets a shadowmask, and shadows cost double."
		)
	for light in dir_lights:
		var dl := light as DirectionalLight3D
		if dl.light_bake_mode == Light3D.BAKE_STATIC:
			warnings.append(
				"%s is Static: Static lights cannot use the shadowmask. Use Dynamic." % dl.name
			)
	return warnings


static func ensure_baked_geometry_visible(scene_root: Node) -> int:
	if scene_root == null:
		return 0
	var count := 0
	for node in scene_root.find_children("BakedGeometry", "Node3D", true, false):
		var n3 := node as Node3D
		if n3 != null and is_instance_valid(n3):
			n3.visible = true
			count += 1
	return count


static func trigger_editor_bake(tree: SceneTree, lgi: LightmapGI) -> bool:
	if tree == null or lgi == null or not is_instance_valid(lgi):
		return false
	ensure_baked_geometry_visible(EditorInterface.get_edited_scene_root())
	var sel := EditorInterface.get_selection()
	if sel:
		sel.clear()
		sel.add_node(lgi)
	EditorInterface.edit_node(lgi)
	await tree.process_frame
	await tree.process_frame

	var base := EditorInterface.get_base_control()
	if base == null:
		return false
	var theme := EditorInterface.get_editor_theme()
	var bake_icon: Texture2D = theme.get_icon("Bake", "EditorIcons") if theme else null
	for child in base.find_children("*", "Button", true, false):
		var btn := child as Button
		if btn == null or not btn.is_visible_in_tree():
			continue
		if (bake_icon != null and btn.icon == bake_icon) or btn.text.contains("Bake Lightmaps") or btn.text.contains("光照"):
			btn.pressed.emit()
			return true
	return false
