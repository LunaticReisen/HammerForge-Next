@tool
extends SceneTree

const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const HFDisplacementDataType = preload("res://addons/hammerforge/displacement_data.gd")
const HFBakeSystemType = preload("res://addons/hammerforge/systems/hf_bake_system.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFBlendPaintToolType = preload("res://addons/hammerforge/systems/hf_blend_paint_tool.gd")
const HFLiveBakeSyncType = preload("res://addons/hammerforge/hf_live_bake_sync.gd")
const MaterialManagerType = preload("res://addons/hammerforge/material_manager.gd")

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


func _init() -> void:
	call_deferred("_run")


func _make_root() -> Node3D:
	var r: Node3D = LevelRootType.new()
	root.add_child(r)
	if r.has_method("_ensure_systems"):
		r._ensure_systems()
	if r.get("material_manager") == null:
		r.material_manager = MaterialManagerType.new()
	return r


func _make_solid_tex(color: Color, size_px: int = 16) -> ImageTexture:
	var img := Image.create(size_px, size_px, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return ImageTexture.create_from_image(img)


func _make_blend_mat(name: String = "test_blend_p56") -> ShaderMaterial:
	var bmat := HFBlendMaterialHelperType.create_blend_material("", [], true)
	bmat.resource_name = name
	bmat.set_shader_parameter("albedo_base", _make_solid_tex(Color(0.8, 0.2, 0.2, 1.0)))
	bmat.set_shader_parameter("albedo_r", _make_solid_tex(Color(0.2, 0.8, 0.2, 1.0)))
	bmat.set_shader_parameter("albedo_g", _make_solid_tex(Color(0.2, 0.2, 0.8, 1.0)))
	return bmat


## Builds a closed manifold 11-face beveled prism matching a (3.5, 7.5, 4.5) box
## with the top (+X, +Y) edge beveled into 5 steps (radius 1.0).
## Returns 2 nine-vertex end caps (+Z, -Z) and 9 quad side/bevel faces.
## Face indices:
##   0: +Z front cap (9 verts)
##   1: -Z back cap (9 verts)
##   2: bottom (-Y)
##   3: right (+X)
##   4..8: 5 bevel strip quads (from right-top toward top-right)
##   9: top (+Y)
##  10: left (-X)
func _make_beveled_prism_faces(
	size: Vector3 = Vector3(3.5, 7.5, 4.5), bevel_radius: float = 1.0, steps: int = 5
) -> Array[FaceDataType]:
	var hx := size.x * 0.5
	var hy := size.y
	var hz := size.z * 0.5
	var profile: Array[Vector2] = [
		Vector2(-hx, 0.0),
		Vector2(hx, 0.0),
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
	var centroid := Vector3(0.0, hy * 0.5, 0.0)
	var front_ring: Array[Vector3] = []
	var back_ring: Array[Vector3] = []
	for p in profile:
		front_ring.append(Vector3(p.x, p.y, hz))
		back_ring.append(Vector3(p.x, p.y, -hz))

	var faces: Array[FaceDataType] = []

	# Face 0: +Z cap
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

	# Face 1: -Z cap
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

	# Faces 2..2+n-1: quad side/bevel faces
	for i in range(n):
		var ni := (i + 1) % n
		var qv := PackedVector3Array([front_ring[i], front_ring[ni], back_ring[ni], back_ring[i]])
		var fq := FaceDataType.new()
		fq.local_verts = qv
		fq.ensure_geometry()
		var fc := (qv[0] + qv[1] + qv[2] + qv[3]) * 0.25
		if fq.normal.dot(fc - centroid) < 0.0:
			qv.reverse()
			fq.local_verts = qv
			fq.ensure_geometry()
		faces.append(fq)

	return faces


func _make_custom_bevel_brush(lr: Node3D, origin: Vector3, bid: String) -> DraftBrushType:
	var b := DraftBrushType.new()
	b.shape = DraftBrushType.BrushShape.CUSTOM
	b.operation = CSGShape3D.OPERATION_UNION
	b.position = origin
	b.faces = _make_beveled_prism_faces()
	lr.draft_brushes_node.add_child(b)
	b.brush_id = bid
	b.rebuild_preview()
	return b


func _vkey(v: Vector3) -> String:
	return "%d,%d,%d" % [roundi(v.x * 1000.0), roundi(v.y * 1000.0), roundi(v.z * 1000.0)]


func _ekey(a: Vector3, b: Vector3) -> String:
	var ka := _vkey(a)
	var kb := _vkey(b)
	return (ka + "|" + kb) if ka < kb else (kb + "|" + ka)


func _check_face_manifold(faces: Array, label: String) -> void:
	var edge_counts := {}
	for f in faces:
		var vs: PackedVector3Array = f.local_verts
		for i in range(vs.size()):
			var k := _ekey(vs[i], vs[(i + 1) % vs.size()])
			edge_counts[k] = int(edge_counts.get(k, 0)) + 1
	var non_two := 0
	for k in edge_counts.keys():
		if int(edge_counts[k]) != 2:
			non_two += 1
	_check(
		faces.size() == 11 and edge_counts.size() == 27 and non_two == 0,
		"%s: closed manifold (faces=%d edges=%d non_2=%d)" % [label, faces.size(), edge_counts.size(), non_two]
	)


func _analyze_mesh_manifold(mesh: Mesh) -> Dictionary:
	if mesh == null:
		return {"tris": 0, "edges": 0, "non_two": -1}
	var edge_counts := {}
	var tris := 0
	for s in range(mesh.get_surface_count()):
		var arr := mesh.surface_get_arrays(s)
		if arr.size() <= Mesh.ARRAY_VERTEX:
			continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var idx: PackedInt32Array = (
			arr[Mesh.ARRAY_INDEX]
			if arr.size() > Mesh.ARRAY_INDEX and arr[Mesh.ARRAY_INDEX] != null
			else PackedInt32Array()
		)
		var count := idx.size() if not idx.is_empty() else verts.size()
		for i in range(0, count, 3):
			var p0 := verts[idx[i]] if not idx.is_empty() else verts[i]
			var p1 := verts[idx[i + 1]] if not idx.is_empty() else verts[i + 1]
			var p2 := verts[idx[i + 2]] if not idx.is_empty() else verts[i + 2]
			if (p1 - p0).cross(p2 - p0).length_squared() <= 1e-10:
				continue
			tris += 1
			for pair in [[p0, p1], [p1, p2], [p2, p0]]:
				var k := _ekey(pair[0], pair[1])
				edge_counts[k] = int(edge_counts.get(k, 0)) + 1
	var non_two := 0
	for k in edge_counts.keys():
		if int(edge_counts[k]) != 2:
			non_two += 1
	return {"tris": tris, "edges": edge_counts.size(), "non_two": non_two}


func _collect_baked_stats(container: Node3D, probe_box: AABB) -> Dictionary:
	var tris := 0
	var inited := false
	var aabb := AABB()
	var verts_in_box := 0
	var nonzero_color_verts := 0
	if container == null:
		return {"tris": 0, "aabb": aabb, "verts_in_box": 0, "nonzero_color_verts": 0}
	for node in container.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var xf := mi.global_transform
		for s in range(mi.mesh.get_surface_count()):
			var arr := mi.mesh.surface_get_arrays(s)
			if arr.size() <= Mesh.ARRAY_VERTEX:
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var colors: PackedColorArray = (
				arr[Mesh.ARRAY_COLOR]
				if arr.size() > Mesh.ARRAY_COLOR and arr[Mesh.ARRAY_COLOR] != null
				else PackedColorArray()
			)
			var idx: PackedInt32Array = (
				arr[Mesh.ARRAY_INDEX]
				if arr.size() > Mesh.ARRAY_INDEX and arr[Mesh.ARRAY_INDEX] != null
				else PackedInt32Array()
			)
			tris += (idx.size() if not idx.is_empty() else verts.size()) / 3
			for i in range(verts.size()):
				var wp := xf * verts[i]
				if not inited:
					aabb = AABB(wp, Vector3.ZERO)
					inited = true
				else:
					aabb = aabb.expand(wp)
				if probe_box.has_point(wp):
					verts_in_box += 1
			for c in colors:
				if c.r > 0.001 or c.g > 0.001 or c.b > 0.001:
					nonzero_color_verts += 1
	return {
		"tris": tris,
		"aabb": aabb,
		"verts_in_box": verts_in_box,
		"nonzero_color_verts": nonzero_color_verts,
	}


func _face_has_blend_weights(face: FaceDataType) -> bool:
	if face == null or face.displacement == null:
		return false
	return face.displacement.has_blend_weights()


func _shared_edge_midpoint(fa: FaceDataType, fb: FaceDataType) -> Vector3:
	var shared: Array[Vector3] = []
	for va in fa.local_verts:
		for vb in fb.local_verts:
			if va.distance_to(vb) < 0.001:
				var dup := false
				for s in shared:
					if s.distance_to(va) < 0.001:
						dup = true
						break
				if not dup:
					shared.append(va)
	if shared.size() >= 2:
		return (shared[0] + shared[1]) * 0.5
	return Vector3.ZERO


func _run() -> void:
	# =====================================================================
	# T1: Custom_70 + Box_78 real beveled blend CSG bake
	# =====================================================================
	var lr1 := _make_root()
	await process_frame
	lr1.bake_use_face_materials = true

	var blend_mat1 := _make_blend_mat("blend_t1")
	var mat_idx1: int = int(lr1.add_material_to_palette(blend_mat1))
	_check(mat_idx1 >= 0, "T1: blend material registered in palette (slot=%d)" % mat_idx1)

	var custom_brush := _make_custom_bevel_brush(lr1, Vector3.ZERO, "Custom_70")
	_check_face_manifold(custom_brush.faces, "T1 raw beveled prism")

	# Paint +Z 9-gon cap (0), 5 bevel strips (4..8), and top (9) + right (3) quads.
	# Leave -Z cap (1), bottom (2), and left (10) unsubdivided!
	var d_poly := HFDisplacementDataType.new()
	d_poly.init_flat_polygon(9, 3)
	d_poly.ensure_blend_colors()
	for i in range(d_poly.blend_colors.size()):
		d_poly.blend_colors[i] = Color(0.8, 0.2, 0.0, 1.0)
	custom_brush.faces[0].displacement = d_poly
	custom_brush.faces[0].material_idx = mat_idx1

	for fi in [3, 4, 5, 6, 7, 8, 9]:
		var dq := HFDisplacementDataType.new()
		dq.init_flat(3)
		dq.ensure_blend_colors()
		for i in range(dq.blend_colors.size()):
			dq.blend_colors[i] = Color(0.6, 0.4, 0.0, 1.0)
		custom_brush.faces[fi].displacement = dq
		custom_brush.faces[fi].material_idx = mat_idx1

	custom_brush.rebuild_preview()

	# Check all 3 CSG operand mesh builders are strictly closed & unsubdivided (32 tris, 0 non-2 edges)
	var fm_mesh: Mesh = lr1.bake_system._face_material_csg_mesh(custom_brush)
	var au_mesh: Mesh = HFBakeSystemType._authored_brush_mesh(custom_brush)
	var ba_mesh: Mesh = HFBakeSystemType._bare_face_csg_mesh(custom_brush, null)

	var fm_info := _analyze_mesh_manifold(fm_mesh)
	var au_info := _analyze_mesh_manifold(au_mesh)
	var ba_info := _analyze_mesh_manifold(ba_mesh)
	_check(
		fm_info["tris"] == 32 and fm_info["non_two"] == 0,
		"T1: _face_material_csg_mesh closed unsubdivided (%s)" % str(fm_info)
	)
	_check(
		au_info["tris"] == 32 and au_info["non_two"] == 0,
		"T1: _authored_brush_mesh closed unsubdivided (%s)" % str(au_info)
	)
	_check(
		ba_info["tris"] == 32 and ba_info["non_two"] == 0,
		"T1: _bare_face_csg_mesh closed unsubdivided (%s)" % str(ba_info)
	)

	var cutter_center := Vector3(1.45, 7.15, 0.0)
	var cutter_probe := AABB(cutter_center - Vector3(1.0, 1.0, 1.4), Vector3(2.0, 2.0, 2.8))

	# Bake WITHOUT subtractor first
	var ok_no_cut: bool = await lr1.bake(false, false)
	await process_frame
	_check(ok_no_cut and lr1.baked_container != null, "T1: bake without cutter succeeded")
	var st_before := _collect_baked_stats(lr1.baked_container, cutter_probe)
	var box_before: AABB = st_before["aabb"]
	_check(
		int(st_before["tris"]) > 0,
		"T1: pre-cut baked mesh non-empty (tris=%d, nonzero_colors=%d)" % [st_before["tris"], st_before["nonzero_color_verts"]]
	)
	_check(
		box_before.position.x <= -1.7 and box_before.end.x >= 1.7
		and box_before.position.y <= 0.05 and box_before.end.y >= 7.45
		and box_before.position.z <= -2.2 and box_before.end.z >= 2.2,
		"T1: pre-cut baked AABB covers beveled prism (%s)" % str(box_before)
	)

	# Add rotated Box_78 CSG subtractor intersecting the bevel and bake again
	var box78 := lr1.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(1.6, 1.6, 2.2),
		"center": cutter_center,
		"operation": CSGShape3D.OPERATION_SUBTRACTION,
	}) as DraftBrushType
	box78.brush_id = "Box_78"
	box78.rotation_degrees = Vector3(12.0, 20.0, 35.0)
	await process_frame

	var ok_with_cut: bool = await lr1.bake(false, false)
	await process_frame
	_check(ok_with_cut and lr1.baked_container != null, "T1: bake with rotated Box_78 cutter succeeded")
	var st_after := _collect_baked_stats(lr1.baked_container, cutter_probe)
	var box_after: AABB = st_after["aabb"]
	_check(
		int(st_after["tris"]) > 0,
		"T1: post-cut baked mesh non-empty (tris=%d, nonzero_colors=%d)" % [st_after["tris"], st_after["nonzero_color_verts"]]
	)
	_check(
		box_after.position.x <= -1.7 and box_after.end.x >= 1.7
		and box_after.position.y <= 0.05 and box_after.end.y >= 7.45
		and box_after.position.z <= -2.2 and box_after.end.z >= 2.2,
		"T1: beveled prism NOT swallowed by CSG cut (aabb=%s)" % str(box_after)
	)
	_check(
		int(st_after["tris"]) != int(st_before["tris"])
		and int(st_after["verts_in_box"]) != int(st_before["verts_in_box"])
		and int(st_after["verts_in_box"]) > 0,
		"T1: Box_78 carved bevel notch (tris %d -> %d, cutter_verts %d -> %d)"
		% [st_before["tris"], st_after["tris"], st_before["verts_in_box"], st_after["verts_in_box"]]
	)

	lr1.queue_free()
	await process_frame

	# =====================================================================
	# T2: HFLiveBakeSync pending cut target visibility in Baked view
	# =====================================================================
	var lr2 := _make_root()
	await process_frame
	var dummy_baked := Node3D.new()
	dummy_baked.name = "BakedGeometry"
	lr2.add_child(dummy_baked)
	lr2.baked_container = dummy_baked

	var brush_a := lr2.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4.0, 2.0, 4.0),
		"center": Vector3(0.0, 1.0, 0.0),
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	var brush_b := lr2.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4.0, 2.0, 4.0),
		"center": Vector3(30.0, 1.0, 0.0),
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	var pending_cut := lr2.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2.0, 3.0, 2.0),
		"center": Vector3(1.0, 1.0, 0.0),
		"operation": CSGShape3D.OPERATION_SUBTRACTION,
	}) as DraftBrushType
	pending_cut.set_meta(DraftBrushType.PENDING_CUT_META, true)
	_check(pending_cut.is_pending_cut(), "T2: cutter is_pending_cut() == true")
	# Simulate post-bake clean state for A and B (only pending cut overlaps A).
	lr2._dirty_brush_ids.clear()

	dummy_baked.set_meta(HFBakeSystemType.BAKED_BRUSH_IDS_META, [brush_a.brush_id, brush_b.brush_id])
	HFLiveBakeSyncType.sync_display(lr2, true)

	_check(
		not bool(brush_a.get_meta(&"hf_live_bake_hidden", false)),
		"T2: brush A intersecting pending cut is revealed (hf_live_bake_hidden absent/false)"
	)
	_check(
		bool(brush_b.get_meta(&"hf_live_bake_hidden", false)) == true,
		"T2: distant brush B remains hidden (hf_live_bake_hidden == true)"
	)
	_check(
		not bool(pending_cut.get_meta(&"hf_live_bake_hidden", false)),
		"T2: pending cut brush itself is visible"
	)

	lr2.queue_free()
	await process_frame

	# =====================================================================
	# T3: Cross-face radial spherical blend paint across bevel strips
	# =====================================================================
	var lr3 := _make_root()
	await process_frame
	var prism_t3 := _make_custom_bevel_brush(lr3, Vector3.ZERO, "Bevel_T3")
	var mid_idx := 6  # Middle bevel strip (out of 4..8)
	var adj_idx := 7  # Adjacent bevel strip
	var seam_local := _shared_edge_midpoint(prism_t3.faces[mid_idx], prism_t3.faces[adj_idx])
	var seam_world := prism_t3.global_transform * seam_local

	var tool3 := HFBlendPaintToolType.new()
	tool3.radius = 1.8
	tool3.strength = 1.0
	tool3.set_channel(1)

	# 4-arg call (root = null, backward compatible)
	var ok4 := tool3.paint_at_world(prism_t3, mid_idx, seam_world, false)
	_check(ok4, "T3: 4-arg paint_at_world returned true")
	var painted_bevels_4 := 0
	for fi in [4, 5, 6, 7, 8]:
		if _face_has_blend_weights(prism_t3.faces[fi]):
			painted_bevels_4 += 1
	_check(
		painted_bevels_4 >= 2,
		"T3: 4-arg paint spread across >=2 bevel strips (got %d/5)" % painted_bevels_4
	)
	# Opposite / bottom / left faces must stay untouched (dot <= 0.15)
	var ref_n := prism_t3.faces[mid_idx].normal
	var untouched_ok_4 := true
	for fi in [2, 10]:
		var f: FaceDataType = prism_t3.faces[fi]
		if f.normal.dot(ref_n) <= 0.15 and _face_has_blend_weights(f):
			untouched_ok_4 = false
	_check(untouched_ok_4, "T3: 4-arg opposite/bottom/left faces stayed untouched")

	# 6-arg call with root != null and active blend material
	var prism_t3b := _make_custom_bevel_brush(lr3, Vector3(12.0, 0.0, 0.0), "Bevel_T3B")
	var blend_mat3 := _make_blend_mat("blend_t3")
	tool3.set_active_blend_material(blend_mat3)
	var seam_world_b := prism_t3b.global_transform * seam_local
	var ok6 := tool3.paint_at_world(prism_t3b, mid_idx, seam_world_b, false, lr3, null)
	_check(ok6, "T3: 6-arg paint_at_world with root!=null returned true")
	var painted_bevels_6 := 0
	var neighbor_painted_6 := 0
	var neighbor_assigned_6 := 0
	for fi in [4, 5, 6, 7, 8]:
		if _face_has_blend_weights(prism_t3b.faces[fi]):
			painted_bevels_6 += 1
			if fi != mid_idx:
				neighbor_painted_6 += 1
				var mi: int = prism_t3b.faces[fi].material_idx
				if mi >= 0 and mi < lr3.material_manager.materials.size() and lr3.material_manager.get_material(mi) == blend_mat3:
					neighbor_assigned_6 += 1
	_check(
		painted_bevels_6 >= 2 and neighbor_painted_6 >= 1 and neighbor_assigned_6 == neighbor_painted_6,
		"T3: 6-arg paint spread across >=2 bevel strips with blend mat assigned on all painted neighbors (painted=%d, neighbor_assigned=%d/%d)"
		% [painted_bevels_6, neighbor_assigned_6, neighbor_painted_6]
	)
	var untouched_ok_6 := true
	for fi in [2, 10]:
		var f: FaceDataType = prism_t3b.faces[fi]
		if f.normal.dot(ref_n) <= 0.15 and _face_has_blend_weights(f):
			untouched_ok_6 = false
	_check(untouched_ok_6, "T3: 6-arg opposite/bottom/left faces stayed untouched")

	# Verify continue_stroke() passes root into paint_at_world() and paints adjacent bevels
	var prism_t3c := _make_custom_bevel_brush(lr3, Vector3(24.0, 0.0, 0.0), "Bevel_T3C")
	var seam_world_c := prism_t3c.global_transform * seam_local
	var cam := Camera3D.new()
	cam.position = seam_world_c + ref_n * 5.0
	lr3.add_child(cam)
	cam.look_at(seam_world_c, Vector3.UP)
	await process_frame
	var vp_pos := cam.unproject_position(seam_world_c)
	var ok_cs := tool3.continue_stroke(lr3, cam, vp_pos, false, null)
	var painted_bevels_cs := 0
	var assigned_bevels_cs := 0
	for fi in [4, 5, 6, 7, 8]:
		if _face_has_blend_weights(prism_t3c.faces[fi]):
			painted_bevels_cs += 1
			var mi: int = prism_t3c.faces[fi].material_idx
			if mi >= 0 and mi < lr3.material_manager.materials.size() and lr3.material_manager.get_material(mi) == blend_mat3:
				assigned_bevels_cs += 1
	if ok_cs:
		_check(
			painted_bevels_cs >= 2 and assigned_bevels_cs == painted_bevels_cs,
			"T3: continue_stroke spread across >=2 bevel strips with blend mat on all (painted=%d, mat_assigned=%d)"
			% [painted_bevels_cs, assigned_bevels_cs]
		)
	else:
		print("NOTE: T3 continue_stroke raycast returned false in headless viewport (vp_pos=%s)" % str(vp_pos))

	lr3.queue_free()
	await process_frame

	# =====================================================================
	# T4: Out-of-bounds material_idx repair & canonical palette add
	# =====================================================================
	var lr4 := _make_root()
	await process_frame
	var dummy_mat := StandardMaterial3D.new()
	dummy_mat.resource_name = "base_std"
	lr4.material_manager.materials.append(dummy_mat)
	_check(lr4.material_manager.materials.size() == 1, "T4: initial palette has 1 material")

	var blend_mat4 := _make_blend_mat("blend_t4")
	var tool4 := HFBlendPaintToolType.new()
	tool4.set_active_blend_material(blend_mat4)

	var box4 := lr4.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2.0, 2.0, 2.0),
		"center": Vector3.ZERO,
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	box4.faces[0].material_idx = 99  # Out of bounds!

	var ensured: bool = tool4._ensure_face_has_blend_material(box4, 0, lr4, null)
	_check(ensured, "T4: _ensure_face_has_blend_material returned true")
	var new_idx: int = box4.faces[0].material_idx
	_check(
		new_idx >= 0 and new_idx < lr4.material_manager.materials.size(),
		"T4: repaired material_idx in bounds (got %d, palette=%d)" % [new_idx, lr4.material_manager.materials.size()]
	)
	_check(
		new_idx >= 0 and new_idx < lr4.material_manager.materials.size() and lr4.material_manager.get_material(new_idx) == blend_mat4,
		"T4: palette slot points to blend_mat4"
	)

	lr4.queue_free()
	await process_frame

	print("RESULT probe_patch56: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
