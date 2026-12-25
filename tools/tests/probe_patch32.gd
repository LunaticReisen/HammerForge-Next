@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const HFBevelSystemType = preload("res://addons/hammerforge/systems/hf_bevel_system.gd")
const HFConvexClipType = preload("res://addons/hammerforge/hf_convex_clip.gd")
const HFEditModeOverlayType = preload("res://addons/hammerforge/ui/hf_edit_mode_overlay.gd")
const HFFaceSelectionOverlayType = preload("res://addons/hammerforge/hf_face_selection_overlay.gd")
const HFPluginOverlaysType = preload("res://addons/hammerforge/plugin_overlays.gd")
const HFBlendRecipeDrawerType = preload("res://addons/hammerforge/ui/hf_blend_recipe_drawer.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFHiddenFaceSearchType = preload("res://addons/hammerforge/hf_hidden_face_search.gd")
const HFHiddenFacesType = preload("res://addons/hammerforge/hf_hidden_faces.gd")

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
		"edges": edge_counts.size(),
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


class MockOverlayPlugin extends Node:
	var _vertex_overlay_mesh: MeshInstance3D = null
	var _vertex_overlay_imesh: ImmediateMesh = null
	var _vertex_mode: bool = true


func _run() -> void:
	# 1. Version check
	var rel := HFVersionType.release(true)
	var exp_disp := "%s-%s" % [rel, HFVersionType.DEV_BUILD] if HFVersionType.DEV_BUILD != "" else rel
	_check(HFVersionType.display(true) == exp_disp, "T1.1 HFVersion.display() is %s" % exp_disp)

	var lr := LevelRootType.new()
	get_root().add_child(lr)
	if lr.draft_brushes_node == null:
		lr._ready()

	# 2. Bevel single edge (segments = 1, 2, 4) — watertight manifold, strictly convex, proper end caps
	var bevel_sys := HFBevelSystemType.new(lr)
	for segs in [1, 2, 4]:
		var b := _make_box_brush(lr, Vector3(0, 0, 0), Vector3(4, 4, 4))
		# Top-front edge along X: (-2, 2, 2) -> (2, 2, 2)
		var res := bevel_sys.compute_beveled_faces(
			b.faces, [[Vector3(-2, 2, 2), Vector3(2, 2, 2)]], segs, 0.6
		)
		var ok := bool(res.get("ok", false))
		var out_faces: Array = res.get("faces", [])
		var mf := _check_watertight_manifold(out_faces)
		var convex := ok and HFConvexClipType.is_convex_solid(out_faces, HFConvexClipType.interior_point(out_faces))
		var max_cap_verts := 0
		for f in out_faces:
			if f != null and absf(f.normal.x) > 0.99:
				max_cap_verts = maxi(max_cap_verts, f.local_verts.size())
		_check(
			ok and convex and bool(mf["ok"]) and max_cap_verts == 4 + segs,
			"T2.1 Single-edge bevel (segs=%d): convex=%s watertight=%s (open=%d) end_cap_verts=%d (exp %d)"
			% [segs, str(convex), str(mf["ok"]), int(mf["open"]), max_cap_verts, 4 + segs]
		)
		b.queue_free()

	# 3. Multi-edge bevel: top 4 edges of box & all 12 edges of box
	var b_top4 := _make_box_brush(lr, Vector3(6, 0, 0), Vector3(4, 4, 4))
	var top_edges := [
		[Vector3(-2, 2, 2), Vector3(2, 2, 2)],
		[Vector3(2, 2, 2), Vector3(2, 2, -2)],
		[Vector3(2, 2, -2), Vector3(-2, 2, -2)],
		[Vector3(-2, 2, -2), Vector3(-2, 2, 2)],
	]
	var cnt4 := lr.bevel_edges_by_positions(str(b_top4.brush_id), top_edges, 2, 0.6)
	var mf4 := _check_watertight_manifold(b_top4.faces)
	var cvx4 := HFConvexClipType.is_convex_solid(b_top4.faces, HFConvexClipType.interior_point(b_top4.faces))
	_check(
		cnt4 == 4 and cvx4 and bool(mf4["ok"]),
		"T2.2 Top-4 multi-edge bevel (segs=2): count=%d convex=%s watertight=%s (open=%d, non_mf=%d)"
		% [cnt4, str(cvx4), str(mf4["ok"]), int(mf4["open"]), int(mf4["non_manifold"])]
	)

	var b_all12 := _make_box_brush(lr, Vector3(12, 0, 0), Vector3(4, 4, 4))
	var c := [
		Vector3(-2, -2, -2), Vector3(2, -2, -2), Vector3(2, 2, -2), Vector3(-2, 2, -2),
		Vector3(-2, -2, 2), Vector3(2, -2, 2), Vector3(2, 2, 2), Vector3(-2, 2, 2),
	]
	var all12 := [
		[c[0], c[1]], [c[1], c[2]], [c[2], c[3]], [c[3], c[0]],
		[c[4], c[5]], [c[5], c[6]], [c[6], c[7]], [c[7], c[4]],
		[c[0], c[4]], [c[1], c[5]], [c[2], c[6]], [c[3], c[7]],
	]
	var cnt12 := lr.bevel_edges_by_positions(str(b_all12.brush_id), all12, 2, 0.5)
	var mf12 := _check_watertight_manifold(b_all12.faces)
	var cvx12 := HFConvexClipType.is_convex_solid(b_all12.faces, HFConvexClipType.interior_point(b_all12.faces))
	_check(
		cnt12 == 12 and cvx12 and bool(mf12["ok"]),
		"T2.3 All-12-edge bevel (segs=2): count=%d convex=%s watertight=%s (open=%d, non_mf=%d, faces=%d)"
		% [cnt12, str(cvx12), str(mf12["ok"]), int(mf12["open"]), int(mf12["non_manifold"]), b_all12.faces.size()]
	)

	# 4. Radius clamp check: pull projection cap <= 0.45 * side_len
	var b_rad := _make_box_brush(lr, Vector3(0, 0, 10), Vector3(4, 2, 4))
	var f_top: FaceDataType = null
	var f_front: FaceDataType = null
	for f in b_rad.faces:
		if f.normal.y > 0.9:
			f_top = f
		elif f.normal.z > 0.9:
			f_front = f
	var cap_r := bevel_sys.compute_edge_max_radius(
		f_top, f_front, Vector3(-2, 1, 2), Vector3(2, 1, 2), Vector3(0, 0, -1), Vector3(0, -1, 0)
	)
	_check(
		is_equal_approx(cap_r, 0.9),
		"T2.4 compute_edge_max_radius clamps to 0.45 * min_side (got %.3f, exp 0.900)" % cap_r
	)

	# 5. Modern edit overlay & face selection overlay
	var cam := Camera3D.new()
	get_root().add_child(cam)
	cam.global_position = Vector3(0, 0, 5)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	var seg_behind := HFEditModeOverlayType._clip_segment_to_camera(cam, Vector3(0, 0, 10), Vector3(0, 0, 20))
	var seg_straddle := HFEditModeOverlayType._clip_segment_to_camera(cam, Vector3(0, 0, 10), Vector3(0, 0, -2))
	_check(
		seg_behind.is_empty() and seg_straddle.size() == 2 and (seg_straddle[0] as Vector2).is_finite() and (seg_straddle[1] as Vector2).is_finite(),
		"T3.1 HFEditModeOverlay near-plane clip handles behind & straddling segments safely"
	)
	cam.queue_free()

	var fso := HFFaceSelectionOverlayType.new()
	fso.watch(lr)
	var b_face := _make_box_brush(lr, Vector3(20, 0, 0), Vector3(2, 2, 2))
	lr.face_selection = {str(b_face.brush_id): [0]}
	fso.refresh()
	var entries := fso.get_entries()
	var fso_mi := fso.get_mesh_instance()
	var fso_mat := fso_mi.material_override as StandardMaterial3D if fso_mi else null
	_check(
		entries.size() == 1
		and entries[0].has("normal")
		and entries[0].has("center")
		and fso_mat != null
		and not fso_mat.no_depth_test,
		"T3.2 HFFaceSelectionOverlay stores normal/center and defaults no_depth_test=false"
	)
	fso.set_xray(true)
	_check(fso_mat != null and fso_mat.no_depth_test, "T3.3 HFFaceSelectionOverlay.set_xray(true) enables no_depth_test")
	fso.reset()

	var mp := MockOverlayPlugin.new()
	get_root().add_child(mp)
	var legacy_mi := MeshInstance3D.new()
	mp._vertex_overlay_mesh = legacy_mi
	lr.add_child(legacy_mi)
	HFPluginOverlaysType.update_vertex_overlay(mp, lr)
	_check(mp._vertex_overlay_mesh == null, "T3.4 HFPluginOverlays.update_vertex_overlay clears legacy 3D cross mesh")
	mp.queue_free()

	# 6. Blend Recipe Drawer delete button moved to footer with label
	var drawer := HFBlendRecipeDrawerType.new()
	get_root().add_child(drawer)
	var del_btn := drawer.find_child("BlendDeleteBtn", true, false) as Button
	var paint_btn := drawer.find_child("BlendPaintBtn", true, false) as Button
	_check(
		del_btn != null
		and paint_btn != null
		and del_btn.get_parent() == paint_btn.get_parent()
		and del_btn.text != "",
		"T4.1 BlendDeleteBtn resides in footer alongside BlendPaintBtn with visible text ('%s')"
		% (del_btn.text if del_btn else "")
	)
	drawer.queue_free()

	# 7. Auto NoDraw non-occluding neighbor fix (Hidden / Clip vs Opaque)
	var mm := lr.material_manager
	mm.materials.clear()
	var mat_opaque := StandardMaterial3D.new()
	mat_opaque.resource_name = "wall_orange"
	var mat_clip := StandardMaterial3D.new()
	mat_clip.resource_name = "clip"
	var mat_hidden := HFHiddenFacesType.make_material()
	mm.materials.append(mat_opaque)
	mm.materials.append(mat_clip)
	mm.materials.append(mat_hidden)
	mm.sync_material_paths()

	var lr2 := LevelRootType.new()
	get_root().add_child(lr2)
	if lr2.draft_brushes_node == null:
		lr2._ready()
	lr2.material_manager.materials = mm.materials.duplicate()
	var solid_a := _make_box_brush(lr2, Vector3(0, 0, 0), Vector3(2, 2, 2))
	for f in solid_a.faces:
		f.material_idx = 0
	var clip_b := _make_box_brush(lr2, Vector3(2, 0, 0), Vector3(2, 2, 2))
	for f in clip_b.faces:
		f.material_idx = 1
	var occ_vs_clip := HFHiddenFaceSearchType.against_solids(lr2, [solid_a])
	_check(
		occ_vs_clip.is_empty(),
		"T5.1 Auto NoDraw does NOT cull solid face flush against 'clip' brush"
	)

	# Switch clip_b to Hidden faces — still must not occlude solid_a
	for f in clip_b.faces:
		f.material_idx = 2
		f.face_type = FaceDataType.FaceType.HIDDEN
	var occ_vs_hidden := HFHiddenFaceSearchType.against_solids(lr2, [solid_a])
	_check(
		occ_vs_hidden.is_empty(),
		"T5.2 Auto NoDraw does NOT cull solid face flush against Hidden/NoDraw brush"
	)

	# Add real opaque brush flush against solid_a on -X -> MUST cull
	var opaque_c := _make_box_brush(lr2, Vector3(-2, 0, 0), Vector3(2, 2, 2))
	for f in opaque_c.faces:
		f.material_idx = 0
	var occ_vs_opaque := HFHiddenFaceSearchType.against_solids(lr2, [solid_a])
	var found_arr: Array = occ_vs_opaque.get(str(solid_a.brush_id), [])
	_check(
		found_arr.size() == 1,
		"T5.3 Auto NoDraw STILL culls solid face flush against opaque solid brush (got %d)" % found_arr.size()
	)

	lr2.queue_free()
	lr.queue_free()
	await process_frame
	if _fails.is_empty():
		print("ALL PATCH 32 PROBES PASSED")
		quit(0)
	else:
		print("PATCH 32 PROBE FAILURES: ", _fails)
		quit(1)
