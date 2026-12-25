@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFKeymapType = preload("res://addons/hammerforge/hf_keymap.gd")
const HFViewportShadingType = preload("res://addons/hammerforge/systems/hf_viewport_shading.gd")
const HFLiveBakeSyncType = preload("res://addons/hammerforge/hf_live_bake_sync.gd")
const HFBakePipelineType = preload("res://addons/hammerforge/hf_bake_pipeline.gd")
const HFBakeSanityType = preload("res://addons/hammerforge/hf_bake_sanity.gd")
const HFStatusBoardType = preload("res://addons/hammerforge/hf_status_board.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const DraftEntityType = preload("res://addons/hammerforge/draft_entity.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


class MockTool extends RefCounted:
	var active: bool = false
	var _stroking: bool = false


class MockPlugin extends RefCounted:
	var _vertex_drag_active: bool = false
	var _knife_tool = null
	var _loop_cut_tool = null
	var _bevel_tool = null
	var _blend_paint_tool = null


class MockDock extends RefCounted:
	var _plugin = null


func _make_test_tex() -> ImageTexture:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.2, 0.7, 0.9, 1.0))
	return ImageTexture.create_from_image(img)


func _run() -> void:
	# T1: Version & Keymap defaults
	var rel := HFVersionType.release(true)
	var exp_disp := rel + ("-" + HFVersionType.DEV_BUILD if HFVersionType.DEV_BUILD != "" else "")
	_check(HFVersionType.display(true) == exp_disp, "T1.1 HFVersion.display() matches release+DEV_BUILD")
	var km := HFKeymapType.load_or_default("")
	var ev_alt_z := InputEventKey.new()
	ev_alt_z.keycode = KEY_Z
	ev_alt_z.alt_pressed = true
	ev_alt_z.pressed = true
	var ev_shift_z := InputEventKey.new()
	ev_shift_z.keycode = KEY_Z
	ev_shift_z.shift_pressed = true
	ev_shift_z.pressed = true
	_check(km.matches("toggle_viewport_xray", ev_alt_z), "T1.2 Alt+Z maps to toggle_viewport_xray")
	_check(km.matches("toggle_viewport_wireframe", ev_shift_z), "T1.3 Shift+Z maps to toggle_viewport_wireframe")
	_check(HFKeymapType.EVERY_MODE.has("toggle_viewport_xray"), "T1.4 toggle_viewport_xray in EVERY_MODE")
	_check(HFKeymapType.EVERY_MODE.has("toggle_viewport_wireframe"), "T1.5 toggle_viewport_wireframe in EVERY_MODE")

	# Build a minimal LevelRoot scene in tree
	var wrapper := Node3D.new()
	wrapper.name = "Probe28Wrapper"
	root.add_child(wrapper)
	var lr := LevelRootType.new()
	lr.name = "LevelRoot"
	wrapper.add_child(lr)
	if lr.brush_system == null:
		lr._ready()
	await process_frame

	var tex := _make_test_tex()
	var orig_mat := StandardMaterial3D.new()
	orig_mat.albedo_texture = tex
	orig_mat.albedo_color = Color(0.9, 0.4, 0.2, 1.0)
	lr.material_manager.add_material(orig_mat)

	var b1: Node3D = lr.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(0, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b1.material_override = orig_mat
	var b2: Node3D = lr.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(4, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b2.brush_id = "b2_unpainted"
	b2.get_faces()
	# Clear face material_idx on b2 so missing_material fires cleanly
	for f in b2.faces:
		if f != null:
			f.material_idx = -1
	b2.material_override = null

	# T2: HFViewportShading Dual-Pass & Alpha Hash + Non-destructive restore
	var shading := HFViewportShadingType.new()
	shading.configure(HFViewportShadingType.XRayStyle.SMOOTH_DUAL_PASS, 0.42, lr)
	shading.set_xray(true, lr)
	var mi1: MeshInstance3D = b1.mesh_instance
	var ov_dual := mi1.material_override as StandardMaterial3D
	_check(ov_dual != null and ov_dual != orig_mat, "T2.1 Smooth Dual-Pass applies non-destructive override")
	_check(
		ov_dual != null
		and ov_dual.cull_mode == BaseMaterial3D.CULL_FRONT
		and ov_dual.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_DISABLED
		and ov_dual.albedo_texture == tex,
		"T2.2 Dual-Pass pass 0 renders back faces with texture and no depth write"
	)
	var pass1 := ov_dual.next_pass as StandardMaterial3D if ov_dual else null
	_check(
		pass1 != null
		and pass1.cull_mode == BaseMaterial3D.CULL_BACK
		and pass1.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_DISABLED
		and pass1.albedo_texture == tex,
		"T2.3 Dual-Pass next_pass renders front faces with texture and no depth write"
	)

	shading.configure(HFViewportShadingType.XRayStyle.ALPHA_HASH, 0.35, lr)
	var ov_hash := mi1.material_override as StandardMaterial3D
	_check(
		ov_hash != null
		and ov_hash.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
		and ov_hash.cull_mode == BaseMaterial3D.CULL_DISABLED
		and ov_hash.albedo_texture == tex,
		"T2.4 Alpha Hash mode uses TRANSPARENCY_ALPHA_HASH + CULL_DISABLED with texture"
	)
	_check(orig_mat.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED, "T2.5 Original material never mutated")

	shading.set_xray(false, lr)
	_check(mi1.material_override == orig_mat, "T2.6 restore_all() restores original material_override")

	# Blend shader albedo extraction check
	var blend_mat := ShaderMaterial.new()
	blend_mat.shader = load(HFBlendMaterialHelperType.SHADER_PATH)
	blend_mat.set_shader_parameter("albedo_base", tex)
	var extracted := HFViewportShadingType._extract_albedo(blend_mat)
	_check(extracted["texture"] == tex, "T2.7 _extract_albedo reads albedo_base from ShaderMaterial")

	# T3: Baked Mode 5-bug fixes
	var fake_baked := Node3D.new()
	fake_baked.name = "BakedGeometry"
	lr.add_child(fake_baked)
	var baked_mesh := MeshInstance3D.new()
	var box_m := BoxMesh.new()
	box_m.size = Vector3(2, 2, 2)
	baked_mesh.mesh = box_m
	baked_mesh.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	fake_baked.add_child(baked_mesh)
	lr.baked_container = fake_baked
	fake_baked.set_meta(preload("res://addons/hammerforge/systems/hf_bake_system.gd").BAKED_BRUSH_IDS_META, [b1.brush_id, b2.brush_id])
	# Simulate clean baked state (no dirty unbaked brushes)
	lr._dirty_brush_ids.clear()
	lr._full_reconcile_needed = false

	# Sync in normal baked mode -> baked visible, draft transparent
	HFLiveBakeSyncType.sync_display(lr, true)
	_check(fake_baked.visible == true, "T3.1 Normal Baked mode shows BakedGeometry")
	_check(is_equal_approx(b1.mesh_instance.transparency, 1.0), "T3.2 Normal Baked mode hides covered draft mesh")

	# Isolate b1 -> baked hidden, b1 visible & opaque
	lr.visgroup_system.isolate_nodes([b1])
	HFLiveBakeSyncType.sync_display(lr, true)
	_check(HFLiveBakeSyncType.has_visibility_override(lr) == true, "T3.3 Isolate triggers has_visibility_override")
	_check(fake_baked.visible == false, "T3.4 Isolate hides BakedGeometry in Baked mode")
	_check(b1.visible == true and is_equal_approx(b1.mesh_instance.transparency, 0.0), "T3.5 Isolated brush is opaque and visible")
	_check(b2.visible == false, "T3.6 Non-isolated brush is hidden")

	# End isolate -> baked restored
	lr.visgroup_system.end_isolate()
	HFLiveBakeSyncType.sync_display(lr, true)
	_check(fake_baked.visible == true, "T3.7 End Isolate restores BakedGeometry")

	# Blend paint override
	lr.set_meta(&"_hf_blend_paint_active", true)
	HFLiveBakeSyncType.sync_display(lr, true)
	_check(fake_baked.visible == false, "T3.8 Active Blend Paint hides BakedGeometry")
	lr.set_meta(&"_hf_blend_paint_active", false)
	HFLiveBakeSyncType.sync_display(lr, true)
	_check(fake_baked.visible == true, "T3.9 Exiting Blend Paint restores BakedGeometry")

	# Carved_* respects hf_live_bake_hidden
	var pcont := Node3D.new()
	pcont.name = "SubtractPreview"
	lr.add_child(pcont)
	var carved_mi := MeshInstance3D.new()
	carved_mi.name = "Carved_999"
	carved_mi.mesh = box_m
	carved_mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC  # intentionally static to test sanity filter too
	pcont.add_child(carved_mi)
	lr.subtract_preview._preview_container = pcont
	lr.subtract_preview._carved_cache[999] = {"brush": b1, "sig": "s", "mesh_inst": carved_mi}
	lr.subtract_preview._active_count = 1
	HFLiveBakeSyncType.sync_display(lr, true)
	_check(carved_mi.visible == false, "T3.10 Carved_* preview hides when brush is covered by BakedGeometry")

	# is_editor_interacting covers Knife / Loop Cut / Bevel / Blend Paint
	var mock_plugin := MockPlugin.new()
	var mock_dock := MockDock.new()
	mock_dock._plugin = mock_plugin
	_check(HFLiveBakeSyncType.is_editor_interacting(mock_dock, lr) == false, "T3.11 Idle editor is not interacting")
	var t_knife := MockTool.new()
	t_knife.active = true
	mock_plugin._knife_tool = t_knife
	_check(HFLiveBakeSyncType.is_editor_interacting(mock_dock, lr) == true, "T3.12 Active Knife blocks live bake")
	t_knife.active = false
	var t_bp := MockTool.new()
	t_bp.active = true
	mock_plugin._blend_paint_tool = t_bp
	_check(HFLiveBakeSyncType.is_editor_interacting(mock_dock, lr) == true, "T3.13 Active Blend Paint blocks live bake")

	# T4: HFBakePipeline runs without bool(BakeAnswer) crash
	var pipe_res: Dictionary = await HFBakePipelineType.run_pipeline(lr, {
		"sanity": true,
		"geometry": true,
		"occluder": false,
		"navmesh": false,
		"lightmap": false,
	})
	_check(bool(pipe_res.get("ok", false)) == true, "T4.1 HFBakePipeline completes without crashing")
	var stage_names: Array[String] = []
	for st in pipe_res.get("stages", []):
		stage_names.append(str(st.get("name", "")))
	_check(stage_names.has("geometry") and stage_names.has("reflection_probes"), "T4.2 Pipeline executes stages after geometry bake")

	# T5: HFBakeSanity excludes EditorGrid/Carved_*, finds player_start in Entities, catches missing_material
	var spawn := DraftEntityType.new()
	spawn.name = "InfoPlayerStart"
	spawn.entity_class = "player_start"
	lr.entities_node.add_child(spawn)

	var grid_src := FileAccess.get_file_as_string("res://addons/hammerforge/systems/hf_grid_system.gd")
	_check(
		grid_src.contains("GI_MODE_DISABLED") and grid_src.contains("_hf_editor_only"),
		"T5.1 hf_grid_system sets GI_MODE_DISABLED and _hf_editor_only on EditorGrid"
	)
	var mock_grid := MeshInstance3D.new()
	mock_grid.name = "EditorGrid"
	mock_grid.mesh = box_m
	mock_grid.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	lr.add_child(mock_grid)
	var issues: Array[Dictionary] = HFBakeSanityType.run_checks(lr)
	var saw_editor_grid := false
	var saw_carved := false
	var saw_missing_spawn := false
	var saw_missing_mat := false
	for it in issues:
		var msg := str(it.get("message", ""))
		var code := str(it.get("code", ""))
		if msg.contains("EditorGrid"):
			saw_editor_grid = true
		if msg.contains("Carved_"):
			saw_carved = true
		if code == "spawn_and_bounds" and msg.contains("No player spawn"):
			saw_missing_spawn = true
		if code == "missing_material" and msg.contains(b2.name):
			saw_missing_mat = true
	_check(not saw_editor_grid, "T5.2 Sanity check skips EditorGrid")
	_check(not saw_carved, "T5.3 Sanity check skips Carved_* preview meshes")
	_check(not saw_missing_spawn, "T5.4 Sanity check detects player_start inside LevelRoot/Entities")
	_check(saw_missing_mat, "T5.5 Sanity check still flags real missing_material on unpainted brush")

	# Status board sanity row transitions
	var ctx_unrun := HFStatusBoardType._empty_context()
	ctx_unrun["has_root"] = true
	var rows_unrun := HFStatusBoardType.evaluate(ctx_unrun)
	var r_unrun := _find_row(rows_unrun, "sanity")
	_check(not r_unrun.is_empty() and int(r_unrun["severity"]) == HFStatusBoardType.Severity.UNKNOWN, "T5.6 Status board sanity starts UNKNOWN")

	var ctx_warn := ctx_unrun.duplicate()
	ctx_warn["sanity_run"] = true
	var warn_only: Array[Dictionary] = []
	for it in issues:
		if str(it.get("code", "")) == "missing_material":
			warn_only.append(it)
	ctx_warn["sanity_issues"] = warn_only
	var r_warn := _find_row(HFStatusBoardType.evaluate(ctx_warn), "sanity")
	_check(not r_warn.is_empty() and int(r_warn["severity"]) == HFStatusBoardType.Severity.WARN, "T5.7 Status board sanity shows WARN for missing_material")

	var ctx_ok := ctx_unrun.duplicate()
	ctx_ok["sanity_run"] = true
	ctx_ok["sanity_issues"] = []
	var r_ok := _find_row(HFStatusBoardType.evaluate(ctx_ok), "sanity")
	_check(not r_ok.is_empty() and int(r_ok["severity"]) == HFStatusBoardType.Severity.OK, "T5.8 Status board sanity shows OK when clean")

	wrapper.queue_free()
	await process_frame
	if _fails.is_empty():
		print("ALL PATCH 28 PROBES PASSED")
		quit(0)
	else:
		print("PATCH 28 PROBE FAILURES: ", _fails)
		quit(1)


func _find_row(rows: Array, id: String) -> Dictionary:
	for r in rows:
		if str(r.get("id", "")) == id:
			return r
	return {}
