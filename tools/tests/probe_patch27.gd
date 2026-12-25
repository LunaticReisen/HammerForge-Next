@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFConsolePanelType = preload("res://addons/hammerforge/ui/hf_console_panel.gd")
const HFKeymapType = preload("res://addons/hammerforge/hf_keymap.gd")
const HFDragSystemType = preload("res://addons/hammerforge/systems/hf_drag_system.gd")
const HFVertexSystemType = preload("res://addons/hammerforge/systems/hf_vertex_system.gd")
const HFDisplacementDataType = preload("res://addons/hammerforge/displacement_data.gd")
const HFPluginLoopCutToolType = preload("res://addons/hammerforge/plugin_loop_cut_tool.gd")
const HFPluginBevelToolType = preload("res://addons/hammerforge/plugin_bevel_tool.gd")
const HFPluginKnifeToolType = preload("res://addons/hammerforge/plugin_knife_tool.gd")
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


class MockUndoRedo extends RefCounted:
	var actions: Array = []
	var _current := {}
	func create_action(
		name: String, _merge_mode: int = 0, _custom_context = null, _backward_undo_ops: bool = false
	) -> void:
		_current = {"name": name}
	func add_do_method(_t, _m = null, _a = null, _b = null, _c = null, _d = null) -> void:
		pass
	func add_undo_method(_t, _m = null, _a = null, _b = null, _c = null, _d = null) -> void:
		pass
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


class MockDock extends RefCounted:
	var toasts: Array = []
	var _bevel_radius_spin = null
	var _bevel_segments_spin = null
	func show_toast(msg: String, _kind: int = 0) -> void:
		toasts.append(msg)


class MockPlugin extends RefCounted:
	var dock := MockDock.new()
	var undo_redo := MockUndoRedo.new()
	var last_3d_camera: Camera3D = null
	var selection_nodes: Array = []
	func _hammerforge_selection_nodes(_root: Node, _brushes_only: bool = false) -> Array:
		return selection_nodes
	func _get_undo_redo() -> MockUndoRedo:
		return undo_redo
	func _record_history(_label: String = "", _extra = null) -> void:
		pass
	func _update_hud_context() -> void:
		pass
	func _update_vertex_overlay(_root: Node, _cam: Camera3D) -> void:
		pass


func _run() -> void:
	# T1: Version consistency with DEV_BUILD
	var expected_disp := HFVersionType.release() + ("-" + HFVersionType.DEV_BUILD if HFVersionType.DEV_BUILD != "" else "")
	_check(
		HFVersionType.DEV_BUILD != "" and HFVersionType.display() == expected_disp,
		"T1.1 HFVersion.display() == %s (got %s)" % [expected_disp, HFVersionType.display()]
	)

	# T2: AME-181 Option A native update button (no custom blue pill StyleBoxFlat / font color)
	var panel := HFConsolePanelType.new()
	get_root().add_child(panel)
	panel.record_update({"latest": "0.9.9", "url": "https://example.com"})
	var vb: MenuButton = panel._version_btn
	_check(
		vb != null
		and not vb.flat
		and vb.text == "v0.9.9"
		and not vb.has_theme_stylebox_override("normal")
		and not vb.has_theme_color_override("font_color")
		and vb.icon != null,
		"T2.1 Update button uses native stylebox + neutral text + arrow icon"
	)
	panel.record_update({})
	_check(
		vb.flat and vb.icon == null,
		"T2.2 Clearing update notice restores flat muted version button"
	)
	panel.free()

	# Setup real LevelRoot for T3..T6
	var level := LevelRootType.new()
	get_root().add_child(level)
	if level.brush_system == null:
		level._ready()
	var vs := HFVertexSystemType.new(level)
	level.vertex_system = vs

	# T3: AME-185 Active material auto-applies to newly drawn solid brushes (and skips cuts)
	var mat := StandardMaterial3D.new()
	mat.resource_name = "TestBrick"
	var slot: int = level.material_manager.add_material(mat)
	level.active_material = mat
	var drag := HFDragSystemType.new(level)
	var solid_info := drag._build_brush_info(
		Vector3.ZERO, Vector3(2, 0, 2), 2.0, DraftBrushType.BrushShape.BOX,
		Vector3(2, 2, 2), CSGShape3D.OPERATION_UNION, false, false
	)
	_check(
		solid_info.get("material") == mat and int(solid_info.get("material_idx", -1)) == slot,
		"T3.1 _build_brush_info carries active material & palette slot"
	)
	var solid_brush: DraftBrushType = level.brush_system.create_brush_from_info(solid_info)
	solid_brush.get_faces()
	var all_slot_ok := solid_brush.faces.size() == 6
	for f in solid_brush.faces:
		if f.material_idx != slot:
			all_slot_ok = false
	_check(
		solid_brush.material_override == mat and all_slot_ok,
		"T3.2 New solid brush has material_override and all 6 faces on slot %d" % slot
	)

	var cut_info := drag._build_brush_info(
		Vector3.ZERO, Vector3(2, 0, 2), 2.0, DraftBrushType.BrushShape.BOX,
		Vector3(2, 2, 2), CSGShape3D.OPERATION_SUBTRACTION, false, false
	)
	_check(not cut_info.has("material") and not cut_info.has("material_idx"), "T3.3 Subtractive brush skips active material")

	level.new_brush_default_nodraw = true
	var nd_info := drag._build_brush_info(
		Vector3(4, 0, 0), Vector3(6, 0, 2), 2.0, DraftBrushType.BrushShape.BOX,
		Vector3(2, 2, 2), CSGShape3D.OPERATION_UNION, false, false
	)
	var nd_brush: DraftBrushType = level.brush_system.create_brush_from_info(nd_info)
	nd_brush.get_faces()
	var all_hidden := true
	for f in nd_brush.faces:
		if f.face_type != FaceDataType.FaceType.HIDDEN:
			all_hidden = false
	_check(all_hidden, "T3.4 default_nodraw still takes precedence over active material")
	level.new_brush_default_nodraw = false
	level.active_material = null

	# T4: AME-116 Visual Loop Cut (2 equal cuts -> 3 brushes, MMB pass-through)
	var b_lc: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(6, 2, 2),
		"center": Vector3(20, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_lc.get_faces()
	var lc_plugin := MockPlugin.new()
	var lc := HFPluginLoopCutToolType.new()
	lc.start(lc_plugin, level, null, Vector2.ZERO)
	lc._target_brush = b_lc
	lc._target_brush_id = str(b_lc.brush_id)
	lc._cut_axis = Vector3.RIGHT
	lc._compute_axis_bounds(b_lc, b_lc.global_transform, Vector3.RIGHT)
	lc.cut_count = 2
	lc.slide_offset = 0.0
	var mmb_ev := InputEventMouseButton.new()
	mmb_ev.button_index = MOUSE_BUTTON_MIDDLE
	mmb_ev.pressed = true
	var mmb_ret := lc.handle_input(lc_plugin, mmb_ev, level, null, Vector2.ZERO)
	_check(mmb_ret == EditorPlugin.AFTER_GUI_INPUT_PASS, "T4.1 Loop Cut passes MMB through to Godot camera")
	var pre_count := level.get_all_draft_brushes().size()
	var lc_ok := lc.commit(lc_plugin, level)
	var post_count := level.get_all_draft_brushes().size()
	_check(
		lc_ok and post_count - pre_count == 2 and lc_plugin.undo_redo.actions.size() == 1,
		"T4.2 Loop Cut with cut_count=2 splits 1 brush into 3 with 1 undo step (delta=%d)" % (post_count - pre_count)
	)

	# T5: AME-128 Modal Bevel (radius=0.3, segments=3 + blend-lock + Ctrl+B keymap)
	var b_bv: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(30, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_bv.get_faces()
	var bv_verts := vs.get_brush_vertices(b_bv)
	var e0 := -1
	var e1 := -1
	for i in range(bv_verts.size()):
		if bv_verts[i].distance_to(Vector3(-1, 1, -1)) < 0.02:
			e0 = i
		elif bv_verts[i].distance_to(Vector3(1, 1, -1)) < 0.02:
			e1 = i
	vs.selected_edges = {str(b_bv.brush_id): [[e0, e1]]}
	var bv_plugin := MockPlugin.new()
	var bv := HFPluginBevelToolType.new()
	var started_bv := bv.start(bv_plugin, level, null, Vector2.ZERO)
	bv.radius = 0.3
	bv.segments = 3
	var bv_ok := started_bv and bv.commit(bv_plugin, level)
	_check(
		bv_ok and b_bv.faces.size() > 6 and bv_plugin.undo_redo.actions.size() == 1,
		"T5.1 Modal Bevel bevels box edge with 1 undo step (faces=%d)" % b_bv.faces.size()
	)
	var b_bv_blend: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(34, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_bv_blend.get_faces()
	var disp := HFDisplacementDataType.new()
	disp.power = 2
	for _i in range(25):
		disp.blend_colors.append(Color(1, 0, 0, 1))
	b_bv_blend.faces[0].displacement = disp
	vs.selected_edges = {str(b_bv_blend.brush_id): [[0, 1]]}
	_check(not bv.start(bv_plugin, level, null, Vector2.ZERO), "T5.2 Modal Bevel refuses blend-painted brush")

	# T6: AME-132 Free Knife Tool (surface split watertight + through cut + K keymap)
	var b_kn: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(40, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_kn.get_faces()
	var top_fi := -1
	for i in range(b_kn.faces.size()):
		if b_kn.faces[i].normal.dot(Vector3.UP) > 0.99:
			top_fi = i
			break
	var split_ok := HFPluginKnifeToolType.split_face_along_polyline(
		b_kn, top_fi, PackedVector3Array([Vector3(-1, 1, 0), Vector3(1, 1, 0)])
	)
	var side_has_mid := false
	for f in b_kn.faces:
		if absf(f.normal.dot(Vector3.LEFT)) > 0.99:
			for v in f.local_verts:
				if v.distance_to(Vector3(-1, 1, 0)) < 0.02:
					side_has_mid = true
	_check(
		split_ok and b_kn.faces.size() == 7 and side_has_mid,
		"T6.1 Knife surface split divides top face (6 -> %d) and inserts watertight side vert" % b_kn.faces.size()
	)

	var b_kn_t: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(46, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_kn_t.get_faces()
	var kn_plugin := MockPlugin.new()
	var kn := HFPluginKnifeToolType.new()
	var kn_cam := Camera3D.new()
	level.add_child(kn_cam)
	kn_cam.global_transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(46, 8, 0))
	kn.start(kn_plugin, level, kn_cam, Vector2.ZERO)
	kn.cut_through = true
	kn.points = [
		{"world": Vector3(46, 2, -1), "local": Vector3(0, 1, -1), "brush_id": str(b_kn_t.brush_id), "face_idx": 0, "snap_kind": "edge"},
		{"world": Vector3(46, 2, 1), "local": Vector3(0, 1, 1), "brush_id": str(b_kn_t.brush_id), "face_idx": 0, "snap_kind": "edge"},
	]
	var kn_pre := level.get_all_draft_brushes().size()
	var kn_ok := kn.commit(kn_plugin, level, kn_cam)
	var kn_post := level.get_all_draft_brushes().size()
	kn_cam.free()
	_check(
		kn_ok and kn_post - kn_pre == 1 and kn_plugin.undo_redo.actions.size() == 1,
		"T6.2 Knife Through mode slices brush into 2 with 1 undo step"
	)

	var km := HFKeymapType.load_or_default()
	var ev_k := InputEventKey.new()
	ev_k.keycode = KEY_K
	ev_k.pressed = true
	var ev_ctrl_k := InputEventKey.new()
	ev_ctrl_k.keycode = KEY_K
	ev_ctrl_k.ctrl_pressed = true
	ev_ctrl_k.pressed = true
	var ev_ctrl_b := InputEventKey.new()
	ev_ctrl_b.keycode = KEY_B
	ev_ctrl_b.ctrl_pressed = true
	ev_ctrl_b.pressed = true
	_check(
		km.matches("knife_tool", ev_k)
		and not km.matches("knife_tool", ev_ctrl_k)
		and km.matches("bevel_edge", ev_ctrl_b),
		"T6.3 Keymap binds K->knife_tool (keeps Ctrl+K free) and Ctrl+B->bevel_edge"
	)

	level.free()
	if _fails.is_empty():
		print("ALL PATCH 27 CHECKS PASSED")
		quit(0)
	else:
		print("FAILED: ", _fails)
		quit(1)
