@tool
extends SceneTree

const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const HFKnifeToolType = preload("res://addons/hammerforge/plugin_knife_tool.gd")
const HFEditModeOverlayType = preload("res://addons/hammerforge/ui/hf_edit_mode_overlay.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFShortcutOverlayType = preload("res://addons/hammerforge/ui/hf_shortcut_overlay.gd")
const HFBrushSystemType = preload("res://addons/hammerforge/systems/hf_brush_system.gd")
const HFSolidMeasureType = preload("res://addons/hammerforge/hf_solid_measure.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: " + label)


func _make_face(verts: Array) -> FaceDataType:
	var f := FaceDataType.new()
	var pv := PackedVector3Array()
	for v in verts:
		pv.append(v)
	f.local_verts = pv
	f.ensure_geometry()
	return f


func _make_box_brush(sz: Vector3, bid: String, parent_node: Node, pos: Vector3 = Vector3.ZERO) -> DraftBrushType:
	var b := DraftBrushType.new()
	b.brush_id = bid
	b.shape = DraftBrushType.BrushShape.BOX
	b.size = sz
	parent_node.add_child(b)
	b.global_position = pos
	b._update_visuals()
	return b


class _MockRoot extends Node3D:
	signal face_selection_changed

	var grid_snap := 0.5
	var brushes: Array = []
	var face_selection: Dictionary = {}
	var vertex_system = null

	func find_brush_by_id(bid: String) -> Node:
		for b in brushes:
			if b != null and is_instance_valid(b) and str(b.brush_id) == bid:
				return b
		return null

	func get_all_draft_brushes() -> Array:
		return brushes

	func tag_brush_dirty(_bid: String) -> void:
		pass

	func pick_face(camera: Camera3D, mouse_pos: Vector2) -> Dictionary:
		var ro := camera.project_ray_origin(mouse_pos)
		var rd := camera.project_ray_normal(mouse_pos)
		for b in brushes:
			if b == null or not is_instance_valid(b):
				continue
			for fi in range(b.faces.size()):
				var f: FaceDataType = b.faces[fi]
				if f == null:
					continue
				f.ensure_geometry()
				if f.normal.y > 0.9:
					var pl := Plane((b.global_transform.basis * f.normal).normalized(), b.global_transform * f.local_verts[0])
					var ip = pl.intersects_ray(ro, rd)
					if ip is Vector3:
						return {"brush": b, "face_idx": fi, "position": ip}
		return {}


class _MockPlugin extends RefCounted:
	var active_root: Node = null
	var dock = null
	var last_3d_camera: Camera3D = null
	var _viewport_overlay_host: Control = null
	var _context_toolbar = null
	var overlay_updates := 0
	var hud_updates := 0
	var split_marked := false
	var target_ids: Array[String] = []

	func _get_level_root() -> Node:
		return active_root

	func update_overlays() -> void:
		overlay_updates += 1

	func _update_hud_context() -> void:
		hud_updates += 1

	func mark_cut_split_performed() -> void:
		split_marked = true

	func get_cut_target_brush_ids() -> Array[String]:
		return target_ids.duplicate()

	func set_cut_target_brush_ids(ids: Array) -> void:
		target_ids.clear()
		for id in ids:
			target_ids.append(str(id))


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version & roadmap doc
	_check(HFVersionType.DEV_BUILD == "p42", "HFVersion.DEV_BUILD == p42")
	var doc_path := "D:/Project/Godot/HammerForge-Next/docs/dev/ROADMAP_2_0_POLYMESH.md"
	var doc_txt := FileAccess.get_file_as_string(doc_path)
	_check(not doc_txt.is_empty(), "ROADMAP_2_0_POLYMESH.md exists")
	_check(doc_txt.contains("PolyMesh") and doc_txt.contains("Half-Edge"), "Roadmap mentions PolyMesh and Half-Edge")

	# 2. Pure Through-Cut API removal & always-through enforcement
	var kt := HFKnifeToolType.new()
	_check(not ("_overlay_2d" in kt), "Knife has no _overlay_2d")
	_check(not kt.has_method("is_surface_closed"), "Knife has no is_surface_closed")
	_check(not kt.has_method("split_face_with_closed_loop"), "Knife has no split_face_with_closed_loop")
	_check(not kt.has_method("split_face_along_polyline"), "Knife has no split_face_along_polyline")
	_check(not kt.has_method("split_face_extending_polyline"), "Knife has no split_face_extending_polyline")

	var knife_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_knife_tool.gd")
	_check(not knife_src.contains("_Knife2DOverlay"), "Knife source has no _Knife2DOverlay")

	var cam := Camera3D.new()
	cam.look_at_from_position(Vector3(0, 6, 8), Vector3.ZERO, Vector3.UP)
	root.add_child(cam)

	var mr := _MockRoot.new()
	root.add_child(mr)
	var mp := _MockPlugin.new()
	mp.active_root = mr
	mp.last_3d_camera = cam

	var ok_start := kt.start(mp, mr, cam, Vector2.ZERO, false)
	_check(ok_start, "Knife start succeeds")
	_check(kt.cut_through == true, "Knife start(..., false) stays pure Through mode")
	var odata: Dictionary = kt.get_2d_overlay_data()
	_check(bool(odata.get("active", false)) == true, "get_2d_overlay_data reports active")
	_check(odata.has("points") and odata.has("hover_snap") and odata.has("dragging_pt_idx") and odata.has("hover_handle_idx"), "get_2d_overlay_data exposes required keys")

	# 3. MMB / RMB orbit redraw notifications (fixes orbit freeze)
	mp.overlay_updates = 0
	var mmb_motion := InputEventMouseMotion.new()
	mmb_motion.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	mmb_motion.position = Vector2(200, 180)
	var r_mmb := kt.handle_input(mp, mmb_motion, mr, cam, mmb_motion.position)
	_check(r_mmb == EditorPlugin.AFTER_GUI_INPUT_PASS, "MMB motion passes through to Godot camera")
	_check(mp.overlay_updates >= 1, "MMB motion requests live overlay redraw")

	var rmb_down := InputEventMouseButton.new()
	rmb_down.button_index = MOUSE_BUTTON_RIGHT
	rmb_down.pressed = true
	rmb_down.position = Vector2(200, 180)
	kt.handle_input(mp, rmb_down, mr, cam, rmb_down.position)
	mp.overlay_updates = 0
	var rmb_motion := InputEventMouseMotion.new()
	rmb_motion.button_mask = MOUSE_BUTTON_MASK_RIGHT
	rmb_motion.position = Vector2(220, 195)
	var r_rmb := kt.handle_input(mp, rmb_motion, mr, cam, rmb_motion.position)
	_check(r_rmb == EditorPlugin.AFTER_GUI_INPUT_PASS, "RMB drag passes through to Godot camera")
	_check(mp.overlay_updates >= 1, "RMB drag requests live overlay redraw")
	kt.cancel(mp)

	# 4. Real LevelRoot Through commit splits brush cleanly into 2 and clears selection
	var lr := LevelRootType.new()
	root.add_child(lr)
	var b_split: DraftBrushType = lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4, 2, 4),
		"center": Vector3.ZERO,
	}) as DraftBrushType
	_check(b_split != null, "LevelRoot creates box brush")
	if b_split != null:
		var bid := str(b_split.brush_id)
		var count_before: int = lr.get_all_draft_brushes().size()
		var kt2 := HFKnifeToolType.new()
		mp.active_root = lr
		mp.split_marked = false
		kt2.start(mp, lr, cam, Vector2.ZERO, true)
		kt2.points = [
			{"world": Vector3(0, 1, -2), "local": Vector3(0, 1, -2), "brush_id": bid, "face_idx": 0, "snap_kind": "edge", "face_normal": Vector3.UP},
			{"world": Vector3(0, 1, 2), "local": Vector3(0, 1, 2), "brush_id": bid, "face_idx": 0, "snap_kind": "edge", "face_normal": Vector3.UP},
		]
		var did_cut := kt2.commit(mp, lr, cam)
		_check(did_cut, "Through commit splits box brush")
		_check(lr.get_all_draft_brushes().size() == count_before + 1, "Brush count increased by 1 after split")
		_check(mp.split_marked, "mark_cut_split_performed called after split")
		kt2.cancel(mp)
	mp.active_root = mr

	# 5. Live per-frame reprojection & high-contrast face selection overlay checks
	var ov_src := FileAccess.get_file_as_string("res://addons/hammerforge/ui/hf_edit_mode_overlay.gd")
	_check(ov_src.contains("_draw_knife_overlay(plugin, viewport_control, camera)"), "HFEditModeOverlay draws live knife overlay")
	_check(ov_src.contains("static func _draw_knife_overlay"), "HFEditModeOverlay defines _draw_knife_overlay")
	_check(ov_src.contains("5.6, halo_col"), "Face selection outline uses bold 5.6px dark halo")
	_check(ov_src.contains("Color(1.0, 0.97, 0.86, 0.88 * alpha)"), "Face selection outline uses bright cream inner core")
	var face_ov_src := FileAccess.get_file_as_string("res://addons/hammerforge/hf_face_selection_overlay.gd")
	_check(face_ov_src.contains("Color(1.0, 0.78, 0.20, 0.36)"), "Selected face fill uses high-contrast 0.36 alpha gold-amber")
	var sp_a := cam.unproject_position(Vector3(0, 1, 0))
	cam.look_at_from_position(Vector3(4, 6, 6), Vector3.ZERO, Vector3.UP)
	var sp_b := cam.unproject_position(Vector3(0, 1, 0))
	_check(sp_a.distance_to(sp_b) > 1.0, "Camera orbit immediately updates live unprojection")

	# 6. End-to-end merge_selected_coplanar_faces() on real DraftBrush + orphan collinear vertex pruning
	var b_m := _make_box_brush(Vector3(2, 2, 2), "merge_box", mr, Vector3.ZERO)
	mr.brushes = [b_m]
	var bs := HFBrushSystemType.new(mr)
	var top_i := -1
	var pos_z_i := -1
	var neg_z_i := -1
	for fi in range(b_m.faces.size()):
		var f: FaceDataType = b_m.faces[fi]
		f.ensure_geometry()
		if f.normal.y > 0.9:
			top_i = fi
		elif f.normal.z > 0.9:
			pos_z_i = fi
		elif f.normal.z < -0.9:
			neg_z_i = fi
	_check(top_i >= 0 and pos_z_i >= 0 and neg_z_i >= 0, "Located top/+Z/-Z faces on box")
	# Split top face into 2 coplanar rectangles along X=0
	var top_tmpl: Dictionary = b_m.faces[top_i].to_dict()
	var left_top := FaceDataType.from_dict(top_tmpl)
	left_top.local_verts = PackedVector3Array([Vector3(-1, 1, -1), Vector3(0, 1, -1), Vector3(0, 1, 1), Vector3(-1, 1, 1)])
	left_top.ensure_geometry()
	var right_top := FaceDataType.from_dict(top_tmpl)
	right_top.local_verts = PackedVector3Array([Vector3(0, 1, -1), Vector3(1, 1, -1), Vector3(1, 1, 1), Vector3(0, 1, 1)])
	right_top.ensure_geometry()
	# Insert collinear midpoints onto adjacent +Z and -Z side faces simulating a prior split/loop cut
	_insert_midpoint_on_top_edge(b_m.faces[pos_z_i], Vector3(0, 1, 1))
	_insert_midpoint_on_top_edge(b_m.faces[neg_z_i], Vector3(0, 1, -1))
	var old_pos_z := b_m.faces[pos_z_i]
	var old_neg_z := b_m.faces[neg_z_i]
	b_m.faces.remove_at(top_i)
	b_m.faces.insert(top_i, right_top)
	b_m.faces.insert(top_i, left_top)
	_check(b_m.faces.size() == 7, "Split box has 7 faces before merge")
	_check(old_pos_z.local_verts.size() == 5 and old_neg_z.local_verts.size() == 5, "Adjacent faces carry collinear midpoints before merge")
	mr.face_selection = {"merge_box": [top_i, top_i + 1]}
	var mres: Dictionary = bs.merge_selected_coplanar_faces()
	_check(bool(mres.get("ok", false)) == true, "merge_selected_coplanar_faces succeeds without typed-array crash: " + str(mres))
	_check(int(mres.get("removed_faces", 0)) == 1, "merge_selected_coplanar_faces removed 1 face")
	_check(b_m.faces.size() == 6, "Merged box is back to 6 faces (got %d)" % b_m.faces.size())
	_check(old_pos_z.local_verts.size() == 4 and old_neg_z.local_verts.size() == 4, "Orphan collinear midpoints pruned from adjacent side faces")
	_check(HFSolidMeasureType.open_edge_count(b_m.faces) == 0, "Merged box remains a closed solid")

	# 6b. L-shaped 3-quad concave coplanar set exercises greedy convex fallback on real DraftBrush
	var b_l := _make_box_brush(Vector3(2, 2, 2), "merge_l_box", mr, Vector3(6, 0, 0))
	mr.brushes = [b_l]
	var l_top_i := -1
	for fi in range(b_l.faces.size()):
		b_l.faces[fi].ensure_geometry()
		if b_l.faces[fi].normal.y > 0.9:
			l_top_i = fi
			break
	var l_tmpl: Dictionary = b_l.faces[l_top_i].to_dict()
	var q1 := FaceDataType.from_dict(l_tmpl)
	q1.local_verts = PackedVector3Array([Vector3(-1, 1, -1), Vector3(0, 1, -1), Vector3(0, 1, 0), Vector3(-1, 1, 0)])
	q1.ensure_geometry()
	var q2 := FaceDataType.from_dict(l_tmpl)
	q2.local_verts = PackedVector3Array([Vector3(0, 1, -1), Vector3(1, 1, -1), Vector3(1, 1, 0), Vector3(0, 1, 0)])
	q2.ensure_geometry()
	var q3 := FaceDataType.from_dict(l_tmpl)
	q3.local_verts = PackedVector3Array([Vector3(-1, 1, 0), Vector3(0, 1, 0), Vector3(0, 1, 1), Vector3(-1, 1, 1)])
	q3.ensure_geometry()
	var q4 := FaceDataType.from_dict(l_tmpl)
	q4.local_verts = PackedVector3Array([Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(1, 1, 1), Vector3(0, 1, 1)])
	q4.ensure_geometry()
	b_l.faces.remove_at(l_top_i)
	b_l.faces.insert(l_top_i, q4)
	b_l.faces.insert(l_top_i, q3)
	b_l.faces.insert(l_top_i, q2)
	b_l.faces.insert(l_top_i, q1)
	mr.face_selection = {"merge_l_box": [l_top_i, l_top_i + 1, l_top_i + 2]}
	var lres: Dictionary = bs.merge_selected_coplanar_faces()
	_check(bool(lres.get("ok", false)) == true, "Greedy convex fallback succeeds on L-shaped 3-quad set: " + str(lres))
	_check(int(lres.get("removed_faces", 0)) == 1, "L-shaped 3-quad set merges 1 adjacent pair into 2 quads")
	_check(b_l.faces.size() == 8, "L-shaped brush has 8 faces after merge (5 sides + 1 unselected + 2 merged), got %d" % b_l.faces.size())
	_check(HFSolidMeasureType.open_edge_count(b_l.faces) == 0, "L-shaped merged brush remains closed solid")

	# 7. Context toolbar & ShortcutOverlay checks
	var tb := HFContextToolbarType.new()
	root.add_child(tb)
	tb.update_state({"has_root": true, "cut_mode": true, "knife_through": true, "knife_keep": 0, "knife_angle_snap": 15, "knife_cross_brush": false, "knife_points": 0})
	_check(tb.find_child("CutModeTray", true, false) == null, "CutModeTray removed from toolbar")
	_check(tb.find_child("CutModeThroughBtn", true, false) == null, "CutModeThroughBtn removed from toolbar")
	_check(tb.find_child("CutModeSurfaceBtn", true, false) == null, "CutModeSurfaceBtn removed from toolbar")
	var keep_box := tb.find_child("KnifeKeepBox", true, false) as Control
	var cross_btn := tb.find_child("KnifeCrossBrushBtn", true, false) as Control
	_check(keep_box != null and keep_box.visible, "KnifeKeepBox stays visible in Cut context")
	_check(cross_btn != null and cross_btn.visible, "KnifeCrossBrushBtn stays visible in Cut context")
	tb.free()

	var desc := HFShortcutOverlayType.mode_descriptor({"knife_active": true, "knife_through": false})
	_check(str(desc.get("key", "")) == "cut_through" and str(desc.get("title", "")) == "Knife Cut", "ShortcutOverlay always reports Knife Cut")
	var scs := HFShortcutOverlayType.shortcuts_for_mode("cut_through")
	var has_surface_hint := false
	for row in scs:
		if str(row[1]).contains("Surface"):
			has_surface_hint = true
	_check(not has_surface_hint, "cut_through shortcuts have no Surface Mode entry")

	lr.free()
	b_l.free()
	b_m.free()
	mr.free()
	cam.free()

	print("PROBE_PATCH42: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _insert_midpoint_on_top_edge(face: FaceDataType, mid_pt: Vector3) -> void:
	var lv := face.local_verts.duplicate()
	var n := lv.size()
	for i in range(n):
		var a := lv[i]
		var b := lv[(i + 1) % n]
		if absf(a.y - mid_pt.y) < 0.01 and absf(b.y - mid_pt.y) < 0.01:
			lv.insert(i + 1, mid_pt)
			face.local_verts = lv
			face.ensure_geometry()
			return
