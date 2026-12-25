@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFMaterialUseType = preload("res://addons/hammerforge/hf_material_use.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFEditorThemeType = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFUIFactoryType = preload("res://addons/hammerforge/ui/hf_ui_factory.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const ManageTabBuilderType = preload("res://addons/hammerforge/ui/manage_tab_builder.gd")
const HFDockVisgroupHandlerType = preload("res://addons/hammerforge/dock_visgroup_handler.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const MaterialManagerType = preload("res://addons/hammerforge/material_manager.gd")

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
	_check(HFVersionType.DEV_BUILD == "p53", "HFVersion.DEV_BUILD == p53")

	# 2. Bug 1 (AME-233): default unassigned faces (material_idx = -1) must NEVER be counted
	var lr := LevelRootType.new()
	root.add_child(lr)
	var b := lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"origin": Vector3.ZERO,
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	_check(b != null and b.faces.size() == 6, "Created 6-face box brush")
	if b != null:
		for f in b.faces:
			f.material_idx = -1
		HFMaterialUseType.invalidate(lr)
		var c1: Dictionary = HFMaterialUseType.counts(lr)
		_check(not c1.has(-1), "HFMaterialUse.counts skips material_idx == -1")
		b.faces[0].material_idx = 0
		HFMaterialUseType.invalidate(lr)
		var c2: Dictionary = HFMaterialUseType.counts(lr)
		_check(not c2.has(-1) and int(c2.get(0, 0)) == 1, "HFMaterialUse.counts counts slot 0 accurately and skips -1")

	# 3. Bug 2 (AME-236): evict_deleted_project_path & blend delete allows idx < 0 with disk path
	var mb := HFMaterialBrowserType.new()
	root.add_child(mb)
	var mm := MaterialManagerType.new()
	root.add_child(mm)
	var tex_mat := load("res://textures/dev/texture_08.tres") as Material
	mm.materials.append(tex_mat)
	mb.set_material_manager(mm)
	mb._use_counts = {-1: 324, 0: 2}
	_check(mb.use_count(-1) == 0, "HFMaterialBrowser.use_count(-1) always returns 0")
	_check(mb.use_count(0) == 2, "HFMaterialBrowser.use_count(0) returns real count")

	mb._project_paths = PackedStringArray(["res://textures/dev/texture_08.tres", "res://fake/deleted_blend.tres"])
	mb._project_mat_cache["res://fake/deleted_blend.tres"] = tex_mat
	mb._thumb_cache["res://fake/deleted_blend.tres"] = ImageTexture.new()
	mb.evict_deleted_project_path("res://fake/deleted_blend.tres")
	_check(not mb._project_paths.has("res://fake/deleted_blend.tres"), "evict_deleted_project_path removes from _project_paths")
	_check(not mb._project_mat_cache.has("res://fake/deleted_blend.tres"), "evict_deleted_project_path removes from _project_mat_cache")
	_check(not mb._thumb_cache.has("res://fake/deleted_blend.tres"), "evict_deleted_project_path removes from _thumb_cache")

	var plugin_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin.gd")
	var bd_idx := plugin_src.find("func _on_blend_delete_requested(")
	var bd_end := plugin_src.find("\nfunc ", bd_idx + 10)
	var bd_body := plugin_src.substr(bd_idx, bd_end - bd_idx)
	_check(bd_body.contains("if idx < 0 and old_path == \"\":") , "_on_blend_delete_requested allows deleting disk blend with idx < 0")
	var dn_idx := plugin_src.find("func delete_blend_material_now(")
	var dn_end := plugin_src.find("\nfunc ", dn_idx + 10)
	var dn_body := plugin_src.substr(dn_idx, dn_end - dn_idx)
	_check(dn_body.contains("if idx < 0 and old_path == \"\":") , "delete_blend_material_now allows deleting disk blend with idx < 0")
	_check(dn_body.contains("evict_deleted_project_path(old_path)"), "delete_blend_material_now evicts deleted path immediately")

	var dock_src := FileAccess.get_file_as_string("res://addons/hammerforge/dock.gd")
	var rm_idx := dock_src.find("func _on_material_remove(")
	var rm_end := dock_src.find("\nfunc ", rm_idx + 10)
	var rm_body := dock_src.substr(rm_idx, rm_end - rm_idx)
	_check(rm_body.contains("material_delete_requested.emit"), "dock._on_material_remove forwards to safe file delete in IMPORTED view")

	# 4. Bug 3 (AME-234): style_hud_button resets icon_alignment when transitioning icon-only -> text
	var test_btn := Button.new()
	var img := Image.create(12, 12, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)
	test_btn.icon = ImageTexture.create_from_image(img)
	test_btn.text = ""
	HFEditorThemeType.style_hud_button(test_btn, null, null, "normal")
	_check(test_btn.icon_alignment == HORIZONTAL_ALIGNMENT_CENTER, "icon-only HUD button centers icon")
	test_btn.text = "NoDraw"
	HFEditorThemeType.style_hud_button(test_btn, null, null, "normal")
	_check(test_btn.icon_alignment == HORIZONTAL_ALIGNMENT_LEFT, "text HUD button resets icon_alignment to LEFT (no overlap)")
	test_btn.queue_free()

	# Also verify hidden_swatch narrow -> wide transition
	mb.size = Vector2(280, 300)
	mb._reparent_controls_for_layout(false)
	_check(mb.hidden_swatch.text == "" and mb.hidden_swatch.icon_alignment == HORIZONTAL_ALIGNMENT_CENTER, "hidden_swatch narrow mode centers icon")
	mb.size = Vector2(520, 300)
	mb._reparent_controls_for_layout(false)
	_check(mb.hidden_swatch.text == "NoDraw" and mb.hidden_swatch.icon_alignment == HORIZONTAL_ALIGNMENT_LEFT, "hidden_swatch wide mode aligns icon LEFT")

	# 5. Bug 4 (AME-235): HFUIFactory templates & English 260px narrow-width audit
	var prev_lang := HFTranslationType.language
	HFTranslationType.apply_language("en")

	var fbtn := HFUIFactoryType.make_button("Play Selected Area")
	_check(fbtn.clip_text and fbtn.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS, "HFUIFactory.make_button enables clip_text + ellipsis")
	fbtn.queue_free()
	var fopt := HFUIFactoryType.make_option(["Very Long English Option Label Here"])
	_check(not fopt.fit_to_longest_item and fopt.clip_text, "HFUIFactory.make_option uses fit_option()")
	fopt.queue_free()
	var fwrap := HFUIFactoryType.make_wrap_row(8, 2)
	_check(fwrap is HFlowContainer, "HFUIFactory.make_wrap_row returns HFlowContainer")
	fwrap.queue_free()

	# Build actual Level tab sections using real ManageTabBuilder + HFDockVisgroupHandler in English
	var dock_scene := preload("res://addons/hammerforge/dock.tscn").instantiate()
	root.add_child(dock_scene)
	await process_frame
	var manage_vbox := dock_scene.manage_tab.get_node_or_null("ManageMargin/ManageVBox") as VBoxContainer if dock_scene.manage_tab else null
	_check(manage_vbox != null, "Dock ManageVBox exists")
	if manage_vbox != null:
		var min_w := manage_vbox.get_combined_minimum_size().x
		_check(min_w <= 260.0, "ManageVBox English combined_minimum_size.x <= 260 (got %.1f)" % min_w)
		for child in manage_vbox.get_children():
			if child is Control:
				var cw := (child as Control).get_combined_minimum_size().x
				if cw > 260.0:
					printerr("  WIDE ManageVBox child: %s min_w=%.1f" % [child.name, cw])
	# Also verify Bake Pipeline row is an HFlowContainer
	var found_flow := false
	for node in dock_scene.find_children("*", "HFlowContainer", true, false):
		if node is HFlowContainer and node.get_child_count() >= 3:
			found_flow = true
			break
	_check(found_flow, "Bake Pipeline / Visgroups multi-checkbox rows use HFlowContainer")

	dock_scene.queue_free()
	mb.queue_free()
	mm.queue_free()
	lr.queue_free()
	HFTranslationType.apply_language(prev_lang)
	await process_frame

	print("PROBE_PATCH53: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
