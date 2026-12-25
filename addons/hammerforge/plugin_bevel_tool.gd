@tool
class_name HFPluginBevelTool
extends RefCounted
## Interactive 3D modal Bevel tool (drag radius, scroll wheel segments, numeric input).
## Re-resolves edge vertex indices by position on commit so multi-edge bevels stay valid.

const DraftBrushType = preload("brush_instance.gd")
const HFBevelSystemType = preload("systems/hf_bevel_system.gd")
const HFUndoHelperType = preload("undo_helper.gd")
const HFTranslationType = preload("hf_translation.gd")

const MIN_RADIUS := 0.02
const MIN_SEGMENTS := 1
const MAX_SEGMENTS := 8

var active: bool = false
var radius: float = 0.25
var segments: int = 2
var typed_buf: String = ""

var _targets: Array = []  # Edge: [{brush_id, brush, va, vb, ...}] or Vertex: [{brush_id, brush, v, max_radius}]
var _brush_ids: Array = []
var _vertex_mode: bool = false
var _start_mouse: Vector2 = Vector2.ZERO
var _start_radius: float = 0.25
var _max_radius: float = 2.0
var _helper := HFBevelSystemType.new(null)

var _preview_mi: MeshInstance3D = null
var _preview_mesh: ImmediateMesh = null
var _preview_mat: StandardMaterial3D = null


func start(
	plugin: Object,
	root: Node3D,
	_camera: Camera3D = null,
	mouse_pos: Vector2 = Vector2.ZERO
) -> bool:
	cancel(plugin)
	if root == null or root.get("vertex_system") == null:
		return false
	var vs = root.vertex_system
	_targets.clear()
	_brush_ids.clear()
	_vertex_mode = false
	var global_max := INF

	# Priority 0: explicitly selected vertices (Vertex sub-mode)
	if int(vs.get("sub_mode")) == int(vs.VertexSubMode.VERTEX) and not vs.selected_vertices.is_empty():
		for bid_raw in vs.selected_vertices:
			var bid := str(bid_raw)
			var brush: DraftBrushType = root.find_brush_by_id(bid) as DraftBrushType
			if brush == null or not is_instance_valid(brush):
				continue
			if vs.has_method("brush_has_blend_paint") and vs.brush_has_blend_paint(brush):
				if plugin != null and plugin.get("dock"):
					plugin.dock.show_toast(
						HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"),
						1
					)
				return false
			if brush.faces.is_empty():
				brush.get_faces()
			var vs_verts: PackedVector3Array = vs.get_brush_vertices(brush)
			for vi_raw in vs.selected_vertices[bid_raw]:
				var vi := int(vi_raw)
				if vi < 0 or vi >= vs_verts.size():
					continue
				var vp: Vector3 = vs_verts[vi]
				var cap_v: float = _helper.compute_vertex_max_radius(brush.faces, vp)
				if cap_v <= MIN_RADIUS:
					continue
				_targets.append({
					"brush_id": bid,
					"brush": brush,
					"v": vp,
					"max_radius": cap_v,
				})
				if not _brush_ids.has(bid):
					_brush_ids.append(bid)
				global_max = minf(global_max, cap_v)
		if not _targets.is_empty():
			_vertex_mode = true

	# Priority 1: explicitly selected edges (Edge mode)
	if _targets.is_empty() and not vs.selected_edges.is_empty():
		for bid_raw in vs.selected_edges:
			var bid := str(bid_raw)
			var brush: DraftBrushType = root.find_brush_by_id(bid) as DraftBrushType
			if brush == null or not is_instance_valid(brush):
				continue
			if vs.has_method("brush_has_blend_paint") and vs.brush_has_blend_paint(brush):
				if plugin != null and plugin.get("dock"):
					plugin.dock.show_toast(
						HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"),
						1
					)
				return false
			if brush.faces.is_empty():
				brush.get_faces()
			var vs_verts: PackedVector3Array = vs.get_brush_vertices(brush)
			for pair in vs.selected_edges[bid_raw]:
				if not (pair is Array) or pair.size() < 2:
					continue
				var vi0 := int(pair[0])
				var vi1 := int(pair[1])
				if vi0 == vi1 or vi0 < 0 or vi1 < 0 or vi0 >= vs_verts.size() or vi1 >= vs_verts.size():
					continue
				var cap_p := _append_edge_target(brush, bid, vs_verts[vi0], vs_verts[vi1])
				if cap_p > MIN_RADIUS:
					global_max = minf(global_max, cap_p)

	# Priority 2: picked face(s) in Face mode -> bevel hard boundary edges
	if _targets.is_empty() and root.has_method("picked_face_count") and int(root.picked_face_count()) > 0:
		var picked: Variant = root.get("face_selection")
		if picked is Dictionary:
			for pkey in (picked as Dictionary).keys():
				var pbrush: DraftBrushType = null
				if root.get("brush_system") != null and root.brush_system.has_method("_find_brush_by_key"):
					pbrush = root.brush_system._find_brush_by_key(str(pkey)) as DraftBrushType
				if pbrush == null or not is_instance_valid(pbrush):
					continue
				if vs.has_method("brush_has_blend_paint") and vs.brush_has_blend_paint(pbrush):
					if plugin != null and plugin.get("dock"):
						plugin.dock.show_toast(
							HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"),
							1
						)
					return false
				if pbrush.faces.is_empty():
					pbrush.get_faces()
				var pbid := str(pbrush.brush_id)
				var seen_e := {}
				for fidx_raw in (picked as Dictionary).get(pkey, []):
					var fidx := int(fidx_raw)
					if fidx < 0 or fidx >= pbrush.faces.size() or pbrush.faces[fidx] == null:
						continue
					var pf: FaceData = pbrush.faces[fidx]
					pf.ensure_geometry()
					var cnt := pf.local_verts.size()
					for ei in range(cnt):
						var va: Vector3 = pf.local_verts[ei]
						var vb: Vector3 = pf.local_verts[(ei + 1) % cnt]
						var ek := _edge_pos_key(va, vb)
						if seen_e.has(ek):
							continue
						seen_e[ek] = true
						var cap_f := _append_edge_target(pbrush, pbid, va, vb, true)
						if cap_f > MIN_RADIUS:
							global_max = minf(global_max, cap_f)

	# Priority 3: selected solid brush(es) in Object mode -> bevel all hard edges
	if _targets.is_empty() and plugin != null and plugin.has_method("_hammerforge_selection_nodes"):
		var sel_nodes: Array = plugin._hammerforge_selection_nodes(root, true)
		for n in sel_nodes:
			var sbrush := n as DraftBrushType
			if sbrush == null or not is_instance_valid(sbrush):
				continue
			if sbrush.operation != CSGShape3D.OPERATION_UNION:
				continue
			if vs.has_method("brush_has_blend_paint") and vs.brush_has_blend_paint(sbrush):
				if plugin != null and plugin.get("dock"):
					plugin.dock.show_toast(
						HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"),
						1
					)
				return false
			if sbrush.faces.is_empty():
				sbrush.get_faces()
			var sbid := str(sbrush.brush_id)
			var seen_b := {}
			for sf in sbrush.faces:
				if sf == null:
					continue
				sf.ensure_geometry()
				var cnt := sf.local_verts.size()
				for ei in range(cnt):
					var va: Vector3 = sf.local_verts[ei]
					var vb: Vector3 = sf.local_verts[(ei + 1) % cnt]
					var ek := _edge_pos_key(va, vb)
					if seen_b.has(ek):
						continue
					seen_b[ek] = true
					var cap_b := _append_edge_target(sbrush, sbid, va, vb, true)
					if cap_b > MIN_RADIUS:
						global_max = minf(global_max, cap_b)

	if _targets.is_empty():
		if plugin != null and plugin.get("dock"):
			plugin.dock.show_toast(HFTranslationType.t("Select a brush, face, or edge(s) first to Bevel"), 1)
		return false

	# Recompute selection-aware max radius per target so single edges/vertices unlock
	# 0.95x short-side span while opposing multi-selections stay clamped at 0.48x.
	global_max = INF
	var by_brush_targets := {}
	for t in _targets:
		var tbid := str(t["brush_id"])
		if not by_brush_targets.has(tbid):
			by_brush_targets[tbid] = []
		(by_brush_targets[tbid] as Array).append(t)
	for tbid in by_brush_targets:
		var group: Array = by_brush_targets[tbid]
		var gbrush: DraftBrushType = group[0]["brush"] as DraftBrushType
		if gbrush == null or not is_instance_valid(gbrush):
			continue
		if _vertex_mode:
			var vpos_list: Array = []
			for t in group:
				vpos_list.append(t["v"])
			for t in group:
				var cap_v := _helper.compute_vertex_max_radius_in_selection(gbrush.faces, vpos_list, t["v"])
				if cap_v > MIN_RADIUS:
					t["max_radius"] = cap_v
					global_max = minf(global_max, cap_v)
		else:
			var ep_list: Array = []
			for t in group:
				ep_list.append([t["va"], t["vb"]])
			for gi in range(group.size()):
				var t: Dictionary = group[gi]
				var adj_e: Array = _helper._find_faces_sharing_edge(gbrush.faces, t["va"], t["vb"])
				if adj_e.size() >= 2:
					var f0: FaceData = gbrush.faces[adj_e[0]]
					var f1: FaceData = gbrush.faces[adj_e[1]]
					if f0 != null and f1 != null:
						var cap_e := _helper.compute_edge_max_radius_in_selection(
							gbrush.faces, ep_list, gi, f0, f1, t["va"], t["vb"], t["pull0"], t["pull1"]
						)
						if cap_e > MIN_RADIUS:
							t["max_radius"] = cap_e
							global_max = minf(global_max, cap_e)

	_max_radius = maxf(MIN_RADIUS, global_max if is_finite(global_max) else 2.0)
	var init_r := 0.2
	var init_s := 1 if _vertex_mode else 2
	if plugin != null and plugin.get("dock") != null:
		var dock = plugin.dock
		if dock.get("_bevel_radius_spin") != null:
			var sp_r := float(dock._bevel_radius_spin.value)
			if sp_r > 0.0 and sp_r < _max_radius * 0.85:
				init_r = sp_r
		if not _vertex_mode and dock.get("_bevel_segments_spin") != null:
			init_s = int(dock._bevel_segments_spin.value)
	radius = clampf(minf(init_r, _max_radius * 0.35), MIN_RADIUS, _max_radius)
	segments = clampi(init_s, MIN_SEGMENTS, MAX_SEGMENTS)
	typed_buf = ""
	_start_mouse = mouse_pos
	_start_radius = radius
	active = true

	_ensure_preview_node(root)
	_redraw_preview()
	if plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()
	return true


func cancel(plugin: Object = null) -> void:
	var was_active := active
	active = false
	_vertex_mode = false
	typed_buf = ""
	_targets.clear()
	_brush_ids.clear()
	if _preview_mi and is_instance_valid(_preview_mi):
		if _preview_mi.get_parent():
			_preview_mi.get_parent().remove_child(_preview_mi)
		_preview_mi.free()
	_preview_mi = null
	_preview_mesh = null
	if was_active and plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


func handle_input(
	plugin: Object, event: InputEvent, root: Node3D, _camera: Camera3D, mouse_pos: Vector2
) -> int:
	if not active:
		return EditorPlugin.AFTER_GUI_INPUT_PASS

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
				commit(plugin, root)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if _handle_numeric_key(kev):
				_redraw_preview()
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_STOP

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				segments = clampi(segments + 1, MIN_SEGMENTS, MAX_SEGMENTS)
				_redraw_preview()
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				segments = clampi(segments - 1, MIN_SEGMENTS, MAX_SEGMENTS)
				_redraw_preview()
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				cancel(plugin)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if mb.button_index == MOUSE_BUTTON_LEFT:
				commit(plugin, root)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_STOP

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if typed_buf == "":
			var speed := 0.0025 if mm.shift_pressed else 0.01
			var raw_r := _start_radius + (mouse_pos.x - _start_mouse.x) * speed
			if mm.ctrl_pressed:
				var snap_step: float = maxf(0.05, float(root.grid_snap) * 0.25) if root != null else 0.05
				raw_r = snappedf(raw_r, snap_step)
			radius = clampf(raw_r, MIN_RADIUS, _max_radius)
			_redraw_preview()
			if plugin and plugin.has_method("_update_hud_context"):
				plugin._update_hud_context()
		return EditorPlugin.AFTER_GUI_INPUT_STOP

	return EditorPlugin.AFTER_GUI_INPUT_STOP


func _handle_numeric_key(kev: InputEventKey) -> bool:
	var ch := ""
	if kev.keycode >= KEY_0 and kev.keycode <= KEY_9:
		ch = str(kev.keycode - KEY_0)
	elif kev.keycode >= KEY_KP_0 and kev.keycode <= KEY_KP_9:
		ch = str(kev.keycode - KEY_KP_0)
	elif kev.keycode == KEY_PERIOD or kev.keycode == KEY_KP_PERIOD:
		if not typed_buf.contains("."):
			ch = "."
	elif kev.keycode == KEY_BACKSPACE:
		if not typed_buf.is_empty():
			typed_buf = typed_buf.substr(0, typed_buf.length() - 1)
			if typed_buf.is_valid_float():
				radius = clampf(float(typed_buf), MIN_RADIUS, _max_radius)
			return true
		return false
	if ch == "":
		return false
	typed_buf += ch
	if typed_buf.is_valid_float():
		radius = clampf(float(typed_buf), MIN_RADIUS, _max_radius)
	return true


func commit(plugin: Object, root: Node3D) -> bool:
	if root == null or _targets.is_empty():
		cancel(plugin)
		return false
	var saved_radius := radius
	var saved_segments := segments
	var targets_copy := _targets.duplicate()
	var ids_copy := _brush_ids.duplicate()
	var before: Dictionary = HFUndoHelperType.capture_scope_or_state(root, ids_copy)
	var pre_state: Dictionary = before.get("state", {})
	var was_vertex := _vertex_mode
	var by_brush: Dictionary = {}
	for t in targets_copy:
		var bid: String = t["brush_id"]
		if not by_brush.has(bid):
			by_brush[bid] = []
		if was_vertex:
			(by_brush[bid] as Array).append(t["v"])
		else:
			(by_brush[bid] as Array).append([t["va"], t["vb"]])
	var count := 0
	for bid_key in by_brush:
		var bid := str(bid_key)
		var brush: DraftBrushType = root.find_brush_by_id(bid) as DraftBrushType
		if brush == null or not is_instance_valid(brush):
			continue
		var items: Array = by_brush[bid_key]
		var beveled: int = 0
		if was_vertex:
			if root.has_method("bevel_vertices_by_positions"):
				beveled = int(root.bevel_vertices_by_positions(bid, items, saved_segments, saved_radius))
		else:
			if root.has_method("bevel_edges_by_positions"):
				beveled = int(root.bevel_edges_by_positions(bid, items, saved_segments, saved_radius))
			else:
				var unique_verts: PackedVector3Array = _helper._get_unique_verts(brush.faces)
				for p in items:
					var vi_a := _find_closest_vert_idx(unique_verts, p[0])
					var vi_b := _find_closest_vert_idx(unique_verts, p[1])
					if vi_a >= 0 and vi_b >= 0 and vi_a != vi_b:
						if root.bevel_edge(bid, [vi_a, vi_b], saved_segments, saved_radius):
							beveled += 1
		if beveled > 0:
			count += beveled
			if brush.has_method("rebuild_preview"):
				brush.rebuild_preview()
			if root.has_method("tag_brush_dirty"):
				root.tag_brush_dirty(bid)
	cancel(plugin)
	if count > 0:
		if not pre_state.is_empty() and plugin != null and plugin.has_method("_get_undo_redo"):
			HFUndoHelperType.commit_completed(
				plugin._get_undo_redo(),
				root,
				"Bevel Vertex" if was_vertex else "Bevel Edge",
				pre_state,
				Callable(plugin, "_record_history"),
				before.get("scope_ids", [])
			)
		if plugin != null and plugin.get("dock") != null:
			var dock = plugin.dock
			if dock.get("_bevel_radius_spin") != null:
				dock._bevel_radius_spin.value = saved_radius
			if not was_vertex and dock.get("_bevel_segments_spin") != null:
				dock._bevel_segments_spin.value = saved_segments
			var msg_tpl := (
				HFTranslationType.t("Beveled {count} vertex/vertices (r={radius}, {segs} segs)")
				if was_vertex
				else HFTranslationType.t("Beveled {count} edge(s) (r={radius}, {segs} segs)")
			)
			dock.show_toast(
				msg_tpl.format({
					"count": count,
					"radius": "%.2f" % saved_radius,
					"segs": saved_segments,
				}),
				0
			)
		if root.get("vertex_system") != null:
			root.vertex_system.clear_selection()
		if plugin != null and plugin.has_method("_update_vertex_overlay"):
			plugin._update_vertex_overlay(root, plugin.get("last_3d_camera"))
		return true
	if plugin != null and plugin.get("dock") != null:
		plugin.dock.show_toast(
			HFTranslationType.t("Bevel failed — check vertex selection")
			if was_vertex
			else HFTranslationType.t("Bevel failed — check edge selection"),
			2
		)
	return false


static func _find_closest_vert_idx(verts: PackedVector3Array, target: Vector3, tol: float = 0.02) -> int:
	var best_i := -1
	var best_d := tol
	for i in range(verts.size()):
		var d := verts[i].distance_to(target)
		if d <= best_d:
			best_d = d
			best_i = i
	return best_i


static func _edge_pos_key(a: Vector3, b: Vector3) -> String:
	var ka := "%.3f,%.3f,%.3f" % [0.0 if absf(a.x) < 0.0005 else a.x, 0.0 if absf(a.y) < 0.0005 else a.y, 0.0 if absf(a.z) < 0.0005 else a.z]
	var kb := "%.3f,%.3f,%.3f" % [0.0 if absf(b.x) < 0.0005 else b.x, 0.0 if absf(b.y) < 0.0005 else b.y, 0.0 if absf(b.z) < 0.0005 else b.z]
	return (ka + "|" + kb) if ka < kb else (kb + "|" + ka)


func _append_edge_target(
	brush: DraftBrushType, bid: String, va: Vector3, vb: Vector3, hard_only: bool = false
) -> float:
	if va.distance_to(vb) < 0.005:
		return 0.0
	var adj: Array = _helper._find_faces_sharing_edge(brush.faces, va, vb)
	if adj.size() < 2:
		return 0.0
	var f0: FaceData = brush.faces[adj[0]]
	var f1: FaceData = brush.faces[adj[1]]
	if f0 == null or f1 == null:
		return 0.0
	f0.ensure_geometry()
	f1.ensure_geometry()
	if hard_only and f0.normal.dot(f1.normal) >= 0.99:
		return 0.0
	var unique_verts: PackedVector3Array = _helper._get_unique_verts(brush.faces)
	var centroid: Vector3 = _helper._compute_centroid(unique_verts)
	var edge_dir := (vb - va).normalized()
	var pull0: Vector3 = f0.normal.cross(edge_dir).normalized()
	var pull1: Vector3 = edge_dir.cross(f1.normal).normalized()
	if pull0.dot(centroid - va) < 0.0:
		pull0 = -pull0
	if pull1.dot(centroid - va) < 0.0:
		pull1 = -pull1
	var cap: float = _helper.compute_edge_max_radius(f0, f1, va, vb, pull0, pull1)
	if cap <= MIN_RADIUS:
		return 0.0
	_targets.append({
		"brush_id": bid,
		"brush": brush,
		"va": va,
		"vb": vb,
		"n0": f0.normal,
		"n1": f1.normal,
		"pull0": pull0,
		"pull1": pull1,
		"max_radius": cap,
	})
	if not _brush_ids.has(bid):
		_brush_ids.append(bid)
	return cap


func get_hud_status() -> String:
	if not active:
		return ""
	var r_txt := typed_buf if typed_buf != "" else ("%.2f" % radius)
	var title := HFTranslationType.t("Vertex Bevel") if _vertex_mode else HFTranslationType.t("Bevel")
	return HFTranslationType.t("{title} | Radius: {r} | Segs: {s} | Wheel: Segs | LMB/Enter: Apply | RMB/Esc: Cancel").format(
		{"title": title, "r": r_txt, "s": segments}
	)


func _ensure_preview_node(root: Node3D) -> void:
	if _preview_mi != null and is_instance_valid(_preview_mi):
		return
	_preview_mesh = ImmediateMesh.new()
	_preview_mat = StandardMaterial3D.new()
	_preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_preview_mat.albedo_color = Color(1.0, 0.78, 0.16, 1.0)
	_preview_mat.no_depth_test = true
	_preview_mat.render_priority = 12
	_preview_mi = MeshInstance3D.new()
	_preview_mi.name = "HFBevelPreview"
	_preview_mi.mesh = _preview_mesh
	_preview_mi.material_override = _preview_mat
	_preview_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(_preview_mi)


func _redraw_preview() -> void:
	if _preview_mesh == null:
		return
	_preview_mesh.clear_surfaces()
	if _targets.is_empty():
		return
	var by_brush: Dictionary = {}
	var brush_refs: Dictionary = {}
	var fallback_targets: Array = []
	for t in _targets:
		var bid: String = t["brush_id"]
		if not by_brush.has(bid):
			by_brush[bid] = []
			brush_refs[bid] = t["brush"]
		if _vertex_mode:
			(by_brush[bid] as Array).append(t["v"])
		else:
			(by_brush[bid] as Array).append([t["va"], t["vb"]])
	_preview_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for bid_key in by_brush:
		var brush: DraftBrushType = brush_refs[bid_key]
		if brush == null or not is_instance_valid(brush):
			continue
		var xf: Transform3D = brush.global_transform if brush.is_inside_tree() else brush.transform
		var res: Dictionary = (
			_helper.compute_beveled_vertices_faces(brush.faces, by_brush[bid_key], segments, radius)
			if _vertex_mode
			else _helper.compute_beveled_faces(brush.faces, by_brush[bid_key], segments, radius)
		)
		if bool(res.get("ok", false)):
			var seen_edges := {}
			for f in res.get("faces", []):
				if f == null:
					continue
				var verts: PackedVector3Array = f.local_verts
				var n := verts.size()
				for i in range(n):
					var va: Vector3 = verts[i]
					var vb: Vector3 = verts[(i + 1) % n]
					var ek := _edge_pos_key(va, vb)
					if seen_edges.has(ek):
						continue
					seen_edges[ek] = true
					_preview_mesh.surface_add_vertex(xf * va)
					_preview_mesh.surface_add_vertex(xf * vb)
		elif not _vertex_mode:
			for t in _targets:
				if str(t["brush_id"]) == str(bid_key):
					fallback_targets.append(t)
	for t in fallback_targets:
		var brush: DraftBrushType = t["brush"]
		if brush == null or not is_instance_valid(brush):
			continue
		var xf: Transform3D = brush.global_transform if brush.is_inside_tree() else brush.transform
		var r := minf(radius, float(t["max_radius"]))
		var arc_a: PackedVector3Array = _helper._compute_arc_general(t["va"], t["n0"], t["n1"], t["pull0"], t["pull1"], r, segments)
		var arc_b: PackedVector3Array = _helper._compute_arc_general(t["vb"], t["n0"], t["n1"], t["pull0"], t["pull1"], r, segments)
		for i in range(segments + 1):
			_preview_mesh.surface_add_vertex(xf * arc_a[i])
			_preview_mesh.surface_add_vertex(xf * arc_b[i])
		for i in range(segments):
			_preview_mesh.surface_add_vertex(xf * arc_a[i])
			_preview_mesh.surface_add_vertex(xf * arc_a[i + 1])
			_preview_mesh.surface_add_vertex(xf * arc_b[i])
			_preview_mesh.surface_add_vertex(xf * arc_b[i + 1])
	_preview_mesh.surface_end()
