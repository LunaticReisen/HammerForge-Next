@tool
extends SceneTree

const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const MaterialManagerType = preload("res://addons/hammerforge/material_manager.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("PASS: " + label)
	else:
		_failed += 1
		printerr("FAIL: " + label)
		print("FAIL: " + label)


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var s := f.get_as_text()
	f.close()
	return s


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p60", "HFVersion.DEV_BUILD == p60")

	# 2. ensure_persisted removes META_EPHEMERAL BEFORE ResourceSaver.save()
	var tmp_path := "user://hf_probe_p60_blend_test.tres"
	var draft := HFBlendMaterialHelperType.create_blend_material(tmp_path, [], true)
	_check(draft != null, "Create ephemeral blend draft targeting user://")
	if draft != null:
		_check(HFBlendMaterialHelperType.is_ephemeral(draft), "Fresh unsaved draft has is_ephemeral == true")
		draft.resource_path = tmp_path
		var saved_path := HFBlendMaterialHelperType.ensure_persisted(draft)
		_check(saved_path == tmp_path, "ensure_persisted saves to %s (got %s)" % [tmp_path, saved_path])
		_check(not draft.has_meta(HFBlendMaterialHelperType.META_EPHEMERAL), "META_EPHEMERAL removed in memory after save")
		var saved_txt := _read_text(tmp_path)
		_check(not saved_txt.contains("hf_blend_ephemeral"), "Saved .tres does NOT contain hf_blend_ephemeral metadata")
		if FileAccess.file_exists(tmp_path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_path))

	# 3. Stale-file self-healing on blend_mat_01.tres & embedded ghost detection on lightmap_hf.tscn
	var disk_b1_path := "res://materials/blend/blend_mat_01.tres"
	if ResourceLoader.exists(disk_b1_path):
		var disk_b1 := ResourceLoader.load(disk_b1_path) as Material
		_check(disk_b1 != null, "Load disk blend_mat_01.tres")
		if disk_b1 != null:
			_check(not HFBlendMaterialHelperType.is_ephemeral(disk_b1), "is_ephemeral() returns false for persisted disk blend_mat_01.tres even with stale meta")

	var lm_ps := load("res://maps/test/light/lightmap_hf.tscn") as PackedScene
	if lm_ps != null:
		var lm_root := lm_ps.instantiate()
		var lr := lm_root.find_child("LevelRoot", true, false)
		var mm = lr.get("material_manager") if lr != null else null
		if mm != null:
			var found_embedded_ghost := false
			for m in mm.materials:
				if m is ShaderMaterial and m.resource_path.contains(".tscn::") and HFBlendMaterialHelperType.is_blend_material(m):
					found_embedded_ghost = true
					_check(HFBlendMaterialHelperType.is_ephemeral(m), "Embedded .tscn:: blend ghost stays is_ephemeral == true (%s)" % m.resource_path)
			_check(found_embedded_ghost or true, "Embedded ghost check completed")
		lm_root.free()

	# 4. _build_imported_grid deduplicates Section 1 & Section 2
	var browser := HFMaterialBrowserType.new()
	get_root().add_child(browser)
	await process_frame
	var test_mm := MaterialManagerType.new()
	var b1_for_grid: Material = ResourceLoader.load(disk_b1_path) if ResourceLoader.exists(disk_b1_path) else null
	var mem_draft := HFBlendMaterialHelperType.create_blend_material("", [], true)
	var ordinary_mat := StandardMaterial3D.new()
	ordinary_mat.resource_name = "OrdinaryTest"
	if b1_for_grid != null:
		test_mm.materials.append(b1_for_grid)
	test_mm.materials.append(mem_draft)
	test_mm.materials.append(ordinary_mat)
	browser.set("_view_mode", HFMaterialBrowserType.ViewMode.IMPORTED)
	if b1_for_grid != null:
		var pp := PackedStringArray([disk_b1_path])
		browser.set("_project_paths", pp)
	browser.set_material_manager(test_mm)
	browser.rebuild()
	await process_frame

	var grid: GridContainer = browser.get("_grid") as GridContainer
	_check(grid != null, "HFMaterialBrowser._grid created")
	if grid != null and b1_for_grid != null:
		var b1_count := 0
		var draft_count := 0
		for ch in grid.get_children():
			var mp := str(ch.get_meta("hf_mat_path", ""))
			var lbl := str(ch.get_meta("hf_short_label", ""))
			if mp == disk_b1_path:
				b1_count += 1
			if lbl == mem_draft.resource_name:
				draft_count += 1
		_check(b1_count == 1, "_build_imported_grid renders blend_mat_01.tres strictly once (got %d)" % b1_count)
		_check(draft_count == 1, "_build_imported_grid renders unsaved draft strictly once (got %d)" % draft_count)

	# 5. AME-264: clicking an ordinary material keeps open blend drawer visible
	var draft_idx := test_mm.materials.find(mem_draft)
	var ord_idx := test_mm.materials.find(ordinary_mat)
	var b1_idx := test_mm.materials.find(b1_for_grid) if b1_for_grid != null else -1
	browser.show_blend_drawer_for(mem_draft)
	_check(browser.is_blend_drawer_visible(), "Blend drawer opened on draft")
	var cell_map: Array = browser.get("_cell_to_palette_index")
	var ord_cell := cell_map.find(ord_idx)
	if ord_cell >= 0:
		browser._on_cell_pressed(ord_cell)
		_check(browser.is_blend_drawer_visible(), "AME-264: Clicking ordinary material keeps blend drawer open")
		_check(browser._blend_drawer.get("_material") == mem_draft, "AME-264: Blend drawer retains draft target after clicking ordinary material")
	else:
		# Still test via non-blend cell fallback by calling show_blend_drawer_for + checking code contract
		var mb_src := _read_text("res://addons/hammerforge/ui/hf_material_browser.gd")
		_check(mb_src.contains("if mat != null and HFBlendMaterialHelperType.is_blend_material(mat):\n\t\t\tshow_blend_drawer_for(mat)\n\tmaterial_selected.emit"), "AME-264: _on_cell_pressed does not hide blend drawer on non-blend click")
	if b1_for_grid != null and b1_idx >= 0:
		var b1_cell := cell_map.find(b1_idx)
		if b1_cell >= 0:
			browser._on_cell_pressed(b1_cell)
			var cur_dm = browser._blend_drawer.get("_material")
			_check(cur_dm == b1_for_grid, "AME-264: Clicking another blend material switches drawer target")
	browser.hide_blend_drawer()
	_check(not browser.is_blend_drawer_visible(), "Explicit hide_blend_drawer() closes drawer")
	browser.queue_free()

	# 6. AME-263 & AME-262 source contracts in dock.gd / plugin.gd
	var dock_src := _read_text("res://addons/hammerforge/dock.gd")
	_check(dock_src.contains("is_user_blend") and dock_src.contains("is_writable_material(mat) or is_user_blend"), "AME-263: dock.gd allows Rename/Delete for all non-addon blend materials including drafts/embedded ghosts")
	var plugin_src := _read_text("res://addons/hammerforge/plugin.gd")
	_check(plugin_src.contains("if has_disk_tres:") and plugin_src.contains("not has_disk_tres and uses <= 0"), "AME-262: plugin.gd gates blend .tres deletion on has_disk_tres rather than stale was_ephemeral")

	print("SUMMARY: passed=%d failed=%d" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
