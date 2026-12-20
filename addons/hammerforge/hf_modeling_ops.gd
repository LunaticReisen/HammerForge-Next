@tool
class_name HFModelingOps
extends RefCounted
## P1 modeling operations for HammerForge Next:
## - Cross-Brush Bridge (anti-twist quad/polygon loft between two faces)
## - Loop Cut (bisects selected edge or brush longest axis, keeping both halves)
## - Convex-Safe Recessed Inset (splits recessed quad into 4 convex frame brushes + backplate)


static func _make_face(
	world_verts: PackedVector3Array, outward_ref: Vector3, template: FaceData = null
) -> FaceData:
	var verts := world_verts.duplicate()
	if verts.size() >= 3:
		# HammerForge FaceData winds clockwise when viewed from outside.
		var n := (verts[2] - verts[0]).cross(verts[1] - verts[0])
		if n.dot(outward_ref) < 0.0:
			verts.reverse()
	var f := FaceData.new()
	f.local_verts = verts
	if template != null:
		f.copy_appearance_from(template)
		f.smoothing_group = 0
	f.ensure_geometry()
	if f.normal.dot(outward_ref) < 0.0 and f.local_verts.size() >= 3:
		f.local_verts.reverse()
		f.ensure_geometry()
	return f


static func bridge_selected_faces(root: Node3D) -> Dictionary:
	if root == null or not root.get("brush_system"):
		return {"ok": false, "message": "Bridge: no level root"}
	var sel: Dictionary = root.get("face_selection") if root.get("face_selection") is Dictionary else {}
	var picks: Array = []
	for key in sel.keys():
		var brush = root._find_brush_by_id(str(key))
		if not (brush is DraftBrush):
			continue
		var indices: Array = sel[key]
		for fi in indices:
			var idx := int(fi)
			if idx >= 0 and idx < brush.faces.size() and brush.faces[idx] != null:
				picks.append({"brush": brush, "face": brush.faces[idx] as FaceData})
	if picks.size() != 2:
		return {"ok": false, "message": "Select 2 faces on 2 brushes to Bridge"}
	var brush_a: DraftBrush = picks[0]["brush"]
	var brush_b: DraftBrush = picks[1]["brush"]
	if brush_a == brush_b:
		return {"ok": false, "message": "Bridge requires 2 faces on 2 separate brushes"}
	var face_a: FaceData = picks[0]["face"]
	var face_b: FaceData = picks[1]["face"]
	var n := face_a.local_verts.size()
	if n < 3 or face_b.local_verts.size() != n:
		return {"ok": false, "message": "Bridge requires 2 faces with the same vertex count"}

	var ring_a := PackedVector3Array()
	var ring_b := PackedVector3Array()
	var center_a := Vector3.ZERO
	var center_b := Vector3.ZERO
	for i in n:
		var wa: Vector3 = brush_a.global_transform * face_a.local_verts[i]
		var wb: Vector3 = brush_b.global_transform * face_b.local_verts[i]
		ring_a.append(wa)
		ring_b.append(wb)
		center_a += wa
		center_b += wb
	center_a /= float(n)
	center_b /= float(n)
	var span := center_b - center_a
	if span.length() < 0.02:
		return {"ok": false, "message": "Bridge faces are overlapping"}

	# Find minimum-twist pairing across both forward and reversed ring_b orders.
	var best_ring_b := ring_b.duplicate()
	var best_cost := INF
	for rev in [true, false]:
		var cand := ring_b.duplicate()
		if rev:
			cand.reverse()
		for shift in n:
			var cost := 0.0
			for i in n:
				var p_a: Vector3 = ring_a[i]
				var p_b: Vector3 = cand[(i + shift) % n]
				cost += p_a.distance_squared_to(p_b)
			if cost < best_cost:
				best_cost = cost
				best_ring_b = PackedVector3Array()
				for i in n:
					best_ring_b.append(cand[(i + shift) % n])

	var bridge_center := (center_a + center_b) * 0.5
	var na := face_a.normal_through(brush_a.global_transform.basis).normalized()
	var nb := face_b.normal_through(brush_b.global_transform.basis).normalized()
	var span_dir := span.normalized()

	if _can_merge_aligned_brushes(brush_a, brush_b, ring_a, best_ring_b, na, nb, span_dir):
		var merged := _build_aligned_merged_brush(
			root, brush_a, brush_b, face_a, face_b, ring_a, span_dir
		)
		if not merged.is_empty():
			root.brush_system.delete_brush_by_id(str(brush_a.brush_id))
			root.brush_system.delete_brush_by_id(str(brush_b.brush_id))
			if root.has_method("clear_face_selection"):
				root.clear_face_selection()
			elif root.get("face_selection") is Dictionary:
				root.face_selection.clear()
			return {
				"ok": true,
				"message": "Merged & bridged 2 aligned brushes",
				"created": merged,
				"merged": true,
			}

	var faces: Array = []
	var cap_a := _make_face(_offset_ring(ring_a, -bridge_center), center_a - bridge_center, face_a)
	cap_a.face_type = FaceData.FaceType.HIDDEN
	faces.append(cap_a)
	var cap_b := _make_face(_offset_ring(best_ring_b, -bridge_center), center_b - bridge_center, face_a)
	cap_b.face_type = FaceData.FaceType.HIDDEN
	faces.append(cap_b)
	for i in n:
		var nxt := (i + 1) % n
		var quad := PackedVector3Array([
			ring_a[i] - bridge_center,
			ring_a[nxt] - bridge_center,
			best_ring_b[nxt] - bridge_center,
			best_ring_b[i] - bridge_center,
		])
		var q_center := (quad[0] + quad[1] + quad[2] + quad[3]) * 0.25
		faces.append(_make_face(quad, q_center, face_a))

	var bridge_xform := Transform3D(Basis.IDENTITY, bridge_center)
	var created: PackedStringArray = root.brush_system.create_brushes_from_face_sets(
		[faces], bridge_xform, brush_a.material_override
	)
	if created.is_empty():
		return {"ok": false, "message": "Bridge failed to build convex brush"}
	face_a.face_type = FaceData.FaceType.HIDDEN
	face_b.face_type = FaceData.FaceType.HIDDEN
	brush_a.rebuild_preview()
	brush_b.rebuild_preview()
	if root.has_method("tag_brush_dirty"):
		root.tag_brush_dirty(str(brush_a.brush_id))
		root.tag_brush_dirty(str(brush_b.brush_id))
	if root.has_method("clear_face_selection"):
		root.clear_face_selection()
	elif root.get("face_selection") is Dictionary:
		root.face_selection.clear()
	return {
		"ok": true,
		"message": "Bridged 2 faces (interior caps set to NoDraw)",
		"created": created,
		"merged": false,
	}


static func _offset_ring(ring: PackedVector3Array, delta: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(ring.size())
	for i in ring.size():
		out[i] = ring[i] + delta
	return out


static func _brush_world_verts(brush: DraftBrush) -> PackedVector3Array:
	var out := PackedVector3Array()
	var xf := brush.global_transform
	for f in brush.faces:
		if f == null:
			continue
		for v in (f as FaceData).local_verts:
			var wv: Vector3 = xf * v
			var seen := false
			for existing in out:
				if existing.distance_squared_to(wv) < 0.0001:
					seen = true
					break
			if not seen:
				out.append(wv)
	return out


static func _can_merge_aligned_brushes(
	brush_a: DraftBrush,
	brush_b: DraftBrush,
	ring_a: PackedVector3Array,
	best_ring_b: PackedVector3Array,
	na: Vector3,
	nb: Vector3,
	span_dir: Vector3
) -> bool:
	if brush_a.operation == CSGShape3D.OPERATION_SUBTRACTION or brush_b.operation == CSGShape3D.OPERATION_SUBTRACTION:
		return false
	if na.dot(nb) > -0.995 or na.dot(span_dir) < 0.995:
		return false
	var n := ring_a.size()
	for i in n:
		var d := best_ring_b[i] - ring_a[i]
		var perp := d - span_dir * d.dot(span_dir)
		if perp.length() > 0.025:
			return false
	var base_origin := ring_a[0]
	for b in [brush_a, brush_b]:
		var verts := _brush_world_verts(b)
		if verts.is_empty():
			return false
		for wv in verts:
			var rel := wv - base_origin
			var proj := rel - span_dir * rel.dot(span_dir)
			var matched := false
			for rv in ring_a:
				var rrel := rv - base_origin
				var rproj := rrel - span_dir * rrel.dot(span_dir)
				if proj.distance_to(rproj) <= 0.03:
					matched = true
					break
			if not matched:
				return false
	return true


static func _find_template_face_by_normal(brush: DraftBrush, world_normal: Vector3, fallback: FaceData) -> FaceData:
	var best := fallback
	var best_dot := 0.85
	var b := brush.global_transform.basis
	for f in brush.faces:
		if f == null:
			continue
		var fd := f as FaceData
		fd.ensure_geometry()
		var d := fd.normal_through(b).normalized().dot(world_normal)
		if d > best_dot:
			best_dot = d
			best = fd
	return best


static func _build_aligned_merged_brush(
	root: Node3D,
	brush_a: DraftBrush,
	brush_b: DraftBrush,
	face_a: FaceData,
	face_b: FaceData,
	ring_a: PackedVector3Array,
	span_dir: Vector3
) -> PackedStringArray:
	var min_t := INF
	var max_t := -INF
	for wv in _brush_world_verts(brush_a):
		min_t = minf(min_t, wv.dot(span_dir))
	for wv in _brush_world_verts(brush_b):
		max_t = maxf(max_t, wv.dot(span_dir))
	if not is_finite(min_t) or not is_finite(max_t) or max_t - min_t < 0.02:
		return PackedStringArray()

	var n := ring_a.size()
	var cap_a_world := PackedVector3Array()
	var cap_b_world := PackedVector3Array()
	var cross_centroid := Vector3.ZERO
	for i in n:
		var pt := ring_a[i]
		var t_pt := pt.dot(span_dir)
		var pa := pt + span_dir * (min_t - t_pt)
		var pb := pt + span_dir * (max_t - t_pt)
		cap_a_world.append(pa)
		cap_b_world.append(pb)
		cross_centroid += pt
	cross_centroid /= float(n)
	var mid_t := (min_t + max_t) * 0.5
	var merged_center := cross_centroid + span_dir * (mid_t - cross_centroid.dot(span_dir))

	var back_a_tpl := _find_template_face_by_normal(brush_a, -span_dir, face_a)
	var back_b_tpl := _find_template_face_by_normal(brush_b, span_dir, face_b)
	var faces: Array = []
	faces.append(_make_face(_offset_ring(cap_a_world, -merged_center), -span_dir, back_a_tpl))
	faces.append(_make_face(_offset_ring(cap_b_world, -merged_center), span_dir, back_b_tpl))
	for i in n:
		var nxt := (i + 1) % n
		var side_quad := PackedVector3Array([
			cap_a_world[i] - merged_center,
			cap_a_world[nxt] - merged_center,
			cap_b_world[nxt] - merged_center,
			cap_b_world[i] - merged_center,
		])
		var edge := cap_a_world[nxt] - cap_a_world[i]
		var outward := edge.cross(span_dir).normalized()
		if outward.dot((side_quad[0] + side_quad[1] + side_quad[2] + side_quad[3]) * 0.25) < 0.0:
			outward = -outward
		var side_tpl := _find_template_face_by_normal(brush_a, outward, face_a)
		faces.append(_make_face(side_quad, outward, side_tpl))

	var xform := Transform3D(Basis.IDENTITY, merged_center)
	return root.brush_system.create_brushes_from_face_sets([faces], xform, brush_a.material_override)


static func loop_cut_selection(
	root: Node3D, selected_brushes: Array = [], camera: Camera3D = null
) -> Dictionary:
	if root == null:
		return {"ok": false, "message": "Loop Cut: no level root"}

	# 1) Edge-mode Loop Cut: bisect perpendicularly at selected edge midpoint.
	var vs = root.get("vertex_system")
	if vs != null and vs.get("selected_edges") is Dictionary and not vs.selected_edges.is_empty():
		for bid in vs.selected_edges.keys():
			var brush = root._find_brush_by_id(str(bid))
			if not (brush is DraftBrush):
				continue
			var edges: Array = vs.selected_edges[bid]
			if edges.is_empty():
				continue
			var e = edges[0]
			var verts: PackedVector3Array = vs.get_brush_vertices(brush)
			var i0 := int(e[0])
			var i1 := int(e[1])
			if i0 < 0 or i1 < 0 or i0 >= verts.size() or i1 >= verts.size():
				continue
			var p0: Vector3 = brush.global_transform * verts[i0]
			var p1: Vector3 = brush.global_transform * verts[i1]
			var dir := (p1 - p0)
			if dir.length() < 0.01:
				continue
			var mid := (p0 + p1) * 0.5
			var plane := Plane(dir.normalized(), mid)
			var cut := int(root.clip_brushes_keeping([str(bid)], plane, 0, -1))
			if cut > 0:
				return {"ok": true, "message": "Loop Cut applied on edge"}

	# 2) Brush-mode Loop Cut: bisect selected brushes along longest axis.
	var brush_ids: Array = []
	var combined := AABB()
	var seeded := false
	for b in selected_brushes:
		if b is DraftBrush and is_instance_valid(b):
			brush_ids.append(str((b as DraftBrush).brush_id))
			var b_box: AABB = root.brush_system.world_bounds_of(b)
			combined = combined.merge(b_box) if seeded else b_box
			seeded = true
	if brush_ids.is_empty():
		return {"ok": false, "message": "Select a brush or edge to Loop Cut"}

	var sz := combined.size
	var axis_vec := Vector3.RIGHT
	if sz.z >= sz.x and sz.z >= sz.y:
		axis_vec = Vector3.BACK
	elif sz.y > sz.x and sz.y > sz.z:
		axis_vec = Vector3.UP
	elif camera != null and is_instance_valid(camera) and absf(sz.x - sz.z) < 0.1:
		var fwd := -camera.global_transform.basis.z
		axis_vec = Vector3.RIGHT if absf(fwd.x) >= absf(fwd.z) else Vector3.BACK

	var center := combined.get_center()
	var cut_plane := Plane(axis_vec, center)
	var cuts := int(root.clip_brushes_keeping(brush_ids, cut_plane, 0, -1))
	if cuts <= 0:
		return {"ok": false, "message": "Loop Cut missed selected brushes"}
	return {"ok": true, "message": "Loop Cut split %d brush(es)" % cuts}


static func _make_prism_faces(
	front_quad: PackedVector3Array,
	depth_vec: Vector3,
	template: FaceData,
	hidden_side_indices: PackedInt32Array = PackedInt32Array()
) -> Array:
	var back_quad := PackedVector3Array()
	var center := Vector3.ZERO
	for v in front_quad:
		center += v
		back_quad.append(v + depth_vec)
	for v in back_quad:
		center += v
	center /= 8.0

	var faces: Array = []
	var f_center := (front_quad[0] + front_quad[1] + front_quad[2] + front_quad[3]) * 0.25
	var b_center := (back_quad[0] + back_quad[1] + back_quad[2] + back_quad[3]) * 0.25
	faces.append(_make_face(front_quad, f_center - center, template))
	faces.append(_make_face(back_quad, b_center - center, template))
	for i in 4:
		var nxt := (i + 1) % 4
		var side := PackedVector3Array([front_quad[i], front_quad[nxt], back_quad[nxt], back_quad[i]])
		var s_center := (side[0] + side[1] + side[2] + side[3]) * 0.25
		var sf := _make_face(side, s_center - center, template)
		if hidden_side_indices.has(i):
			sf.face_type = FaceData.FaceType.HIDDEN
		faces.append(sf)
	return faces


static func inset_face_recess_convex(
	root: Node3D,
	brush_id: String,
	face_index: int,
	inset_dist: float,
	depth: float,
	split_convex_recess: bool = true
) -> Dictionary:
	if root == null:
		return {"ok": false, "message": "Inset: no level root"}
	if not split_convex_recess or depth >= -0.001:
		var ok := bool(root.inset_face(brush_id, face_index, inset_dist, depth))
		return {
			"ok": ok,
			"message": "Face inset applied" if ok else "Inset failed — distance too large or face too small",
		}

	var raw_brush = root._find_brush_by_id(brush_id)
	if not (raw_brush is DraftBrush):
		return {"ok": false, "message": "Inset: brush not found"}
	var brush := raw_brush as DraftBrush
	if face_index < 0 or face_index >= brush.faces.size():
		return {"ok": false, "message": "Inset: face not found"}
	var face: FaceData = brush.faces[face_index]
	if face == null or face.local_verts.size() != 4:
		var ok := bool(root.inset_face(brush_id, face_index, inset_dist, depth))
		return {
			"ok": ok,
			"message": "Face inset applied" if ok else "Inset failed",
		}

	var xform: Transform3D = brush.global_transform
	var world_n: Vector3 = (xform.basis * face.normal).normalized()
	var outer := PackedVector3Array()
	var centroid := Vector3.ZERO
	for v in face.local_verts:
		var w: Vector3 = xform * v
		outer.append(w)
		centroid += w
	centroid /= 4.0

	var inner := PackedVector3Array()
	for w in outer:
		var to_c := centroid - w
		if inset_dist >= to_c.length() - 0.02:
			return {"ok": false, "message": "Inset distance too large for this face"}
		inner.append(w + to_c.normalized() * inset_dist)

	# Measure brush thickness along world_n so the recessed frame fits cleanly.
	var min_proj := INF
	var max_proj := -INF
	for f in brush.faces:
		if f == null:
			continue
		for lv in (f as FaceData).local_verts:
			var p: float = (xform * lv).dot(world_n)
			min_proj = minf(min_proj, p)
			max_proj = maxf(max_proj, p)
	var thickness := maxf(0.1, max_proj - min_proj)
	var recess := minf(absf(depth), maxf(0.05, thickness - 0.05))
	var full_depth: Vector3 = -world_n * thickness
	var recess_vec: Vector3 = -world_n * recess
	var back_thickness := thickness - recess

	var face_sets: Array = []
	# Side 1 (outer[nxt]->inner[nxt]) and Side 3 (inner[i]->outer[i]) touch adjacent frame brushes.
	var frame_hidden := PackedInt32Array([1, 3])
	for i in 4:
		var nxt := (i + 1) % 4
		var frame_quad := PackedVector3Array([outer[i], outer[nxt], inner[nxt], inner[i]])
		face_sets.append(_make_prism_faces(frame_quad, full_depth, face, frame_hidden))
	if back_thickness > 0.04:
		var back_front := PackedVector3Array()
		for w in inner:
			back_front.append(w + recess_vec)
		# All 4 sides of the recessed backplate sit flush against the 4 frame brushes.
		face_sets.append(_make_prism_faces(back_front, -world_n * back_thickness, face, PackedInt32Array([0, 1, 2, 3])))

	var created: PackedStringArray = root.brush_system.create_brushes_from_face_sets(
		face_sets, Transform3D.IDENTITY, brush.material_override
	)
	if created.is_empty():
		return {"ok": false, "message": "Convex inset failed"}
	root.brush_system.delete_brush(brush)
	return {"ok": true, "message": "Convex recessed inset created (%d brushes)" % created.size()}
