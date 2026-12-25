@tool
extends SceneTree

const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const HFUserPrefsType = preload("res://addons/hammerforge/hf_user_prefs.gd")
const HFMaterialTagsType = preload("res://addons/hammerforge/hf_material_tags.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const PluginType = preload("res://addons/hammerforge/plugin.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: " + label)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p45", "HFVersion.DEV_BUILD == p45")

	# 2. HFUserPrefs rename_material_path & remove_material_path
	var prefs := HFUserPrefsType.new()
	prefs.persistence_enabled = false
	prefs.data = HFUserPrefsType._defaults()
	prefs.set_favorite_materials(["res://materials/old.tres", "res://materials/keep.tres"])
	prefs.add_recent_material("res://materials/keep.tres")
	prefs.add_recent_material("res://materials/old.tres")
	_check(prefs.rename_material_path("res://materials/old.tres", "res://materials/new.tres"), "rename_material_path returns true")
	_check(prefs.get_favorite_materials().has("res://materials/new.tres") and not prefs.get_favorite_materials().has("res://materials/old.tres"), "favorite_materials renamed")
	_check(prefs.get_recent_materials().has("res://materials/new.tres") and not prefs.get_recent_materials().has("res://materials/old.tres"), "recent_materials renamed")
	_check(prefs.remove_material_path("res://materials/new.tres"), "remove_material_path returns true")
	_check(not prefs.get_favorite_materials().has("res://materials/new.tres"), "favorite_materials removed")
	_check(not prefs.get_recent_materials().has("res://materials/new.tres"), "recent_materials removed")

	# 3. HFMaterialTags remove_path
	var tags := HFMaterialTagsType.new()
	tags.persistence_enabled = false
	var tag := tags.create_tag("Wood")
	tags.set_tag_on_paths(["res://materials/wood_a.tres"], str(tag["id"]), true)
	_check(tags.get_tags_for("res://materials/wood_a.tres").size() == 1, "tag assigned before remove_path")
	_check(tags.remove_path("res://materials/wood_a.tres"), "remove_path returns true")
	_check(tags.get_tags_for("res://materials/wood_a.tres").is_empty(), "tag cleared after remove_path")

	# 4. Rename/delete logic verification (static helpers + real temp file .tres/.uid + source checks)
	var tmp_dir := "user://hf_probe_p45"
	var abs_tmp := ProjectSettings.globalize_path(tmp_dir)
	DirAccess.make_dir_recursive_absolute(abs_tmp)
	var p_old := tmp_dir.path_join("mat_a.tres")
	var p_new := tmp_dir.path_join("mat_b.tres")
	var abs_old := ProjectSettings.globalize_path(p_old)
	var abs_new := ProjectSettings.globalize_path(p_new)
	var mat := StandardMaterial3D.new()
	mat.resource_name = "mat_a"
	ResourceSaver.save(mat, p_old)
	mat.take_over_path(p_old)
	var uf := FileAccess.open(abs_old + ".uid", FileAccess.WRITE)
	if uf:
		uf.store_string("uid://probep45testuid")
		uf.close()

	var plugin_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin.gd")
	_check(plugin_src.contains("func _apply_material_rename_step("), "plugin.gd defines _apply_material_rename_step")
	_check(plugin_src.contains("func _commit_material_rename_undo("), "plugin.gd defines _commit_material_rename_undo")
	_check(plugin_src.contains("ur.add_undo_method(self, \"_apply_material_rename_step\""), "plugin.gd registers undo method for material rename")
	_check(plugin_src.contains("_save_current_scene_before_file_delete()"), "plugin.gd saves current scene before deleting material files")
	_check(plugin_src.contains("_trash_file_and_uid(old_path)"), "plugin.gd trashes both .tres and .uid for ordinary materials")
	_check(plugin_src.contains("delete_blend_material_path(old_path)"), "plugin.gd trashes blend material by captured path after clearing resource_path")
	_check(plugin_src.contains("_clear_baked_material_refs(root, mat, old_path)"), "plugin.gd clears BakedGeometry refs on delete")
	_check(plugin_src.contains("abs_from + \".uid\""), "plugin.gd renames companion .uid on rename")

	# Verify material_matches static helper directly
	_check(PluginType._material_matches(mat, mat, ""), "_material_matches matches object identity")
	_check(PluginType._material_matches(mat, null, p_old), "_material_matches matches resource_path")
	_check(not PluginType._material_matches(null, mat, p_old), "_material_matches rejects null")

	# 5. _find_other_scenes_referencing_material detects cross-scene refs & excludes current
	var scn_a := tmp_dir.path_join("scene_a.tscn")
	var scn_b := tmp_dir.path_join("scene_b.tscn")
	var fa := FileAccess.open(ProjectSettings.globalize_path(scn_a), FileAccess.WRITE)
	if fa:
		fa.store_string('[ext_resource type="Material" path="%s" id="1"]\n' % p_old)
		fa.close()
	var fb := FileAccess.open(ProjectSettings.globalize_path(scn_b), FileAccess.WRITE)
	if fb:
		fb.store_string('[ext_resource type="Material" path="uid://probep45testuid" id="1"]\n')
		fb.close()
	var found_refs: PackedStringArray = PluginType._find_other_scenes_referencing_material(p_old, scn_a, tmp_dir)
	_check(found_refs.size() == 1 and found_refs[0].ends_with("scene_b.tscn"), "cross-scene UID scan finds scene_b and excludes scene_a")

	# Cleanup temp files
	for f in [abs_old, abs_old + ".uid", abs_new, abs_new + ".uid", ProjectSettings.globalize_path(scn_a), ProjectSettings.globalize_path(scn_b)]:
		if FileAccess.file_exists(f):
			DirAccess.remove_absolute(f)
	DirAccess.remove_absolute(abs_tmp)

	# 6. Verify HFContextToolbar: Array right beside Hollow, # 0.5 not constantly active, wheel blocker
	var host := Control.new()
	host.size = Vector2(1280, 720)
	root.add_child(host)
	var tb := HFContextToolbarType.new()
	tb.set_user_prefs(prefs)
	host.add_child(tb)
	tb.update_state({"has_root": true, "brush_count": 1, "tool": 1, "grid_snap_size": 0.5, "grid_snap_enabled": true})
	var bsec: HBoxContainer = tb._sections.get(HFContextToolbarType.Context.BRUSH_SELECTED)
	var hollow_idx := -1
	var array_idx := -1
	var bool_idx := -1
	for i in range(bsec.get_child_count()):
		var ch := bsec.get_child(i)
		if ch.name == "BoolBtn":
			bool_idx = i
		elif ch is Button and (ch as Button).tooltip_text.contains("Hollow"):
			hollow_idx = i
		elif ch is Button and (ch as Button).tooltip_text.contains("Array"):
			array_idx = i
	_check(hollow_idx >= 0 and array_idx == hollow_idx + 1 and bool_idx > array_idx, "Brush bar puts Array right after Hollow before Bool (hollow=%d array=%d bool=%d)" % [hollow_idx, array_idx, bool_idx])

	var snap_btn := tb.find_child("BrushSnapGridBtn", true, false) as Button
	_check(snap_btn != null, "BrushSnapGridBtn found")
	_check(str(snap_btn.get_meta("hf_hud_style_key", "")).begins_with("normal"), "BrushSnapGridBtn uses normal style (not active) when popover closed")
	tb._open_snap_popover(snap_btn)
	_check(str(snap_btn.get_meta("hf_hud_style_key", "")).begins_with("active"), "BrushSnapGridBtn highlights active while popover open")
	var pop_rect: Rect2 = tb._menu_panel.get_rect()
	_check(tb.is_point_over_interactive_ui(pop_rect.get_center()), "is_point_over_interactive_ui detects open popover")
	tb._close_overlay_menu()
	_check(str(snap_btn.get_meta("hf_hud_style_key", "")).begins_with("normal"), "BrushSnapGridBtn returns to normal style when popover closes")

	# Wheel event consumption helper
	var w_ev := InputEventMouseButton.new()
	w_ev.button_index = MOUSE_BUTTON_WHEEL_UP
	w_ev.pressed = true
	_check(tb._consume_wheel_event(snap_btn, w_ev), "_consume_wheel_event consumes WHEEL_UP")
	var w_ev_rel := InputEventMouseButton.new()
	w_ev_rel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	w_ev_rel.pressed = false
	_check(tb._consume_wheel_event(snap_btn, w_ev_rel), "_consume_wheel_event consumes released WHEEL_DOWN")

	# 7. plugin_viewport_input.gd stops wheel events over overlay
	var vi_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_viewport_input.gd")
	_check(vi_src.contains("is_point_over_interactive_ui") and vi_src.contains("MOUSE_BUTTON_WHEEL_UP"), "plugin_viewport_input.gd guards wheel over interactive UI")

	host.free()

	print("PROBE_PATCH45: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
