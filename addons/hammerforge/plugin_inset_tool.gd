@tool
class_name HFPluginInsetTool
extends RefCounted
## Blender-style 2-stage 3D viewport visual Inset tool (no modal popup).
## Stage 1: Drag inset border distance (supports grid snap & numeric typing).
## Stage 2: Drag recess/extrude depth (with convex split frame preview).

const DraftBrushType = preload("brush_instance.gd")
const HFModelingOpsType = preload("hf_modeling_ops.gd")
const HFUndoHelperType = preload("undo_helper.gd")
const HFTranslationType = preload("hf_translation.gd")

var active: bool = false
var stage: int = 1  # 1 = inset distance, 2 = depth
var inset_dist: float = 0.25
var depth: float = 0.0
var split_convex_recess: bool = true
var typed_buf: String = ""

var _brush: DraftBrushType = null
var _face_index: int = -1
var _world_verts: PackedVector3Array = PackedVector3Array()
var _world_center: Vector3 = Vector3.ZERO
var _world_normal: Vector3 = Vector3.UP
var _max_inset: float = 2.0
var _start_mouse: Vector2 = Vector2.ZERO
var _start_inset: float = 0.25
var _stage2_mouse_y: float = 0.0
var _preview_mi: MeshInstance3D = null
var _preview_mesh: ImmediateMesh = null
var _preview_mat: StandardMaterial3D = null


func start(
	plugin: Object,
	root: Node3D,
	brush: DraftBrushType,
	face_index: int,
	_camera: Camera3D = null,
	mouse_pos: Vector2 = Vector2.ZERO
) -> bool:
	cancel(plugin)
	if root == null or brush == null or not is_instance_valid(brush):
		return false
	if face_index < 0 or face_index >= brush.faces.size():
		return false
	var face = brush.faces[face_index]
	if face == null or face.local_verts.size() < 3:
		return false

	_brush = brush
	_face_index = face_index
	var xf: Transform3D = brush.global_transform if brush.is_inside_tree() else brush.transform
	_world_verts = PackedVector3Array()
	_world_center = Vector3.ZERO
	for v in face.local_verts:
		var wv: Vector3 = xf * v
		_world_verts.append(wv)
		_world_center += wv
	_world_center /= float(_world_verts.size())
	_world_normal = (xf.basis * face.normal).normalized()
	if _world_normal.is_zero_approx():
		_world_normal = Vector3.UP

	var min_r := INF
	for wv in _world_verts:
		min_r = minf(min_r, wv.distance_to(_world_center))
	_max_inset = maxf(0.05, min_r * 0.85)
	inset_dist = clampf(0.25, 0.02, _max_inset)
	depth = 0.0
	typed_buf = ""
	stage = 1
	active = true
	_start_mouse = mouse_pos
	_start_inset = inset_dist

	_ensure_preview_node(root)
	_redraw_preview()
	if plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()
	return true


func cancel(plugin: Object = null) -> void:
	var was_active := active
	active = false
	stage = 1
	typed_buf = ""
	_brush = null
	_face_index = -1
	_world_verts = PackedVector3Array()
	if _preview_mi and is_instance_valid(_preview_mi):
		if _preview_mi.get_parent():
			_preview_mi.get_parent().remove_child(_preview_mi)
		_preview_mi.free()
	_preview_mi = null
	_preview_mesh = null
	if was_active and plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


func handle_input(
	plugin: Object, event: InputEvent, root: Node3D, _camera: Camera3D, mouse_pos: Vector2
) -> int:
	if not active:
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	if event is InputEventKey:
		var kev := event as InputEventKey
		if kev.pressed and not kev.echo:
			if kev.keycode == KEY_ESCAPE:
				cancel(plugin)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if kev.keycode == KEY_ENTER or kev.keycode == KEY_KP_ENTER:
				if stage == 1:
					_advance_to_stage_2(plugin, mouse_pos)
				else:
					commit(plugin, root)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			if _handle_numeric_key(kev):
				_redraw_preview()
				if plugin and plugin.has_method("_update_hud_context"):
					plugin._update_hud_context()
				return EditorPlugin.AFTER_GUI_INPUT_STOP

	if event is InputEventMouseMotion:
		var mot := event as InputEventMouseMotion
		var snap_step := _snap_step(root, mot.is_command_or_control_pressed())
		if typed_buf == "":
			if stage == 1:
				var dy := _start_mouse.y - mot.position.y
				var raw := clampf(_start_inset + dy * 0.004, 0.02, _max_inset)
				if snap_step > 0.0:
					raw = clampf(roundf(raw / snap_step) * snap_step, 0.02, _max_inset)
				inset_dist = raw
			else:
				var dy := _stage2_mouse_y - mot.position.y
				var raw_d := clampf(dy * 0.006, -4.0, 4.0)
				if snap_step > 0.0:
					raw_d = clampf(roundf(raw_d / snap_step) * snap_step, -4.0, 4.0)
				depth = raw_d
			_redraw_preview()
			if plugin and plugin.has_method("_update_hud_context"):
				plugin._update_hud_context()
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			cancel(plugin)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			if stage == 1:
				_advance_to_stage_2(plugin, mb.position)
			else:
				commit(plugin, root)
			return EditorPlugin.AFTER_GUI_INPUT_STOP

	return EditorPlugin.AFTER_GUI_INPUT_PASS


func commit(plugin: Object, root: Node3D) -> Dictionary:
	if not active or root == null or _brush == null or not is_instance_valid(_brush):
		cancel(plugin)
		return {"ok": false, "message": "Inset: invalid state"}

	var bid := str(_brush.brush_id)
	var fidx := _face_index
	var dist_val := clampf(inset_dist, 0.01, _max_inset)
	var depth_val := depth
	var convex_val := split_convex_recess

	var before := {}
	if plugin and plugin.has_method("_get_undo_redo") and root.has_method("capture_state"):
		before = root.capture_state()

	var res := HFModelingOpsType.inset_face_recess_convex(
		root, bid, fidx, dist_val, depth_val, convex_val
	)
	if bool(res.get("ok", false)):
		if not before.is_empty() and plugin and plugin.has_method("_get_undo_redo"):
			HFUndoHelperType.commit_completed(
				plugin._get_undo_redo(), root, "Inset Face", before, Callable(plugin, "_record_history")
			)
		elif plugin and plugin.has_method("_record_history"):
			plugin._record_history("Inset Face")
	if plugin and plugin.get("dock"):
		plugin.dock.show_toast(
			HFTranslationType.t(str(res.get("message", ""))),
			0 if bool(res.get("ok", false)) else 1
		)
	cancel(plugin)
	return res


func get_hud_text() -> String:
	if not active:
		return ""
	var suffix := (" [%s]" % typed_buf) if typed_buf != "" else ""
	if stage == 1:
		return "%s: %.2fm%s · LMB: %s · RMB/Esc: %s" % [
			HFTranslationType.t("Inset"),
			inset_dist,
			suffix,
			HFTranslationType.t("Depth"),
			HFTranslationType.t("Cancel"),
		]
	return "%s: %.2fm%s · LMB: %s · RMB/Esc: %s" % [
		HFTranslationType.t("Depth"),
		depth,
		suffix,
		HFTranslationType.t("Confirm"),
		HFTranslationType.t("Cancel"),
	]


func _advance_to_stage_2(plugin: Object, mouse_pos: Vector2) -> void:
	stage = 2
	typed_buf = ""
	_stage2_mouse_y = mouse_pos.y
	_redraw_preview()
	if plugin and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


func _handle_numeric_key(kev: InputEventKey) -> bool:
	var ch := ""
	if kev.keycode >= KEY_0 and kev.keycode <= KEY_9:
		ch = str(kev.keycode - KEY_0)
	elif kev.keycode >= KEY_KP_0 and kev.keycode <= KEY_KP_9:
		ch = str(kev.keycode - KEY_KP_0)
	elif kev.keycode == KEY_PERIOD or kev.keycode == KEY_KP_PERIOD:
		if not typed_buf.contains("."):
			ch = "."
	elif kev.keycode == KEY_MINUS or kev.keycode == KEY_KP_SUBTRACT:
		if typed_buf.is_empty():
			ch = "-"
	elif kev.keycode == KEY_BACKSPACE:
		if not typed_buf.is_empty():
			typed_buf = typed_buf.left(typed_buf.length() - 1)
			_apply_typed_buf()
		return true
	else:
		return false

	if ch == "":
		return true
	typed_buf += ch
	_apply_typed_buf()
	return true


func _apply_typed_buf() -> void:
	if typed_buf == "" or typed_buf == "-" or typed_buf == ".":
		return
	var val := typed_buf.to_float()
	if stage == 1:
		inset_dist = clampf(absf(val), 0.02, _max_inset)
	else:
		depth = clampf(val, -4.0, 4.0)


func _snap_step(root: Node3D, ctrl_held: bool) -> float:
	if ctrl_held or root == null:
		return 0.0
	var g := float(root.get("grid_snap")) if "grid_snap" in root else 0.5
	if not is_finite(g) or g <= 0.0:
		return 0.0
	return maxf(0.02, g * 0.25)


func _ensure_preview_node(root: Node3D) -> void:
	if _preview_mi and is_instance_valid(_preview_mi):
		return
	_preview_mesh = ImmediateMesh.new()
	_preview_mi = MeshInstance3D.new()
	_preview_mi.name = "_HFInsetPreview"
	_preview_mi.mesh = _preview_mesh
	_preview_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _preview_mat == null:
		_preview_mat = StandardMaterial3D.new()
		_preview_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_preview_mat.albedo_color = Color(0.22, 0.82, 1.0, 0.95)
		_preview_mat.no_depth_test = true
	_preview_mi.material_override = _preview_mat
	root.add_child(_preview_mi)
	_preview_mi.owner = null


func _redraw_preview() -> void:
	if _preview_mesh == null or _world_verts.size() < 3:
		return
	var inner: PackedVector3Array = _inset_world_verts(inset_dist)
	var depth_vec := _world_normal * depth
	var offset_eps := _world_normal * 0.004

	_preview_mesh.clear_surfaces()
	_preview_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var n := _world_verts.size()
	for i in n:
		var nxt := (i + 1) % n
		# Outer border
		_preview_mesh.surface_add_vertex(_world_verts[i] + offset_eps)
		_preview_mesh.surface_add_vertex(_world_verts[nxt] + offset_eps)
		# Inner inset border at depth
		_preview_mesh.surface_add_vertex(inner[i] + depth_vec + offset_eps)
		_preview_mesh.surface_add_vertex(inner[nxt] + depth_vec + offset_eps)
		# Side bevel/extrude edges or convex split corner lines
		if absf(depth) > 0.001:
			_preview_mesh.surface_add_vertex(inner[i] + offset_eps)
			_preview_mesh.surface_add_vertex(inner[i] + depth_vec + offset_eps)
		if split_convex_recess and depth < -0.001:
			_preview_mesh.surface_add_vertex(_world_verts[i] + offset_eps)
			_preview_mesh.surface_add_vertex(inner[i] + offset_eps)
	_preview_mesh.surface_end()


func _inset_world_verts(dist: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for v in _world_verts:
		var d := v - _world_center
		var len_d := d.length()
		var ratio := maxf(0.05, (len_d - dist) / maxf(len_d, 0.0001))
		out.append(_world_center + d * ratio)
	return out
