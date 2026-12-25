@tool
extends RefCounted
class_name FaceSelector


static func intersect_brushes(brushes: Array, ray_origin: Vector3, ray_dir: Vector3) -> Dictionary:
	var best_distance = INF
	var best_hit: Dictionary = {}
	for brush in brushes:
		if brush == null:
			continue
		if not brush.has_method("get_faces"):
			continue
		var hit = _intersect_brush(brush, ray_origin, ray_dir, best_distance)
		if not hit.is_empty():
			best_distance = float(hit.get("distance", best_distance))
			best_hit = hit
	return best_hit


static func _intersect_brush(
	brush: Node3D, ray_origin: Vector3, ray_dir: Vector3, best_distance: float
) -> Dictionary:
	var faces: Array = brush.call("get_faces") if brush.has_method("get_faces") else []
	if faces.is_empty():
		return {}
	var xform := brush.global_transform
	var inv := xform.affine_inverse()
	var n_basis := FaceData.normal_basis(xform.basis)
	var local_origin := inv * ray_origin
	var local_dir := (inv.basis * ray_dir).normalized()
	var face_index := 0
	var best_hit: Dictionary = {}
	var best_planar_face = null
	var best_planar_idx := -1
	var best_planar_local := Vector3.ZERO
	var best_planar_world := Vector3.ZERO
	var best_planar_a := Vector3.ZERO
	var best_planar_b := Vector3.ZERO
	var best_planar_c := Vector3.ZERO
	var best_planar_i := -1

	for face in faces:
		if face == null:
			face_index += 1
			continue
		if face.has_method("ensure_geometry"):
			face.ensure_geometry()
		var has_disp: bool = face.get("displacement") != null
		if not has_disp:
			var lv: PackedVector3Array = face.local_verts
			var cnt := lv.size()
			if cnt < 3:
				face_index += 1
				continue
			# Backface culling prevents grazing rays from piercing front/top faces
			# and hitting back or bottom inner walls.
			var fn: Vector3 = face.normal
			if fn.length_squared() > 0.0001 and fn.dot(local_dir) >= 0.001:
				face_index += 1
				continue
			var v0: Vector3 = lv[0]
			for i in range(1, cnt - 1):
				var v1: Vector3 = lv[i]
				var v2: Vector3 = lv[i + 1]
				var t_hit := _ray_triangle(local_origin, local_dir, v0, v1, v2)
				if t_hit < 0.0:
					continue
				var hit_local := local_origin + local_dir * t_hit
				var hit_world := xform * hit_local
				var distance := ray_origin.distance_to(hit_world)
				if distance >= best_distance:
					continue
				best_distance = distance
				best_hit = {}
				best_planar_face = face
				best_planar_idx = face_index
				best_planar_local = hit_local
				best_planar_world = hit_world
				best_planar_a = v0
				best_planar_b = v1
				best_planar_c = v2
				best_planar_i = i
			face_index += 1
			continue

		if not face.has_method("triangulate"):
			face_index += 1
			continue
		var tri = face.triangulate()
		var verts: PackedVector3Array = tri.get("verts", PackedVector3Array())
		var uvs: PackedVector2Array = tri.get("uvs", PackedVector2Array())
		@warning_ignore("integer_division")
		var tri_count = verts.size() / 3
		for t in range(tri_count):
			var idx = t * 3
			var a = verts[idx]
			var b = verts[idx + 1]
			var c = verts[idx + 2]
			var t_hit = _ray_triangle(local_origin, local_dir, a, b, c)
			if t_hit < 0.0:
				continue
			var hit_local = local_origin + local_dir * t_hit
			var hit_world = xform * hit_local
			var distance = ray_origin.distance_to(hit_world)
			if distance >= best_distance:
				continue
			var bary = _barycentric(hit_local, a, b, c)
			var uv = Vector2.ZERO
			if uvs.size() >= idx + 3:
				uv = _bary_uv(uvs[idx], uvs[idx + 1], uvs[idx + 2], bary)
			var tri_n: Vector3 = n_basis * (c - a).cross(b - a)
			if tri_n.length_squared() < 0.0001:
				tri_n = n_basis * face.normal
			if tri_n.length_squared() > 0.0001:
				tri_n = tri_n.normalized()
				if tri_n.dot(ray_dir) > 0.0:
					tri_n = -tri_n
			else:
				tri_n = Vector3.UP
			best_distance = distance
			best_planar_face = null
			best_hit = {
				"brush": brush,
				"face_idx": face_index,
				"position": hit_world,
				"normal": tri_n,
				"uv": uv,
				"distance": distance
			}
		face_index += 1

	if best_planar_face != null:
		var source_uvs: PackedVector2Array = best_planar_face.custom_uvs
		var lv_win: PackedVector3Array = best_planar_face.local_verts
		if source_uvs.size() != lv_win.size() and best_planar_face.has_method("_project_uvs_for_vertices"):
			source_uvs = best_planar_face._project_uvs_for_vertices(lv_win)
		var uv_win := Vector2.ZERO
		if source_uvs.size() > best_planar_i + 1 and best_planar_i >= 1:
			var bary_win := _barycentric(best_planar_local, best_planar_a, best_planar_b, best_planar_c)
			uv_win = _bary_uv(source_uvs[0], source_uvs[best_planar_i], source_uvs[best_planar_i + 1], bary_win)
		var wn_planar: Vector3 = n_basis * best_planar_face.normal
		if wn_planar.length_squared() < 0.0001:
			wn_planar = n_basis * (best_planar_c - best_planar_a).cross(best_planar_b - best_planar_a)
		if wn_planar.length_squared() > 0.0001:
			wn_planar = wn_planar.normalized()
			if wn_planar.dot(ray_dir) > 0.0:
				wn_planar = -wn_planar
		else:
			wn_planar = Vector3.UP
		best_hit = {
			"brush": brush,
			"face_idx": best_planar_idx,
			"position": best_planar_world,
			"normal": wn_planar,
			"uv": uv_win,
			"distance": best_distance
		}
	return best_hit


static func _ray_triangle(
	origin: Vector3, dir: Vector3, a: Vector3, b: Vector3, c: Vector3
) -> float:
	var e1 = b - a
	var e2 = c - a
	var p = dir.cross(e2)
	var det = e1.dot(p)
	if abs(det) < 0.000001:
		return -1.0
	var inv_det = 1.0 / det
	var tvec = origin - a
	var u = tvec.dot(p) * inv_det
	if u < 0.0 or u > 1.0:
		return -1.0
	var qvec = tvec.cross(e1)
	var v = dir.dot(qvec) * inv_det
	if v < 0.0 or u + v > 1.0:
		return -1.0
	var t = e2.dot(qvec) * inv_det
	return t if t >= 0.0 else -1.0


static func _barycentric(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var v0 = b - a
	var v1 = c - a
	var v2 = p - a
	var d00 = v0.dot(v0)
	var d01 = v0.dot(v1)
	var d11 = v1.dot(v1)
	var d20 = v2.dot(v0)
	var d21 = v2.dot(v1)
	var denom = d00 * d11 - d01 * d01
	if abs(denom) < 0.000001:
		return Vector3(1, 0, 0)
	var v = (d11 * d20 - d01 * d21) / denom
	var w = (d00 * d21 - d01 * d20) / denom
	var u = 1.0 - v - w
	return Vector3(u, v, w)


static func _bary_uv(uv0: Vector2, uv1: Vector2, uv2: Vector2, bary: Vector3) -> Vector2:
	return uv0 * bary.x + uv1 * bary.y + uv2 * bary.z
