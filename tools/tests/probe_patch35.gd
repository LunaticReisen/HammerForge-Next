@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const HFPluginKnifeToolType = preload("res://addons/hammerforge/plugin_knife_tool.gd")
const HFBuildLeftRailType = preload("res://addons/hammerforge/ui/hf_build_left_rail.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


func _make_box_brush(lr: LevelRootType, pos: Vector3, sz: Vector3) -> DraftBrushType:
	var b := DraftBrushType.new()
	b.size = sz
	b.shape = DraftBrushType.BrushShape.BOX
	b.operation = CSGShape3D.OPERATION_UNION
	lr.draft_brushes_node.add_child(b)
	b.global_position = pos
	b.rebuild_preview()
	if b.brush_id == "":
		lr.brush_system.ensure_brush_id(b)
	return b


class MockUnifiedCutPlugin extends RefCounted:
	var dock = null
	var last_3d_camera: Camera3D = null
	var cut_target_ids: Array[String] = []
	var did_split: bool = false
	var exited_count: int = 0
	var exited_restore: bool = true
	var last_edit_mode: String = ""

	func get_cut_target_brush_ids() -> Array[String]:
		return cut_target_ids.duplicate()

	func set_cut_target_brush_ids(ids: Array) -> void:
		cut_target_ids.clear()
		for raw in ids:
			cut_target_ids.append(str(raw))

	func mark_cut_split_performed() -> void:
		did_split = true
		cut_target_ids.clear()

	func exit_cut_mode(_root: Node3D = null, restore_sel: bool = true) -> void:
		exited_count += 1
		exited_restore = restore_sel

	func set_edit_submode(mode_name: String, _root: Node = null) -> void:
		last_edit_mode = mode_name

	func _update_hud_context() -> void:
		pass


func _run() -> void:
	# T1: Version, translations, and knife SVG icon
	var rel := HFVersionType.release(true)
	var exp_disp := "%s-%s" % [rel, HFVersionType.DEV_BUILD] if HFVersionType.DEV_BUILD != "" else rel
	_check(HFVersionType.display(true) == exp_disp, "T1.1 HFVersion.display() is %s" % exp_disp)
	HFTranslationType.apply_language("zh_CN")
	_check(HFTranslationType.t("Cut · Through") == "切刀 · 穿透", "T1.2 Cut · Through translated")
	_check(HFTranslationType.t("Angle: 15°") == "角度: 15°", "T1.3 Angle: 15° translated")
	_check(HFBuildLeftRailType.get_knife_icon() != null, "T1.4 HFBuildLeftRail.get_knife_icon() returns Texture2D")

	# Setup scene + camera pitched obliquely at top face
	var lr := LevelRootType.new()
	get_root().add_child(lr)
	if lr.draft_brushes_node == null:
		lr._ready()
	lr.grid_snap = 0.5

	var cam := Camera3D.new()
	get_root().add_child(cam)
	cam.global_position = Vector3(0, 6, 8)
	cam.look_at(Vector3(0, 2, 0), Vector3.UP)
	await process_frame

	var b1 := _make_box_brush(lr, Vector3(0, 1, 0), Vector3(4, 2, 4))
	var b2 := _make_box_brush(lr, Vector3(8, 1, 0), Vector3(4, 2, 4))
	var mock := MockUnifiedCutPlugin.new()
	mock.last_3d_camera = cam

	var kn := HFPluginKnifeToolType.new()
	kn.start(mock, lr, cam, Vector2.ZERO, true)

	# T2: Mouse wheel UP / DOWN pass through freely
	var ev_wu := InputEventMouseButton.new()
	ev_wu.button_index = MOUSE_BUTTON_WHEEL_UP
	ev_wu.pressed = true
	var ev_wd := InputEventMouseButton.new()
	ev_wd.button_index = MOUSE_BUTTON_WHEEL_DOWN
	ev_wd.pressed = true
	_check(
		kn.handle_input(mock, ev_wu, lr, cam, Vector2.ZERO) == EditorPlugin.AFTER_GUI_INPUT_PASS
		and kn.handle_input(mock, ev_wd, lr, cam, Vector2.ZERO) == EditorPlugin.AFTER_GUI_INPUT_PASS,
		"T2.1 Mouse wheel zoom passes through Knife tool"
	)

	# T3: Orthogonal Through plane even with pitched perspective camera
	var pl_ortho: Variant = HFPluginKnifeToolType.compute_through_plane(
		[Vector3(-1, 2, -2), Vector3(1, 2, 2)],
		cam,
		Vector3.UP
	)
	_check(
		pl_ortho is Plane and absf((pl_ortho as Plane).normal.y) < 0.001,
		"T3.1 Through cut plane is strictly vertical despite pitched camera (ny=%.5f)" % (pl_ortho as Plane).normal.y
	)

	# T4: Face grid snap & angle snap (15°, Shift=45°, Alt=free)
	# From +Y normal, u=+X and v=UP.cross(RIGHT)=-Z (CCW looking from above).
	var top_plane := Plane(Vector3.UP, 2.0)
	var raw_pt := Vector3(1.0, 2.0, -0.35) # ~19.3° CCW from +X
	kn.angle_snap_deg = 15
	var res_15 := kn._apply_angle_snap(raw_pt, top_plane, "face", false, false, Vector3.ZERO)
	_check(is_equal_approx(float(res_15["angle_deg"]), 15.0), "T4.1 Angle snap 15° snaps 19.3° -> %.1f°" % float(res_15["angle_deg"]))
	var res_shift := kn._apply_angle_snap(Vector3(1.0, 2.0, -0.8), top_plane, "face", false, true, Vector3.ZERO)
	_check(is_equal_approx(float(res_shift["angle_deg"]), 45.0), "T4.2 Shift temporarily locks angle snap to 45° (got %.1f°)" % float(res_shift["angle_deg"]))
	var res_alt := kn._apply_angle_snap(raw_pt, top_plane, "face", true, false, Vector3.ZERO)
	_check(Vector3(res_alt["world"]).distance_to(raw_pt) < 0.001, "T4.3 Alt temporarily disables angle snap")

	var sp_mid_face := cam.unproject_position(Vector3(0.32, 2.0, 0.27))
	var snap_grid := kn._compute_snap(lr, cam, sp_mid_face, false, true, false, null)
	var snap_grid_on := kn._compute_snap(lr, cam, sp_mid_face, false, false, false, null)
	var g_pt: Vector3 = snap_grid_on.get("world", Vector3.ZERO)
	var on_grid := is_equal_approx(fposmod(absf(g_pt.x) + 0.0001, 0.5), 0.0001) or absf(g_pt.x - snappedf(g_pt.x, 0.5)) < 0.001
	_check(not snap_grid.is_empty() and on_grid, "T4.4 Face interior click snaps to grid_snap=0.5 (x=%.3f)" % g_pt.x)

	# T5: Drag-and-release instant cut + empty post-cut selection + repeat cut on second brush b2
	var cnt0 := lr.get_all_draft_brushes().size()
	var sp_a := cam.unproject_position(Vector3(0.0, 2.0, -1.8))
	var sp_b := cam.unproject_position(Vector3(0.0, 2.0, 1.8))
	var lmb_dn := InputEventMouseButton.new()
	lmb_dn.button_index = MOUSE_BUTTON_LEFT
	lmb_dn.pressed = true
	var lmb_mv := InputEventMouseMotion.new()
	lmb_mv.button_mask = MOUSE_BUTTON_MASK_LEFT
	lmb_mv.position = sp_b
	var lmb_up := InputEventMouseButton.new()
	lmb_up.button_index = MOUSE_BUTTON_LEFT
	lmb_up.pressed = false
	kn.handle_input(mock, lmb_dn, lr, cam, sp_a)
	kn.handle_input(mock, lmb_mv, lr, cam, sp_b)
	kn.handle_input(mock, lmb_up, lr, cam, sp_b)
	var cnt1 := lr.get_all_draft_brushes().size()
	_check(cnt1 == cnt0 + 1, "T5.1 Drag-release instant cut splits brush b1 (%d -> %d)" % [cnt0, cnt1])
	_check(mock.did_split and mock.cut_target_ids.is_empty(), "T5.2 Post-cut marks did_split and clears target IDs (empty selection)")

	# Cut second independent brush b2 right away!
	cam.global_position = Vector3(8, 6, 8)
	cam.look_at(Vector3(8, 2, 0), Vector3.UP)
	await process_frame
	var sp2_a := cam.unproject_position(Vector3(8.0, 2.0, -1.8))
	var sp2_b := cam.unproject_position(Vector3(8.0, 2.0, 1.8))
	kn.handle_input(mock, lmb_dn, lr, cam, sp2_a)
	kn.handle_input(mock, lmb_mv, lr, cam, sp2_b)
	kn.handle_input(mock, lmb_up, lr, cam, sp2_b)
	var cnt2 := lr.get_all_draft_brushes().size()
	_check(cnt2 == cnt1 + 1, "T5.3 Immediate repeat cut splits separate brush b2 (%d -> %d)" % [cnt1, cnt2])

	# T6: Click-click confirm mode (2 clicks wait for Enter, dragging handle moves endpoint, Enter cuts)
	var b3 := _make_box_brush(lr, Vector3(16, 1, 0), Vector3(4, 2, 4))
	cam.global_position = Vector3(16, 6, 8)
	cam.look_at(Vector3(16, 2, 0), Vector3.UP)
	await process_frame
	var cnt3_pre := lr.get_all_draft_brushes().size()
	var sp3_a := cam.unproject_position(Vector3(16.0, 2.0, -1.8))
	var sp3_b := cam.unproject_position(Vector3(16.0, 2.0, 1.8))
	var sp3_b_drag := cam.unproject_position(Vector3(17.2, 2.0, 1.8))
	# Click 1 (press + release without dragging)
	kn.handle_input(mock, lmb_dn, lr, cam, sp3_a)
	kn.handle_input(mock, lmb_up, lr, cam, sp3_a)
	# Click 2
	kn.handle_input(mock, lmb_dn, lr, cam, sp3_b)
	kn.handle_input(mock, lmb_up, lr, cam, sp3_b)
	_check(
		kn.points.size() == 2 and lr.get_all_draft_brushes().size() == cnt3_pre,
		"T6.1 Click-click places 2 points and waits for Enter (no premature cut)"
	)
	var orig_p1: Vector3 = kn.points[1]["world"]
	kn.handle_input(mock, lmb_dn, lr, cam, sp3_b)
	lmb_mv.position = sp3_b_drag
	kn.handle_input(mock, lmb_mv, lr, cam, sp3_b_drag)
	kn.handle_input(mock, lmb_up, lr, cam, sp3_b_drag)
	var moved_p1: Vector3 = kn.points[1]["world"]
	_check(orig_p1.distance_to(moved_p1) > 0.1, "T6.2 Dragging handle 1 adjusts endpoint position (moved=%.2fm)" % orig_p1.distance_to(moved_p1))
	var kev_enter := InputEventKey.new()
	kev_enter.pressed = true
	kev_enter.keycode = KEY_ENTER
	kn.handle_input(mock, kev_enter, lr, cam, sp3_b_drag)
	_check(lr.get_all_draft_brushes().size() == cnt3_pre + 1, "T6.3 Enter confirms and splits brush b3")
	kn.cancel(mock)

	# T7: Surface mode — 5+ points allowed, close snap does NOT auto-commit, face-plane lock, Enter enters Face mode
	var bs := _make_box_brush(lr, Vector3(30, 1, 0), Vector3(4, 2, 4))
	var top_fi := -1
	for fi in range(bs.faces.size()):
		bs.faces[fi].ensure_geometry()
		if bs.faces[fi].normal.y > 0.9:
			top_fi = fi
			break
	cam.global_position = Vector3(30, 8, 2)
	cam.look_at(Vector3(30, 2, 0), Vector3.UP)
	await process_frame
	var mock_surf := MockUnifiedCutPlugin.new()
	mock_surf.last_3d_camera = cam
	var kn_s := HFPluginKnifeToolType.new()
	kn_s.start(mock_surf, lr, cam, Vector2.ZERO, false)
	kn_s.angle_snap_deg = 0
	var pent := [
		Vector3(29.0, 2.0, -0.8),
		Vector3(31.0, 2.0, -0.8),
		Vector3(31.2, 2.0, 0.2),
		Vector3(30.0, 2.0, 1.0),
		Vector3(28.8, 2.0, 0.2),
	]
	for p in pent:
		var sp := cam.unproject_position(p)
		kn_s.handle_input(mock_surf, lmb_dn, lr, cam, sp)
		kn_s.handle_input(mock_surf, lmb_up, lr, cam, sp)
	_check(kn_s.points.size() == 5 and not kn_s.is_surface_closed(), "T7.1 Surface mode allows 5+ points with no 3-point cap")
	# Click placed start-point handle to close -> must NOT auto-commit!
	var sp_close := cam.unproject_position(kn_s.points[0]["world"])
	kn_s.handle_input(mock_surf, lmb_dn, lr, cam, sp_close)
	kn_s.handle_input(mock_surf, lmb_up, lr, cam, sp_close)
	_check(
		kn_s.is_surface_closed() and kn_s.active and mock_surf.exited_count == 0,
		"T7.2 Clicking start point closes loop preview without auto-committing"
	)
	var all_locked := true
	for p_item in kn_s.points:
		if int(p_item.get("face_idx", -1)) != top_fi or str(p_item.get("brush_id", "")) != str(bs.brush_id):
			all_locked = false
	_check(all_locked, "T7.3 All surface cut points stay locked to starting face_idx=%d" % top_fi)
	kn_s.handle_input(mock_surf, kev_enter, lr, cam, sp_close)
	_check(
		mock_surf.exited_count == 1 and mock_surf.exited_restore == false and mock_surf.last_edit_mode == "face",
		"T7.4 Enter commits surface cut, exits Cut without object restore, and enters Face mode"
	)

	# T8: Unified HFContextToolbar Cut section
	var tb := HFContextToolbarType.new()
	get_root().add_child(tb)
	tb.update_state({
		"has_root": true,
		"cut_mode": true,
		"cut_submode": "through",
		"knife_through": true,
		"knife_keep": 0,
		"knife_angle_snap": 15,
		"knife_live_angle": 45.0,
		"knife_points": 2,
	})
	var csec := tb._sections.get(HFContextToolbarType.Context.CUT) as Control
	_check(
		csec != null
		and csec.get_node_or_null("CutModeThroughBtn") != null
		and csec.get_node_or_null("CutModeSurfaceBtn") != null
		and csec.get_node_or_null("KnifeAngleSnapBtn") != null
		and csec.get_node_or_null("CutModeClipBtn") == null,
		"T8.1 HFContextToolbar Cut bar is unified (Through/Surface + Angle Snap, no legacy Clip split)"
	)
	tb.queue_free()

	if _fails.is_empty():
		print("ALL PATCH 35 PROBES PASSED")
		quit(0)
	else:
		print("PATCH 35 PROBES FAILED: ", _fails)
		quit(1)
