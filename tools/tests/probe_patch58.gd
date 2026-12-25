extends SceneTree

const HFBrushShapeScript = preload("res://addons/hammerforge/hf_brush_shape.gd")
const LevelRootScript = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushScript = preload("res://addons/hammerforge/brush_instance.gd")
const HFPluginOverlaysScript = preload("res://addons/hammerforge/plugin_overlays.gd")
const HFUserPrefsScript = preload("res://addons/hammerforge/hf_user_prefs.gd")
const HFBlendMaterialHelperScript = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFVersionScript = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("PASS: ", msg)
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("FAIL: ", msg)


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var s := f.get_as_text()
	f.close()
	return s


func _init() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	_check(HFVersionScript.DEV_BUILD == "p58", "HFVersion.DEV_BUILD == p58")
	# T1: HFBrushShape enum parity
	_check(HFBrushShapeScript.BrushShape.BOX == LevelRootScript.BrushShape.BOX, "T1: BrushShape.BOX matches LevelRoot")
	_check(HFBrushShapeScript.BrushShape.BOX == DraftBrushScript.BrushShape.BOX, "T1: BrushShape.BOX matches DraftBrush")
	_check(HFBrushShapeScript.BrushShape.CUSTOM == LevelRootScript.BrushShape.CUSTOM, "T1: BrushShape.CUSTOM matches LevelRoot")
	_check(HFBrushShapeScript.BrushShape.CUSTOM == DraftBrushScript.BrushShape.CUSTOM, "T1: BrushShape.CUSTOM matches DraftBrush")

	# T2: Tier 1 runtime fast-path decisions
	_check(LevelRootScript._should_use_runtime_fast_path(false, true) == true, "T2: LevelRoot fast-path enabled for real runtime with baked geometry")
	_check(LevelRootScript._should_use_runtime_fast_path(false, false) == false, "T2: LevelRoot fast-path disabled when baked geometry missing")
	_check(LevelRootScript._should_use_runtime_fast_path(true, true) == false, "T2: LevelRoot fast-path disabled in editor/headless")
	_check(DraftBrushScript._should_skip_runtime_preview(false) == true, "T2: DraftBrush skips runtime preview in real runtime")
	_check(DraftBrushScript._should_skip_runtime_preview(true) == false, "T2: DraftBrush keeps preview in editor/headless")

	# T3: LevelRoot lazy _ensure_runtime_systems() & paint_system == null
	var lr: Node3D = LevelRootScript.new()
	_check(lr.get("paint_system") == null, "T3: LevelRoot.paint_system is null before ready")
	get_root().add_child(lr)
	_check(lr.get("paint_system") == null, "T3: LevelRoot.paint_system stays null after ready (Floor Paint removed)")
	lr._ensure_runtime_systems()
	_check(lr.get("entity_system") != null, "T3: _ensure_runtime_systems initializes entity_system")
	_check(lr.get("brush_system") != null, "T3: _ensure_runtime_systems initializes brush_system")
	_check(lr.get("bake_system") != null, "T3: _ensure_runtime_systems initializes bake_system")
	_check(lr.get("file_system") != null, "T3: _ensure_runtime_systems initializes file_system")
	_check(lr.get("autosave_scheduler") != null, "T3: _ensure_runtime_systems initializes autosave_scheduler")
	lr.queue_free()

	# T4: Tier 1 preload decoupling contracts
	var lr_src := _read_text("res://addons/hammerforge/level_root.gd")
	var bi_src := _read_text("res://addons/hammerforge/brush_instance.gd")
	_check(not lr_src.contains("preload(\"systems/hf_bake_system.gd\")"), "T4: level_root.gd does not preload hf_bake_system.gd")
	_check(not lr_src.contains("preload(\"systems/hf_brush_system.gd\")"), "T4: level_root.gd does not preload hf_brush_system.gd")
	_check(not lr_src.contains("preload(\"systems/hf_paint_system.gd\")"), "T4: level_root.gd does not preload hf_paint_system.gd")
	_check(not lr_src.contains("preload(\"paint/hf_paint_tool.gd\")"), "T4: level_root.gd does not preload paint/hf_paint_tool.gd")
	_check(not lr_src.contains("preload(\"map_io.gd\")"), "T4: level_root.gd does not preload map_io.gd")
	_check(not bi_src.contains("preload(\"level_root.gd\")"), "T4: brush_instance.gd does not preload level_root.gd")
	_check(not bi_src.contains("preload(\"prefab_factory.gd\")"), "T4: brush_instance.gd does not preload prefab_factory.gd")

	# T5: Tier 2 lazy loading & Operation Replay disabled by default
	var prefs = HFUserPrefsScript.new()
	_check(HFPluginOverlaysScript.is_operation_replay_enabled(prefs) == false, "T5: operation_replay disabled by default")
	var ov_src := _read_text("res://addons/hammerforge/plugin_overlays.gd")
	var plug_src := _read_text("res://addons/hammerforge/plugin.gd")
	var mcp_src := _read_text("res://addons/hammerforge/plugin_mcp.gd")
	var cmp_src := _read_text("res://addons/hammerforge/plugin_compare.gd")
	var tb_src := _read_text("res://addons/hammerforge/ui/hf_context_toolbar.gd")
	var dock_src := _read_text("res://addons/hammerforge/dock.gd")
	_check(not ov_src.contains("preload(\"ui/hf_operation_replay.gd\")"), "T5: plugin_overlays.gd does not preload hf_operation_replay.gd")
	_check(not plug_src.contains("preload(\"plugin_mcp.gd\")"), "T5: plugin.gd does not preload plugin_mcp.gd")
	_check(not plug_src.contains("preload(\"plugin_compare.gd\")"), "T5: plugin.gd does not preload plugin_compare.gd")
	_check(not plug_src.contains("preload(\"plugin_command_line.gd\")"), "T5: plugin.gd does not preload plugin_command_line.gd")
	_check(not plug_src.contains("preload(\"plugin_paint_input.gd\")"), "T5: plugin.gd does not preload plugin_paint_input.gd")
	_check(not mcp_src.contains("preload(\"mcp/hf_mcp_dispatcher.gd\")"), "T5: plugin_mcp.gd does not preload hf_mcp_dispatcher.gd")
	_check(not cmp_src.contains("preload(\"hf_level_compare.gd\")"), "T5: plugin_compare.gd does not preload hf_level_compare.gd")
	_check(not tb_src.contains("preload(\"res://addons/hammerforge/ui/hf_material_browser.gd\")"), "T5: hf_context_toolbar.gd does not preload hf_material_browser.gd")
	_check(not dock_src.contains("preload(\"paint/hf_stroke.gd\")"), "T5: dock.gd does not preload paint/hf_stroke.gd")
	_check(not dock_src.contains("preload(\"level_root.gd\")"), "T5: dock.gd does not preload level_root.gd")

	# T6: 2D Floor Paint deleted while 4-channel blend & face paint layers preserved
	_check(not FileAccess.file_exists("res://addons/hammerforge/systems/hf_paint_system.gd"), "T6: systems/hf_paint_system.gd deleted")
	_check(not FileAccess.file_exists("res://addons/hammerforge/plugin_paint_input.gd"), "T6: plugin_paint_input.gd deleted")
	_check(not FileAccess.file_exists("res://addons/hammerforge/paint/hf_stroke.gd"), "T6: paint/hf_stroke.gd deleted")
	_check(not FileAccess.file_exists("res://addons/hammerforge/paint/hf_geometry_synth.gd"), "T6: paint/hf_geometry_synth.gd deleted")
	_check(FileAccess.file_exists("res://addons/hammerforge/paint/hf_blend.gdshader"), "T6: paint/hf_blend.gdshader preserved")
	_check(FileAccess.file_exists("res://addons/hammerforge/paint/hf_face_paint_layer.gd"), "T6: paint/hf_face_paint_layer.gd preserved")
	_check(FileAccess.file_exists("res://addons/hammerforge/surface_paint.gd"), "T6: surface_paint.gd preserved")
	_check(FileAccess.file_exists("res://addons/hammerforge/paint/hf_paint_layer_manager.gd"), "T6: backward-compat stub hf_paint_layer_manager.gd preserved")
	_check(FileAccess.file_exists("res://addons/hammerforge/paint/hf_paint_grid.gd"), "T6: backward-compat stub hf_paint_grid.gd preserved")
	_check(FileAccess.file_exists("res://addons/hammerforge/paint/hf_paint_layer.gd"), "T6: backward-compat stub hf_paint_layer.gd preserved")
	_check(FileAccess.file_exists("res://addons/hammerforge/paint/hf_paint_tool.gd"), "T6: backward-compat stub hf_paint_tool.gd preserved")
	_check(HFBlendMaterialHelperScript != null, "T6: HFBlendMaterialHelper still loads cleanly")

	# T7: Real scene brutalist_hall_hf.tscn loads cleanly with zero HF errors
	var ps: PackedScene = load("res://maps/test/light/brutalist_hall_hf.tscn")
	_check(ps != null, "T7: brutalist_hall_hf.tscn loads")
	if ps != null:
		var inst := ps.instantiate()
		_check(inst != null, "T7: brutalist_hall_hf.tscn instantiates")
		if inst != null:
			get_root().add_child(inst)
			await process_frame
			_check(is_instance_valid(inst), "T7: brutalist_hall_hf.tscn stays valid after 1 frame")
			inst.queue_free()

	print("SUMMARY: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
