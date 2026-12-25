@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFInputStateType = preload("res://addons/hammerforge/input_state.gd")
const HFPluginPointerToolsType = preload("res://addons/hammerforge/plugin_pointer_tools.gd")
const HFPluginCommandsType = preload("res://addons/hammerforge/plugin_commands.gd")
const HFDragSystemType = preload("res://addons/hammerforge/systems/hf_drag_system.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


class MockDock extends RefCounted:
	var toasts: Array = []
	func show_toast(msg: String, _kind: int = 0) -> void:
		toasts.append(msg)
	func is_face_select_mode_enabled() -> bool:
		return false
	func is_paint_mode_enabled() -> bool:
		return false
	func get_tool() -> int:
		return 0


class MockUndoRedo extends RefCounted:
	var actions: Array = []
	var _current := {}
	func create_action(
		name: String, _merge_mode: int = 0, _custom_context = null, _backward_undo_ops: bool = false
	) -> void:
		_current = {"name": name, "do": [], "undo": []}
	func add_do_method(target, method = null, a = null, b = null, c = null, d = null) -> void:
		_current.get("do", []).append({"target": target, "method": method, "a": a, "b": b, "c": c, "d": d})
	func add_undo_method(target, method = null, a = null, b = null, c = null, d = null) -> void:
		_current.get("undo", []).append({"target": target, "method": method, "a": a, "b": b, "c": c, "d": d})
	func add_do_property(_obj, _prop, _val) -> void:
		pass
	func add_undo_property(_obj, _prop, _val) -> void:
		pass
	func add_do_reference(_obj) -> void:
		pass
	func add_undo_reference(_obj) -> void:
		pass
	func commit_action(_execute: bool = true) -> void:
		actions.append(_current)
		_current = {}
	func has_undo() -> bool:
		return not actions.is_empty()


class MockPlugin extends RefCounted:
	var dock := MockDock.new()
	var selected_nodes: Array = []
	var undo_redo := MockUndoRedo.new()
	var _vertex_mode := false
	var _user_prefs = null
	var _tool_registry = null
	var hud_updates := 0
	func _hammerforge_selection_nodes(_root: Node, _brushes_only: bool = false) -> Array:
		return selected_nodes
	func _get_undo_redo() -> MockUndoRedo:
		return undo_redo
	func _record_history(_label: String = "", _extra = null) -> void:
		pass
	func _update_hud_context() -> void:
		hud_updates += 1


class MockDragRoot extends Node3D:
	var input_state: HFInputStateType = HFInputStateType.new()
	var grid_snap: float = 0.5
	var height_pixels_per_unit: float = 20.0
	var shift_calls := 0
	var alt_calls := 0
	var update_drag_calls := 0
	var last_update_mouse := Vector2.ZERO
	func set_shift_pressed(v: bool) -> void:
		shift_calls += 1
		input_state.shift_pressed = v
	func set_alt_pressed(v: bool) -> void:
		alt_calls += 1
		input_state.alt_pressed = v
	func drag_grid_step() -> float:
		return grid_snap
	func update_drag(_camera: Camera3D, mouse_pos: Vector2) -> void:
		update_drag_calls += 1
		last_update_mouse = mouse_pos
		if input_state.is_drag_height():
			var d := mouse_pos.y - input_state.height_stage_start_mouse.y
			var raw := input_state.height_stage_start_height + (-d / maxf(1.0, height_pixels_per_unit))
			input_state.drag_height = maxf(0.1, snappedf(raw, grid_snap))


func _run() -> void:
	# T1: Version helper stays consistent with plugin.cfg and DEV_BUILD
	var base_rel := HFVersionType.release()
	var expected_disp := base_rel + ("-" + HFVersionType.DEV_BUILD if HFVersionType.DEV_BUILD != "" else "")
	_check(
		HFVersionType.display() == expected_disp,
		"T1.1 HFVersion.display() == %s (got %s)" % [expected_disp, HFVersionType.display()]
	)
	_check(base_rel != "", "T1.2 HFVersion.release() non-empty")

	# T2: AME-180 MMB navigation in Draw Step 2 & two-click Step 1
	var mock_root := MockDragRoot.new()
	var mock_plugin := MockPlugin.new()
	var cam := Camera3D.new()
	mock_root.add_child(cam)
	get_root().add_child(mock_root)

	var st := mock_root.input_state
	st.begin_drag(Vector3.ZERO, CSGShape3D.OPERATION_UNION, 0, 4, 2.0, Vector3(2, 2, 2), Vector2(100, 300))
	st.advance_to_height(Vector2(100, 300), false)
	st.drag_height = 3.0
	st.height_stage_start_height = 3.0
	st.shift_pressed = false

	var mmb_motion := InputEventMouseMotion.new()
	mmb_motion.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	mmb_motion.shift_pressed = true
	mmb_motion.position = Vector2(260, 120)
	var ret_mmb := HFPluginPointerToolsType.handle_motion(
		mock_plugin, mmb_motion, mock_root, cam, Vector2(260, 120), 0
	)
	_check(
		ret_mmb == EditorPlugin.AFTER_GUI_INPUT_PASS,
		"T2.1 MMB motion during DRAG_HEIGHT returns AFTER_GUI_INPUT_PASS"
	)
	_check(
		st.drag_mmb_navigating and is_equal_approx(st.drag_height, 3.0) and mock_root.update_drag_calls == 0,
		"T2.2 MMB motion freezes drag_height and sets drag_mmb_navigating"
	)
	_check(
		not st.shift_pressed and mock_root.shift_calls == 0,
		"T2.3 Shift+MMB pan during DRAG_HEIGHT does not toggle drag shift_pressed"
	)

	# Simulate normal MMB release re-anchor
	st.reanchor_height_stage(Vector2(250, 120))
	_check(
		not st.drag_mmb_navigating
		and st.height_stage_start_mouse == Vector2(250, 120)
		and is_equal_approx(st.height_stage_start_height, 3.0),
		"T2.4 reanchor_height_stage keeps exact height and moves start mouse"
	)
	var after_motion := InputEventMouseMotion.new()
	after_motion.button_mask = 0
	after_motion.position = Vector2(250, 120)
	var ret_after := HFPluginPointerToolsType.handle_motion(
		mock_plugin, after_motion, mock_root, cam, Vector2(250, 120), 0
	)
	_check(
		ret_after == EditorPlugin.AFTER_GUI_INPUT_STOP and is_equal_approx(st.drag_height, 3.0),
		"T2.5 First motion after MMB release produces zero height jump"
	)

	# Fallback re-anchor when MMB was released outside viewport
	st.drag_mmb_navigating = true
	var fallback_motion := InputEventMouseMotion.new()
	fallback_motion.button_mask = 0
	fallback_motion.position = Vector2(400, 50)
	HFPluginPointerToolsType.handle_motion(
		mock_plugin, fallback_motion, mock_root, cam, Vector2(400, 50), 0
	)
	_check(
		not st.drag_mmb_navigating
		and st.height_stage_start_mouse == Vector2(400, 50)
		and is_equal_approx(st.drag_height, 3.0),
		"T2.6 Fallback re-anchor on first non-MMB motion preserves height"
	)

	# Two-click Step 1 (DRAG_BASE + drag_base_click_mode)
	st.end_drag()
	st.begin_drag(Vector3(1, 0, 1), CSGShape3D.OPERATION_UNION, 0, 4, 2.0, Vector3(2, 2, 2), Vector2(50, 50))
	st.drag_base_click_mode = true
	st.drag_end = Vector3(3, 0, 4)
	mock_root.update_drag_calls = 0
	var ret_base_mmb := HFPluginPointerToolsType.handle_motion(
		mock_plugin, mmb_motion, mock_root, cam, Vector2(300, 200), 0
	)
	_check(
		ret_base_mmb == EditorPlugin.AFTER_GUI_INPUT_PASS
		and mock_root.update_drag_calls == 0
		and st.drag_end == Vector3(3, 0, 4),
		"T2.7 MMB motion during two-click Step 1 passes through without altering drag_end"
	)
	mock_root.free()

	# Real LevelRoot for T3 (AME-178) and T4 (AME-179)
	var level := LevelRootType.new()
	get_root().add_child(level)
	if level.brush_system == null:
		level._ready()

	# T3: AME-178 whole-brush NoDraw without face selection
	var info1 := {
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(0, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	}
	var info2 := {
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(4, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	}
	var b1: DraftBrushType = level.brush_system.create_brush_from_info(info1)
	var b2: DraftBrushType = level.brush_system.create_brush_from_info(info2)
	b1.get_faces()
	b2.get_faces()
	level.face_selection = {}

	var hidden_count: int = level.set_brushes_hidden([b1.brush_id, b2.brush_id], true)
	var all_hidden := true
	for f in b1.faces:
		if f.face_type != FaceDataType.FaceType.HIDDEN:
			all_hidden = false
	for f in b2.faces:
		if f.face_type != FaceDataType.FaceType.HIDDEN:
			all_hidden = false
	_check(
		hidden_count == 12 and all_hidden,
		"T3.1 set_brushes_hidden([b1, b2], true) hides all 12 faces (got %d)" % hidden_count
	)

	var unhidden_count: int = level.set_brushes_hidden([b1.brush_id], false)
	var b1_normal := true
	var b2_still_hidden := true
	for f in b1.faces:
		if f.face_type != FaceDataType.FaceType.NORMAL:
			b1_normal = false
	for f in b2.faces:
		if f.face_type != FaceDataType.FaceType.HIDDEN:
			b2_still_hidden = false
	_check(
		unhidden_count == 6 and b1_normal and b2_still_hidden,
		"T3.2 set_brushes_hidden([b1], false) restores only b1 faces"
	)

	var cmd_plugin := MockPlugin.new()
	cmd_plugin.selected_nodes = [b1]
	level.face_selection = {}
	HFPluginCommandsType._run_mark_faces_nodraw(cmd_plugin, level)
	var b1_cmd_hidden := true
	for f in b1.faces:
		if f.face_type != FaceDataType.FaceType.HIDDEN:
			b1_cmd_hidden = false
	_check(
		b1_cmd_hidden and cmd_plugin.undo_redo.has_undo(),
		"T3.3 _run_mark_faces_nodraw marks selected brush faces Hidden with undo"
	)

	# T4: AME-179 new_brush_default_nodraw
	level.new_brush_default_nodraw = true
	var drag := HFDragSystemType.new(level)
	var solid_info := drag._build_brush_info(
		Vector3(0, 0, 0),
		Vector3(2, 0, 2),
		2.0,
		DraftBrushType.BrushShape.BOX,
		Vector3(2, 2, 2),
		CSGShape3D.OPERATION_UNION,
		false,
		false
	)
	_check(
		bool(solid_info.get("default_nodraw", false)) == true,
		"T4.1 _build_brush_info sets default_nodraw=true for new solid brush"
	)
	var solid_brush: DraftBrushType = level.brush_system.create_brush_from_info(solid_info)
	solid_brush.get_faces()
	var solid_all_hidden := true
	for f in solid_brush.faces:
		if f.face_type != FaceDataType.FaceType.HIDDEN:
			solid_all_hidden = false
	_check(
		solid_all_hidden and solid_brush.faces.size() == 6,
		"T4.2 create_brush_from_info applies HIDDEN to all 6 faces of new solid brush"
	)

	var cut_info := drag._build_brush_info(
		Vector3(0, 0, 0),
		Vector3(2, 0, 2),
		2.0,
		DraftBrushType.BrushShape.BOX,
		Vector3(2, 2, 2),
		CSGShape3D.OPERATION_SUBTRACTION,
		false,
		false
	)
	_check(
		bool(cut_info.get("default_nodraw", false)) == false,
		"T4.3 Subtractive brush never sets default_nodraw"
	)

	# Undo/load safety: serialized normal faces must never be wiped
	var serialized_faces: Array = []
	for i in b2.faces.size():
		var d: Dictionary = b2.faces[i].to_dict()
		d["face_type"] = FaceDataType.FaceType.NORMAL
		serialized_faces.append(d)
	var restored_info := {
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(8, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
		"faces": serialized_faces,
		"default_nodraw": true,
	}
	var restored_brush: DraftBrushType = level.brush_system.create_brush_from_info(restored_info)
	var restored_all_normal := true
	for f in restored_brush.faces:
		if f.face_type != FaceDataType.FaceType.NORMAL:
			restored_all_normal = false
	_check(
		restored_all_normal,
		"T4.4 Serialized faces (load/undo/duplicate) stay NORMAL even when default_nodraw=true"
	)

	level.new_brush_default_nodraw = false
	var normal_info := drag._build_brush_info(
		Vector3(10, 0, 0),
		Vector3(12, 0, 2),
		2.0,
		DraftBrushType.BrushShape.BOX,
		Vector3(2, 2, 2),
		CSGShape3D.OPERATION_UNION,
		false,
		false
	)
	var normal_brush: DraftBrushType = level.brush_system.create_brush_from_info(normal_info)
	normal_brush.get_faces()
	var new_all_normal := true
	for f in normal_brush.faces:
		if f.face_type != FaceDataType.FaceType.NORMAL:
			new_all_normal = false
	_check(
		not bool(normal_info.get("default_nodraw", false)) and new_all_normal,
		"T4.5 When new_brush_default_nodraw=false, new solid brush faces stay NORMAL"
	)

	# T5: zh_CN.po entries present
	var po_text := FileAccess.get_file_as_string("res://addons/hammerforge/translations/zh_CN.po")
	_check(
		po_text.contains('msgid "Select a face or brush first"')
		and po_text.contains('msgid "Select a brush or faces to make Hidden"')
		and po_text.contains('msgid "Select a brush or faces to make Normal"'),
		"T5.1 zh_CN.po contains all 3 new Patch 25 toast entries"
	)

	level.free()
	if _fails.is_empty():
		print("ALL PATCH 25 CHECKS PASSED")
		quit(0)
	else:
		print("FAILED: ", _fails)
		quit(1)
