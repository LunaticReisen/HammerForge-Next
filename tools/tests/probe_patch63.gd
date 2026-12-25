@tool
extends SceneTree
## Patch 63 regression probe (v0.3.2-p63):
## - Material browser _resolve_cell_palette_index & _get_drag_data_for_index do not lose buttons
## - Blend paint ignores Cut (OPERATION_SUBTRACTION) brushes + lock_single_brush + HUD swatch frame
## - HFVertexSystem pick_vertex / pick_edge occlusion culling in solid vs X-ray/Wireframe modes
## - Smart Guides threshold & jump clamp + pre-drag extension suppression
## - Array slider min/max bounds + HFArrayModalTool lifecycle

const LevelRootScript = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushScript = preload("res://addons/hammerforge/brush_instance.gd")
const HFBlendPaintToolScript = preload("res://addons/hammerforge/systems/hf_blend_paint_tool.gd")
const HFArrayModalToolScript = preload("res://addons/hammerforge/systems/hf_array_modal_tool.gd")
const HFContextToolbarScript = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFCommandRegistryScript = preload("res://addons/hammerforge/hf_command_registry.gd")
const HFAdjustLastPanelScript = preload("res://addons/hammerforge/ui/hf_adjust_last_panel.gd")
const HFMaterialBrowserScript = preload("res://addons/hammerforge/ui/hf_material_browser.gd")

var _pass := 0
var _fail := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("[PASS] ", msg)
	else:
		_fail += 1
		print("[FAIL] ", msg)


func _make_box(root: Node3D, pos: Vector3, size: Vector3, op: int = CSGShape3D.OPERATION_UNION) -> Node3D:
	var b: Node3D = DraftBrushScript.new()
	b.shape = DraftBrushScript.BrushShape.BOX
	b.size = size
	b.operation = op
	b.position = pos
	b.brush_id = root._next_brush_id()
	root.draft_brushes_node.add_child(b)
	b.rebuild_preview()
	return b


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var host := Node3D.new()
	get_root().add_child(host)

	var vp := SubViewport.new()
	vp.size = Vector2i(800, 600)
	host.add_child(vp)

	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 2.0, 8.0)
	vp.add_child(cam)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.current = true

	var level_root: Node3D = LevelRootScript.new()
	vp.add_child(level_root)
	await process_frame
	await process_frame

	# 1. Material browser: _get_drag_data_for_index works without gui_is_dragging()
	var mb: Control = HFMaterialBrowserScript.new()
	var mb_src := (mb.get_script() as GDScript).source_code
	_check(
		not mb_src.contains("get_viewport().gui_is_dragging()"),
		"MaterialBrowser _get_drag_data_for_index no longer gates preview on gui_is_dragging()"
	)
	_check(
		mb_src.contains("var r_palette_idx := _resolve_cell_palette_index(cell_index)"),
		"MaterialBrowser _on_cell_gui_input defers slot resolve past plain left-click press"
	)
	mb.free()

	# 2. Blend paint: Cut box ignored + lock_single_brush + HUD swatch frame
	var solid_a := _make_box(level_root, Vector3(0.0, 0.0, 0.0), Vector3(2.0, 2.0, 2.0))
	var cut_b := _make_box(level_root, Vector3(0.0, 0.0, 1.5), Vector3(2.0, 2.0, 2.0), CSGShape3D.OPERATION_SUBTRACTION)
	await process_frame

	var screen_center := Vector2(400.0, 300.0)
	var hit_all: Dictionary = level_root.pick_face(cam, screen_center, false)
	var hit_nocut: Dictionary = level_root.pick_face(cam, screen_center, true)
	_check(hit_all.get("brush") == cut_b, "pick_face(..., false) can hit front Cut brush")
	_check(hit_nocut.get("brush") == solid_a, "pick_face(..., true) ignores Cut brush and hits solid behind it")

	var btool = HFBlendPaintToolScript.new()
	btool.set_lock_single_brush(true, solid_a)
	_check(bool(btool.lock_single_brush) and btool._locked_brush == solid_a, "BlendPaintTool locks onto target brush")
	_check(
		not btool.paint_at_world(cut_b, 0, cut_b.global_position, false, level_root),
		"BlendPaintTool.paint_at_world refuses Cut brush"
	)
	btool.cleanup(level_root)

	var toolbar: Control = HFContextToolbarScript.new()
	host.add_child(toolbar)
	await process_frame
	var ch_btn := toolbar.find_child("BlendChBtn0", true, false) as Button
	var sw_frame := toolbar.find_child("BlendSwatchFrame0", true, false) as PanelContainer
	var lock_btn := toolbar.find_child("BlendLockBtn", true, false) as Button
	_check(ch_btn != null and ch_btn.custom_minimum_size.x >= 42.0 and ch_btn.clip_contents, "BlendChBtn0 widened (>=42px) and clips contents")
	_check(sw_frame != null and sw_frame.clip_children == CanvasItem.CLIP_CHILDREN_AND_DRAW, "BlendSwatchFrame0 clips swatch inside rounded frame")
	_check(lock_btn != null and lock_btn.toggle_mode, "BlendLockBtn toggle exists in Blend Paint HUD")

	# 3. Vertex / Edge occlusion culling (solid vs X-Ray / Wireframe)
	var vs = level_root.vertex_system
	vs.set_selection([solid_a])
	var back_corner := Vector3(-1.0, -1.0, -1.0)
	var back_screen := cam.unproject_position(back_corner)
	var front_corner := Vector3(1.0, 1.0, 1.0)
	var front_screen := cam.unproject_position(front_corner)
	level_root.set_meta(&"_hf_viewport_xray", false)
	level_root.set_meta(&"_hf_viewport_wireframe", false)
	level_root.set_meta(&"_hf_face_xray", false)
	var back_v_solid: Dictionary = vs.pick_vertex(cam, back_screen, 20.0)
	var front_v_solid: Dictionary = vs.pick_vertex(cam, front_screen, 20.0)
	var back_edge_mid := cam.unproject_position(Vector3(0.0, -1.0, -1.0))
	var back_e_solid: Dictionary = vs.pick_edge(cam, back_edge_mid, 20.0)
	_check(
		back_v_solid.is_empty() or (back_v_solid.get("world_pos") as Vector3).distance_to(back_corner) > 0.2,
		"pick_vertex rejects occluded back corner in solid mode"
	)
	_check(not front_v_solid.is_empty(), "pick_vertex accepts visible front corner in solid mode")
	_check(
		back_e_solid.is_empty() or (back_e_solid.get("world_midpoint") as Vector3).distance_to(Vector3(0.0, -1.0, -1.0)) > 0.2,
		"pick_edge rejects occluded back edge in solid mode"
	)

	level_root.set_meta(&"_hf_viewport_xray", true)
	var back_v_xray: Dictionary = vs.pick_vertex(cam, back_screen, 20.0)
	_check(
		not back_v_xray.is_empty() and (back_v_xray.get("world_pos") as Vector3).distance_to(back_corner) < 0.2,
		"pick_vertex allows occluded back corner in X-ray mode"
	)
	level_root.set_meta(&"_hf_viewport_xray", false)

	# 4. Smart Guides tightened threshold
	var snap_sys = level_root.snap_system
	var sg_t: float = snap_sys._smart_guide_threshold(Vector3.ZERO)
	_check(sg_t <= 0.161, "Smart Guides threshold clamped <= 0.16 (got %.3f)" % sg_t)

	# 5. Array registry ranges + AdjustLast vec3 fallback + HFArrayModalTool
	var dup_cmd: Dictionary = HFCommandRegistryScript.find("duplicate_array")
	var rad_cmd: Dictionary = HFCommandRegistryScript.find("radial_array")
	var dup_cnt_p: Dictionary = dup_cmd["params"][0]
	var dup_off_p: Dictionary = dup_cmd["params"][1]
	var rad_cnt_p: Dictionary = rad_cmd["params"][0]
	_check(int(dup_cnt_p.get("max", 999)) <= 64 and bool(dup_cnt_p.get("strict_max", false)), "duplicate_array count clamped <= 64 strict_max")
	_check(float(dup_off_p.get("max", 999.0)) <= 64.0 and float(dup_off_p.get("min", -999.0)) >= -64.0, "duplicate_array offset clamped [-64, 64]")
	_check(int(rad_cnt_p.get("max", 999)) <= 64, "radial_array count clamped <= 64")

	var alp: Control = HFAdjustLastPanelScript.new()
	var vec_spin: Range = alp._spin({"type": "vec3"})
	_check(vec_spin.min_value >= -64.0 and vec_spin.max_value <= 64.0, "AdjustLast vec3 fallback clamped [-64, 64]")
	alp.free()

	var atool = HFArrayModalToolScript.new()
	var ids := PackedStringArray([solid_a.brush_id])
	_check(atool.start(null, level_root, ids), "HFArrayModalTool starts cleanly")
	_check(level_root.array_preview_copies() == 3, "HFArrayModalTool shows 3 ghost copies")
	atool.set_axis(2)
	atool.set_count(5)
	_check(level_root.array_preview_copies() == 5 and atool.axis == 2, "HFArrayModalTool updates axis & ghost count live")
	atool.set_relative(false)
	_check(not atool.relative_offset, "HFArrayModalTool toggles relative -> constant")
	atool.cancel()
	_check(not atool.active and level_root.array_preview_copies() == 0, "HFArrayModalTool cancel clears ghosts")
	_check(atool.start(null, level_root, ids), "HFArrayModalTool restarts for confirm test")
	atool.set_count(2)
	var before_cnt: int = level_root.draft_brushes_node.get_child_count()
	_check(atool.confirm(), "HFArrayModalTool confirm succeeds")
	var after_cnt: int = level_root.draft_brushes_node.get_child_count()
	_check(after_cnt == before_cnt + 2, "HFArrayModalTool confirm created 2 copies (before=%d after=%d)" % [before_cnt, after_cnt])
	atool.cleanup(level_root)

	var arr_mode_btn := toolbar.find_child("ArrayModeBtn0", true, false) as Button
	var arr_axis_btn := toolbar.find_child("ArrayAxisBtn0", true, false) as Button
	_check(arr_mode_btn != null and arr_axis_btn != null, "HFContextToolbar built ARRAY_MODAL HUD section")

	host.queue_free()
	await process_frame
	print("=== probe_patch63: %d/%d PASS ===" % [_pass, _pass + _fail])
	quit(0 if _fail == 0 else 1)
