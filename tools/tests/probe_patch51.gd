@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const HFBakeSystemType = preload("res://addons/hammerforge/systems/hf_bake_system.gd")
const HFSplitWorkspaceType = preload("res://addons/hammerforge/ui/hf_split_workspace.gd")
const HFConsoleControlsType = preload("res://addons/hammerforge/ui/hf_console_controls.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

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


func _make_box(lr: LevelRootType, pos: Vector3, sz: Vector3) -> DraftBrushType:
	var b := lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": sz,
		"origin": pos,
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	if b != null:
		b.global_position = pos
	return b


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p51", "HFVersion.DEV_BUILD == p51")

	# 2. Deterministic geometry fingerprint
	var host := Node3D.new()
	root.add_child(host)
	var lr := LevelRootType.new()
	host.add_child(lr)
	var b1 := _make_box(lr, Vector3(0, 1, 0), Vector3(2, 2, 2))
	_check(b1 != null, "Created test DraftBrush")

	var fp1: int = lr.bake_system.compute_geometry_fingerprint()
	var fp2: int = lr.bake_system.compute_geometry_fingerprint()
	_check(fp1 > 0 and fp1 == fp2, "compute_geometry_fingerprint is deterministic non-negative int")

	b1.position = Vector3(1, 1, 0)
	var fp_moved: int = lr.bake_system.compute_geometry_fingerprint()
	_check(fp_moved != fp1, "fingerprint changes when brush moves")
	b1.position = Vector3(0, 1, 0)
	var fp_restored: int = lr.bake_system.compute_geometry_fingerprint()
	_check(fp_restored == fp1, "fingerprint restores exactly when brush moves back")

	# Cordon extra regions affect fingerprint when cordon is enabled
	lr.cordon_enabled = true
	var fp_cordon_on: int = lr.bake_system.compute_geometry_fingerprint()
	_check(fp_cordon_on != fp1, "fingerprint changes when cordon_enabled flips")
	lr.cordon_extra_aabbs = [AABB(Vector3(10, 0, 10), Vector3(4, 4, 4))]
	var fp_cordon_extra: int = lr.bake_system.compute_geometry_fingerprint()
	_check(fp_cordon_extra != fp_cordon_on, "fingerprint reflects cordon_extra_aabbs")
	lr.cordon_enabled = false
	lr.cordon_extra_aabbs = []

	# 3. Legacy scene without BAKED_GEO_HASH_META must NOT trigger runtime rebake
	if lr.baked_container == null:
		var bc := Node3D.new()
		bc.name = "BakedGeometry"
		lr.add_child(bc)
		lr.baked_container = bc
	var dummy_mesh := MeshInstance3D.new()
	lr.baked_container.add_child(dummy_mesh)
	_check(not lr.baked_container.has_meta(HFBakeSystemType.BAKED_GEO_HASH_META), "Simulated legacy BakedGeometry has no hash meta")
	_check(not lr.should_runtime_playtest_rebake({}), "Legacy BakedGeometry without hash meta does NOT trigger runtime rebake")
	_check(lr.should_runtime_playtest_rebake({"force_runtime_bake": true}), "force_runtime_bake still triggers rebake")
	_check(lr.should_runtime_playtest_rebake({"cordon": AABB(Vector3.ZERO, Vector3.ONE)}), "cordon request still triggers rebake")

	# Mismatched hash DOES return true for should_runtime_playtest_rebake (for Alt+P/warnings)
	lr.baked_container.set_meta(HFBakeSystemType.BAKED_GEO_HASH_META, fp1 + 12345)
	_check(lr.should_runtime_playtest_rebake({}), "Mismatched hash meta returns true for should_runtime_playtest_rebake")

	# 4. LightmapGI protection during debug run / non-rebake checks
	var lgi := LightmapGI.new()
	lgi.name = "LightmapGI"
	var lm_data := LightmapGIData.new()
	lgi.light_data = lm_data
	host.add_child(lgi)
	lr.baked_container.set_meta(HFBakeSystemType.BAKED_TIME_META, 9999999999)

	# Non-rebake check must NEVER clear light_data
	var disabled_no_rebake: int = lr._disable_stale_lightmaps_for_playtest(false)
	_check(disabled_no_rebake == 0 and lgi.light_data == lm_data, "_disable_stale_lightmaps_for_playtest(false) preserves light_data")

	# _sync_stale_bake_for_debug_run with existing BakedGeometry (even stale hash + huge baked_time)
	# must NOT rebake or replace BakedGeometry and must NOT clear lgi.light_data
	lr.draft_brushes_node.visible = true
	lr.baked_container.visible = false
	await lr._sync_stale_bake_for_debug_run()
	_check(lgi.light_data == lm_data, "_sync_stale_bake_for_debug_run keeps LightmapGI.light_data intact")
	_check(lr.baked_container.visible and not lr.draft_brushes_node.visible, "_sync_stale_bake_for_debug_run shows BakedGeometry and hides DraftBrushes")
	_check(lr.baked_container.get_child_count() == 1 and lr.baked_container.get_child(0) == dummy_mesh, "_sync_stale_bake_for_debug_run does not replace BakedGeometry")

	# Explicit geo_just_rebaked=true DOES temporarily clear light_data
	var disabled_rebaked: int = lr._disable_stale_lightmaps_for_playtest(true)
	_check(disabled_rebaked == 1 and lgi.light_data == null, "_disable_stale_lightmaps_for_playtest(true) clears light_data after runtime geometry rebuild")

	# 5. Bottom HFSplitWorkspace header visibility & vertical split prohibition
	var bot_ws := HFSplitWorkspaceType.new()
	bot_ws.workspace_id = "bottom"
	bot_ws.auto_hide_single_header = true
	bot_ws.size = Vector2(960, 240)
	root.add_child(bot_ws)
	var m_console := Control.new()
	var m_level := Control.new()
	bot_ws.register_module("console", "Console", m_console)
	_check(not bot_ws._pane_a.header_bg.visible, "Single unsplit module in bottom workspace hides pane_a header")

	bot_ws.register_module("level", "Level", m_level)
	bot_ws.apply_state({
		"split_mode": HFSplitWorkspaceType.SplitMode.VERTICAL,
		"pane_a": ["console"],
		"pane_b": ["level"],
		"active_a": "console",
		"active_b": "level",
	})
	_check(bot_ws._split_mode == HFSplitWorkspaceType.SplitMode.HORIZONTAL, "Bottom workspace converts VERTICAL split_mode to HORIZONTAL")
	_check(not bot_ws._split.vertical, "Bottom workspace SplitContainer stays horizontal")
	_check(bot_ws._pane_a.header_bg.visible and bot_ws._pane_b.header_bg.visible, "Bottom workspace shows BOTH pane headers when split (no orphan pane)")

	bot_ws.cycle_split_mode()
	_check(bot_ws._split_mode != HFSplitWorkspaceType.SplitMode.VERTICAL, "cycle_split_mode skips VERTICAL in bottom workspace")
	bot_ws.cycle_split_mode()
	_check(bot_ws._split_mode != HFSplitWorkspaceType.SplitMode.VERTICAL, "cycle_split_mode never enters VERTICAL in bottom workspace")

	# Zone checks never return top/bottom in bottom workspace
	bot_ws._pane_a.size = Vector2(400, 200)
	bot_ws._pane_a.header_bg.size = Vector2(400, 30)
	_check(bot_ws._pane_a._zone_for_pos(Vector2(200, 45)) == "merge", "bottom pane top area maps to merge, not top")
	_check(bot_ws._pane_a._zone_for_pos(Vector2(200, 190)) == "merge", "bottom pane bottom area maps to merge, not bottom")
	_check(bot_ws._pane_a._zone_for_pos(Vector2(20, 100)) == "left", "bottom pane left area maps to left")
	_check(bot_ws._pane_a._zone_for_pos(Vector2(380, 100)) == "right", "bottom pane right area maps to right")

	# 6. Single active hover pane & DropOverlay mouse exit clearing
	HFSplitWorkspaceType._dragging_tab_active = true
	var drag_payload := {"type": "hf_workspace_tab", "module_id": "level", "from_workspace": "floating", "from_pane": -1}
	bot_ws._pane_a.size = Vector2(400, 200)
	bot_ws._pane_b.size = Vector2(400, 200)
	_check(bot_ws._pane_a._can_drop_data(Vector2(200, 100), drag_payload), "pane_a accepts drag payload")
	_check(bot_ws._pane_a._hover_zone != "", "pane_a sets hover zone")
	_check(bot_ws._pane_b._can_drop_data(Vector2(200, 100), drag_payload), "pane_b accepts drag payload")
	_check(bot_ws._pane_a._hover_zone == "" and bot_ws._pane_b._hover_zone != "", "entering pane_b immediately clears pane_a hover zone")
	bot_ws._pane_b.drop_overlay.notification(Control.NOTIFICATION_MOUSE_EXIT)
	_check(bot_ws._pane_b._hover_zone == "", "DropOverlay NOTIFICATION_MOUSE_EXIT clears hover zone even while dragging")
	HFSplitWorkspaceType._dragging_tab_active = false
	HFSplitWorkspaceType.clear_all_hover_overlays()

	# 7. apply_drop removes module_id from both sides
	bot_ws.apply_state({
		"split_mode": HFSplitWorkspaceType.SplitMode.HORIZONTAL,
		"pane_a": ["console"],
		"pane_b": ["level"],
		"active_a": "console",
		"active_b": "level",
	})
	bot_ws.apply_drop("level", 0, 0, "left")
	_check(bot_ws._pane_a_ids == ["level"] and bot_ws._pane_b_ids == ["console"], "apply_drop cleans both panes even with mismatched from_pane")

	# 8. plugin.gd wires reclaim_drop_requested
	var plugin_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin.gd")
	_check(plugin_src.contains("reclaim_drop_requested.connect(_on_main_workspace_reclaim_drop)"), "plugin.gd connects main reclaim_drop_requested")
	_check(plugin_src.contains("reclaim_drop_requested.connect(_on_bottom_workspace_reclaim_drop)"), "plugin.gd connects bottom reclaim_drop_requested")

	# 9. HFConsoleControls narrow card sizing & clip_text
	var controls := HFConsoleControlsType.new()
	root.add_child(controls)
	var all_cards_compact := true
	var any_card := false
	for gb in controls._group_boxes:
		any_card = true
		var box_node: Control = gb["node"]
		if box_node.custom_minimum_size.x > 250.0 or not box_node.clip_contents:
			all_cards_compact = false
	_check(any_card and all_cards_compact, "HFConsoleControls cards <= 250px with clip_contents=true")
	var all_toggles_clip := true
	var any_toggle := false
	for entry in controls._rows:
		if str(entry.get("kind", "")) == "toggle":
			any_toggle = true
			var cb: CheckButton = entry["control"]
			if not cb.clip_text:
				all_toggles_clip = false
	_check(any_toggle and all_toggles_clip, "HFConsoleControls toggles enable clip_text")

	# 10. zh_CN translations for Lock baked geometry & summary format
	var prev_lang := HFTranslationType.language
	HFTranslationType.apply_language("zh_CN")
	_check(HFTranslationType.t("Lock baked geometry") == "锁定烘焙网格", "zh_CN translates 'Lock baked geometry'")
	_check(
		HFTranslationType.t("{problem} problem(s), {warn} to review").format({"problem": 1, "warn": 3}) == "1 个问题，3 项待检查",
		"zh_CN translates '{problem} problem(s), {warn} to review'"
	)
	_check(
		HFTranslationType.tn("{count} problem", "{count} problems", 2).format({"count": 2}) == "2 个问题",
		"zh_CN translates plural '{count} problems'"
	)
	var panel_src := FileAccess.get_file_as_string("res://addons/hammerforge/ui/hf_console_panel.gd")
	_check(panel_src.contains("{problem} problem(s), {warn} to review"), "hf_console_panel._render_summary uses placeholder translation")
	HFTranslationType.apply_language(prev_lang)

	print("PROBE_PATCH51: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
