@tool
class_name HFVertexSystem
extends RefCounted

## Vertex editing system for HammerForge.
## Extracts vertices from brush faces, supports selection, movement with
## convexity validation, and undo/redo integration.

# Preloaded under their global names so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const FaceData = preload("res://addons/hammerforge/face_data.gd")
const HFConvexClip = preload("../hf_convex_clip.gd")
const HFGridSystem = preload("hf_grid_system.gd")
const HFBrushSystemType = preload("hf_brush_system.gd")
const HFVertexWeld = preload("../hf_vertex_weld.gd")
const HFSnapSystemType = preload("../hf_snap_system.gd")
@warning_ignore_restore("shadowed_global_identifier")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

## How near two corners are to count as one, for `_vertex_key()`.
const VERTEX_KEY_STEP := 0.001

enum VertexSubMode { VERTEX, EDGE }

## Mirrors LevelRoot.AxisLock without coupling this system to LevelRoot's script.
## Keeping these values aligned lets the editor input router pass its lock through
## directly when projecting a screen-space drag.
enum DragAxisLock {
	NONE = 0,
	X = 1,
	Y = 2,
	Z = 3,
	PLANE_YZ = 4,  # Shift+X: exclude X (move in YZ plane)
	PLANE_XZ = 5,  # Shift+Y: exclude Y (move in XZ horizontal plane)
	PLANE_XY = 6,  # Shift+Z: exclude Z (move in XY plane)
}

const _DRAG_EPSILON := 0.000001

var root: Node3D  # LevelRoot
var sub_mode: int = VertexSubMode.VERTEX
var auto_merge_enabled := false
var selected_vertices: Dictionary = {}  # {brush_id: PackedInt32Array}
var selected_edges: Dictionary = {}  # {brush_id: Array of [int, int] pairs}
var _hovered_vertex_idx: int = -1
var _hovered_brush_id: String = ""
var _hovered_edge: Array = []  # [brush_id, idx_a, idx_b] or empty
var _drag_active := false
var _drag_start_pos := Vector3.ZERO
var _drag_face_vertices: Dictionary = {}  # {brush_id: Array[PackedVector3Array]}
var _drag_selected_vertex_keys: Dictionary = {}  # {brush_id: Dictionary[String, bool]}
var _drag_last_world_delta := Vector3.ZERO
var _drag_has_valid_update := false
## {brush_id: DraftBrush.geometry_state()}, each brush as it was before the edit.
var _pre_drag_faces: Dictionary = {}
## {brush_id: {"vertices": PackedInt32Array, "edges": Array}}, each brush's
## selection when its faces were last snapshotted. Its indices number the
## vertices of those faces, which an edit that splits a face can renumber. Kept
## by brush because Merge and Clip snapshot one brush at a time.
var _pre_op_selection: Dictionary = {}


func _init(p_root: Node3D = null) -> void:
	root = p_root


## Extract unique vertex positions from a brush's faces.
## Returns PackedVector3Array of unique vertices (in local space).
func get_brush_vertices(brush: Node3D) -> PackedVector3Array:
	var verts := PackedVector3Array()
	var seen: Dictionary = {}
	if not brush or not brush.get("faces"):
		return verts
	var faces: Array = brush.faces
	for face in faces:
		if face == null:
			continue
		var local_verts: PackedVector3Array = face.local_verts
		for v in local_verts:
			var key := _vertex_key(v)
			if not seen.has(key):
				seen[key] = true
				verts.append(v)
	return verts


## Tell the mapper why an edit was refused, when there is a level to tell.
func _say(text: String) -> void:
	if root and root.has_signal("user_message"):
		root.emit_signal("user_message", text, 1)


## Move selected vertices by delta. Updates all faces sharing those vertices.
## Returns true if the move was valid (all brushes remain convex).
func move_vertices(delta: Vector3) -> bool:
	if selected_vertices.is_empty():
		return false
	# Before any face is touched. `validate_convexity()` below is written as a
	# lower bound (`d > 0.02`), and every comparison against NaN is false, so a
	# NaN vertex reads as behind every plane of the brush and the move commits.
	# A vertex position is the geometry rather than a parameter used to build it,
	# so the result poisons the AABB and the normal, propagates through clip and
	# carve into brushes that were never touched, and survives the save.
	if not delta.is_finite():
		HFLog.warn("HFVertexSystem: vertex move delta %s is not a delta" % str(delta))
		return false
	# Snapshot faces before move if not already captured
	if _pre_drag_faces.is_empty():
		_capture_face_snapshots()
	var targets: Dictionary = {}
	for brush_id in selected_vertices:
		var brush = _find_brush(brush_id)
		if not brush:
			continue
		var vert_indices: PackedInt32Array = selected_vertices[brush_id]
		var unique_verts = get_brush_vertices(brush)
		var target_positions: Dictionary = {}
		for vi in vert_indices:
			if vi >= 0 and vi < unique_verts.size():
				var old_pos = unique_verts[vi]
				target_positions[_vertex_key(old_pos)] = old_pos + delta
		targets[brush_id] = target_positions
	return _move_to_targets(targets, "Move rejected")


## Snap to Grid in vertex mode: each selected vertex onto the grid point nearest
## it in world space. The result is checked as a drag's is on release. Two
## vertices of one brush brought onto the same point are refused too: nothing
## would join them, and the faces between them would fold flat. Returns the face
## snapshots for undo, as `end_drag()` does, or {} when nothing moved or the
## snap was refused.
func snap_selected_to_grid(step: float) -> Dictionary:
	if selected_vertices.is_empty() or not (step > 0.0):
		return {}
	if _drag_active:
		_say("Snap rejected: finish the drag first")
		return {}
	var targets: Dictionary = {}
	for brush_id in selected_vertices:
		var brush = _find_brush(brush_id)
		if not brush or not brush.get("faces"):
			continue
		var xform: Transform3D = brush.global_transform
		if absf(xform.basis.determinant()) < _DRAG_EPSILON:
			continue
		var to_local := xform.affine_inverse()
		var unique_verts := get_brush_vertices(brush)
		var target_positions: Dictionary = {}
		for vi in selected_vertices[brush_id]:
			if vi < 0 or vi >= unique_verts.size():
				continue
			var local: Vector3 = unique_verts[vi]
			var target: Vector3 = to_local * _grid_point(xform * local, step)
			if not target.is_equal_approx(local):
				target_positions[_vertex_key(local)] = target
		if target_positions.is_empty():
			continue
		if _would_collapse(unique_verts, target_positions):
			_say("Snap rejected: two vertices of a brush would land on one grid point")
			return {}
		targets[brush_id] = target_positions
	if targets.is_empty():
		return {}
	_capture_face_snapshots_for(targets.keys())
	if not _move_to_targets(targets, "Snap rejected"):
		_pre_drag_faces.clear()
		return {}
	return get_pre_op_snapshots()


## Offset in vertex mode: every selected vertex moved by `world_delta`, a world
## space vector, so a turned brush's vertices go the way the mapper typed rather
## than along the brush's own axes. Judged as a drag's release is. Returns the
## face snapshots for undo, or {} when nothing moved or the move was refused.
func offset_selected(world_delta: Vector3) -> Dictionary:
	var corners: Dictionary = {}
	for brush_id in selected_vertices:
		var brush = _find_brush(brush_id)
		if not brush or not brush.get("faces"):
			continue
		var unique_verts := get_brush_vertices(brush)
		var picked := PackedVector3Array()
		for vi in selected_vertices[brush_id]:
			if vi >= 0 and vi < unique_verts.size():
				picked.append(unique_verts[vi])
		corners[brush_id] = picked
	return offset_corners(corners, world_delta)


## Move the named corners of each brush, `{brush_id: PackedVector3Array}` of
## local vertex positions, by `world_delta` together. Offset moves a selected
## face this way, by its corners, so the faces round it follow as a vertex
## move's do. Two corners of one brush brought onto one point, a dent or a bent
## displacement refuses the whole move and says why. Returns the face snapshots
## for undo, or {} when nothing moved or the move was refused.
func offset_corners(corners: Dictionary, world_delta: Vector3) -> Dictionary:
	if corners.is_empty() or world_delta.is_zero_approx():
		return {}
	if not world_delta.is_finite():
		HFLog.warn("HFVertexSystem: vertex offset %s is not an offset" % str(world_delta))
		return {}
	if _drag_active:
		_say("Offset rejected: finish the drag first")
		return {}
	for check_id in corners:
		var check_brush = _find_brush(str(check_id))
		if check_brush != null and brush_has_blend_paint(check_brush):
			_say(HFTranslationType.t(BLEND_LOCK_MSG))
			return {}
	var targets: Dictionary = {}
	for brush_id in corners:
		var brush = _find_brush(str(brush_id))
		if not brush or not brush.get("faces"):
			continue
		var basis: Basis = brush.global_transform.basis
		if absf(basis.determinant()) < _DRAG_EPSILON:
			continue
		var local_delta: Vector3 = basis.inverse() * world_delta
		var target_positions: Dictionary = {}
		for local in corners[brush_id]:
			target_positions[_vertex_key(local)] = local + local_delta
		if target_positions.is_empty():
			continue
		if _would_collapse(get_brush_vertices(brush), target_positions):
			_say("Offset rejected: two vertices of a brush would land on one point")
			return {}
		targets[str(brush_id)] = target_positions
	if targets.is_empty():
		return {}
	_capture_face_snapshots_for(targets.keys())
	if not _move_to_targets(targets, "Offset rejected"):
		_pre_drag_faces.clear()
		return {}
	return get_pre_op_snapshots()


## Whether moving the vertices `target_positions` names would put two of `verts`
## on one point.
func _would_collapse(verts: PackedVector3Array, target_positions: Dictionary) -> bool:
	var seen: Dictionary = {}
	for v in verts:
		var key := _vertex_key(v)
		var moved: Vector3 = target_positions.get(key, v)
		var moved_key := _vertex_key(moved)
		if seen.has(moved_key):
			return true
		seen[moved_key] = true
	return false


## Write each brush's `{vertex key: new local position}` into every face that has
## the vertex, then judge the result as a drag's release does. A bent face is
## cut into planar pieces rather than refused; what is left after that is a real
## refusal, a dent or a displacement that cannot be split, and every brush goes
## back to the snapshot with the reason said after `refusal`.
func _move_to_targets(targets: Dictionary, refusal: String) -> bool:
	var numbering: Dictionary = {}
	for brush_id in targets:
		var brush = _find_brush(brush_id)
		if not brush:
			continue
		numbering[brush_id] = get_brush_vertices(brush)
		var target_positions: Dictionary = targets[brush_id]
		var faces: Array = brush.faces
		for face in faces:
			if face == null:
				continue
			var changed := false
			var new_verts := PackedVector3Array()
			for v in face.local_verts:
				var key = _vertex_key(v)
				if target_positions.has(key):
					new_verts.append(target_positions[key])
					changed = true
				else:
					new_verts.append(v)
			if changed:
				face.local_verts = new_verts
				face.ensure_geometry()
	for brush_id in targets:
		var brush = _find_brush(brush_id)
		if not brush:
			continue
		planarize_faces(brush)
		var reason: String = check_solid(brush)
		if not reason.is_empty():
			if not reason.contains("displacement") and not _brush_has_blend_displacement(brush):
				if _apply_convex_hull_to_brush(brush):
					reason = check_solid(brush)
			elif _brush_has_blend_displacement(brush):
				reason = HFTranslationType.t(BLEND_LOCK_MSG)
		if not reason.is_empty():
			_restore_face_snapshots()
			_say(refusal + ": " + reason)
			return false
	for brush_id in targets:
		var brush = _find_brush(brush_id)
		if brush:
			_commit_geometry(brush)
	for brush_id in numbering:
		_renumber_selection(brush_id, numbering[brush_id], targets[brush_id])
	return true


## The plane through the first corner of a polygon, for measuring a bend and for
## the convexity test of a face that has none.
##
## `face.normal` is Newell's over the whole polygon, which is the right answer
## for a planar face and the wrong one here: a face that has been bent has
## several planes, and the area-weighted average is the one that hides the bend.
## A dented box would read as convex. This takes the first three vertices that
## are not collinear instead — the same plane the check used before
## `_compute_normal()` was widened, and the collinear run `split_edge()` leaves
## at the front of the list is stepped over rather than measured.
static func _corner_plane_normal(verts: PackedVector3Array) -> Vector3:
	var count := verts.size()
	if count < 3:
		return Vector3.ZERO
	var a: Vector3 = verts[0]
	for i in range(1, count - 1):
		var n: Vector3 = (verts[i + 1] - a).normalized().cross((verts[i] - a).normalized())
		if n.length() > 0.0001:
			return n.normalized()
	return Vector3.ZERO


## The largest distance any of a polygon's own vertices sits off the plane
## through its first corner, and the polygon's own extent to measure that
## against. A face is a plane by definition — the bake triangulates it, the
## `.map` export writes it as three points, and every clip and carve intersects
## it — so a polygon that no longer has one plane means a different solid to
## each of them.
##
## Moving one corner of a quad bows it. The other three corners stay behind the
## plane through the first three, which is why the convexity test alone cannot
## see this.
static func _face_planarity(verts: PackedVector3Array) -> Array:
	var normal: Vector3 = _corner_plane_normal(verts)
	if normal.length() < 0.001:
		return [0.0, 0.0]
	var origin: Vector3 = verts[0]
	var worst := 0.0
	var extent := 0.0
	for v in verts:
		var offset: Vector3 = v - origin
		worst = maxf(worst, absf(normal.dot(offset)))
		extent = maxf(extent, offset.length())
	return [worst, extent]


## How far a face is off its own plane, or 0.0 when it is within tolerance.
static func _face_bow(face) -> float:
	if face == null or face.local_verts.size() < 4:
		return 0.0
	var planarity: Array = _face_planarity(face.local_verts)
	var bow: float = planarity[0]
	var extent: float = planarity[1]
	if bow > maxf(0.02, extent * 0.0005):
		return bow
	return 0.0


## The planar pieces a bent face folds into with every fold turned outward, each
## a run of the face's own corner indices in the face's own order, or [] when no
## split of the face folds that way.
##
## A quad with one corner moved can be cut along either diagonal, and which one
## decides the solid: one fold turns outward and the brush stays convex, the
## other turns inward and dents it. Cutting from the first corner in the list
## left that to where the moved corner fell in the list, so the same move was
## refused on half the corners of a box and taken on the rest (#1561).
##
## Each piece is found from an edge it must have, a side of the face or a cut
## already made: the plane through that edge and one more corner with every
## corner of the face on or behind it. Behind is read from the winding, which is
## clockwise from outside. Every corner on that plane joins the piece, so corners
## that still share a plane stay one face rather than a fan of slivers, and the
## part of the face beyond each new cut is worked the same way.
##
## The pieces come back in the order the face names their corners, each starting
## at its first: where the outward split is the fan from the first corner, they
## are that fan, and they number the brush's vertices as the face did.
static func outward_pieces(verts: PackedVector3Array) -> Array:
	var count := verts.size()
	if count < 3:
		return []
	var extent := 0.0
	for v in verts:
		extent = maxf(extent, v.distance_to(verts[0]))
	var tolerance := maxf(HFConvexClip.DEFAULT_EPSILON, extent * 0.00001)
	var whole := PackedInt32Array()
	for i in count:
		whole.append(i)
	var pieces: Array = []
	var pending: Array = [whole]
	while not pending.is_empty():
		var run: PackedInt32Array = pending.pop_back()
		var normal := _outward_normal_on(verts, run, tolerance)
		if normal == Vector3.ZERO:
			return []
		var origin: Vector3 = verts[run[0]]
		var on_plane := PackedInt32Array()
		for p in run.size():
			if absf(normal.dot(verts[run[p]] - origin)) <= tolerance:
				on_plane.append(p)
		var piece := PackedInt32Array()
		for p in on_plane:
			piece.append(run[p])
		pieces.append(piece)
		for i in on_plane.size() - 1:
			if on_plane[i + 1] - on_plane[i] > 1:
				pending.append(run.slice(on_plane[i], on_plane[i + 1] + 1))
	pieces.sort_custom(_named_first)
	return pieces


## Whether piece `a` comes before piece `b` in the face's own order. Each is a run
## of increasing corner indices, so this compares them corner by corner.
static func _named_first(a: PackedInt32Array, b: PackedInt32Array) -> bool:
	for i in mini(a.size(), b.size()):
		if a[i] != b[i]:
			return a[i] < b[i]
	return a.size() < b.size()


## The outward normal of the plane through the first and last corners of `run`
## and a corner between them, chosen so that no corner of the face is in front of
## it, or Vector3.ZERO when no corner between them does that.
static func _outward_normal_on(
	verts: PackedVector3Array, run: PackedInt32Array, tolerance: float
) -> Vector3:
	var origin: Vector3 = verts[run[0]]
	var edge: Vector3 = (verts[run[run.size() - 1]] - origin).normalized()
	for p in range(1, run.size() - 1):
		# The cross product `FaceData._compute_normal()` takes, so a face wound
		# clockwise from outside gets a normal that points out.
		var normal: Vector3 = edge.cross((verts[run[p]] - origin).normalized())
		if normal.length() < 0.0001:
			continue  # On the line through the edge, so it makes no plane with it.
		normal = normal.normalized()
		var supports := true
		for v in verts:
			if normal.dot(v - origin) > tolerance:
				supports = false
				break
		if supports:
			return normal
	return Vector3.ZERO


## Cut every bent face into the planar pieces `outward_pieces()` finds. Returns
## the number of faces the brush gained.
##
## This is what a vertex editor does instead of refusing the move: a brush face
## is a plane, and moving one corner of a quad bends it, so the face has to stop
## being one polygon. Each piece keeps the corners it was cut from and the custom
## UVs laid against them, so a hand-laid texture stays where the drag showed it.
## The pieces take the face's place in the array, in the face's own order, so a
## split that is the fan from the first corner leaves the brush's vertices
## numbered as they were. Any other split can renumber them, and each edit that
## commits one puts its selection back on the same vertices with
## `_renumber_selection()`.
##
## It runs on commit only. Mid-drag the face array has to keep the shape
## `_capture_drag_geometry()` recorded, because `_write_drag_geometry()` pairs
## faces with their starting vertices by position in the array.
##
## Splitting can leave the brush non-convex — a corner pushed past its
## neighbours dents the solid however the face is cut — so the caller still runs
## `check_solid()` afterwards and still has the snapshot to put back. A face
## with no outward split is left bent for that check to refuse.
func planarize_faces(brush: Node3D) -> int:
	if not brush or not brush.get("faces"):
		return 0
	var rebuilt: Array = []
	var added := 0
	for face in brush.faces:
		if face == null:
			continue
		if face.displacement != null or _face_bow(face) <= 0.0:
			rebuilt.append(face)
			continue
		var pieces: Array = outward_pieces(face.local_verts)
		if pieces.size() < 2:
			rebuilt.append(face)
			continue
		var verts: PackedVector3Array = face.local_verts
		var uvs := PackedVector2Array()
		if face.has_uv_layout():
			uvs = face.custom_uvs
		var template: Dictionary = face.to_dict()
		for piece in pieces:
			var part: FaceData = FaceData.from_dict(template)
			var corners := PackedVector3Array()
			var corner_uvs := PackedVector2Array()
			for i in piece:
				corners.append(verts[i])
				if not uvs.is_empty():
					corner_uvs.append(uvs[i])
			part.local_verts = corners
			part.custom_uvs = corner_uvs
			part.ensure_geometry()
			rebuilt.append(part)
		added += pieces.size() - 1
	if added == 0:
		return 0
	brush.faces.clear()
	for f in rebuilt:
		brush.faces.append(f)
	return added


## Validate that all faces of a brush form a convex shape, and that each face is
## still a plane.
## Checks that no vertex lies in front of any face plane.
func validate_convexity(brush: Node3D) -> bool:
	return check_solid(brush).is_empty()


## The same walk, but it says what is wrong. Returns "" for a brush that is
## still a convex solid with planar faces, otherwise the sentence to put in
## front of the mapper. The two failures need different words: a non-convex
## brush is one the user can see is inside out, a bent face looks correct in the
## viewport and only goes wrong on export.
##
## A bent face is judged by the planes of the pieces `planarize_faces()` cuts it
## into, not by the plane through its first three corners: for half the corners
## a move can bend, that is the plane of a fold that turns inward (#1561).
##
## `splitting_allowed` is for the middle of a drag, where a bent face is not yet
## a problem because `planarize_faces()` will cut it into pieces on commit.
## A bent face that carries a displacement is still a problem then: the
## displacement is defined over four corners and a split would throw it away, so
## that one is refused while the move can still be taken back.
func check_solid(brush: Node3D, splitting_allowed: bool = false) -> String:
	if not brush or not brush.get("faces"):
		return ""
	var faces: Array = brush.faces
	if faces.size() < 4:
		return ""  # Degenerate, allow
	# Collect all unique vertices
	var all_verts := get_brush_vertices(brush)
	if all_verts.is_empty():
		return ""
	# For each face, check that all vertices are behind or on the plane
	for face in faces:
		if face == null or face.local_verts.size() < 3:
			continue
		# The face against its own plane. The tolerance scales with the face so
		# that a large brush, whose vertex positions carry more float error than
		# a small one, is not called bent for it.
		var bow := _face_bow(face)
		var parts: Array = [face.local_verts]
		if bow > 0.0:
			var pieces: Array = outward_pieces(face.local_verts)
			if pieces.is_empty():
				return "would create a non-convex brush"
			parts.clear()
			for piece in pieces:
				var corners := PackedVector3Array()
				for i in piece:
					corners.append(face.local_verts[i])
				parts.append(corners)
		for part in parts:
			var plane_point: Vector3 = part[0]
			var plane_normal: Vector3 = _corner_plane_normal(part)
			if plane_normal.length() < 0.001:
				continue
			for v in all_verts:
				var d = plane_normal.dot(v - plane_point)
				if d > 0.02:  # Small tolerance for floating-point imprecision
					return "would create a non-convex brush"
		if bow > 0.0:
			if face.displacement != null:
				return "would bend a displacement face out of plane"
			if not splitting_allowed:
				return "would bend a face %.2f units out of plane" % bow
	return ""


const BLEND_LOCK_MSG := "Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"


static func brush_has_blend_paint(brush: Node3D) -> bool:
	return _brush_has_blend_displacement(brush)


static func _brush_has_blend_displacement(brush: Node3D) -> bool:
	if brush == null or not (brush.get("faces") is Array):
		return false
	for face in brush.faces:
		if face != null and face.displacement != null and face.displacement.has_method("has_blend_weights") and bool(face.displacement.has_blend_weights()):
			return true
	return false


func _apply_convex_hull_to_brush(brush: Node3D) -> bool:
	if not brush or not brush.get("faces"):
		return false
	var all_verts := get_brush_vertices(brush)
	if all_verts.size() < 4:
		return false
	var hull_points: PackedVector3Array = _convex_hull_3d(all_verts)
	if hull_points.size() < 4:
		return false
	var new_faces := _faces_from_convex_hull(hull_points, brush.faces)
	if new_faces.is_empty():
		return false
	brush.faces.clear()
	for f in new_faces:
		brush.faces.append(f)
	return true


## Clip a non-convex brush to its convex hull. Recomputes faces from the convex
## hull of the brush's vertices. Returns true if the brush was modified.
func clip_to_convex(brush_id: String) -> bool:
	var brush = _find_brush(brush_id)
	if not brush or not brush.get("faces"):
		return false
	if brush_has_blend_paint(brush):
		_say(HFTranslationType.t(BLEND_LOCK_MSG))
		return false
	if validate_convexity(brush):
		return false  # Already convex, nothing to do

	var all_verts := get_brush_vertices(brush)
	if all_verts.size() < 4:
		return false

	# Snapshot for undo
	_capture_face_snapshots_for([brush_id])

	# Use Geometry3D.compute_convex_mesh_points to get hull vertices,
	# then rebuild faces from the hull planes.
	var hull_points: PackedVector3Array = _convex_hull_3d(all_verts)
	if hull_points.size() < 4:
		_pre_drag_faces.clear()
		return false

	var new_faces := _faces_from_convex_hull(hull_points, brush.faces)
	if new_faces.is_empty():
		_pre_drag_faces.clear()
		return false

	# Replace brush faces
	brush.faces.clear()
	for f in new_faces:
		brush.faces.append(f)

	_commit_geometry(brush)
	_renumber_selection(brush_id, all_verts)
	if root:
		root.tag_brush_dirty(brush_id)
	return true


## Compute the convex hull of a set of 3D points.
## Returns only the points that lie on the hull surface.
func _convex_hull_3d(points: PackedVector3Array) -> PackedVector3Array:
	if points.size() < 4:
		return points
	# Build planes from all triangle combinations, keep points on the hull.
	# Use Geometry3D.build_convex_mesh_points (available in Godot 4.x) if possible.
	# Fallback: iterative convex hull via extreme-point method.
	var hull_planes: Array[Plane] = []

	# Build planes from all face triples — brute force for small vertex counts.
	# For brush editing, vertex count is typically < 100.
	var n := points.size()
	for i in range(n):
		for j in range(i + 1, n):
			for k in range(j + 1, n):
				var a: Vector3 = points[i]
				var b: Vector3 = points[j]
				var c: Vector3 = points[k]
				var normal: Vector3 = (b - a).cross(c - a)
				if normal.length_squared() < 0.0001:
					continue
				normal = normal.normalized()
				var d: float = normal.dot(a)
				# Check if all other points are on the same side (behind or on)
				var all_behind := true
				var all_in_front := true
				for m in range(n):
					if m == i or m == j or m == k:
						continue
					var dist: float = normal.dot(points[m]) - d
					if dist > 0.01:
						all_behind = false
					if dist < -0.01:
						all_in_front = false
				if all_behind:
					hull_planes.append(Plane(normal, d))
				elif all_in_front:
					hull_planes.append(Plane(-normal, -d))

	# Collect hull vertices: points that lie on at least one hull plane
	var hull_verts := PackedVector3Array()
	var seen: Dictionary = {}
	for p in points:
		for plane in hull_planes:
			if abs(plane.normal.dot(p) - plane.d) < 0.02:
				var key := _vertex_key(p)
				if not seen.has(key):
					seen[key] = true
					hull_verts.append(p)
				break
	return hull_verts


## Build FaceData objects from convex hull vertices grouped by coplanar sets.
## Inherits UV settings from the closest original face.
func _faces_from_convex_hull(hull_verts: PackedVector3Array, original_faces: Array) -> Array:
	# Group vertices by hull plane.
	# A vertex can belong to multiple faces (e.g. cube corner → 3 faces),
	# so we track discovered *planes* (not vertices) to avoid duplicates.
	var plane_groups: Array = []  # [{normal: Vector3, verts: PackedVector3Array}]
	var found_planes: Array = []  # Array[{normal: Vector3, d: float}] for dedup

	# Discover hull planes by finding coplanar groups from all vertex triples
	for i in range(hull_verts.size()):
		for j in range(i + 1, hull_verts.size()):
			for k in range(j + 1, hull_verts.size()):
				var a: Vector3 = hull_verts[i]
				var b: Vector3 = hull_verts[j]
				var c: Vector3 = hull_verts[k]
				var normal: Vector3 = (b - a).cross(c - a)
				if normal.length_squared() < 0.0001:
					continue
				normal = normal.normalized()
				var d: float = normal.dot(a)
				# Verify this is a hull face (all verts on or behind the plane)
				var is_hull_face := true
				for m in range(hull_verts.size()):
					if normal.dot(hull_verts[m]) - d > 0.02:
						is_hull_face = false
						break
				if not is_hull_face:
					normal = -normal
					d = -d
					var still_valid := true
					for m in range(hull_verts.size()):
						if normal.dot(hull_verts[m]) - d > 0.02:
							still_valid = false
							break
					if not still_valid:
						continue
				# Check if we already found this plane (same normal & distance)
				var is_duplicate := false
				for existing in found_planes:
					var en: Vector3 = existing["normal"]
					var ed: float = existing["d"]
					if en.dot(normal) > 0.99 and abs(ed - d) < 0.02:
						is_duplicate = true
						break
				if is_duplicate:
					continue
				# Collect all coplanar hull verts
				var coplanar := PackedVector3Array()
				for m in range(hull_verts.size()):
					if abs(normal.dot(hull_verts[m]) - d) < 0.02:
						coplanar.append(hull_verts[m])
				if coplanar.size() >= 3:
					var sorted_verts := HFConvexClip.sort_coplanar_cw(coplanar, normal)
					if sorted_verts.size() >= 3:
						plane_groups.append({"normal": normal, "verts": sorted_verts})
						found_planes.append({"normal": normal, "d": d})

	# Create FaceData for each plane group with outward normals and safe
	# appearance inheritance (never silently promote a HIDDEN/NoDraw face onto
	# a newly generated visible hull face unless every original face is hidden).
	var hull_centroid := Vector3.ZERO
	if not hull_verts.is_empty():
		for hv in hull_verts:
			hull_centroid += hv
		hull_centroid /= float(hull_verts.size())
	var result: Array = []
	for group in plane_groups:
		var face = FaceData.new()
		var g_verts: PackedVector3Array = group["verts"]
		var g_normal: Vector3 = group["normal"]
		if not g_verts.is_empty():
			var face_center := Vector3.ZERO
			for gv in g_verts:
				face_center += gv
			face_center /= float(g_verts.size())
			if (face_center - hull_centroid).dot(g_normal) < 0.0:
				g_normal = -g_normal
				g_verts = HFConvexClip.sort_coplanar_cw(g_verts, g_normal)
		face.local_verts = g_verts
		face.normal = g_normal
		# Prefer visible original faces facing most nearly the same way.
		var best_dot := -2.0
		var best_face: FaceData = null
		for orig in original_faces:
			if orig == null or orig.is_hidden():
				continue
			var dot_val: float = g_normal.dot(orig.normal)
			if dot_val > best_dot:
				best_dot = dot_val
				best_face = orig
		if best_face == null:
			for orig in original_faces:
				if orig == null:
					continue
				var dot_val: float = g_normal.dot(orig.normal)
				if dot_val > best_dot:
					best_dot = dot_val
					best_face = orig
		if best_face:
			face.copy_appearance_from(best_face)
			face.copy_texture_group_from(best_face)
		face.ensure_geometry()
		result.append(face)
	return result


## Check whether X-Ray or Wireframe mode allows picking occluded vertices/edges.
func _is_xray_or_wireframe_mode(camera: Camera3D) -> bool:
	if camera != null and is_instance_valid(camera):
		var vp := camera.get_viewport()
		if vp != null and vp.debug_draw == Viewport.DEBUG_DRAW_WIREFRAME:
			return true
	if root != null and is_instance_valid(root):
		if bool(root.get_meta(&"_hf_viewport_xray", false)):
			return true
		if bool(root.get_meta(&"_hf_viewport_wireframe", false)):
			return true
		if bool(root.get_meta(&"_hf_face_xray", false)):
			return true
	return false


func _collect_occluder_brushes() -> Array:
	var out: Array = []
	if root == null or not root.has_method("_iter_pick_nodes"):
		return out
	var preview = root.get("preview_brush")
	for node in root._iter_pick_nodes():
		if not (node is Node3D) or node == preview or not is_instance_valid(node):
			continue
		if not (node as Node3D).is_visible_in_tree():
			continue
		if node.get("operation") == CSGShape3D.OPERATION_SUBTRACTION:
			continue
		if node.has_method("get_faces"):
			out.append(node)
	return out


func _is_point_occluded(
	camera: Camera3D, world_pos: Vector3, occluders: Array, epsilon: float = 0.035
) -> bool:
	if camera == null or occluders.is_empty():
		return false
	var ray_origin: Vector3 = (
		camera.project_ray_origin(camera.unproject_position(world_pos))
		if camera.projection == Camera3D.PROJECTION_ORTHOGONAL
		else camera.global_position
	)
	var to_pt := world_pos - ray_origin
	var target_dist := to_pt.length()
	if target_dist <= epsilon:
		return false
	var hit: Dictionary = FaceSelector.intersect_brushes(occluders, ray_origin, to_pt / target_dist)
	if hit.is_empty():
		return false
	return float(hit.get("distance", INF)) + epsilon < target_dist


static func _closest_segment_param_2d(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.00001:
		return 0.5
	return clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)


## Find the closest vertex to screen position. Returns {brush_id, vertex_index, distance}
## or empty dict if none within threshold.
func pick_vertex(camera: Camera3D, screen_pos: Vector2, threshold_px: float = 12.0) -> Dictionary:
	if not camera or not root:
		return {}
	var best_dist := threshold_px
	var best := {}
	var allow_occluded := _is_xray_or_wireframe_mode(camera)
	var occluders: Array = [] if allow_occluded else _collect_occluder_brushes()
	var brushes = _get_selected_brushes()
	for brush in brushes:
		if not brush:
			continue
		var verts = get_brush_vertices(brush)
		var brush_id = brush.brush_id if brush.get("brush_id") else ""
		var world_xform: Transform3D = brush.global_transform
		for i in range(verts.size()):
			var world_pos = world_xform * verts[i]
			var dist := screen_distance(camera, world_pos, screen_pos)
			if dist < best_dist:
				if not allow_occluded and _is_point_occluded(camera, world_pos, occluders):
					continue
				best_dist = dist
				best = {
					"brush_id": brush_id,
					"vertex_index": i,
					"world_pos": world_pos,
					"distance": dist
				}
	return best


## How far, in pixels, `world_pos` lands from `screen_pos`: INF for a point
## behind the camera. The one test the vertex picks and Pick Pivot measure by.
static func screen_distance(camera: Camera3D, world_pos: Vector3, screen_pos: Vector2) -> float:
	if camera.is_position_behind(world_pos):
		return INF
	return camera.unproject_position(world_pos).distance_to(screen_pos)


## Pick Pivot's snap: the point of `brushes` nearest `screen_pos` among each
## brush's vertices, edge midpoints and face centres, within `threshold_px` by the
## same screen distance `pick_vertex()` measures. A vertex wins a tie, then an
## edge. Returns `{"world_pos", "kind", "brush_id", "distance"}`, `kind` being
## "vertex", "edge" or "face", or {} when nothing is in reach.
func pick_snap_point(
	camera: Camera3D, screen_pos: Vector2, brushes: Array, threshold_px: float = 12.0
) -> Dictionary:
	if not camera:
		return {}
	var best_dist := threshold_px
	var best := {}
	for brush in brushes:
		if not is_instance_valid(brush) or not brush.get("faces"):
			continue
		var brush_id := str(brush.get("brush_id"))
		var xform: Transform3D = brush.global_transform
		var verts := get_brush_vertices(brush)
		var candidates: Array = []
		for v in verts:
			candidates.append(["vertex", xform * v])
		for edge in get_brush_edges(brush):
			candidates.append(["edge", xform * ((verts[edge[0]] + verts[edge[1]]) * 0.5)])
		for face in brush.faces:
			if face == null or face.local_verts.is_empty():
				continue
			var sum := Vector3.ZERO
			for v in face.local_verts:
				sum += v
			candidates.append(["face", xform * (sum / float(face.local_verts.size()))])
		for candidate in candidates:
			var dist := screen_distance(camera, candidate[1], screen_pos)
			if dist < best_dist:
				best_dist = dist
				best = {
					"world_pos": candidate[1],
					"kind": candidate[0],
					"brush_id": brush_id,
					"distance": dist,
				}
	return best


## Select a vertex. If additive is true, toggle selection; otherwise replace.
func select_vertex(brush_id: String, vertex_index: int, additive: bool = false) -> void:
	if not additive:
		selected_vertices.clear()
	if not selected_vertices.has(brush_id):
		selected_vertices[brush_id] = PackedInt32Array()
	var indices: PackedInt32Array = selected_vertices[brush_id]
	if additive and indices.has(vertex_index):
		# Remove from selection
		var new_indices := PackedInt32Array()
		for idx in indices:
			if idx != vertex_index:
				new_indices.append(idx)
		if new_indices.is_empty():
			selected_vertices.erase(brush_id)
		else:
			selected_vertices[brush_id] = new_indices
	else:
		if not indices.has(vertex_index):
			indices.append(vertex_index)
			selected_vertices[brush_id] = indices


## Clear all vertex and edge selection.
func clear_selection() -> void:
	selected_vertices.clear()
	selected_edges.clear()
	_hovered_vertex_idx = -1
	_hovered_brush_id = ""
	_hovered_edge = []


## The selection as it stands, for an undo step to put back with the faces it
## names vertices of.
func selection_state() -> Dictionary:
	return {"vertices": selected_vertices.duplicate(true), "edges": selected_edges.duplicate(true)}


## The selection as it was before the edit that snapshotted `brush_ids`: theirs
## as each snapshot found it, so it names vertices of the faces the snapshot
## holds, and every other brush's as it stands.
func selection_before_edit(brush_ids: Array) -> Dictionary:
	var state := selection_state()
	var vertices: Dictionary = state["vertices"]
	var edges: Dictionary = state["edges"]
	for brush_id in brush_ids:
		var taken: Dictionary = _pre_op_selection.get(brush_id, {})
		var taken_vertices: PackedInt32Array = taken.get("vertices", PackedInt32Array())
		var taken_edges: Array = taken.get("edges", [])
		vertices.erase(brush_id)
		edges.erase(brush_id)
		if not taken_vertices.is_empty():
			vertices[brush_id] = taken_vertices.duplicate()
		if not taken_edges.is_empty():
			edges[brush_id] = taken_edges.duplicate(true)
	return state


## Put back a selection `selection_state()` took. Hover is dropped rather than
## kept: it names a vertex of whatever faces were there before.
func restore_selection(state: Dictionary) -> void:
	selected_vertices = (state.get("vertices", {}) as Dictionary).duplicate(true)
	selected_edges = (state.get("edges", {}) as Dictionary).duplicate(true)
	_hovered_vertex_idx = -1
	_hovered_brush_id = ""
	_hovered_edge = []


## Keep the selection on the same vertices after an edit that changed a brush's
## face list.
##
## A selected vertex is an index into `get_brush_vertices()`, which numbers the
## vertices in the order the faces first name them. Cutting a bent face into
## pieces can change that order however the pieces are arranged: a quad cut
## along the diagonal that misses its first corner names its last corner before
## its third. An index from before such an edit can then name another corner, and
## the selection jumps to it (#1561). `before` is the brush's vertices as the
## selection's indices number them, and `moves` maps a vertex's key in `before`
## to where the edit put it. A selected vertex the edit removed leaves the
## selection, and so does a selected edge that is no longer an edge.
func _renumber_selection(
	brush_id: String, before: PackedVector3Array, moves: Dictionary = {}
) -> void:
	var brush = _find_brush(brush_id)
	if not brush:
		return
	var now: Dictionary = {}
	var verts := get_brush_vertices(brush)
	for i in verts.size():
		now[_vertex_key(verts[i])] = i
	if selected_vertices.has(brush_id):
		var indices := PackedInt32Array()
		for index in selected_vertices[brush_id]:
			var after := _index_after(index, before, moves, now)
			if after >= 0 and not indices.has(after):
				indices.append(after)
		if indices.is_empty():
			selected_vertices.erase(brush_id)
		else:
			selected_vertices[brush_id] = indices
	if selected_edges.has(brush_id):
		var edges_now: Dictionary = {}
		for edge in get_brush_edges(brush):
			edges_now[Vector2i(edge[0], edge[1])] = true
		var kept: Array = []
		for edge in selected_edges[brush_id]:
			var a := _index_after(edge[0], before, moves, now)
			var b := _index_after(edge[1], before, moves, now)
			if edges_now.has(Vector2i(mini(a, b), maxi(a, b))):
				kept.append([mini(a, b), maxi(a, b)])
		if kept.is_empty():
			selected_edges.erase(brush_id)
		else:
			selected_edges[brush_id] = kept
	if _hovered_brush_id == brush_id:
		_hovered_vertex_idx = _index_after(_hovered_vertex_idx, before, moves, now)
	if not _hovered_edge.is_empty() and _hovered_edge[0] == brush_id:
		_hovered_edge = []


## Where vertex `index` of `before` is numbered in `now`, a key-to-index map of
## the brush as it stands, or -1 when the edit removed it.
func _index_after(
	index: int, before: PackedVector3Array, moves: Dictionary, now: Dictionary
) -> int:
	if index < 0 or index >= before.size():
		return -1
	var point: Vector3 = moves.get(_vertex_key(before[index]), before[index])
	return int(now.get(_vertex_key(point), -1))


## Update hover state for a vertex near the cursor.
func update_hover(camera: Camera3D, screen_pos: Vector2) -> void:
	var pick = pick_vertex(camera, screen_pos)
	if pick.is_empty():
		_hovered_vertex_idx = -1
		_hovered_brush_id = ""
	else:
		_hovered_vertex_idx = pick.get("vertex_index", -1)
		_hovered_brush_id = pick.get("brush_id", "")


## Begin a vertex drag operation.
func begin_drag(start_world_pos: Vector3) -> void:
	if _drag_active:
		cancel_drag()
	for bid in selected_vertices:
		var b = _find_brush(str(bid))
		if b != null and brush_has_blend_paint(b):
			_say(HFTranslationType.t(BLEND_LOCK_MSG))
			return
	for bid in selected_edges:
		var b = _find_brush(str(bid))
		if b != null and brush_has_blend_paint(b):
			_say(HFTranslationType.t(BLEND_LOCK_MSG))
			return
	_drag_active = true
	_drag_start_pos = start_world_pos
	_capture_face_snapshots()
	_capture_drag_geometry()
	_drag_last_world_delta = Vector3.ZERO
	_drag_has_valid_update = false


## Apply an absolute world-space drag delta relative to the geometry captured by
## begin_drag(). Calling this repeatedly does not accumulate movement, and passing
## Vector3.ZERO restores the exact starting vertex positions.
func update_drag_absolute(world_delta: Vector3) -> bool:
	if not _drag_active or _pre_drag_faces.is_empty():
		return false
	# The same guard `move_vertices()` has. A screen-space drag divided by a
	# zero-length projection arrives here, and the convexity check below cannot
	# refuse a NaN.
	if not world_delta.is_finite():
		return false
	if _drag_has_valid_update and world_delta.is_equal_approx(_drag_last_world_delta):
		return true

	var touched := _write_drag_geometry(world_delta)
	if not touched:
		return false

	_rebuild_drag_previews()
	_drag_last_world_delta = world_delta
	_drag_has_valid_update = true
	return true


## Move the drag under way to where the cursor at `current_screen` puts it, and
## say whether the move held. This is where a vertex or edge drag decides where
## it lands. With vertex snap on, or its key held, the grabbed vertex lands on
## another brush's vertex near the cursor and the rest of the selection moves by
## the same amount (#1399); an axis lock keeps the move on its axis, so the vertex
## then goes level with the target along it. Otherwise the move is whole grid
## steps while the drag's grid is on, which G and the invert key decide (#1431).
## An edge drag holds a midpoint, which has no vertex to land, so it takes the
## grid only. A target shows a marker for as long as the move onto it holds.
func drag_to(
	camera: Camera3D, start_screen: Vector2, current_screen: Vector2, axis_lock: int = 0
) -> bool:
	var snap = root.get("snap_system") if root else null
	var target: Variant = null
	var delta := Vector3.ZERO
	var projection := project_drag_screen_delta(camera, start_screen, current_screen, axis_lock)
	var smart_sg := {}
	if bool(projection.get("valid", false)):
		delta = projection.get("delta", Vector3.ZERO)
		if snap and sub_mode == VertexSubMode.VERTEX and snap.drag_vertex_snap_on():
			target = snap.vertex_near_screen(camera, current_screen, _drag_face_vertices.keys())
		if target != null:
			var lock_axis := _axis_lock_vector(axis_lock)
			var plane_n := _plane_lock_normal(axis_lock)
			delta = target - _drag_start_pos
			if lock_axis != Vector3.ZERO:
				delta = lock_axis * delta.dot(lock_axis)
			elif plane_n != Vector3.ZERO:
				delta -= plane_n * delta.dot(plane_n)
		else:
			if snap and snap.has_method("evaluate_smart_guides"):
				var raw_target := _drag_start_pos + delta
				var sg: Dictionary = snap.evaluate_smart_guides(
					raw_target, _drag_face_vertices.keys(), Transform3D.IDENTITY, _drag_start_pos, true
				)
				if not sg.is_empty() and sg.get("point") is Vector3:
					smart_sg = sg
					var lock_axis_sg := _axis_lock_vector(axis_lock)
					var plane_n_sg := _plane_lock_normal(axis_lock)
					delta = (sg["point"] as Vector3) - _drag_start_pos
					if lock_axis_sg != Vector3.ZERO:
						delta = lock_axis_sg * delta.dot(lock_axis_sg)
					elif plane_n_sg != Vector3.ZERO:
						delta -= plane_n_sg * delta.dot(plane_n_sg)
			if smart_sg.is_empty():
				var step: float = root.drag_grid_step() if root else 0.0
				if step > 0.0:
					var grid = root.get("grid_system")
					delta = grid.grid_offset(delta, step) if grid else delta.snapped(Vector3.ONE * step)
					var lock_axis_g := _axis_lock_vector(axis_lock)
					var plane_n_g := _plane_lock_normal(axis_lock)
					if lock_axis_g != Vector3.ZERO:
						delta = lock_axis_g * delta.dot(lock_axis_g)
					elif plane_n_g != Vector3.ZERO:
						delta -= plane_n_g * delta.dot(plane_n_g)
	# Absolute, Vector3.ZERO included, so returning to the origin or the same
	# snap cell cannot leave a stale prior movement applied.
	var moved := update_drag_absolute(delta)
	if snap:
		snap.set_drag_marker(target if moved else null)
		# The viewport names what the vertex landed on (#1691).
		var landed: Variant = _drag_start_pos + delta
		var step: float = root.drag_grid_step() if root else 0.0
		if target != null and moved:
			if snap.has_method("clear_smart_guides"):
				snap.clear_smart_guides()
			snap.show_drag_pick(target, HFSnapSystemType.KIND_VERTEX)
		elif not smart_sg.is_empty() and moved:
			if snap.has_method("show_smart_guides_result"):
				snap.show_smart_guides_result(smart_sg)
		elif step > 0.0 and sub_mode == VertexSubMode.VERTEX:
			if snap.has_method("clear_smart_guides"):
				snap.clear_smart_guides()
			snap.show_drag_pick(landed, HFSnapSystemType.KIND_GRID)
		else:
			if snap.has_method("clear_smart_guides"):
				snap.clear_smart_guides()
			snap.show_drag_pick(null, "")
	return moved


## Convert the current screen-space drag to an absolute world-space delta using
## this drag's anchor. The result contains `valid`, `delta`, and `reason` keys.
func project_drag_screen_delta(
	camera: Camera3D, start_screen: Vector2, current_screen: Vector2, axis_lock: int = 0
) -> Dictionary:
	if not _drag_active:
		return _invalid_drag_projection("drag_not_active")
	return screen_to_world_drag_delta(
		camera, start_screen, current_screen, _drag_start_pos, axis_lock
	)


## Project a screen-space drag onto a view-facing plane through anchor_world. If
## an axis is locked, a plane containing that world axis is used and the result is
## constrained to it. A head-on axis is deliberately reported as invalid because
## a 2D cursor cannot express motion along an axis with no screen-space extent.
static func screen_to_world_drag_delta(
	camera: Camera3D,
	start_screen: Vector2,
	current_screen: Vector2,
	anchor_world: Vector3,
	axis_lock: int = 0
) -> Dictionary:
	if not is_instance_valid(camera):
		return _invalid_drag_projection("camera_unavailable")

	var view_forward := -camera.global_transform.basis.z.normalized()
	if view_forward.length_squared() < _DRAG_EPSILON:
		return _invalid_drag_projection("camera_direction_unavailable")

	var drag_axis := _axis_lock_vector(axis_lock)
	var plane_lock_n := _plane_lock_normal(axis_lock)
	var plane_normal := view_forward
	if plane_lock_n != Vector3.ZERO:
		var view_dir_p := view_forward
		if camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
			var cam_to_anchor_p := anchor_world - camera.global_position
			if cam_to_anchor_p.length_squared() < _DRAG_EPSILON:
				return _invalid_drag_projection("anchor_at_camera")
			view_dir_p = cam_to_anchor_p.normalized()
		if absf(view_dir_p.dot(plane_lock_n)) < 0.02:
			return _invalid_drag_projection("drag_plane_parallel_to_view")
		plane_normal = plane_lock_n
	elif axis_lock != DragAxisLock.NONE:
		if drag_axis == Vector3.ZERO:
			return _invalid_drag_projection("unknown_axis_lock")
		var view_direction := view_forward
		if camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
			var camera_to_anchor := anchor_world - camera.global_position
			if camera_to_anchor.length_squared() < _DRAG_EPSILON:
				return _invalid_drag_projection("anchor_at_camera")
			view_direction = camera_to_anchor.normalized()
		# Remove the component parallel to the axis. The remaining vector is the
		# most camera-facing normal for a plane that still contains the axis.
		plane_normal = view_direction - drag_axis * view_direction.dot(drag_axis)
		if plane_normal.length_squared() < _DRAG_EPSILON:
			return _invalid_drag_projection("axis_parallel_to_view")
		plane_normal = plane_normal.normalized()

	var start_world = _screen_ray_plane_intersection(
		camera, start_screen, anchor_world, plane_normal
	)
	var current_world = _screen_ray_plane_intersection(
		camera, current_screen, anchor_world, plane_normal
	)
	if start_world == null or current_world == null:
		return _invalid_drag_projection("drag_plane_parallel_to_view")

	var world_delta: Vector3 = current_world - start_world
	if plane_lock_n != Vector3.ZERO:
		world_delta -= plane_lock_n * world_delta.dot(plane_lock_n)
	elif axis_lock != DragAxisLock.NONE:
		world_delta = drag_axis * world_delta.dot(drag_axis)
	return {"valid": true, "delta": world_delta, "reason": ""}


## End drag and return the face snapshots for undo.
func end_drag() -> Dictionary:
	if not _drag_active:
		return {}
	var changed := _drag_geometry_differs_from_origin()
	_drag_active = false
	var snapshots := _pre_drag_faces.duplicate(true) if changed else {}
	if changed:
		# The face array can grow here, which is why it happens on commit and
		# not during the drag: a bent face is cut into planar pieces, and
		# `_write_drag_geometry()` pairs faces with their starting vertices by
		# position in the array.
		var refusal := ""
		var numbering: Dictionary = {}
		var moves: Dictionary = {}
		for brush_id in _drag_face_vertices:
			var brush = _find_brush(brush_id)
			if brush == null:
				continue
			numbering[brush_id] = _drag_start_vertices(brush_id)
			moves[brush_id] = _drag_moves(brush_id, brush)
			if auto_merge_enabled:
				_weld_coincident_vertices_in_brush(brush)
				if brush.faces.size() < 4:
					refusal = "would leave the brush without a closed solid"
					break
			planarize_faces(brush)
			refusal = check_solid(brush)
			if not refusal.is_empty():
				if not refusal.contains("displacement") and not _brush_has_blend_displacement(brush):
					if _apply_convex_hull_to_brush(brush):
						refusal = check_solid(brush)
				elif _brush_has_blend_displacement(brush):
					refusal = HFTranslationType.t(BLEND_LOCK_MSG)
			if not refusal.is_empty():
				break
		if not refusal.is_empty():
			# The faces the drag judged were bent; these are the pieces that
			# will be kept, so they are the ones that decide.
			_restore_face_snapshots()
			_rebuild_drag_previews()
			_say(HFTranslationType.t("Move rejected: {reason}").format({"reason": refusal}))
			_clear_drag_state()
			return {}
		# Only on commit. Promoting mid-drag would leave a canceled drag with a
		# CUSTOM brush and no resize handles even though nothing moved.
		for brush_id in _drag_face_vertices:
			var brush = _find_brush(brush_id)
			if brush:
				_commit_geometry(brush)
		for brush_id in numbering:
			_renumber_selection(brush_id, numbering[brush_id], moves[brush_id])
	_clear_drag_state()
	return snapshots


## Cancel drag, restoring original face data.
func cancel_drag() -> void:
	if _drag_active:
		_restore_face_snapshots()
	_drag_active = false
	_clear_drag_state()


func is_dragging() -> bool:
	return _drag_active


func get_drag_anchor() -> Vector3:
	return _drag_start_pos


func get_drag_last_delta() -> Vector3:
	return _drag_last_world_delta


func get_selection_centroid() -> Vector3:
	var positions := get_selected_world_positions()
	if positions.is_empty():
		return Vector3.ZERO
	var sum := Vector3.ZERO
	for p in positions:
		sum += p
	return sum / float(positions.size())


## Preview moving the named local corners `{brush_id: PackedVector3Array}` by
## `world_delta` without touching `_pre_drag_faces`. Callers (such as
## `HFExtrudeTool`) restore the brushes' initial states before each step.
func apply_corners_offset_preview(corners: Dictionary, world_delta: Vector3) -> Dictionary:
	if corners.is_empty() or world_delta.is_zero_approx():
		return {"ok": true, "reason": ""}
	if not world_delta.is_finite():
		return {"ok": false, "reason": "invalid offset"}
	for check_id in corners:
		var check_brush = _find_brush(str(check_id))
		if check_brush != null and brush_has_blend_paint(check_brush):
			return {"ok": false, "reason": HFTranslationType.t(BLEND_LOCK_MSG)}
	var touched: Array = []
	for brush_id in corners:
		var brush = _find_brush(str(brush_id))
		if not brush or not brush.get("faces"):
			continue
		var basis: Basis = brush.global_transform.basis
		if absf(basis.determinant()) < _DRAG_EPSILON:
			continue
		var local_delta: Vector3 = basis.inverse() * world_delta
		var target_positions: Dictionary = {}
		for local in corners[brush_id]:
			target_positions[_vertex_key(local)] = local + local_delta
		if target_positions.is_empty():
			continue
		if _would_collapse(get_brush_vertices(brush), target_positions):
			return {"ok": false, "reason": "two vertices of a brush would land on one point"}
		for face in brush.faces:
			if face == null:
				continue
			var changed := false
			var new_verts := PackedVector3Array()
			for v in face.local_verts:
				var k := _vertex_key(v)
				if target_positions.has(k):
					new_verts.append(target_positions[k])
					changed = true
				else:
					new_verts.append(v)
			if changed:
				face.local_verts = new_verts
				face.ensure_geometry()
		touched.append(brush)
	for brush in touched:
		planarize_faces(brush)
		var refusal := check_solid(brush)
		if not refusal.is_empty():
			if not refusal.contains("displacement") and not _brush_has_blend_displacement(brush):
				if _apply_convex_hull_to_brush(brush):
					refusal = check_solid(brush)
			elif _brush_has_blend_displacement(brush):
				refusal = HFTranslationType.t(BLEND_LOCK_MSG)
		if not refusal.is_empty():
			return {"ok": false, "reason": refusal}
	for brush in touched:
		_commit_geometry(brush)
	return {"ok": true, "reason": ""}


## Get total number of selected vertices across all brushes.
func get_selection_count() -> int:
	var count := 0
	for indices in selected_vertices.values():
		count += indices.size()
	return count


## Has any vertices selected?
func has_selection() -> bool:
	return not selected_vertices.is_empty()


## Get world positions of all selected vertices (for gizmo rendering).
func get_selected_world_positions() -> PackedVector3Array:
	var positions := PackedVector3Array()
	for brush_id in selected_vertices:
		var brush = _find_brush(brush_id)
		if not brush:
			continue
		var verts = get_brush_vertices(brush)
		var xform: Transform3D = brush.global_transform
		var indices: PackedInt32Array = selected_vertices[brush_id]
		for vi in indices:
			if vi >= 0 and vi < verts.size():
				positions.append(xform * verts[vi])
	return positions


## Get world positions of all vertices in selected brushes (for gizmo rendering).
func get_all_vertex_world_positions() -> Array:
	var result: Array = []  # Array of {pos: Vector3, selected: bool, hovered: bool}
	var brushes = _get_selected_brushes()
	for brush in brushes:
		if not brush:
			continue
		var brush_id = brush.brush_id if brush.get("brush_id") else ""
		var verts = get_brush_vertices(brush)
		var xform: Transform3D = brush.global_transform
		var sel_indices: PackedInt32Array = selected_vertices.get(brush_id, PackedInt32Array())
		for i in range(verts.size()):
			var is_sel = sel_indices.has(i)
			var is_hov = brush_id == _hovered_brush_id and i == _hovered_vertex_idx
			result.append({"pos": xform * verts[i], "selected": is_sel, "hovered": is_hov})
	return result


# ---------------------------------------------------------------------------
# Edge operations
# ---------------------------------------------------------------------------


## Extract unique edges from a brush's faces as pairs of vertex indices.
## Returns Array of [idx_a, idx_b] where indices refer to get_brush_vertices() order.
func get_brush_edges(brush: Node3D) -> Array:
	var verts := get_brush_vertices(brush)
	if verts.is_empty():
		return []
	# Build position→index lookup
	var pos_to_idx: Dictionary = {}
	for i in range(verts.size()):
		pos_to_idx[_vertex_key(verts[i])] = i
	var seen_edges: Dictionary = {}
	var edges: Array = []
	if not brush or not brush.get("faces"):
		return edges
	var faces: Array = brush.faces
	for face in faces:
		if face == null:
			continue
		var fv: PackedVector3Array = face.local_verts
		var n := fv.size()
		if n < 2:
			continue
		for j in range(n):
			var ka: String = _vertex_key(fv[j])
			var kb: String = _vertex_key(fv[(j + 1) % n])
			var ia: int = pos_to_idx.get(ka, -1)
			var ib: int = pos_to_idx.get(kb, -1)
			if ia < 0 or ib < 0:
				continue
			# Canonical order for dedup
			var edge_key: String
			if ka < kb:
				edge_key = ka + "|" + kb
			else:
				edge_key = kb + "|" + ka
			if not seen_edges.has(edge_key):
				seen_edges[edge_key] = true
				edges.append([mini(ia, ib), maxi(ia, ib)])
	return edges


## Find the closest edge to screen position.
## Returns {brush_id, edge: [a, b], world_midpoint, distance} or empty dict.
func pick_edge(camera: Camera3D, screen_pos: Vector2, threshold_px: float = 15.0) -> Dictionary:
	if not camera or not root:
		return {}
	var best_dist := threshold_px
	var best := {}
	var allow_occluded := _is_xray_or_wireframe_mode(camera)
	var occluders: Array = [] if allow_occluded else _collect_occluder_brushes()
	var brushes = _get_selected_brushes()
	for brush in brushes:
		if not brush:
			continue
		var verts := get_brush_vertices(brush)
		var brush_id: String = brush.brush_id if brush.get("brush_id") else ""
		var xform: Transform3D = brush.global_transform
		var edges := get_brush_edges(brush)
		for edge in edges:
			var wa: Vector3 = xform * verts[edge[0]]
			var wb: Vector3 = xform * verts[edge[1]]
			if camera.is_position_behind(wa) or camera.is_position_behind(wb):
				continue
			var sa: Vector2 = camera.unproject_position(wa)
			var sb: Vector2 = camera.unproject_position(wb)
			var dist := _point_to_segment_dist_2d(screen_pos, sa, sb)
			if dist < best_dist:
				if not allow_occluded:
					var t_2d := _closest_segment_param_2d(screen_pos, sa, sb)
					var sample_pt := wa.lerp(wb, clampf(t_2d, 0.05, 0.95))
					if _is_point_occluded(camera, sample_pt, occluders):
						continue
				best_dist = dist
				best = {
					"brush_id": brush_id,
					"edge": edge,
					"world_midpoint": (wa + wb) * 0.5,
					"distance": dist,
				}
	return best


## Select an edge. Also selects both endpoint vertices for move compatibility.
func select_edge(brush_id: String, edge: Array, additive: bool = false) -> void:
	if not additive:
		selected_edges.clear()
		selected_vertices.clear()
	if not selected_edges.has(brush_id):
		selected_edges[brush_id] = []
	# Check if edge already selected
	var existing: Array = selected_edges[brush_id]
	var found := false
	if additive:
		for i in range(existing.size()):
			var e: Array = existing[i]
			if e[0] == edge[0] and e[1] == edge[1]:
				existing.remove_at(i)
				found = true
				break
	if not found:
		existing.append(edge)
	selected_edges[brush_id] = existing
	# Sync vertex selection from all selected edges
	_sync_vertices_from_edges()


## Clear edge selection and corresponding vertex selection.
func clear_edge_selection() -> void:
	selected_edges.clear()
	_hovered_edge = []


## Update hover state for an edge near the cursor.
func update_edge_hover(camera: Camera3D, screen_pos: Vector2) -> void:
	var pick := pick_edge(camera, screen_pos)
	if pick.is_empty() or pick.edge.size() < 2:
		_hovered_edge = []
	else:
		_hovered_edge = [pick.brush_id, pick.edge[0], pick.edge[1]]


## Split an edge by inserting a midpoint vertex. Returns true on success.
func split_edge(brush_id: String, edge: Array) -> bool:
	var brush = _find_brush(brush_id)
	if not brush or not brush.get("faces"):
		return false
	if edge.size() < 2:
		return false
	var verts := get_brush_vertices(brush)
	if edge[0] < 0 or edge[0] >= verts.size() or edge[1] < 0 or edge[1] >= verts.size():
		return false
	# Capture snapshot for undo
	_capture_face_snapshots_for([brush_id])
	var va: Vector3 = verts[edge[0]]
	var vb: Vector3 = verts[edge[1]]
	var midpoint: Vector3 = (va + vb) * 0.5
	var key_a: String = _vertex_key(va)
	var key_b: String = _vertex_key(vb)
	# Insert midpoint into every face containing this edge
	var modified := false
	var faces: Array = brush.faces
	for face in faces:
		if face == null:
			continue
		var fv: PackedVector3Array = face.local_verts
		var n := fv.size()
		if n < 2:
			continue
		# Find the edge in this face (consecutive vertices matching a→b or b→a)
		for j in range(n):
			var kj: String = _vertex_key(fv[j])
			var kn: String = _vertex_key(fv[(j + 1) % n])
			if (kj == key_a and kn == key_b) or (kj == key_b and kn == key_a):
				# Insert midpoint between j and (j+1)%n
				var new_verts := PackedVector3Array()
				for k in range(n):
					new_verts.append(fv[k])
					if k == j:
						new_verts.append(midpoint)
				face.local_verts = _rotated_to_a_corner(new_verts)
				face.ensure_geometry()
				modified = true
				break
	if not modified:
		_pre_drag_faces.clear()
		return false
	# Splitting an edge on a convex hull always stays convex — the midpoint lies
	# exactly on the surface.  Skip the heavy convexity check here; the standard
	# validate_convexity (0.01 tolerance) is used for vertex moves where the user
	# can break convexity.  For splits we only need to verify face integrity.
	_commit_geometry(brush)
	_renumber_selection(brush_id, verts)
	return true


## The same polygon, started at a vertex that is an actual corner.
##
## Inserting a midpoint on the edge at index 0 leaves `[v0, midpoint, v1, ...]`,
## which is three collinear vertices at the front of the list. `_compute_normal()`
## reads the whole polygon now, so it no longer minds — but plenty of code reads
## `local_verts[0..2]` as a plane, and a face whose list starts at a corner costs
## nothing to produce.
static func _rotated_to_a_corner(verts: PackedVector3Array) -> PackedVector3Array:
	var count := verts.size()
	if count < 3:
		return verts
	for start in count:
		var previous: Vector3 = verts[(start - 1 + count) % count]
		var current: Vector3 = verts[start]
		var following: Vector3 = verts[(start + 1) % count]
		var incoming := (current - previous).normalized()
		var outgoing := (following - current).normalized()
		if incoming.cross(outgoing).length() > 0.0001:
			if start == 0:
				return verts
			var out := PackedVector3Array()
			for offset in count:
				out.append(verts[(start + offset) % count])
			return out
	return verts


## Merge selected vertices in a brush to their centroid, first, or last vertex.
func merge_vertices(brush_id: String, vert_indices: PackedInt32Array) -> bool:
	return merge_vertices_mode(brush_id, vert_indices, "center")


func merge_vertices_mode(
	brush_id: String, vert_indices: PackedInt32Array, mode: String = "center"
) -> bool:
	if vert_indices.size() < 2:
		return false
	var brush = _find_brush(brush_id)
	if not brush or not brush.get("faces"):
		return false
	var verts := get_brush_vertices(brush)
	var centroid := Vector3.ZERO
	var merge_keys: Dictionary = {}
	var valid_indices: Array[int] = []
	for vi in vert_indices:
		if vi < 0 or vi >= verts.size():
			continue
		centroid += verts[vi]
		merge_keys[_vertex_key(verts[vi])] = true
		valid_indices.append(int(vi))
	if valid_indices.size() < 2:
		return false
	var target_pos: Vector3 = centroid / float(valid_indices.size())
	if mode == "first":
		target_pos = verts[valid_indices[0]]
	elif mode == "last":
		target_pos = verts[valid_indices[valid_indices.size() - 1]]
	_capture_face_snapshots_for([brush_id])
	var target_key: String = _vertex_key(target_pos)
	var key_map: Dictionary = {}
	for k in merge_keys:
		key_map[k] = target_pos
	if not _rewrite_and_validate_merge(brush, key_map, target_key):
		_restore_face_snapshots()
		return false
	var moves: Dictionary = {}
	for key in merge_keys:
		moves[key] = target_pos
	_renumber_selection(brush_id, verts, moves)
	return true


## Merge two selected edges pair-by-pair (non-crossing shortest match) into one
## edge — turning parallel edges on a box cleanly into a 5-face wedge prism.
## Modes: "last", "first", "center", or "collapse" (all 4 verts to centroid).
func merge_two_edges(
	brush_id: String, edge_a: Array, edge_b: Array, mode: String = "last"
) -> bool:
	if edge_a.size() < 2 or edge_b.size() < 2:
		return false
	var brush = _find_brush(brush_id)
	if not brush or not brush.get("faces"):
		return false
	if brush_has_blend_paint(brush):
		_say(HFTranslationType.t(BLEND_LOCK_MSG))
		return false
	var verts := get_brush_vertices(brush)
	var a0 := int(edge_a[0])
	var a1 := int(edge_a[1])
	var b0 := int(edge_b[0])
	var b1 := int(edge_b[1])
	if (
		a0 < 0 or a0 >= verts.size() or a1 < 0 or a1 >= verts.size()
		or b0 < 0 or b0 >= verts.size() or b1 < 0 or b1 >= verts.size()
	):
		return false
	if mode == "collapse":
		var all_idx := PackedInt32Array()
		for idx in [a0, a1, b0, b1]:
			if not all_idx.has(idx):
				all_idx.append(idx)
		return merge_vertices_mode(brush_id, all_idx, "center")
	var shared: Array[int] = []
	for ia in [a0, a1]:
		if ia == b0 or ia == b1:
			shared.append(ia)
	if shared.size() == 2:
		return false
	if shared.size() == 1:
		var ua := a1 if a0 == shared[0] else a0
		var ub := b1 if b0 == shared[0] else b0
		var pair_idx := PackedInt32Array([ua, ub])
		return merge_vertices_mode(brush_id, pair_idx, mode)
	var va0: Vector3 = verts[a0]
	var va1: Vector3 = verts[a1]
	var vb0: Vector3 = verts[b0]
	var vb1: Vector3 = verts[b1]
	# Pick non-crossing pairing by comparing total pair distance
	var d_straight := va0.distance_to(vb0) + va1.distance_to(vb1)
	var d_crossed := va0.distance_to(vb1) + va1.distance_to(vb0)
	if d_crossed < d_straight:
		var tmp_v := vb0
		vb0 = vb1
		vb1 = tmp_v
	var t0: Vector3
	var t1: Vector3
	match mode:
		"first":
			t0 = va0
			t1 = va1
		"center":
			t0 = (va0 + vb0) * 0.5
			t1 = (va1 + vb1) * 0.5
		_:
			t0 = vb0
			t1 = vb1
	_capture_face_snapshots_for([brush_id])
	var key_map: Dictionary = {
		_vertex_key(va0): t0,
		_vertex_key(vb0): t0,
		_vertex_key(va1): t1,
		_vertex_key(vb1): t1,
	}
	if not _rewrite_and_validate_merge(brush, key_map, ""):
		_restore_face_snapshots()
		return false
	var moves: Dictionary = key_map.duplicate()
	_renumber_selection(brush_id, verts, moves)
	return true


func _rewrite_and_validate_merge(
	brush: Node3D, key_map: Dictionary, _unused_key: String
) -> bool:
	var faces: Array = brush.faces
	var faces_to_remove: Array = []
	for fi in range(faces.size()):
		var face = faces[fi]
		if face == null:
			continue
		var new_verts := PackedVector3Array()
		var seen_keys: Dictionary = {}
		for v in face.local_verts:
			var k: String = _vertex_key(v)
			var out_v: Vector3 = key_map.get(k, v)
			var out_k: String = _vertex_key(out_v)
			if not seen_keys.has(out_k):
				seen_keys[out_k] = true
				new_verts.append(out_v)
		if new_verts.size() < 3 or _poly_area(new_verts) < 1e-5:
			faces_to_remove.append(fi)
		else:
			face.local_verts = new_verts
			face.ensure_geometry()
	for i in range(faces_to_remove.size() - 1, -1, -1):
		faces.remove_at(faces_to_remove[i])
	if faces.size() < 4:
		_say("Merge rejected: would leave the brush without a closed solid")
		return false
	planarize_faces(brush)
	var merge_reason: String = check_solid(brush)
	if not merge_reason.is_empty():
		if not merge_reason.contains("displacement") and not _brush_has_blend_displacement(brush):
			if _apply_convex_hull_to_brush(brush):
				merge_reason = check_solid(brush)
		elif _brush_has_blend_displacement(brush):
			merge_reason = HFTranslationType.t(BLEND_LOCK_MSG)
	if not merge_reason.is_empty():
		_say(HFTranslationType.t("Merge rejected: {reason}").format({"reason": merge_reason}))
		return false
	_commit_geometry(brush)
	return true


static func _poly_area(pts: PackedVector3Array) -> float:
	if pts.size() < 3:
		return 0.0
	var area_vec := Vector3.ZERO
	var p0 := pts[0]
	for i in range(1, pts.size() - 1):
		area_vec += (pts[i] - p0).cross(pts[i + 1] - p0)
	return area_vec.length() * 0.5


func _weld_coincident_vertices_in_brush(brush: Node3D, threshold: float = 0.005) -> bool:
	if brush == null or not brush.get("faces") or brush.faces.is_empty():
		return false
	var verts := get_brush_vertices(brush)
	if verts.size() < 2:
		return false
	var parent := PackedInt32Array()
	parent.resize(verts.size())
	for i in range(verts.size()):
		parent[i] = i
	var find_root := func(x: int) -> int:
		var r := x
		while parent[r] != r:
			r = parent[r]
		var c := x
		while parent[c] != r:
			var nx := parent[c]
			parent[c] = r
			c = nx
		return r
	var thr_sq := threshold * threshold
	var any_pair := false
	for i in range(verts.size()):
		for j in range(i + 1, verts.size()):
			if verts[i].distance_squared_to(verts[j]) <= thr_sq:
				var ri: int = find_root.call(i)
				var rj: int = find_root.call(j)
				if ri != rj:
					parent[rj] = ri
					any_pair = true
	var key_map: Dictionary = {}
	if any_pair:
		var groups: Dictionary = {}
		for i in range(verts.size()):
			var r: int = find_root.call(i)
			if not groups.has(r):
				groups[r] = []
			(groups[r] as Array).append(i)
		for g in groups.values():
			var arr: Array = g
			if arr.size() < 2:
				continue
			var avg := Vector3.ZERO
			for idx in arr:
				avg += verts[int(idx)]
			avg /= float(arr.size())
			for idx in arr:
				key_map[_vertex_key(verts[int(idx)])] = avg
	var faces: Array = brush.faces
	var faces_to_remove: Array = []
	for fi in range(faces.size()):
		var face = faces[fi]
		if face == null:
			continue
		var new_verts := PackedVector3Array()
		var seen_keys: Dictionary = {}
		for v in face.local_verts:
			var k := _vertex_key(v)
			var out_v: Vector3 = key_map.get(k, v)
			var out_k := _vertex_key(out_v)
			if not seen_keys.has(out_k):
				seen_keys[out_k] = true
				new_verts.append(out_v)
		if new_verts.size() < 3 or _poly_area(new_verts) < 1e-5:
			faces_to_remove.append(fi)
		else:
			face.local_verts = new_verts
			face.ensure_geometry()
	for i in range(faces_to_remove.size() - 1, -1, -1):
		faces.remove_at(faces_to_remove[i])
	return not key_map.is_empty() or not faces_to_remove.is_empty()


## Flatten all selected vertices to a shared world coordinate on `axis` (0=X,1=Y,2=Z).
func flatten_selected_axis(axis: int, target_mode: String = "avg") -> Dictionary:
	if axis < 0 or axis > 2 or selected_vertices.is_empty():
		return {}
	var world_pts := get_selected_world_positions()
	if world_pts.size() < 2:
		_say(HFTranslationType.t("Flatten: select at least 2 vertices or an edge"))
		return {}
	var target_val: float = world_pts[0][axis]
	if target_mode == "min":
		for p in world_pts:
			target_val = minf(target_val, p[axis])
	elif target_mode == "max":
		for p in world_pts:
			target_val = maxf(target_val, p[axis])
	else:
		var s := 0.0
		for p in world_pts:
			s += p[axis]
		target_val = s / float(world_pts.size())
	var targets: Dictionary = {}
	for brush_id in selected_vertices:
		var brush = _find_brush(brush_id)
		if not brush or not brush.get("faces"):
			continue
		if brush_has_blend_paint(brush):
			_say(HFTranslationType.t(BLEND_LOCK_MSG))
			return {}
		var xform: Transform3D = brush.global_transform
		if absf(xform.basis.determinant()) < _DRAG_EPSILON:
			continue
		var inv_xf := xform.affine_inverse()
		var verts := get_brush_vertices(brush)
		var tmap: Dictionary = {}
		for vi in selected_vertices[brush_id]:
			if vi < 0 or vi >= verts.size():
				continue
			var wp: Vector3 = xform * verts[vi]
			var next_w := wp
			next_w[axis] = target_val
			var next_l := inv_xf * next_w
			if not next_l.is_equal_approx(verts[vi]):
				tmap[_vertex_key(verts[vi])] = next_l
		if not tmap.is_empty():
			targets[brush_id] = tmap
	if targets.is_empty():
		return {}
	_capture_face_snapshots_for(targets.keys())
	if not _move_to_targets(targets, "Flatten rejected"):
		_pre_drag_faces.clear()
		return {}
	return get_pre_op_snapshots()


## Get edge world positions for all selected brushes (for overlay rendering).
func get_all_edge_world_positions() -> Array:
	var result: Array = []  # Array of {a: Vector3, b: Vector3, selected: bool, hovered: bool}
	var brushes = _get_selected_brushes()
	for brush in brushes:
		if not brush:
			continue
		var brush_id: String = brush.brush_id if brush.get("brush_id") else ""
		var verts := get_brush_vertices(brush)
		var xform: Transform3D = brush.global_transform
		var edges := get_brush_edges(brush)
		var sel_edges: Array = selected_edges.get(brush_id, [])
		for edge in edges:
			var is_sel := false
			for se in sel_edges:
				if se[0] == edge[0] and se[1] == edge[1]:
					is_sel = true
					break
			var is_hov := false
			if (
				_hovered_edge.size() == 3
				and _hovered_edge[0] == brush_id
				and _hovered_edge[1] == edge[0]
				and _hovered_edge[2] == edge[1]
			):
				is_hov = true
			(
				result
				. append(
					{
						"a": xform * verts[edge[0]],
						"b": xform * verts[edge[1]],
						"selected": is_sel,
						"hovered": is_hov,
					}
				)
			)
	return result


## Get the single selected edge if exactly one is selected, else empty.
func get_single_selected_edge() -> Array:
	var count := 0
	var result: Array = []
	var result_brush := ""
	for brush_id in selected_edges:
		var edges: Array = selected_edges[brush_id]
		for e in edges:
			count += 1
			result = e
			result_brush = brush_id
	if count == 1:
		return [result_brush, result]
	return []


## Get the face snapshot for undo after split/merge.
func get_pre_op_snapshots() -> Dictionary:
	var snapshots = _pre_drag_faces.duplicate(true)
	_pre_drag_faces.clear()
	return snapshots


# ---------------------------------------------------------------------------
# Many corners at once (#1713)
# ---------------------------------------------------------------------------

## Two corners of different brushes this close are one corner.
const SHARED_CORNER_GAP := 0.001


## Pick a corner and every selected brush's corner at the same spot, so the
## corner where four floor brushes meet moves as one and leaves no crack.
## Returns how many brushes share it.
func select_shared_corner(brush_id: String, vertex_index: int, additive: bool = false) -> int:
	var was_selected: bool = (
		selected_vertices.has(brush_id)
		and (selected_vertices[brush_id] as PackedInt32Array).has(vertex_index)
	)
	select_vertex(brush_id, vertex_index, additive)
	var brush = _find_brush(brush_id)
	if brush == null:
		return 0
	var verts := get_brush_vertices(brush)
	if vertex_index < 0 or vertex_index >= verts.size():
		return 1
	var at: Vector3 = brush.global_transform * verts[vertex_index]
	# A Shift click on a picked corner takes it off; its partners go with it.
	var taking_off := additive and was_selected
	var count := 1
	for other in _get_selected_brushes():
		if other == null or other == brush or not other.get("faces"):
			continue
		var other_id := str(other.brush_id)
		var other_verts := get_brush_vertices(other)
		for i in other_verts.size():
			if (other.global_transform * other_verts[i]).distance_to(at) > SHARED_CORNER_GAP:
				continue
			var held: bool = (
				selected_vertices.has(other_id)
				and (selected_vertices[other_id] as PackedInt32Array).has(i)
			)
			if held == taking_off:
				select_vertex(other_id, i, true)
			count += 1
			break
	return count


## The corners of the selected brushes whose place on screen is inside `rect`,
## put in the selection's place, added to it or taken from it, by `mode`: 0, 1 or
## 2. In edge mode the edges with both ends inside. Returns how many it found.
func select_in_rect(camera: Camera3D, rect: Rect2, mode: int = 0) -> int:
	if camera == null:
		return 0
	if mode == 0:
		selected_vertices.clear()
		selected_edges.clear()
	var found := 0
	for brush in _get_selected_brushes():
		if brush == null or not brush.get("faces"):
			continue
		var brush_id := str(brush.brush_id)
		var inside: Dictionary = {}
		var verts := get_brush_vertices(brush)
		for i in verts.size():
			var world: Vector3 = brush.global_transform * verts[i]
			if (
				not camera.is_position_behind(world)
				and rect.has_point(camera.unproject_position(world))
			):
				inside[i] = true
		if sub_mode == VertexSubMode.EDGE:
			for edge in get_brush_edges(brush):
				if inside.has(edge[0]) and inside.has(edge[1]):
					found += 1
					_mark_edge(brush_id, edge, mode != 2)
			continue
		for i in inside:
			found += 1
			var held: bool = (
				selected_vertices.has(brush_id)
				and (selected_vertices[brush_id] as PackedInt32Array).has(int(i))
			)
			if held != (mode != 2):
				select_vertex(brush_id, int(i), true)
	return found


func _mark_edge(brush_id: String, edge: Array, on: bool) -> void:
	var edges: Array = selected_edges.get(brush_id, [])
	var at := -1
	for i in edges.size():
		var held: Array = edges[i]
		if (
			(held[0] == edge[0] and held[1] == edge[1])
			or (held[0] == edge[1] and held[1] == edge[0])
		):
			at = i
	if on and at < 0:
		edges.append([edge[0], edge[1]])
	elif not on and at >= 0:
		edges.remove_at(at)
	if edges.is_empty():
		selected_edges.erase(brush_id)
	else:
		selected_edges[brush_id] = edges
	_sync_vertices_from_edges()


## Remove the selected corners, or in edge mode the ends of the selected edges,
## and rebuild each brush as the hull of what is left. A brush that would be left
## flat, or with too few corners, refuses the whole edit with the reason, and
## nothing changes. Face looks follow the faces that survive, as Clip to Convex
## carries them. Returns the snapshots for undo, or {}.
func delete_selected() -> Dictionary:
	if _drag_active:
		_say("Delete rejected: finish the drag first")
		return {}
	var plans: Dictionary = {}
	for brush_id in selected_vertices:
		var brush = _find_brush(brush_id)
		if brush == null or not brush.get("faces"):
			continue
		var gone: PackedInt32Array = selected_vertices[brush_id]
		var kept := PackedVector3Array()
		var verts := get_brush_vertices(brush)
		for i in verts.size():
			if not gone.has(i):
				kept.append(verts[i])
		var faces := _hull_faces(kept, brush.faces)
		if faces.is_empty():
			var flat := HFTranslationType.t("Delete rejected: {brush} would be left flat")
			_say(flat.format({"brush": brush.name}))
			return {}
		plans[brush_id] = faces
	return _apply_hull_plans(plans)


## Dissolve selected redundant edges or vertices while keeping a closed solid.
## - In Edge mode (or with edges selected and no vertices selected): merges
##   coplanar faces across each selected edge, removing the internal edge and
##   any collinear vertices. Non-coplanar structural edges are rejected safely.
## - With vertices selected: first attempts lossless removal of collinear or
##   coplanar-interior vertices without altering the silhouette; otherwise falls
##   back to rebuilding the closed convex hull of the remaining vertices.
## Returns pre-op undo snapshots, or {} when rejected or nothing changed.
func dissolve_selected() -> Dictionary:
	if _drag_active:
		_say(HFTranslationType.t("Dissolve rejected: finish the drag first"))
		return {}
	var dissolve_edges: bool = (
		(sub_mode == VertexSubMode.EDGE and not selected_edges.is_empty())
		or (selected_vertices.is_empty() and not selected_edges.is_empty())
	)
	var plans: Dictionary = {}
	if dissolve_edges:
		var saw_blend_lock := false
		for brush_id in selected_edges:
			var brush = _find_brush(brush_id)
			if brush == null or not brush.get("faces") or brush.faces.is_empty():
				continue
			if brush_has_blend_paint(brush):
				saw_blend_lock = true
				_say(HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"))
				continue
			var verts := get_brush_vertices(brush)
			var edges: Array = selected_edges[brush_id]
			if edges.is_empty():
				continue
			var adj: Dictionary = {}  # face_idx -> Array[int]
			for pair in edges:
				if not (pair is Array) or pair.size() < 2:
					continue
				var vi0 := int(pair[0])
				var vi1 := int(pair[1])
				if vi0 < 0 or vi0 >= verts.size() or vi1 < 0 or vi1 >= verts.size():
					continue
				var p0: Vector3 = verts[vi0]
				var p1: Vector3 = verts[vi1]
				var incident: Array[int] = _faces_with_edge(brush.faces, p0, p1)
				for a_i in range(incident.size()):
					for b_i in range(a_i + 1, incident.size()):
						var fa_idx := incident[a_i]
						var fb_idx := incident[b_i]
						if _are_faces_coplanar(brush.faces[fa_idx], brush.faces[fb_idx]):
							if not adj.has(fa_idx):
								adj[fa_idx] = []
							if not adj.has(fb_idx):
								adj[fb_idx] = []
							if not (adj[fa_idx] as Array).has(fb_idx):
								(adj[fa_idx] as Array).append(fb_idx)
							if not (adj[fb_idx] as Array).has(fa_idx):
								(adj[fb_idx] as Array).append(fa_idx)
			if adj.is_empty():
				continue
			var visited: Dictionary = {}
			var merge_map: Dictionary = {}  # face_idx -> merged FaceData or null
			var merged_any := false
			for start_idx in adj.keys():
				if visited.has(start_idx):
					continue
				visited[start_idx] = true
				var queue: Array[int] = [int(start_idx)]
				var group: Array[int] = []
				while not queue.is_empty():
					var cur: int = queue.pop_front()
					group.append(cur)
					for nb in adj.get(cur, []):
						var nbi := int(nb)
						if not visited.has(nbi):
							visited[nbi] = true
							queue.append(nbi)
				if group.size() < 2:
					continue
				var group_faces: Array = []
				for gi in group:
					group_faces.append(brush.faces[gi])
				var merged: FaceData = HFBrushSystemType.merge_coplanar_face_group(group_faces)
				if merged == null:
					continue
				merged_any = true
				merge_map[group[0]] = merged
				for k in range(1, group.size()):
					merge_map[group[k]] = null
			if not merged_any:
				continue
			var rebuilt: Array = []
			for fi in range(brush.faces.size()):
				if merge_map.has(fi):
					var mf: Variant = merge_map[fi]
					if mf != null:
						rebuilt.append(mf)
				else:
					rebuilt.append(_clone_face(brush.faces[fi]))
			if rebuilt.size() >= 4:
				plans[brush_id] = rebuilt
		if plans.is_empty():
			if not saw_blend_lock:
				# Smart Ctrl+X: when exactly 2 edges on one brush are selected,
				# merge the 2nd edge onto the 1st edge (Blender-style collapse).
				if selected_edges.size() == 1:
					var only_bid: String = str(selected_edges.keys()[0])
					var only_edges: Array = selected_edges[only_bid]
					if only_edges.size() == 2:
						if merge_two_edges(only_bid, only_edges[0], only_edges[1], "first"):
							return get_pre_op_snapshots()
						return {}
				_say(HFTranslationType.t("Dissolve rejected: selected edges are not between coplanar faces"))
			return {}
		return _apply_hull_plans(plans)

	if selected_vertices.is_empty():
		_say(HFTranslationType.t("Select vertices or edges to dissolve"))
		return {}

	# Smart Ctrl+X: when exactly 2 vertices on one brush are selected, merge to first vertex.
	if selected_vertices.size() == 1:
		var only_v_bid: String = str(selected_vertices.keys()[0])
		var only_v_arr: PackedInt32Array = selected_vertices[only_v_bid]
		if only_v_arr.size() == 2:
			var only_v_brush = _find_brush(only_v_bid)
			if only_v_brush != null and not brush_has_blend_paint(only_v_brush):
				if merge_vertices_mode(only_v_bid, only_v_arr, "first"):
					return get_pre_op_snapshots()
				return {}

	var saw_v_blend_lock := false
	for brush_id in selected_vertices:
		var brush = _find_brush(brush_id)
		if brush == null or not brush.get("faces") or brush.faces.is_empty():
			continue
		if brush_has_blend_paint(brush):
			saw_v_blend_lock = true
			_say(HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"))
			continue
		var gone: PackedInt32Array = selected_vertices[brush_id]
		if gone.is_empty():
			continue
		var verts := get_brush_vertices(brush)
		var gone_positions: Array[Vector3] = []
		var kept := PackedVector3Array()
		for i in verts.size():
			if gone.has(i):
				gone_positions.append(verts[i])
			else:
				kept.append(verts[i])
		var lossless: Array = _try_dissolve_collinear_or_coplanar_vertices(brush.faces, gone_positions)
		if not lossless.is_empty():
			plans[brush_id] = lossless
			continue
		var faces := _hull_faces(kept, brush.faces)
		if faces.is_empty():
			var flat := HFTranslationType.t("Dissolve rejected: {brush} would be left flat")
			_say(flat.format({"brush": brush.name}))
			return {}
		plans[brush_id] = faces
	if plans.is_empty():
		if not saw_v_blend_lock:
			_say(HFTranslationType.t("Select vertices or edges to dissolve"))
		return {}
	return _apply_hull_plans(plans)


static func _clone_face(src: FaceData) -> FaceData:
	if src == null:
		return null
	var copy := FaceData.new()
	copy.local_verts = src.local_verts.duplicate()
	copy.normal = src.normal
	copy.copy_appearance_from(src)
	copy.copy_texture_group_from(src)
	copy.ensure_geometry()
	return copy


static func _are_faces_coplanar(fa: FaceData, fb: FaceData) -> bool:
	if fa == null or fb == null:
		return false
	fa.ensure_geometry()
	fb.ensure_geometry()
	if fa.local_verts.is_empty() or fb.local_verts.is_empty():
		return false
	if fa.normal.dot(fb.normal) < 0.999:
		return false
	return absf(fa.normal.dot(fb.local_verts[0] - fa.local_verts[0])) <= 0.005


static func _faces_with_edge(faces: Array, p0: Vector3, p1: Vector3) -> Array[int]:
	var result: Array[int] = []
	for fi in range(faces.size()):
		var f := faces[fi] as FaceData
		if f == null:
			continue
		f.ensure_geometry()
		var cnt := f.local_verts.size()
		if cnt < 3:
			continue
		for i in range(cnt):
			var a: Vector3 = f.local_verts[i]
			var b: Vector3 = f.local_verts[(i + 1) % cnt]
			if (
				(a.distance_to(p0) <= 0.002 and b.distance_to(p1) <= 0.002)
				or (a.distance_to(p1) <= 0.002 and b.distance_to(p0) <= 0.002)
			):
				result.append(fi)
				break
	return result


static func _try_dissolve_collinear_or_coplanar_vertices(
	orig_faces: Array, gone_positions: Array[Vector3]
) -> Array:
	if gone_positions.is_empty() or orig_faces.size() < 4:
		return []
	var working: Array = []
	for f in orig_faces:
		if f is FaceData:
			working.append(_clone_face(f as FaceData))
	for target in gone_positions:
		var incident: Array[int] = []
		for fi in range(working.size()):
			var f := working[fi] as FaceData
			for v in f.local_verts:
				if v.distance_to(target) <= 0.002:
					incident.append(fi)
					break
		if incident.is_empty():
			continue
		# Check if all incident faces are mutually coplanar first.
		var all_coplanar := incident.size() >= 2
		if all_coplanar:
			var ref_f := working[incident[0]] as FaceData
			for k in range(1, incident.size()):
				if not _are_faces_coplanar(ref_f, working[incident[k]] as FaceData):
					all_coplanar = false
					break
		if all_coplanar:
			var grp_faces: Array = []
			for fi in incident:
				grp_faces.append(working[fi])
			var merged: FaceData = HFBrushSystemType.merge_coplanar_face_group(grp_faces)
			if merged != null:
				var next_working: Array = []
				var skip := {}
				for fi in incident:
					skip[fi] = true
				var placed := false
				for fi in range(working.size()):
					if skip.has(fi):
						if not placed:
							next_working.append(merged)
							placed = true
					else:
						next_working.append(working[fi])
				working = next_working
				continue
		# Otherwise require the vertex to be strictly collinear on every incident face.
		var stripped_faces: Dictionary = {}
		var can_strip_all := true
		for fi in incident:
			var f := working[fi] as FaceData
			var cnt := f.local_verts.size()
			var idx := -1
			for vi in range(cnt):
				if f.local_verts[vi].distance_to(target) <= 0.002:
					idx = vi
					break
			if idx < 0:
				continue
			if cnt <= 3:
				can_strip_all = false
				break
			var prev_pt: Vector3 = f.local_verts[(idx - 1 + cnt) % cnt]
			var pt: Vector3 = f.local_verts[idx]
			var next_pt: Vector3 = f.local_verts[(idx + 1) % cnt]
			var d1 := pt - prev_pt
			var d2 := next_pt - pt
			if d1.length_squared() < 0.000001 or d2.length_squared() < 0.000001:
				pass
			elif d1.normalized().dot(d2.normalized()) <= 0.9995:
				can_strip_all = false
				break
			var new_verts := PackedVector3Array()
			for vi in range(cnt):
				if vi != idx:
					new_verts.append(f.local_verts[vi])
			if new_verts.size() < 3:
				can_strip_all = false
				break
			stripped_faces[fi] = new_verts
		if not can_strip_all or stripped_faces.is_empty():
			return []
		for fi in stripped_faces:
			var f := working[fi] as FaceData
			f.local_verts = stripped_faces[fi]
			f.ensure_geometry()
	if working.size() < 4:
		return []
	# Ensure every target vertex was genuinely removed from the working faces.
	for target in gone_positions:
		for f in working:
			for v in (f as FaceData).local_verts:
				if v.distance_to(target) <= 0.002:
					return []
	return working


## Add a corner at `world_point` to `brush_id` and rebuild the brush as the hull
## of its corners and the new one. A point inside the brush, or on its surface,
## would change nothing and is refused. Returns the snapshots for undo, or {}.
func add_corner(brush_id: String, world_point: Vector3) -> Dictionary:
	if _drag_active:
		_say("Add rejected: finish the drag first")
		return {}
	var brush = _find_brush(brush_id)
	if brush == null or not brush.get("faces") or not world_point.is_finite():
		return {}
	var local: Vector3 = brush.global_transform.affine_inverse() * world_point
	var outside := false
	for face in brush.faces:
		if face == null:
			continue
		if HFConvexClip.face_plane(face).distance_to(local) > 0.001:
			outside = true
	if not outside:
		_say("Add rejected: the point is inside the brush")
		return {}
	var corners := get_brush_vertices(brush)
	corners.append(local)
	var faces := _hull_faces(corners, brush.faces)
	if faces.is_empty():
		_say("Add rejected: the brush would be flat")
		return {}
	return _apply_hull_plans({brush_id: faces})


## Move the selected corners through `xform`, a world space transform such as a
## turn about their middle or a scale, judged as a drag's release is: a bent face
## is cut flat, and a dent refuses the whole edit after `refusal`. Returns the
## snapshots for undo, or {}.
func transform_selected(xform: Transform3D, refusal: String) -> Dictionary:
	if _drag_active:
		_say(HFTranslationType.t("{command}: finish the drag first").format({"command": refusal}))
		return {}
	var targets: Dictionary = {}
	for brush_id in selected_vertices:
		var brush = _find_brush(brush_id)
		if brush == null or not brush.get("faces"):
			continue
		var to_world: Transform3D = brush.global_transform
		if absf(to_world.basis.determinant()) < _DRAG_EPSILON:
			continue
		var verts := get_brush_vertices(brush)
		var target_positions: Dictionary = {}
		for vi in selected_vertices[brush_id]:
			if vi >= 0 and vi < verts.size():
				target_positions[_vertex_key(verts[vi])] = (
					to_world.affine_inverse() * (xform * (to_world * verts[vi]))
				)
		if target_positions.is_empty():
			continue
		if _would_collapse(verts, target_positions):
			var landed := HFTranslationType.t(
				"{command}: two vertices of a brush would land on one point"
			)
			_say(landed.format({"command": refusal}))
			return {}
		targets[brush_id] = target_positions
	if targets.is_empty():
		return {}
	_capture_face_snapshots_for(targets.keys())
	if not _move_to_targets(targets, refusal):
		_pre_drag_faces.clear()
		return {}
	return get_pre_op_snapshots()


## The middle of the selected corners in world space.
func selected_centre() -> Vector3:
	var positions := get_selected_world_positions()
	if positions.is_empty():
		return Vector3.ZERO
	var sum := Vector3.ZERO
	for point in positions:
		sum += point
	return sum / float(positions.size())


## The faces of the hull of `corners`, each taking the look of the face of
## `original` it faces most nearly the same way as, or [] when the hull is flat.
func _hull_faces(corners: PackedVector3Array, original: Array) -> Array:
	if corners.size() < 4:
		return []
	var hull := _convex_hull_3d(corners)
	if hull.size() < 4:
		return []
	var faces := _faces_from_convex_hull(hull, original)
	if faces.size() < 4:
		return []
	var low := INF
	var high := -INF
	var plane := HFConvexClip.face_plane(faces[0])
	for point in hull:
		var along := plane.normal.dot(point)
		low = minf(low, along)
		high = maxf(high, along)
	if high - low < 0.001:
		return []
	return faces


## Put each brush's planned hull faces on it, `{brush_id: faces}`, as one edit,
## and clear the corners it named. Returns the snapshots for undo.
func _apply_hull_plans(plans: Dictionary) -> Dictionary:
	if plans.is_empty():
		return {}
	_capture_face_snapshots_for(plans.keys())
	for brush_id in plans:
		var brush = _find_brush(brush_id)
		if brush == null:
			continue
		brush.faces.clear()
		for face in plans[brush_id]:
			brush.faces.append(face)
		_commit_geometry(brush)
		selected_vertices.erase(brush_id)
		selected_edges.erase(brush_id)
		if root:
			root.tag_brush_dirty(str(brush_id))
	return get_pre_op_snapshots()


# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------


static func _invalid_drag_projection(reason: String) -> Dictionary:
	return {"valid": false, "delta": Vector3.ZERO, "reason": reason}


static func _axis_lock_vector(axis_lock: int) -> Vector3:
	match axis_lock:
		DragAxisLock.X:
			return Vector3.RIGHT
		DragAxisLock.Y:
			return Vector3.UP
		DragAxisLock.Z:
			return Vector3.BACK
		_:
			return Vector3.ZERO


static func _plane_lock_normal(axis_lock: int) -> Vector3:
	match axis_lock:
		DragAxisLock.PLANE_YZ:
			return Vector3.RIGHT
		DragAxisLock.PLANE_XZ:
			return Vector3.UP
		DragAxisLock.PLANE_XY:
			return Vector3.BACK
		_:
			return Vector3.ZERO


static func is_plane_lock(axis_lock: int) -> bool:
	return axis_lock == DragAxisLock.PLANE_YZ or axis_lock == DragAxisLock.PLANE_XZ or axis_lock == DragAxisLock.PLANE_XY


static func axis_lock_label(axis_lock: int) -> String:
	match axis_lock:
		DragAxisLock.X:
			return "X"
		DragAxisLock.Y:
			return "Y"
		DragAxisLock.Z:
			return "Z"
		DragAxisLock.PLANE_YZ:
			return "YZ"
		DragAxisLock.PLANE_XZ:
			return "XZ"
		DragAxisLock.PLANE_XY:
			return "XY"
		_:
			return ""


static func _screen_ray_plane_intersection(
	camera: Camera3D, screen_pos: Vector2, plane_point: Vector3, plane_normal: Vector3
) -> Variant:
	var ray_origin := camera.project_ray_origin(screen_pos)
	var ray_direction := camera.project_ray_normal(screen_pos).normalized()
	var denominator := plane_normal.dot(ray_direction)
	if absf(denominator) < _DRAG_EPSILON:
		return null
	var distance := plane_normal.dot(plane_point - ray_origin) / denominator
	return ray_origin + ray_direction * distance


func _capture_drag_geometry() -> void:
	_drag_face_vertices.clear()
	_drag_selected_vertex_keys.clear()
	for brush_id in selected_vertices:
		var brush = _find_brush(brush_id)
		if not brush or not brush.get("faces"):
			continue

		var face_vertices: Array = []
		for face in brush.faces:
			if face:
				face_vertices.append(face.local_verts.duplicate())
		_drag_face_vertices[brush_id] = face_vertices

		var selected_keys: Dictionary = {}
		var unique_verts := get_brush_vertices(brush)
		var indices: PackedInt32Array = selected_vertices[brush_id]
		for vertex_index in indices:
			if vertex_index >= 0 and vertex_index < unique_verts.size():
				selected_keys[_vertex_key(unique_verts[vertex_index])] = true
		_drag_selected_vertex_keys[brush_id] = selected_keys


## Rewrite every dragged face from its stable starting geometry. This makes a
## cursor delta absolute and also lets a zero delta restore the start precisely.
func _write_drag_geometry(world_delta: Vector3) -> bool:
	var is_zero_delta := world_delta.is_zero_approx()
	for brush_id in _drag_face_vertices:
		var brush = _find_brush(brush_id)
		var selected_keys: Dictionary = _drag_selected_vertex_keys.get(brush_id, {})
		if (
			brush
			and not is_zero_delta
			and not selected_keys.is_empty()
			and absf(brush.global_transform.basis.determinant()) < _DRAG_EPSILON
		):
			return false

	var touched := false
	for brush_id in _drag_face_vertices:
		var brush = _find_brush(brush_id)
		if not brush or not brush.get("faces"):
			continue
		var selected_keys: Dictionary = _drag_selected_vertex_keys.get(brush_id, {})
		var local_delta := Vector3.ZERO
		if not is_zero_delta:
			local_delta = brush.global_transform.basis.inverse() * world_delta
		var original_faces: Array = _drag_face_vertices[brush_id]
		var original_face_index := 0
		for face in brush.faces:
			if face == null:
				continue
			if original_face_index >= original_faces.size():
				break
			var original_vertices: PackedVector3Array = original_faces[original_face_index]
			original_face_index += 1
			var updated_vertices := PackedVector3Array()
			for original_vertex in original_vertices:
				if selected_keys.has(_vertex_key(original_vertex)):
					updated_vertices.append(original_vertex + local_delta)
					touched = true
				else:
					updated_vertices.append(original_vertex)
			face.local_verts = updated_vertices
			face.ensure_geometry()
	return touched


## Vertex edits move geometry no primitive can reproduce. Claim the face array
## before refreshing, or the next resize or reload rebuilds the primitive over
## the edit. Cheap to repeat: promotion is a no-op once the brush is CUSTOM.
##
## A texture group last fitted is fitted again across the surface the edit
## reshaped (#1437). The brushes holding the rest of the group were snapshotted
## with the edited ones, so the undo step puts them back as well.
func _commit_geometry(brush: Node3D) -> void:
	if brush.has_method("mark_faces_authoritative"):
		brush.mark_faces_authoritative()
	if brush.has_method("rebuild_preview"):
		brush.rebuild_preview()
	if root and root.get("brush_system"):
		root.brush_system.refit_texture_groups([brush])


func _rebuild_drag_previews() -> void:
	for brush_id in _drag_face_vertices:
		var brush = _find_brush(brush_id)
		if brush and brush.has_method("rebuild_preview"):
			brush.rebuild_preview()


## The brush's vertices as the drag found them, numbered as `get_brush_vertices()`
## numbered them then, which is how the selection's indices read.
func _drag_start_vertices(brush_id: String) -> PackedVector3Array:
	var verts := PackedVector3Array()
	var seen: Dictionary = {}
	for face_vertices in _drag_face_vertices.get(brush_id, []):
		for v in face_vertices:
			var key := _vertex_key(v)
			if not seen.has(key):
				seen[key] = true
				verts.append(v)
	return verts


## Where the drag has taken each vertex of the brush, by the key it started at.
## Read before the commit splits any face: until then each face is still paired
## with its starting vertices by position in the array.
func _drag_moves(brush_id: String, brush: Node3D) -> Dictionary:
	var moves: Dictionary = {}
	var original_faces: Array = _drag_face_vertices.get(brush_id, [])
	var original_face_index := 0
	for face in brush.faces:
		if face == null:
			continue
		if original_face_index >= original_faces.size():
			break
		var original_vertices: PackedVector3Array = original_faces[original_face_index]
		original_face_index += 1
		for i in mini(original_vertices.size(), face.local_verts.size()):
			moves[_vertex_key(original_vertices[i])] = face.local_verts[i]
	return moves


func _drag_geometry_differs_from_origin() -> bool:
	for brush_id in _drag_face_vertices:
		var brush = _find_brush(brush_id)
		if not brush or not brush.get("faces"):
			continue
		var original_faces: Array = _drag_face_vertices[brush_id]
		var original_face_index := 0
		for face in brush.faces:
			if face == null:
				continue
			if original_face_index >= original_faces.size():
				return true
			var original_vertices: PackedVector3Array = original_faces[original_face_index]
			original_face_index += 1
			if face.local_verts.size() != original_vertices.size():
				return true
			for vertex_index in range(original_vertices.size()):
				if not face.local_verts[vertex_index].is_equal_approx(
					original_vertices[vertex_index]
				):
					return true
		if original_face_index != original_faces.size():
			return true
	return false


func _clear_drag_state() -> void:
	_pre_drag_faces.clear()
	_drag_face_vertices.clear()
	_drag_selected_vertex_keys.clear()
	_drag_start_pos = Vector3.ZERO
	_drag_last_world_delta = Vector3.ZERO
	_drag_has_valid_update = false
	# Every way out of a drag comes through here, so its snap marker goes too.
	var snap = root.get("snap_system") if root else null
	if snap:
		snap.set_drag_marker(null)


func _sync_vertices_from_edges() -> void:
	selected_vertices.clear()
	for brush_id in selected_edges:
		var indices := PackedInt32Array()
		for edge in selected_edges[brush_id]:
			if not indices.has(edge[0]):
				indices.append(edge[0])
			if not indices.has(edge[1]):
				indices.append(edge[1])
		if not indices.is_empty():
			selected_vertices[brush_id] = indices


## Snapshot `brush_ids` for undo, a refusal or a cancel. Their shape goes in with
## their faces, because committing the edit makes a primitive CUSTOM (#1538). So do
## the brushes sharing a texture group with them, which the commit can refit.
func _capture_face_snapshots_for(brush_ids: Array) -> void:
	_pre_drag_faces.clear()
	for brush_id in brush_ids:
		var taken_vertices: PackedInt32Array = selected_vertices.get(brush_id, PackedInt32Array())
		var taken_edges: Array = selected_edges.get(brush_id, [])
		_pre_op_selection[brush_id] = {
			"vertices": taken_vertices.duplicate(), "edges": taken_edges.duplicate(true)
		}
	var snapshot_ids: Array = brush_ids.duplicate()
	if root and root.get("brush_system"):
		snapshot_ids.append_array(root.brush_system.texture_group_mate_ids(brush_ids))
	for brush_id in snapshot_ids:
		var brush = _find_brush(brush_id)
		if not brush or not brush.get("faces") or not brush.has_method("geometry_state"):
			continue
		_pre_drag_faces[brush_id] = brush.geometry_state()


## Distance from point p to line segment (a, b) in 2D.
static func _point_to_segment_dist_2d(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.0001:
		return p.distance_to(a)
	var t := clampf(ab.dot(p - a) / len_sq, 0.0, 1.0)
	var proj := a + ab * t
	return p.distance_to(proj)


## The key shared corners match on: the weld's cell at a thousandth. It rounds,
## where `int()` truncated and sent 0.9999999 to 999 and 1.0000001 to 1000, so
## after Apply Rotation and Scale one corner could get two keys and a drag moved
## only some of the faces that share it (#1678).
func _vertex_key(v: Vector3) -> String:
	var cell := HFVertexWeld.cell(v, VERTEX_KEY_STEP)
	return "%d,%d,%d" % [cell.x, cell.y, cell.z]


## The grid point nearest `point`, on the grid as it is turned (#1893).
func _grid_point(point: Vector3, step: float) -> Vector3:
	var grid = root.get("grid_system") if root else null
	return grid.grid_point(point, step) if grid else HFGridSystem.nearest_grid_point(point, step)


func _find_brush(brush_id: String) -> Node3D:
	if not root:
		return null
	if (
		root.get("brush_system")
		and root.brush_system
		and root.brush_system.has_method("find_brush_by_id")
	):
		return root.brush_system.find_brush_by_id(brush_id)
	# Fallback: search selection list
	for b in _selection_brushes:
		if b and b.get("brush_id") == brush_id:
			return b
	return null


func _get_selected_brushes() -> Array:
	# Vertex mode operates on whatever brushes are editor-selected.
	# The plugin passes the selection list; fall back to empty.
	if not root:
		return []
	return _selection_brushes


## Set by plugin when selection changes so vertex system knows which brushes to show vertices for.
var _selection_brushes: Array = []


func set_selection(brushes: Array) -> void:
	_selection_brushes = brushes


func _capture_face_snapshots() -> void:
	_capture_face_snapshots_for(selected_vertices.keys())


func _restore_face_snapshots() -> void:
	for brush_id in _pre_drag_faces:
		var brush = _find_brush(brush_id)
		if not brush or not brush.has_method("apply_geometry_state"):
			continue
		brush.apply_geometry_state(_pre_drag_faces[brush_id])


## Connect 2 selected non-adjacent vertices on the same brush face by splitting
## that face along the diagonal/chord between them. Returns modified brush_ids.
func connect_selected_vertices() -> Array:
	if selected_vertices.size() != 1:
		_say(HFTranslationType.t("Select 2 non-adjacent vertices on the same face"))
		return []
	var brush_id: String = str(selected_vertices.keys()[0])
	var sel: PackedInt32Array = selected_vertices[brush_id]
	if sel.size() != 2:
		_say(HFTranslationType.t("Select 2 non-adjacent vertices on the same face"))
		return []
	var brush = _find_brush(brush_id)
	if brush == null or not brush.get("faces"):
		return []
	var verts := get_brush_vertices(brush)
	var idx_a := sel[0]
	var idx_b := sel[1]
	if idx_a < 0 or idx_a >= verts.size() or idx_b < 0 or idx_b >= verts.size() or idx_a == idx_b:
		return []
	var key_a: String = _vertex_key(verts[idx_a])
	var key_b: String = _vertex_key(verts[idx_b])

	var new_faces: Array = []
	var split_count := 0
	for face in brush.faces:
		if face == null or face.displacement != null or face.local_verts.size() < 4:
			new_faces.append(face)
			continue
		var fverts: PackedVector3Array = face.local_verts
		var n := fverts.size()
		var ia := -1
		var ib := -1
		for i in range(n):
			var k: String = _vertex_key(fverts[i])
			if k == key_a and ia == -1:
				ia = i
			elif k == key_b and ib == -1:
				ib = i
		if ia == -1 or ib == -1 or ia == ib or ((ia + 1) % n == ib) or ((ib + 1) % n == ia):
			new_faces.append(face)
			continue
		if split_count == 0:
			_capture_face_snapshots_for([brush_id])
		face.ensure_geometry()
		var orig_normal: Vector3 = face.normal
		var lo := mini(ia, ib)
		var hi := maxi(ia, ib)
		var has_uv: bool = bool(face.has_uv_layout())
		var orig_uvs: PackedVector2Array = face.custom_uvs if has_uv else PackedVector2Array()

		var poly1 := PackedVector3Array()
		var uvs1 := PackedVector2Array()
		for i in range(lo, hi + 1):
			poly1.append(fverts[i])
			if has_uv:
				uvs1.append(orig_uvs[i])

		var poly2 := PackedVector3Array()
		var uvs2 := PackedVector2Array()
		for i in range(hi, n):
			poly2.append(fverts[i])
			if has_uv:
				uvs2.append(orig_uvs[i])
		for i in range(0, lo + 1):
			poly2.append(fverts[i])
			if has_uv:
				uvs2.append(orig_uvs[i])

		var tmpl: Dictionary = face.to_dict()
		for pair in [[poly1, uvs1], [poly2, uvs2]]:
			var pv: PackedVector3Array = pair[0]
			var puv: PackedVector2Array = pair[1]
			var nf: FaceData = FaceData.from_dict(tmpl)
			nf.local_verts = pv
			nf.custom_uvs = puv
			nf.ensure_geometry()
			if orig_normal.length_squared() > 0.0001 and nf.normal.dot(orig_normal) < 0.0:
				pv.reverse()
				if not puv.is_empty():
					puv.reverse()
				nf.local_verts = pv
				nf.custom_uvs = puv
				nf.ensure_geometry()
			new_faces.append(nf)
		split_count += 1

	if split_count == 0:
		if _flip_adjacent_triangle_diagonal(brush, brush_id, verts, key_a, key_b):
			return [brush_id]
		_say(HFTranslationType.t("Select 2 vertices on the same face or adjacent triangles (Shift+J to force slice brush)"))
		return []

	brush.faces.clear()
	for f in new_faces:
		brush.faces.append(f)
	_commit_geometry(brush)
	_renumber_selection(brush_id, verts)
	if root:
		root.tag_brush_dirty(brush_id)
	return [brush_id]


## Plan A: When two selected vertices sit on opposite corners of two adjacent
## triangular faces sharing an edge, flip the shared diagonal to connect them.
func _flip_adjacent_triangle_diagonal(
	brush: Node3D, brush_id: String, verts: PackedVector3Array, key_a: String, key_b: String
) -> bool:
	var tri_a_idx := -1
	var tri_b_idx := -1
	var shared_keys: Array[String] = []
	var shared_pts: Array[Vector3] = []
	var pt_a := Vector3.ZERO
	var pt_b := Vector3.ZERO

	for i in range(brush.faces.size()):
		var fa = brush.faces[i]
		if fa == null or fa.displacement != null or fa.local_verts.size() != 3:
			continue
		var ka: Array[String] = []
		for v in fa.local_verts:
			ka.append(_vertex_key(v))
		if not (ka.has(key_a) and not ka.has(key_b)):
			continue
		for j in range(brush.faces.size()):
			if i == j:
				continue
			var fb = brush.faces[j]
			if fb == null or fb.displacement != null or fb.local_verts.size() != 3:
				continue
			var kb: Array[String] = []
			for v in fb.local_verts:
				kb.append(_vertex_key(v))
			if not (kb.has(key_b) and not kb.has(key_a)):
				continue
			var common_k: Array[String] = []
			var common_p: Array[Vector3] = []
			var pa := Vector3.ZERO
			var pb := Vector3.ZERO
			for vi in range(3):
				var vk := ka[vi]
				if vk == key_a:
					pa = fa.local_verts[vi]
				elif kb.has(vk):
					common_k.append(vk)
					common_p.append(fa.local_verts[vi])
			for vj in range(3):
				if kb[vj] == key_b:
					pb = fb.local_verts[vj]
			if common_k.size() == 2:
				tri_a_idx = i
				tri_b_idx = j
				shared_keys = common_k
				shared_pts = common_p
				pt_a = pa
				pt_b = pb
				break
		if tri_a_idx != -1:
			break

	if tri_a_idx == -1 or tri_b_idx == -1 or shared_pts.size() != 2:
		return false

	_capture_face_snapshots_for([brush_id])
	var f_a: FaceData = brush.faces[tri_a_idx]
	var f_b: FaceData = brush.faces[tri_b_idx]
	f_a.ensure_geometry()
	f_b.ensure_geometry()
	var avg_n := (f_a.normal + f_b.normal).normalized()
	if avg_n.is_zero_approx():
		avg_n = f_a.normal

	var tmpl_a: Dictionary = f_a.to_dict()
	var tmpl_b: Dictionary = f_b.to_dict()
	var nf1: FaceData = FaceData.from_dict(tmpl_a)
	var p1 := PackedVector3Array([pt_a, shared_pts[0], pt_b])
	nf1.local_verts = p1
	nf1.custom_uvs = PackedVector2Array()
	nf1.ensure_geometry()
	if avg_n.length_squared() > 0.0001 and nf1.normal.dot(avg_n) < 0.0:
		p1.reverse()
		nf1.local_verts = p1
		nf1.ensure_geometry()

	var nf2: FaceData = FaceData.from_dict(tmpl_b)
	var p2 := PackedVector3Array([pt_a, pt_b, shared_pts[1]])
	nf2.local_verts = p2
	nf2.custom_uvs = PackedVector2Array()
	nf2.ensure_geometry()
	if avg_n.length_squared() > 0.0001 and nf2.normal.dot(avg_n) < 0.0:
		p2.reverse()
		nf2.local_verts = p2
		nf2.ensure_geometry()

	var rebuilt: Array = []
	for i in range(brush.faces.size()):
		if i == tri_a_idx:
			rebuilt.append(nf1)
		elif i == tri_b_idx:
			rebuilt.append(nf2)
		else:
			rebuilt.append(brush.faces[i])

	brush.faces.clear()
	for f in rebuilt:
		brush.faces.append(f)
	_commit_geometry(brush)
	_renumber_selection(brush_id, verts)
	if root:
		root.tag_brush_dirty(brush_id)
	return true


## Plan B: Compute a world-space slicing plane passing through 2 selected vertices
## of one brush for force-splitting the brush into 2 convex solids.
func compute_slice_plane_from_selection(camera: Camera3D = null) -> Dictionary:
	if selected_vertices.size() != 1:
		return {"ok": false}
	var brush_id: String = str(selected_vertices.keys()[0])
	var sel: PackedInt32Array = selected_vertices[brush_id]
	if sel.size() != 2:
		return {"ok": false}
	var brush = _find_brush(brush_id)
	if brush == null or not brush.get("faces"):
		return {"ok": false}
	var verts := get_brush_vertices(brush)
	var idx_a := sel[0]
	var idx_b := sel[1]
	if idx_a < 0 or idx_a >= verts.size() or idx_b < 0 or idx_b >= verts.size() or idx_a == idx_b:
		return {"ok": false}
	var xf: Transform3D = brush.global_transform if brush.is_inside_tree() else brush.transform
	var wa: Vector3 = xf * verts[idx_a]
	var wb: Vector3 = xf * verts[idx_b]
	var edge := wb - wa
	if edge.length_squared() < 0.00001:
		return {"ok": false}
	edge = edge.normalized()

	var aux := Vector3.ZERO
	if camera != null:
		aux = -camera.global_transform.basis.z.normalized()
	if aux.is_zero_approx() or absf(aux.dot(edge)) > 0.96:
		var ka := _vertex_key(verts[idx_a])
		var kb := _vertex_key(verts[idx_b])
		var sum_n := Vector3.ZERO
		for f in brush.faces:
			if f == null:
				continue
			for v in f.local_verts:
				var k := _vertex_key(v)
				if k == ka or k == kb:
					f.ensure_geometry()
					sum_n += xf.basis * f.normal
					break
		if sum_n.length_squared() > 0.0001:
			aux = sum_n.normalized()
	if aux.is_zero_approx() or absf(aux.dot(edge)) > 0.96:
		aux = Vector3.UP if absf(edge.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT

	var plane_normal := edge.cross(aux).normalized()
	if plane_normal.is_zero_approx():
		return {"ok": false}
	return {"ok": true, "brush_id": brush_id, "plane": Plane(plane_normal, wa)}
