@tool
class_name HFBevelSystem
extends RefCounted

## Bevel (chamfer) system for HammerForge.
## Supports edge bevel (replace a sharp edge with rounded segments) and
## face inset (shrink a face inward and connect with angled transition faces).

# Preloaded under their global names so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const FaceData = preload("res://addons/hammerforge/face_data.gd")
const DraftBrush = preload("res://addons/hammerforge/brush_instance.gd")
const HFLog = preload("res://addons/hammerforge/hf_log.gd")
const HFConvexClip = preload("res://addons/hammerforge/hf_convex_clip.gd")
@warning_ignore_restore("shadowed_global_identifier")

var root: Node3D  # LevelRoot


func _init(p_root: Node3D = null) -> void:
	root = p_root


# ---------------------------------------------------------------------------
# Edge Bevel
# ---------------------------------------------------------------------------


## Bevel an edge shared between two faces of a brush. Replaces the sharp edge
## with `segments` intermediate faces approximating a rounded profile.
## `radius` controls how far the bevel cuts into the brush.
## Returns true on success.
func bevel_edge(brush_id: String, edge: Array, segments: int = 2, radius: float = 2.0) -> bool:
	if edge.size() < 2:
		HFLog.warn("HFBevelSystem: edge needs 2 vertex indices")
		return false
	segments = clampi(segments, 1, 16)
	if not is_finite(radius):
		HFLog.warn("HFBevelSystem: bevel radius must be finite")
		return false
	if radius <= 0.0:
		# Typing 0 is how a user says "actually, no bevel". Coercing it to 0.01
		# gave them a bevel they did not ask for and reported success over it.
		HFLog.warn("HFBevelSystem: bevel radius must be greater than zero")
		return false
	var brush: Node3D = root.find_brush_by_id(brush_id)
	if not brush:
		return false
	var faces: Array = brush.faces
	if faces.is_empty():
		return false
	var vi_a: int = edge[0]
	var vi_b: int = edge[1]
	if vi_a == vi_b:
		HFLog.warn("HFBevelSystem: an edge needs two different vertices")
		return false
	var all_verts: PackedVector3Array = _get_unique_verts(faces)
	if vi_a < 0 or vi_a >= all_verts.size() or vi_b < 0 or vi_b >= all_verts.size():
		HFLog.warn("HFBevelSystem: vertex index out of range")
		return false
	var va: Vector3 = all_verts[vi_a]
	var vb: Vector3 = all_verts[vi_b]
	var adjacent: Array = _find_faces_sharing_edge(faces, va, vb)
	if adjacent.size() < 2:
		HFLog.warn(
			"HFBevelSystem: edge must be shared by exactly 2 faces, found %d" % adjacent.size()
		)
		return false
	return bevel_edges_by_positions(brush_id, [[va, vb]], segments, radius) > 0


## Atomically bevel multiple edges on a single brush using convex half-space
## clip planes. End caps and multi-edge corner patches stay watertight and
## strictly convex with zero sequential vertex-index corruption.
## Returns the number of beveled edges, or 0 on failure.
func bevel_edges_by_positions(
	brush_id: String, edge_pairs: Array, segments: int = 2, radius: float = 0.25
) -> int:
	if edge_pairs.is_empty():
		return 0
	segments = clampi(segments, 1, 16)
	if not is_finite(radius) or radius <= 0.0:
		HFLog.warn("HFBevelSystem: bevel radius must be finite and greater than zero")
		return 0
	var brush: Node3D = root.find_brush_by_id(brush_id)
	if not brush:
		return 0
	var faces: Array = brush.faces
	if faces.is_empty():
		return 0
	var sculpted_corners := _sculpted_corners(faces)
	var result: Dictionary = compute_beveled_faces(faces, edge_pairs, segments, radius)
	if not bool(result.get("ok", false)):
		HFLog.warn("HFBevelSystem: bevel failed to produce a valid convex solid")
		return 0
	var typed_faces: Array[FaceData] = []
	for f in result.get("faces", []):
		if f is FaceData:
			typed_faces.append(f as FaceData)
	if typed_faces.size() < HFConvexClip.MIN_SOLID_FACES:
		return 0
	brush.faces = typed_faces
	_resample_moved_sculpts(sculpted_corners)
	_mark_brush_dirty(brush)
	return int(result.get("edge_count", 0))


## Compute the safe maximum bevel radius for an edge shared by `face0` and
## `face1`, measured strictly along the inward pull-back vectors so opposite
## edges beveled together never self-intersect.
func compute_edge_max_radius(
	face0: FaceData,
	face1: FaceData,
	va: Vector3,
	_vb: Vector3,
	pull0: Vector3,
	pull1: Vector3
) -> float:
	var ext0 := 0.0
	for v in face0.local_verts:
		ext0 = maxf(ext0, (v - va).dot(pull0))
	var ext1 := 0.0
	for v in face1.local_verts:
		ext1 = maxf(ext1, (v - va).dot(pull1))
	return 0.45 * minf(ext0, ext1)


## Selection-aware safe maximum bevel radius:
## - If a face has another competing selected edge, clamp to 0.48 * distance to prevent overlap.
## - If no competing selected edge shares that face, relax up to 0.95 * full span.
func compute_edge_max_radius_in_selection(
	_faces: Array,
	edge_pairs: Array,
	edge_idx: int,
	face0: FaceData,
	face1: FaceData,
	va: Vector3,
	_vb: Vector3,
	pull0: Vector3,
	pull1: Vector3,
	tol: float = 0.02
) -> float:
	var cap0 := _face_edge_span_cap(face0, pull0, va, edge_pairs, edge_idx, tol)
	var cap1 := _face_edge_span_cap(face1, pull1, va, edge_pairs, edge_idx, tol)
	return minf(cap0, cap1)


func _face_edge_span_cap(
	face: FaceData,
	pull: Vector3,
	va: Vector3,
	edge_pairs: Array,
	edge_idx: int,
	tol: float = 0.02
) -> float:
	var ext := 0.0
	for v in face.local_verts:
		ext = maxf(ext, (v - va).dot(pull))
	if ext <= 0.005:
		return 0.0
	var has_competing := false
	var min_comp := INF
	for j in range(edge_pairs.size()):
		if j == edge_idx:
			continue
		var pair_j = edge_pairs[j]
		if not (pair_j is Array) or pair_j.size() < 2:
			continue
		var pa: Vector3 = pair_j[0]
		var pb: Vector3 = pair_j[1]
		if _point_on_face_verts(face, pa, tol) and _point_on_face_verts(face, pb, tol):
			var da := (pa - va).dot(pull)
			var db := (pb - va).dot(pull)
			# Only opposing/separated edges along `pull` compete for span (skip adjacent sides starting at va/vb).
			if da > 0.01 and db > 0.01:
				has_competing = true
				min_comp = minf(min_comp, minf(da, db))
	if has_competing:
		var span := minf(ext, min_comp) if is_finite(min_comp) else ext
		return 0.48 * span
	return 0.95 * ext


static func _point_on_face_verts(face: FaceData, p: Vector3, tol: float = 0.02) -> bool:
	for v in face.local_verts:
		if v.distance_to(p) <= tol:
			return true
	return false


## Build outward-facing half-space bevel clip planes for all valid edges in
## `edge_pairs` (`Array` of `[va, vb]` in brush-local space).
func build_bevel_planes_for_edges(
	faces: Array, edge_pairs: Array, segments: int, radius: float
) -> Dictionary:
	var planes_out: Array = []
	var valid_edges := 0
	if faces.is_empty() or edge_pairs.is_empty() or not is_finite(radius) or radius <= 0.0:
		return {"planes": planes_out, "edge_count": 0}
	segments = clampi(segments, 1, 16)
	var centroid: Vector3 = HFConvexClip.interior_point(faces)
	for pair_idx in range(edge_pairs.size()):
		var pair = edge_pairs[pair_idx]
		if not (pair is Array) or pair.size() < 2:
			continue
		var va: Vector3 = pair[0]
		var vb: Vector3 = pair[1]
		if va.distance_to(vb) < 0.005:
			continue
		var adj: Array = _find_faces_sharing_edge(faces, va, vb)
		if adj.size() < 2:
			continue
		var f0: FaceData = faces[adj[0]]
		var f1: FaceData = faces[adj[1]]
		if f0 == null or f1 == null:
			continue
		f0.ensure_geometry()
		f1.ensure_geometry()
		var n0: Vector3 = f0.normal
		var n1: Vector3 = f1.normal
		if n0.length_squared() < 0.5 or n1.length_squared() < 0.5:
			continue
		if n0.dot(n1) >= 0.999:
			continue
		var edge_dir: Vector3 = (vb - va).normalized()
		var pull0: Vector3 = n0.cross(edge_dir)
		var pull1: Vector3 = edge_dir.cross(n1)
		if pull0.length_squared() < 1e-8 or pull1.length_squared() < 1e-8:
			continue
		pull0 = pull0.normalized()
		pull1 = pull1.normalized()
		if pull0.dot(centroid - va) < 0.0:
			pull0 = -pull0
		if pull1.dot(centroid - va) < 0.0:
			pull1 = -pull1
		var cap: float = compute_edge_max_radius_in_selection(
			faces, edge_pairs, pair_idx, f0, f1, va, vb, pull0, pull1
		)
		if cap <= 0.005:
			continue
		var eff_r: float = minf(radius, cap)
		var arc: PackedVector3Array = _compute_arc_general(va, n0, n1, pull0, pull1, eff_r, segments)
		var added_for_edge := 0
		for i in range(segments):
			var chord: Vector3 = arc[i + 1] - arc[i]
			if chord.length_squared() < 1e-10:
				continue
			var bevel_n: Vector3 = edge_dir.cross(chord)
			if bevel_n.length_squared() < 1e-10:
				continue
			bevel_n = bevel_n.normalized()
			if bevel_n.dot(arc[i] - centroid) < 0.0:
				bevel_n = -bevel_n
			var plane := Plane(bevel_n, bevel_n.dot(arc[i]))
			planes_out.append({
				"plane": plane,
				"template": f0,
				"smoothing": 1 if segments >= 2 else 0,
			})
			added_for_edge += 1
		if added_for_edge > 0:
			valid_edges += 1
	return {"planes": planes_out, "edge_count": valid_edges}


## Pure geometric computation: duplicate `orig_faces` and sequentially clip with
## every bevel half-space plane. Returns `{ok, faces, edge_count}`.
func compute_beveled_faces(
	orig_faces: Array, edge_pairs: Array, segments: int, radius: float
) -> Dictionary:
	var built: Dictionary = build_bevel_planes_for_edges(orig_faces, edge_pairs, segments, radius)
	var planes: Array = built.get("planes", [])
	var edge_count: int = int(built.get("edge_count", 0))
	if planes.is_empty() or edge_count <= 0:
		return {"ok": false, "faces": [], "edge_count": 0}
	var res: Dictionary = _apply_bevel_planes(orig_faces, planes)
	res["edge_count"] = edge_count if bool(res.get("ok", false)) else 0
	return res


## Atomically bevel one or more vertices on a single brush using convex
## half-space clip planes. `segments == 1` yields a flat chamfer corner;
## `segments >= 2` yields a rounded multi-segment corner.
## Returns the number of beveled vertices, or 0 on failure.
func bevel_vertices_by_positions(
	brush_id: String, vert_positions: Array, segments: int = 1, radius: float = 0.25
) -> int:
	if vert_positions.is_empty():
		return 0
	segments = clampi(segments, 1, 16)
	if not is_finite(radius) or radius <= 0.0:
		HFLog.warn("HFBevelSystem: vertex bevel radius must be finite and greater than zero")
		return 0
	var brush: Node3D = root.find_brush_by_id(brush_id)
	if not brush:
		return 0
	var faces: Array = brush.faces
	if faces.is_empty():
		return 0
	var sculpted_corners := _sculpted_corners(faces)
	var result: Dictionary = compute_beveled_vertices_faces(faces, vert_positions, segments, radius)
	if not bool(result.get("ok", false)):
		HFLog.warn("HFBevelSystem: vertex bevel failed to produce a valid convex solid")
		return 0
	var typed_faces: Array[FaceData] = []
	for f in result.get("faces", []):
		if f is FaceData:
			typed_faces.append(f as FaceData)
	if typed_faces.size() < HFConvexClip.MIN_SOLID_FACES:
		return 0
	brush.faces = typed_faces
	_resample_moved_sculpts(sculpted_corners)
	_mark_brush_dirty(brush)
	return int(result.get("vert_count", 0))


## Compute safe maximum vertex bevel radius: 45% of the shortest incident edge.
func compute_vertex_max_radius(faces: Array, v: Vector3, tol: float = 0.01) -> float:
	var min_len := INF
	var adj_count := 0
	for f in faces:
		if f == null or f.local_verts.size() < 3:
			continue
		var lv: PackedVector3Array = f.local_verts
		var n: int = lv.size()
		for i in range(n):
			if lv[i].distance_to(v) < tol:
				adj_count += 1
				var d_prev: float = lv[(i - 1 + n) % n].distance_to(v)
				var d_next: float = lv[(i + 1) % n].distance_to(v)
				if d_prev > 0.005:
					min_len = minf(min_len, d_prev)
				if d_next > 0.005:
					min_len = minf(min_len, d_next)
				break
	if adj_count < 3 or not is_finite(min_len):
		return 0.0
	return 0.45 * min_len


## Selection-aware maximum vertex bevel radius:
## 0.48 * len along any edge whose opposite vertex is also selected; 0.95 * len otherwise.
func compute_vertex_max_radius_in_selection(
	faces: Array, vert_positions: Array, v: Vector3, tol: float = 0.01
) -> float:
	var best_cap := INF
	var adj_count := 0
	for f in faces:
		if f == null or f.local_verts.size() < 3:
			continue
		var lv: PackedVector3Array = f.local_verts
		var n: int = lv.size()
		for i in range(n):
			if lv[i].distance_to(v) < tol:
				adj_count += 1
				for nb in [lv[(i - 1 + n) % n], lv[(i + 1) % n]]:
					var d: float = nb.distance_to(v)
					if d <= 0.005:
						continue
					var other_selected := false
					for ov_raw in vert_positions:
						var ov: Vector3 = ov_raw
						if ov.distance_to(v) >= tol and ov.distance_to(nb) < tol:
							other_selected = true
							break
					var ratio := 0.48 if other_selected else 0.95
					best_cap = minf(best_cap, ratio * d)
				break
	if adj_count < 3 or not is_finite(best_cap):
		return 0.0
	return best_cap


## Build outward-facing half-space bevel clip planes for vertices in `vert_positions`.
func build_bevel_planes_for_vertices(
	faces: Array, vert_positions: Array, segments: int, radius: float, tol: float = 0.01
) -> Dictionary:
	var planes_out: Array = []
	var valid_verts := 0
	if faces.is_empty() or vert_positions.is_empty() or not is_finite(radius) or radius <= 0.0:
		return {"planes": planes_out, "vert_count": 0}
	segments = clampi(segments, 1, 16)
	var centroid: Vector3 = HFConvexClip.interior_point(faces)
	for v_raw in vert_positions:
		var v: Vector3 = v_raw
		var adj_faces: Array[FaceData] = []
		var edge_dirs: Array[Vector3] = []
		for f_raw in faces:
			var f := f_raw as FaceData
			if f == null or f.local_verts.size() < 3:
				continue
			f.ensure_geometry()
			var lv: PackedVector3Array = f.local_verts
			var n: int = lv.size()
			for i in range(n):
				if lv[i].distance_to(v) < tol:
					adj_faces.append(f)
					for nb in [lv[(i - 1 + n) % n], lv[(i + 1) % n]]:
						var diff: Vector3 = nb - v
						if diff.length() > 0.005:
							var d := diff.normalized()
							var dup := false
							for ex in edge_dirs:
								if ex.dot(d) > 0.999:
									dup = true
									break
							if not dup:
								edge_dirs.append(d)
					break
		if adj_faces.size() < 3 or edge_dirs.size() < 3:
			continue
		var cap: float = compute_vertex_max_radius_in_selection(faces, vert_positions, v, tol)
		if cap <= 0.005:
			continue
		var eff_r: float = minf(radius, cap)
		var q_pts: Array[Vector3] = []
		for d in edge_dirs:
			q_pts.append(v + d * eff_r)
		var n_cut := Vector3.ZERO
		if q_pts.size() == 3:
			var cand: Vector3 = (q_pts[1] - q_pts[0]).cross(q_pts[2] - q_pts[0])
			if cand.length_squared() > 1e-10:
				n_cut = cand.normalized()
		if n_cut.length_squared() < 0.5:
			var sum_n := Vector3.ZERO
			for af in adj_faces:
				if af.normal.length_squared() > 0.5:
					sum_n += af.normal.normalized()
			if sum_n.length_squared() < 1e-8:
				continue
			n_cut = sum_n.normalized()
		if n_cut.dot(v - centroid) < 0.0:
			n_cut = -n_cut
		var tmpl: FaceData = adj_faces[0]
		if segments <= 1:
			var d_flat := 0.0
			if q_pts.size() == 3:
				d_flat = n_cut.dot(q_pts[0])
			else:
				for qp in q_pts:
					d_flat += n_cut.dot(qp)
				d_flat /= float(q_pts.size())
			if n_cut.dot(v) - d_flat <= 0.002:
				continue
			planes_out.append({
				"plane": Plane(n_cut, d_flat),
				"template": tmpl,
				"smoothing": 0,
			})
			valid_verts += 1
		else:
			var c_ball := Vector3.ZERO
			var solved := false
			if adj_faces.size() == 3:
				var n0: Vector3 = adj_faces[0].normal.normalized()
				var n1: Vector3 = adj_faces[1].normal.normalized()
				var n2: Vector3 = adj_faces[2].normal.normalized()
				var mat := Basis(n0, n1, n2).transposed()
				if absf(mat.determinant()) > 0.001:
					var rhs := Vector3(n0.dot(v) - eff_r, n1.dot(v) - eff_r, n2.dot(v) - eff_r)
					c_ball = mat.inverse() * rhs
					solved = true
			if not solved:
				var avg_cos := 0.0
				for af in adj_faces:
					avg_cos += maxf(0.25, af.normal.normalized().dot(n_cut))
				avg_cos /= float(adj_faces.size())
				c_ball = v - n_cut * (eff_r / avg_cos)
			planes_out.append({
				"plane": Plane(n_cut, n_cut.dot(c_ball) + eff_r),
				"template": tmpl,
				"smoothing": 1,
			})
			# Collect unique adjacent face normal bisectors so rounded edges blend smoothly.
			var bisectors: Array[Vector3] = []
			for i in range(adj_faces.size()):
				for j in range(i + 1, adj_faces.size()):
					var bi_raw: Vector3 = adj_faces[i].normal.normalized() + adj_faces[j].normal.normalized()
					if bi_raw.length_squared() < 1e-6:
						continue
					var bi := bi_raw.normalized()
					var dup_b := false
					for eb in bisectors:
						if eb.dot(bi) > 0.999:
							dup_b = true
							break
					if not dup_b:
						bisectors.append(bi)
			for s in range(1, segments):
				var t: float = float(s) / float(segments)
				for af in adj_faces:
					var u: Vector3 = _slerp_vec3(n_cut, af.normal.normalized(), t)
					planes_out.append({
						"plane": Plane(u, u.dot(c_ball) + eff_r),
						"template": tmpl,
						"smoothing": 1,
					})
				for bi in bisectors:
					var ub: Vector3 = _slerp_vec3(n_cut, bi, t)
					planes_out.append({
						"plane": Plane(ub, ub.dot(c_ball) + eff_r),
						"template": tmpl,
						"smoothing": 1,
					})
			valid_verts += 1
	return {"planes": planes_out, "vert_count": valid_verts}


func compute_beveled_vertices_faces(
	orig_faces: Array, vert_positions: Array, segments: int, radius: float
) -> Dictionary:
	if orig_faces.is_empty() or vert_positions.is_empty() or not is_finite(radius) or radius <= 0.0:
		return {"ok": false, "faces": [], "vert_count": 0}
	segments = clampi(segments, 1, 16)
	# Flat single-segment chamfer uses clean convex half-space clipping.
	if segments <= 1:
		var built: Dictionary = build_bevel_planes_for_vertices(orig_faces, vert_positions, segments, radius)
		var planes: Array = built.get("planes", [])
		var vert_count: int = int(built.get("vert_count", 0))
		if planes.is_empty() or vert_count <= 0:
			return {"ok": false, "faces": [], "vert_count": 0}
		var res: Dictionary = _apply_bevel_planes(orig_faces, planes)
		res["vert_count"] = vert_count if bool(res.get("ok", false)) else 0
		return res

	# Multi-segment rounded corner: direct Quadratic Bezier Triangle patch
	# (strictly N*N clean triangles per 3-valence corner — zero hex/pentagon clusters).
	var working: Array = []
	for f in orig_faces:
		if f is FaceData and f != null:
			var dup: FaceData = FaceData.from_dict((f as FaceData).to_dict())
			dup.ensure_geometry()
			working.append(dup)
	if working.size() < HFConvexClip.MIN_SOLID_FACES:
		return {"ok": false, "faces": [], "vert_count": 0}

	var tol := 0.01
	# Pre-compute safe caps against the original solid so adjacent beveled vertices never collide.
	var caps: Array[float] = []
	for v_raw in vert_positions:
		caps.append(compute_vertex_max_radius(working, v_raw, tol))

	var fallback_verts: Array = []
	var beveled_count := 0
	var added_tris: Array[FaceData] = []
	var base_interior: Vector3 = HFConvexClip.interior_point(working)

	for vi in range(vert_positions.size()):
		var v: Vector3 = vert_positions[vi]
		var cap: float = caps[vi]
		if cap <= 0.005:
			continue
		var eff_r: float = minf(radius, cap)
		var patch := _build_tri_corner_patch(working, v, eff_r, segments, tol)
		if patch.is_empty():
			fallback_verts.append(v)
			continue
		var ordered_faces: Array = patch["faces"]
		var arcs: Array = patch["arcs"]
		var grid: Array = patch["grid"]
		var tmpl: FaceData = ordered_faces[0] as FaceData

		# Replace vertex v on each of the 3 adjacent faces with its coplanar boundary arc.
		for fi in range(3):
			var af: FaceData = ordered_faces[fi] as FaceData
			var arc_pts: PackedVector3Array = arcs[fi]
			var lv: PackedVector3Array = af.local_verts
			var hit_idx := -1
			for k in range(lv.size()):
				if lv[k].distance_to(v) < tol:
					hit_idx = k
					break
			if hit_idx < 0:
				continue
			var rebuilt := PackedVector3Array()
			for k in range(lv.size()):
				if k == hit_idx:
					for ap in arc_pts:
						if rebuilt.is_empty() or rebuilt[rebuilt.size() - 1].distance_to(ap) > 0.0002:
							rebuilt.append(ap)
				else:
					if rebuilt.is_empty() or rebuilt[rebuilt.size() - 1].distance_to(lv[k]) > 0.0002:
						rebuilt.append(lv[k])
			if rebuilt.size() >= 2 and rebuilt[0].distance_to(rebuilt[rebuilt.size() - 1]) <= 0.0002:
				rebuilt.remove_at(rebuilt.size() - 1)
			if rebuilt.size() >= 3:
				var prev_n: Vector3 = af.normal
				af.local_verts = rebuilt
				af.custom_uvs = PackedVector2Array()
				af.ensure_geometry()
				if prev_n.length_squared() > 0.5 and af.normal.dot(prev_n) < 0.0:
					rebuilt.reverse()
					af.local_verts = rebuilt
					af.ensure_geometry()

		# Emit N * N clean triangles from triangular Bezier grid G[i][j].
		var n_seg: int = segments
		for i in range(n_seg):
			for j in range(n_seg - i):
				var p00: Vector3 = grid[i][j]
				var p10: Vector3 = grid[i + 1][j]
				var p01: Vector3 = grid[i][j + 1]
				var tri_a := _make_outward_corner_tri(p00, p10, p01, tmpl, base_interior)
				if tri_a != null:
					added_tris.append(tri_a)
				if i + j + 1 < n_seg:
					var p11: Vector3 = grid[i + 1][j + 1]
					var tri_b := _make_outward_corner_tri(p10, p11, p01, tmpl, base_interior)
					if tri_b != null:
						added_tris.append(tri_b)
		beveled_count += 1

	for tri in added_tris:
		working.append(tri)

	# Rare non-3-valence corners fall back cleanly to flat single-plane chamfer.
	if not fallback_verts.is_empty():
		var fb_built: Dictionary = build_bevel_planes_for_vertices(working, fallback_verts, 1, radius, tol)
		var fb_planes: Array = fb_built.get("planes", [])
		if not fb_planes.is_empty():
			var fb_res: Dictionary = _apply_bevel_planes(working, fb_planes)
			if bool(fb_res.get("ok", false)):
				working = fb_res.get("faces", working)
				beveled_count += int(fb_built.get("vert_count", 0))

	if beveled_count <= 0 or working.size() < HFConvexClip.MIN_SOLID_FACES:
		return {"ok": false, "faces": [], "vert_count": 0}
	var final_interior: Vector3 = HFConvexClip.interior_point(working)
	if not HFConvexClip.is_convex_solid(working, final_interior):
		# Safety fallback: flat chamfer via convex planes if a skewed corner breaks convexity.
		var safe_built: Dictionary = build_bevel_planes_for_vertices(orig_faces, vert_positions, 1, radius, tol)
		var safe_planes: Array = safe_built.get("planes", [])
		if not safe_planes.is_empty():
			var safe_res: Dictionary = _apply_bevel_planes(orig_faces, safe_planes)
			if bool(safe_res.get("ok", false)):
				safe_res["vert_count"] = int(safe_built.get("vert_count", 0))
				return safe_res
		return {"ok": false, "faces": [], "vert_count": 0}
	return {"ok": true, "faces": working, "vert_count": beveled_count}


static func _make_outward_corner_tri(
	a: Vector3, b: Vector3, c: Vector3, tmpl: FaceData, interior: Vector3
) -> FaceData:
	var cross := (c - a).cross(b - a)
	if cross.length_squared() < 1e-10:
		return null
	var verts := PackedVector3Array([a, b, c])
	var tri_center := (a + b + c) / 3.0
	if cross.dot(tri_center - interior) < 0.0:
		verts.reverse()
	var nf: FaceData = FaceData.new()
	if tmpl != null:
		nf.copy_appearance_from(tmpl)
	nf.custom_uvs = PackedVector2Array()
	nf.smoothing_group = 1
	nf.local_verts = verts
	nf.ensure_geometry()
	return nf


static func _build_tri_corner_patch(
	faces: Array, v: Vector3, eff_r: float, segments: int, tol: float = 0.01
) -> Dictionary:
	# Gather incident faces and their incoming/outgoing edge directions around v.
	var inc: Array = []
	for f_raw in faces:
		var f := f_raw as FaceData
		if f == null or f.local_verts.size() < 3:
			continue
		var lv: PackedVector3Array = f.local_verts
		var n: int = lv.size()
		for k in range(n):
			if lv[k].distance_to(v) < tol:
				var prev_p: Vector3 = lv[(k - 1 + n) % n]
				var next_p: Vector3 = lv[(k + 1) % n]
				var d_in := prev_p - v
				var d_out := next_p - v
				if d_in.length() > 0.005 and d_out.length() > 0.005:
					inc.append({
						"face": f,
						"e_in": d_in.normalized(),
						"e_out": d_out.normalized(),
					})
				break
	if inc.size() != 3:
		return {}

	# Order faces F0 -> F1 -> F2 consistently so F0.e_out == F1.e_in, F1.e_out == F2.e_in, F2.e_out == F0.e_in.
	var ordered: Array = [inc[0]]
	var used := {0: true}
	for _step in range(2):
		var want_dir: Vector3 = ordered.back()["e_out"]
		var found := -1
		var best_dot := -1.0
		for idx in range(3):
			if used.has(idx):
				continue
			var dt: float = want_dir.dot(inc[idx]["e_in"])
			if dt > 0.995 and dt > best_dot:
				best_dot = dt
				found = idx
		if found < 0:
			return {}
		used[found] = true
		ordered.append(inc[found])
	if (ordered[2]["e_out"] as Vector3).dot(ordered[0]["e_in"] as Vector3) < 0.995:
		return {}

	var e0: Vector3 = ordered[0]["e_in"]
	var e1: Vector3 = ordered[1]["e_in"]
	var e2: Vector3 = ordered[2]["e_in"]
	var q0 := v + e0 * eff_r
	var q1 := v + e1 * eff_r
	var q2 := v + e2 * eff_r
	var p110 := _corner_edge_ctrl(v, e0, e1, eff_r)
	var p011 := _corner_edge_ctrl(v, e1, e2, eff_r)
	var p101 := _corner_edge_ctrl(v, e2, e0, eff_r)

	var grid: Array = []
	for i in range(segments + 1):
		var row: Array[Vector3] = []
		var a := float(i) / float(segments)
		for j in range(segments + 1 - i):
			var b := float(j) / float(segments)
			var c := 1.0 - a - b
			var pt := (
				q0 * (a * a)
				+ q1 * (b * b)
				+ q2 * (c * c)
				+ p110 * (2.0 * a * b)
				+ p011 * (2.0 * b * c)
				+ p101 * (2.0 * c * a)
			)
			row.append(pt)
		grid.append(row)

	# Boundary arcs ordered from each face's incoming corner to its outgoing corner.
	var arc0 := PackedVector3Array()  # F0: Q0 (N,0) -> Q1 (0,N)
	var arc1 := PackedVector3Array()  # F1: Q1 (0,N) -> Q2 (0,0)
	var arc2 := PackedVector3Array()  # F2: Q2 (0,0) -> Q0 (N,0)
	for s in range(segments + 1):
		arc0.append(grid[segments - s][s])
		arc1.append(grid[0][segments - s])
		arc2.append(grid[s][0])

	return {
		"faces": [ordered[0]["face"], ordered[1]["face"], ordered[2]["face"]],
		"arcs": [arc0, arc1, arc2],
		"grid": grid,
	}


static func _corner_edge_ctrl(v: Vector3, ea: Vector3, eb: Vector3, eff_r: float) -> Vector3:
	var bis_raw := ea + eb
	if bis_raw.length_squared() < 1e-8:
		return v
	var bis := bis_raw.normalized()
	var cos_theta := clampf(ea.dot(eb), -0.98, 0.98)
	var half_theta := acos(cos_theta) * 0.5
	var cos_h := maxf(0.1, cos(half_theta))
	var tan_h := tan(half_theta)
	var q_dist := eff_r * cos_h
	# Circular-arc midpoint approximation clamped strictly inside the convex corner (0, q_dist).
	var m_dist := eff_r * (1.0 / cos_h - tan_h)
	var p_dist := clampf(2.0 * m_dist - q_dist, 0.05 * q_dist, 0.95 * q_dist)
	return v + bis * p_dist


func _apply_bevel_planes(orig_faces: Array, planes: Array) -> Dictionary:
	var working: Array = []
	for f in orig_faces:
		if f is FaceData and f != null:
			var dup: FaceData = FaceData.from_dict((f as FaceData).to_dict())
			dup.ensure_geometry()
			working.append(dup)
	if working.size() < HFConvexClip.MIN_SOLID_FACES:
		return {"ok": false, "faces": []}
	for entry in planes:
		var plane: Plane = entry["plane"]
		var halves: Dictionary = HFConvexClip.split(working, plane, 0.0005)
		var front: Array = halves.get("front", [])
		var back: Array = halves.get("back", [])
		if front.is_empty():
			continue
		if back.size() < HFConvexClip.MIN_SOLID_FACES:
			return {"ok": false, "faces": []}
		var origins: Dictionary = halves.get("origins", {})
		var tmpl: FaceData = entry.get("template") as FaceData
		var smooth: int = int(entry.get("smoothing", 0))
		for nf in back:
			if not origins.has(nf) and nf is FaceData:
				var cap_face := nf as FaceData
				if tmpl != null:
					cap_face.copy_appearance_from(tmpl)
				cap_face.custom_uvs = PackedVector2Array()
				cap_face.smoothing_group = smooth
				cap_face.ensure_geometry()
		working = back
	if working.size() < HFConvexClip.MIN_SOLID_FACES:
		return {"ok": false, "faces": []}
	var interior: Vector3 = HFConvexClip.interior_point(working)
	if not HFConvexClip.is_convex_solid(working, interior):
		return {"ok": false, "faces": []}
	return {"ok": true, "faces": working}


# ---------------------------------------------------------------------------
# Face Inset (Bevel)
# ---------------------------------------------------------------------------


## Inset a face: shrink it inward by `inset_distance` and create connecting
## side faces between the original boundary and the inset boundary.
## If `height` != 0, the inset face is also extruded along its normal.
## Returns true on success.
func inset_face(
	brush_id: String, face_index: int, inset_distance: float = 2.0, height: float = 0.0
) -> bool:
	if not is_finite(inset_distance) or not is_finite(height):
		# maxf() does not clean a NaN, and height was never looked at, so both
		# went into the vertex arithmetic and stayed on the face.
		HFLog.warn("HFBevelSystem: inset needs finite numbers")
		return false
	if inset_distance <= 0.0:
		HFLog.warn("HFBevelSystem: inset distance must be greater than zero")
		return false
	var brush: Node3D = root.find_brush_by_id(brush_id)
	if not brush:
		return false
	var faces: Array = brush.faces
	if face_index < 0 or face_index >= faces.size():
		return false
	var face: FaceData = faces[face_index]
	var verts: PackedVector3Array = face.local_verts
	var count: int = verts.size()
	if count < 3:
		return false
	# Compute face centroid and inset vertices.
	var centroid := Vector3.ZERO
	for v in verts:
		centroid += v
	centroid /= float(count)
	var inset_verts := PackedVector3Array()
	for v in verts:
		var to_center: Vector3 = centroid - v
		var max_dist: float = to_center.length()
		if inset_distance >= max_dist - 0.01:
			HFLog.warn("HFBevelSystem: inset distance too large, face collapsed")
			return false
		var dir: Vector3 = to_center.normalized()
		var inset_v: Vector3 = v + dir * inset_distance
		if height != 0.0:
			inset_v += face.normal * height
		inset_verts.append(inset_v)
	# Read before the face is overwritten: the side walls at zero height are part
	# of the original surface and have to face the way it did.
	var face_normal: Vector3 = face.normal
	var sculpt: Resource = face.displacement
	# Replace original face with the inset face.
	face.local_verts = inset_verts
	face.ensure_geometry()
	# The inset is a quad inside the old face, moved along its normal by the
	# height, so its sculpt is the old surface moved the same way and trimmed
	# (#870). A face whose sculpt cannot be laid on it keeps the one it had.
	if sculpt != null:
		var lifted := PackedVector3Array()
		for v in verts:
			lifted.append(v + face_normal * height)
		var trimmed: Resource = sculpt.resampled_onto(lifted, inset_verts)
		if trimmed != null:
			face.displacement = trimmed
	# Create connecting side faces between original boundary and inset boundary.
	var new_faces: Array[FaceData] = []
	for i in range(count):
		var next: int = (i + 1) % count
		var side_face = FaceData.new()
		var quad := PackedVector3Array([verts[i], verts[next], inset_verts[next], inset_verts[i]])
		# Which way a side wall faces is decided by the height, not by assuming
		# the inset boundary is in front of the original one. A raised inset is a
		# boss and its walls face away from the middle of the face; a negative
		# height is a recess and its walls look into it, the far side of the same
		# material; at zero height the ring is flat and is part of the original
		# surface. Assuming the first of those wound the other two inside out.
		var in_plane: Vector3 = (verts[i] + verts[next]) * 0.5 - centroid
		var ref_axis: Vector3 = face_normal
		if not is_zero_approx(height):
			ref_axis = in_plane * signf(height)
		if (quad[2] - quad[0]).cross(quad[1] - quad[0]).dot(ref_axis) < 0.0:
			quad.reverse()
		side_face.local_verts = quad
		# The face's whole look, as every face made from a face takes it (#1934).
		side_face.copy_appearance_from(face)
		# Raised or sunk, a wall is a new edge and shades flat, as a cut's new face
		# does (#1429); a flat ring is part of the face and shades with it.
		if not is_zero_approx(height):
			side_face.smoothing_group = 0
		side_face.ensure_geometry()
		# Flat, the ring is the part of the old face around the inset, so each of
		# its quads takes the sculpt that was there. Raised or sunk it is new wall.
		if sculpt != null and is_zero_approx(height):
			side_face.displacement = sculpt.resampled_onto(verts, quad)
		new_faces.append(side_face)
	for nf in new_faces:
		brush.faces.append(nf)
	_mark_brush_dirty(brush)
	return true


# ---------------------------------------------------------------------------
# Internals
# ---------------------------------------------------------------------------


func _mark_brush_dirty(brush: Node3D) -> void:
	# Bevel and inset add faces a primitive cannot express. Claim the face array
	# first, or the next resize or reload rebuilds the box over the result.
	if brush.has_method("mark_faces_authoritative"):
		brush.mark_faces_authoritative()
	if brush.has_method("rebuild_preview"):
		brush.rebuild_preview()
	if root and brush.get("brush_id"):
		root.tag_brush_dirty(brush.brush_id)


## The corners of every sculpted face, before an edit moves any of them.
func _sculpted_corners(faces: Array) -> Dictionary:
	var out := {}
	for face in faces:
		if face != null and face.displacement != null:
			out[face] = face.local_verts.duplicate()
	return out


## Lay each sculpt recorded by `_sculpted_corners()` onto its face's corners as
## they are now, reading heights off the surface the old corners showed. A sculpt
## is laid against its face's corners, so moving them without this squeezes the
## whole grid onto the smaller face and the terrain shifts (#870).
func _resample_moved_sculpts(sculpted_corners: Dictionary) -> void:
	for face in sculpted_corners:
		var before: PackedVector3Array = sculpted_corners[face]
		if face.local_verts == before:
			continue
		var trimmed: Resource = face.displacement.resampled_onto(before, face.local_verts)
		if trimmed != null:
			face.displacement = trimmed


func _get_unique_verts(faces: Array) -> PackedVector3Array:
	var verts := PackedVector3Array()
	var seen: Dictionary = {}
	for face in faces:
		if face == null:
			continue
		for v in face.local_verts:
			var vx: float = 0.0 if absf(v.x) < 0.0005 else v.x
			var vy: float = 0.0 if absf(v.y) < 0.0005 else v.y
			var vz: float = 0.0 if absf(v.z) < 0.0005 else v.z
			var key: String = "%0.3f,%0.3f,%0.3f" % [vx, vy, vz]
			if not seen.has(key):
				seen[key] = true
				verts.append(v)
	return verts


func _find_faces_sharing_edge(faces: Array, va: Vector3, vb: Vector3, tol: float = 0.01) -> Array:
	var result: Array = []
	for fi in range(faces.size()):
		var face: FaceData = faces[fi]
		if face == null:
			continue
		var has_a := false
		var has_b := false
		for v in face.local_verts:
			if v.distance_to(va) < tol:
				has_a = true
			if v.distance_to(vb) < tol:
				has_b = true
		if has_a and has_b:
			result.append(fi)
	return result


func _replace_vertex_in_face(
	face: FaceData, old_v: Vector3, new_v: Vector3, tol: float = 0.01
) -> void:
	var new_verts := PackedVector3Array()
	for v in face.local_verts:
		if v.distance_to(old_v) < tol:
			new_verts.append(new_v)
		else:
			new_verts.append(v)
	face.local_verts = new_verts


func _compute_centroid(verts: PackedVector3Array) -> Vector3:
	var c := Vector3.ZERO
	for v in verts:
		c += v
	if verts.size() > 0:
		c /= float(verts.size())
	return c


## Fan the arc at one edge endpoint into triangles that face `outward`.
##
## All arc points lie in a plane perpendicular to the edge, so the fan normal is
## parallel to the edge axis and a single dot product settles the winding.
func _append_endpoint_caps(
	out_faces: Array[FaceData],
	arc: PackedVector3Array,
	outward: Vector3,
	source_face: FaceData,
	segments: int
) -> void:
	for i in range(segments - 1):
		var a: Vector3 = arc[0]
		var b: Vector3 = arc[i + 2]
		var c: Vector3 = arc[i + 1]
		# FaceData computes its normal as (c - a) x (b - a). Swapping b and c
		# flips it, which is all a cap fan needs to change sides.
		if (c - a).cross(b - a).dot(outward) < 0.0:
			var swap: Vector3 = b
			b = c
			c = swap
		var cap = FaceData.new()
		cap.local_verts = PackedVector3Array([a, b, c])
		# The face's look (#1934). A cap closes the bevel's end flat.
		cap.copy_appearance_from(source_face)
		cap.smoothing_group = 0
		cap.ensure_geometry()
		out_faces.append(cap)


## Compute arc vertices from `origin` sweeping from `dir0` to `dir1`
## at the given `radius` with `segments` steps. Returns segments+1 points.
## Longest distance between any two vertices of a face. The scale a bevel on one
## of its edges has to stay inside.
func _face_extent(face: FaceData) -> float:
	var extent := 0.0
	var verts: PackedVector3Array = face.local_verts
	for i in range(verts.size()):
		for j in range(i + 1, verts.size()):
			extent = maxf(extent, verts[i].distance_to(verts[j]))
	return extent


## Compute a tangent-continuous circular arc between two face planes meeting at
## `origin` with outward normals `n0`, `n1` and inward pull vectors `pull0`,
## `pull1`. Works cleanly for acute, right, and obtuse dihedral angles.
func _compute_arc_general(
	origin: Vector3,
	n0: Vector3,
	n1: Vector3,
	pull0: Vector3,
	pull1: Vector3,
	radius: float,
	segments: int
) -> PackedVector3Array:
	var p0: Vector3 = origin + pull0 * radius
	var p1: Vector3 = origin + pull1 * radius
	var points := PackedVector3Array()
	var cos_alpha: float = clampf(n0.dot(n1), -0.9999, 0.9999)
	var alpha: float = acos(cos_alpha)
	var tan_ha: float = tan(alpha * 0.5)
	if tan_ha < 0.0001 or segments <= 1:
		for i in range(segments + 1):
			var t: float = float(i) / float(segments)
			points.append(p0.lerp(p1, t))
		return points
	var arc_r: float = radius / tan_ha
	var arc_center: Vector3 = p0 - n0 * arc_r
	for i in range(segments + 1):
		var t: float = float(i) / float(segments)
		var u: Vector3 = _slerp_vec3(n0, n1, t)
		points.append(arc_center + u * arc_r)
	return points


func _compute_arc(
	origin: Vector3, dir0: Vector3, dir1: Vector3, radius: float, segments: int
) -> PackedVector3Array:
	# The arc runs between the two pulled-back edge positions,
	# `origin + dir0 * radius` and `origin + dir1 * radius`. Centring it on
	# `origin` puts every intermediate point further in than the chord between
	# them, which scoops the corner out and leaves the brush concave. Centre it
	# at `origin + (dir0 + dir1) * radius` instead: that point is exactly
	# `radius` from both ends whatever the dihedral angle, so the arc still
	# lands on them and now bulges out towards the corner it replaces.
	var arc_center: Vector3 = origin + (dir0 + dir1) * radius
	var points := PackedVector3Array()
	for i in range(segments + 1):
		var t: float = float(i) / float(segments)
		# Spherical-linear interpolation between the two end radii.
		var dir: Vector3 = _slerp_vec3(-dir1, -dir0, t)
		points.append(arc_center + dir * radius)
	return points


func _slerp_vec3(a: Vector3, b: Vector3, t: float) -> Vector3:
	var dot_val: float = clampf(a.dot(b), -1.0, 1.0)
	if dot_val > 0.9999:
		return a.lerp(b, t).normalized()
	var theta: float = acos(dot_val)
	var sin_theta: float = sin(theta)
	if sin_theta < 0.0001:
		return a.lerp(b, t).normalized()
	var wa: float = sin((1.0 - t) * theta) / sin_theta
	var wb: float = sin(t * theta) / sin_theta
	return (a * wa + b * wb).normalized()
