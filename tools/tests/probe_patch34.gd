@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const HFConvexClipType = preload("res://addons/hammerforge/hf_convex_clip.gd")
const HFPluginKnifeToolType = preload("res://addons/hammerforge/plugin_knife_tool.gd")
const HFClipToolType = preload("res://addons/hammerforge/hf_clip_tool.gd")
const HFBevelSystemType = preload("res://addons/hammerforge/systems/hf_bevel_system.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


func _vkey(v: Vector3) -> String:
	return "%.3f,%.3f,%.3f" % [
		0.0 if absf(v.x) < 0.0005 else v.x,
		0.0 if absf(v.y) < 0.0005 else v.y,
		0.0 if absf(v.z) < 0.0005 else v.z,
	]


func _edge_key(a: Vector3, b: Vector3) -> String:
	var ka := _vkey(a)
	var kb := _vkey(b)
	return (ka + "|" + kb) if ka < kb else (kb + "|" + ka)


func _check_watertight_manifold(faces: Array) -> Dictionary:
	var edge_counts: Dictionary = {}
	for f in faces:
		if f == null or f.local_verts.size() < 3:
			continue
		var n: int = f.local_verts.size()
		for i in range(n):
			var ek := _edge_key(f.local_verts[i], f.local_verts[(i + 1) % n])
			edge_counts[ek] = int(edge_counts.get(ek, 0)) + 1
	var open_edges := 0
	var non_manifold := 0
	for k in edge_counts:
		var c := int(edge_counts[k])
		if c == 1:
			open_edges += 1
		elif c > 2:
			non_manifold += 1
	return {
		"ok": open_edges == 0 and non_manifold == 0,
		"open": open_edges,
		"non_manifold": non_manifold,
	}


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


class MockCutPlugin extends RefCounted:
	var dock = null
	var last_3d_camera: Camera3D = null
	var switched_submode: String = ""
	var cut_target_ids: Array[String] = []
	var exited_restore: bool = false
	var exited_count: int = 0
	var last_edit_mode: String = ""

	func get_cut_target_brush_ids() -> Array[String]:
		return cut_target_ids.duplicate()

	func set_cut_target_brush_ids(ids: Array) -> void:
		cut_target_ids.clear()
		for raw in ids:
			cut_target_ids.append(str(raw))

	func enter_cut_submode(submode: String, _root: Node3D = null) -> void:
		switched_submode = submode

	func exit_cut_mode(_root: Node3D = null, restore_sel: bool = true) -> void:
		exited_count += 1
		exited_restore = restore_sel

	func set_edit_submode(mode_name: String, _root: Node = null) -> void:
		last_edit_mode = mode_name

	func _update_hud_context() -> void:
		pass


func _run() -> void:
	# T1: Version & direct .po loading
	var rel := HFVersionType.release(true)
	var exp_disp := "%s-%s" % [rel, HFVersionType.DEV_BUILD] if HFVersionType.DEV_BUILD != "" else rel
	_check(HFVersionType.display(true) == exp_disp, "T1.1 HFVersion.display() is %s" % exp_disp)

	HFTranslationType.apply_language("zh_CN")
	var tl_zh := HFTranslationType.t("Texture Lock (keep UV aligned when moving/resizing brushes)")
	_check(tl_zh == "纹理锁定（移动或缩放笔刷时保持 UV 对齐）", "T1.2 Texture Lock tooltip translated directly from zh_CN.po")
	var vb_zh := HFTranslationType.t("Vertex Bevel")
	_check(vb_zh == "顶点倒角", "T1.3 Vertex Bevel translated from zh_CN.po")
	var zoom_zh := HFTranslationType.t("Zoom Out")
	_check(zoom_zh == "缩小", "T1.4 Zoom Out translated from zh_CN.po")
	var knife_zh := HFTranslationType.t("Knife cut through: {n} brush(es) split")
	_check(knife_zh == "切刀穿透完成：已切分 {n} 个笔刷", "T1.5 New Knife through toast translated")

	# T2: HFConvexClip.split() cap guarantee & outward winding
	var lr := LevelRootType.new()
	get_root().add_child(lr)
	if lr.draft_brushes_node == null:
		lr._ready()
	var b_clip := _make_box_brush(lr, Vector3(0, 1, 0), Vector3(4, 2, 4))
	var split_ok := HFConvexClipType.split(b_clip.get_faces(), Plane(Vector3.RIGHT, 0.0))
	var front_ok: Array = split_ok["front"]
	var back_ok: Array = split_ok["back"]
	var mf_front := _check_watertight_manifold(front_ok)
	var mf_back := _check_watertight_manifold(back_ok)
	_check(front_ok.size() == 6 and back_ok.size() == 6 and mf_front["ok"] and mf_back["ok"], "T2.1 HFConvexClip.split yields closed watertight halves")
	var origins_clip: Dictionary = split_ok["origins"]
	var cap_winding_ok := true
	for f in front_ok:
		if not origins_clip.has(f):
			cap_winding_ok = cap_winding_ok and f.normal.dot(Vector3.LEFT) > 0.99
	for f in back_ok:
		if not origins_clip.has(f):
			cap_winding_ok = cap_winding_ok and f.normal.dot(Vector3.RIGHT) > 0.99
	_check(cap_winding_ok, "T2.2 HFConvexClip.split front/back caps face outward")

	# Degenerate open face set crossing a plane produces no cap ring -> must abort instead of hollow brush
	var deg_f1 := FaceDataType.new()
	deg_f1.local_verts = PackedVector3Array([Vector3(-1, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0)])
	deg_f1.ensure_geometry()
	var deg_split := HFConvexClipType.split([deg_f1], Plane(Vector3.RIGHT, 0.0))
	_check(deg_split["front"].is_empty() and deg_split["back"].is_empty(), "T2.3 HFConvexClip.split aborts when cap ring is degenerate (<3 pts)")

	# T3: Knife overhaul (TB/S2H defaults, coplanar 3-pt through cut, multi-brush, keys, undo, concave surface cut)
	var cam := Camera3D.new()
	get_root().add_child(cam)
	cam.global_position = Vector3(0, 6, 8)
	cam.look_at(Vector3(0, 1, 0), Vector3.UP)

	var mock := MockCutPlugin.new()
	mock.last_3d_camera = cam
	var kn := HFPluginKnifeToolType.new()
	kn.start(mock, lr, cam, Vector2.ZERO, true)
	_check(kn.cut_through == true, "T3.1 Knife defaults to cut_through=true from Object mode")

	# Coplanar 3 points on top face (+Y): plane must NOT lie flat on +Y!
	var pl_coplanar: Variant = HFPluginKnifeToolType.compute_through_plane(
		[Vector3(-1, 2, -1), Vector3(0, 2, 0.5), Vector3(1, 2, -1)],
		cam,
		Vector3.UP
	)
	_check(
		pl_coplanar is Plane and absf((pl_coplanar as Plane).normal.dot(Vector3.UP)) < 0.9,
		"T3.2 Coplanar 3-pt through cut avoids flat face-parallel plane"
	)

	# Multi-brush through cut splits 2 pre-selected brushes into 4 solids simultaneously
	var mb1 := _make_box_brush(lr, Vector3(10, 1, 0), Vector3(2, 2, 4))
	var mb2 := _make_box_brush(lr, Vector3(10, 1, 6), Vector3(2, 2, 4))
	mock.set_cut_target_brush_ids([str(mb1.brush_id), str(mb2.brush_id)])
	kn.points = [
		{"world": Vector3(10, 2, -2), "local": Vector3(0, 1, -2), "brush_id": str(mb1.brush_id), "face_idx": 0, "snap_kind": "face", "face_normal": Vector3.UP},
		{"world": Vector3(10, 2, 8), "local": Vector3(0, 1, 2), "brush_id": str(mb2.brush_id), "face_idx": 0, "snap_kind": "face", "face_normal": Vector3.UP},
	]
	var before_cnt := lr.get_all_draft_brushes().size()
	var cut_ok := kn.commit(mock, lr, cam)
	var after_cnt := lr.get_all_draft_brushes().size()
	_check(cut_ok and after_cnt == before_cnt + 2, "T3.3 Multi-brush through cut splits 2 brushes into 4 solids (+2 delta, got +%d)" % (after_cnt - before_cnt))
	_check(kn.active and mock.cut_target_ids.is_empty(), "T3.4 Knife stays active and clears target IDs after cutting (no auto-select)")

	# Keyboard passthrough checks
	kn.points.clear()
	var kev_cz := InputEventKey.new()
	kev_cz.pressed = true
	kev_cz.ctrl_pressed = true
	kev_cz.keycode = KEY_Z
	_check(kn.handle_input(mock, kev_cz, lr, cam, Vector2.ZERO) == EditorPlugin.AFTER_GUI_INPUT_PASS, "T3.5 Ctrl+Z passes through when Knife has no points")

	var kev_1 := InputEventKey.new()
	kev_1.pressed = true
	kev_1.keycode = KEY_1
	_check(kn.handle_input(mock, kev_1, lr, cam, Vector2.ZERO) == EditorPlugin.AFTER_GUI_INPUT_PASS, "T3.6 Unhandled key (1) passes through Knife")

	var kev_c := InputEventKey.new()
	kev_c.pressed = true
	kev_c.keycode = KEY_C
	kn.cut_through = false
	_check(kn.handle_input(mock, kev_c, lr, cam, Vector2.ZERO) == EditorPlugin.AFTER_GUI_INPUT_STOP and kn.cut_through == true, "T3.7 C key inside Knife switches to unified Through mode")
	kn.cancel(mock)

	# Concave surface split decomposes into convex faces with outward normals
	var bs := _make_box_brush(lr, Vector3(30, 1, 0), Vector3(4, 2, 4))
	var top_fi := -1
	for fi in range(bs.faces.size()):
		if bs.faces[fi].normal.dot(Vector3.UP) > 0.9:
			top_fi = fi
			break
	var concave_line := PackedVector3Array([
		Vector3(-2, 1, 0),
		Vector3(0.5, 1, -0.8),
		Vector3(-0.5, 1, 0.8),
		Vector3(2, 1, 0),
	])
	var new_fis := HFPluginKnifeToolType.split_face_along_polyline_indices(bs, top_fi, concave_line)
	var all_outward_up := not new_fis.is_empty()
	var all_convex := not new_fis.is_empty()
	for nfi in new_fis:
		var nf: FaceDataType = bs.faces[nfi]
		nf.ensure_geometry()
		if nf.normal.dot(Vector3.UP) < 0.99:
			all_outward_up = false
		if nf.local_verts.size() > 3:
			var o := nf.local_verts[0]
			var au := (nf.local_verts[1] - o).normalized()
			var av := nf.normal.cross(au).normalized()
			var p2 := PackedVector2Array()
			for v in nf.local_verts:
				p2.append(Vector2((v - o).dot(au), (v - o).dot(av)))
			if not HFPluginKnifeToolType._is_polygon_convex_2d(p2):
				all_convex = false
	_check(all_outward_up and all_convex, "T3.8 Concave surface split yields strictly convex outward-facing faces (count=%d)" % new_fis.size())

	# Surface cut via commit auto-switches to Face mode without restoring old object selection
	var bs2 := _make_box_brush(lr, Vector3(40, 1, 0), Vector3(4, 2, 4))
	var top_fi2 := -1
	for fi in range(bs2.faces.size()):
		if bs2.faces[fi].normal.dot(Vector3.UP) > 0.9:
			top_fi2 = fi
			break
	var mock_surf := MockCutPlugin.new()
	var kn_s := HFPluginKnifeToolType.new()
	kn_s.start(mock_surf, lr, cam, Vector2.ZERO, false)
	kn_s.points = [
		{"world": Vector3(38, 2, 0), "local": Vector3(-2, 1, 0), "brush_id": str(bs2.brush_id), "face_idx": top_fi2, "snap_kind": "edge", "face_normal": Vector3.UP},
		{"world": Vector3(42, 2, 0), "local": Vector3(2, 1, 0), "brush_id": str(bs2.brush_id), "face_idx": top_fi2, "snap_kind": "edge", "face_normal": Vector3.UP},
	]
	var surf_ok := kn_s.commit(mock_surf, lr, cam)
	_check(surf_ok and mock_surf.exited_count == 1 and mock_surf.exited_restore == false and mock_surf.last_edit_mode == "face", "T3.9 Surface cut auto-exits Cut (no object restore) and enters Face mode")

	# T4: HFClipTool multi-brush & Ctrl+Z passthrough
	var cb1 := _make_box_brush(lr, Vector3(-20, 1, 0), Vector3(2, 2, 4))
	var cb2 := _make_box_brush(lr, Vector3(-20, 1, 6), Vector3(2, 2, 4))
	var clip := HFClipToolType.new()
	clip.root = lr
	clip.selection_source = func(): return [cb1, cb2]
	clip.set_view_axis(Vector3.UP)
	var kev_clip_cz := InputEventKey.new()
	kev_clip_cz.pressed = true
	kev_clip_cz.ctrl_pressed = true
	kev_clip_cz.keycode = KEY_Z
	_check(clip.handle_keyboard(kev_clip_cz) == EditorPlugin.AFTER_GUI_INPUT_PASS, "T4.1 Clip Ctrl+Z passes through when no points placed")
	var pre_clip_cnt := lr.get_all_draft_brushes().size()
	clip.add_point(Vector3(-20, 2, -2))
	clip.add_point(Vector3(-20, 2, 8))
	var clip_applied := clip.apply()
	var post_clip_cnt := lr.get_all_draft_brushes().size()
	_check(clip_applied and post_clip_cnt == pre_clip_cnt + 2, "T4.2 HFClipTool splits 2 pre-selected brushes into 4 solids")

	# T5: Vertex Bevel multi-segment Bezier triangle patch (ZERO 5/6-gons!)
	var bevel := HFBevelSystemType.new(lr)
	var bv_box := _make_box_brush(lr, Vector3(-40, 1, 0), Vector3(4, 4, 4))
	var v_corner := Vector3(2, 2, 2)
	var r1 := bevel.compute_beveled_vertices_faces(bv_box.get_faces(), [v_corner], 1, 0.8)
	_check(bool(r1["ok"]) and r1["faces"].size() == 7, "T5.1 Vertex bevel seg=1 yields 7 faces (6 sides + 1 triangle)")

	var all_segs_clean := true
	for seg_raw in [2, 3, 4]:
		var seg: int = int(seg_raw)
		var rs := bevel.compute_beveled_vertices_faces(bv_box.get_faces(), [v_corner], seg, 0.8)
		var faces_s: Array = rs.get("faces", [])
		var expected_faces: int = 6 + seg * seg
		var tri_count := 0
		var bad_poly := 0
		for f in faces_s:
			var vc: int = f.local_verts.size()
			if vc == 3:
				tri_count += 1
			elif vc >= 5 and f.smoothing_group == 1:
				bad_poly += 1
		var mf := _check_watertight_manifold(faces_s)
		var convex: bool = HFConvexClipType.is_convex_solid(faces_s, HFConvexClipType.interior_point(faces_s))
		var ok_s: bool = bool(rs["ok"]) and faces_s.size() == expected_faces and tri_count == seg * seg and bad_poly == 0 and bool(mf["ok"]) and convex
		if not ok_s:
			print("  [DETAIL] seg=%d ok=%s faces=%d/%d tris=%d bad=%d mf=%s convex=%s" % [seg, str(rs["ok"]), faces_s.size(), expected_faces, tri_count, bad_poly, str(mf), str(convex)])
			all_segs_clean = false
	_check(all_segs_clean, "T5.2 Vertex bevel seg=2,3,4 produce exact N*N triangles, zero 5/6-gons, watertight & convex")

	# Multi-vertex simultaneous bevel (2 opposite corners)
	var rm := bevel.compute_beveled_vertices_faces(bv_box.get_faces(), [Vector3(2, 2, 2), Vector3(-2, 2, -2)], 2, 0.6)
	var faces_m: Array = rm.get("faces", [])
	var mf_m := _check_watertight_manifold(faces_m)
	var cv_m := HFConvexClipType.is_convex_solid(faces_m, HFConvexClipType.interior_point(faces_m))
	_check(bool(rm["ok"]) and faces_m.size() == 6 + 2 * 4 and bool(mf_m["ok"]) and cv_m, "T5.3 Multi-vertex bevel (2 corners, seg=2) yields 14 watertight convex faces")

	if _fails.is_empty():
		print("ALL PATCH 34 CHECKS PASSED")
		quit(0)
	else:
		print("PATCH 34 FAILED: ", _fails)
		quit(1)
