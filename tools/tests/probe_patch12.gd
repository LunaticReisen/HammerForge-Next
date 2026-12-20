extends SceneTree
## Probe: Patch 12 regression checks (AME-92, AME-149, AME-150, AME-151).

const HFInputStateType = preload("res://addons/hammerforge/input_state.gd")
const HFDragSystemType = preload("res://addons/hammerforge/systems/hf_drag_system.gd")
const HFDrawHoverType = preload("res://addons/hammerforge/systems/hf_draw_hover.gd")
const HFGridSystemType = preload("res://addons/hammerforge/systems/hf_grid_system.gd")
const HFPluginGestureRecoveryType = preload("res://addons/hammerforge/plugin_gesture_recovery.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")

var _failed := 0


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("ok   ", label)
	else:
		_failed += 1
		print("FAIL ", label, "  ", detail)


class _DummyStub:
	var _tool_registry = null
	var _vertex_drag_active := false
	var _disp_paint_active := false
	var numeric_buffer := ""
	func _update_hud_context() -> void:
		pass


class _DummyGridRoot extends Node3D:
	enum AxisLock { NONE, X, Y, Z }
	const CONSTRUCTION_PLANE_HIT := "construction_plane_hit"
	var input_state: HFInputState = null
	var grid_system: HFGridSystem = null
	var grid_mesh: MeshInstance3D = null
	var grid_material: ShaderMaterial = null
	var grid_snap := 0.5
	var grid_plane_size := 64.0
	var grid_color := Color.WHITE
	var grid_major_line_frequency := 4
	var grid_plane_origin := Vector3.ZERO
	var grid_axis_preference := AxisLock.Y
	var manual_axis_lock := false
	var axis_lock := AxisLock.NONE
	var last_brush_center := Vector3.ZERO
	var _grid_visible := true
	var _grid_snap := 0.5
	var grid_follow_brush := false
	var drag_system = null
	var canceled := false

	func drag_grid_step() -> float:
		return grid_snap

	func _snap_point(p: Vector3) -> Vector3:
		return p.snapped(Vector3.ONE * grid_snap)

	func _snap_drag_point(p: Vector3) -> Vector3:
		return p.snapped(Vector3.ONE * grid_snap)

	func _shape_uses_sides(_s: int) -> bool:
		return true

	func _refresh_grid_plane() -> void:
		if grid_system:
			grid_system.refresh_grid_plane()

	func cancel_drag() -> void:
		canceled = true
		if input_state:
			input_state.cancel()

	func clear_hover() -> void:
		pass


func _init() -> void:
	_run()
	quit(1 if _failed > 0 else 0)


func _run() -> void:
	# T1 (AME-92): recover_stale_lmb_gestures must NOT cancel click-base DRAG_BASE
	var stub := _DummyStub.new()
	var g_root := _DummyGridRoot.new()
	get_root().add_child(g_root)
	g_root.input_state = HFInputStateType.new()
	g_root.input_state.begin_drag(Vector3.ZERO, 0, DraftBrushType.BrushShape.BOX, 4, 2.0, Vector3.ONE, Vector2.ZERO, null)
	g_root.input_state.drag_base_click_mode = true
	HFPluginGestureRecoveryType.recover_stale_lmb_gestures(stub, g_root)
	_check("T1_click_base_not_canceled_by_lmb_recovery", g_root.input_state.is_drag_base() and not g_root.canceled)
	g_root.input_state.drag_base_click_mode = false
	HFPluginGestureRecoveryType.recover_stale_lmb_gestures(stub, g_root)
	_check("T1_normal_drag_base_still_recovered", g_root.canceled and g_root.input_state.is_idle())

	# T2 (AME-149): Cylinder base locks on DRAG_HEIGHT and does not collapse to 0.1 on Shift release
	var ds := HFDragSystemType.new(g_root)
	ds.input_state = g_root.input_state
	g_root.drag_system = ds
	g_root.input_state.begin_drag(Vector3.ZERO, 0, DraftBrushType.BrushShape.CYLINDER, 16, 2.0, Vector3(2, 2, 2), Vector2.ZERO, null)
	g_root.input_state.drag_end = Vector3(10.0, 0.0, 0.0) # Single-axis drag: 10 x 0
	g_root.input_state.shift_pressed = true
	var info_base: Dictionary = ds._compute_brush_info(
		g_root.input_state.drag_origin, g_root.input_state.drag_end, 4.0,
		DraftBrushType.BrushShape.CYLINDER, Vector3(2, 2, 2), 0, true, false
	)
	_check("T2_cylinder_base_diameter_10_with_shift", is_equal_approx(info_base.size.x, 10.0))
	ds._lock_current_base(Vector3(2, 2, 2))
	g_root.input_state.advance_to_height(Vector2(0, 0), false)
	g_root.input_state.shift_pressed = false
	var info_height: Dictionary = ds._compute_brush_info(
		g_root.input_state.drag_origin, g_root.input_state.drag_end, 8.0,
		DraftBrushType.BrushShape.CYLINDER, Vector3(2, 2, 2), 0, false, false
	)
	_check(
		"T2_cylinder_locked_after_shift_release",
		is_equal_approx(info_height.size.x, 10.0)
		and is_equal_approx(info_height.size.y, 8.0)
		and is_equal_approx(info_height.center.x, 5.0),
		"got %s" % [info_height]
	)

	# T3 (AME-150): Side hover auto-face-frame + temp grid alignment + floor face tint suppressed
	var gs := HFGridSystemType.new(g_root)
	g_root.grid_system = gs
	g_root.grid_mesh = MeshInstance3D.new()
	g_root.add_child(g_root.grid_mesh)
	var dh := HFDrawHoverType.new(g_root)
	var side_start: Dictionary = ds.describe_start({"position": Vector3(2.0, 1.5, 0.0), "normal": Vector3.RIGHT}, Vector3(2.0, 1.5, 0.0), false)
	_check("T3_side_hover_auto_face_frame", side_start.get("frame") is Transform3D and int(side_start.get("kind", -1)) == HFDragSystemType.StartKind.FACE)
	dh.show_start(side_start, [1])
	_check("T3_side_hover_aligns_temp_grid", gs.is_temp_surface_frame_active())
	var floor_start: Dictionary = ds.describe_start({"position": Vector3(1.0, 0.0, 1.0), "normal": Vector3.UP}, Vector3(1.0, 0.0, 1.0), false)
	dh.show_start(floor_start, [2])
	_check("T3_floor_hover_suppresses_face_tint_and_restores_grid", not dh.shows_face() and not gs.is_temp_surface_frame_active())

	# T4 (AME-151): Context toolbar UV subbar + zh_CN translations
	var tb := HFContextToolbarType.new()
	get_root().add_child(tb)
	tb.update_state({"input_mode": 1, "face_count": 1, "brush_count": 0, "entity_count": 0, "tool": 1})
	var face_sec = tb._sections.get(HFContextToolbarType.Context.FACE_SELECTED)
	var uv_btn := face_sec.get_node_or_null("FaceUVToggleBtn") as Button if face_sec else null
	_check("T4_face_section_has_uv_toggle_button", uv_btn != null and tb._uv_subbar != null and not tb._uv_subbar.visible)
	if uv_btn:
		uv_btn.toggled.emit(true)
	_check("T4_uv_subbar_opens_on_toggle", tb._uv_subbar != null and tb._uv_subbar.visible and tb._uv_subbar_row.get_child_count() >= 8)
	_check("T4_zh_translations_present", HFTranslationType.t("All Faces") != "" and HFTranslationType.t("Pick") != "" and HFTranslationType.t("Paste Look") != "")

	tb.queue_free()
	g_root.queue_free()
