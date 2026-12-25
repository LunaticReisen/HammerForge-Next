@tool
class_name HFPluginKnifeTool
extends RefCounted
## Interactive 3D Through-Brush Cut / Knife tool (C) — TrenchBroom / Source 2 Hammer style.
## - Dual interaction without toggling modes:
##     * Press-drag-release (>= 6px) = Instant Cut on LMB release.
##     * Click 2 points = Confirm Cut (drag either handle to adjust, Tab for Keep, Enter/Space to cut).
## - Strictly orthogonal cut plane (face normal or nearest cardinal world axis — never tilted by camera pitch).
## - Triple anti-skew guardrail: Vertex -> Midpoint -> Edge -> Face Grid snap + Angle Snap (Off / 15° / 45°; Shift=45°, Alt=Free).
## - Clears selection after cutting so neither split half is selected and the next brush can be cut immediately.
## - Live 3D split wireframe preview (cyan = kept, faded red = discarded, bright white intersection seam).
## - Cross-Brush option (toggled from bottom bar): lets points and through-cuts span additional brushes along the cut span.
## - 2D cut path, handles, and hover snap reticle are drawn per frame by `HFEditModeOverlay` using live camera projection.

const DraftBrushType = preload("brush_instance.gd")
const FaceDataType = preload("face_data.gd")
const HFConvexClipType = preload("hf_convex_clip.gd")
const HFUndoHelperType = preload("undo_helper.gd")
const HFTranslationType = preload("hf_translation.gd")

const KEEP_BOTH := 0
const KEEP_FRONT := 1
const KEEP_BACK := 2
const KEEP_OPTIONS := ["Both Sides", "Front Side", "Back Side"]
const ANGLE_SNAP_STEPS := [0, 15, 45]

const HANDLE_PICK_PX := 14.0
const DRAG_CUT_PX := 6.0
const VERTEX_SNAP_PX := 16.0
const MIDPOINT_SNAP_PX := 14.0
const EDGE_SNAP_PX := 14.0
const RMB_DRAG_PX := 4.0

const KEPT_PREVIEW_COL := Color(0.22, 0.9, 1.0, 0.95)
const GONE_PREVIEW_COL := Color(1.0, 0.32, 0.28, 0.50)
const GONE_FILL_COL := Color(0.92, 0.24, 0.20, 0.32)
const CAP_FILL_COL := Color(0.48, 0.92, 1.0, 0.30)
const CAP_SEAM_COL := Color(0.92, 1.0, 1.0, 1.0)
const TARGET_OUTLINE_COL := Color(0.25, 0.78, 1.0, 0.42)
const CUT_PULSE_MS := 600
const THIRD_PT_HINT_COOLDOWN_MS := 1400

var active: bool = false
var cut_through: bool = true
var keep_mode: int = KEEP_BOTH
var allow_cross_brush: bool = false
var angle_snap_deg: int = 15
var live_angle_deg: float = -1.0
var points: Array = []  # [{world, local, brush_id, face_idx, snap_kind, face_normal}]

var _plugin: Object = null
var _root: Node3D = null
var _hover_snap: Dictionary = {}
var _rmb_pressed: bool = false
var _rmb_dragged: bool = false
var _rmb_press_pos: Vector2 = Vector2.ZERO
var _lmb_pressed: bool = false
var _lmb_press_pos: Vector2 = Vector2.ZERO
var _lmb_drag_instant: bool = false
var _dragging_pt_idx: int = -1
var _hover_handle_idx: int = -1
var _preview_mi: MeshInstance3D = null
var _preview_mesh: ImmediateMesh = null
var _preview_mat: StandardMaterial3D = null
var _preview_line_count: int = 0
var _fill_mi: MeshInstance3D = null
var _fill_mesh: ImmediateMesh = null
var _fill_mat: StandardMaterial3D = null
var _target_tint_mi: MeshInstance3D = null
var _target_tint_mesh: ImmediateMesh = null
var _target_tint_mat: StandardMaterial3D = null
var _last_target_tint_key: String = ""
var _pulse_polys: Array = []  # [{verts: PackedVector3Array, expire_ms: int}]
var _last_third_pt_hint_ms: int = 0


func _request_overlay_redraw(plugin: Object = null) -> void:
	var p: Object = plugin if plugin != null else _plugin
	if p != null and p.has_method("update_overlays"):
		p.update_overlays()


func get_2d_overlay_data() -> Dictionary:
	return {
		"active": active,
		"points": points,
		"hover_snap": _hover_snap,
		"dragging_pt_idx": _dragging_pt_idx,
		"hover_handle_idx": _hover_handle_idx,
	}


func cycle_angle_snap(plugin: Object = null) -> void:
	var idx := ANGLE_SNAP_STEPS.find(angle_snap_deg)
	angle_snap_deg = int(ANGLE_SNAP_STEPS[(idx + 1) % ANGLE_SNAP_STEPS.size()])
	_redraw_preview(plugin.get("last_3d_camera") if plugin != null else null)
	_request_overlay_redraw(plugin)
	if plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


func set_through_mode(_through: bool, plugin: Object, root: Node3D, camera: Camera3D = null) -> void:
	cut_through = true
	_plugin = plugin
	_root = root
	_clear_active_path()
	_hover_snap = {}
	_ensure_preview_node(root)
	_redraw_preview(camera)
	_request_overlay_redraw(plugin)
	if plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


func start(
	plugin: Object,
	root: Node3D,
	camera: Camera3D = null,
	mouse_pos: Vector2 = Vector2.ZERO,
	_default_through: bool = true
) -> bool:
	cancel(plugin)
	if root == null:
		return false
	active = true
	cut_through = true
	keep_mode = KEEP_BOTH
	live_angle_deg = -1.0
	_plugin = plugin
	_root = root
	points.clear()
	_hover_snap = {}
	_rmb_pressed = false
	_rmb_dragged = false
	_lmb_pressed = false
	_lmb_drag_instant = false
	_dragging_pt_idx = -1
	_hover_handle_idx = -1
	_ensure_preview_node(root)
	if camera != null:
		_hover_snap = _compute_snap(root, camera, mouse_pos, false)
	_redraw_preview(camera)
	_request_overlay_redraw(plugin)
	if plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()
	return true


func cancel(plugin: Object = null) -> void:
	var was_active := active
	active = false
	points.clear()
	_hover_snap = {}
	live_angle_deg = -1.0
	_rmb_pressed = false
	_rmb_dragged = false
	_lmb_pressed = false
	_lmb_drag_instant = false
	_dragging_pt_idx = -1
	_hover_handle_idx = -1
	var notify_plugin: Object = plugin if plugin != null else _plugin
	_plugin = null
	_root = null
	if _preview_mi and is_instance_valid(_preview_mi):
		if _preview_mi.get_parent():
			_preview_mi.get_parent().remove_child(_preview_mi)
		_preview_mi.free()
	_preview_mi = null
	_preview_mesh = null
	if _fill_mi and is_instance_valid(_fill_mi):
		if _fill_mi.get_parent():
			_fill_mi.get_parent().remove_child(_fill_mi)
		_fill_mi.free()
	_fill_mi = null
	_fill_mesh = null
	if _target_tint_mi and is_instance_valid(_target_tint_mi):
		if _target_tint_mi.get_parent():
			_target_tint_mi.get_parent().remove_child(_target_tint_mi)
		_target_tint_mi.free()
	_target_tint_mi = null
	_target_tint_mesh = null
	_last_target_tint_key = ""
	_pulse_polys.clear()
	_request_overlay_redraw(notify_plugin)
	if was_active and notify_plugin and notify_plugin.has_method("_update_hud_context"):
		notify_plugin._update_hud_context()


func undo_last_point(plugin: Object = null) -> void:
	if points.is_empty():
		return
	points.pop_back()
	_lmb_pressed = false
	_lmb_drag_instant = false
	_dragging_pt_idx = -1
	live_angle_deg = -1.0
	_redraw_preview(plugin.get("last_3d_camera") if plugin != null else null)
	_request_overlay_redraw(plugin)
	if plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


func _pick_placed_handle(camera: Camera3D, mouse_pos: Vector2) -> int:
	if camera == null or points.is_empty():
		return -1
	var best_idx := -1
	var best_d := HANDLE_PICK_PX
	for i in range(points.size()):
		var wp: Vector3 = points[i]["world"]
		if camera.is_position_behind(wp):
			continue
		var d := mouse_pos.distance_to(camera.unproject_position(wp))
		if d <= best_d:
			best_d = d
			best_idx = i
	return best_idx


func handle_input(
	plugin: Object, event: InputEvent, root: Node3D, camera: Camera3D, mouse_pos: Vector2
) -> int:
	if not active:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	_plugin = plugin
	_root = root

	# Allow wheel zoom, MMB pan, and side mouse buttons freely while keeping 2D overlay synced to camera.
	if event is InputEventMouseButton:
		var mb_nav := event as InputEventMouseButton
		if mb_nav.button_index in [
			MOUSE_BUTTON_WHEEL_UP,
			MOUSE_BUTTON_WHEEL_DOWN,
			MOUSE_BUTTON_WHEEL_LEFT,
			MOUSE_BUTTON_WHEEL_RIGHT,
			MOUSE_BUTTON_MIDDLE,
			MOUSE_BUTTON_XBUTTON1,
			MOUSE_BUTTON_XBUTTON2,
		]:
			_request_overlay_redraw(plugin)
			return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventMouseMotion and ((event as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_MIDDLE) != 0:
		_request_overlay_redraw(plugin)
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	# Allow RMB drag camera orbit; short RMB click clears points or exits cut mode.
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
		var rmb := event as InputEventMouseButton
		if rmb.pressed:
			_rmb_pressed = true
			_rmb_dragged = false
			_rmb_press_pos = mouse_pos
			_request_overlay_redraw(plugin)
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		var was_drag := _rmb_dragged
		_rmb_pressed = false
		_rmb_dragged = false
		if not was_drag:
			if not points.is_empty():
				_clear_active_path()
				_redraw_preview(camera)
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
			elif plugin and plugin.has_method("exit_cut_mode"):
				plugin.exit_cut_mode(root, true)
			else:
				cancel(plugin)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		_request_overlay_redraw(plugin)
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	if event is InputEventMouseMotion and _rmb_pressed:
		if mouse_pos.distance_to(_rmb_press_pos) > RMB_DRAG_PX:
			_rmb_dragged = true
		_request_overlay_redraw(plugin)
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	if event is InputEventKey:
		var kev := event as InputEventKey
		if kev.pressed and not kev.echo:
			# Ctrl+Z undoes placed point first; when empty, pass through to editor Undo.
			if kev.ctrl_pressed and kev.keycode == KEY_Z:
				if not points.is_empty():
					undo_last_point(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				return EditorPlugin.AFTER_GUI_INPUT_PASS
			if kev.keycode == KEY_ESCAPE:
				if not points.is_empty():
					_clear_active_path()
					_redraw_preview(camera)
					if plugin and plugin.has_method("_update_hud_context"):
						plugin._update_hud_context()
				elif plugin and plugin.has_method("exit_cut_mode"):
					plugin.exit_cut_mode(root, true)
				else:
					cancel(plugin)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if kev.keycode == KEY_ENTER or kev.keycode == KEY_KP_ENTER or kev.keycode == KEY_SPACE:
				commit(plugin, root, camera)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if kev.keycode == KEY_TAB:
				keep_mode = (keep_mode + 1) % KEEP_OPTIONS.size()
				_redraw_preview(camera)
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if kev.keycode == KEY_BACKSPACE:
				if not points.is_empty():
					undo_last_point(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				return EditorPlugin.AFTER_GUI_INPUT_PASS
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return EditorPlugin.AFTER_GUI_INPUT_PASS

		if mb.pressed:
			# Allow dragging placed endpoint handles first.
			if camera != null and not points.is_empty():
				var h_idx := _pick_placed_handle(camera, mouse_pos)
				if h_idx >= 0:
					_dragging_pt_idx = h_idx
					_hover_handle_idx = h_idx
					_request_overlay_redraw(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP

			var anchor_override: Variant = null
			if points.size() == 1:
				anchor_override = points[0]["world"]
			if camera != null:
				_hover_snap = _compute_snap(
					root, camera, mouse_pos, mb.ctrl_pressed, mb.alt_pressed, mb.shift_pressed, anchor_override
				)
			if not _hover_snap.is_empty():
				var target_bid := str(_hover_snap.get("brush_id", ""))
				if target_bid != "":
					var target_brush: DraftBrushType = root.find_brush_by_id(target_bid) as DraftBrushType
					var vs = root.get("vertex_system")
					if target_brush != null and vs != null and vs.has_method("brush_has_blend_paint") and vs.brush_has_blend_paint(target_brush):
						if plugin != null and plugin.get("dock"):
							plugin.dock.show_toast(
								HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"),
								1
							)
						return EditorPlugin.AFTER_GUI_INPUT_STOP

				# Clicking again after 2 points starts a brand new cut cleanly.
				if points.size() >= 2:
					points.clear()
					live_angle_deg = -1.0
					if plugin != null and plugin.get("dock"):
						var now_h := Time.get_ticks_msec()
						if now_h - _last_third_pt_hint_ms >= THIRD_PT_HINT_COOLDOWN_MS:
							_last_third_pt_hint_ms = now_h
							plugin.dock.show_toast(
								HFTranslationType.t("Through cut uses 2 points: drag to cut immediately, or click 2 points + Enter to confirm"),
								0
							)
					if camera != null:
						_hover_snap = _compute_snap(root, camera, mouse_pos, mb.ctrl_pressed, mb.alt_pressed, mb.shift_pressed, null)
				if not points.is_empty():
					var last_w: Vector3 = points[points.size() - 1]["world"]
					var new_w: Vector3 = _hover_snap["world"]
					if last_w.distance_to(new_w) < 0.01:
						if plugin != null and plugin.get("dock"):
							plugin.dock.show_toast(HFTranslationType.t("Knife points are too close"), 1)
						return EditorPlugin.AFTER_GUI_INPUT_STOP
				points.append(_hover_snap.duplicate())
				if points.size() == 1:
					_lmb_pressed = true
					_lmb_press_pos = mouse_pos
					_lmb_drag_instant = false
				_redraw_preview(camera)
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
			return EditorPlugin.AFTER_GUI_INPUT_STOP

		# LMB Release: finish handle drag OR execute drag-and-release instant cut.
		if _dragging_pt_idx >= 0:
			_dragging_pt_idx = -1
			_redraw_preview(camera)
			if plugin and plugin.has_method("_update_hud_context"):
				plugin._update_hud_context()
			return EditorPlugin.AFTER_GUI_INPUT_STOP

		if _lmb_pressed:
			var was_instant := _lmb_drag_instant
			_lmb_pressed = false
			_lmb_drag_instant = false
			if was_instant and points.size() == 1:
				if camera != null:
					_hover_snap = _compute_snap(
						root, camera, mouse_pos, mb.ctrl_pressed, mb.alt_pressed, mb.shift_pressed, points[0]["world"]
					)
				if not _hover_snap.is_empty():
					var p0_w: Vector3 = points[0]["world"]
					var p1_w: Vector3 = _hover_snap["world"]
					if p0_w.distance_to(p1_w) >= 0.01:
						points.append(_hover_snap.duplicate())
						commit(plugin, root, camera)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging_pt_idx < 0 and not _lmb_pressed and _is_pos_over_hud(plugin, mouse_pos):
			if not _hover_snap.is_empty():
				_hover_snap = {}
				_redraw_preview(camera)
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		if _dragging_pt_idx >= 0 and _dragging_pt_idx < points.size():
			var anchor_pt: Variant = null
			if points.size() == 2:
				anchor_pt = points[1 - _dragging_pt_idx]["world"]
			if camera != null:
				var dragged := _compute_snap(
					root, camera, mouse_pos, mm.ctrl_pressed, mm.alt_pressed, mm.shift_pressed, anchor_pt
				)
				if not dragged.is_empty():
					points[_dragging_pt_idx] = dragged.duplicate()
					_hover_snap = dragged
			_redraw_preview(camera)
			if plugin != null and plugin.get("_context_toolbar") != null and plugin._context_toolbar.has_method("update_knife_live_angle"):
				plugin._context_toolbar.update_knife_live_angle(live_angle_deg)
			return EditorPlugin.AFTER_GUI_INPUT_STOP

		if _lmb_pressed and points.size() == 1:
			if mouse_pos.distance_to(_lmb_press_pos) >= DRAG_CUT_PX:
				_lmb_drag_instant = true

		_hover_handle_idx = _pick_placed_handle(camera, mouse_pos) if not _lmb_pressed else -1
		var anchor_m: Variant = points[0]["world"] if points.size() == 1 else null
		if camera != null:
			_hover_snap = _compute_snap(
				root, camera, mouse_pos, mm.ctrl_pressed, mm.alt_pressed, mm.shift_pressed, anchor_m
			)
		_redraw_preview(camera)
		if plugin != null and plugin.get("_context_toolbar") != null and plugin._context_toolbar.has_method("update_knife_live_angle"):
			plugin._context_toolbar.update_knife_live_angle(live_angle_deg)
		return EditorPlugin.AFTER_GUI_INPUT_STOP

	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _clear_active_path() -> void:
	points.clear()
	_lmb_pressed = false
	_lmb_drag_instant = false
	_dragging_pt_idx = -1
	_hover_handle_idx = -1
	live_angle_deg = -1.0


func _get_preselected_target_ids(root: Node3D) -> Array[String]:
	var out: Array[String] = []
	if _plugin != null and _plugin.has_method("get_cut_target_brush_ids"):
		var raw: Array = _plugin.get_cut_target_brush_ids()
		for r in raw:
			var s := str(r)
			if s != "" and root != null and root.has_method("find_brush_by_id"):
				var b = root.find_brush_by_id(s)
				if b is DraftBrushType and is_instance_valid(b):
					out.append(s)
	return out


func _compute_snap(
	root: Node3D,
	camera: Camera3D,
	mouse_pos: Vector2,
	force_midpoint: bool = false,
	free_snap: bool = false,
	shift_angle_lock: bool = false,
	angle_anchor_override: Variant = null
) -> Dictionary:
	if root == null:
		live_angle_deg = -1.0
		return {}

	var snap_val := float(root.get("grid_snap")) if "grid_snap" in root else 0.0
	var hit: Dictionary = {}
	if root.has_method("pick_face"):
		hit = root.pick_face(camera, mouse_pos)
	if hit.is_empty():
		if camera != null:
			var ref_plane := Plane(Vector3.UP, 0.0)
			if not points.is_empty():
				var p0: Vector3 = points[0]["world"]
				var ref_n: Vector3 = points[0].get("face_normal", Vector3.ZERO)
				if ref_n.length_squared() > 0.5:
					ref_plane = Plane(ref_n.normalized(), ref_n.normalized().dot(p0))
				else:
					var view_axis := _dominant_axis(-camera.global_transform.basis.z)
					ref_plane = Plane(view_axis, view_axis.dot(p0))
			var ray_o := camera.project_ray_origin(mouse_pos)
			var ray_d := camera.project_ray_normal(mouse_pos)
			var ip: Variant = ref_plane.intersects_ray(ray_o, ray_d)
			if ip is Vector3:
				var pt: Vector3 = ip
				if not free_snap and snap_val > 0.0:
					pt = ref_plane.project(Vector3(snappedf(pt.x, snap_val), snappedf(pt.y, snap_val), snappedf(pt.z, snap_val)))
				var ang_res := _apply_angle_snap(
					pt, ref_plane, "grid", free_snap, shift_angle_lock, angle_anchor_override
				)
				pt = ang_res["world"]
				live_angle_deg = float(ang_res["angle_deg"])
				return {
					"world": pt,
					"local": pt,
					"brush_id": "",
					"face_idx": -1,
					"snap_kind": "grid",
					"face_normal": ref_plane.normal,
				}
		live_angle_deg = -1.0
		return {}

	var brush := hit.get("brush") as DraftBrushType
	var face_idx := int(hit.get("face_idx", -1))
	var hit_world: Vector3 = hit.get("position", Vector3.ZERO)
	if brush == null or not is_instance_valid(brush) or face_idx < 0 or face_idx >= brush.faces.size():
		live_angle_deg = -1.0
		return {}
	var face: FaceDataType = brush.faces[face_idx]
	if face == null:
		live_angle_deg = -1.0
		return {}
	face.ensure_geometry()
	var xf: Transform3D = brush.global_transform if brush.is_inside_tree() else brush.transform
	var inv_xf := xf.affine_inverse()
	var cnt := face.local_verts.size()
	var world_normal := (xf.basis * face.normal).normalized()
	var face_plane := Plane(world_normal, xf * face.local_verts[0]) if cnt >= 3 else Plane(Vector3.UP, 0.0)

	var best_world := hit_world
	var best_kind := "face"

	if not free_snap:
		if force_midpoint and cnt >= 2:
			var best_d := INF
			for i in range(cnt):
				var mid_w: Vector3 = xf * (face.local_verts[i].lerp(face.local_verts[(i + 1) % cnt], 0.5))
				if camera != null and camera.is_position_behind(mid_w):
					continue
				var d := mouse_pos.distance_to(camera.unproject_position(mid_w)) if camera != null else INF
				if d < best_d:
					best_d = d
					best_world = mid_w
					best_kind = "midpoint"
		else:
			# 1. Vertex snap
			var best_v_d := VERTEX_SNAP_PX
			if camera != null:
				for v in face.local_verts:
					var wp: Vector3 = xf * v
					if camera.is_position_behind(wp):
						continue
					var d := mouse_pos.distance_to(camera.unproject_position(wp))
					if d <= best_v_d:
						best_v_d = d
						best_world = wp
						best_kind = "vertex"
			# 2. Edge midpoint snap
			if best_kind == "face" and camera != null:
				var best_m_d := MIDPOINT_SNAP_PX
				for i in range(cnt):
					var mp: Vector3 = xf * (face.local_verts[i].lerp(face.local_verts[(i + 1) % cnt], 0.5))
					if camera.is_position_behind(mp):
						continue
					var d := mouse_pos.distance_to(camera.unproject_position(mp))
					if d <= best_m_d:
						best_m_d = d
						best_world = mp
						best_kind = "midpoint"
			# 3. Edge segment snap (3D closest point along ray for perspective accuracy)
			if best_kind == "face" and camera != null:
				var ray_o := camera.project_ray_origin(mouse_pos)
				var ray_d := camera.project_ray_normal(mouse_pos)
				var best_e_d := EDGE_SNAP_PX
				for i in range(cnt):
					var wa: Vector3 = xf * face.local_verts[i]
					var wb: Vector3 = xf * face.local_verts[(i + 1) % cnt]
					if camera.is_position_behind(wa) and camera.is_position_behind(wb):
						continue
					var sa := camera.unproject_position(wa)
					var sb := camera.unproject_position(wb)
					var cp := Geometry2D.get_closest_point_to_segment(mouse_pos, sa, sb)
					var d := mouse_pos.distance_to(cp)
					if d <= best_e_d:
						best_e_d = d
						best_world = _closest_point_on_segment_to_ray(wa, wb, ray_o, ray_d)
						best_kind = "edge"
			# 4. Face interior Grid Snap (anti-skew guardrail). Skip when an anchor
			# is placed and angle snap is active so coarse grid steps do not fight
			# smooth angular glide.
			var angle_active := (angle_snap_deg > 0 or shift_angle_lock) and (
				angle_anchor_override is Vector3 or points.size() == 1
			)
			if best_kind == "face" and snap_val > 0.0 and not angle_active:
				var snapped_w := Vector3(
					snappedf(best_world.x, snap_val),
					snappedf(best_world.y, snap_val),
					snappedf(best_world.z, snap_val),
				)
				best_world = face_plane.project(snapped_w)

	var ang_res := _apply_angle_snap(
		best_world, face_plane, best_kind, free_snap, shift_angle_lock, angle_anchor_override
	)
	best_world = ang_res["world"]
	live_angle_deg = float(ang_res["angle_deg"])

	return {
		"world": best_world,
		"local": inv_xf * best_world,
		"brush_id": str(brush.brush_id),
		"face_idx": face_idx,
		"snap_kind": best_kind,
		"face_normal": world_normal,
	}


func _apply_angle_snap(
	pt: Vector3,
	plane: Plane,
	snap_kind: String,
	free_snap: bool,
	shift_angle_lock: bool,
	angle_anchor_override: Variant
) -> Dictionary:
	var anchor: Variant = null
	if angle_anchor_override is Vector3:
		anchor = angle_anchor_override
	elif points.size() == 1:
		anchor = points[0]["world"]
	if not (anchor is Vector3):
		return {"world": pt, "angle_deg": -1.0}

	var anchor_pos: Vector3 = anchor
	var n := plane.normal.normalized()
	if n.length_squared() < 0.5:
		return {"world": pt, "angle_deg": -1.0}
	var basis_ref := Vector3.RIGHT
	if absf(n.dot(basis_ref)) > 0.9:
		basis_ref = Vector3.BACK
	if absf(n.dot(basis_ref)) > 0.9:
		basis_ref = Vector3.UP
	var u := (basis_ref - n * n.dot(basis_ref)).normalized()
	var v := n.cross(u).normalized()

	var delta := pt - anchor_pos
	var du := delta.dot(u)
	var dv := delta.dot(v)
	var seg_len := sqrt(du * du + dv * dv)
	if seg_len <= 0.005:
		return {"world": pt, "angle_deg": -1.0}

	var raw_deg := rad_to_deg(atan2(dv, du))
	var eff_step := 0.0 if free_snap else (45.0 if shift_angle_lock else float(angle_snap_deg))
	var should_snap := eff_step > 0.0 and (shift_angle_lock or snap_kind in ["face", "grid", "edge"])
	if should_snap:
		var snapped_deg := snappedf(raw_deg, eff_step)
		var rad := deg_to_rad(snapped_deg)
		var dir_w := u * cos(rad) + v * sin(rad)
		var out_pt := plane.project(anchor_pos + dir_w * seg_len)
		return {"world": out_pt, "angle_deg": fposmod(snapped_deg, 180.0)}
	return {"world": pt, "angle_deg": fposmod(raw_deg, 180.0)}


static func _dominant_axis(dir: Vector3) -> Vector3:
	var a := dir.abs()
	if a.x >= a.y and a.x >= a.z:
		return Vector3.RIGHT
	if a.y >= a.z:
		return Vector3.UP
	return Vector3.BACK


static func _closest_point_on_segment_to_ray(
	seg_a: Vector3, seg_b: Vector3, ray_o: Vector3, ray_d: Vector3
) -> Vector3:
	var u := seg_b - seg_a
	var a := u.dot(u)
	if a < 0.000001:
		return seg_a
	var v := ray_d.normalized()
	var w := seg_a - ray_o
	var b := u.dot(v)
	var d := u.dot(w)
	var e := v.dot(w)
	var denom := a - b * b
	var t := 0.5
	if absf(denom) > 0.000001:
		t = clampf((b * e - d) / denom, 0.0, 1.0)
	return seg_a + u * t


## Compute a strictly orthogonal 2-point cutting Plane for Through cuts.
## Always uses the clicked face normal (or nearest cardinal world axis), NEVER
## the tilted perspective camera forward ray.
static func compute_through_plane(
	world_pts: Array, camera: Camera3D = null, fallback_face_normal: Vector3 = Vector3.ZERO
) -> Variant:
	if world_pts.size() < 2:
		return null
	var p_a: Vector3 = world_pts[0]
	var p_b: Vector3 = world_pts[world_pts.size() - 1]
	var cut_dir := p_b - p_a
	if cut_dir.length() < 0.01:
		return null
	var normal := Vector3.ZERO
	if fallback_face_normal.length_squared() > 0.5:
		normal = cut_dir.cross(fallback_face_normal.normalized())
	if normal.length_squared() < 0.0001 and camera != null and is_instance_valid(camera):
		var dom_axis := _dominant_axis(-camera.global_transform.basis.z)
		normal = cut_dir.cross(dom_axis)
	if normal.length_squared() < 0.0001:
		normal = cut_dir.cross(Vector3.UP)
	if normal.length_squared() < 0.0001:
		normal = cut_dir.cross(Vector3.RIGHT)
	if normal.length_squared() < 0.0001:
		normal = cut_dir.cross(Vector3.BACK)
	if normal.length_squared() < 0.0001:
		return null
	return Plane(normal.normalized(), p_a)


func _resolve_through_target_ids(root: Node3D, clicked_ids: Array, plane: Plane, p_a: Vector3, p_b: Vector3) -> Array[String]:
	var target_ids: Array[String] = []
	var seen := {}
	var vs = root.get("vertex_system")
	var preselected := _get_preselected_target_ids(root)
	var click_hits_preselected := clicked_ids.is_empty()
	if not preselected.is_empty() and not clicked_ids.is_empty():
		for cid in clicked_ids:
			if preselected.has(str(cid)):
				click_hits_preselected = true
				break

	# Priority 1: Pre-selected multi/single brush(es), unless user deliberately clicked a different brush.
	if not preselected.is_empty() and click_hits_preselected:
		for pid in preselected:
			var db := root.find_brush_by_id(pid) as DraftBrushType
			if db == null or not is_instance_valid(db) or not db.visible:
				continue
			if vs != null and vs.has_method("brush_has_blend_paint") and vs.brush_has_blend_paint(db):
				continue
			if not seen.has(pid):
				seen[pid] = true
				target_ids.append(pid)

	# Priority 2: Brushes explicitly clicked on (enables unlimited repeat cuts on new brushes).
	for cid in clicked_ids:
		var s_cid := str(cid)
		if s_cid == "" or seen.has(s_cid):
			continue
		var db := root.find_brush_by_id(s_cid) as DraftBrushType
		if db == null or not is_instance_valid(db) or not db.visible:
			continue
		if vs != null and vs.has_method("brush_has_blend_paint") and vs.brush_has_blend_paint(db):
			continue
		if target_ids.is_empty() or not click_hits_preselected or allow_cross_brush:
			seen[s_cid] = true
			target_ids.append(s_cid)

	# Priority 3: When Cross-Brush is ON (or user dragged across empty space with no target), sweep span.
	if (allow_cross_brush or target_ids.is_empty()) and root.has_method("get_all_draft_brushes"):
		for b in root.get_all_draft_brushes():
			var db := b as DraftBrushType
			if db == null or not is_instance_valid(db) or not db.visible:
				continue
			if db.operation != CSGShape3D.OPERATION_UNION:
				continue
			if vs != null and vs.has_method("brush_has_blend_paint") and vs.brush_has_blend_paint(db):
				continue
			var s_id := str(db.brush_id)
			if seen.has(s_id):
				continue
			if _plane_intersects_brush_near_span(db, plane, p_a, p_b):
				seen[s_id] = true
				target_ids.append(s_id)
	return target_ids


func commit(plugin: Object, root: Node3D, camera: Camera3D = null) -> bool:
	if root == null or points.size() < 2:
		if plugin != null and plugin.get("dock"):
			plugin.dock.show_toast(HFTranslationType.t("Knife: place at least 2 points"), 1)
		return false

	_plugin = plugin
	_root = root
	var world_pts: Array[Vector3] = []
	var clicked_ids: Array = []
	for p in points:
		var pb := str(p.get("brush_id", ""))
		if pb != "" and not clicked_ids.has(pb):
			clicked_ids.append(pb)
		world_pts.append(p["world"])

	var before: Dictionary = HFUndoHelperType.capture_scope_or_state(root, [])["state"]
	var fallback_fn: Vector3 = points[0].get("face_normal", Vector3.ZERO)
	var plane_var: Variant = compute_through_plane(world_pts, camera, fallback_fn)
	if not (plane_var is Plane):
		if plugin != null and plugin.get("dock"):
			plugin.dock.show_toast(HFTranslationType.t("Knife points are too close"), 1)
		return false
	var plane: Plane = plane_var
	var target_ids := _resolve_through_target_ids(root, clicked_ids, plane, world_pts[0], world_pts[world_pts.size() - 1])
	if target_ids.is_empty():
		if plugin != null and plugin.get("dock"):
			plugin.dock.show_toast(HFTranslationType.t("Knife cut missed brush"), 1)
		return false

	var cut_pulses: Array = []
	var now_pulse_ms := Time.get_ticks_msec()
	for tid_p in target_ids:
		var db_p := root.find_brush_by_id(tid_p) as DraftBrushType
		if db_p == null or not is_instance_valid(db_p):
			continue
		var xf_p: Transform3D = db_p.global_transform
		var geo_p := compute_preview_geometry(db_p.get_faces(), xf_p.affine_inverse() * plane, keep_mode)
		for cp in geo_p["cap_polys"]:
			var wpoly := PackedVector3Array()
			for lv_p in cp:
				wpoly.append(xf_p * lv_p)
			cut_pulses.append({"verts": wpoly, "expire_ms": now_pulse_ms + CUT_PULSE_MS})

	var splits := int(root.clip_brushes_keeping(target_ids, plane, keep_mode, -1))
	if splits > 0:
		_pulse_polys.append_array(cut_pulses)
		_schedule_pulse_clear(plugin, camera)
		if not before.is_empty() and plugin != null and plugin.has_method("_get_undo_redo"):
			HFUndoHelperType.commit_completed_if_changed(
				plugin._get_undo_redo(), root, "Knife Cut Through", before, Callable(plugin, "_record_history")
			)
		# Leave both split halves unselected and unlocked so the next cut can hit any brush immediately.
		if plugin != null and plugin.has_method("mark_cut_split_performed"):
			plugin.mark_cut_split_performed()
		if plugin != null and plugin.has_method("set_cut_target_brush_ids"):
			plugin.set_cut_target_brush_ids([])
		_clear_active_path()
		_redraw_preview(camera)
		if plugin and plugin.has_method("_update_hud_context"):
			plugin._update_hud_context()
		if plugin != null and plugin.get("dock"):
			plugin.dock.show_toast(
				HFTranslationType.t("Knife cut through: {n} brush(es) split").format({"n": splits}),
				0
			)
		return true

	if plugin != null and plugin.get("dock"):
		plugin.dock.show_toast(HFTranslationType.t("Knife cut missed brush"), 1)
	return false


static func _plane_intersects_brush_near_span(
	brush: DraftBrushType, plane: Plane, p_a: Vector3, p_b: Vector3
) -> bool:
	var xf: Transform3D = brush.global_transform if brush.is_inside_tree() else brush.transform
	var center := xf.origin
	var radius := brush.size.length() * 0.5 + 0.5
	var seg_ab := p_b - p_a
	var t := clampf((center - p_a).dot(seg_ab) / maxf(0.0001, seg_ab.length_squared()), 0.0, 1.0)
	var closest := p_a + seg_ab * t
	if center.distance_to(closest) > radius + seg_ab.length() * 0.5:
		return false
	var has_pos := false
	var has_neg := false
	for f in brush.faces:
		if f == null:
			continue
		for lv in f.local_verts:
			var dist := plane.distance_to(xf * lv)
			if dist > 0.01:
				has_pos = true
			elif dist < -0.01:
				has_neg = true
			if has_pos and has_neg:
				return true
	return false


func get_hud_status() -> String:
	if not active:
		return ""
	var mode_txt := HFTranslationType.t("Through")
	if allow_cross_brush:
		mode_txt += "+" + HFTranslationType.t("Cross")
	var ang_txt := (" | %.0f°" % live_angle_deg) if live_angle_deg >= 0.0 else ""
	return HFTranslationType.t("Cut [{mode}] | Pts: {n} | Keep: {keep}{ang} | Drag: Instant Cut | 2-Click+Enter: Confirm | Tab: Keep | RMB/Esc: Cancel").format(
		{"mode": mode_txt, "n": points.size(), "keep": HFTranslationType.t(KEEP_OPTIONS[keep_mode]), "ang": ang_txt}
	)


static func _is_pos_over_hud(plugin: Object, mouse_pos: Vector2) -> bool:
	if plugin == null:
		return false
	for prop in ["_context_toolbar", "_viewport_corner_bar", "_build_left_rail"]:
		var ctrl = plugin.get(prop)
		if ctrl is Control and is_instance_valid(ctrl) and ctrl.visible:
			if (ctrl as Control).get_rect().grow(2.0).has_point(mouse_pos):
				return true
	return false


## Compute local-space cap polygons and discarded-half face polygons for a Through cut.
static func compute_preview_geometry(faces: Array, local_plane: Plane, keep_val: int) -> Dictionary:
	var halves: Dictionary = HFConvexClipType.split(faces, local_plane)
	var front_faces: Array = halves.get("front", [])
	var back_faces: Array = halves.get("back", [])
	var origins_map: Dictionary = halves.get("origins", {})
	var cap_polys: Array = []
	var discarded_polys: Array = []
	if front_faces.is_empty() or back_faces.is_empty():
		return {"front": front_faces, "back": back_faces, "origins": origins_map, "cap_polys": cap_polys, "discarded_polys": discarded_polys}
	for f in front_faces:
		var lv: PackedVector3Array = f.local_verts
		if lv.size() < 3:
			continue
		if not origins_map.has(f):
			cap_polys.append(lv)
		elif keep_val == KEEP_BACK:
			var fn: Vector3 = f.normal if f.normal.length_squared() > 0.0001 else Vector3.UP
			var shifted := PackedVector3Array()
			for v in lv:
				shifted.append(v + fn * 0.0025)
			discarded_polys.append(shifted)
	if keep_val == KEEP_FRONT:
		for f in back_faces:
			var lv_b: PackedVector3Array = f.local_verts
			if lv_b.size() < 3 or not origins_map.has(f):
				continue
			var fn_b: Vector3 = f.normal if f.normal.length_squared() > 0.0001 else Vector3.UP
			var shifted_b := PackedVector3Array()
			for v in lv_b:
				shifted_b.append(v + fn_b * 0.0025)
			discarded_polys.append(shifted_b)
	return {
		"front": front_faces,
		"back": back_faces,
		"origins": origins_map,
		"cap_polys": cap_polys,
		"discarded_polys": discarded_polys,
	}


func _schedule_pulse_clear(plugin: Object, camera: Camera3D) -> void:
	var host = plugin.get("_viewport_overlay_host") if plugin != null else null
	if host is Node and is_instance_valid(host) and (host as Node).is_inside_tree():
		var tw := (host as Node).create_tween()
		tw.tween_interval(float(CUT_PULSE_MS) / 1000.0 + 0.05)
		tw.tween_callback(_on_pulse_timer_tick.bind(camera))


func _on_pulse_timer_tick(camera: Camera3D) -> void:
	var now_ms := Time.get_ticks_msec()
	var kept: Array = []
	for p in _pulse_polys:
		if int(p["expire_ms"]) > now_ms:
			kept.append(p)
	_pulse_polys = kept
	_redraw_preview(camera)


func _add_fill_poly(mesh: ImmediateMesh, xf: Transform3D, verts: PackedVector3Array, col: Color) -> void:
	if verts.size() < 3:
		return
	var v0 := xf * verts[0]
	for i in range(1, verts.size() - 1):
		mesh.surface_set_color(col)
		mesh.surface_add_vertex(v0)
		mesh.surface_set_color(col)
		mesh.surface_add_vertex(xf * verts[i])
		mesh.surface_set_color(col)
		mesh.surface_add_vertex(xf * verts[i + 1])


func _ensure_preview_node(root: Node3D) -> void:
	if _preview_mi == null or not is_instance_valid(_preview_mi):
		_preview_mesh = ImmediateMesh.new()
		_preview_mat = StandardMaterial3D.new()
		_preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_preview_mat.vertex_color_use_as_albedo = true
		_preview_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_preview_mat.no_depth_test = true
		_preview_mat.render_priority = 12
		_preview_mi = MeshInstance3D.new()
		_preview_mi.name = "HFKnifePreview"
		_preview_mi.mesh = _preview_mesh
		_preview_mi.material_override = _preview_mat
		_preview_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(_preview_mi)
	if _fill_mi == null or not is_instance_valid(_fill_mi):
		_fill_mesh = ImmediateMesh.new()
		_fill_mat = StandardMaterial3D.new()
		_fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_fill_mat.vertex_color_use_as_albedo = true
		_fill_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_fill_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_fill_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_fill_mat.no_depth_test = true
		_fill_mat.render_priority = 11
		_fill_mi = MeshInstance3D.new()
		_fill_mi.name = "HFKnifePreviewFill"
		_fill_mi.mesh = _fill_mesh
		_fill_mi.material_override = _fill_mat
		_fill_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(_fill_mi)
	if _target_tint_mi == null or not is_instance_valid(_target_tint_mi):
		_target_tint_mesh = ImmediateMesh.new()
		_target_tint_mat = StandardMaterial3D.new()
		_target_tint_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_target_tint_mat.vertex_color_use_as_albedo = true
		_target_tint_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_target_tint_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		_target_tint_mat.no_depth_test = false
		_target_tint_mat.cull_mode = BaseMaterial3D.CULL_BACK
		_target_tint_mat.render_priority = 6
		_target_tint_mi = MeshInstance3D.new()
		_target_tint_mi.name = "HFKnifeTargetTint"
		_target_tint_mi.mesh = _target_tint_mesh
		_target_tint_mi.material_override = _target_tint_mat
		_target_tint_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_last_target_tint_key = ""
		root.add_child(_target_tint_mi)


func _draw_line(a: Vector3, b: Vector3, col: Color) -> void:
	if _preview_line_count == 0:
		_preview_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	_preview_mesh.surface_set_color(col)
	_preview_mesh.surface_add_vertex(a)
	_preview_mesh.surface_set_color(col)
	_preview_mesh.surface_add_vertex(b)
	_preview_line_count += 1


func _update_target_tint(pre_ids: Array) -> void:
	if _target_tint_mesh == null or _root == null:
		return
	var ids: Array[String] = []
	if not pre_ids.is_empty():
		for pid in pre_ids:
			ids.append(str(pid))
	elif not _hover_snap.is_empty():
		var hbid := str(_hover_snap.get("brush_id", ""))
		if hbid != "":
			ids.append(hbid)
	ids.sort()
	var new_key := "T|" + ",".join(ids)
	if new_key == _last_target_tint_key:
		return
	_last_target_tint_key = new_key
	_target_tint_mesh.clear_surfaces()
	var draw_entries: Array = []
	var tint_col := Color(0.24, 0.85, 1.0, 0.12)
	for tid in ids:
		var db := _root.find_brush_by_id(tid) as DraftBrushType
		if db == null or not is_instance_valid(db):
			continue
		var xf: Transform3D = db.global_transform
		for f in db.faces:
			if f == null or f.local_verts.size() < 3:
				continue
			f.ensure_geometry()
			var fn := f.normal.normalized()
			var shifted := PackedVector3Array()
			for v in f.local_verts:
				shifted.append(v + fn * 0.004)
			draw_entries.append([xf, shifted, tint_col])
	if not draw_entries.is_empty():
		_target_tint_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for entry in draw_entries:
			_add_fill_poly(_target_tint_mesh, entry[0], entry[1], entry[2])
		_target_tint_mesh.surface_end()


func _redraw_preview(camera: Camera3D = null) -> void:
	if _preview_mesh == null:
		_request_overlay_redraw(_plugin)
		return
	var pre_ids := _get_preselected_target_ids(_root) if _root != null else []
	_update_target_tint(pre_ids)
	_preview_mesh.clear_surfaces()
	if _fill_mesh != null:
		_fill_mesh.clear_surfaces()
	var now_ms := Time.get_ticks_msec()
	var active_pulses: Array = []
	for p in _pulse_polys:
		if int(p["expire_ms"]) > now_ms:
			active_pulses.append(p)
	_pulse_polys = active_pulses

	if points.is_empty() and _hover_snap.is_empty() and pre_ids.is_empty() and _pulse_polys.is_empty():
		_request_overlay_redraw(_plugin)
		return

	var fill_tris_cap: Array = []
	var fill_tris_gone: Array = []
	var pulse_tris: Array = []
	_preview_line_count = 0

	# 0. Post-cut 0.6s seam pulse feedback.
	for pulse in _pulse_polys:
		var pv: PackedVector3Array = pulse["verts"]
		var remain := clampf(float(int(pulse["expire_ms"]) - now_ms) / float(CUT_PULSE_MS), 0.0, 1.0)
		var p_col := Color(0.65, 0.96, 1.0, 0.45 * remain)
		var l_col := Color(0.82, 0.98, 1.0, 0.95 * remain)
		pulse_tris.append([pv, p_col])
		for i in range(pv.size()):
			_draw_line(pv[i], pv[(i + 1) % pv.size()], l_col)

	# 1. Subtle outline on pre-selected target brushes so user sees active targets with gizmos hidden.
	if _root != null and not pre_ids.is_empty():
		for pid in pre_ids:
			var db := _root.find_brush_by_id(pid) as DraftBrushType
			if db == null or not is_instance_valid(db):
				continue
			var xf: Transform3D = db.global_transform
			for f in db.faces:
				if f == null:
					continue
				var lv: PackedVector3Array = f.local_verts
				for i in range(lv.size()):
					_draw_line(xf * lv[i], xf * lv[(i + 1) % lv.size()], TARGET_OUTLINE_COL)

	# 2. Live 3D split preview + translucent red discarded half + cyan cross-section cap.
	if _root != null:
		var prev_pts: Array = []
		var clicked_ids: Array = []
		for p in points:
			prev_pts.append(p["world"])
			var pb := str(p.get("brush_id", ""))
			if pb != "" and not clicked_ids.has(pb):
				clicked_ids.append(pb)
		if prev_pts.size() == 1 and not _hover_snap.is_empty():
			prev_pts.append(_hover_snap["world"])
			var hbid := str(_hover_snap.get("brush_id", ""))
			if hbid != "" and not clicked_ids.has(hbid):
				clicked_ids.append(hbid)
		if prev_pts.size() >= 2:
			var fallback_fn: Vector3 = points[0].get("face_normal", Vector3.ZERO) if not points.is_empty() else Vector3.ZERO
			var p_var: Variant = compute_through_plane(prev_pts, camera, fallback_fn)
			if p_var is Plane:
				var pl: Plane = p_var
				var tids := _resolve_through_target_ids(_root, clicked_ids, pl, prev_pts[0], prev_pts[prev_pts.size() - 1])
				for tid in tids:
					var db := _root.find_brush_by_id(tid) as DraftBrushType
					if db == null or not is_instance_valid(db):
						continue
					var xf: Transform3D = db.global_transform
					var geo := compute_preview_geometry(db.get_faces(), xf.affine_inverse() * pl, keep_mode)
					var front_faces: Array = geo["front"]
					var back_faces: Array = geo["back"]
					if front_faces.is_empty() or back_faces.is_empty():
						continue
					var origins_map: Dictionary = geo["origins"]
					for cp in geo["cap_polys"]:
						fill_tris_cap.append([xf, cp])
					for dp in geo["discarded_polys"]:
						fill_tris_gone.append([xf, dp])
					var f_col := KEPT_PREVIEW_COL if keep_mode != KEEP_BACK else GONE_PREVIEW_COL
					var b_col := KEPT_PREVIEW_COL if keep_mode != KEEP_FRONT else GONE_PREVIEW_COL
					for f in front_faces:
						var is_cap := not origins_map.has(f)
						var ec := CAP_SEAM_COL if is_cap else f_col
						var lv: PackedVector3Array = f.local_verts
						for i in range(lv.size()):
							_draw_line(xf * lv[i], xf * lv[(i + 1) % lv.size()], ec)
					for f in back_faces:
						var is_cap := not origins_map.has(f)
						var ec := CAP_SEAM_COL if is_cap else b_col
						var lv: PackedVector3Array = f.local_verts
						for i in range(lv.size()):
							_draw_line(xf * lv[i], xf * lv[(i + 1) % lv.size()], ec)

	if _preview_line_count > 0:
		_preview_mesh.surface_end()

	# Render translucent 3D fills (discarded red half + cyan cap + pulse flash).
	if _fill_mesh != null and (not fill_tris_cap.is_empty() or not fill_tris_gone.is_empty() or not pulse_tris.is_empty()):
		_fill_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for entry in fill_tris_gone:
			_add_fill_poly(_fill_mesh, entry[0], entry[1], GONE_FILL_COL)
		for entry in fill_tris_cap:
			_add_fill_poly(_fill_mesh, entry[0], entry[1], CAP_FILL_COL)
		for entry in pulse_tris:
			_add_fill_poly(_fill_mesh, Transform3D.IDENTITY, entry[0], entry[1])
		_fill_mesh.surface_end()

	# Trigger live screen-space 2D overlay redraw (cut lines, handles, snap reticle).
	_request_overlay_redraw(_plugin)
