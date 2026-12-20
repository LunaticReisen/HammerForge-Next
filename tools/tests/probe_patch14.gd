extends SceneTree
## Probe: Patch 14 regression checks (AME-155, AME-156, AME-157).

const HFInputStateType = preload("res://addons/hammerforge/input_state.gd")
const HFDragSystemType = preload("res://addons/hammerforge/systems/hf_drag_system.gd")
const HFBrushSystemType = preload("res://addons/hammerforge/systems/hf_brush_system.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFPluginOverlaysType = preload("res://addons/hammerforge/plugin_overlays.gd")
const HFPluginViewportInputType = preload("res://addons/hammerforge/plugin_viewport_input.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")

var _failed := 0


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("ok   ", label)
	else:
		_failed += 1
		print("FAIL ", label, "  ", detail)


class _DummyBrushSys:
	func give_active_material(_info: Dictionary) -> void:
		pass


class _DummyGridSys:
	func snap_draw_hit(hit: Dictionary, _use_drag: bool = false) -> Vector3:
		return hit.get("position", Vector3.ZERO)


class _DummyRoot extends Node3D:
	enum AxisLock { NONE, X, Y, Z }
	const CONSTRUCTION_PLANE_HIT := "construction_plane_hit"
	var input_state: HFInputState = null
	var grid_snap := 0.5
	var grid_system = _DummyGridSys.new()
	var snap_system = null
	var preview_brush = null
	var draft_brushes_node: Node3D = null
	var pending_node: Node3D = null
	var drag_system = null
	var brush_system = _DummyBrushSys.new()
	var _id_seq := 0
	var _real_brush_sys = null

	func _next_brush_id() -> String:
		_id_seq += 1
		return "p14_%d" % _id_seq

	func _shape_uses_sides(_s: int) -> bool:
		return true

	func _create_brush(shape: int, size_val: Vector3, op: int, sides: int) -> DraftBrush:
		var b := DraftBrushType.new()
		b.shape = shape
		b.size = size_val
		b.operation = op
		b.sides = sides
		return b

	func _apply_brush_material(b, m) -> void:
		if b is DraftBrushType and m != null:
			b.set_editor_material(m)

	func _make_brush_material(op: int) -> Material:
		return _real_brush_sys._make_brush_material(op)

	func _make_pending_cut_material() -> Material:
		return DraftBrushType.pending_cut_look()

	func _refresh_grid_plane() -> void:
		pass

	func set_shift_pressed(p: bool) -> void:
		drag_system.set_shift_pressed(p)

	func set_alt_pressed(p: bool) -> void:
		drag_system.set_alt_pressed(p)

	func update_drag(cam: Camera3D, pos: Vector2) -> void:
		drag_system.update_drag(cam, pos)

	func _raycast(_cam: Camera3D, _pos: Vector2) -> Dictionary:
		return {"position": Vector3(6.0, 0.0, 2.0), CONSTRUCTION_PLANE_HIT: true}


class _DummyPlugin extends RefCounted:
	var dock = null
	var active_root = null
	var last_3d_camera: Camera3D = null
	var last_3d_mouse_pos := Vector2.ZERO
	var _keymap = null
	var _viewport_overlay_host: Control = null
	var _context_toolbar: Control = null
	var _viewport_corner_bar: Control = null
	var _build_left_rail = null
	var _viewport_toast = null
	var _quick_place_popup = null
	var _hotkey_palette = null
	var _quick_property = null
	var _coach_marks = null
	var _operation_replay = null
	var _radial_menu = null
	var _vertex_drag_active := false
	var _selection_gesture = null
	var _rmb_camera_navigation = HFPluginViewportInputType.RmbCameraNavigationSession.new()

	func _ensure_selection_runtime_state() -> void:
		pass

	func _get_level_root():
		return active_root

	func _brush_gizmo_action_active() -> bool:
		return false

	func _update_hud_context() -> void:
		pass

	func get_viewport() -> Viewport:
		return null


class _DummyDock extends RefCounted:
	func is_face_select_mode_enabled() -> bool:
		return false
	func get_tool() -> int:
		return 0
	func is_paint_mode_enabled() -> bool:
		return false
	func get_grid_snap() -> float:
		return 0.5


func _init() -> void:
	_run()
	quit(1 if _failed > 0 else 0)


func _run() -> void:
	var d_root := _DummyRoot.new()
	d_root.draft_brushes_node = Node3D.new()
	d_root.add_child(d_root.draft_brushes_node)
	d_root.pending_node = Node3D.new()
	d_root.add_child(d_root.pending_node)
	d_root._real_brush_sys = HFBrushSystemType.new(d_root)
	get_root().add_child(d_root)
	d_root.input_state = HFInputStateType.new()
	var ds := HFDragSystemType.new(d_root)
	ds.input_state = d_root.input_state
	d_root.drag_system = ds

	# T1 (AME-155): zero-extent click hides 3D preview & bbox, shows origin dot
	d_root.input_state.begin_drag(Vector3.ZERO, CSGShape3D.OPERATION_UNION, DraftBrushType.BrushShape.BOX, 4, 0.5, Vector3(1, 0.5, 1), Vector2.ZERO, null)
	ds._ensure_preview(DraftBrushType.BrushShape.BOX, CSGShape3D.OPERATION_UNION, Vector3(1, 0.5, 1), 4)
	ds._update_preview(Vector3.ZERO, Vector3.ZERO, 0.5, DraftBrushType.BrushShape.BOX, Vector3(1, 0.5, 1), 0, false, false)
	_check(
		"T1_zero_extent_hides_preview_shows_origin_dot",
		not d_root.preview_brush.visible
		and (ds._preview_bbox == null or not ds._preview_bbox.visible)
		and ds._preview_origin_dot != null
		and ds._preview_origin_dot.visible
	)
	ds._update_preview(Vector3.ZERO, Vector3(2, 0, 2), 0.5, DraftBrushType.BrushShape.BOX, Vector3(1, 0.5, 1), 0, false, false)
	_check(
		"T1_dragged_base_shows_preview_and_bbox_hides_dot",
		d_root.preview_brush.visible
		and ds._preview_bbox != null
		and ds._preview_bbox.visible
		and not ds._preview_origin_dot.visible
	)

	# T2 (AME-155): solid preview wears translucent unshaded editor_material with DEPTH_DRAW_DISABLED
	var em: StandardMaterial3D = d_root.preview_brush.editor_material as StandardMaterial3D
	_check(
		"T2_solid_preview_translucent_unshaded",
		em != null
		and em.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED
		and em.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA
		and em.depth_draw_mode == BaseMaterial3D.DEPTH_DRAW_DISABLED
		and DraftBrushType.is_editor_look(em),
		"got %s" % [em]
	)
	ds._clear_preview()
	_check("T2_origin_dot_cleared", ds._preview_origin_dot == null)

	# T3 (AME-157): cut surface offset (+0.02 out) & Cut-Through (+0.02 both sides)
	var wall := DraftBrushType.new()
	wall.shape = DraftBrushType.BrushShape.BOX
	wall.size = Vector3(4.0, 3.0, 4.0)
	wall.position = Vector3(0.0, -1.5, 0.0) # Top face at y=0, bottom face at y=-3.0
	d_root.draft_brushes_node.add_child(wall)
	var top_frame := Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.0))
	d_root.input_state.begin_drag(Vector3.ZERO, CSGShape3D.OPERATION_SUBTRACTION, DraftBrushType.BrushShape.BOX, 4, -0.5, Vector3(1, 0.5, 1), Vector2.ZERO, top_frame)
	d_root.input_state.drag_source_brush = wall
	d_root.input_state.drag_cut_through = false
	d_root.input_state.drag_cut_through_depth = ds._compute_cut_through_depth(wall, top_frame)
	_check("T3_cut_through_depth_matches_wall_thickness", is_equal_approx(d_root.input_state.drag_cut_through_depth, 3.0), "got %.4f" % d_root.input_state.drag_cut_through_depth)
	ds._ensure_preview(DraftBrushType.BrushShape.BOX, CSGShape3D.OPERATION_SUBTRACTION, Vector3(1, 0.5, 1), 4)
	d_root.input_state.drag_end = Vector3(2.0, 0.0, 2.0)
	var cut_info: Dictionary = ds._compute_brush_info(Vector3.ZERO, Vector3(2.0, 0.0, 2.0), -0.5, DraftBrushType.BrushShape.BOX, Vector3(1, 0.5, 1), 0, false, false)
	var cut_top: float = cut_info.center.y + cut_info.size.y * 0.5
	var cut_bot: float = cut_info.center.y - cut_info.size.y * 0.5
	_check(
		"T3_cut_surface_offset_outward",
		is_equal_approx(cut_top, 0.02) and is_equal_approx(cut_bot, -0.5) and is_equal_approx(cut_info.size.y, 0.52),
		"got top=%.4f bot=%.4f h=%.4f" % [cut_top, cut_bot, cut_info.size.y]
	)
	var toggled: bool = ds.toggle_drag_cut_through()
	var ct_info: Dictionary = ds._compute_brush_info(Vector3.ZERO, Vector3(2.0, 0.0, 2.0), d_root.input_state.drag_height, DraftBrushType.BrushShape.BOX, Vector3(1, 0.5, 1), 0, false, false)
	var ct_top: float = ct_info.center.y + ct_info.size.y * 0.5
	var ct_bot: float = ct_info.center.y - ct_info.size.y * 0.5
	_check(
		"T3_cut_through_spans_wall_plus_both_offsets",
		toggled and is_equal_approx(ct_top, 0.02) and is_equal_approx(ct_bot, -3.02) and is_equal_approx(ct_info.size.y, 3.04),
		"got toggled=%s top=%.4f bot=%.4f h=%.4f" % [toggled, ct_top, ct_bot, ct_info.size.y]
	)
	ds.cancel_drag()

	# T4 (AME-156): bottom context toolbar stays symmetrically centered after UV subbar toggle
	var host := Control.new()
	host.size = Vector2(1280, 720)
	get_root().add_child(host)
	var tb := HFContextToolbarType.new()
	host.add_child(tb)
	var dummy_p := _DummyPlugin.new()
	dummy_p._viewport_overlay_host = host
	dummy_p._context_toolbar = tb
	HFPluginOverlaysType.place_viewport_overlay(dummy_p, tb)
	_check("T4_bottom_center_grow_both", tb.grow_horizontal == Control.GROW_DIRECTION_BOTH)
	tb.update_state({"has_root": true, "input_mode": 0, "face_count": 1, "brush_count": 0, "entity_count": 0, "tool": 1})
	HFPluginOverlaysType.refresh_viewport_overlay_placement(dummy_p)
	var face_sec = tb._sections.get(HFContextToolbarType.Context.FACE_SELECTED)
	var uv_btn := face_sec.get_node_or_null("FaceUVToggleBtn") as Button if face_sec else null
	if uv_btn:
		uv_btn.toggled.emit(true)
	HFPluginOverlaysType.refresh_viewport_overlay_placement(dummy_p)
	var sym_open := absf(tb.offset_left + tb.offset_right) < 0.01
	if uv_btn:
		uv_btn.toggled.emit(false)
	HFPluginOverlaysType.refresh_viewport_overlay_placement(dummy_p)
	var sym_closed := absf(tb.offset_left + tb.offset_right) < 0.01
	_check("T4_toolbar_symmetric_open_and_close", sym_open and sym_closed, "offsets=(%.2f, %.2f)" % [tb.offset_left, tb.offset_right])
	host.queue_free()

	# T5 (AME-157): live modifier press/release updates drag without mouse motion
	var cam := Camera3D.new()
	d_root.add_child(cam)
	dummy_p.active_root = d_root
	dummy_p.dock = _DummyDock.new()
	dummy_p.last_3d_camera = cam
	dummy_p.last_3d_mouse_pos = Vector2(100, 100)
	d_root.input_state.begin_drag(Vector3.ZERO, CSGShape3D.OPERATION_UNION, DraftBrushType.BrushShape.BOX, 4, 2.0, Vector3(1, 0.5, 1), Vector2.ZERO, null)
	ds._ensure_preview(DraftBrushType.BrushShape.BOX, CSGShape3D.OPERATION_UNION, Vector3(1, 0.5, 1), 4)
	d_root.input_state.drag_end = Vector3(6.0, 0.0, 2.0)

	var ev_shift_dn := InputEventKey.new()
	ev_shift_dn.keycode = KEY_SHIFT
	ev_shift_dn.pressed = true
	ev_shift_dn.shift_pressed = true
	HFPluginViewportInputType.handle(dummy_p, cam, ev_shift_dn)
	var sz_shift: Vector3 = d_root.preview_brush.size
	_check("T5_shift_press_updates_live_square", d_root.input_state.shift_pressed and is_equal_approx(sz_shift.x, 6.0) and is_equal_approx(sz_shift.z, 6.0), "got %s" % [sz_shift])

	var ev_alt_dn := InputEventKey.new()
	ev_alt_dn.keycode = KEY_ALT
	ev_alt_dn.pressed = true
	ev_alt_dn.shift_pressed = true
	ev_alt_dn.alt_pressed = true
	HFPluginViewportInputType.handle(dummy_p, cam, ev_alt_dn)
	var sz_both: Vector3 = d_root.preview_brush.size
	_check("T5_alt_press_updates_live_center_square", d_root.input_state.alt_pressed and is_equal_approx(sz_both.x, 12.0) and is_equal_approx(sz_both.z, 12.0), "got %s" % [sz_both])

	var ev_shift_up := InputEventKey.new()
	ev_shift_up.keycode = KEY_SHIFT
	ev_shift_up.pressed = false
	ev_shift_up.shift_pressed = false
	ev_shift_up.alt_pressed = true
	HFPluginViewportInputType.handle(dummy_p, cam, ev_shift_up)
	var sz_alt: Vector3 = d_root.preview_brush.size
	_check("T5_shift_release_updates_live_center_rect", not d_root.input_state.shift_pressed and is_equal_approx(sz_alt.x, 12.0) and is_equal_approx(sz_alt.z, 4.0), "got %s" % [sz_alt])

	ds.cancel_drag()
	d_root.queue_free()