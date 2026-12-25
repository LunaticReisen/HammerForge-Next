@tool
class_name HFPluginLoopCutTool
extends RefCounted
## Interactive 3D viewport Loop Cut tool (hover edge preview, wheel cut count, slide offset).
## Stage 1: Hover a brush edge to preview ring cuts; Mouse Wheel sets cut count (1..8).
## Stage 2: Slide cuts along the edge axis; LMB/Enter confirms, RMB centers & confirms immediately.

const DraftBrushType = preload("brush_instance.gd")
const HFUndoHelperType = preload("undo_helper.gd")
const HFTranslationType = preload("hf_translation.gd")

const MIN_CUTS := 1
const MAX_CUTS := 8
const MAX_SLIDE := 0.45

var active: bool = false
var stage: int = 1  # 1 = hover edge & cut count, 2 = slide offset
var cut_count: int = 1
var slide_offset: float = 0.0

var _target_brush: DraftBrushType = null
var _target_brush_id: String = ""
var _edge_p0: Vector3 = Vector3.ZERO
var _edge_p1: Vector3 = Vector3.ZERO
var _cut_axis: Vector3 = Vector3.RIGHT
var _min_proj: float = 0.0
var _max_proj: float = 0.0
var _slide_start_mouse: Vector2 = Vector2.ZERO
var _slide_dir_2d: Vector2 = Vector2.RIGHT
var _slide_span_px: float = 120.0
var _candidates: Array = []

var _preview_mi: MeshInstance3D = null
var _preview_mesh: ImmediateMesh = null
var _preview_mat: StandardMaterial3D = null


func start(
	plugin: Object,
	root: Node3D,
	camera: Camera3D = null,
	mouse_pos: Vector2 = Vector2.ZERO
) -> bool:
	cancel(plugin)
	if root == null:
		return false
	_candidates = []
	if plugin != null and plugin.has_method("_hammerforge_selection_nodes"):
		for n in plugin._hammerforge_selection_nodes(root, true):
			if n is DraftBrushType and is_instance_valid(n) and (n as Node3D).visible:
				_candidates.append(n)
	active = true
	stage = 1
	cut_count = 1
	slide_offset = 0.0
	_target_brush = null
	_target_brush_id = ""
	_ensure_preview_node(root)
	if camera != null:
		_update_hover(root, camera, mouse_pos)
	_redraw_preview()
	if plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()
	return true


func cancel(plugin: Object = null) -> void:
	var was_active := active
	active = false
	stage = 1
	cut_count = 1
	slide_offset = 0.0
	_target_brush = null
	_target_brush_id = ""
	_candidates.clear()
	if _preview_mi and is_instance_valid(_preview_mi):
		if _preview_mi.get_parent():
			_preview_mi.get_parent().remove_child(_preview_mi)
		_preview_mi.free()
	_preview_mi = null
	_preview_mesh = null
	if was_active and plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


func handle_input(
	plugin: Object, event: InputEvent, root: Node3D, camera: Camera3D, mouse_pos: Vector2
) -> int:
	if not active:
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	# Allow MMB camera orbit/pan/zoom freely.
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_MIDDLE:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	if event is InputEventMouseMotion and ((event as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_MIDDLE) != 0:
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	if event is InputEventKey:
		var kev := event as InputEventKey
		if kev.pressed and not kev.echo:
			if kev.ctrl_pressed and (kev.keycode == KEY_Z or kev.keycode == KEY_Y):
				cancel(plugin)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if kev.keycode == KEY_ESCAPE:
				cancel(plugin)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if kev.keycode == KEY_ENTER or kev.keycode == KEY_KP_ENTER:
				if _target_brush != null:
					commit(plugin, root)
				else:
					cancel(plugin)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if kev.keycode == KEY_C:
				slide_offset = 0.0
				_redraw_preview()
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_STOP

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP and stage == 1:
				cut_count = clampi(cut_count + 1, MIN_CUTS, MAX_CUTS)
				_redraw_preview()
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and stage == 1:
				cut_count = clampi(cut_count - 1, MIN_CUTS, MAX_CUTS)
				_redraw_preview()
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				if stage == 2:
					# Centered cut shortcut.
					slide_offset = 0.0
					commit(plugin, root)
				else:
					cancel(plugin)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if stage == 1:
					if _target_brush == null and camera != null:
						_update_hover(root, camera, mouse_pos)
					if _target_brush != null:
						_advance_to_slide(plugin, camera, mouse_pos)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				commit(plugin, root)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_STOP

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if stage == 1:
			if camera != null:
				_update_hover(root, camera, mouse_pos)
		else:
			var delta_px := (mouse_pos - _slide_start_mouse).dot(_slide_dir_2d)
			var raw := delta_px / maxf(40.0, _slide_span_px)
			slide_offset = clampf(raw, -MAX_SLIDE, MAX_SLIDE)
			if not mm.ctrl_pressed and absf(slide_offset) < 0.03:
				slide_offset = 0.0
			_redraw_preview()
		if plugin and plugin.has_method("_update_hud_context"):
			plugin._update_hud_context()
		return EditorPlugin.AFTER_GUI_INPUT_STOP

	return EditorPlugin.AFTER_GUI_INPUT_STOP


func _advance_to_slide(plugin: Object, camera: Camera3D, mouse_pos: Vector2) -> void:
	stage = 2
	slide_offset = 0.0
	_slide_start_mouse = mouse_pos
	if camera != null:
		var sp0 := camera.unproject_position(_edge_p0)
		var sp1 := camera.unproject_position(_edge_p1)
		var diff := sp1 - sp0
		if diff.length() > 4.0:
			_slide_dir_2d = diff.normalized()
			_slide_span_px = diff.length()
		else:
			_slide_dir_2d = Vector2.RIGHT
			_slide_span_px = 120.0
	_redraw_preview()
	if plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


func _update_hover(root: Node3D, camera: Camera3D, mouse_pos: Vector2) -> void:
	var picked_brush: DraftBrushType = null
	var picked_face_idx := -1
	if root.has_method("pick_face"):
		var hit: Dictionary = root.pick_face(camera, mouse_pos)
		if not hit.is_empty():
			var hb = hit.get("brush")
			if hb is DraftBrushType and is_instance_valid(hb):
				if _candidates.is_empty() or _candidates.has(hb):
					picked_brush = hb as DraftBrushType
					picked_face_idx = int(hit.get("face_idx", -1))
	if picked_brush == null and not _candidates.is_empty():
		# Fallback to nearest candidate brush edge if cursor is near an edge.
		picked_brush = _candidates[0] as DraftBrushType
	if picked_brush == null or not is_instance_valid(picked_brush):
		_target_brush = null
		_target_brush_id = ""
		_redraw_preview()
		return
	if picked_brush.faces.is_empty():
		picked_brush.get_faces()
	var xf: Transform3D = picked_brush.global_transform if picked_brush.is_inside_tree() else picked_brush.transform
	var best_dist := INF
	var best_p0 := Vector3.ZERO
	var best_p1 := Vector3.ZERO
	var search_faces: Array = []
	if picked_face_idx >= 0 and picked_face_idx < picked_brush.faces.size():
		search_faces.append(picked_brush.faces[picked_face_idx])
	else:
		search_faces = picked_brush.faces
	for f in search_faces:
		if f == null:
			continue
		f.ensure_geometry()
		var cnt: int = f.local_verts.size()
		for i in range(cnt):
			var wp0: Vector3 = xf * f.local_verts[i]
			var wp1: Vector3 = xf * f.local_verts[(i + 1) % cnt]
			if wp0.distance_to(wp1) < 0.01:
				continue
			if camera.is_position_behind(wp0) and camera.is_position_behind(wp1):
				continue
			var sp0 := camera.unproject_position(wp0)
			var sp1 := camera.unproject_position(wp1)
			var closest := Geometry2D.get_closest_point_to_segment(mouse_pos, sp0, sp1)
			var d := mouse_pos.distance_to(closest)
			if d < best_dist:
				best_dist = d
				best_p0 = wp0
				best_p1 = wp1
	if best_dist == INF:
		_target_brush = null
		_target_brush_id = ""
		_redraw_preview()
		return
	_target_brush = picked_brush
	_target_brush_id = str(picked_brush.brush_id)
	_edge_p0 = best_p0
	_edge_p1 = best_p1
	_cut_axis = (best_p1 - best_p0).normalized()
	_compute_axis_bounds(picked_brush, xf, _cut_axis)
	_redraw_preview()


func _compute_axis_bounds(brush: DraftBrushType, xf: Transform3D, axis: Vector3) -> void:
	_min_proj = INF
	_max_proj = -INF
	for f in brush.faces:
		if f == null:
			continue
		for v in f.local_verts:
			var d := axis.dot(xf * v)
			_min_proj = minf(_min_proj, d)
			_max_proj = maxf(_max_proj, d)
	if not is_finite(_min_proj) or not is_finite(_max_proj):
		_min_proj = 0.0
		_max_proj = 1.0


func _compute_cut_planes() -> Array[Plane]:
	var planes: Array[Plane] = []
	if _target_brush == null or _max_proj - _min_proj < 0.02:
		return planes
	var step := 1.0 / float(cut_count + 1)
	var min_t := 0.02
	var max_t := 0.98
	for k in range(1, cut_count + 1):
		var t := clampf(float(k) * step + slide_offset, min_t, max_t)
		var d := lerpf(_min_proj, _max_proj, t)
		planes.append(Plane(_cut_axis, d))
	return planes


func commit(plugin: Object, root: Node3D) -> bool:
	if root == null or _target_brush == null or not is_instance_valid(_target_brush):
		cancel(plugin)
		return false
	var planes := _compute_cut_planes()
	if planes.is_empty():
		cancel(plugin)
		return false
	var brush_id := _target_brush_id
	var saved_cuts := cut_count
	var before: Dictionary = HFUndoHelperType.capture_scope_or_state(root, [])["state"]
	var count_before: int = root.get_all_draft_brushes().size() if root.has_method("get_all_draft_brushes") else 0
	var active_ids: Array = [brush_id]
	var total_splits := 0
	for plane in planes:
		var prev_ids := {}
		if root.has_method("get_all_draft_brushes"):
			for b in root.get_all_draft_brushes():
				if b != null and "brush_id" in b:
					prev_ids[str(b.brush_id)] = true
		var splits := int(root.clip_brushes_keeping(active_ids, plane, 0, -1))
		total_splits += splits
		if root.has_method("get_all_draft_brushes"):
			for b in root.get_all_draft_brushes():
				if b != null and "brush_id" in b:
					var nid := str(b.brush_id)
					if not prev_ids.has(nid) and not active_ids.has(nid):
						active_ids.append(nid)
	cancel(plugin)
	var live_after: Array = root.get_all_draft_brushes() if root.has_method("get_all_draft_brushes") else []
	var survivors: Array[Node3D] = []
	for aid in active_ids:
		var sb: Node3D = root.find_brush_by_id(str(aid)) as Node3D if root.has_method("find_brush_by_id") else null
		if sb != null and is_instance_valid(sb):
			survivors.append(sb)
	if total_splits > 0 and (live_after.size() >= count_before or not survivors.is_empty()):
		if not before.is_empty() and plugin != null and plugin.has_method("_get_undo_redo"):
			HFUndoHelperType.commit_completed_if_changed(
				plugin._get_undo_redo(), root, "Loop Cut", before, Callable(plugin, "_record_history")
			)
		# Refresh selection to surviving split brushes so EditorSelection never holds a freed node.
		if plugin != null and not survivors.is_empty():
			if "hf_selection" in plugin:
				plugin.hf_selection = survivors.duplicate()
			if Engine.is_editor_hint() and plugin.has_method("get_editor_interface"):
				var ei: Variant = plugin.get_editor_interface()
				var sel = ei.get_selection() if ei != null else null
				if sel != null:
					sel.clear()
					for sb in survivors:
						sel.add_node(sb)
		if plugin != null and plugin.get("dock"):
			plugin.dock.show_toast(
				HFTranslationType.t("Loop Cut: {count} cut(s)").format({"count": saved_cuts}), 0
			)
		return true
	if plugin != null and plugin.get("dock"):
		plugin.dock.show_toast(HFTranslationType.t("Loop Cut missed selected brushes"), 1)
	return false


func get_hud_status() -> String:
	if not active:
		return ""
	if stage == 1:
		return HFTranslationType.t("Loop Cut | Cuts: {count} | Wheel: Count | LMB: Place | RMB/Esc: Cancel").format(
			{"count": cut_count}
		)
	return HFTranslationType.t("Loop Cut | Cuts: {count} | Offset: {off}% | LMB/Enter: Apply | RMB: Center").format(
		{"count": cut_count, "off": int(round(slide_offset * 100.0))}
	)


func _ensure_preview_node(root: Node3D) -> void:
	if _preview_mi != null and is_instance_valid(_preview_mi):
		return
	_preview_mesh = ImmediateMesh.new()
	_preview_mat = StandardMaterial3D.new()
	_preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_preview_mat.albedo_color = Color(0.20, 0.90, 1.0, 1.0)
	_preview_mat.no_depth_test = true
	_preview_mat.render_priority = 12
	_preview_mi = MeshInstance3D.new()
	_preview_mi.name = "HFLoopCutPreview"
	_preview_mi.mesh = _preview_mesh
	_preview_mi.material_override = _preview_mat
	_preview_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(_preview_mi)


func _redraw_preview() -> void:
	if _preview_mesh == null:
		return
	_preview_mesh.clear_surfaces()
	if _target_brush == null or not is_instance_valid(_target_brush):
		return
	var planes := _compute_cut_planes()
	if planes.is_empty():
		return
	var xf: Transform3D = _target_brush.global_transform if _target_brush.is_inside_tree() else _target_brush.transform
	var segs: Array = []
	for plane in planes:
		for f in _target_brush.faces:
			if f == null:
				continue
			f.ensure_geometry()
			var hits: Array[Vector3] = []
			var cnt: int = f.local_verts.size()
			for i in range(cnt):
				var a: Vector3 = xf * f.local_verts[i]
				var b: Vector3 = xf * f.local_verts[(i + 1) % cnt]
				var da := plane.distance_to(a)
				var db := plane.distance_to(b)
				if absf(da) <= 0.001:
					hits.append(a)
				elif (da > 0.0 and db < 0.0) or (da < 0.0 and db > 0.0):
					var t := da / (da - db)
					hits.append(a.lerp(b, t))
			if hits.size() >= 2:
				var p_a: Vector3 = hits[0]
				var p_b: Vector3 = hits[0]
				var max_d := -1.0
				for i in range(hits.size()):
					for j in range(i + 1, hits.size()):
						var d := hits[i].distance_squared_to(hits[j])
						if d > max_d:
							max_d = d
							p_a = hits[i]
							p_b = hits[j]
				if max_d > 0.00001:
					segs.append([p_a, p_b])
	if segs.is_empty():
		return
	_preview_mat.albedo_color = Color(1.0, 0.85, 0.20, 1.0) if stage == 2 else Color(0.20, 0.90, 1.0, 1.0)
	_preview_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for s in segs:
		_preview_mesh.surface_add_vertex(s[0])
		_preview_mesh.surface_add_vertex(s[1])
	_preview_mesh.surface_end()
