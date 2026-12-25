@tool
extends SceneTree

const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const BakerType = preload("res://addons/hammerforge/baker.gd")
const HFSubtractPreviewType = preload("res://addons/hammerforge/systems/hf_subtract_preview.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("PASS: " + label)
	else:
		_failed += 1
		printerr("FAIL: " + label)
		print("FAIL: " + label)


func _count_mesh_verts(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var total := 0
	for si in range(mesh.get_surface_count()):
		var arr := mesh.surface_get_arrays(si)
		if not arr.is_empty() and arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
			total += (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	return total


func _count_csg_output_verts(comb: CSGCombiner3D) -> int:
	var meshes := comb.get_meshes()
	if meshes.size() >= 2 and meshes[1] is ArrayMesh:
		return _count_mesh_verts(meshes[1] as ArrayMesh)
	return 0


func _count_verts_in_aabb(node: Node, aabb: AABB) -> int:
	var count := 0
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var xf := mi.global_transform
			for si in range(mi.mesh.get_surface_count()):
				var arr := mi.mesh.surface_get_arrays(si)
				if arr.is_empty() or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
					continue
				for v in (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array):
					if aabb.has_point(xf * v):
						count += 1
	for ch in node.get_children():
		count += _count_verts_in_aabb(ch, aabb)
	return count


func _make_beveled_prism_faces(
	size: Vector3 = Vector3(3.5, 7.5, 4.5), bevel_radius: float = 1.0, steps: int = 5
) -> Array[FaceDataType]:
	var hx := size.x * 0.5
	var hy := size.y * 0.5
	var hz := size.z * 0.5
	var profile: Array[Vector2] = [
		Vector2(-hx, -hy),
		Vector2(hx, -hy),
		Vector2(hx, hy - bevel_radius),
	]
	for i in range(1, steps):
		var a := (PI * 0.5) * float(i) / float(steps)
		profile.append(
			Vector2(hx - bevel_radius + cos(a) * bevel_radius, hy - bevel_radius + sin(a) * bevel_radius)
		)
	profile.append(Vector2(hx - bevel_radius, hy))
	profile.append(Vector2(-hx, hy))

	var n := profile.size()
	var front_ring: Array[Vector3] = []
	var back_ring: Array[Vector3] = []
	for p in profile:
		front_ring.append(Vector3(p.x, p.y, hz))
		back_ring.append(Vector3(p.x, p.y, -hz))

	var faces: Array[FaceDataType] = []

	var f_front := FaceDataType.new()
	var fv := PackedVector3Array()
	for v in front_ring:
		fv.append(v)
	f_front.local_verts = fv
	f_front.ensure_geometry()
	if f_front.normal.dot(Vector3.BACK) < 0.0:
		fv.reverse()
		f_front.local_verts = fv
		f_front.ensure_geometry()
	faces.append(f_front)

	var f_back := FaceDataType.new()
	var bv := PackedVector3Array()
	for i in range(n - 1, -1, -1):
		bv.append(back_ring[i])
	f_back.local_verts = bv
	f_back.ensure_geometry()
	if f_back.normal.dot(Vector3.FORWARD) < 0.0:
		bv.reverse()
		f_back.local_verts = bv
		f_back.ensure_geometry()
	faces.append(f_back)

	for i in range(n):
		var j := (i + 1) % n
		var f := FaceDataType.new()
		var qv := PackedVector3Array([front_ring[i], front_ring[j], back_ring[j], back_ring[i]])
		f.local_verts = qv
		f.ensure_geometry()
		var mid := (front_ring[i] + front_ring[j] + back_ring[j] + back_ring[i]) * 0.25
		var outward := Vector3(mid.x, mid.y, 0.0).normalized()
		if f.normal.dot(outward) < 0.0:
			qv.reverse()
			f.local_verts = qv
			f.ensure_geometry()
		faces.append(f)

	return faces


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version check
	_check(HFVersionType.DEV_BUILD == "p59", "HFVersion.DEV_BUILD == p59")

	# 2. Spatial hash boundary welding, degenerate triangle drop, and zero-copy fast path
	var boundary_st := SurfaceTool.new()
	boundary_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Triangle 1: two vertices straddle the 0.0005 cell boundary (delta 1e-6)
	var v_a := Vector3(0.0002495, 0.0, 0.0)
	var v_b := Vector3(0.0, 1.0, 0.0)
	var v_c := Vector3(0.0, 0.0, 1.0)
	boundary_st.add_vertex(v_a)
	boundary_st.add_vertex(v_b)
	boundary_st.add_vertex(v_c)
	# Triangle 2: shares edge with v_a drifted across cell boundary to 0.0002505
	var v_a2 := Vector3(0.0002505, 0.0, 0.0)
	boundary_st.add_vertex(v_a2)
	boundary_st.add_vertex(v_c)
	boundary_st.add_vertex(Vector3(1.0, 0.0, 0.0))
	# Triangle 3: degenerate zero-area triangle (should be dropped)
	boundary_st.add_vertex(Vector3(2.0, 0.0, 0.0))
	boundary_st.add_vertex(Vector3(2.0, 0.0, 0.0))
	boundary_st.add_vertex(Vector3(3.0, 0.0, 0.0))
	var raw_boundary_mesh := boundary_st.commit()
	var welded_boundary := BakerType.weld_mesh_for_csg(raw_boundary_mesh, 0.0005)
	_check(welded_boundary != raw_boundary_mesh, "Spatial hash returns new mesh when welding/dropping")
	var wb_arr := welded_boundary.surface_get_arrays(0)
	var wb_verts: PackedVector3Array = wb_arr[Mesh.ARRAY_VERTEX]
	_check(wb_verts.size() == 6, "Degenerate triangle dropped (expected 6 verts, got %d)" % wb_verts.size())
	_check(wb_verts[0] == wb_verts[3], "Cross-boundary vertices (0.0002495 vs 0.0002505) weld to exact same Vector3")

	# Zero-copy fast path: already welded mesh returns exact same reference
	var same_ref := BakerType.weld_mesh_for_csg(welded_boundary, 0.0005)
	_check(same_ref == welded_boundary, "Already-welded mesh returns original reference (zero-copy fast path)")

	# 3. Real scene lightmap_hf.tscn CSG checks
	var packed := load("res://maps/test/light/lightmap_hf.tscn") as PackedScene
	_check(packed != null, "Load lightmap_hf.tscn")
	if packed == null:
		print("SUMMARY: passed=%d failed=%d" % [_passed, _failed])
		quit(1)
		return

	var scene_root := packed.instantiate()
	get_root().add_child(scene_root)
	await process_frame

	var lr := scene_root.find_child("LevelRoot", true, false) as Node3D
	var db := lr.find_child("DraftBrushes", true, false) if lr != null else null
	_check(lr != null and db != null, "Found LevelRoot and DraftBrushes in lightmap_hf.tscn")
	if lr.get("bake_system") == null:
		lr._ensure_runtime_systems()
	var bs = lr.bake_system

	var c70 := db.find_child("Custom_70", false, false) as Node3D
	var box74 := db.find_child("Box_74", false, false) as Node3D
	_check(c70 != null and box74 != null, "Found Custom_70 and Box_74 in lightmap_hf.tscn")

	# 3a. Custom_70 solo through append_brush_list_to_csg
	var comb_solo := CSGCombiner3D.new()
	lr.add_child(comb_solo)
	bs.append_brush_list_to_csg([c70], comb_solo)
	comb_solo._update_shape()
	await process_frame
	var solo_verts := _count_csg_output_verts(comb_solo)
	_check(solo_verts > 0, "Custom_70 solo CSG output verts > 0 (got %d)" % solo_verts)
	comb_solo.queue_free()

	# 3b. Custom_70 minus Box_74 through append_brush_list_to_csg
	var comb_pair := CSGCombiner3D.new()
	lr.add_child(comb_pair)
	bs.append_brush_list_to_csg([c70, box74], comb_pair)
	comb_pair._update_shape()
	await process_frame
	var pair_verts := _count_csg_output_verts(comb_pair)
	_check(pair_verts > 100, "Custom_70 - Box_74 CSG output verts > 100 (got %d)" % pair_verts)
	comb_pair.queue_free()

	# 3c. All Custom_70..73 individually survive CSG
	for cname in ["Custom_70", "Custom_71", "Custom_72", "Custom_73"]:
		var cb := db.find_child(cname, false, false) as Node3D
		if cb == null:
			_check(false, "Found %s" % cname)
			continue
		var c_comb := CSGCombiner3D.new()
		lr.add_child(c_comb)
		bs.append_brush_list_to_csg([cb], c_comb)
		c_comb._update_shape()
		await process_frame
		var cv := _count_csg_output_verts(c_comb)
		_check(cv > 0, "%s solo CSG output verts > 0 (got %d)" % [cname, cv])
		c_comb.queue_free()

	# 3d. HFSubtractPreview.mesh_to_csg(Custom_70) - Box_74
	var comb_prev := CSGCombiner3D.new()
	lr.add_child(comb_prev)
	var prev_c70: CSGMesh3D = HFSubtractPreviewType.mesh_to_csg(c70, CSGShape3D.OPERATION_UNION)
	var prev_box74: CSGMesh3D = HFSubtractPreviewType.mesh_to_csg(box74, CSGShape3D.OPERATION_SUBTRACTION)
	_check(prev_c70 != null and prev_box74 != null, "HFSubtractPreview.mesh_to_csg builds Custom_70 & Box_74")
	if prev_c70 != null and prev_box74 != null:
		comb_prev.add_child(prev_c70)
		comb_prev.add_child(prev_box74)
		prev_c70.global_transform = c70.global_transform
		prev_box74.global_transform = box74.global_transform
		comb_prev._update_shape()
		await process_frame
		var prev_verts := _count_csg_output_verts(comb_prev)
		_check(prev_verts > 100, "HFSubtractPreview Custom_70 - Box_74 verts > 100 (got %d)" % prev_verts)
	comb_prev.queue_free()

	# 4. Pure white beveled custom brush (no flat_displacement, no hidden faces) with 1.5e-6 drift
	var drift_brush := DraftBrushType.new()
	drift_brush.name = "DriftedBevelBrush"
	drift_brush.shape = DraftBrushType.BrushShape.CUSTOM
	drift_brush.operation = CSGShape3D.OPERATION_UNION
	drift_brush.size = Vector3(3.5, 7.5, 4.5)
	var drift_faces := _make_beveled_prism_faces()
	for fi in range(drift_faces.size()):
		var f := drift_faces[fi]
		var lv := f.local_verts
		for vi in range(lv.size()):
			var jitter := Vector3(
				1.5e-6 if ((fi + vi) % 2 == 0) else -1.5e-6,
				-1.2e-6 if ((fi * 3 + vi) % 2 == 0) else 1.2e-6,
				1.1e-6 if ((fi + vi * 2) % 2 == 0) else -1.1e-6
			)
			lv[vi] = lv[vi] + jitter
		f.local_verts = lv
		f.ensure_geometry()
	drift_brush.faces = drift_faces
	db.add_child(drift_brush)
	drift_brush.global_position = Vector3(20.0, 3.75, 20.0)
	drift_brush.rebuild_preview()
	await process_frame

	var comb_drift_solo := CSGCombiner3D.new()
	lr.add_child(comb_drift_solo)
	bs.append_brush_list_to_csg([drift_brush], comb_drift_solo)
	comb_drift_solo._update_shape()
	await process_frame
	var drift_solo_v := _count_csg_output_verts(comb_drift_solo)
	_check(drift_solo_v > 0, "Drifted pure-white bevel brush solo CSG verts > 0 (got %d)" % drift_solo_v)
	comb_drift_solo.queue_free()

	var drift_cut := DraftBrushType.new()
	drift_cut.name = "DriftedBevelCut"
	drift_cut.shape = DraftBrushType.BrushShape.BOX
	drift_cut.operation = CSGShape3D.OPERATION_SUBTRACTION
	drift_cut.size = Vector3(1.5, 2.0, 1.5)
	db.add_child(drift_cut)
	drift_cut.global_position = Vector3(20.0, 7.0, 20.0)
	drift_cut.rebuild_preview()
	await process_frame

	var comb_drift_sub := CSGCombiner3D.new()
	lr.add_child(comb_drift_sub)
	bs.append_brush_list_to_csg([drift_brush, drift_cut], comb_drift_sub)
	comb_drift_sub._update_shape()
	await process_frame
	var drift_sub_v := _count_csg_output_verts(comb_drift_sub)
	_check(drift_sub_v > 100, "Drifted pure-white bevel brush - Cut CSG verts > 100 (got %d)" % drift_sub_v)
	comb_drift_sub.queue_free()

	drift_brush.queue_free()
	drift_cut.queue_free()
	await process_frame

	# 5. Full bake_whole_level() on lightmap_hf.tscn preserves vertices inside Custom_70 AABB
	await lr.bake_whole_level()
	await process_frame
	var baked_geo := lr.find_child("BakedGeometry", false, false)
	_check(baked_geo != null, "BakedGeometry exists after bake_whole_level()")
	if baked_geo != null:
		var c70_aabb := AABB(Vector3(-6.05, -0.05, 4.45), Vector3(3.6, 7.6, 4.6))
		var inside_verts := _count_verts_in_aabb(baked_geo, c70_aabb)
		_check(inside_verts > 0, "Full bake_whole_level() preserves vertices inside Custom_70 AABB (got %d)" % inside_verts)

	scene_root.queue_free()
	print("SUMMARY: passed=%d failed=%d" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
