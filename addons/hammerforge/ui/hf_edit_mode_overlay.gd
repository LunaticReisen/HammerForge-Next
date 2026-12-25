@tool
class_name HFEditModeOverlay
extends RefCounted
## Modern Blender-style screen-space 2D edit overlay drawn in
## `_forward_3d_force_draw_over_viewport`.
##
## - Vertex mode: crisp antialiased circular vertices (dark core with light rim
##   when unselected, cyan on hover, bold Blender orange with dark halo and
##   bright core when selected) + subtle edge wireframe. Back-facing elements
##   fade smoothly unless X-Ray is enabled.
## - Edge mode: vertex dots/crosses are hidden; edges draw as clean antialiased
##   lines with thick high-contrast orange selection strokes (over a dark halo)
##   so they remain readable over bright yellow or patterned CLIP textures.
## - Face Select mode: bold orange perimeter outlines and classic Blender face
##   center dots paired with the depth-tested 3D translucent fill from
##   `HFFaceSelectionOverlay`.

const HFOverlayColors = preload("res://addons/hammerforge/hf_overlay_colors.gd")
const HFPluginOverlays = preload("res://addons/hammerforge/plugin_overlays.gd")
const HFVertexSystemType = preload("res://addons/hammerforge/systems/hf_vertex_system.gd")
const HFPluginVertexInputType = preload("res://addons/hammerforge/plugin_vertex_input.gd")

const NEAR_CLIP_Z := -0.05
const VIEW_MARGIN := 128.0
const BLENDER_ORANGE := Color(1.0, 0.56, 0.08, 1.0)
const HOVER_CYAN := Color(0.22, 0.90, 1.0, 1.0)


static func draw(plugin: Object, viewport_control: Control) -> void:
	if plugin == null or viewport_control == null or not is_instance_valid(viewport_control):
		return
	var root: Node = plugin.get("active_root")
	if root == null or not is_instance_valid(root):
		if plugin.has_method("_get_level_root"):
			root = plugin.call("_get_level_root")
	if root == null or not is_instance_valid(root) or not root.is_inside_tree():
		return
	var camera: Camera3D = HFPluginOverlays.camera_for_host(viewport_control)
	if camera == null or not is_instance_valid(camera):
		var fallback_cam = plugin.get("last_3d_camera")
		if fallback_cam is Camera3D and is_instance_valid(fallback_cam):
			camera = fallback_cam as Camera3D
	if camera == null or not camera.is_inside_tree():
		return

	var xray := _is_xray_enabled(plugin)
	var sel_col := _selection_accent_color()

	if bool(plugin.get("_vertex_mode")):
		_draw_vertex_or_edge_mode(plugin, root, viewport_control, camera, xray, sel_col)
	else:
		var dock = plugin.get("dock")
		var in_face := false
		if dock != null and is_instance_valid(dock) and dock.has_method("is_face_select_mode_enabled"):
			if bool(dock.is_face_select_mode_enabled()):
				_draw_face_mode(plugin, viewport_control, camera, xray, sel_col)
				in_face = true
		if not in_face:
			if plugin.has_method("is_knife_tool_active") and bool(plugin.is_knife_tool_active()):
				_draw_knife_overlay(plugin, viewport_control, camera)
			else:
				_draw_object_mode_selection(plugin, root, viewport_control, camera, xray, sel_col)

	var preview_data: Variant = plugin.get("_transform_hover_preview")
	if preview_data is Dictionary and not (preview_data as Dictionary).is_empty():
		var p_cam_inv := camera.global_transform.affine_inverse()
		var p_rect := Rect2(Vector2(-VIEW_MARGIN, -VIEW_MARGIN), viewport_control.size + Vector2(VIEW_MARGIN * 2.0, VIEW_MARGIN * 2.0))
		_draw_transform_hover_preview(viewport_control, camera, p_cam_inv, p_rect, preview_data as Dictionary)


static func _draw_object_mode_selection(
	plugin: Object, root: Node, ctrl: Control, camera: Camera3D, xray: bool, sel_col: Color
) -> void:
	if not plugin.has_method("_hammerforge_selection_nodes"):
		return
	var nodes: Array = plugin._hammerforge_selection_nodes(root, true)
	if nodes.is_empty():
		return
	var cam_pos := camera.global_position
	var cam_inv := camera.global_transform.affine_inverse()
	var view_rect := Rect2(Vector2(-VIEW_MARGIN, -VIEW_MARGIN), ctrl.size + Vector2(VIEW_MARGIN * 2.0, VIEW_MARGIN * 2.0))
	var edges_back: Array = []
	var edges_front: Array = []
	var halo_col := Color(0.06, 0.03, 0.01, 0.52)
	var back_col := Color(sel_col.r, sel_col.g, sel_col.b, 0.24)

	for node in nodes:
		if node == null or not is_instance_valid(node) or not (node is Node3D):
			continue
		var n3 := node as Node3D
		if not n3.is_inside_tree() or not n3.is_visible_in_tree():
			continue
		if not ("faces" in n3) or not (n3.get("faces") is Array):
			continue
		var faces: Array = n3.get("faces")
		if faces.is_empty():
			continue
		var xf := n3.global_transform
		var edge_map: Dictionary = {}  # canon_key -> [wa, wb, is_front]
		for f in faces:
			if f == null or f.local_verts.size() < 3:
				continue
			f.ensure_geometry()
			var lv: PackedVector3Array = f.local_verts
			var cnt := lv.size()
			var n_world: Vector3 = (xf.basis * (f.normal as Vector3)).normalized()
			var f_center := Vector3.ZERO
			var keys: Array[String] = []
			var wverts: Array[Vector3] = []
			for v in lv:
				var wv := xf * v
				f_center += wv
				wverts.append(wv)
				keys.append(_quant_key(v))
			f_center /= float(cnt)
			var is_front := (cam_pos - f_center).dot(n_world) > -0.001
			for i in range(cnt):
				var j := (i + 1) % cnt
				var ekey := _canon_pair(keys[i], keys[j])
				if edge_map.has(ekey):
					if is_front:
						edge_map[ekey][2] = true
				else:
					edge_map[ekey] = [wverts[i], wverts[j], is_front]
		for entry in edge_map.values():
			if bool(entry[2]):
				edges_front.append([entry[0], entry[1]])
			elif xray:
				edges_back.append([entry[0], entry[1]])

	for seg in edges_back:
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 1.0, back_col)
	for seg in edges_front:
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 2.6, halo_col)
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 1.5, sel_col)


static func _quant_key(v: Vector3) -> String:
	return "%d,%d,%d" % [roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0)]


static func _is_xray_enabled(plugin: Object) -> bool:
	var shading = plugin.get("_viewport_shading")
	if shading != null and bool(shading.get("xray_enabled")):
		return true
	var dock = plugin.get("dock")
	if dock != null and is_instance_valid(dock) and dock.has_method("is_face_xray_enabled"):
		if bool(dock.is_face_xray_enabled()):
			return true
	return false


static func _selection_accent_color() -> Color:
	var col := HFOverlayColors.get_color(HFOverlayColors.SELECTED_VERTEX)
	var def := HFOverlayColors.DEFAULTS.get(HFOverlayColors.SELECTED_VERTEX, Color.ORANGE) as Color
	if col.is_equal_approx(def):
		return BLENDER_ORANGE
	return Color(col.r, col.g, col.b, 1.0)


static func _draw_vertex_or_edge_mode(
	plugin: Object, root: Node, ctrl: Control, camera: Camera3D, xray: bool, sel_col: Color
) -> void:
	var vs = root.get("vertex_system")
	if vs == null or not vs.has_method("_get_selected_brushes"):
		return
	var brushes: Array = vs._get_selected_brushes()
	if brushes.is_empty():
		return

	var is_edge_mode: bool = int(vs.get("sub_mode")) == int(vs.VertexSubMode.EDGE)
	var cam_pos := camera.global_position
	var cam_inv := camera.global_transform.affine_inverse()
	var view_rect := Rect2(Vector2(-VIEW_MARGIN, -VIEW_MARGIN), ctrl.size + Vector2(VIEW_MARGIN * 2.0, VIEW_MARGIN * 2.0))

	var edges_back: Array = []
	var edges_front: Array = []
	var edges_hover: Array = []
	var edges_sel: Array = []

	var verts_back: Array = []
	var verts_front: Array = []
	var verts_hover: Array = []
	var verts_sel: Array = []

	var hovered_bid := str(vs.get("_hovered_brush_id"))
	var hovered_vidx := int(vs.get("_hovered_vertex_idx"))
	var hovered_edge: Array = vs.get("_hovered_edge") if vs.get("_hovered_edge") is Array else []
	var sel_verts_map: Dictionary = vs.get("selected_vertices") if vs.get("selected_vertices") is Dictionary else {}
	var sel_edges_map: Dictionary = vs.get("selected_edges") if vs.get("selected_edges") is Dictionary else {}

	for brush in brushes:
		if brush == null or not is_instance_valid(brush) or not (brush is Node3D):
			continue
		var bid := str(brush.get("brush_id"))
		var xf: Transform3D = (brush as Node3D).global_transform
		var verts: PackedVector3Array = vs.get_brush_vertices(brush)
		if verts.is_empty():
			continue

		var vert_front_flags: Dictionary = {}
		var edge_front_flags: Dictionary = {}
		var faces: Array = brush.get("faces") if brush.get("faces") is Array else []
		for f in faces:
			if f == null or f.local_verts.size() < 3:
				continue
			f.ensure_geometry()
			var n_local: Vector3 = f.normal
			var n_world: Vector3 = (xf.basis * n_local).normalized()
			var f_center := Vector3.ZERO
			var vcount: int = int(f.local_verts.size())
			var f_keys: Array[String] = []
			for lv in f.local_verts:
				f_center += xf * lv
				f_keys.append(str(vs._vertex_key(lv)))
			f_center /= float(vcount)
			var is_front := (cam_pos - f_center).dot(n_world) > -0.001
			if is_front:
				for i in range(vcount):
					var ka := f_keys[i]
					var kb := f_keys[(i + 1) % vcount]
					vert_front_flags[ka] = true
					edge_front_flags[_canon_pair(ka, kb)] = true

		var edge_list: Array = vs.get_brush_edges(brush)
		var sel_edges: Array = sel_edges_map.get(bid, [])
		for edge in edge_list:
			var ia := int(edge[0])
			var ib := int(edge[1])
			if ia < 0 or ib < 0 or ia >= verts.size() or ib >= verts.size():
				continue
			var wa := xf * verts[ia]
			var wb := xf * verts[ib]
			var ka := str(vs._vertex_key(verts[ia]))
			var kb := str(vs._vertex_key(verts[ib]))
			var front := bool(edge_front_flags.get(_canon_pair(ka, kb), false))
			var is_sel := false
			for se in sel_edges:
				if se is Array and se.size() >= 2 and int(se[0]) == ia and int(se[1]) == ib:
					is_sel = true
					break
			var is_hov := (
				hovered_edge.size() == 3
				and str(hovered_edge[0]) == bid
				and int(hovered_edge[1]) == ia
				and int(hovered_edge[2]) == ib
			)
			if is_sel:
				edges_sel.append([wa, wb])
			elif is_hov:
				edges_hover.append([wa, wb])
			elif front:
				edges_front.append([wa, wb])
			else:
				edges_back.append([wa, wb])

		if not is_edge_mode:
			var sel_v_arr: PackedInt32Array = sel_verts_map.get(bid, PackedInt32Array())
			for i in range(verts.size()):
				var wp := xf * verts[i]
				var key := str(vs._vertex_key(verts[i]))
				var front := bool(vert_front_flags.get(key, false))
				var is_sel := sel_v_arr.has(i)
				var is_hov := bid == hovered_bid and i == hovered_vidx
				if is_sel:
					verts_sel.append(wp)
				elif is_hov:
					verts_hover.append(wp)
				elif front:
					verts_front.append(wp)
				else:
					verts_back.append(wp)

	# 1. Edges: occluded -> front -> hover -> selected
	var back_edge_col := Color(0.75, 0.80, 0.88, 0.42 if xray else 0.18)
	for seg in edges_back:
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 1.2, back_edge_col)

	if is_edge_mode:
		for seg in edges_front:
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 2.6, Color(0.05, 0.06, 0.08, 0.55))
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 1.5, Color(0.90, 0.92, 0.96, 0.82))
		for seg in edges_hover:
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 5.6, Color(0.04, 0.06, 0.09, 0.82))
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 3.2, HOVER_CYAN)
		for seg in edges_sel:
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 6.6, Color(0.06, 0.03, 0.01, 0.90))
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 3.8, sel_col)
		if vs.is_dragging():
			var edge_lock := HFPluginVertexInputType.effective_vertex_axis_lock(plugin, root, Input.is_key_pressed(KEY_SHIFT))
			_draw_axis_lock_guides(
				ctrl, camera, cam_inv, view_rect,
				vs.get_drag_anchor(), edge_lock, vs.get_drag_last_delta(),
				Vector3.ZERO, str(plugin.get("_vertex_numeric_buffer"))
			)
		return

	# Vertex mode subtle edges
	for seg in edges_front:
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 1.8, Color(0.05, 0.06, 0.08, 0.42))
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 1.0, Color(0.90, 0.92, 0.96, 0.65))
	for seg in edges_hover:
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 2.4, Color(HOVER_CYAN.r, HOVER_CYAN.g, HOVER_CYAN.b, 0.7))
	for seg in edges_sel:
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 2.8, Color(sel_col.r, sel_col.g, sel_col.b, 0.75))

	# 2. Vertices: occluded -> front -> hover -> selected (antialiased circular discs)
	var back_v_alpha := 0.55 if xray else 0.24
	for wp in verts_back:
		if camera.is_position_behind(wp):
			continue
		var sp := camera.unproject_position(wp)
		if not view_rect.has_point(sp):
			continue
		ctrl.draw_circle(sp, 2.8, Color(0.10, 0.12, 0.15, back_v_alpha), true, -1.0, true)

	for wp in verts_front:
		if camera.is_position_behind(wp):
			continue
		var sp := camera.unproject_position(wp)
		if not view_rect.has_point(sp):
			continue
		ctrl.draw_circle(sp, 4.6, Color(0.94, 0.96, 0.98, 0.88), true, -1.0, true)
		ctrl.draw_circle(sp, 3.5, Color(0.10, 0.11, 0.14, 0.96), true, -1.0, true)

	for wp in verts_hover:
		if camera.is_position_behind(wp):
			continue
		var sp := camera.unproject_position(wp)
		if not view_rect.has_point(sp):
			continue
		ctrl.draw_circle(sp, 7.0, Color(0.04, 0.06, 0.09, 0.92), true, -1.0, true)
		ctrl.draw_circle(sp, 5.4, HOVER_CYAN, true, -1.0, true)

	for wp in verts_sel:
		if camera.is_position_behind(wp):
			continue
		var sp := camera.unproject_position(wp)
		if not view_rect.has_point(sp):
			continue
		ctrl.draw_circle(sp, 7.2, Color(0.06, 0.03, 0.01, 0.95), true, -1.0, true)
		ctrl.draw_circle(sp, 5.5, sel_col, true, -1.0, true)
		ctrl.draw_circle(sp, 2.0, Color(1.0, 0.94, 0.74, 1.0), true, -1.0, true)

	if vs.is_dragging():
		var v_lock := HFPluginVertexInputType.effective_vertex_axis_lock(plugin, root, Input.is_key_pressed(KEY_SHIFT))
		_draw_axis_lock_guides(
			ctrl, camera, cam_inv, view_rect,
			vs.get_drag_anchor(), v_lock, vs.get_drag_last_delta(),
			Vector3.ZERO, str(plugin.get("_vertex_numeric_buffer"))
		)


static func _draw_knife_overlay(plugin: Object, ctrl: Control, camera: Camera3D) -> void:
	var kt = plugin.get("_knife_tool")
	if kt == null or not kt.has_method("get_2d_overlay_data"):
		return
	var data: Dictionary = kt.get_2d_overlay_data()
	if not bool(data.get("active", false)):
		return
	var pts: Array = data.get("points", []) if data.get("points") is Array else []
	var hover: Dictionary = data.get("hover_snap", {}) if data.get("hover_snap") is Dictionary else {}
	var drag_idx: int = int(data.get("dragging_pt_idx", -1))
	var hov_h_idx: int = int(data.get("hover_handle_idx", -1))
	if pts.is_empty() and hover.is_empty():
		return

	var cam_inv := camera.global_transform.affine_inverse()
	var view_rect := Rect2(Vector2(-VIEW_MARGIN, -VIEW_MARGIN), ctrl.size + Vector2(VIEW_MARGIN * 2.0, VIEW_MARGIN * 2.0))
	var halo_col := Color(0.03, 0.05, 0.08, 0.88)
	var line_col := Color(0.28, 0.94, 1.0, 1.0)
	var rb_col := Color(line_col.r, line_col.g, line_col.b, 0.90)

	# 1. Placed cut path segments (reprojected live every frame so MMB/RMB orbit never lags).
	for i in range(pts.size() - 1):
		var pa: Vector3 = pts[i]["world"]
		var pb: Vector3 = pts[i + 1]["world"]
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, pa, pb, 4.8, halo_col)
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, pa, pb, 2.4, line_col)

	# 2. Live rubberband segment from placed point 0 to hovered snap point.
	if pts.size() == 1 and not hover.is_empty():
		var ra: Vector3 = pts[0]["world"]
		var rb: Vector3 = hover["world"]
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, ra, rb, 4.2, halo_col)
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, ra, rb, 2.0, rb_col)

	# 3. Placed endpoint handle circles.
	for i in range(pts.size()):
		var wp: Vector3 = pts[i]["world"]
		if camera.is_position_behind(wp):
			continue
		var sp := camera.unproject_position(wp)
		if not view_rect.has_point(sp):
			continue
		var is_active_h := (i == drag_idx or i == hov_h_idx)
		if is_active_h:
			ctrl.draw_circle(sp, 7.6, Color(0.03, 0.04, 0.06, 0.95), true, -1.0, true)
			ctrl.draw_circle(sp, 6.0, Color(1.0, 0.92, 0.25, 1.0), true, -1.0, true)
			ctrl.draw_circle(sp, 2.8, Color(0.08, 0.10, 0.14, 0.96), true, -1.0, true)
		else:
			ctrl.draw_circle(sp, 6.6, Color(0.03, 0.04, 0.06, 0.95), true, -1.0, true)
			ctrl.draw_circle(sp, 5.2, Color(1.0, 1.0, 1.0, 0.98), true, -1.0, true)
			ctrl.draw_circle(sp, 2.6, Color(0.08, 0.10, 0.14, 0.96), true, -1.0, true)

	# 4. Hover snap reticle.
	if not hover.is_empty() and drag_idx < 0:
		var hp: Vector3 = hover["world"]
		if not camera.is_position_behind(hp):
			var sp_h := camera.unproject_position(hp)
			if view_rect.has_point(sp_h):
				var kind := str(hover.get("snap_kind", "face"))
				var mc := Color(0.96, 0.96, 0.98, 1.0)
				var r_px := 4.6
				if kind == "vertex":
					mc = Color(1.0, 0.95, 0.2, 1.0)
					r_px = 5.8
				elif kind == "midpoint":
					mc = Color(0.2, 0.95, 1.0, 1.0)
					r_px = 5.6
				elif kind == "edge":
					mc = Color(0.25, 1.0, 0.45, 1.0)
					r_px = 5.2
				elif kind == "grid":
					mc = Color(0.65, 0.85, 1.0, 0.95)
					r_px = 4.4
				ctrl.draw_arc(sp_h, r_px + 1.5, 0.0, TAU, 24, Color(0.03, 0.04, 0.06, 0.90), 2.4, true)
				ctrl.draw_circle(sp_h, r_px, Color(mc.r, mc.g, mc.b, 0.30), true, -1.0, true)
				ctrl.draw_arc(sp_h, r_px, 0.0, TAU, 24, mc, 2.0, true)


static func _draw_face_mode(
	plugin: Object, ctrl: Control, camera: Camera3D, xray: bool, sel_col: Color
) -> void:
	var face_mark = plugin.get("_face_selection_overlay")
	if face_mark == null or not face_mark.has_method("get_entries"):
		return
	var entries: Array = face_mark.get_entries()
	if entries.is_empty():
		return
	var cam_pos := camera.global_position
	var cam_inv := camera.global_transform.affine_inverse()
	var view_rect := Rect2(Vector2(-VIEW_MARGIN, -VIEW_MARGIN), ctrl.size + Vector2(VIEW_MARGIN * 2.0, VIEW_MARGIN * 2.0))
	var stroke_col := Color(1.0, 0.74, 0.16, 1.0) if sel_col.is_equal_approx(BLENDER_ORANGE) else sel_col

	for entry in entries:
		var points: PackedVector3Array = entry.get("points", PackedVector3Array())
		if points.size() < 3:
			continue
		var center: Vector3 = entry.get("center", Vector3.ZERO)
		var normal: Vector3 = entry.get("normal", Vector3.ZERO)
		if not entry.has("center"):
			center = Vector3.ZERO
			for p in points:
				center += p
			center /= float(points.size())
		var front := true
		if normal.length_squared() > 0.25:
			front = (cam_pos - center).dot(normal) > -0.001
		if not front and not xray:
			continue
		var alpha := 1.0 if front else 0.36
		var halo_col := Color(0.02, 0.02, 0.03, 0.95 * alpha)
		var line_col := Color(stroke_col.r, stroke_col.g, stroke_col.b, alpha)
		var core_col := Color(1.0, 0.97, 0.86, 0.88 * alpha)
		var n := points.size()
		for i in range(n):
			if front:
				_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, points[i], points[(i + 1) % n], 5.6, halo_col)
				_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, points[i], points[(i + 1) % n], 3.0, line_col)
				_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, points[i], points[(i + 1) % n], 1.1, core_col)
			else:
				_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, points[i], points[(i + 1) % n], 3.6, halo_col)
				_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, points[i], points[(i + 1) % n], 2.0, line_col)
		if not camera.is_position_behind(center):
			var sp := camera.unproject_position(center)
			if view_rect.has_point(sp):
				if front:
					ctrl.draw_circle(sp, 5.2, halo_col, true, -1.0, true)
					ctrl.draw_circle(sp, 3.6, line_col, true, -1.0, true)
					ctrl.draw_circle(sp, 1.5, core_col, true, -1.0, true)
				else:
					ctrl.draw_circle(sp, 3.8, halo_col, true, -1.0, true)
					ctrl.draw_circle(sp, 2.4, line_col, true, -1.0, true)

	var root_node: Node = plugin.get("active_root")
	if root_node != null and is_instance_valid(root_node):
		var et = root_node.get("extrude_tool")
		if et != null and bool(et.get("active")) and bool(et.get("pushing")):
			var p_lock := int(et.get("push_axis_lock"))
			var p_anchor: Vector3 = et.get("source_face_center") if et.get("source_face_center") is Vector3 else Vector3.ZERO
			var p_normal: Vector3 = et.get("source_face_normal") if et.get("source_face_normal") is Vector3 else Vector3.UP
			var p_delta: Vector3 = (
				et.get_push_world_delta()
				if p_lock != 0 and et.has_method("get_push_world_delta")
				else p_normal * float(et.call("get_height"))
			)
			_draw_axis_lock_guides(
				ctrl, camera, cam_inv, view_rect,
				p_anchor, p_lock, p_delta,
				p_normal if p_lock == 0 else Vector3.ZERO,
				str(plugin.get("numeric_buffer"))
			)


static func _draw_axis_lock_guides(
	ctrl: Control,
	camera: Camera3D,
	cam_inv: Transform3D,
	view_rect: Rect2,
	anchor: Vector3,
	axis_lock: int,
	delta: Vector3,
	normal_dir: Vector3 = Vector3.ZERO,
	numeric_buf: String = ""
) -> void:
	const EXTENT := 180.0
	var col_x := Color(0.96, 0.27, 0.34, 0.92)
	var col_y := Color(0.45, 0.92, 0.28, 0.95)
	var col_z := Color(0.28, 0.62, 0.96, 0.92)
	var col_n := Color(0.30, 0.90, 0.98, 0.85)
	var halo := Color(0.03, 0.04, 0.06, 0.65)
	var badge_color := col_n
	var badge_text := ""

	var guide_dirs: Array = []
	match axis_lock:
		HFVertexSystemType.DragAxisLock.X:
			guide_dirs.append([Vector3.RIGHT, col_x])
			badge_color = col_x
			badge_text = "X %s_" % numeric_buf if numeric_buf != "" else "X %+.2fm" % delta.x
		HFVertexSystemType.DragAxisLock.Y:
			guide_dirs.append([Vector3.UP, col_y])
			badge_color = col_y
			badge_text = "Y %s_" % numeric_buf if numeric_buf != "" else "Y %+.2fm" % delta.y
		HFVertexSystemType.DragAxisLock.Z:
			guide_dirs.append([Vector3.BACK, col_z])
			badge_color = col_z
			badge_text = "Z %s_" % numeric_buf if numeric_buf != "" else "Z %+.2fm" % delta.z
		HFVertexSystemType.DragAxisLock.PLANE_YZ:
			guide_dirs.append([Vector3.UP, Color(col_y.r, col_y.g, col_y.b, 0.62)])
			guide_dirs.append([Vector3.BACK, Color(col_z.r, col_z.g, col_z.b, 0.62)])
			badge_color = col_x
			badge_text = "YZ (%+.2f, %+.2f)" % [delta.y, delta.z]
		HFVertexSystemType.DragAxisLock.PLANE_XZ:
			guide_dirs.append([Vector3.RIGHT, Color(col_x.r, col_x.g, col_x.b, 0.62)])
			guide_dirs.append([Vector3.BACK, Color(col_z.r, col_z.g, col_z.b, 0.62)])
			badge_color = col_y
			badge_text = "XZ (%+.2f, %+.2f)" % [delta.x, delta.z]
		HFVertexSystemType.DragAxisLock.PLANE_XY:
			guide_dirs.append([Vector3.RIGHT, Color(col_x.r, col_x.g, col_x.b, 0.62)])
			guide_dirs.append([Vector3.UP, Color(col_y.r, col_y.g, col_y.b, 0.62)])
			badge_color = col_z
			badge_text = "XY (%+.2f, %+.2f)" % [delta.x, delta.y]
		_:
			if normal_dir.length_squared() > 0.01:
				var nd := normal_dir.normalized()
				guide_dirs.append([nd, col_n])
				badge_color = col_n
				var nd_dist := delta.dot(nd)
				badge_text = "N %s_" % numeric_buf if numeric_buf != "" else "N %+.2fm" % nd_dist
			else:
				return

	for g in guide_dirs:
		var dir: Vector3 = g[0]
		var col: Color = g[1]
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, anchor - dir * EXTENT, anchor + dir * EXTENT, 3.2, halo)
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, anchor - dir * EXTENT, anchor + dir * EXTENT, 1.6, col)

	var moved_anchor := anchor + delta
	if badge_text != "" and not camera.is_position_behind(moved_anchor):
		var sp_b := camera.unproject_position(moved_anchor)
		if view_rect.has_point(sp_b):
			var font: Font = ctrl.get_theme_default_font()
			if font == null:
				font = ThemeDB.fallback_font
			var fsize := 11
			var tsize := font.get_string_size(badge_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
			var pad := Vector2(6.0, 3.0)
			var rect := Rect2(sp_b + Vector2(12.0, -tsize.y - 10.0), tsize + pad * 2.0)
			ctrl.draw_rect(rect, Color(0.05, 0.07, 0.10, 0.82), true)
			ctrl.draw_rect(rect, Color(badge_color.r, badge_color.g, badge_color.b, 0.85), false, 1.0)
			ctrl.draw_string(font, rect.position + Vector2(pad.x, pad.y + font.get_ascent(fsize)), badge_text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, badge_color)


static func _draw_clipped_segment(
	ctrl: Control,
	camera: Camera3D,
	cam_inv: Transform3D,
	view_rect: Rect2,
	world_a: Vector3,
	world_b: Vector3,
	width: float,
	color: Color
) -> void:
	var seg := _clip_segment_to_camera_internal(camera, cam_inv, world_a, world_b)
	if seg.size() < 2:
		return
	var sa: Vector2 = seg[0]
	var sb: Vector2 = seg[1]
	if not view_rect.has_point(sa) and not view_rect.has_point(sb):
		return
	ctrl.draw_line(sa, sb, color, width, true)


## Project a 3D world-space segment to 2D screen coordinates, clipping safely
## against the camera near plane so behind-camera vertices never flip or NaN.
static func _clip_segment_to_camera(camera: Camera3D, world_a: Vector3, world_b: Vector3) -> Array:
	if camera == null or not is_instance_valid(camera):
		return []
	var cam_xf := camera.global_transform if camera.is_inside_tree() else camera.transform
	return _clip_segment_to_camera_internal(camera, cam_xf.affine_inverse(), world_a, world_b)


static func _clip_segment_to_camera_internal(
	camera: Camera3D, cam_inv: Transform3D, world_a: Vector3, world_b: Vector3
) -> Array:
	var la := cam_inv * world_a
	var lb := cam_inv * world_b
	var a_in := la.z <= NEAR_CLIP_Z
	var b_in := lb.z <= NEAR_CLIP_Z
	if not a_in and not b_in:
		return []
	var wa := world_a
	var wb := world_b
	if not a_in:
		var t := (NEAR_CLIP_Z - la.z) / (lb.z - la.z)
		wa = world_a.lerp(world_b, clampf(t, 0.0, 1.0))
	elif not b_in:
		var t := (NEAR_CLIP_Z - lb.z) / (la.z - lb.z)
		wb = world_b.lerp(world_a, clampf(t, 0.0, 1.0))
	var sa := camera.unproject_position(wa)
	var sb := camera.unproject_position(wb)
	if not sa.is_finite() or not sb.is_finite():
		return []
	return [sa, sb]


static func _canon_pair(ka: String, kb: String) -> String:
	return (ka + "|" + kb) if ka < kb else (kb + "|" + ka)


static func _axis_color(axis: int) -> Color:
	match axis:
		0: return Color(0.96, 0.27, 0.34, 0.94)
		1: return Color(0.42, 0.92, 0.28, 0.94)
		_: return Color(0.28, 0.62, 0.96, 0.94)


static func _draw_aabb_wire(
	ctrl: Control, camera: Camera3D, cam_inv: Transform3D, view_rect: Rect2, bb: AABB, width: float, col: Color
) -> void:
	var p := bb.position
	var s := bb.size
	var c := [
		p, p + Vector3(s.x, 0, 0), p + Vector3(s.x, 0, s.z), p + Vector3(0, 0, s.z),
		p + Vector3(0, s.y, 0), p + Vector3(s.x, s.y, 0), p + Vector3(s.x, s.y, s.z), p + Vector3(0, s.y, s.z),
	]
	for e in [[0,1],[1,2],[2,3],[3,0],[4,5],[5,6],[6,7],[7,4],[0,4],[1,5],[2,6],[3,7]]:
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, c[e[0]], c[e[1]], width, col)


static func _draw_transform_hover_preview(
	ctrl: Control, camera: Camera3D, cam_inv: Transform3D, view_rect: Rect2, data: Dictionary
) -> void:
	if not bool(data.get("ok", false)):
		return
	var kind := str(data.get("kind", ""))
	var axis := int(data.get("axis", 1))
	var ax_col := _axis_color(axis)
	var ghost_col := Color(0.28, 0.92, 1.0, 0.88)
	var ghost_halo := Color(0.03, 0.05, 0.08, 0.65)
	var axis_vec := Vector3.RIGHT if axis == 0 else (Vector3.UP if axis == 1 else Vector3.BACK)

	if kind == "object_align":
		var bb: AABB = data.get("bounds", AABB())
		var gval := float(data.get("guide_val", 0.0))
		var gc := bb.get_center()
		gc[axis] = gval
		var op := str(data.get("op", ""))
		# Draw target guide plane frame (skip for distribute)
		if op != "distribute":
			var u := Vector3.UP if axis != 1 else Vector3.RIGHT
			var v := Vector3.BACK if axis != 2 else Vector3.RIGHT
			var pad := 0.8
			var hu: float = bb.size[1 if axis != 1 else 0] * 0.5 + pad
			var hv: float = bb.size[2 if axis != 2 else 0] * 0.5 + pad
			var p0 := gc - u * hu - v * hv
			var p1 := gc + u * hu - v * hv
			var p2 := gc + u * hu + v * hv
			var p3 := gc - u * hu + v * hv
			var plane_c := Color(ax_col.r, ax_col.g, ax_col.b, 0.82)
			for seg in [[p0, p1], [p1, p2], [p2, p3], [p3, p0]]:
				_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 3.0, ghost_halo)
				_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 1.6, plane_c)
		# Draw ghost wireframes & center motion connectors
		for it in data.get("items", []):
			var after_bb: AABB = it["aabb_after"]
			var cb: Vector3 = it["center_before"]
			var ca: Vector3 = it["center_after"]
			if cb.distance_squared_to(ca) < 1e-6:
				continue
			_draw_aabb_wire(ctrl, camera, cam_inv, view_rect, after_bb, 3.0, ghost_halo)
			_draw_aabb_wire(ctrl, camera, cam_inv, view_rect, after_bb, 1.5, ghost_col)
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, cb, ca, 2.2, ax_col)
			if not camera.is_position_behind(ca):
				var sp_a := camera.unproject_position(ca)
				if view_rect.has_point(sp_a):
					ctrl.draw_circle(sp_a, 4.0, ghost_halo, true, -1.0, true)
					ctrl.draw_circle(sp_a, 2.6, ghost_col, true, -1.0, true)
		return

	if kind == "vertex_flatten":
		var pts: Array = data.get("points", [])
		if pts.is_empty():
			return
		for entry in pts:
			var f: Vector3 = entry["from"]
			var t: Vector3 = entry["to"]
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, f, t, 2.6, ghost_halo)
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, f, t, 1.4, ax_col)
			if not camera.is_position_behind(t):
				var sp_t := camera.unproject_position(t)
				if view_rect.has_point(sp_t):
					ctrl.draw_circle(sp_t, 5.2, ghost_halo, true, -1.0, true)
					ctrl.draw_circle(sp_t, 3.6, ghost_col, true, -1.0, true)
		return

	if kind == "object_rotate":
		var pivot: Vector3 = data.get("pivot", Vector3.ZERO)
		var deg := float(data.get("degrees", 15.0))
		# Pivot axis line
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, pivot - axis_vec * 60.0, pivot + axis_vec * 60.0, 3.0, ghost_halo)
		_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, pivot - axis_vec * 60.0, pivot + axis_vec * 60.0, 1.5, ax_col)
		# Rotated wireframe ghost
		for seg in data.get("segments", []):
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 2.8, ghost_halo)
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, seg[0], seg[1], 1.4, ghost_col)
		# Curved direction arc around pivot
		var ref_u := Vector3.RIGHT if axis != 0 else Vector3.UP
		var radius := 1.4
		var steps := 10
		var prev_p := pivot + ref_u * radius
		for i in range(1, steps + 1):
			var frac := float(i) / float(steps)
			var ang := deg_to_rad(deg * frac)
			var cur_p := pivot + Basis(axis_vec, ang) * (ref_u * radius)
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, prev_p, cur_p, 3.2, ghost_halo)
			_draw_clipped_segment(ctrl, camera, cam_inv, view_rect, prev_p, cur_p, 1.8, ax_col)
			prev_p = cur_p
		if not camera.is_position_behind(pivot):
			var sp_p := camera.unproject_position(pivot)
			if view_rect.has_point(sp_p):
				ctrl.draw_circle(sp_p, 4.6, ghost_halo, true, -1.0, true)
				ctrl.draw_circle(sp_p, 3.0, ax_col, true, -1.0, true)
				var font: Font = ctrl.get_theme_default_font()
				if font == null:
					font = ThemeDB.fallback_font
				var btxt := "%s %+.0f°" % [["X", "Y", "Z"][axis], deg]
				var fsize := 11
				var tsize := font.get_string_size(btxt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize)
				var pad := Vector2(6.0, 3.0)
				var rect := Rect2(sp_p + Vector2(10.0, -tsize.y - 8.0), tsize + pad * 2.0)
				ctrl.draw_rect(rect, Color(0.05, 0.07, 0.10, 0.84), true)
				ctrl.draw_rect(rect, ax_col, false, 1.0)
				ctrl.draw_string(font, rect.position + Vector2(pad.x, pad.y + font.get_ascent(fsize)), btxt, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, ax_col)
