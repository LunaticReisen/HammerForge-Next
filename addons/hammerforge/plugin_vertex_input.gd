@tool
class_name HFPluginVertexInput
extends RefCounted
## Vertex/edge mode pointer and shortcut dispatch extracted from plugin.gd.

const STOP := EditorPlugin.AFTER_GUI_INPUT_STOP
const PASS := EditorPlugin.AFTER_GUI_INPUT_PASS
# Preloaded under its global name so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const HFPluginVertexOps = preload("plugin_vertex_ops.gd")
@warning_ignore_restore("shadowed_global_identifier")
const HFKeymapType = preload("hf_keymap.gd")
const HFViewAxesType = preload("hf_view_axes.gd")
const HFVertexSystemType = preload("systems/hf_vertex_system.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")


static func handle(
	plugin: Object, event: InputEvent, root: Node, cam: Camera3D, pos: Vector2
) -> int:
	if plugin == null or event == null or root == null:
		return PASS
	var vs = root.vertex_system
	if not vs:
		return PASS
	var keymap = plugin.get("_keymap")

	# Open Blender-style M merge menu takes 1/2/3/4 and Esc ahead of submode keys
	var tb = plugin.get("_context_toolbar")
	if (
		tb != null
		and is_instance_valid(tb)
		and tb.has_method("is_merge_menu_open")
		and bool(tb.is_merge_menu_open())
		and event is InputEventKey
		and event.pressed
		and not event.echo
	):
		var mk := event as InputEventKey
		if mk.keycode == KEY_ESCAPE:
			tb.close_overlay_menu()
			return STOP
		if not mk.ctrl_pressed and not mk.alt_pressed and not mk.meta_pressed:
			var pick_idx := -1
			match mk.keycode:
				KEY_1, KEY_KP_1: pick_idx = 0
				KEY_2, KEY_KP_2: pick_idx = 1
				KEY_3, KEY_KP_3: pick_idx = 2
				KEY_4, KEY_KP_4: pick_idx = 3
			if pick_idx >= 0 and tb.has_method("trigger_merge_menu_index"):
				if bool(tb.trigger_merge_menu_index(pick_idx)):
					return STOP

	# Active drag / Blender-style G modal grab owns input ahead of idle shortcuts
	if plugin._vertex_drag_active and vs.is_dragging():
		if event is InputEventKey:
			var kev := event as InputEventKey
			if kev.keycode == KEY_SHIFT:
				if int(plugin.get("_vertex_drag_axis_lock")) == 0 and _tb_ground_plane_enabled(plugin):
					if str(plugin.get("_vertex_numeric_buffer")) == "":
						_apply_vertex_drag_update(plugin, root, cam, plugin.last_3d_mouse_pos, kev.pressed)
				return PASS
			if kev.pressed and not kev.echo:
				if kev.keycode == KEY_ESCAPE:
					_cancel_vertex_drag(plugin, root, cam)
					return STOP
				if kev.keycode in [KEY_ENTER, KEY_KP_ENTER]:
					_apply_numeric_to_vertex_drag(plugin, vs)
					_finish_vertex_drag(plugin, root, cam)
					return STOP
				if (
					not kev.ctrl_pressed
					and not kev.alt_pressed
					and not kev.meta_pressed
					and kev.keycode in [KEY_X, KEY_Y, KEY_Z]
				):
					_toggle_axis_lock(plugin, kev.keycode, kev.shift_pressed)
					var buf := str(plugin.get("_vertex_numeric_buffer"))
					var cur_lock := int(plugin.get("_vertex_drag_axis_lock"))
					if buf != "" and cur_lock in [HFVertexSystemType.DragAxisLock.X, HFVertexSystemType.DragAxisLock.Y, HFVertexSystemType.DragAxisLock.Z]:
						_apply_numeric_to_vertex_drag(plugin, vs)
						plugin._update_vertex_overlay(root, cam)
						plugin._update_hud_context()
						if plugin.has_method("update_overlays"):
							plugin.update_overlays()
					else:
						plugin._vertex_numeric_buffer = ""
						_apply_vertex_drag_update(plugin, root, cam, plugin.last_3d_mouse_pos, kev.shift_pressed)
					return STOP
				var cur_axis := int(plugin.get("_vertex_drag_axis_lock"))
				if (
					not kev.ctrl_pressed
					and not kev.alt_pressed
					and not kev.meta_pressed
					and cur_axis in [HFVertexSystemType.DragAxisLock.X, HFVertexSystemType.DragAxisLock.Y, HFVertexSystemType.DragAxisLock.Z]
				):
					if _handle_vertex_numeric_key(plugin, root, cam, vs, kev):
						return STOP
			return STOP
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_MIDDLE:
				return PASS
			if bool(plugin.get("_vertex_modal_grab")):
				if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
					_apply_numeric_to_vertex_drag(plugin, vs)
					_finish_vertex_drag(plugin, root, cam)
					return STOP
				if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
					_cancel_vertex_drag(plugin, root, cam)
					return STOP
			else:
				if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
					if plugin.is_canceled_vertex_drag_release(event):
						_cancel_vertex_drag(plugin, root, cam)
					else:
						_finish_vertex_drag(plugin, root, cam)
					return STOP
				if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
					_cancel_vertex_drag(plugin, root, cam)
					return STOP
			return STOP
		if event is InputEventMouseMotion:
			var mm := event as InputEventMouseMotion
			if (mm.button_mask & MOUSE_BUTTON_MASK_MIDDLE) != 0:
				return PASS
			if not bool(plugin.get("_vertex_modal_grab")) and (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
				_cancel_vertex_drag(plugin, root, cam)
				return PASS
			if str(plugin.get("_vertex_numeric_buffer")) == "":
				_apply_vertex_drag_update(plugin, root, cam, pos, mm.shift_pressed)
			return STOP

	# Keyboard shortcuts
	if event is InputEventKey and event.pressed:
		# Undo, Redo, Save and Run are Godot's, as in the router (#1617).
		if HFKeymapType.godot_editor_uses(event):
			return PASS
		if keymap and keymap.matches("toggle_shortcut_hud", event):
			HFPluginCommands.execute(plugin, "toggle_shortcut_hud")
			return STOP
		if keymap and keymap.matches("toggle_viewport_wireframe_overlay", event):
			HFPluginCommands.execute(plugin, "toggle_viewport_wireframe_overlay")
			return STOP
		if (
			event.keycode == KEY_F
			and not event.ctrl_pressed
			and not event.alt_pressed
			and not event.shift_pressed
			and not event.meta_pressed
		):
			if plugin.has_method("prepare_brush_focus_proxies"):
				plugin.prepare_brush_focus_proxies()
			return PASS
		# Escape exits vertex mode
		if event.keycode == KEY_ESCAPE:
			if plugin._vertex_drag_active:
				plugin._vertex_drag_active = false
				vs.cancel_drag()
				plugin._update_vertex_overlay(root, cam)
				return STOP
			if vs.has_selection():
				vs.clear_selection()
				plugin._update_vertex_overlay(root, cam)
				return STOP
			plugin._toggle_vertex_mode(root)
			return STOP
		# E toggles edge sub-mode (without modifiers)
		if keymap and keymap.matches("vertex_edge_mode", event):
			if vs.sub_mode == vs.VertexSubMode.VERTEX:
				vs.sub_mode = vs.VertexSubMode.EDGE
				vs.clear_selection()
			else:
				vs.sub_mode = vs.VertexSubMode.VERTEX
				vs.clear_selection()
			plugin._update_vertex_overlay(root, cam)
			plugin._update_hud_context()
			return STOP
		# M: open Blender-style Merge mini menu (falls back to center merge if toolbar unavailable)
		if keymap and keymap.matches("vertex_merge", event):
			var mtb = plugin.get("_context_toolbar")
			var is_edge_m: bool = int(vs.sub_mode) == int(vs.VertexSubMode.EDGE)
			var can_open_menu: bool = (
				mtb != null
				and is_instance_valid(mtb)
				and mtb.has_method("open_merge_menu")
				and vs.has_selection()
			)
			if can_open_menu:
				var e_cnt := 0
				if vs.selected_edges is Dictionary:
					for el in vs.selected_edges.values():
						if el is Array:
							e_cnt += (el as Array).size()
				mtb.open_merge_menu(is_edge_m, e_cnt, vs.get_selection_count())
			else:
				HFPluginVertexOps.merge_selected(plugin, root)
			return STOP
		# Ctrl+R: loop cut
		if keymap and keymap.matches("loop_cut", event):
			HFPluginCommands.execute(plugin, "loop_cut")
			return STOP
		# Shift+S: snap the selected vertices to the grid
		if keymap and keymap.matches("vertex_snap_to_grid", event):
			HFPluginVertexOps.snap_selected_to_grid(plugin, root)
			return STOP
		# Ctrl+E: split edge
		if keymap and keymap.matches("vertex_split_edge", event):
			HFPluginVertexOps.split_selected_edge(plugin, root)
			return STOP
		# Shift+J: force slice brush through 2 selected vertices (Plan B)
		if keymap and keymap.matches("vertex_force_slice", event):
			HFPluginVertexOps.force_slice_selected(plugin, root, cam)
			return STOP
		# J: connect 2 selected vertices on the same face or adjacent triangles (Plan A)
		if keymap and keymap.matches("vertex_connect", event):
			HFPluginVertexOps.connect_selected(plugin, root)
			plugin._update_vertex_overlay(root, cam)
			return STOP
		# Ctrl+X: dissolve selected redundant vertices/edges while keeping closed solid
		if keymap and keymap.matches("vertex_dissolve", event):
			HFPluginVertexOps.dissolve_selected(plugin, root)
			plugin._update_vertex_overlay(root, cam)
			return STOP
		# Ctrl+B: interactive 3D modal bevel
		if keymap and keymap.matches("bevel_edge", event):
			HFPluginCommands.execute(plugin, "bevel_edge")
			return STOP
		# K: interactive 3D knife cut
		if keymap and keymap.matches("knife_tool", event):
			HFPluginCommands.execute(plugin, "knife_tool")
			return STOP
		# With corners selected, Delete, G, the arrows and the turn keys edit them
		# rather than the whole brush (#1713).
		if vs.has_selection() and not vs.is_dragging():
			if (
				not event.ctrl_pressed
				and not event.alt_pressed
				and not event.shift_pressed
				and not event.meta_pressed
				and (
					event.keycode == KEY_G
					or (keymap and keymap.matches("face_push_pull", event))
				)
			):
				if _begin_modal_grab(plugin, root, cam, pos):
					return STOP
			if keymap and keymap.matches("delete", event):
				HFPluginVertexOps.delete_selected(plugin, root)
				return STOP
			if HFKeymapType.fixed_key(event) == "nudge" and not event.ctrl_pressed:
				var step: float = root.grid_snap if root.grid_snap > 0.0 else 1.0
				if event.alt_pressed:
					step *= 0.1
				var direction: Vector3
				if event.shift_pressed and (event.keycode == KEY_UP or event.keycode == KEY_DOWN):
					direction = Vector3.UP if event.keycode == KEY_UP else Vector3.DOWN
				else:
					direction = plugin._get_nudge_direction(event.keycode)
				var offset: Vector3 = direction * step
				if HFPluginVertexOps.nudge_selected(plugin, root, offset):
					if plugin.has_method("read_out_move"):
						plugin.read_out_move(HFViewAxesType.describe(offset))
				return STOP
			if keymap and keymap.matches("rotate_ccw", event):
				HFPluginVertexOps.turn_selected(plugin, root, 1)
				return STOP
			if keymap and keymap.matches("rotate_cw", event):
				HFPluginVertexOps.turn_selected(plugin, root, -1)
				return STOP

	# Mouse click — select or begin drag
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if vs.sub_mode == vs.VertexSubMode.EDGE:
				# Edge sub-mode: pick edges
				var edge_pick: Dictionary = vs.pick_edge(cam, pos)
				if edge_pick.is_empty():
					if not event.shift_pressed:
						vs.clear_selection()
					plugin._update_vertex_overlay(root, cam)
					return PASS
				var edge_brush = vs._find_brush(str(edge_pick.brush_id))
				if edge_brush != null and vs.brush_has_blend_paint(edge_brush):
					plugin._vertex_drag_active = false
					if root.has_signal("user_message"):
						root.emit_signal(
							"user_message",
							HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"),
							1
						)
					return STOP
				vs.select_edge(edge_pick.brush_id, edge_pick.edge, event.shift_pressed)
				# Begin drag using edge midpoint
				plugin._vertex_drag_active = true
				plugin._vertex_modal_grab = false
				plugin._vertex_drag_axis_lock = 0
				plugin._vertex_numeric_buffer = ""
				plugin._vertex_drag_start = pos
				vs.begin_drag(edge_pick.world_midpoint)
				if not vs.is_dragging():
					plugin._vertex_drag_active = false
				plugin._update_vertex_overlay(root, cam)
				if plugin.has_method("update_overlays"):
					plugin.update_overlays()
				return STOP
			# Vertex sub-mode: pick vertices
			var pick = vs.pick_vertex(cam, pos)
			if pick.is_empty():
				# Alt on a face or the grid adds a corner there (#1713).
				if event.alt_pressed:
					_add_corner_at(plugin, root, cam, pos)
					return STOP
				# A drag from empty space selects every corner in its box.
				if _begin_marquee(plugin, root, cam, event, pos):
					return STOP
				if not event.shift_pressed:
					vs.clear_selection()
				plugin._update_vertex_overlay(root, cam)
				return PASS
			var pick_brush = vs._find_brush(str(pick.brush_id))
			if pick_brush != null and vs.brush_has_blend_paint(pick_brush):
				plugin._vertex_drag_active = false
				if root.has_signal("user_message"):
					root.emit_signal(
						"user_message",
						HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"),
						1
					)
				return STOP
			if event.alt_pressed:
				# Just this brush's corner.
				vs.select_vertex(pick.brush_id, pick.vertex_index, event.shift_pressed)
				plugin._vertex_shared_count = 1
			elif event.ctrl_pressed:
				# Take the corner, and its partners, away; nothing is dragged.
				if (
					vs.selected_vertices.has(pick.brush_id)
					and ((vs.selected_vertices[pick.brush_id] as PackedInt32Array).has(
						pick.vertex_index
					))
				):
					vs.select_shared_corner(pick.brush_id, pick.vertex_index, true)
				plugin._update_vertex_overlay(root, cam)
				return STOP
			else:
				# Every selected brush's corner at this spot (#1713).
				plugin._vertex_shared_count = vs.select_shared_corner(
					pick.brush_id, pick.vertex_index, event.shift_pressed
				)
			# Begin drag
			plugin._vertex_drag_active = true
			plugin._vertex_modal_grab = false
			plugin._vertex_drag_axis_lock = 0
			plugin._vertex_numeric_buffer = ""
			plugin._vertex_drag_start = pos
			vs.begin_drag(pick.world_pos)
			if not vs.is_dragging():
				plugin._vertex_drag_active = false
			plugin._update_vertex_overlay(root, cam)
			if plugin.has_method("update_overlays"):
				plugin.update_overlays()
			return STOP
		# A canceled release means the OS/editor broke pointer capture. Restore the
		# pre-drag geometry instead of recording a partial move.
		if plugin.is_canceled_vertex_drag_release(event) and plugin._vertex_drag_active:
			plugin._vertex_drag_active = false
			vs.cancel_drag()
			plugin._update_vertex_overlay(root, cam)
			return STOP
		if plugin._vertex_marquee_active:
			_end_marquee(plugin, root, cam, pos)
			return STOP
		# Mouse release — end drag
		if plugin._vertex_drag_active:
			plugin._vertex_drag_active = false
			var snapshots = vs.end_drag()
			if not snapshots.is_empty() and plugin.undo_redo_manager:
				plugin._commit_vertex_move(root, snapshots)
			plugin._update_vertex_overlay(root, cam)
			return STOP

	# Right click cancels drag
	if (
		event is InputEventMouseButton
		and event.button_index == MOUSE_BUTTON_RIGHT
		and event.pressed
		and plugin._vertex_drag_active
	):
		plugin._vertex_drag_active = false
		vs.cancel_drag()
		plugin._update_vertex_overlay(root, cam)
		return STOP

	# Mouse motion — update hover (active drags are handled above)
	if event is InputEventMouseMotion:
		if plugin._vertex_marquee_active:
			plugin._update_marquee_overlay(plugin._vertex_marquee_start, pos, true)
			return STOP
		if vs.sub_mode == vs.VertexSubMode.EDGE:
			vs.update_edge_hover(cam, pos)
		else:
			vs.update_hover(cam, pos)
		plugin._update_vertex_overlay(root, cam)

	return PASS


static func _tb_ground_plane_enabled(plugin: Object) -> bool:
	var prefs = plugin.get("_user_prefs") if plugin != null else null
	return prefs != null and bool(prefs.get_pref("vertex_drag_ground_plane", false))


static func effective_vertex_axis_lock(plugin: Object, root: Node, shift_held: bool) -> int:
	if plugin != null:
		var modal_lock := int(plugin.get("_vertex_drag_axis_lock"))
		if modal_lock != 0:
			return modal_lock
	if root != null and root.get("input_state") != null:
		var state_lock := int(root.input_state.axis_lock)
		if state_lock != 0:
			return state_lock
	if _tb_ground_plane_enabled(plugin):
		return HFVertexSystemType.DragAxisLock.Y if shift_held else HFVertexSystemType.DragAxisLock.PLANE_XZ
	return HFVertexSystemType.DragAxisLock.NONE


static func _toggle_axis_lock(plugin: Object, keycode: int, shift_pressed: bool) -> bool:
	var target := 0
	match keycode:
		KEY_X:
			target = HFVertexSystemType.DragAxisLock.PLANE_YZ if shift_pressed else HFVertexSystemType.DragAxisLock.X
		KEY_Y:
			target = HFVertexSystemType.DragAxisLock.PLANE_XZ if shift_pressed else HFVertexSystemType.DragAxisLock.Y
		KEY_Z:
			target = HFVertexSystemType.DragAxisLock.PLANE_XY if shift_pressed else HFVertexSystemType.DragAxisLock.Z
		_:
			return false
	var cur := int(plugin.get("_vertex_drag_axis_lock"))
	plugin._vertex_drag_axis_lock = 0 if cur == target else target
	return true


static func _begin_modal_grab(plugin: Object, root: Node, cam: Camera3D, pos: Vector2) -> bool:
	var vs = root.vertex_system
	for bid in vs.selected_vertices.keys():
		var b = vs._find_brush(str(bid))
		if b != null and vs.brush_has_blend_paint(b):
			if root.has_signal("user_message"):
				root.emit_signal(
					"user_message",
					HFTranslationType.t("Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"),
					1
				)
			return false
	var anchor: Vector3 = vs.get_selection_centroid()
	plugin._vertex_drag_active = true
	plugin._vertex_modal_grab = true
	plugin._vertex_drag_axis_lock = 0
	plugin._vertex_numeric_buffer = ""
	plugin._vertex_drag_start = pos
	vs.begin_drag(anchor)
	if not vs.is_dragging():
		_reset_vertex_drag_flags(plugin)
		return false
	plugin._update_vertex_overlay(root, cam)
	plugin._update_hud_context()
	if plugin.has_method("update_overlays"):
		plugin.update_overlays()
	return true


static func _apply_vertex_drag_update(
	plugin: Object, root: Node, cam: Camera3D, pos: Vector2, shift_held: bool
) -> void:
	var vs = root.vertex_system
	var lock := effective_vertex_axis_lock(plugin, root, shift_held)
	vs.drag_to(cam, plugin._vertex_drag_start, pos, lock)
	plugin._update_vertex_overlay(root, cam)
	plugin._update_hud_context()
	if plugin.has_method("update_overlays"):
		plugin.update_overlays()


static func _handle_vertex_numeric_key(
	plugin: Object, root: Node, cam: Camera3D, vs, kev: InputEventKey
) -> bool:
	var buf := str(plugin.get("_vertex_numeric_buffer"))
	var kc := kev.keycode
	var digit := -1
	if kc >= KEY_0 and kc <= KEY_9:
		digit = kc - KEY_0
	elif kc >= KEY_KP_0 and kc <= KEY_KP_9:
		digit = kc - KEY_KP_0
	if digit >= 0:
		buf += str(digit)
	elif kc in [KEY_PERIOD, KEY_KP_PERIOD] and not buf.contains("."):
		buf += "."
	elif kc in [KEY_MINUS, KEY_KP_SUBTRACT]:
		if buf.begins_with("-"):
			buf = buf.substr(1)
		else:
			buf = "-" + buf
	elif kc == KEY_BACKSPACE and buf.length() > 0:
		buf = buf.substr(0, buf.length() - 1)
	else:
		return false
	plugin._vertex_numeric_buffer = buf
	if buf == "":
		_apply_vertex_drag_update(plugin, root, cam, plugin.last_3d_mouse_pos, kev.shift_pressed)
		return true
	if buf.is_valid_float():
		_apply_numeric_to_vertex_drag(plugin, vs)
	plugin._update_vertex_overlay(root, cam)
	plugin._update_hud_context()
	if plugin.has_method("update_overlays"):
		plugin.update_overlays()
	return true


static func _apply_numeric_to_vertex_drag(plugin: Object, vs) -> void:
	var buf := str(plugin.get("_vertex_numeric_buffer"))
	if buf == "" or not buf.is_valid_float():
		return
	var lock := int(plugin.get("_vertex_drag_axis_lock"))
	var axis_vec := HFVertexSystemType._axis_lock_vector(lock)
	if axis_vec == Vector3.ZERO:
		return
	vs.update_drag_absolute(axis_vec * float(buf))


static func _finish_vertex_drag(plugin: Object, root: Node, cam: Camera3D) -> void:
	var vs = root.vertex_system
	_reset_vertex_drag_flags(plugin)
	var snapshots = vs.end_drag()
	if not snapshots.is_empty() and plugin.undo_redo_manager:
		plugin._commit_vertex_move(root, snapshots)
	plugin._update_vertex_overlay(root, cam)
	plugin._update_hud_context()
	if plugin.has_method("update_overlays"):
		plugin.update_overlays()


static func _cancel_vertex_drag(plugin: Object, root: Node, cam: Camera3D) -> void:
	var vs = root.vertex_system
	_reset_vertex_drag_flags(plugin)
	vs.cancel_drag()
	plugin._update_vertex_overlay(root, cam)
	plugin._update_hud_context()
	if plugin.has_method("update_overlays"):
		plugin.update_overlays()


static func _reset_vertex_drag_flags(plugin: Object) -> void:
	plugin._vertex_drag_active = false
	plugin._vertex_modal_grab = false
	plugin._vertex_drag_axis_lock = 0
	plugin._vertex_numeric_buffer = ""


## How far the pointer has to travel before a press on empty space is a box.
const MARQUEE_PX := 4.0


## A press on empty space in vertex mode starts a box over the corners: Shift
## adds what it holds and Ctrl takes it away. Over a brush that is not a corner
## the press goes on to Godot, which picks the brush to edit. True when a box
## began.
static func _begin_marquee(
	plugin: Object, root: Node, cam: Camera3D, event: InputEventMouseButton, pos: Vector2
) -> bool:
	if root.has_method("pick_face") and not root.pick_face(cam, pos).is_empty():
		return false
	plugin._vertex_marquee_active = true
	plugin._vertex_marquee_start = pos
	plugin._vertex_marquee_mode = 1 if event.shift_pressed else (2 if event.ctrl_pressed else 0)
	return true


static func _end_marquee(plugin: Object, root: Node, cam: Camera3D, pos: Vector2) -> void:
	var vs = root.vertex_system
	plugin._vertex_marquee_active = false
	plugin._update_marquee_overlay(Vector2.ZERO, Vector2.ZERO, false)
	var start: Vector2 = plugin._vertex_marquee_start
	if start.distance_to(pos) < MARQUEE_PX:
		if int(plugin._vertex_marquee_mode) == 0:
			vs.clear_selection()
	else:
		vs.select_in_rect(cam, Rect2(start, pos - start).abs(), int(plugin._vertex_marquee_mode))
	plugin._update_vertex_overlay(root, cam)
	plugin._update_hud_context()


## Add a corner where an Alt click lands: one grid step out from the face of a
## selected brush it lands on, or on the grid for the one brush selected.
static func _add_corner_at(plugin: Object, root: Node, cam: Camera3D, pos: Vector2) -> void:
	var vs = root.vertex_system
	var step: float = root.grid_snap if root.grid_snap > 0.0 else 1.0
	var hit: Dictionary = root.pick_face(cam, pos) if root.has_method("pick_face") else {}
	var brush = hit.get("brush", null)
	var selected: Array = vs._get_selected_brushes()
	if brush != null and selected.has(brush):
		var face = brush.faces[int(hit.get("face_idx", 0))]
		var normal: Vector3 = face.normal_through(brush.global_transform.basis)
		var on: Vector3 = root._snap_point(hit.get("position", Vector3.ZERO))
		HFPluginVertexOps.add_corner(plugin, root, str(brush.brush_id), on + normal * step)
		return
	if selected.size() != 1:
		root.emit_signal(
			"user_message",
			"Add Vertex: Alt+click a face of a selected brush, or select one brush",
			1
		)
		return
	var ground: Dictionary = root._raycast(cam, pos) if root.has_method("_raycast") else {}
	if ground.get("position") is Vector3:
		HFPluginVertexOps.add_corner(
			plugin, root, str(selected[0].brush_id), root._snap_point(ground["position"])
		)
