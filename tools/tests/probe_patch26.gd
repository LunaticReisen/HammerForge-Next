@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFProblemReportType = preload("res://addons/hammerforge/hf_problem_report.gd")
const HFKeymapType = preload("res://addons/hammerforge/hf_keymap.gd")
const HFInputStateType = preload("res://addons/hammerforge/input_state.gd")
const HFPluginViewportInputType = preload("res://addons/hammerforge/plugin_viewport_input.gd")
const HFVertexSystemType = preload("res://addons/hammerforge/systems/hf_vertex_system.gd")
const HFDisplacementDataType = preload("res://addons/hammerforge/displacement_data.gd")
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
	func get_grid_snap() -> float:
		return 0.5
	func is_face_select_mode_enabled() -> bool:
		return false
	func is_paint_mode_enabled() -> bool:
		return false
	func get_tool() -> int:
		return 0


class MockRmbNav extends RefCounted:
	var active := false
	func handle_followup(_event: InputEvent) -> bool:
		return false


class MockRoot extends Node3D:
	var input_state: HFInputStateType = HFInputStateType.new()
	var grid_snap: float = 0.5
	var shift_calls := 0
	var alt_calls := 0
	var update_drag_calls := 0
	func set_shift_pressed(v: bool) -> void:
		shift_calls += 1
		input_state.shift_pressed = v
	func set_alt_pressed(v: bool) -> void:
		alt_calls += 1
		input_state.alt_pressed = v
	func update_drag(_cam: Camera3D, _pos: Vector2) -> void:
		update_drag_calls += 1


class MockPlugin extends RefCounted:
	var dock := MockDock.new()
	var active_root: Node = null
	var last_3d_camera: Camera3D = null
	var last_3d_mouse_pos := Vector2(100, 100)
	var _rmb_camera_navigation := MockRmbNav.new()
	var _keymap = null
	var _vertex_mode := false
	var hud_updates := 0
	func _ensure_selection_runtime_state() -> void:
		pass
	func _update_hud_context() -> void:
		hud_updates += 1


func _find_vert_idx(vs: HFVertexSystemType, brush: DraftBrushType, target: Vector3) -> int:
	var verts := vs.get_brush_vertices(brush)
	for i in range(verts.size()):
		if verts[i].distance_to(target) <= 0.005:
			return i
	return -1


func _run() -> void:
	# T1: Version helper stays consistent with plugin.cfg and DEV_BUILD
	var base_rel := HFVersionType.release()
	var expected_disp := base_rel + ("-" + HFVersionType.DEV_BUILD if HFVersionType.DEV_BUILD != "" else "")
	_check(
		HFVersionType.display() == expected_disp,
		"T1.1 HFVersion.display() == %s (got %s)" % [expected_disp, HFVersionType.display()]
	)
	_check(base_rel != "", "T1.2 HFVersion.release() non-empty")

	# T2: AME-18 Issue URL points to HammerForge-Next
	_check(
		HFProblemReportType.ISSUE_URL == "https://github.com/LunaticReisen/HammerForge-Next/issues/new",
		"T2.1 HFProblemReport.ISSUE_URL updated to HammerForge-Next"
	)

	# T3: AME-180 Shift/Ctrl modifier guard while MMB navigating
	var mock_root := MockRoot.new()
	var mock_cam := Camera3D.new()
	mock_root.add_child(mock_cam)
	get_root().add_child(mock_root)
	var mock_plugin := MockPlugin.new()
	mock_plugin.active_root = mock_root
	mock_plugin.last_3d_camera = mock_cam
	mock_plugin._keymap = HFKeymapType.load_or_default()

	var st := mock_root.input_state
	st.begin_drag(Vector3.ZERO, CSGShape3D.OPERATION_UNION, 0, 4, 2.0, Vector3(2, 2, 2), Vector2(100, 100))
	st.advance_to_height(Vector2(100, 100), false)
	st.drag_height = 4.0
	st.drag_mmb_navigating = true
	st.shift_pressed = false

	var shift_ev := InputEventKey.new()
	shift_ev.keycode = KEY_SHIFT
	shift_ev.pressed = true
	shift_ev.shift_pressed = true
	var mod_ret := HFPluginViewportInputType._route(mock_plugin, mock_cam, shift_ev)
	_check(
		mod_ret == EditorPlugin.AFTER_GUI_INPUT_PASS
		and mock_root.update_drag_calls == 0
		and mock_root.shift_calls == 0
		and is_equal_approx(st.drag_height, 4.0)
		and not st.shift_pressed,
		"T3.1 Shift press during MMB drag nav passes through with zero drag/height change"
	)
	mock_root.free()

	# T4: AME-131 Dissolve (edges & vertices)
	var level := LevelRootType.new()
	get_root().add_child(level)
	if level.brush_system == null:
		level._ready()
	var vs := HFVertexSystemType.new(level)
	level.vertex_system = vs

	# T4.1 Coplanar edge dissolve (top face split into 2 coplanar quads -> 7 faces -> 6 faces)
	var b_split: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(0, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_split.get_faces()
	var top_idx := -1
	for i in range(b_split.faces.size()):
		if b_split.faces[i].normal.dot(Vector3.UP) > 0.99:
			top_idx = i
			break
	var top_f: FaceDataType = b_split.faces[top_idx]
	top_f.ensure_geometry()
	var q0 := FaceDataType.new()
	q0.local_verts = PackedVector3Array([
		Vector3(-1, 1, -1), Vector3(0, 1, -1), Vector3(0, 1, 1), Vector3(-1, 1, 1)
	])
	q0.copy_appearance_from(top_f)
	q0.ensure_geometry()
	if q0.normal.dot(Vector3.UP) < 0.0:
		q0.local_verts.reverse()
		q0.ensure_geometry()
	var q1 := FaceDataType.new()
	q1.local_verts = PackedVector3Array([
		Vector3(0, 1, -1), Vector3(1, 1, -1), Vector3(1, 1, 1), Vector3(0, 1, 1)
	])
	q1.copy_appearance_from(top_f)
	q1.ensure_geometry()
	if q1.normal.dot(Vector3.UP) < 0.0:
		q1.local_verts.reverse()
		q1.ensure_geometry()
	b_split.faces.remove_at(top_idx)
	b_split.faces.append(q0)
	b_split.faces.append(q1)
	b_split.shape = DraftBrushType.BrushShape.CUSTOM
	b_split.rebuild_preview()

	vs.sub_mode = HFVertexSystemType.VertexSubMode.EDGE
	var e0 := _find_vert_idx(vs, b_split, Vector3(0, 1, -1))
	var e1 := _find_vert_idx(vs, b_split, Vector3(0, 1, 1))
	vs.selected_edges = {str(b_split.brush_id): [[e0, e1]]}
	var snap_edge := vs.dissolve_selected()
	_check(
		not snap_edge.is_empty() and b_split.faces.size() == 6,
		"T4.1 Coplanar edge dissolve merges split top face (7 -> %d faces)" % b_split.faces.size()
	)

	# T4.2 Non-coplanar structural edge rejected safely
	var b_box: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(6, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_box.get_faces()
	var c0 := _find_vert_idx(vs, b_box, Vector3(-1, 1, -1))
	var c1 := _find_vert_idx(vs, b_box, Vector3(1, 1, -1))
	vs.sub_mode = HFVertexSystemType.VertexSubMode.EDGE
	vs.selected_vertices.clear()
	vs.selected_edges = {str(b_box.brush_id): [[c0, c1]]}
	var snap_bad_edge := vs.dissolve_selected()
	_check(
		snap_bad_edge.is_empty() and b_box.faces.size() == 6,
		"T4.2 Non-coplanar structural edge dissolve is rejected safely"
	)

	# T4.3 Collinear redundant vertex dissolve removes vertex losslessly
	var b_col: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(12, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_col.get_faces()
	var extra_pt := Vector3(0, 1, -1)
	for f in b_col.faces:
		f.ensure_geometry()
		var cnt := f.local_verts.size()
		for i in range(cnt):
			var a: Vector3 = f.local_verts[i]
			var b: Vector3 = f.local_verts[(i + 1) % cnt]
			if (
				(a.distance_to(Vector3(-1, 1, -1)) < 0.01 and b.distance_to(Vector3(1, 1, -1)) < 0.01)
				or (a.distance_to(Vector3(1, 1, -1)) < 0.01 and b.distance_to(Vector3(-1, 1, -1)) < 0.01)
			):
				var nv := PackedVector3Array()
				for k in range(cnt):
					nv.append(f.local_verts[k])
					if k == i:
						nv.append(extra_pt)
				f.local_verts = nv
				f.ensure_geometry()
				break
	b_col.shape = DraftBrushType.BrushShape.CUSTOM
	vs.sub_mode = HFVertexSystemType.VertexSubMode.VERTEX
	vs.selected_edges.clear()
	var extra_idx := _find_vert_idx(vs, b_col, extra_pt)
	vs.selected_vertices = {str(b_col.brush_id): PackedInt32Array([extra_idx])}
	var snap_col := vs.dissolve_selected()
	var still_has_extra := _find_vert_idx(vs, b_col, extra_pt) >= 0
	_check(
		not snap_col.is_empty() and b_col.faces.size() == 6 and not still_has_extra,
		"T4.3 Collinear redundant vertex dissolve removes extra vertex losslessly"
	)

	# T4.4 Corner vertex dissolve rebuilds closed 7-vertex convex solid
	vs.selected_edges.clear()
	var corner_idx := _find_vert_idx(vs, b_box, Vector3(1, 1, 1))
	vs.selected_vertices = {str(b_box.brush_id): PackedInt32Array([corner_idx])}
	var snap_corner := vs.dissolve_selected()
	var new_vcount := vs.get_brush_vertices(b_box).size()
	_check(
		not snap_corner.is_empty() and b_box.faces.size() >= 4 and new_vcount == 7,
		"T4.4 Corner vertex dissolve keeps closed solid (%d verts, %d faces)" % [new_vcount, b_box.faces.size()]
	)

	# T4.5 Leaving < 4 non-coplanar vertices rejected safely
	var b_small: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(18, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_small.get_faces()
	var too_many := PackedInt32Array([0, 1, 2, 3, 4])
	vs.selected_edges.clear()
	vs.selected_vertices = {str(b_small.brush_id): too_many}
	var snap_flat := vs.dissolve_selected()
	_check(
		snap_flat.is_empty() and b_small.faces.size() == 6,
		"T4.5 Dissolve leaving flat/degenerate hull is rejected safely"
	)

	# T4.6 Blend-painted brush locked
	var disp := HFDisplacementDataType.new()
	disp.power = 2
	disp.blend_colors = PackedColorArray()
	for _i in range(25):
		disp.blend_colors.append(Color(1, 0, 0, 1))
	b_small.faces[0].displacement = disp
	vs.selected_vertices = {str(b_small.brush_id): PackedInt32Array([0])}
	var snap_blend := vs.dissolve_selected()
	_check(
		snap_blend.is_empty() and b_small.faces[0].displacement.has_blend_weights(),
		"T4.6 Dissolve refuses blend-painted brush and preserves weights"
	)

	# T4.7 Keymap binding for vertex_dissolve is Ctrl+X
	var km := HFKeymapType.load_or_default()
	var cx := InputEventKey.new()
	cx.keycode = KEY_X
	cx.ctrl_pressed = true
	cx.pressed = true
	_check(km.matches("vertex_dissolve", cx), "T4.7 HFKeymap binds vertex_dissolve to Ctrl+X")

	# T5: zh_CN.po entries present
	var po_text := FileAccess.get_file_as_string("res://addons/hammerforge/translations/zh_CN.po")
	_check(
		po_text.contains('msgid "Dissolve Vertices/Edges"')
		and po_text.contains('msgid "Dissolved selection"')
		and po_text.contains('msgid "Dissolve rejected: selected edges are not between coplanar faces"'),
		"T5.1 zh_CN.po contains new Patch 26 Dissolve entries"
	)

	level.free()
	if _fails.is_empty():
		print("ALL PATCH 26 CHECKS PASSED")
		quit(0)
	else:
		print("FAILED: ", _fails)
		quit(1)
