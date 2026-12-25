@tool
extends RefCounted
class_name HFExtrudeTool

## Extrude tool for selecting a brush face and extruding upward or downward.
## Click a face to begin, drag mouse vertically to set extrude height, release to commit.

# Preloaded under their global names so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const DraftBrush = preload("brush_instance.gd")
const FaceData = preload("face_data.gd")
@warning_ignore_restore("shadowed_global_identifier")
const HFOverlayColors = preload("hf_overlay_colors.gd")
const HFFacePush = preload("hf_face_push.gd")
const HFUndoHelperType = preload("undo_helper.gd")
const HFVertexSystemType = preload("systems/hf_vertex_system.gd")

enum Direction { UP = 1, DOWN = -1 }

var root: Node3D

# Active extrude state
var active := false
var direction: int = Direction.UP
var source_brush: DraftBrush = null
var source_face_idx: int = -1
var source_face_center: Vector3 = Vector3.ZERO
var source_face_normal: Vector3 = Vector3.UP
var source_face_size: Vector3 = Vector3.ONE

var _start_mouse_y: float = 0.0
var _start_mouse_pos: Vector2 = Vector2.ZERO
var _start_axis_t: float = NAN
var _current_height: float = 0.0
var _preview_brush: DraftBrush = null
var _preview_container: Node3D = null
var _snap: float = 1.0
var _source_wall_thickness: float = 1.0

const HEIGHT_SENSITIVITY := 0.02  # world units per screen pixel
const MAX_EXTRUDE_HEIGHT := 256.0
const MIN_EXTRUDE_HEIGHT := -64.0
const ZERO_DEADZONE := 0.05
## A face whose normal is this close to one of its brush's axes is square to it.
const SQUARE_FACE := 0.9999
## Two edges that turn by less than this, the sine of the angle between them, are
## one straight edge; two that meet this far off a right angle are not square.
const STRAIGHT := 0.0001

## Moving the face itself rather than stamping a brush off it (#1712): Shift
## held at the press. The face moves along its normal, and so does the face in
## its plane of every other selected brush, and the brushes are rebuilt as the
## drag goes. `push_note` says why a drag stopped short.
var pushing := false
var modal_active := false
var push_note := ""
## Each brush the push moves, `{brush, face_idx, state}`, with the state it was
## in at the press, which every step is worked out from again.
var _push_targets: Array = []
var _push_corners := PackedVector3Array()
var _push_distance := 0.0
var push_axis_lock: int = 0  # 0 = face normal (default), 1..6 = HFVertexSystem.DragAxisLock
var _push_multi_corners: Dictionary = {}  # {brush_id: PackedVector3Array}
var _push_world_delta: Vector3 = Vector3.ZERO
## The level as it stood at the press, for the undo step the release makes.
var _push_before: Dictionary = {}
## What the last push that ended did, `{ids, moved, before}`, for the release to
## record as one undo step. Taken once with `take_finished_push()`.
var _finished_push: Dictionary = {}


func _init(level_root: Node3D) -> void:
	root = level_root


func begin_extrude(camera: Camera3D, mouse_pos: Vector2, extrude_direction: int) -> bool:
	if not camera or not root:
		return false

	# Use LevelRoot's canonical visible-face picker so a hidden visgroup can
	# never start an extrusion through geometry the user cannot see.
	var hit: Dictionary = root.pick_face(camera, mouse_pos)
	if hit.is_empty():
		return false
	var picked := hit.get("brush", null) as DraftBrush
	if not begin_on_face(picked, int(hit.get("face_idx", -1)), extrude_direction):
		return false
	_start_mouse_y = mouse_pos.y
	_start_mouse_pos = mouse_pos
	_start_axis_t = _ray_axis_t(camera, mouse_pos, source_face_center, source_face_normal)
	return true


func begin_on_face_from_cursor(
	brush: DraftBrush, face_idx: int, camera: Camera3D, mouse_pos: Vector2
) -> bool:
	if not begin_on_face(brush, face_idx, Direction.UP):
		return false
	modal_active = true
	_start_mouse_y = mouse_pos.y
	_start_mouse_pos = mouse_pos
	_start_axis_t = _ray_axis_t(camera, mouse_pos, source_face_center, source_face_normal)
	return true


func begin_push_on_face(
	brush: DraftBrush,
	face_idx: int,
	camera: Camera3D,
	mouse_pos: Vector2,
	selected: Array = []
) -> bool:
	if not root or brush == null or face_idx < 0 or face_idx >= brush.faces.size():
		return false
	var face: FaceData = brush.faces[face_idx]
	if face == null:
		return false
	direction = Direction.UP
	_snap = root.grid_snap if root.grid_snap > 0.0 else 1.0
	source_brush = brush
	source_face_idx = face_idx
	face.ensure_geometry()
	source_face_normal = face.normal_through(brush.global_transform.basis)
	source_face_center = face_center(brush, face)
	_push_corners = HFFacePush.world_corners(brush, face_idx)
	_push_targets = [{"brush": brush, "face_idx": face_idx, "state": HFFacePush.state_of(brush)}]
	var seen_brushes: Dictionary = {str(brush.brush_id): true}
	if selected.has(brush):
		for pair in HFFacePush.coplanar_faces(brush, face_idx, selected):
			var pb: DraftBrush = pair[0]
			_push_targets.append(
				{"brush": pb, "face_idx": pair[1], "state": HFFacePush.state_of(pb)}
			)
			seen_brushes[str(pb.brush_id)] = true
	push_axis_lock = 0
	_push_world_delta = Vector3.ZERO
	_push_multi_corners = {}
	var face_sel = root.get("face_selection")
	var center_sum := Vector3.ZERO
	var center_count := 0
	if face_sel is Dictionary and not (face_sel as Dictionary).is_empty():
		for key in face_sel:
			var fb = root.find_brush_by_id(str(key)) if root.has_method("find_brush_by_id") else null
			if fb == null and root.has_method("_find_brush_by_key"):
				fb = root.call("_find_brush_by_key", str(key))
			if not (fb is DraftBrush) or fb.brush_id == "":
				continue
			var picked_arr: PackedVector3Array = _push_multi_corners.get(fb.brush_id, PackedVector3Array())
			var indices = face_sel[key]
			if not (indices is Array):
				continue
			for raw_fi in indices:
				var fidx := int(raw_fi)
				if fidx < 0 or fidx >= fb.faces.size() or fb.faces[fidx] == null:
					continue
				fb.faces[fidx].ensure_geometry()
				picked_arr.append_array(fb.faces[fidx].local_verts)
				center_sum += face_center(fb, fb.faces[fidx])
				center_count += 1
				if not seen_brushes.has(str(fb.brush_id)):
					_push_targets.append(
						{"brush": fb, "face_idx": fidx, "state": HFFacePush.state_of(fb)}
					)
					seen_brushes[str(fb.brush_id)] = true
			if not picked_arr.is_empty():
				_push_multi_corners[fb.brush_id] = picked_arr
	if _push_multi_corners.is_empty():
		for target in _push_targets:
			var tb: DraftBrush = target["brush"]
			var tfi := int(target["face_idx"])
			if tb != null and tfi >= 0 and tfi < tb.faces.size() and tb.faces[tfi] != null:
				var arr: PackedVector3Array = _push_multi_corners.get(tb.brush_id, PackedVector3Array())
				arr.append_array(tb.faces[tfi].local_verts)
				_push_multi_corners[tb.brush_id] = arr
	if center_count > 1:
		source_face_center = center_sum / float(center_count)
	_push_before = HFUndoHelperType.capture_scope_or_state(root, push_brush_ids())
	_start_mouse_y = mouse_pos.y
	_start_mouse_pos = mouse_pos
	_start_axis_t = _ray_axis_t(camera, mouse_pos, source_face_center, source_face_normal)
	_push_distance = 0.0
	_current_height = 0.0
	push_note = ""
	pushing = true
	modal_active = true
	active = true
	return true


## Start an extrusion on a face named outright: what `begin_extrude()` does once
## it has picked one with the pointer.
func begin_on_face(brush: DraftBrush, face_idx: int, extrude_direction: int) -> bool:
	if not root or brush == null or face_idx < 0 or face_idx >= brush.faces.size():
		return false
	var face: FaceData = brush.faces[face_idx]
	if not face:
		return false

	direction = extrude_direction
	_snap = root.grid_snap if root.grid_snap > 0.0 else 1.0
	source_brush = brush
	source_face_idx = face_idx

	# Compute face center and normal in world space
	face.ensure_geometry()
	source_face_normal = face.normal_through(brush.global_transform.basis)
	source_face_center = face_center(brush, face)
	source_face_size = face_extents(face)
	_source_wall_thickness = measure_wall_thickness(brush, source_face_center, source_face_normal)

	_current_height = 0.0
	active = true
	_update_preview(0.0)
	return true


static func measure_wall_thickness(
	brush: DraftBrush, origin_world: Vector3, outward_normal_world: Vector3
) -> float:
	if brush == null or outward_normal_world.length_squared() < 1e-6:
		return 1.0
	var inward := -outward_normal_world.normalized()
	var xf := brush.global_transform
	var max_d := 0.0
	for f in brush.faces:
		if f == null:
			continue
		for v in f.local_verts:
			var d := (xf * v - origin_world).dot(inward)
			if d > max_d:
				max_d = d
	return maxf(0.1, max_d)


## Start moving a face of any brush along its normal (#1712), as a Shift drag
## does. `selected` is what is selected: when the picked brush is in it, every
## other selected brush with a face in the same plane moves with it.
func begin_push(
	camera: Camera3D, mouse_pos: Vector2, extrude_direction: int, selected: Array = []
) -> bool:
	if not camera or not root:
		return false
	var hit: Dictionary = root.pick_face(camera, mouse_pos)
	if hit.is_empty():
		return false
	var picked := hit.get("brush", null) as DraftBrush
	var face_idx := int(hit.get("face_idx", -1))
	if picked == null or face_idx < 0 or face_idx >= picked.faces.size():
		return false
	var face: FaceData = picked.faces[face_idx]
	if face == null:
		return false
	direction = extrude_direction
	_snap = root.grid_snap if root.grid_snap > 0.0 else 1.0
	source_brush = picked
	source_face_idx = face_idx
	face.ensure_geometry()
	source_face_normal = face.normal_through(picked.global_transform.basis)
	source_face_center = face_center(picked, face)
	_push_corners = HFFacePush.world_corners(picked, face_idx)
	_push_targets = [{"brush": picked, "face_idx": face_idx, "state": HFFacePush.state_of(picked)}]
	if selected.has(picked):
		for pair in HFFacePush.coplanar_faces(picked, face_idx, selected):
			_push_targets.append(
				{"brush": pair[0], "face_idx": pair[1], "state": HFFacePush.state_of(pair[0])}
			)
	_push_before = HFUndoHelperType.capture_scope_or_state(root, push_brush_ids())
	_start_mouse_y = mouse_pos.y
	_start_mouse_pos = mouse_pos
	_start_axis_t = _ray_axis_t(camera, mouse_pos, source_face_center, source_face_normal)
	_push_distance = 0.0
	_current_height = 0.0
	push_note = ""
	pushing = true
	active = true
	return true


## The brushes the push in progress moves, by id.
func push_brush_ids() -> Array:
	var out: Array = []
	for target in _push_targets:
		if is_instance_valid(target["brush"]):
			out.append(str(target["brush"].brush_id))
	return out


## What the last push that ended did, once: `{ids, moved, before}`, or `{}`.
func take_finished_push() -> Dictionary:
	var finished := _finished_push
	_finished_push = {}
	return finished


## Move every face the push holds `distance` out from where it was at the press,
## or as far towards it as every one of their brushes allows.
func _push_to(distance: float) -> void:
	var allowed := distance
	var reason := ""
	for target in _push_targets:
		HFFacePush.restore(target["brush"], target["state"])
	for target in _push_targets:
		var holds := HFFacePush.farthest(target["brush"], target["face_idx"], allowed)
		if absf(holds) < absf(allowed):
			reason = str(HFFacePush.pushed(target["brush"], target["face_idx"], allowed)["reason"])
			allowed = holds
	for target in _push_targets:
		var brush: DraftBrush = target["brush"]
		if allowed != 0.0:
			HFFacePush.apply(brush, HFFacePush.pushed(brush, target["face_idx"], allowed))
		if root.has_method("tag_brush_dirty"):
			root.tag_brush_dirty(str(brush.brush_id))
	_push_distance = allowed
	push_note = "Stopped: %s" % reason if reason != "" else ""


func toggle_push_axis_lock(lock: int, camera: Camera3D, mouse_pos: Vector2) -> int:
	if not active or not pushing:
		return 0
	push_axis_lock = 0 if push_axis_lock == lock else lock
	update_extrude(camera, mouse_pos)
	return push_axis_lock


func get_push_world_delta() -> Vector3:
	return _push_world_delta


func _push_world_to(world_delta: Vector3) -> void:
	for target in _push_targets:
		HFFacePush.restore(target["brush"], target["state"])
	if world_delta.is_zero_approx():
		_push_world_delta = Vector3.ZERO
		_push_distance = 0.0
		push_note = ""
		for target in _push_targets:
			var b0: DraftBrush = target["brush"]
			if is_instance_valid(b0) and root.has_method("tag_brush_dirty"):
				root.tag_brush_dirty(str(b0.brush_id))
		return
	var vs = root.get("vertex_system") if root else null
	if vs == null or not vs.has_method("apply_corners_offset_preview"):
		return
	var res: Dictionary = vs.apply_corners_offset_preview(_push_multi_corners, world_delta)
	if bool(res.get("ok", false)):
		_push_world_delta = world_delta
		_push_distance = world_delta.length()
		push_note = ""
		for target in _push_targets:
			var b1: DraftBrush = target["brush"]
			if is_instance_valid(b1) and root.has_method("tag_brush_dirty"):
				root.tag_brush_dirty(str(b1.brush_id))
	else:
		for target in _push_targets:
			HFFacePush.restore(target["brush"], target["state"])
			var b2: DraftBrush = target["brush"]
			if is_instance_valid(b2) and root.has_method("tag_brush_dirty"):
				root.tag_brush_dirty(str(b2.brush_id))
		_push_world_delta = Vector3.ZERO
		_push_distance = 0.0
		push_note = "Stopped: %s" % str(res.get("reason", "invalid"))


func update_extrude(camera: Camera3D, mouse_pos: Vector2) -> void:
	if not active:
		return
	if not is_instance_valid(source_brush):
		cancel_extrude()
		return
	if pushing and push_axis_lock != 0:
		var proj := HFVertexSystemType.screen_to_world_drag_delta(
			camera, _start_mouse_pos, mouse_pos, source_face_center, push_axis_lock
		)
		if bool(proj.get("valid", false)):
			var delta: Vector3 = proj.get("delta", Vector3.ZERO)
			var step: float = root.drag_grid_step() if root.has_method("drag_grid_step") else _snap
			if step > 0.0:
				var grid = root.get("grid_system")
				delta = grid.grid_offset(delta, step) if grid else delta.snapped(Vector3.ONE * step)
			var lock_axis := HFVertexSystemType._axis_lock_vector(push_axis_lock)
			var plane_n := HFVertexSystemType._plane_lock_normal(push_axis_lock)
			if lock_axis != Vector3.ZERO:
				delta = lock_axis * delta.dot(lock_axis)
			elif plane_n != Vector3.ZERO:
				delta -= plane_n * delta.dot(plane_n)
			_push_world_to(delta)
		return
	var raw_height := (_start_mouse_y - mouse_pos.y) * HEIGHT_SENSITIVITY * _snap
	var used_axis_ray := false
	if camera != null and not is_nan(_start_axis_t):
		var cur_t := _ray_axis_t(camera, mouse_pos, source_face_center, source_face_normal)
		if not is_nan(cur_t):
			raw_height = (cur_t - _start_axis_t) * float(direction)
			used_axis_ray = true
	if not used_axis_ray and camera != null:
		var p0 := camera.unproject_position(source_face_center)
		var p1 := camera.unproject_position(source_face_center + source_face_normal * float(direction))
		var screen_dir := p1 - p0
		if screen_dir.length() >= 4.0:
			raw_height = (mouse_pos - _start_mouse_pos).dot(screen_dir.normalized()) * HEIGHT_SENSITIVITY * _snap
		elif direction == Direction.DOWN:
			raw_height = -raw_height
	elif not used_axis_ray and direction == Direction.DOWN:
		raw_height = -raw_height
	if pushing:
		_push_to(HFFacePush.snapped_distance(raw_height, _push_corners, source_face_normal, _snap))
		return
	var clamped := clampf(raw_height, MIN_EXTRUDE_HEIGHT, MAX_EXTRUDE_HEIGHT)
	_current_height = 0.0 if absf(clamped) < ZERO_DEADZONE else _snap_value(clamped)
	_update_preview(_current_height)


static func _ray_axis_t(
	camera: Camera3D, mouse_pos: Vector2, origin: Vector3, axis_dir: Vector3
) -> float:
	if camera == null or axis_dir.length_squared() < 0.0001:
		return NAN
	var a := axis_dir.normalized()
	var ro := camera.project_ray_origin(mouse_pos)
	var rd := camera.project_ray_normal(mouse_pos).normalized()
	var b := a.dot(rd)
	var denom := 1.0 - b * b
	if denom <= 0.005:
		return NAN
	var w0 := origin - ro
	return (b * rd.dot(w0) - a.dot(w0)) / denom


## Set the depth outright, as a number typed into the HUD does. It is taken as
## it is rather than rounded to the grid, which is what typing it is for, and the
## ghost moves to it at once. `end_extrude_info()` then builds this depth.
func set_height(height: float) -> void:
	if not active:
		return
	if not is_instance_valid(source_brush):
		cancel_extrude()
		return
	if pushing:
		if push_axis_lock in [HFVertexSystemType.DragAxisLock.X, HFVertexSystemType.DragAxisLock.Y, HFVertexSystemType.DragAxisLock.Z]:
			var axis_vec := HFVertexSystemType._axis_lock_vector(push_axis_lock)
			_push_world_to(axis_vec * height)
			return
		_push_to(height if direction == Direction.UP else -height)
		return
	_current_height = 0.0 if absf(height) < ZERO_DEADZONE else clampf(height, MIN_EXTRUDE_HEIGHT, MAX_EXTRUDE_HEIGHT)
	_update_preview(_current_height)


func end_extrude_info() -> Dictionary:
	if pushing:
		_finished_push = {
			"ids": push_brush_ids(),
			"moved": active and (not is_zero_approx(_push_distance) or not _push_world_delta.is_zero_approx()),
			"before": _push_before,
		}
		_end_push()
		return {}
	if not active or absf(_current_height) < ZERO_DEADZONE:
		cancel_extrude()
		return {}
	if not is_instance_valid(source_brush):
		cancel_extrude()
		return {}

	var info := _build_brush_info(_current_height)
	_teardown_preview()
	active = false
	modal_active = false
	return info


## How far the extrusion in progress reaches out of its face, 0 with none.
func get_height() -> float:
	if pushing:
		return _push_distance if active else 0.0
	return _current_height if active else 0.0


func cancel_extrude() -> void:
	if pushing:
		for target in _push_targets:
			HFFacePush.restore(target["brush"], target["state"])
			if is_instance_valid(target["brush"]) and root.has_method("tag_brush_dirty"):
				root.tag_brush_dirty(str(target["brush"].brush_id))
		_end_push()
	_teardown_preview()
	active = false
	modal_active = false
	_current_height = 0.0
	source_brush = null
	source_face_idx = -1


func _end_push() -> void:
	pushing = false
	modal_active = false
	active = false
	push_axis_lock = 0
	_push_multi_corners = {}
	_push_world_delta = Vector3.ZERO
	_push_targets = []
	_push_before = {}
	_push_distance = 0.0
	push_note = ""
	source_brush = null
	source_face_idx = -1


# ---------------------------------------------------------------------------
# Preview
# ---------------------------------------------------------------------------


func _update_preview(height: float) -> void:
	_clear_preview()
	if absf(height) < ZERO_DEADZONE:
		return
	if not is_instance_valid(source_brush) or not is_instance_valid(root):
		active = false
		return

	var is_recess := height < 0.0
	var through_wall := is_recess and absf(height) >= _source_wall_thickness - 0.02
	var made := (
		_recess_shape(source_brush, _source_face(), direction, absf(height), _source_wall_thickness if through_wall else 0.0)
		if is_recess
		else _source_shape(height)
	)
	if made.is_empty():
		return

	_preview_brush = DraftBrush.new()
	_preview_brush.name = "_ExtrudePreview"
	_preview_brush.shape = made["shape"]
	_preview_brush.operation = CSGShape3D.OPERATION_SUBTRACTION if is_recess else CSGShape3D.OPERATION_UNION
	_preview_brush.size = made["size"]

	# See-through, in the colour the face under the cursor was hovered in (or red-orange for inward cut).
	var mat := StandardMaterial3D.new()
	if through_wall:
		mat.albedo_color = Color(0.95, 0.22, 0.22, 0.56)
	elif is_recess:
		mat.albedo_color = Color(0.95, 0.38, 0.16, 0.48)
	else:
		mat.albedo_color = HFOverlayColors.get_color(
			HFOverlayColors.EXTRUDE_UP if direction == Direction.UP else HFOverlayColors.EXTRUDE_DOWN
		)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.6
	# A look for the viewport only, as every brush look is.
	mat.set_meta(DraftBrush.EDITOR_LOOK_META, true)
	_preview_brush.material_override = mat

	# Inherit material from source if available
	if source_brush.material_override:
		_preview_brush.set_meta("source_material", source_brush.material_override)

	var container := _ensure_preview_container()
	if not container:
		_preview_brush.free()
		_preview_brush = null
		return
	# In the tree first. `global_position` and `global_transform` are both
	# tree-relative, and a node that is not in the tree yet answers them with an
	# engine error and an identity transform, which left the ghost at the origin
	# instead of on the face being extruded.
	container.add_child(_preview_brush)
	_preview_brush.global_transform = made["transform"]
	# A prism's faces go on once it is in the tree, as `create_brush_from_info()`
	# puts them on the brush the extrusion ends with.
	if made.has("faces"):
		_preview_brush.apply_serialized_faces(made["faces"])


## The ghost gets a container of its own, the way every other preview in the
## editor does. It used to go into `draft_brushes_node`, which is what
## `_iter_managed_brush_nodes()`, `_iter_pick_nodes()`, `capture_state()` and the
## save all walk: mid-drag the level had a brush in it that nobody made, an
## autosave stored it, and the snap system offered its corners.
func _ensure_preview_container() -> Node3D:
	if is_instance_valid(_preview_container):
		return _preview_container
	if not is_instance_valid(root):
		return null
	_preview_container = Node3D.new()
	_preview_container.name = "ExtrudePreview"
	root.add_child(_preview_container)
	return _preview_container


## The ghost only. The container stays up for the rest of the drag, because this
## runs once per mouse move.
func _clear_preview() -> void:
	if _preview_brush and is_instance_valid(_preview_brush):
		if _preview_brush.get_parent():
			_preview_brush.get_parent().remove_child(_preview_brush)
		_preview_brush.queue_free()
	_preview_brush = null


## The ghost and its container, for the end of the extrusion either way.
func _teardown_preview() -> void:
	_clear_preview()
	if is_instance_valid(_preview_container):
		if _preview_container.get_parent():
			_preview_container.get_parent().remove_child(_preview_container)
		_preview_container.queue_free()
	_preview_container = null


# ---------------------------------------------------------------------------
# Brush info (for undo/redo compatible commit)
# ---------------------------------------------------------------------------


func _build_brush_info(height: float) -> Dictionary:
	var face := _source_face()
	if face == null:
		return {}
	return extrude_info(source_brush, face, direction, height, _next_brush_id())


## The face being extruded, or null once it is gone.
func _source_face() -> FaceData:
	if not is_instance_valid(source_brush):
		return null
	if source_face_idx < 0 or source_face_idx >= source_brush.faces.size():
		return null
	return source_brush.faces[source_face_idx]


## The brush this extrusion makes at `height`, as `extrude_shape()` gives it.
func _source_shape(height: float) -> Dictionary:
	var face := _source_face()
	if face == null:
		return {}
	return extrude_shape(source_brush, face, direction, height)


## The brush an extrusion of face `face_index` by `height` makes, without a
## pointer or a drag: what `extrude_shape()` puts on the face, `height` deep along
## its normal, `extrude_direction` (UP or DOWN) choosing which way. The source
## brush is left alone. `LevelRoot.extrude_face_info()` calls this, and the tool's
## own `_build_brush_info()` reaches the same `extrude_info()`, so a drag and a
## call build the same brush. Empty for a face the brush does not have.
static func build_extrude_info(
	brush: DraftBrush, face_index: int, height: float, extrude_direction: int, brush_id: String
) -> Dictionary:
	if brush == null or face_index < 0 or face_index >= brush.faces.size():
		return {}
	var face: FaceData = brush.faces[face_index]
	if face == null:
		return {}
	return extrude_info(brush, face, extrude_direction, height, brush_id)


## The create dictionary for the brush `extrude_shape()` puts on `face`.
static func _recess_shape(
	brush: DraftBrush,
	face: FaceData,
	extrude_direction: int,
	depth: float,
	wall_thickness: float = 0.0
) -> Dictionary:
	if brush == null or face == null or depth <= 0.0:
		return {}
	var front_overhang := 0.02
	var eff_depth := depth
	if wall_thickness > 0.0 and depth >= wall_thickness - 0.02:
		eff_depth = wall_thickness + 0.04
	var total_depth := eff_depth + front_overhang
	var base := extrude_shape(brush, face, -extrude_direction, total_depth)
	if base.is_empty():
		return {}
	var outward := face.normal_through(brush.global_transform.basis) * float(extrude_direction)
	var xf: Transform3D = base["transform"]
	xf.origin += outward * front_overhang
	base["transform"] = xf
	return base


static func extrude_info(
	brush: DraftBrush, face: FaceData, extrude_direction: int, height: float, brush_id: String
) -> Dictionary:
	var is_recess := height < 0.0
	var made: Dictionary
	if is_recess:
		var origin_w := face_center(brush, face)
		var out_n := face.normal_through(brush.global_transform.basis) * float(extrude_direction)
		var wall_t := measure_wall_thickness(brush, origin_w, out_n)
		made = _recess_shape(brush, face, extrude_direction, absf(height), wall_t if absf(height) >= wall_t - 0.02 else 0.0)
	else:
		made = extrude_shape(brush, face, extrude_direction, height)
	if made.is_empty():
		return {}
	var info := made.duplicate()
	info["operation"] = CSGShape3D.OPERATION_SUBTRACTION if is_recess else CSGShape3D.OPERATION_UNION
	info["faces"] = _faces_with_texture_of(made, face)
	if is_recess:
		info["destructive_recess"] = true
		info["recess_source_brush_id"] = str(brush.brush_id)
	if brush_id != "":
		info["brush_id"] = brush_id
	if brush.material_override:
		info["material"] = brush.material_override
	return info


## The faces of the brush `extrude_shape()` made, each with the texture of the
## face it came from, as Hammer and TrenchBroom give an extruded brush (#1135).
## They go in the create dictionary, so a redo, which makes the brush again from
## it, keeps them. A box comes with no faces, so its are the ones a box builds.
static func _faces_with_texture_of(made: Dictionary, source: FaceData) -> Array:
	var faces: Array[FaceData] = []
	if made.has("faces"):
		for entry in made["faces"]:
			faces.append(FaceData.from_dict(entry))
	else:
		for corners in DraftBrush.box_corners(made["size"]):
			var face := FaceData.new()
			face.local_verts = corners
			face.ensure_geometry()
			faces.append(face)
	var out: Array = []
	for face in faces:
		face.copy_texture_from(source)
		out.append(face.to_dict())
	return out


## Ids come from the brush system, the way every other created brush's does.
## This tool used to mint its own from the direction and the millisecond clock,
## which is not unique: two extrusions committed in the same millisecond claimed
## the same id, an id minted in one session collided with one from another
## whenever the tick counts lined up, and `id_counter` never advanced, so the
## counter and the ids in the level drifted apart after every extrusion.
##
## The id is minted here rather than left to `create_brush_from_info()` because
## it has to stay the same across a redo, which calls that function again with
## this same dictionary.
func _next_brush_id() -> String:
	if is_instance_valid(root) and root.get("brush_system"):
		var brush_system = root.brush_system
		if brush_system.has_method("next_brush_id"):
			return str(brush_system.next_brush_id())
	return ""


# ---------------------------------------------------------------------------
# Geometry helpers
# ---------------------------------------------------------------------------


func _compute_face_center(brush: DraftBrush, face: FaceData) -> Vector3:
	return face_center(brush, face)


func _compute_face_extents(face: FaceData) -> Vector3:
	return face_extents(face)


## The brush an extrusion of `face` by `height` makes: its `shape`, `size` and
## world `transform`, and for a prism its `sides` and `faces`. `extrude_direction`
## (UP or DOWN) chooses out of the brush or into it.
##
## A face that is a rectangle gets a box. One square to its brush gets a box
## square to the brush, as wide as the face. Any other, a slope or a round side,
## gets a box turned to lie on it (#1107). A face of any other outline, a round cap
## or a triangle, gets a prism of that outline, the way Hammer and TrenchBroom
## extrude: the rectangle round it hung a cap's box past the rim and put half a
## triangle's over nothing (#1123). Empty for a face with no area.
static func extrude_shape(
	brush: DraftBrush, face: FaceData, extrude_direction: int, height: float
) -> Dictionary:
	face.ensure_geometry()
	var corners := _corners(face)
	if corners.size() < 3:
		return {}
	var xform := brush.global_transform
	var axis := face.normal_through(xform.basis) * float(extrude_direction)
	if not _is_rectangle(corners, xform):
		return _prism_on(brush, face, corners, axis, height)
	if _along_axes(corners):
		var middle := Vector3.ZERO
		for corner in corners:
			middle += corner
		var centre := xform * (middle / 4.0) + axis * (height * 0.5)
		return {
			"shape": DraftBrush.BrushShape.BOX,
			"size": extruded_size(brush, face_extents(face), height, axis),
			"transform": Transform3D(xform.basis, centre),
		}
	return _box_on(brush, face, corners, axis, height)


## The face's corners, in its brush's space: its vertices less any on a straight
## run between two others, as an edge split leaves, and any on top of the one
## before. Fewer than three for a face with no area.
static func _corners(face: FaceData) -> PackedVector3Array:
	var points := PackedVector3Array()
	for v in face.local_verts:
		if points.is_empty() or not points[points.size() - 1].is_equal_approx(v):
			points.append(v)
	if points.size() > 1 and points[0].is_equal_approx(points[points.size() - 1]):
		points.remove_at(points.size() - 1)
	var out := PackedVector3Array()
	var count := points.size()
	for i in count:
		var into := points[i] - points[(i + count - 1) % count]
		var out_of := points[(i + 1) % count] - points[i]
		if into.cross(out_of).length() > STRAIGHT * into.length() * out_of.length():
			out.append(points[i])
	return out


## Whether four corners make a rectangle once the brush is placed by `xform`:
## every corner a right angle in the world.
static func _is_rectangle(corners: PackedVector3Array, xform: Transform3D) -> bool:
	if corners.size() != 4:
		return false
	for i in 4:
		var before: Vector3 = xform * corners[i]
		var at: Vector3 = xform * corners[(i + 1) % 4]
		var after: Vector3 = xform * corners[(i + 2) % 4]
		if absf((at - before).normalized().dot((after - at).normalized())) > STRAIGHT:
			return false
	return true


## Whether every edge runs along one of the brush's own axes.
static func _along_axes(corners: PackedVector3Array) -> bool:
	var count := corners.size()
	for i in count:
		var edge := (corners[(i + 1) % count] - corners[i]).normalized()
		if maxf(absf(edge.x), maxf(absf(edge.y), absf(edge.z))) < SQUARE_FACE:
			return false
	return true


## The brush axis that lies most nearly in a face with this `normal`, laid in it.
## A slope's comes out along its level edge and a round side's upright.
static func _most_in_face(basis: Basis, normal: Vector3) -> Vector3:
	var along := Vector3.ZERO
	var least := INF
	for column in [basis.x, basis.y, basis.z]:
		var unit: Vector3 = column.normalized()
		if absf(unit.dot(normal)) < least:
			least = absf(unit.dot(normal))
			along = unit
	return (along - normal * along.dot(normal)).normalized()


## A box lying on a rectangle that is not square to its brush: its Y along the
## face's normal, and its X along whichever of the rectangle's edges runs most
## nearly with the brush axis that lies most nearly in the face. As wide and as
## long as the rectangle, and not held to a grid step across, which would hang a
## narrow side over its neighbours.
static func _box_on(
	brush: DraftBrush, face: FaceData, corners: PackedVector3Array, axis: Vector3, height: float
) -> Dictionary:
	var xform := brush.global_transform
	var normal := face.normal_through(xform.basis)
	var lean := _most_in_face(xform.basis, normal)
	var along := Vector3.ZERO
	for i in 2:
		var edge := (xform * corners[i + 1] - xform * corners[i]).normalized()
		if absf(edge.dot(lean)) > absf(along.dot(lean)):
			along = edge if edge.dot(lean) >= 0.0 else -edge
	var across := along.cross(normal)
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for v in corners:
		var corner := xform * v
		var at := Vector2(along.dot(corner), across.dot(corner))
		low = low.min(at)
		high = high.max(at)
	var spans := high - low
	var middle := (
		along * ((low.x + high.x) * 0.5)
		+ across * ((low.y + high.y) * 0.5)
		+ normal * normal.dot(xform * corners[0])
	)
	return {
		"shape": DraftBrush.BrushShape.BOX,
		"size": Vector3(spans.x, height, spans.y),
		"transform": Transform3D(Basis(along, normal, across), middle + axis * (height * 0.5)),
	}


## A prism of the face's own outline: the outline on the face, the same outline
## `height` along `axis`, and a side on every edge, a CUSTOM brush as the Polygon
## tool makes. It stands on the face the way `_box_on()` lays a box, its Y along
## the face's normal, and its middle is the middle of its corners.
static func _prism_on(
	brush: DraftBrush, face: FaceData, corners: PackedVector3Array, axis: Vector3, height: float
) -> Dictionary:
	var xform := brush.global_transform
	var normal := face.normal_through(xform.basis)
	var along := _most_in_face(xform.basis, normal)
	var middle := Vector3.ZERO
	for corner in corners:
		middle += xform * corner
	middle /= float(corners.size())
	var offset := axis * height
	var place := Transform3D(Basis(along, normal, along.cross(normal)), middle + offset * 0.5)
	var into_prism := place.affine_inverse()
	var near := PackedVector3Array()
	var far := PackedVector3Array()
	for corner in corners:
		near.append(into_prism * (xform * corner))
		far.append(into_prism * (xform * corner + offset))
	var faces: Array = [_face_out(near), _face_out(far)]
	var count := corners.size()
	for i in count:
		var j := (i + 1) % count
		faces.append(_face_out(PackedVector3Array([near[i], near[j], far[j], far[i]])))
	var bounds := AABB(near[0], Vector3.ZERO)
	for v in near + far:
		bounds = bounds.expand(v)
	return {
		"shape": DraftBrush.BrushShape.CUSTOM,
		"size": bounds.size,
		"sides": count,
		"transform": place,
		"faces": faces,
	}


## A face on these corners, wound to face away from the middle of the prism they
## are on, which is its origin. A face of a solid that faces in bakes inside out.
static func _face_out(corners: PackedVector3Array) -> Dictionary:
	var face := FaceData.new()
	face.local_verts = corners
	face.ensure_geometry()
	var centre := Vector3.ZERO
	for v in corners:
		centre += v
	if face.normal.dot(centre) < 0.0:
		var turned := corners.duplicate()
		turned.reverse()
		face.local_verts = turned
		face.ensure_geometry()
	return face.to_dict()


## A face's middle, in world space: the mean of its vertices.
static func face_center(brush: DraftBrush, face: FaceData) -> Vector3:
	if face.local_verts.is_empty():
		return brush.global_position
	var sum := Vector3.ZERO
	for v in face.local_verts:
		sum += v
	var local_center := sum / float(face.local_verts.size())
	return brush.global_transform * local_center


## A face's local bounding box size.
static func face_extents(face: FaceData) -> Vector3:
	if face.local_verts.size() < 2:
		return Vector3.ONE
	var min_pt := face.local_verts[0]
	var max_pt := face.local_verts[0]
	for v in face.local_verts:
		min_pt.x = minf(min_pt.x, v.x)
		min_pt.y = minf(min_pt.y, v.y)
		min_pt.z = minf(min_pt.z, v.z)
		max_pt.x = maxf(max_pt.x, v.x)
		max_pt.y = maxf(max_pt.y, v.y)
		max_pt.z = maxf(max_pt.z, v.z)
	return max_pt - min_pt


## The box's size: the face's own extents across, and `height` along whichever
## local axis the extrusion runs. The extents used to be held to a grid step each,
## which hung the box on a pillar narrower than the grid over every side of it
## (#1122); a face with no area is refused before this. The box takes the brush's
## basis, scale and all, so that axis is divided by the brush's stretch along it:
## a box scaled three times as tall got a box three times the height asked for,
## half of it inside the brush.
static func extruded_size(
	brush: DraftBrush, face_size: Vector3, height: float, extrude_axis_world: Vector3
) -> Vector3:
	# Transform extrude axis into source brush local space to determine which dimension gets height
	var basis := brush.global_transform.basis
	var local_axis := basis.inverse() * extrude_axis_world
	local_axis = local_axis.normalized()

	# Use source face extents for the two non-extrude dimensions
	var result := face_size

	# Set the extrude dimension to the height
	var abs_axis := Vector3(absf(local_axis.x), absf(local_axis.y), absf(local_axis.z))
	var index := 2
	if abs_axis.x >= abs_axis.y and abs_axis.x >= abs_axis.z:
		index = 0
	elif abs_axis.y >= abs_axis.x and abs_axis.y >= abs_axis.z:
		index = 1
	var stretch := basis[index].length()
	result[index] = height / stretch if stretch > 0.0 else height
	return result


func _snap_value(value: float) -> float:
	if _snap <= 0.0:
		return value
	return snapped(value, _snap)
