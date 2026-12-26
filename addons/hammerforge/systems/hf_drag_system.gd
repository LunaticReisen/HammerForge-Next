@tool
extends RefCounted
class_name HFDragSystem

const HFInputStateType = preload("../input_state.gd")
# Preloaded under their global names so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const PrefabFactory = preload("../prefab_factory.gd")
const DraftBrush = preload("../brush_instance.gd")
const HFOutlineUtil = preload("../hf_outline_util.gd")
@warning_ignore_restore("shadowed_global_identifier")

## What a draw starts on, which the hover preview shows before the click (#1400):
## the grid over empty space, a face level with the grid, a flat face at another
## height, a face that is not flat (the draw still starts flat, at the height it
## was clicked), or with Draw on Face the plane of a face that is not a floor (#1401).
enum StartKind { GRID, LEVEL, RAISED, SLOPED, FACE }

## How near a face's normal has to be to straight up or down for the face to be
## flat. A face of an unturned box is exactly level; this only absorbs rounding.
const FLAT_DOT := 0.9999
## How near a normal has to be to one world axis for the face to snap to the
## world grid. Past this a face is slanted, and snaps along its own axes.
const AXIS_DOT := 0.9999
## How far a start may sit from the grid plane and still be level with it.
const LEVEL_EPSILON := 0.001
const CUT_SURFACE_OFFSET := 0.02

## The shapes whose ground footprint is a circle, so a dragged rectangle has to
## be reduced to one diameter before it can become a brush.
const RADIAL_SHAPES := [
	DraftBrush.BrushShape.CYLINDER,
	DraftBrush.BrushShape.CONE,
	DraftBrush.BrushShape.SPHERE,
	DraftBrush.BrushShape.ELLIPSOID,
	DraftBrush.BrushShape.CAPSULE,
]

var root: Node3D
var input_state: HFInputStateType = HFInputStateType.new()
## The brush the last Draw made, for Repeat (#1407): its `shape`, `size` and
## `operation`, and its `sides` and `material` when it had them. Empty until a
## Draw places one.
var last_drawn: Dictionary = {}
## Whether the draw under way builds in a turned grid's frame rather than a
## face's (#1893), so a Cutout grows from the floor as a plain draw's does.
var _frame_from_grid := false
var _preview_bbox: MeshInstance3D = null
var _preview_bbox_xray: MeshInstance3D = null
var _preview_origin_dot: MeshInstance3D = null


func _init(level_root: Node3D) -> void:
	root = level_root


# ---------------------------------------------------------------------------
# Drag lifecycle
# ---------------------------------------------------------------------------


## With `on_face`, a draw that starts on a face builds on that face's plane
## (#1401): see `face_frame()`. Over empty space it is an ordinary draw.
func begin_drag(
	camera: Camera3D,
	mouse_pos: Vector2,
	operation: int,
	size: Vector3,
	shape: int,
	sides: int = 4,
	on_face: bool = false
) -> bool:
	if not input_state.is_idle():
		return false
	var start := draw_start(camera, mouse_pos, on_face)
	if start.is_empty():
		return false
	var snapped_origin: Vector3 = start["point"]
	var frame: Variant = start.get("frame", null)
	_frame_from_grid = bool(start.get("grid_frame", false))
	if frame is Transform3D:
		# The base is laid out in the face's frame, which starts at this point.
		snapped_origin = Vector3.ZERO
	var step_h: float = root.grid_snap if root.grid_snap > 0.0 else size.y
	var height: float = (
		-step_h
		if (frame is Transform3D and operation == CSGShape3D.OPERATION_SUBTRACTION and not _frame_from_grid)
		else step_h
	)
	input_state.begin_drag(snapped_origin, operation, shape, sides, height, size, mouse_pos, frame)
	var src_brush: Variant = start.get("brush", null)
	input_state.drag_source_brush = src_brush if (src_brush is Node and is_instance_valid(src_brush)) else null
	input_state.drag_cut_through = false
	if operation == CSGShape3D.OPERATION_SUBTRACTION:
		input_state.drag_cut_through_depth = _compute_cut_through_depth(input_state.drag_source_brush, frame, start["point"] as Vector3)
	if root.grid_system:
		var start_kind := int(start.get("kind", StartKind.GRID))
		var start_normal: Vector3 = (
			start.get("normal", Vector3.UP) if start.get("normal") is Vector3 else Vector3.UP
		)
		if frame is Transform3D and absf((frame as Transform3D).basis.y.dot(Vector3.UP)) < FLAT_DOT:
			if root.grid_system.has_method("set_temp_surface_frame"):
				root.grid_system.set_temp_surface_frame(frame as Transform3D)
		elif start_kind != StartKind.GRID and root.grid_system.has_method("set_surface_plane"):
			root.grid_system.set_surface_plane(start_normal, start["point"] as Vector3)
		elif root.grid_system.has_method("clear_temp_surface_frame"):
			root.grid_system.clear_temp_surface_frame()
		if root.grid_system.has_method("set_cursor"):
			root.grid_system.set_cursor(start["point"] as Vector3, true)
	_ensure_preview(shape, operation, size, sides)
	_update_preview(
		snapped_origin,
		snapped_origin,
		height,
		shape,
		size,
		_current_axis_lock(),
		input_state.shift_pressed,
		input_state.alt_pressed
	)
	return true


func update_drag(camera: Camera3D, mouse_pos: Vector2) -> void:
	if not input_state.is_dragging():
		return
	if input_state.is_drag_base() and input_state.drag_on_face:
		_update_face_base(camera, mouse_pos)
		return
	if input_state.is_drag_base():
		var hit = root._raycast(camera, mouse_pos)
		if not hit:
			return
		# A dimension typed into the HUD owns the field it was typed for until the
		# buffer empties. Recomputing it here is what made the number look like it
		# did nothing: it went on screen and the mouse took it straight back.
		var typed_base := input_state.has_numeric_override()
		# `6,` holds the width and lets the mouse set the depth (#1693).
		var partial := typed_base and not (input_state.typed_lock_x and input_state.typed_lock_z)
		if not typed_base or partial:
			var held: Vector3 = input_state.drag_end
			input_state.drag_end = root.grid_system.snap_draw_hit(hit, true)
			input_state.drag_end = _apply_axis_lock(input_state.drag_origin, input_state.drag_end)
			if partial:
				input_state.drag_end = _keep_typed_sides(input_state.drag_end, held)
			_update_lock_state(input_state.drag_origin, input_state.drag_end)
		sync_drag_grid_visual()
		_update_preview(
			input_state.drag_origin,
			input_state.drag_end,
			input_state.drag_height,
			input_state.drag_shape,
			input_state.drag_size_default,
			_current_axis_lock(),
			input_state.shift_pressed,
			input_state.alt_pressed
		)
	elif input_state.is_drag_height():
		if not input_state.has_numeric_override() and not (input_state.drag_operation == CSGShape3D.OPERATION_SUBTRACTION and input_state.drag_cut_through):
			input_state.drag_height = _height_from_mouse(
				camera,
				mouse_pos,
				input_state.height_stage_start_mouse,
				input_state.height_stage_start_height
			)
			var snap_sys = root.get("snap_system")
			if snap_sys != null and snap_sys.has_method("evaluate_height_smart_guide"):
				var base_mid := (input_state.drag_origin + input_state.drag_end) * 0.5
				var n_dir := Vector3.UP
				var top_world := Vector3(base_mid.x, input_state.drag_origin.y + input_state.drag_height, base_mid.z)
				if input_state.drag_on_face:
					var dframe := input_state.drag_frame
					n_dir = dframe.basis.y.normalized()
					top_world = dframe * Vector3(base_mid.x, input_state.drag_height, base_mid.z)
				snap_sys.set_smart_guide_context(
					true,
					input_state.drag_frame if input_state.drag_on_face else Transform3D.IDENTITY,
					null,
					_drag_smart_guide_restrict_ids()
				)
				var hsg: Dictionary = snap_sys.evaluate_height_smart_guide(top_world, n_dir, [])
				if not hsg.is_empty() and hsg.get("point") is Vector3:
					input_state.drag_height += ((hsg["point"] as Vector3) - top_world).dot(n_dir)
					if snap_sys.has_method("show_smart_guides_result"):
						snap_sys.show_smart_guides_result(hsg)
				elif snap_sys.has_method("clear_smart_guides"):
					snap_sys.clear_smart_guides()
		sync_drag_grid_visual()
		_update_preview(
			input_state.drag_origin,
			input_state.drag_end,
			input_state.drag_height,
			input_state.drag_shape,
			input_state.drag_size_default,
			_current_axis_lock(),
			input_state.shift_pressed,
			input_state.alt_pressed
		)


func end_drag_info(_camera: Camera3D, mouse_pos: Vector2, size_default: Vector3) -> Dictionary:
	if not input_state.is_dragging():
		return {"handled": false}
	if input_state.is_drag_base():
		var px_dist := mouse_pos.distance_to(input_state.drag_press_mouse)
		var base_ext := maxf(
			absf(input_state.drag_end.x - input_state.drag_origin.x),
			absf(input_state.drag_end.z - input_state.drag_origin.z)
		)
		var min_ext := maxf(0.1, root.grid_snap * 0.5)
		if not input_state.drag_base_click_mode and px_dist < 6.0 and base_ext < min_ext:
			input_state.drag_base_click_mode = true
			return {"handled": true, "placed": false}
		var locked_info := _lock_current_base(size_default)
		if input_state.drag_shape in [DraftBrush.BrushShape.SPHERE, DraftBrush.BrushShape.ELLIPSOID]:
			var diam := maxf(0.1, maxf(locked_info.size.x, locked_info.size.z))
			input_state.drag_height = diam if input_state.drag_height >= 0.0 else -diam
		input_state.advance_to_height(mouse_pos, false)
		sync_drag_grid_visual()
		_update_preview(
			input_state.drag_origin,
			input_state.drag_end,
			input_state.drag_height,
			input_state.drag_shape,
			size_default,
			_current_axis_lock(),
			input_state.shift_pressed,
			input_state.alt_pressed
		)
		return {"handled": true, "placed": false}
	var info = _build_brush_info(
		input_state.drag_origin,
		input_state.drag_end,
		input_state.drag_height,
		input_state.drag_shape,
		size_default,
		input_state.drag_operation,
		input_state.shift_pressed,
		input_state.alt_pressed
	)
	# A draw on a wall or a slope leaves the drawing plane where it was: a window
	# cut in a wall is no reason for the floor grid to rise to its sill.
	if not input_state.drag_on_face:
		info["draw_origin"] = input_state.drag_origin
	elif input_state.drag_frame.basis.y.dot(Vector3.UP) >= FLAT_DOT:
		info["draw_origin"] = input_state.drag_frame.origin
	last_drawn = _repeatable(info)
	input_state.end_drag()
	if root.grid_system and root.grid_system.has_method("clear_temp_surface_frame"):
		root.grid_system.clear_temp_surface_frame()
	_clear_preview()
	return {"handled": true, "placed": true, "info": info}


## What Repeat keeps of a Draw's info: the brush, not where it went.
static func _repeatable(info: Dictionary) -> Dictionary:
	var kept := {"shape": info["shape"], "size": info["size"], "operation": info["operation"]}
	for key in ["sides", "material"]:
		if info.has(key):
			kept[key] = info[key]
	return kept


## A copy of `brush`, a brush `last_drawn` describes, standing on `base`: centred
## over the point with its bottom on it, as the info `create_brush_from_info()`
## takes, with an id of its own. The grid moves to it, as it does after a Draw.
func repeat_info(brush: Dictionary, base: Vector3) -> Dictionary:
	var size: Vector3 = brush["size"]
	var operation := int(brush["operation"])
	var place := repeat_frame(size, base)
	var info := {
		"shape": brush["shape"],
		"size": size,
		"center": place.origin,
		"operation": operation,
		"pending": operation == CSGShape3D.OPERATION_SUBTRACTION and root.pending_node != null,
		"brush_id": root._next_brush_id(),
		"draw_origin": base,
	}
	if not place.basis.is_equal_approx(Basis.IDENTITY):
		info["transform"] = place
	for key in ["sides", "material"]:
		if brush.has(key):
			info[key] = brush[key]
	return info


## Where a Repeat copy `size` across stands on `base`: centred over it, square to
## the world, or on a turned floor grid turned with it about up, as a draw there
## is (#1923). Centred on a grid point, a copy whose sides are even numbers of
## steps has its corners on the grid's points. The ghost stands here too.
func repeat_frame(size: Vector3, base: Vector3) -> Transform3D:
	var center := base + Vector3(0.0, size.y * 0.5, 0.0)
	var grid = root.get("grid_system")
	if grid == null or not grid.is_turned():
		return Transform3D(Basis.IDENTITY, center)
	return Transform3D(Basis(Vector3.UP, deg_to_rad(float(grid.turn_degrees))), center)


func end_drag(camera: Camera3D, mouse_pos: Vector2, size_default: Vector3) -> bool:
	var result = end_drag_info(camera, mouse_pos, size_default)
	if not result.get("handled", false):
		return false
	if result.get("placed", false):
		root.create_brush_from_info(result.get("info", {}))
	return true


func commit_base_click(camera: Camera3D, mouse_pos: Vector2) -> bool:
	if not (input_state.is_drag_base() and input_state.drag_base_click_mode):
		return false
	update_drag(camera, mouse_pos)
	var locked_info := _lock_current_base(input_state.drag_size_default)
	if input_state.drag_shape in [DraftBrush.BrushShape.SPHERE, DraftBrush.BrushShape.ELLIPSOID]:
		var diam := maxf(0.1, maxf(locked_info.size.x, locked_info.size.z))
		input_state.drag_height = diam if input_state.drag_height >= 0.0 else -diam
	input_state.advance_to_height(mouse_pos, true)
	sync_drag_grid_visual()
	_update_preview(
		input_state.drag_origin,
		input_state.drag_end,
		input_state.drag_height,
		input_state.drag_shape,
		input_state.drag_size_default,
		_current_axis_lock(),
		input_state.shift_pressed,
		input_state.alt_pressed
	)
	return true


func cancel_drag() -> void:
	input_state.cancel()
	if root.get("snap_system") and root.snap_system.has_method("clear_smart_guides"):
		root.snap_system.clear_smart_guides()
	if root.grid_system and root.grid_system.has_method("clear_temp_surface_frame"):
		root.grid_system.clear_temp_surface_frame()
	_clear_preview()


# ---------------------------------------------------------------------------
# Where a draw starts
# ---------------------------------------------------------------------------


## Where a Draw that starts at `mouse_pos` starts, snapped with the grid the held
## keys ask for (#1431). `begin_drag()` starts there and the hover preview shows
## it (#1400), so what the preview promises is what the click does. Repeat stands
## its copies on its `point` too (#1407). Empty where the ray meets nothing.
## `describe_start()` says what it holds.
func draw_start(camera: Camera3D, mouse_pos: Vector2, on_face: bool = false) -> Dictionary:
	var hit = root._raycast(camera, mouse_pos)
	if not hit:
		return {}
	return describe_start(hit, root.grid_system.snap_draw_hit(hit, true), on_face)


## What a draw from `hit` starts on, with `point` where the tool snaps the hit.
## Polygon and Path snap their first point their own way and pass it in, so
## their preview shows where they start too.
##
## - `point`: where the draw starts.
## - `kind`: a `StartKind`.
## - `normal`: the world normal of the face under the cursor, or of the grid
##   plane over empty space.
## - `brush`, `face_idx`: the draft face under the cursor, or null and -1. A
##   physics hit has a normal and no face.
## - `frame`: with `on_face`, the face's frame from `face_frame()`, through the
##   start point. On a turned grid, a flat start's frame turned as the grid is,
##   with `grid_frame` true when no face asked for it (#1893). Absent for a draw
##   that builds flat on the world's grid.
func describe_start(hit: Dictionary, point: Vector3, on_face: bool = false) -> Dictionary:
	var start := {
		"point": point,
		"kind": StartKind.GRID,
		"normal": _grid_normal(),
		"brush": null,
		"face_idx": -1,
	}
	if hit.get(root.CONSTRUCTION_PLANE_HIT, false):
		_turn_with_grid(start)
		return start
	var normal := surface_normal(hit)
	if normal == Vector3.ZERO:
		_turn_with_grid(start)
		return start
	start["normal"] = normal
	if hit.get("brush", null) is DraftBrush:
		start["brush"] = hit["brush"]
		start["face_idx"] = int(hit.get("face_idx", -1))
	var is_side := absf(normal.dot(Vector3.UP)) < FLAT_DOT
	if on_face or is_side:
		var face_point := face_start_point(hit["position"], normal)
		start["point"] = face_point
		start["frame"] = face_frame(normal, face_point)
		if is_side or normal.dot(Vector3.UP) < FLAT_DOT:
			start["kind"] = StartKind.FACE
			return start
	if absf(normal.dot(Vector3.UP)) < FLAT_DOT:
		start["kind"] = StartKind.SLOPED
	elif _on_grid_plane(start["point"]):
		start["kind"] = StartKind.LEVEL
	else:
		start["kind"] = StartKind.RAISED
	if start["kind"] != StartKind.SLOPED:
		_turn_with_grid(start)
	return start


## On a turned floor grid (#1893) a draw that starts flat builds square to it, in
## a frame turned as the grid is through the start point, the way a Draw on Face
## builds in the face's frame. A Draw on Face on a floor turns its frame the
## same way. The world's grid leaves `start` as it was.
func _turn_with_grid(start: Dictionary) -> void:
	var grid = root.get("grid_system")
	if grid == null or not grid.is_turned():
		return
	var turn := Basis(Vector3.UP, deg_to_rad(float(grid.turn_degrees)))
	var frame: Variant = start.get("frame", null)
	if frame is Transform3D:
		start["frame"] = Transform3D(turn * (frame as Transform3D).basis, frame.origin)
		return
	start["frame"] = Transform3D(turn, start["point"])
	start["grid_frame"] = true


## The world normal of the surface `hit` is on: a physics hit's own, or a draft
## face's through its brush's transform. A normal within `AXIS_DOT` of a world
## axis is put exactly on it, so a box drawn on a wall is turned by a whole
## quarter turn and not by a rounding error. Zero for the grid plane.
func surface_normal(hit: Dictionary) -> Vector3:
	var normal := Vector3.ZERO
	var brush = hit.get("brush", null)
	var face_idx := int(hit.get("face_idx", -1))
	if brush is DraftBrush and is_instance_valid(brush):
		if face_idx >= 0 and face_idx < brush.faces.size() and brush.faces[face_idx] != null:
			var face = brush.faces[face_idx]
			face.ensure_geometry()
			normal = face.normal_through(brush.global_basis)
	elif hit.get("normal") is Vector3:
		normal = (hit["normal"] as Vector3).normalized()
	if not normal.is_finite() or normal.is_zero_approx():
		return Vector3.ZERO
	var axis := _world_axis_of(normal)
	if axis >= 0:
		var exact := Vector3.ZERO
		exact[axis] = signf(normal[axis])
		return exact
	return normal


## Where a Draw on Face starts on the face through `position` facing `normal`
## (#1401). On a face along a world axis, the nearest snap point that stays on
## the face's plane: the snap moves the point across the face, never off it. On
## a slanted face the hit itself, which the face's own grid steps count from.
func face_start_point(position: Vector3, normal: Vector3) -> Vector3:
	var axis := _world_axis_of(normal)
	if axis < 0:
		return position
	var point: Vector3 = root._snap_point(position)
	point[axis] = position[axis]
	return point


## The frame a Draw on Face builds in (#1401): local Y is the face's outward
## normal, local X runs level along the face (world X on a floor or a ceiling),
## and local Z is X cross Y. That last makes the basis right handed. A left
## handed one turns every face of the new brush inside out, with nothing to show
## for it until the bake.
static func face_frame(normal: Vector3, origin: Vector3) -> Transform3D:
	var up := normal.normalized()
	var across := Vector3.RIGHT
	if absf(up.dot(Vector3.UP)) < FLAT_DOT:
		across = up.cross(Vector3.UP)
	across = (across - up * up.dot(across)).normalized()
	return Transform3D(Basis(across, up, across.cross(up)), origin)


## The index of the world axis `normal` lies along, or -1 for a slanted one.
static func _world_axis_of(normal: Vector3) -> int:
	for axis in 3:
		if absf(normal[axis]) >= AXIS_DOT:
			return axis
	return -1


func _grid_normal() -> Vector3:
	var normal := Vector3.ZERO
	normal[root.grid_system.effective_grid_axis() - 1] = 1.0
	return normal


## Whether a flat start sits on the grid plane, so the draw starts where it
## would over empty space.
func _on_grid_plane(point: Vector3) -> bool:
	if root.grid_system.effective_grid_axis() != root.AxisLock.Y:
		return false
	return absf(point.y - root.grid_plane_origin.y) < LEVEL_EPSILON


# ---------------------------------------------------------------------------
# Draw on Face (#1401)
# ---------------------------------------------------------------------------


## The base stage of a Draw on Face. The far corner follows the cursor across
## the face's whole plane, past the face's own edges, as a draw on the grid
## follows it past the brush it started on.
func _update_face_base(camera: Camera3D, mouse_pos: Vector2) -> void:
	var typed_base := input_state.has_numeric_override()
	var partial := typed_base and not (input_state.typed_lock_x and input_state.typed_lock_z)
	if not typed_base or partial:
		var corner: Variant = _face_point_under(camera, mouse_pos)
		if corner is Vector3:
			input_state.drag_end = (
				_keep_typed_sides(corner, input_state.drag_end) if partial else corner
			)
	sync_drag_grid_visual()
	_update_preview(
		input_state.drag_origin,
		input_state.drag_end,
		input_state.drag_height,
		input_state.drag_shape,
		input_state.drag_size_default,
		_current_axis_lock(),
		input_state.shift_pressed,
		input_state.alt_pressed
	)


func sync_drag_grid_visual() -> void:
	if not root.grid_system or not input_state.is_dragging():
		return
	if input_state.is_drag_height():
		if root.grid_system.has_method("set_cursor"):
			root.grid_system.set_cursor(Vector3.ZERO, false)
		return
	if root.grid_system.has_method("set_cursor"):
		var focus_pt: Vector3 = (
			(input_state.drag_frame * input_state.drag_end)
			if bool(input_state.drag_on_face)
			else input_state.drag_end
		)
		root.grid_system.set_cursor(focus_pt, true)


## `end` with the sides a typed base holds put back from `held` (#1693).
func _keep_typed_sides(end: Vector3, held: Vector3) -> Vector3:
	if input_state.typed_lock_x:
		end.x = held.x
	if input_state.typed_lock_z:
		end.z = held.z
	return end


## Where the screen ray meets the face's plane, snapped and in the face's frame,
## or null when the ray runs along the plane or away from it.
func _face_point_under(camera: Camera3D, mouse_pos: Vector2) -> Variant:
	if camera == null:
		return null
	var frame := input_state.drag_frame
	var plane := Plane(frame.basis.y, frame.origin)
	var on_plane: Variant = plane.intersects_ray(
		camera.project_ray_origin(mouse_pos), camera.project_ray_normal(mouse_pos)
	)
	if not (on_plane is Vector3):
		return null
	return _snap_on_face(on_plane)


## A point on the face's plane, snapped, in the face's frame. A face along a
## world axis snaps to the world grid as any draw does; a slanted one in grid
## steps along its own axes from where the draw started.
func _snap_on_face(world: Vector3) -> Vector3:
	var frame := input_state.drag_frame
	var axis := _world_axis_of(frame.basis.y)
	var local: Vector3
	if input_state.drag_on_face:
		var snap_ref = root.get("snap_system")
		if snap_ref != null and snap_ref.has_method("set_smart_guide_context"):
			snap_ref.set_smart_guide_context(
				true,
				input_state.drag_frame,
				input_state.drag_frame * input_state.drag_origin,
				_drag_smart_guide_restrict_ids()
			)
	if axis >= 0:
		var on_grid: Vector3 = root._snap_drag_point(world)
		on_grid[axis] = frame.origin[axis]
		local = frame.affine_inverse() * on_grid
	else:
		var snap_sys = root.get("snap_system")
		var sg := {}
		if snap_sys != null and snap_sys.has_method("evaluate_smart_guides"):
			sg = snap_sys.evaluate_smart_guides(world, [], frame, frame * input_state.drag_origin)
		if not sg.is_empty():
			if snap_sys.has_method("show_smart_guides_result"):
				snap_sys.show_smart_guides_result(sg)
			else:
				snap_sys.active_smart_guides = sg.get("guides", [])
			local = frame.affine_inverse() * (sg["point"] as Vector3)
		else:
			if snap_sys != null and snap_sys.has_method("clear_smart_guides"):
				snap_sys.clear_smart_guides()
			local = frame.affine_inverse() * world
			var step: float = root.drag_grid_step()
			if step > 0.0:
				local.x = snappedf(local.x, step)
				local.z = snappedf(local.z, step)
	local.y = 0.0
	return local


## Where a box worked out in the face's frame goes in the world. Negative height
## naturally grows into the face and positive height out of it.
func _face_transform(computed: Dictionary) -> Transform3D:
	var center: Vector3 = computed.center
	var frame := input_state.drag_frame
	return Transform3D(frame.basis, frame * center)


# ---------------------------------------------------------------------------
# Preview management
# ---------------------------------------------------------------------------


func _ensure_preview(shape: int, operation: int, size_default: Vector3, sides: int) -> void:
	var preview_shape: int = DraftBrush.BrushShape.ELLIPSOID if shape == DraftBrush.BrushShape.SPHERE else shape
	if root.preview_brush:
		var needs_replace = root.preview_brush.shape != preview_shape
		if not needs_replace:
			root.preview_brush.sides = sides
			var want_parent: Node = (
				root.pending_node
				if (operation == CSGShape3D.OPERATION_SUBTRACTION and root.pending_node != null)
				else root.draft_brushes_node
			)
			if want_parent != null and root.preview_brush.get_parent() != want_parent:
				var saved_xf: Transform3D = root.preview_brush.global_transform if root.preview_brush.is_inside_tree() else root.preview_brush.transform
				if root.preview_brush.get_parent() != null:
					root.preview_brush.get_parent().remove_child(root.preview_brush)
				want_parent.add_child(root.preview_brush)
				if root.preview_brush.is_inside_tree():
					root.preview_brush.global_transform = saved_xf
			if operation == CSGShape3D.OPERATION_SUBTRACTION:
				root.preview_brush.operation = CSGShape3D.OPERATION_SUBTRACTION
				root._apply_brush_material(root.preview_brush, root._make_pending_cut_material())
			else:
				root.preview_brush.operation = operation
				root._apply_brush_material(root.preview_brush, root._make_brush_material(operation))
			return
		_clear_preview()
	root.preview_brush = root._create_brush(preview_shape, size_default, operation, sides)
	if not root.preview_brush:
		return
	root.preview_brush.name = "PreviewBrush"
	if operation == CSGShape3D.OPERATION_SUBTRACTION and root.pending_node:
		root.preview_brush.operation = CSGShape3D.OPERATION_SUBTRACTION
		root._apply_brush_material(root.preview_brush, root._make_pending_cut_material())
		root.pending_node.add_child(root.preview_brush)
	else:
		root._apply_brush_material(root.preview_brush, root._make_brush_material(operation))
		if root.draft_brushes_node:
			root.draft_brushes_node.add_child(root.preview_brush)


func _compute_cut_through_depth(brush: Node, frame: Variant, world_origin: Vector3 = Vector3.ZERO) -> float:
	if brush is DraftBrush and is_instance_valid(brush):
		var draft := brush as DraftBrush
		var xform: Transform3D = draft.global_transform if draft.is_inside_tree() else draft.transform
		if frame is Transform3D:
			var inv := (frame as Transform3D).affine_inverse()
			var min_y := 0.0
			var found_vert := false
			if not draft.faces.is_empty():
				for face in draft.faces:
					if face == null:
						continue
					face.ensure_geometry()
					if not face.local_verts.is_empty():
						for v in face.local_verts:
							var world_v: Vector3 = xform * (v as Vector3)
							var local_v: Vector3 = inv * world_v
							min_y = minf(min_y, local_v.y)
							found_vert = true
			if not found_vert:
				var half := draft.size * 0.5
				for sx in [-1.0, 1.0]:
					for sy in [-1.0, 1.0]:
						for sz in [-1.0, 1.0]:
							var corner := Vector3(half.x * sx, half.y * sy, half.z * sz)
							var local_c: Vector3 = inv * (xform * corner)
							min_y = minf(min_y, local_c.y)
			return maxf(0.1, -min_y)
		var min_world_y := world_origin.y
		var found_world := false
		if not draft.faces.is_empty():
			for face in draft.faces:
				if face == null:
					continue
				face.ensure_geometry()
				if not face.local_verts.is_empty():
					for v in face.local_verts:
						var world_v: Vector3 = xform * (v as Vector3)
						min_world_y = minf(min_world_y, world_v.y)
						found_world = true
		if not found_world:
			var half_w := draft.size * 0.5
			for sx in [-1.0, 1.0]:
				for sy in [-1.0, 1.0]:
					for sz in [-1.0, 1.0]:
						var corner_w := Vector3(half_w.x * sx, half_w.y * sy, half_w.z * sz)
						min_world_y = minf(min_world_y, (xform * corner_w).y)
		return maxf(0.1, world_origin.y - min_world_y)
	return maxf(4.0, root.grid_snap * 4.0)


func toggle_drag_cut_through() -> bool:
	if not input_state.is_dragging() or input_state.drag_operation != CSGShape3D.OPERATION_SUBTRACTION:
		return false
	input_state.drag_cut_through = not input_state.drag_cut_through
	if input_state.drag_cut_through:
		if input_state.drag_cut_through_depth <= 0.0:
			var ct_origin: Vector3 = (
				(input_state.drag_frame * input_state.drag_origin)
				if input_state.drag_on_face
				else input_state.drag_origin
			)
			input_state.drag_cut_through_depth = _compute_cut_through_depth(
				input_state.drag_source_brush,
				input_state.drag_frame if input_state.drag_on_face else null,
				ct_origin
			)
		input_state.drag_height = -input_state.drag_cut_through_depth
	else:
		var step_h: float = root.grid_snap if root.grid_snap > 0.0 else input_state.drag_size_default.y
		input_state.drag_height = -step_h if (input_state.drag_on_face and not _frame_from_grid) else step_h
	sync_drag_grid_visual()
	_update_preview(
		input_state.drag_origin,
		input_state.drag_end,
		input_state.drag_height,
		input_state.drag_shape,
		input_state.drag_size_default,
		_current_axis_lock(),
		input_state.shift_pressed,
		input_state.alt_pressed
	)
	return true


func set_drag_operation(new_op: int) -> bool:
	if not input_state.is_dragging() or input_state.drag_operation == new_op:
		return false
	input_state.drag_operation = new_op
	var step_h: float = root.grid_snap if root.grid_snap > 0.0 else input_state.drag_size_default.y
	if new_op != CSGShape3D.OPERATION_SUBTRACTION:
		if input_state.drag_cut_through:
			input_state.drag_cut_through = false
			input_state.drag_height = step_h if input_state.is_drag_base() else absf(input_state.drag_height)
		elif input_state.is_drag_base() and input_state.drag_on_face and not _frame_from_grid:
			input_state.drag_height = absf(input_state.drag_height)
	else:
		if input_state.drag_cut_through_depth <= 0.0:
			var ct_origin_op: Vector3 = (
				(input_state.drag_frame * input_state.drag_origin)
				if input_state.drag_on_face
				else input_state.drag_origin
			)
			input_state.drag_cut_through_depth = _compute_cut_through_depth(
				input_state.drag_source_brush,
				input_state.drag_frame if input_state.drag_on_face else null,
				ct_origin_op
			)
		if input_state.is_drag_base() and input_state.drag_on_face and not _frame_from_grid:
			input_state.drag_height = -absf(input_state.drag_height)
	if root.preview_brush and is_instance_valid(root.preview_brush):
		var want_parent: Node = (
			root.pending_node
			if (new_op == CSGShape3D.OPERATION_SUBTRACTION and root.pending_node != null)
			else root.draft_brushes_node
		)
		if want_parent != null and root.preview_brush.get_parent() != want_parent:
			var saved_xf: Transform3D = root.preview_brush.global_transform if root.preview_brush.is_inside_tree() else root.preview_brush.transform
			if root.preview_brush.get_parent() != null:
				root.preview_brush.get_parent().remove_child(root.preview_brush)
			want_parent.add_child(root.preview_brush)
			if root.preview_brush.is_inside_tree():
				root.preview_brush.global_transform = saved_xf
		root.preview_brush.operation = new_op
		if new_op == CSGShape3D.OPERATION_SUBTRACTION:
			root._apply_brush_material(root.preview_brush, root._make_pending_cut_material())
		else:
			root._apply_brush_material(root.preview_brush, root._make_brush_material(new_op))
	var snap_sys = root.get("snap_system") if root != null else null
	if snap_sys != null and "smart_guide_restrict_brush_ids" in snap_sys:
		snap_sys.smart_guide_restrict_brush_ids = _drag_smart_guide_restrict_ids()
	sync_drag_grid_visual()
	_update_preview(
		input_state.drag_origin,
		input_state.drag_end,
		input_state.drag_height,
		input_state.drag_shape,
		input_state.drag_size_default,
		_current_axis_lock(),
		input_state.shift_pressed,
		input_state.alt_pressed
	)
	return true


func _update_preview(
	origin: Vector3,
	current: Vector3,
	height: float,
	shape: int,
	size_default: Vector3,
	lock_axis: int,
	uniform_prop: bool,
	from_center: bool
) -> void:
	if not root.preview_brush:
		return
	var raw_dx := absf(current.x - origin.x)
	var raw_dz := absf(current.z - origin.z)
	if from_center:
		raw_dx *= 2.0
		raw_dz *= 2.0
	var raw_extent := maxf(raw_dx, raw_dz)
	var min_ext := maxf(0.1, root.grid_snap * 0.5)
	if (
		input_state.is_drag_base()
		and not input_state.has_numeric_override()
		and lock_axis == root.AxisLock.NONE
		and raw_extent < min_ext
	):
		root.preview_brush.visible = false
		_update_preview_bbox(Transform3D.IDENTITY, Vector3.ONE, false)
		_update_preview_origin_dot(origin, true)
		return
	_update_preview_origin_dot(origin, false)
	root.preview_brush.visible = true
	var info = _compute_brush_info(
		origin, current, height, shape, size_default, lock_axis, uniform_prop, from_center
	)
	var xform: Transform3D
	if input_state.drag_on_face:
		xform = _face_transform(info)
		root.preview_brush.global_transform = xform
	else:
		root.preview_brush.global_position = info.center
		xform = Transform3D(Basis.IDENTITY, info.center)
	root.preview_brush.size = info.size
	_update_preview_bbox(xform, info.size, true)


func _update_preview_origin_dot(origin: Vector3, show: bool) -> void:
	if not show:
		if _preview_origin_dot and is_instance_valid(_preview_origin_dot):
			_preview_origin_dot.visible = false
		return
	if _preview_origin_dot == null or not is_instance_valid(_preview_origin_dot):
		_preview_origin_dot = MeshInstance3D.new()
		_preview_origin_dot.name = "_PreviewOriginDot"
		var im := ImmediateMesh.new()
		var r := 0.08
		im.surface_begin(Mesh.PRIMITIVE_LINES)
		im.surface_add_vertex(Vector3(-r, 0.0, 0.0))
		im.surface_add_vertex(Vector3(r, 0.0, 0.0))
		im.surface_add_vertex(Vector3(0.0, -r, 0.0))
		im.surface_add_vertex(Vector3(0.0, r, 0.0))
		im.surface_add_vertex(Vector3(0.0, 0.0, -r))
		im.surface_add_vertex(Vector3(0.0, 0.0, r))
		im.surface_end()
		_preview_origin_dot.mesh = im
		_preview_origin_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.no_depth_test = true
		mat.render_priority = 4
		mat.albedo_color = Color(1.0, 0.85, 0.25, 0.95)
		_preview_origin_dot.material_override = mat
		root.add_child(_preview_origin_dot, false, Node.INTERNAL_MODE_BACK)
		_preview_origin_dot.owner = null
	var world_pos := (input_state.drag_frame * origin) if input_state.drag_on_face else origin
	_preview_origin_dot.global_position = world_pos
	_preview_origin_dot.visible = true


func _update_preview_bbox(xform: Transform3D, box_size: Vector3, show_bbox: bool) -> void:
	if not show_bbox:
		if _preview_bbox and is_instance_valid(_preview_bbox):
			_preview_bbox.visible = false
		if _preview_bbox_xray and is_instance_valid(_preview_bbox_xray):
			_preview_bbox_xray.visible = false
		return
	if _preview_bbox == null or not is_instance_valid(_preview_bbox):
		_preview_bbox = MeshInstance3D.new()
		_preview_bbox.name = "_PreviewBBox"
		_preview_bbox.mesh = HFOutlineUtil.unit_box_line_mesh()
		_preview_bbox.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(0.35, 0.85, 1.0, 0.92)
		mat.render_priority = 2
		_preview_bbox.material_override = mat
		root.add_child(_preview_bbox, false, Node.INTERNAL_MODE_BACK)
		_preview_bbox.owner = null
	if _preview_bbox_xray == null or not is_instance_valid(_preview_bbox_xray):
		_preview_bbox_xray = MeshInstance3D.new()
		_preview_bbox_xray.name = "_PreviewBBoxXRay"
		_preview_bbox_xray.mesh = HFOutlineUtil.unit_box_line_mesh()
		_preview_bbox_xray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var xmat := StandardMaterial3D.new()
		xmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		xmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		xmat.no_depth_test = true
		xmat.albedo_color = Color(0.35, 0.85, 1.0, 0.42)
		xmat.render_priority = 3
		_preview_bbox_xray.material_override = xmat
		root.add_child(_preview_bbox_xray, false, Node.INTERNAL_MODE_BACK)
		_preview_bbox_xray.owner = null
	var outer_col: Color
	var xray_col: Color
	if input_state.drag_operation == CSGShape3D.OPERATION_SUBTRACTION and input_state.drag_cut_through:
		outer_col = Color(1.0, 0.55, 0.15, 0.98)
		xray_col = Color(1.0, 0.60, 0.18, 0.62)
	elif input_state.drag_operation == CSGShape3D.OPERATION_SUBTRACTION:
		outer_col = Color(1.0, 0.36, 0.26, 0.95)
		xray_col = Color(1.0, 0.38, 0.28, 0.52)
	else:
		outer_col = Color(0.35, 0.85, 1.0, 0.92)
		xray_col = Color(0.35, 0.85, 1.0, 0.42)
	var bbox_mat := _preview_bbox.material_override as StandardMaterial3D
	if bbox_mat:
		bbox_mat.albedo_color = outer_col
	var xray_mat := _preview_bbox_xray.material_override as StandardMaterial3D
	if xray_mat:
		xray_mat.albedo_color = xray_col
	var bx := xform.basis.orthonormalized()
	var bbox_xform := Transform3D(bx.scaled_local(box_size), xform.origin)
	_preview_bbox.global_transform = bbox_xform
	_preview_bbox.visible = true
	_preview_bbox_xray.global_transform = bbox_xform
	_preview_bbox_xray.visible = true


func _clear_preview() -> void:
	var preview = root.preview_brush
	root.preview_brush = null
	if preview and is_instance_valid(preview) and preview.is_inside_tree():
		# Out of DraftBrushes now, not at the end of the frame: Place Brush
		# records the level in this frame, and a preview still there went into
		# the step's before state, so an undo rebuilt it as a real brush.
		preview.get_parent().remove_child(preview)
		preview.queue_free()
	if _preview_bbox and is_instance_valid(_preview_bbox):
		if _preview_bbox.is_inside_tree():
			_preview_bbox.get_parent().remove_child(_preview_bbox)
		_preview_bbox.queue_free()
	_preview_bbox = null
	if _preview_bbox_xray and is_instance_valid(_preview_bbox_xray):
		if _preview_bbox_xray.is_inside_tree():
			_preview_bbox_xray.get_parent().remove_child(_preview_bbox_xray)
		_preview_bbox_xray.queue_free()
	_preview_bbox_xray = null
	if _preview_origin_dot and is_instance_valid(_preview_origin_dot):
		if _preview_origin_dot.is_inside_tree():
			_preview_origin_dot.get_parent().remove_child(_preview_origin_dot)
		_preview_origin_dot.queue_free()
	_preview_origin_dot = null
	var snap_clr = root.get("snap_system") if root != null else null
	if snap_clr != null and "smart_guide_restrict_brush_ids" in snap_clr:
		snap_clr.smart_guide_restrict_brush_ids.clear()


func _drag_smart_guide_restrict_ids() -> Array[String]:
	if (
		input_state.drag_source_brush != null
		and is_instance_valid(input_state.drag_source_brush)
		and (input_state.drag_operation == CSGShape3D.OPERATION_SUBTRACTION or input_state.drag_on_face)
	):
		var bid := str(input_state.drag_source_brush.get("brush_id"))
		if bid != "":
			return [bid]
	return []


# ---------------------------------------------------------------------------
# Brush info computation
# ---------------------------------------------------------------------------


func _build_brush_info(
	origin: Vector3,
	current: Vector3,
	height: float,
	shape: int,
	size_default: Vector3,
	operation: int,
	uniform_prop: bool,
	from_center: bool
) -> Dictionary:
	var computed = _compute_brush_info(
		origin, current, height, shape, size_default, _current_axis_lock(), uniform_prop, from_center
	)
	var final_shape := shape
	if shape == DraftBrush.BrushShape.SPHERE:
		var s: Vector3 = computed.size
		if is_equal_approx(s.x, s.y) and is_equal_approx(s.x, s.z):
			final_shape = DraftBrush.BrushShape.SPHERE
		else:
			final_shape = DraftBrush.BrushShape.ELLIPSOID
	var info = {
		"shape": final_shape,
		"size": computed.size,
		"center": computed.center,
		"operation": operation,
		"pending": operation == CSGShape3D.OPERATION_SUBTRACTION and root.pending_node != null,
		"brush_id": root._next_brush_id()
	}
	if input_state.drag_on_face:
		# The turn goes into the undo step with the rest, so a redo puts the brush
		# back on the face it was drawn on.
		var placed := _face_transform(computed)
		info["center"] = placed.origin
		info["transform"] = placed
	if root._shape_uses_sides(shape):
		info["sides"] = input_state.drag_sides
	root.brush_system.give_active_material(info)
	if operation == CSGShape3D.OPERATION_UNION and bool(root.get("new_brush_default_nodraw")):
		info["default_nodraw"] = true
	return info


func _lock_current_base(size_default: Vector3) -> Dictionary:
	var computed := _compute_brush_info(
		input_state.drag_origin,
		input_state.drag_end,
		input_state.drag_height,
		input_state.drag_shape,
		size_default,
		_current_axis_lock(),
		input_state.shift_pressed,
		input_state.alt_pressed
	)
	input_state.drag_base_locked = true
	input_state.drag_locked_min = Vector2(
		computed.center.x - computed.size.x * 0.5,
		computed.center.z - computed.size.z * 0.5
	)
	input_state.drag_locked_max = Vector2(
		computed.center.x + computed.size.x * 0.5,
		computed.center.z + computed.size.z * 0.5
	)
	input_state.drag_locked_equal_all = false
	return computed


func _compute_brush_info(
	origin: Vector3,
	current: Vector3,
	height: float,
	shape: int,
	size_default: Vector3,
	lock_axis: int,
	uniform_prop: bool,
	from_center: bool
) -> Dictionary:
	var min_x: float
	var max_x: float
	var min_z: float
	var max_z: float
	var size_x: float
	var size_z: float
	var final_size: Vector3
	var signed_h: float = height
	var abs_h: float = maxf(0.1, absf(signed_h))
	var apply_cut_offset := (
		input_state.drag_operation == CSGShape3D.OPERATION_SUBTRACTION
		and input_state.drag_on_face
		and not _frame_from_grid
	)
	var is_cut_through := (
		input_state.drag_operation == CSGShape3D.OPERATION_SUBTRACTION
		and input_state.drag_cut_through
	)
	if is_cut_through:
		var through_d := maxf(0.1, input_state.drag_cut_through_depth)
		signed_h = -through_d
		abs_h = through_d
	var is_spheroid := shape in [DraftBrush.BrushShape.SPHERE, DraftBrush.BrushShape.ELLIPSOID]
	if input_state.drag_base_locked and not input_state.is_drag_base():
		min_x = input_state.drag_locked_min.x
		max_x = input_state.drag_locked_max.x
		min_z = input_state.drag_locked_min.y
		max_z = input_state.drag_locked_max.y
		size_x = maxf(0.1, max_x - min_x)
		size_z = maxf(0.1, max_z - min_z)
		if uniform_prop and not is_cut_through:
			var eq_s := maxf(size_x, size_z)
			signed_h = eq_s if signed_h >= 0.0 else -eq_s
			abs_h = maxf(0.1, eq_s)
			if is_spheroid:
				var cx := (min_x + max_x) * 0.5
				var cz := (min_z + max_z) * 0.5
				size_x = eq_s
				size_z = eq_s
				min_x = cx - eq_s * 0.5
				max_x = cx + eq_s * 0.5
				min_z = cz - eq_s * 0.5
				max_z = cz + eq_s * 0.5
		final_size = Vector3(size_x, abs_h, size_z)
	else:
		var dx := current.x - origin.x
		var dz := current.z - origin.z
		if from_center:
			var hx := absf(dx)
			var hz := absf(dz)
			if uniform_prop:
				var r := maxf(hx, hz)
				hx = r
				hz = r
			min_x = origin.x - hx
			max_x = origin.x + hx
			min_z = origin.z - hz
			max_z = origin.z + hz
		elif uniform_prop:
			var side := maxf(absf(dx), absf(dz))
			var end_x := origin.x + (1.0 if dx >= 0.0 else -1.0) * side
			var end_z := origin.z + (1.0 if dz >= 0.0 else -1.0) * side
			min_x = minf(origin.x, end_x)
			max_x = maxf(origin.x, end_x)
			min_z = minf(origin.z, end_z)
			max_z = maxf(origin.z, end_z)
		else:
			min_x = minf(origin.x, current.x)
			max_x = maxf(origin.x, current.x)
			min_z = minf(origin.z, current.z)
			max_z = maxf(origin.z, current.z)
		if lock_axis == root.AxisLock.X:
			var thickness_z = (
				input_state.locked_thickness.z
				if input_state.locked_thickness.z > 0.0
				else max(root.grid_snap, size_default.z * 0.25)
			)
			var half_z = max(0.1, thickness_z * 0.5)
			min_z = origin.z - half_z
			max_z = origin.z + half_z
		elif lock_axis == root.AxisLock.Z:
			var thickness_x = (
				input_state.locked_thickness.x
				if input_state.locked_thickness.x > 0.0
				else max(root.grid_snap, size_default.x * 0.25)
			)
			var half_x = max(0.1, thickness_x * 0.5)
			min_x = origin.x - half_x
			max_x = origin.x + half_x
		elif lock_axis == root.AxisLock.Y:
			var thickness_x = (
				input_state.locked_thickness.x
				if input_state.locked_thickness.x > 0.0
				else max(root.grid_snap, size_default.x * 0.25)
			)
			var thickness_z = (
				input_state.locked_thickness.z
				if input_state.locked_thickness.z > 0.0
				else max(root.grid_snap, size_default.z * 0.25)
			)
			var half_x = max(0.1, thickness_x * 0.5)
			var half_z = max(0.1, thickness_z * 0.5)
			min_x = origin.x - half_x
			max_x = origin.x + half_x
			min_z = origin.z - half_z
			max_z = origin.z + half_z
		size_x = max_x - min_x
		size_z = max_z - min_z
		var extent = max(size_x, size_z)
		var min_extent = max(0.1, root.grid_snap * 0.5)
		final_size = Vector3(size_x, abs_h, size_z)
		if extent < min_extent:
			final_size = Vector3(size_default.x, abs_h, size_default.z)
			min_x = origin.x - final_size.x * 0.5
			max_x = origin.x + final_size.x * 0.5
			min_z = origin.z - final_size.z * 0.5
			max_z = origin.z + final_size.z * 0.5
		if is_spheroid and not is_cut_through:
			var s_h := maxf(0.1, maxf(final_size.x, final_size.z))
			signed_h = s_h if signed_h >= 0.0 else -s_h
			abs_h = s_h
			final_size.y = abs_h
	var norm_shape: int = DraftBrush.BrushShape.ELLIPSOID if shape == DraftBrush.BrushShape.SPHERE else shape
	final_size = DraftBrush.normalized_size_for_shape(norm_shape, final_size)
	if shape in RADIAL_SHAPES:
		var center_x: float = (min_x + max_x) * 0.5
		var center_z: float = (min_z + max_z) * 0.5
		min_x = center_x - final_size.x * 0.5
		max_x = center_x + final_size.x * 0.5
		min_z = center_z - final_size.z * 0.5
		max_z = center_z + final_size.z * 0.5
	var center_y: float
	if (apply_cut_offset or is_cut_through) and signed_h < 0.0:
		var extra_out := CUT_SURFACE_OFFSET
		var extra_in := CUT_SURFACE_OFFSET if is_cut_through else 0.0
		final_size.y += extra_out + extra_in
		center_y = origin.y + (extra_out - (final_size.y - extra_out)) * 0.5
	else:
		center_y = origin.y + (final_size.y * 0.5 if signed_h >= 0.0 else -final_size.y * 0.5)
	var center = Vector3(
		(min_x + max_x) * 0.5,
		center_y,
		(min_z + max_z) * 0.5,
	)
	return {"center": center, "size": final_size}


# ---------------------------------------------------------------------------
# Axis locking
# ---------------------------------------------------------------------------


func set_axis_lock(lock: int, manual: bool = true) -> void:
	if manual:
		if input_state.manual_axis_lock and input_state.axis_lock == lock:
			input_state.axis_lock = root.AxisLock.NONE
			input_state.manual_axis_lock = false
			root._refresh_grid_plane()
			return
		input_state.axis_lock = lock
		input_state.manual_axis_lock = true
		root._refresh_grid_plane()
		return
	input_state.axis_lock = lock
	root._refresh_grid_plane()


func set_shift_pressed(pressed: bool) -> void:
	input_state.shift_pressed = pressed
	if not pressed and not input_state.manual_axis_lock:
		input_state.axis_lock = root.AxisLock.NONE
	root._refresh_grid_plane()


func set_alt_pressed(pressed: bool) -> void:
	input_state.alt_pressed = pressed


## No lock in a Draw on Face: the face already fixes the plane, and the locks
## name world axes the face's own need not follow.
func _current_axis_lock() -> int:
	if input_state.drag_on_face:
		return root.AxisLock.NONE
	if input_state.manual_axis_lock:
		return input_state.axis_lock
	return root.AxisLock.NONE


func _apply_axis_lock(_origin: Vector3, current: Vector3) -> Vector3:
	return current


func _update_lock_state(origin: Vector3, current: Vector3) -> void:
	var lock = _current_axis_lock()
	if lock == root.AxisLock.NONE:
		input_state.lock_axis_active = root.AxisLock.NONE
		input_state.locked_thickness = Vector3.ZERO
		return
	if lock != input_state.lock_axis_active:
		input_state.lock_axis_active = lock
		if lock == root.AxisLock.X:
			input_state.locked_thickness.z = abs(current.z - origin.z)
		elif lock == root.AxisLock.Z:
			input_state.locked_thickness.x = abs(current.x - origin.x)
		elif lock == root.AxisLock.Y:
			input_state.locked_thickness.x = abs(current.x - origin.x)
			input_state.locked_thickness.z = abs(current.z - origin.z)


# ---------------------------------------------------------------------------
# Height
# ---------------------------------------------------------------------------


## Intersect a mouse ray with a camera-facing plane containing `axis_dir` at
## `anchor_world`, returning the signed distance along `axis_dir`.
## Returns `{"ok": false}` when the camera looks nearly straight down the axis
## so the caller can fall back cleanly to damped pixel drag.
func _ray_height_along_axis(
	camera: Camera3D, mouse_pos: Vector2, anchor_world: Vector3, axis_dir: Vector3
) -> Dictionary:
	if camera == null or axis_dir.length_squared() < 1e-6:
		return {"ok": false}
	var n := axis_dir.normalized()
	var cam_fwd := -camera.global_transform.basis.z.normalized()
	if absf(cam_fwd.dot(n)) > 0.92:
		return {"ok": false}
	var side := n.cross(cam_fwd)
	if side.length_squared() < 1e-6:
		return {"ok": false}
	var plane_n := side.cross(n).normalized()
	var plane := Plane(plane_n, anchor_world)
	var ray_orig := camera.project_ray_origin(mouse_pos)
	var ray_dir := camera.project_ray_normal(mouse_pos)
	var hit: Variant = plane.intersects_ray(ray_orig, ray_dir)
	if hit == null or not (hit is Vector3):
		return {"ok": false}
	var hit_pt := hit as Vector3
	if hit_pt.distance_to(anchor_world) > 4096.0:
		return {"ok": false}
	return {"ok": true, "height": (hit_pt - anchor_world).dot(n)}


## The height the cursor asks for, in whole grid steps while the drag's grid is
## on; supports negative heights for pulling into a face/below the plane.
## Uses 3D ray projection along the extrusion axis by default so height tracks
## the cursor regardless of mouse DPI; falls back to damped vertical pixel drag
## when legacy pixel mode is enabled or the camera looks nearly down the axis.
func _height_from_mouse(
	camera: Camera3D, current: Vector2, start: Vector2, start_height: float
) -> float:
	var raw_height := start_height
	var legacy_pixel := bool(root.get("height_drag_legacy_pixel_mode"))
	var used_ray := false
	if not legacy_pixel and camera != null:
		var n_dir := Vector3.UP
		var anchor_world := Vector3(input_state.drag_end.x, input_state.drag_origin.y, input_state.drag_end.z)
		if input_state.drag_on_face:
			n_dir = input_state.drag_frame.basis.y.normalized()
			anchor_world = input_state.drag_frame * Vector3(input_state.drag_end.x, 0.0, input_state.drag_end.z)
		var start_res := _ray_height_along_axis(camera, start, anchor_world, n_dir)
		var cur_res := _ray_height_along_axis(camera, current, anchor_world, n_dir)
		if bool(start_res.get("ok", false)) and bool(cur_res.get("ok", false)):
			raw_height = start_height + (float(cur_res["height"]) - float(start_res["height"]))
			used_ray = true
	if not used_ray:
		var ed_scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
		var ppu := maxf(1.0, float(root.height_pixels_per_unit) * ed_scale)
		var delta := current.y - start.y
		raw_height = start_height + (-delta / ppu)
	var step: float = root.drag_grid_step()
	var min_h: float = maxf(0.1, step) if step > 0.0 else 0.1
	if step > 0.0:
		raw_height = snappedf(raw_height, step)
	if raw_height >= 0.0:
		return maxf(min_h, raw_height)
	return minf(-min_h, raw_height)
