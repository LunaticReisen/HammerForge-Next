@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFBuildLeftRailType = preload("res://addons/hammerforge/ui/hf_build_left_rail.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFBevelSystemType = preload("res://addons/hammerforge/systems/hf_bevel_system.gd")
const HFPluginBevelToolType = preload("res://addons/hammerforge/plugin_bevel_tool.gd")
const HFPluginLoopCutToolType = preload("res://addons/hammerforge/plugin_loop_cut_tool.gd")
const HFPluginKnifeToolType = preload("res://addons/hammerforge/plugin_knife_tool.gd")
const HFVertexSystemType = preload("res://addons/hammerforge/systems/hf_vertex_system.gd")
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
	var history: Array = []
	var _cur := {}
	func create_action(name: String, _merge_mode: int = 0, _ctx = null, _bwd: bool = false) -> void:
		_cur = {"name": name, "dos": [], "undos": []}
	func add_do_method(t, m: String, a = null, b = null, c = null, d = null, e = null) -> void:
		var args := []
		for v in [a, b, c, d, e]:
			if v != null:
				args.append(v)
		_cur["dos"].append([t, m, args])
	func add_undo_method(t, m: String, a = null, b = null, c = null, d = null, e = null) -> void:
		var args := []
		for v in [a, b, c, d, e]:
			if v != null:
				args.append(v)
		_cur["undos"].append([t, m, args])
	func add_do_property(_o, _p, _v) -> void: pass
	func add_undo_property(_o, _p, _v) -> void: pass
	func add_do_reference(_o) -> void: pass
	func add_undo_reference(_o) -> void: pass
	func commit_action(_exec: bool = true) -> void:
		history.append(_cur)
		_cur = {}
	func undo_last() -> void:
		if history.is_empty():
			return
		var act: Dictionary = history.pop_back()
		for u in act["undos"]:
			u[0].callv(u[1], u[2])


class MockDock extends RefCounted:
	var toasts: Array[String] = []
	var _bevel_radius_spin = null
	var _bevel_segments_spin = null
	func show_toast(msg: String, _kind: int = 0) -> void:
		toasts.append(msg)


class MockPlugin extends RefCounted:
	var dock := MockDock.new()
	var undo_redo := MockUndoRedo.new()
	var last_3d_camera: Camera3D = null
	var selection_nodes: Array = []
	var hf_selection: Array = []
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
	# T1: Version, Left Rail Cut button, Context Toolbar Cut section
	var rel := HFVersionType.release(true)
	_check(HFVersionType.display(true) == "%s-%s" % [rel, HFVersionType.DEV_BUILD], "T1.1 HFVersion.display() matches release-DEV_BUILD")

	var rail := HFBuildLeftRailType.new()
	get_root().add_child(rail)
	_check(rail._mode_buttons.has("cut"), "T1.2 Left rail has top-level Cut button")
	rail.queue_free()

	var tb := HFContextToolbarType.new()
	get_root().add_child(tb)
	var csec: Control = tb._sections.get(HFContextToolbarType.Context.CUT, null)
	_check(csec != null, "T1.3 Context toolbar builds Cut section")
	_check(
		csec != null
		and csec.get_node_or_null("CutModeThroughBtn") != null
		and csec.get_node_or_null("CutModeSurfaceBtn") != null
		and csec.find_child("KnifeCrossBrushBtn", true, false) != null,
		"T1.4 Cut section has unified Through, Surface, and Cross-Brush buttons"
	)
	tb.queue_free()

	# Setup LevelRoot + mock plugin
	var level := LevelRootType.new()
	get_root().add_child(level)
	if level.brush_system == null:
		level._ready()
	var vs := HFVertexSystemType.new(level)
	level.vertex_system = vs
	var plugin := MockPlugin.new()
	await process_frame

	# T2: Material Browser SelectionBorder highlight
	var mat := StandardMaterial3D.new()
	mat.resource_name = "TestTile"
	var slot: int = level.material_manager.add_material(mat)
	var mb := HFMaterialBrowserType.new()
	get_root().add_child(mb)
	mb.set_material_manager(level.material_manager)
	await process_frame
	mb.set_selected_index(slot)
	var sel_btn: Button = null
	for i in range(mb._grid.get_child_count()):
		if i < mb._cell_to_palette_index.size() and mb._cell_to_palette_index[i] == slot:
			sel_btn = mb._grid.get_child(i) as Button
			break
	var border_ctrl: Control = sel_btn.get_node_or_null("SelectionBorder") as Control if sel_btn else null
	var sel_sb := sel_btn.get_theme_stylebox("normal") as StyleBoxFlat if sel_btn else null
	_check(
		sel_btn != null
		and border_ctrl == null
		and sel_btn.clip_children == CanvasItem.CLIP_CHILDREN_DISABLED
		and sel_btn.clip_contents
		and sel_sb != null
		and sel_sb.border_width_left == 0
		and is_equal_approx(sel_sb.bg_color.a, 1.0),
		"T2.1 MaterialBrowser uses borderless opaque theme fill without SelectionBorder or CLIP_CHILDREN_AND_DRAW"
	)
	mb.set_selected_index(-1)
	var unsel_sb := sel_btn.get_theme_stylebox("normal") if sel_btn else null
	_check(
		unsel_sb is StyleBoxEmpty,
		"T2.2 Clearing MaterialBrowser selection restores empty normal stylebox"
	)
	mb.queue_free()

	# T3: Bevel fixes (-0.0 dedup + Edge/Face/Object mode support)
	var bs_helper := HFBevelSystemType.new(null)
	var f_neg := FaceDataType.new()
	f_neg.local_verts = PackedVector3Array([Vector3(-0.0, 0.0, 0.0), Vector3(0.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0)])
	var uverts := bs_helper._get_unique_verts([f_neg])
	_check(uverts.size() == 2, "T3.1 HFBevelSystem._get_unique_verts deduplicates -0.0 and 0.0")

	var b_obj: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4, 4, 4),
		"center": Vector3(0, 2, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_obj.get_faces()
	var bevel_tool := HFPluginBevelToolType.new()
	plugin.selection_nodes = [b_obj]
	var started_obj := bevel_tool.start(plugin, level, null, Vector2.ZERO)
	_check(started_obj and bevel_tool._targets.size() == 12, "T3.2 Bevel starts from selected brush in Object mode (12 edges)")
	bevel_tool.cancel(plugin)

	# Face mode bevel
	level.face_selection = {str(b_obj.get_instance_id()): [0]}
	var started_face := bevel_tool.start(plugin, level, null, Vector2.ZERO)
	_check(started_face and bevel_tool._targets.size() == 4, "T3.3 Bevel starts from picked face in Face mode (4 edges)")
	bevel_tool.cancel(plugin)
	level.face_selection = {}

	# Edge mode bevel + commit
	vs.selected_edges = {b_obj.brush_id: [[0, 1]]}
	var started_edge := bevel_tool.start(plugin, level, null, Vector2.ZERO)
	_check(started_edge and bevel_tool._targets.size() == 1, "T3.4 Bevel starts in Edge mode using vs.get_brush_vertices()")
	var ok_bev := bevel_tool.commit(plugin, level)
	_check(ok_bev and b_obj.faces.size() > 6, "T3.5 Bevel commit reshapes brush faces cleanly (faces=%d)" % b_obj.faces.size())

	# T4: Loop Cut Ctrl+Z intercept + undo preserves brush
	var b_lc: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(6, 2, 2),
		"center": Vector3(20, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_lc.get_faces()
	var count_before_lc := level.get_all_draft_brushes().size()
	var lc := HFPluginLoopCutToolType.new()
	lc.active = true
	lc.stage = 2
	lc._target_brush = b_lc
	lc._target_brush_id = b_lc.brush_id
	lc._cut_axis = Vector3.RIGHT
	lc._min_proj = 17.0
	lc._max_proj = 23.0
	lc.cut_count = 1
	var ev_cz := InputEventKey.new()
	ev_cz.keycode = KEY_Z
	ev_cz.ctrl_pressed = true
	ev_cz.pressed = true
	var cz_res := lc.handle_input(plugin, ev_cz, level, null, Vector2.ZERO)
	_check(cz_res == EditorPlugin.AFTER_GUI_INPUT_STOP and not lc.active, "T4.1 Loop Cut intercepts Ctrl+Z and cancels preview")

	lc.active = true
	lc.stage = 2
	lc._target_brush = b_lc
	lc._target_brush_id = b_lc.brush_id
	lc._cut_axis = Vector3.RIGHT
	lc._min_proj = 17.0
	lc._max_proj = 23.0
	lc.cut_count = 1
	var ok_lc := lc.commit(plugin, level)
	var count_after_lc := level.get_all_draft_brushes().size()
	_check(ok_lc and count_after_lc == count_before_lc + 1, "T4.2 Loop Cut splits 1 brush into 2 (%d -> %d)" % [count_before_lc, count_after_lc])
	plugin.undo_redo.undo_last()
	var count_after_undo := level.get_all_draft_brushes().size()
	_check(count_after_undo == count_before_lc, "T4.3 Undoing Loop Cut restores original brush count (%d, never 0)" % count_after_undo)

	# T5: Knife tool overhaul (cross-brush default off, close-loop snap, closed shape cut, extended line cut)
	var kn := HFPluginKnifeToolType.new()
	_check(kn.allow_cross_brush == false, "T5.1 Knife allow_cross_brush defaults to false")

	var b_k1: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4, 2, 4),
		"center": Vector3(40, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	var b_k2: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4, 2, 4),
		"center": Vector3(44, 1, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_k1.get_faces()
	b_k2.get_faces()

	# Find top face (+Y) on b_k1
	var top_idx := -1
	for fi in range(b_k1.faces.size()):
		b_k1.faces[fi].ensure_geometry()
		if b_k1.faces[fi].normal.y > 0.9:
			top_idx = fi
			break
	var top_y := b_k1.faces[top_idx].local_verts[0].y

	# T5.2 Start-point close snap
	var cam := Camera3D.new()
	get_root().add_child(cam)
	cam.global_position = Vector3(40, 8, 0)
	cam.look_at(Vector3(40, 2, 0), Vector3.FORWARD)
	await process_frame
	kn.active = true
	kn.cut_through = false
	kn.points = [
		{"world": Vector3(39.2, 2.0, -0.5), "local": Vector3(-0.8, top_y, -0.5), "brush_id": b_k1.brush_id, "face_idx": top_idx, "snap_kind": "face"},
		{"world": Vector3(40.8, 2.0, -0.5), "local": Vector3(0.8, top_y, -0.5), "brush_id": b_k1.brush_id, "face_idx": top_idx, "snap_kind": "face"},
		{"world": Vector3(40.0, 2.0, 0.8), "local": Vector3(0.0, top_y, 0.8), "brush_id": b_k1.brush_id, "face_idx": top_idx, "snap_kind": "face"},
	]
	var sp_start := cam.unproject_position(Vector3(39.2, 2.0, -0.5))
	var close_snap := kn._compute_snap(level, cam, sp_start + Vector2(3, 2), false)
	_check(str(close_snap.get("snap_kind", "")) == "close", "T5.2 Knife snaps back to start point as 'close'")

	# T5.3 Closed polygon cutout inside top face
	var loop_pts := PackedVector3Array([
		Vector3(-0.8, top_y, -0.5),
		Vector3(0.8, top_y, -0.5),
		Vector3(0.0, top_y, 0.8),
		Vector3(-0.8, top_y, -0.5),
	])
	var ok_loop := HFPluginKnifeToolType.split_face_with_closed_loop(b_k1, top_idx, loop_pts)
	_check(ok_loop and b_k1.faces.size() >= 8, "T5.3 Closed polygon cutout produces inner face + convex outer tris (faces=%d)" % b_k1.faces.size())

	# T5.4 Open interior polyline auto-extended to boundary on b_k2
	var top_idx2 := -1
	for fi in range(b_k2.faces.size()):
		b_k2.faces[fi].ensure_geometry()
		if b_k2.faces[fi].normal.y > 0.9:
			top_idx2 = fi
			break
	var top_y2 := b_k2.faces[top_idx2].local_verts[0].y
	var ext_pts := PackedVector3Array([
		Vector3(-0.5, top_y2, 0.0),
		Vector3(0.5, top_y2, 0.0),
	])
	var ok_ext := HFPluginKnifeToolType.split_face_extending_polyline(b_k2, top_idx2, ext_pts)
	_check(ok_ext and b_k2.faces.size() == 7, "T5.4 Open interior line auto-extends to boundary and splits face (6 -> %d)" % b_k2.faces.size())

	# T5.5 Cross-brush Through cut slices both b_k1 and b_k2 in 1 Undo step
	var count_before_cb := level.get_all_draft_brushes().size()
	kn.active = true
	kn.allow_cross_brush = true
	kn.cut_through = true
	kn.points = [
		{"world": Vector3(38.0, 2.0, 0.0), "local": Vector3(-2.0, 1.0, 0.0), "brush_id": b_k1.brush_id, "face_idx": 0, "snap_kind": "face"},
		{"world": Vector3(46.0, 2.0, 0.0), "local": Vector3(2.0, 1.0, 0.0), "brush_id": b_k2.brush_id, "face_idx": 0, "snap_kind": "face"},
	]
	var ok_cb := kn.commit(plugin, level, cam)
	var count_after_cb := level.get_all_draft_brushes().size()
	_check(ok_cb and count_after_cb >= count_before_cb + 2, "T5.5 Cross-brush Through cut splits both brushes (%d -> %d)" % [count_before_cb, count_after_cb])

	cam.queue_free()
	level.queue_free()
	await process_frame
	if _fails.is_empty():
		print("ALL PATCH 29 PROBES PASSED")
		quit(0)
	else:
		print("PATCH 29 PROBE FAILURES: ", _fails)
		quit(1)
