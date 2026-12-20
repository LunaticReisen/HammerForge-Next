@tool
extends Control
class_name UVEditor

signal uv_changed(face)
## A corner drag, press to release, is one undo step (#1544). The canvas edits
## the face as the cursor moves and knows nothing of the level, so whoever records
## the step is told of the press, to record the face as it stood, and the release.
signal drag_started(face)
signal drag_finished(face)
## Right click, Escape or a lost pointer: the face is back as it was at the press.
signal drag_canceled(face)
signal view_zoom_changed(zoom: float)

# Preloaded under its global name so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const FaceData = preload("face_data.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
@warning_ignore_restore("shadowed_global_identifier")

@export var point_radius: float = 6.0
@export var line_color: Color = Color(0.8, 0.9, 1.0, 0.9)
@export var point_color: Color = Color(0.2, 0.9, 0.4, 1.0)
@export var point_color_selected: Color = Color(1.0, 0.8, 0.2, 1.0)
## The texture is drawn through this, faint enough that the outline stays the
## thing that reads.
@export var texture_tint: Color = Color(1.0, 1.0, 1.0, 0.62)
@export var grid_color: Color = Color(1.0, 1.0, 1.0, 0.08)
@export var grid_unit_color: Color = Color(1.0, 1.0, 1.0, 0.25)

## Space left around the face so the outermost points are inside the control and
## can be grabbed rather than sitting on its edge.
const CANVAS_MARGIN := 6.0
const HIT_RADIUS := 10.0

## The extent a degenerate axis is given. A CYLINDRICAL projection, or any face
## whose UV span is zero in one direction, has nothing to divide by otherwise.
const MIN_UV_EXTENT := 1.0

## The UV Snap row's steps, in UV units, which are repeats of the texture.
const SNAP_PRESETS := [0.03125, 0.0625, 0.125, 0.25, 0.5, 1.0]
const SNAP_PRESET_LABELS := ["1/32", "1/16", "1/8", "1/4", "1/2", "1"]
const DEFAULT_SNAP_STEP := 0.125

## Grid lines closer than this many pixels are left out, so a large face does not
## turn into a grey block.
const MIN_GRID_SPACING := 6.0

var _face: FaceData = null
var _drag_index: int = -1
var _drag_mode: int = 0 # 0 = none, 1 = corner, 2 = face_move, 3 = edge_scale, 4 = rotate
var _drag_edge_axis: int = -1 # 0 = left/right (U), 1 = top/bottom (V)
var _hover_index: int = -1
var _hover_edge: int = -1
var _hover_rot: bool = false
var _hover_inside: bool = false
var _panning: bool = false
var _pan_start_mouse := Vector2.ZERO
var _pan_start_center := Vector2.ZERO
var _drag_start_uv := Vector2.ZERO

## TrenchBroom rect mode (default) drives face.uv_offset / uv_scale / uv_rotation directly;
## free_corner_mode enables legacy per-corner custom_uvs perspective drag.
var free_corner_mode: bool = false
var whole_brush_mode: bool = false
var _press_offset := Vector2.ZERO
var _press_scale := Vector2.ONE
var _press_rotation := 0.0
var _press_center_uv := Vector2.ZERO
var _dragged_params := false

## Uniform 1:1 viewport state so square textures stay square regardless of width.
var _view_center := Vector2(0.5, 0.5)
var _view_span := 1.55
var _view_zoom := 1.0

## The face's own layout at the press, empty when it had none, and the corners it
## showed then, so a drag called off or let go where it began leaves the face as
## it found it, on its projection if it was. `_dragged_uvs` is the layout the drag
## last wrote, empty until it writes one.
var _press_uvs := PackedVector2Array()
var _press_shown := PackedVector2Array()
var _dragged_uvs := PackedVector2Array()

## The face's albedo texture, drawn under the outline once per repeat. Null keeps
## the canvas blank.
var _texture: Texture2D = null

## Whether a dragged corner lands on the nearest multiple of `snap_step` on each
## axis. Ctrl (Cmd on macOS) places it freely for that drag.
var snap_enabled := true
var snap_step := DEFAULT_SNAP_STEP

## The face's own UV bounding box, which is what the canvas shows.
##
## A HammerForge UV is a world coordinate, not a 0..1 fraction:
## `_project_uvs_for_vertices()` reads it straight off the vertex along the
## projection's axes, so a 64 unit box spans 64. Drawing it as a fraction of the control put
## every point far outside, which is why the panel was blank on every brush, and
## clamping a drag to 0..1 collapsed whatever it was into the corner and left the
## face's UV quad no longer a quad.
##
## Held rather than recomputed per draw, so the canvas does not rescale under the
## cursor while a point is being dragged.
var _uv_bounds := Rect2(Vector2.ZERO, Vector2(MIN_UV_EXTENT, MIN_UV_EXTENT))


func _init() -> void:
	clip_contents = true
	# The texture is drawn as one region of UV space, which is only one tile per
	# repeat when sampling wraps.
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	# A click takes the keyboard, so Escape reaches a drag under way.
	focus_mode = Control.FOCUS_CLICK
	# Drawn in `_draw()`, so a screen reader is told what it holds (#1703).
	accessibility_name = "UV editor"
	accessibility_description = ("The picked face's texture corners: drag a corner handle to move it, or the face to move them all")


## Showing a face leaves it on its projection: the canvas draws `shown_uvs()`, and
## the face takes a layout of its own only when a corner is dragged. Giving it one
## here froze every face anybody looked at, so Justify moved the layout while the
## boxes kept the old values, and the next typed value threw the Justify away
## (#1539).
##
## A face handed over during a drag, even the same one, means something changed
## the level under it, so the drag is called off rather than recorded over that.
func set_face(face: FaceData) -> void:
	cancel_drag()
	_face = face
	_fit_bounds_to_face()
	queue_redraw()


func set_texture(texture: Texture2D) -> void:
	_texture = texture
	queue_redraw()


## A step that is not a positive number is ignored, and the one before it kept.
func set_snap(enabled: bool, step: float) -> void:
	snap_enabled = enabled
	if is_finite(step) and step > 0.0:
		snap_step = step
	queue_redraw()


## Fit the canvas to the face it was handed, leaving generous margin around it.
func _fit_bounds_to_face() -> void:
	var uvs: PackedVector2Array = _face.shown_uvs() if _face else PackedVector2Array()
	if uvs.is_empty():
		_uv_bounds = Rect2(Vector2.ZERO, Vector2(MIN_UV_EXTENT, MIN_UV_EXTENT))
		_view_center = Vector2(0.5, 0.5)
		_view_span = 1.45
		_view_zoom = 1.0
		view_zoom_changed.emit(_view_zoom)
		return
	var low: Vector2 = uvs[0]
	var high: Vector2 = uvs[0]
	for uv in uvs:
		low = Vector2(minf(low.x, uv.x), minf(low.y, uv.y))
		high = Vector2(maxf(high.x, uv.x), maxf(high.y, uv.y))
	var extent := high - low
	if not is_finite(extent.x) or extent.x <= 0.0:
		extent.x = MIN_UV_EXTENT
	if not is_finite(extent.y) or extent.y <= 0.0:
		extent.y = MIN_UV_EXTENT
	if not is_finite(low.x) or not is_finite(low.y):
		low = Vector2.ZERO
	_uv_bounds = Rect2(low, extent)
	_view_center = low + extent * 0.5
	_view_span = maxf(maxf(extent.x, extent.y), 0.25) * 1.55
	_view_zoom = 1.0
	view_zoom_changed.emit(_view_zoom)


func get_view_zoom() -> float:
	return _view_zoom


func set_view_zoom(z: float) -> void:
	_view_zoom = clampf(z, 0.25, 8.0)
	view_zoom_changed.emit(_view_zoom)
	queue_redraw()


func step_view_zoom(factor: float) -> void:
	set_view_zoom(_view_zoom * factor)


func fit_view_to_face() -> void:
	_fit_bounds_to_face()
	queue_redraw()


## The part of the control the face is drawn into.
func _canvas_rect() -> Rect2:
	var inner := size - Vector2(CANVAS_MARGIN, CANVAS_MARGIN) * 2.0
	inner.x = maxf(inner.x, 1.0)
	inner.y = maxf(inner.y, 1.0)
	return Rect2(Vector2(CANVAS_MARGIN, CANVAS_MARGIN), inner)


func _px_per_uv() -> float:
	var canvas := _canvas_rect()
	var side := minf(canvas.size.x, canvas.size.y)
	var span := maxf(_view_span / maxf(_view_zoom, 0.1), 0.001)
	return side / span


func _visible_uv_rect() -> Rect2:
	var canvas := _canvas_rect()
	var top_left := _screen_to_uv(canvas.position)
	var bottom_right := _screen_to_uv(canvas.end)
	return Rect2(top_left, bottom_right - top_left)


func _gui_input(event: InputEvent) -> void:
	if _face == null:
		return
	if _drag_mode > 0 and _is_drag_cancel(event):
		cancel_drag()
		accept_event()
		return
	if event is InputEventMouseButton:
		var mouse: Vector2 = event.position
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			var before_uv := _screen_to_uv(mouse)
			_view_zoom = clampf(_view_zoom * 1.15, 0.25, 8.0)
			var after_uv := _screen_to_uv(mouse)
			_view_center += (before_uv - after_uv)
			view_zoom_changed.emit(_view_zoom)
			queue_redraw()
			accept_event()
			return
		if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			var before_uv := _screen_to_uv(mouse)
			_view_zoom = clampf(_view_zoom / 1.15, 0.25, 8.0)
			var after_uv := _screen_to_uv(mouse)
			_view_center += (before_uv - after_uv)
			view_zoom_changed.emit(_view_zoom)
			queue_redraw()
			accept_event()
			return
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = event.pressed
			if _panning:
				_pan_start_mouse = mouse
				_pan_start_center = _view_center
			accept_event()
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				if event.double_click:
					_fit_bounds_to_face()
					queue_redraw()
					accept_event()
					return
				if not free_corner_mode and _hit_rotation_handle(mouse):
					_begin_drag(0, 4, mouse)
				else:
					var hit_idx := _find_nearest_uv_index(mouse)
					if hit_idx >= 0:
						_begin_drag(hit_idx, 1, mouse)
					elif not free_corner_mode and _find_nearest_edge_index(mouse) >= 0:
						_begin_drag(_find_nearest_edge_index(mouse), 3, mouse)
					elif _is_point_in_face(mouse):
						_begin_drag(0, 2, mouse)
				accept_event()
			else:
				_finish_drag()
				accept_event()
			queue_redraw()
	if event is InputEventMouseMotion:
		if _panning:
			var delta_px: Vector2 = event.position - _pan_start_mouse
			var scale := _px_per_uv()
			if scale > 0.0:
				_view_center = _pan_start_center - delta_px / scale
			queue_redraw()
			return
		if _drag_mode > 0:
			var uv := _screen_to_uv(event.position)
			if free_corner_mode:
				if _drag_mode == 1 and _drag_index >= 0 and _drag_index < _face.shown_uvs().size():
					if snap_enabled and not event.is_command_or_control_pressed():
						uv = _snapped_uv(uv)
					_face.ensure_custom_uvs()
					if event.shift_pressed and not _press_shown.is_empty():
						var center := Vector2.ZERO
						for p in _press_shown:
							center += p
						center /= float(_press_shown.size())
						var orig_d := (_press_shown[_drag_index] - center).length()
						var new_d := (uv - center).length()
						var factor := new_d / maxf(orig_d, 0.0001)
						for i in _press_shown.size():
							_face.custom_uvs[i] = center + (_press_shown[i] - center) * factor
					else:
						var cand_uvs := _face.custom_uvs.duplicate()
						cand_uvs[_drag_index] = uv
						if _is_valid_free_corner_poly(cand_uvs, _press_shown):
							_face.custom_uvs = cand_uvs
					_dragged_uvs = _face.custom_uvs.duplicate()
				elif _drag_mode == 2 and not _press_shown.is_empty():
					var delta := uv - _drag_start_uv
					if snap_enabled and not event.is_command_or_control_pressed() and is_finite(snap_step) and snap_step > 0.0:
						delta = Vector2(roundf(delta.x / snap_step) * snap_step, roundf(delta.y / snap_step) * snap_step)
					_face.ensure_custom_uvs()
					for i in _press_shown.size():
						_face.custom_uvs[i] = _press_shown[i] + delta
					_dragged_uvs = _face.custom_uvs.duplicate()
			else:
				_apply_tb_rect_drag(uv, event)
			emit_signal("uv_changed", _face)
			queue_redraw()
		else:
			var new_rot := (not free_corner_mode) and _hit_rotation_handle(event.position)
			var new_hover := -1 if new_rot else _find_nearest_uv_index(event.position)
			var new_edge := -1 if (new_rot or new_hover >= 0 or free_corner_mode) else _find_nearest_edge_index(event.position)
			var new_inside := (not new_rot) and (new_hover < 0) and (new_edge < 0) and _is_point_in_face(event.position)
			if new_hover != _hover_index or new_edge != _hover_edge or new_rot != _hover_rot or new_inside != _hover_inside:
				_hover_index = new_hover
				_hover_edge = new_edge
				_hover_rot = new_rot
				_hover_inside = new_inside
				queue_redraw()


func _is_valid_free_corner_poly(pts: PackedVector2Array, ref_pts: PackedVector2Array) -> bool:
	var n := pts.size()
	if n < 3:
		return false
	var area2 := 0.0
	for i in n:
		var a := pts[i]
		var b := pts[(i + 1) % n]
		area2 += a.x * b.y - b.x * a.y
	if absf(area2) < 0.0005:
		return false
	if n == 4:
		var ref_sign := 0.0
		if ref_pts.size() == 4:
			var ra := ref_pts[1] - ref_pts[0]
			var rb := ref_pts[2] - ref_pts[1]
			ref_sign = signf(ra.x * rb.y - ra.y * rb.x)
		var first_sign := 0.0
		for i in 4:
			var e1 := pts[(i + 1) % 4] - pts[i]
			var e2 := pts[(i + 2) % 4] - pts[(i + 1) % 4]
			var cz := e1.x * e2.y - e1.y * e2.x
			if absf(cz) < 0.0002:
				return false
			var s := signf(cz)
			if first_sign == 0.0:
				first_sign = s
			elif s != first_sign:
				return false
		if ref_sign != 0.0 and first_sign != ref_sign:
			return false
	return true


func _apply_tb_rect_drag(uv: Vector2, event: InputEventMouseMotion) -> void:
	_face.custom_uvs = PackedVector2Array()
	_dragged_params = true
	var do_snap := snap_enabled and not event.is_command_or_control_pressed() and is_finite(snap_step) and snap_step > 0.0
	var sx_safe := _press_scale.x if absf(_press_scale.x) > 0.0001 else 1.0
	var sy_safe := _press_scale.y if absf(_press_scale.y) > 0.0001 else 1.0
	if _drag_mode == 2:
		var delta := uv - _drag_start_uv
		if do_snap:
			delta = Vector2(roundf(delta.x / snap_step) * snap_step, roundf(delta.y / snap_step) * snap_step)
		_face.uv_offset = _press_offset + delta
	elif _drag_mode == 1:
		var orig_d := (_drag_start_uv - _press_center_uv).length()
		var new_d := (uv - _press_center_uv).length()
		var ratio := clampf(new_d / maxf(orig_d, 0.001), 0.05, 20.0)
		if do_snap and event.shift_pressed:
			ratio = maxf(0.05, roundf(ratio / snap_step) * snap_step)
		var new_sx := clampf(sx_safe * ratio, -64.0, 64.0)
		var new_sy := clampf(sy_safe * ratio, -64.0, 64.0)
		_face.uv_scale = Vector2(new_sx, new_sy)
		_face.uv_offset = Vector2(
			_press_center_uv.x - (_press_center_uv.x - _press_offset.x) * (new_sx / sx_safe),
			_press_center_uv.y - (_press_center_uv.y - _press_offset.y) * (new_sy / sy_safe)
		)
	elif _drag_mode == 3:
		var dx := absf(uv.x - _press_center_uv.x) / maxf(absf(_drag_start_uv.x - _press_center_uv.x), 0.001)
		var dy := absf(uv.y - _press_center_uv.y) / maxf(absf(_drag_start_uv.y - _press_center_uv.y), 0.001)
		if _drag_edge_axis == 0:
			var new_sx := clampf(sx_safe * clampf(dx, 0.05, 20.0), -64.0, 64.0)
			_face.uv_scale = Vector2(new_sx, _press_scale.y)
			_face.uv_offset = Vector2(
				_press_center_uv.x - (_press_center_uv.x - _press_offset.x) * (new_sx / sx_safe),
				_press_offset.y
			)
		else:
			var new_sy := clampf(sy_safe * clampf(dy, 0.05, 20.0), -64.0, 64.0)
			_face.uv_scale = Vector2(_press_scale.x, new_sy)
			_face.uv_offset = Vector2(
				_press_offset.x,
				_press_center_uv.y - (_press_center_uv.y - _press_offset.y) * (new_sy / sy_safe)
			)
	elif _drag_mode == 4:
		var a0 := (_drag_start_uv - _press_center_uv).angle()
		var a1 := (uv - _press_center_uv).angle()
		var deg := rad_to_deg(_press_rotation + (a1 - a0))
		if do_snap:
			deg = roundf(deg / 15.0) * 15.0
		var new_rot := deg_to_rad(fmod(deg + 360.0, 360.0))
		_face.uv_rotation = new_rot
		var base_rot_pt := Vector2(
			(_press_center_uv.x - _press_offset.x) / sx_safe,
			(_press_center_uv.y - _press_offset.y) / sy_safe
		)
		var base_center := base_rot_pt.rotated(-_press_rotation)
		_face.uv_offset = _press_center_uv - base_center.rotated(new_rot) * Vector2(sx_safe, sy_safe)


## Right click and Escape, as they call off a vertex drag in the viewport, and a
## release the editor canceled because it lost the pointer.
func _is_drag_cancel(event: InputEvent) -> bool:
	if event is InputEventMouseButton and event.pressed:
		return event.button_index == MOUSE_BUTTON_RIGHT
	if event is InputEventMouseButton:
		return event.button_index == MOUSE_BUTTON_LEFT and event.canceled
	if event is InputEventKey:
		return event.pressed and event.keycode == KEY_ESCAPE
	return false


## Take hold of corner `index`, face move (`mode = 2`), edge scale (`mode = 3`), or rotation (`mode = 4`).
func _begin_drag(index: int, mode: int = 1, mouse_pos: Vector2 = Vector2.ZERO) -> void:
	_finish_drag()
	_drag_index = index
	_drag_mode = mode
	if index < 0 or mode <= 0:
		_drag_mode = 0
		return
	_drag_start_uv = _screen_to_uv(mouse_pos)
	_press_uvs = _face.custom_uvs.duplicate()
	_press_shown = _face.shown_uvs().duplicate()
	_press_offset = _face.uv_offset
	_press_scale = _face.uv_scale
	_press_rotation = _face.uv_rotation
	_dragged_params = false
	_press_center_uv = Vector2.ZERO
	if not _press_shown.is_empty():
		for p in _press_shown:
			_press_center_uv += p
		_press_center_uv /= float(_press_shown.size())
	if mode == 3 and _press_shown.size() >= 2:
		var a := _press_shown[index % _press_shown.size()]
		var b := _press_shown[(index + 1) % _press_shown.size()]
		var d := (b - a).abs()
		_drag_edge_axis = 0 if d.y >= d.x else 1
	_dragged_uvs = PackedVector2Array()
	drag_started.emit(_face)


## Let go. A corner let go where it began puts back the layout the face had, so a
## click, or a hand that wandered and came back, does not give the face one.
func _finish_drag() -> void:
	if _drag_mode <= 0 and _drag_index < 0:
		return
	_drag_index = -1
	_drag_mode = 0
	var face := _face
	if free_corner_mode and not _dragged_uvs.is_empty() and _all_near(face.shown_uvs(), _press_shown):
		_put_back_press_layout(face)
	drag_finished.emit(face)


## Call the drag under way off and put the face back as the press found it. No
## drag, nothing to do.
func cancel_drag() -> void:
	if _drag_mode <= 0 and _drag_index < 0:
		return
	_drag_index = -1
	_drag_mode = 0
	var face := _face
	_put_back_press_layout(face)
	drag_canceled.emit(face)
	queue_redraw()


## Only while the face still holds what the drag wrote: a layout something else
## gave it since is not the drag's to take back.
func _put_back_press_layout(face: FaceData) -> void:
	if face == null:
		return
	if _dragged_params:
		face.custom_uvs = _press_uvs.duplicate()
		face.uv_offset = _press_offset
		face.uv_scale = _press_scale
		face.uv_rotation = _press_rotation
		_dragged_params = false
		uv_changed.emit(face)
		return
	if _dragged_uvs.is_empty() or face.custom_uvs != _dragged_uvs:
		return
	face.custom_uvs = _press_uvs.duplicate()
	_dragged_uvs = PackedVector2Array()
	uv_changed.emit(face)


static func _all_near(a: PackedVector2Array, b: PackedVector2Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if not a[i].is_equal_approx(b[i]):
			return false
	return true


func _draw() -> void:
	var canvas := _canvas_rect()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.11, 0.13, 0.16, 1.0), true)
	if _face == null:
		return
	var uv_points := _face.shown_uvs()
	if uv_points.is_empty():
		return
	if _texture:
		draw_texture_rect_region(
			_texture, canvas, _texture_source_rect(), texture_tint, false, false
		)
	for line in _grid_lines(0):
		var x: float = _uv_to_screen(Vector2(line["at"], 0.0)).x
		if x >= canvas.position.x and x <= canvas.end.x:
			draw_line(
				Vector2(x, canvas.position.y), Vector2(x, canvas.end.y), _grid_line_color(line), 1.0
			)
	for line in _grid_lines(1):
		var y: float = _uv_to_screen(Vector2(0.0, line["at"])).y
		if y >= canvas.position.y and y <= canvas.end.y:
			draw_line(
				Vector2(canvas.position.x, y), Vector2(canvas.end.x, y), _grid_line_color(line), 1.0
			)
	# Subtle 0..1 primary UV unit frame
	var u0 := _uv_to_screen(Vector2.ZERO)
	var u1 := _uv_to_screen(Vector2.ONE)
	draw_rect(Rect2(u0, u1 - u0), Color(1.0, 0.85, 0.35, 0.38), false, 1.2)
	var screen_pts := PackedVector2Array()
	for uv in uv_points:
		screen_pts.append(_uv_to_screen(uv))
	if screen_pts.size() >= 3:
		var fill_col := Color(0.32, 0.58, 0.90, 0.28 if (_drag_mode == 2 or _hover_inside) else 0.16)
		draw_colored_polygon(screen_pts, fill_col)
	var count = screen_pts.size()
	for i in range(count):
		var a := screen_pts[i]
		var b := screen_pts[(i + 1) % count]
		var e_hot := not free_corner_mode and ((_drag_mode == 3 and _drag_index == i) or (_drag_mode == 0 and _hover_edge == i))
		var base_line_col := Color(0.22, 0.74, 0.97, 0.96)
		draw_line(a, b, Color(0.04, 0.06, 0.10, 0.80), 4.0 if e_hot else 3.2)
		draw_line(a, b, point_color_selected if e_hot else base_line_col, 2.4 if e_hot else 1.8)
		if not free_corner_mode:
			var mid := (a + b) * 0.5
			draw_circle(mid, 4.4 if e_hot else 3.2, point_color_selected if e_hot else Color(0.85, 0.96, 1.0, 0.95))
	for i in range(count):
		var p := screen_pts[i]
		var hot := (_drag_mode == 1 and i == _drag_index) or (_drag_mode == 0 and i == _hover_index)
		var color := point_color_selected if hot else Color(0.96, 0.98, 1.0, 1.0)
		var r := point_radius * (1.25 if hot else 1.0)
		draw_circle(p, r + 1.5, Color(0.05, 0.16, 0.28, 0.92))
		draw_circle(p, r, color)
	if not free_corner_mode and screen_pts.size() >= 3:
		var c := _face_screen_center(screen_pts)
		var rot_pos := c + Vector2(0.0, -22.0)
		var r_hot := (_drag_mode == 4) or (_drag_mode == 0 and _hover_rot)
		draw_line(c, rot_pos, Color(0.95, 0.85, 0.4, 0.75), 1.3)
		draw_circle(rot_pos, 5.5 if r_hot else 4.2, point_color_selected if r_hot else Color(0.92, 0.82, 0.35, 0.95))
	var font := ThemeDB.fallback_font
	if font:
		if whole_brush_mode:
			draw_string(font, Vector2(8.0, 16.0), HFTranslationType.t("All Faces"), HORIZONTAL_ALIGNMENT_LEFT, 120.0, 11, Color(0.55, 0.85, 1.0, 0.9))


func _face_screen_center(pts: PackedVector2Array) -> Vector2:
	var c := Vector2.ZERO
	for p in pts:
		c += p
	return c / float(maxi(pts.size(), 1))


func _hit_rotation_handle(pos: Vector2) -> bool:
	if _face == null:
		return false
	var uv_points := _face.shown_uvs()
	if uv_points.size() < 3:
		return false
	var pts := PackedVector2Array()
	for uv in uv_points:
		pts.append(_uv_to_screen(uv))
	var rot_pos := _face_screen_center(pts) + Vector2(0.0, -22.0)
	return pos.distance_squared_to(rot_pos) <= HIT_RADIUS * HIT_RADIUS


func _find_nearest_edge_index(pos: Vector2) -> int:
	if _face == null:
		return -1
	var uv_points := _face.shown_uvs()
	var count := uv_points.size()
	if count < 2:
		return -1
	var best := -1
	var best_d := (HIT_RADIUS * 0.9) * (HIT_RADIUS * 0.9)
	for i in range(count):
		var a := _uv_to_screen(uv_points[i])
		var b := _uv_to_screen(uv_points[(i + 1) % count])
		var mid := (a + b) * 0.5
		var d := pos.distance_squared_to(mid)
		if d <= best_d:
			best_d = d
			best = i
	return best


func _is_point_in_face(pos: Vector2) -> bool:
	if _face == null:
		return false
	var uv_points := _face.shown_uvs()
	if uv_points.size() < 3:
		return false
	var poly := PackedVector2Array()
	for uv in uv_points:
		poly.append(_uv_to_screen(uv))
	return Geometry2D.is_point_in_polygon(pos, poly)


func _find_nearest_uv_index(pos: Vector2) -> int:
	var uv_points := _face.shown_uvs()
	var best = -1
	var best_dist = HIT_RADIUS * HIT_RADIUS
	for i in range(uv_points.size()):
		var p = _uv_to_screen(uv_points[i])
		var d = p.distance_squared_to(pos)
		if d <= best_dist:
			best_dist = d
			best = i
	return best


func _uv_to_screen(uv: Vector2) -> Vector2:
	var canvas := _canvas_rect()
	var scale := _px_per_uv()
	return canvas.get_center() + (uv - _view_center) * scale


func _screen_to_uv(pos: Vector2) -> Vector2:
	var canvas := _canvas_rect()
	var scale := _px_per_uv()
	if scale <= 0.0:
		return _view_center
	return _view_center + (pos - canvas.get_center()) / scale


func _texture_source_rect() -> Rect2:
	if _texture == null:
		return Rect2()
	var texels := _texture.get_size()
	var vis := _visible_uv_rect()
	return Rect2(vis.position * texels, vis.size * texels)


func _grid_lines(axis: int) -> Array:
	var lines: Array = []
	if not snap_enabled or not is_finite(snap_step) or snap_step <= 0.0:
		return lines
	var vis := _visible_uv_rect()
	var low: float = vis.position[axis]
	var high: float = vis.end[axis]
	var pixels_per_unit: float = _px_per_uv()
	var spacing := snap_step
	if spacing * pixels_per_unit < MIN_GRID_SPACING:
		spacing = 1.0
		if snap_step >= 1.0 or pixels_per_unit < MIN_GRID_SPACING:
			return lines
	var first := int(ceilf(low / spacing - 0.000001))
	var last := int(floorf(high / spacing + 0.000001))
	for i in range(first, last + 1):
		var at := float(i) * spacing
		lines.append({"at": at, "unit": is_equal_approx(at, roundf(at))})
	return lines


func _grid_line_color(line: Dictionary) -> Color:
	return grid_unit_color if bool(line["unit"]) else grid_color


## Snap individual corner freely without clamping to initial bounds.
func _snapped_uv(uv: Vector2) -> Vector2:
	if not is_finite(snap_step) or snap_step <= 0.0:
		return uv
	return Vector2(roundf(uv.x / snap_step) * snap_step, roundf(uv.y / snap_step) * snap_step)
