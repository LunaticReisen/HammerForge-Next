@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFBakeSystemType = preload("res://addons/hammerforge/systems/hf_bake_system.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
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
	_check(HFVersionType.DEV_BUILD == "p52", "HFVersion.DEV_BUILD == p52")

	# 2. Real scene: brutalist_hall_hf.tscn (with hash meta + stale baked_time + auto_spawn_player=true)
	var ps_b := load("res://maps/test/light/brutalist_hall_hf.tscn") as PackedScene
	_check(ps_b != null, "Loaded brutalist_hall_hf.tscn")
	if ps_b != null:
		var inst_b := ps_b.instantiate()
		root.add_child(inst_b)
		await process_frame
		await process_frame
		var lr_b = inst_b.get_node_or_null("LevelRoot")
		var lgi_b := inst_b.get_node_or_null("LightmapGI") as LightmapGI
		var orig_bg_b = lr_b.baked_container if lr_b else null
		var orig_lm_b: LightmapGIData = lgi_b.light_data if lgi_b else null
		_check(lr_b != null and lgi_b != null and orig_lm_b != null, "brutalist_hall_hf has LevelRoot + LightmapGI + light_data")
		if lr_b != null and lgi_b != null:
			# Even with the legacy auto-nodraw-polluted hash currently saved on disk,
			# plain F6 (_start_playtest({})) MUST preserve BakedGeometry and LightmapGI.light_data!
			await lr_b._start_playtest({})
			_check(lgi_b.light_data == orig_lm_b, "brutalist_hall_hf _start_playtest({}) preserves LightmapGI.light_data even with old polluted hash")
			_check(lr_b.baked_container == orig_bg_b and lr_b.baked_container.visible, "brutalist_hall_hf keeps BakedGeometry visible")

			# Re-bake with fixed p52: stored hash MUST match runtime fingerprint AFTER _restore_auto_nodraw_pass!
			var rebaked_ok: bool = await lr_b.bake(true, true)
			_check(rebaked_ok, "p52 bake() succeeds on brutalist_hall_hf")
			var stored_after: int = int(lr_b.baked_container.get_meta(HFBakeSystemType.BAKED_GEO_HASH_META, -1))
			var runtime_fp_after: int = int(lr_b.bake_system.compute_geometry_fingerprint())
			_check(stored_after == runtime_fp_after, "p52 stored hash matches runtime fingerprint AFTER auto-nodraw restore (stored=%d fp=%d)" % [stored_after, runtime_fp_after])
			_check(bool(lr_b.can_reuse_baked_for_playtest()), "brutalist_hall_hf can_reuse_baked_for_playtest() == true after p52 bake")

			# Dirty brush id without actual geometry change must STILL reuse when hash matches
			lr_b._dirty_brush_ids["fake_id"] = true
			_check(bool(lr_b.can_reuse_baked_for_playtest()), "matching hash overrides stale _dirty_brush_ids")
			lr_b._dirty_brush_ids.erase("fake_id")

			# Moving player_start (DraftEntity) must NOT invalidate bake reuse
			if lr_b.entities_node and lr_b.entities_node.get_child_count() > 0:
				var ent := lr_b.entities_node.get_child(0) as Node3D
				var old_pos := ent.global_position
				ent.global_position += Vector3(2.0, 0.0, 1.0)
				_check(not bool(lr_b.bake_system.has_stale_settings()), "moving player_start does not trip has_stale_settings()")
				_check(bool(lr_b.can_reuse_baked_for_playtest()), "moving player_start keeps can_reuse_baked_for_playtest() == true")
				ent.global_position = old_pos

			# Real brush move MUST return false for can_reuse_baked_for_playtest()
			if lr_b.draft_brushes_node and lr_b.draft_brushes_node.get_child_count() > 0:
				var db := lr_b.draft_brushes_node.get_child(0) as Node3D
				var old_db := db.position
				db.position += Vector3(5.0, 0.0, 0.0)
				_check(not bool(lr_b.can_reuse_baked_for_playtest()), "real brush move makes can_reuse_baked_for_playtest() == false")
				_check(str(lr_b.playtest_rebake_reason({})) == "hash_mismatch", "playtest_rebake_reason reports hash_mismatch")
				# Even with a real brush move, plain F6 must STILL keep LightmapGI intact!
				await lr_b._start_playtest({})
				_check(lgi_b.light_data == orig_lm_b, "plain F6 keeps LightmapGI.light_data even when brush moved")
				db.position = old_db
		inst_b.queue_free()
		await process_frame

	# 3. Real scene: lightmap_hf.tscn (legacy scene without hash meta)
	var ps_l := load("res://maps/test/light/lightmap_hf.tscn") as PackedScene
	_check(ps_l != null, "Loaded lightmap_hf.tscn")
	if ps_l != null:
		var inst_l := ps_l.instantiate()
		root.add_child(inst_l)
		await process_frame
		await process_frame
		var lr_l = inst_l.get_node_or_null("LevelRoot")
		var lgi_l := inst_l.get_node_or_null("LightmapGI") as LightmapGI
		var orig_lm_l: LightmapGIData = lgi_l.light_data if lgi_l else null
		_check(lr_l != null and lgi_l != null and orig_lm_l != null, "lightmap_hf has LevelRoot + LightmapGI + light_data")
		if lr_l != null and lgi_l != null:
			_check(bool(lr_l._full_reconcile_needed), "lightmap_hf naturally sets _full_reconcile_needed on open")
			_check(bool(lr_l.can_reuse_baked_for_playtest()), "legacy lightmap_hf can_reuse_baked_for_playtest() == true despite _full_reconcile_needed")
			await lr_l._start_playtest({})
			_check(lgi_l.light_data == orig_lm_l, "lightmap_hf _start_playtest({}) preserves LightmapGI.light_data")
		inst_l.queue_free()
		await process_frame

	# 4. Source check: plugin.gd blend create flow (AME-230, AME-231)
	var plugin_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin.gd")
	var fn_idx := plugin_src.find("func _on_blend_material_create_requested(")
	var next_fn_idx := plugin_src.find("\nfunc ", fn_idx + 10) if fn_idx >= 0 else -1
	var fn_body := plugin_src.substr(fn_idx, (next_fn_idx - fn_idx) if next_fn_idx > fn_idx else 3000) if fn_idx >= 0 else ""
	_check(fn_idx >= 0, "Found _on_blend_material_create_requested in plugin.gd")
	_check(not fn_body.contains("show_palette()"), "_on_blend_material_create_requested no longer calls show_palette()")
	_check(fn_body.count("set_selected_index(") >= 2 and fn_body.count(", true)") >= 2, "_on_blend_material_create_requested calls set_selected_index(..., true)")
	_check(fn_body.count("show_blend_drawer_for(") >= 2, "_on_blend_material_create_requested opens blend recipe drawer")

	# 5. HFMaterialBrowser: IMPORTED keeps ephemeral draft visible + auto drawer + folder switch (AME-230/231/232)
	var mb := HFMaterialBrowserType.new()
	root.add_child(mb)
	var mm := MaterialManagerType.new()
	root.add_child(mm)
	var imported_mat := load("res://textures/dev/texture_08.tres") as Material
	var draft_blend := HFBlendMaterialHelperType.create_blend_material("", [imported_mat], true)
	mm.materials.append(imported_mat)
	mm.materials.append(draft_blend)
	mb.set_material_manager(mm)
	mb._view_mode = HFMaterialBrowserType.ViewMode.IMPORTED
	mb._selected_folders.clear()
	mb.rebuild()
	_check(mb._view_mode == HFMaterialBrowserType.ViewMode.IMPORTED, "browser stays in IMPORTED mode")
	_check(mb._cell_to_palette_index.has(1), "IMPORTED grid shows ephemeral DRAFT blend material at palette slot 1")
	_check(mb._cell_to_palette_index.has(0), "IMPORTED grid still shows imported project material at slot 0")

	# Default set_selected_index(idx) keeps drawer closed (right-click regression guard)
	mb._blend_drawer.visible = false
	mb.set_selected_index(1)
	_check(not mb._blend_drawer.visible, "set_selected_index(1) default keeps blend drawer closed")
	mb.set_selected_index(1, true)
	_check(mb._blend_drawer.visible, "set_selected_index(1, true) opens blend drawer automatically")

	# Folder click from PALETTE auto-switches to IMPORTED
	mb._populate_view_toggle([{"folder": "res://textures/dev", "label": "dev", "count": 1}])
	mb._view_mode = HFMaterialBrowserType.ViewMode.PALETTE
	mb._selected_folders.clear()
	mb._on_view_menu_id_pressed(HFMaterialBrowserType.FOLDER_ITEM_ID_BASE)
	_check(mb._view_mode == HFMaterialBrowserType.ViewMode.IMPORTED, "clicking folder from PALETTE auto-switches to IMPORTED")
	_check(mb._selected_folders.has("res://textures/dev"), "folder filter applied cleanly")
	_check(mb._cell_to_palette_index.size() >= 1, "folder grid is NOT blank after switching from PALETTE")

	mb.queue_free()
	mm.queue_free()
	await process_frame

	print("PROBE_PATCH52: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
