@tool
class_name HFBlendPaintTool
extends RefCounted
## 3D viewport Source 2-style vertex-color Blend Paint tool.
##
## Works directly on quad DraftBrush faces:
## - First stroke auto-creates a flat zero-displacement subdivision (default 8x8, power=3)
##   so the brush silhouette and collision stay untouched.
## - Writes RGBA vertex weights into `HFDisplacementData.blend_colors` (Base = 1-(R+G+B),
##   R/G/B layers), immediately visible in Draft preview and baked identically to ARRAY_COLOR.
## - Supports Shift erase back to Base, 1-4 channel switching, Ctrl+Wheel / [ ] radius resize,
##   Weight Heatmap preview, Reset, and single-step Undo/Redo per stroke.

const HFBlendMaterialHelperType = preload("hf_blend_material_helper.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFPluginToolModesType = preload("../plugin_tool_modes.gd")
const FaceDataType = preload("../face_data.gd")

const MIN_RADIUS := 0.2
const MAX_RADIUS := 12.0
const CURSOR_NODE_NAME := "_HFBlendPaintCursor"
const CURSOR_SEGMENTS := 40

var active: bool = false
var active_channel: int = 1  # 0=Base, 1=R, 2=G, 3=B
var radius: float = 1.5
var strength: float = 0.65
var hardness: float = 0.5
var subdiv_power: int = 3  # 2=4x4, 3=8x8, 4=16x16
var weight_preview: bool = false

var _stroking: bool = false
var _stroke_before: Dictionary = {}  # brush_id -> geometry_state()
var _stroke_brushes: Dictionary = {}  # brush_id -> DraftBrush
var _cursor_node: MeshInstance3D = null
var _cursor_mesh: ImmediateMesh = null
var _cursor_mat: StandardMaterial3D = null
var _last_hover_brush: Node3D = null
var _last_hover_face_idx: int = -1
var _last_hover_pos: Vector3 = Vector3.ZERO
var _last_hover_normal: Vector3 = Vector3.UP
var _shift_held: bool = false
var _active_blend_mat: ShaderMaterial = null
var _warned_carved_brush_ids: Dictionary = {}
var _suspended_carved_brushes: Array[Node3D] = []
var _stroke_plugin: Object = null


func set_active(enabled: bool, root: Node = null, plugin: Object = null) -> void:
	if active == enabled:
		if not enabled:
			_hide_cursor()
		return
	active = enabled
	_warned_carved_brush_ids.clear()
	if not active:
		if _stroking:
			end_stroke(plugin, root)
		if weight_preview:
			set_weight_preview(false, root)
		_resume_suspended_brushes(root)
		_hide_cursor()
		_last_hover_brush = null
		_last_hover_face_idx = -1
		var p_restore: Object = plugin if plugin != null else _stroke_plugin
		_stroke_plugin = null
		if (
			p_restore != null
			and p_restore.get("_vertex_mode") != true
			and p_restore.has_method("_sync_vertex_gizmo_visibility")
		):
			p_restore._sync_vertex_gizmo_visibility(false)
	else:
		_stroke_plugin = plugin
		var active_mat := get_active_blend_material(root)
		if active_mat != null:
			var info := HFBlendMaterialHelperType.get_slot_info(active_mat, active_channel)
			if active_channel == 0 or info.get("texture") == null:
				active_channel = pick_default_paint_channel(active_mat)
		elif active_channel == 0:
			active_channel = 1
		_sync_weight_preview_for_level(root)


func pick_default_paint_channel(mat: ShaderMaterial) -> int:
	if mat == null:
		return 1
	for ch in [1, 2, 3]:
		var info := HFBlendMaterialHelperType.get_slot_info(mat, ch)
		if info.get("texture") != null:
			return ch
	return 1


func _resume_suspended_brushes(root: Node) -> void:
	if root != null and root.get("subtract_preview") != null:
		var sp = root.subtract_preview
		if sp.has_method("resume_brush"):
			for b in _suspended_carved_brushes:
				if b != null and is_instance_valid(b):
					sp.resume_brush(b)
	_suspended_carved_brushes.clear()


func cleanup(root: Node = null) -> void:
	if _stroking:
		_stroking = false
		_stroke_before.clear()
		_stroke_brushes.clear()
	if weight_preview and root != null:
		set_weight_preview(false, root)
	_resume_suspended_brushes(root)
	_warned_carved_brush_ids.clear()
	if _cursor_node and is_instance_valid(_cursor_node):
		if _cursor_node.get_parent():
			_cursor_node.get_parent().remove_child(_cursor_node)
		_cursor_node.queue_free()
	_cursor_node = null
	_cursor_mesh = null
	_cursor_mat = null
	var p_restore: Object = _stroke_plugin
	_stroke_plugin = null
	active = false
	if (
		p_restore != null
		and p_restore.get("_vertex_mode") != true
		and p_restore.has_method("_sync_vertex_gizmo_visibility")
	):
		p_restore._sync_vertex_gizmo_visibility(false)


func set_channel(ch: int) -> void:
	active_channel = clampi(ch, 0, 3)


func set_radius(r: float) -> void:
	radius = clampf(r, MIN_RADIUS, MAX_RADIUS)
	if active and _cursor_node and _cursor_node.visible:
		_draw_cursor(_last_hover_pos, _last_hover_normal, _shift_held)


func set_strength(s: float) -> void:
	strength = clampf(s, 0.05, 1.0)


func set_hardness(h: float) -> void:
	hardness = clampf(h, 0.0, 1.0)


func set_active_blend_material(mat: ShaderMaterial) -> void:
	_active_blend_mat = mat


func get_active_blend_material(root: Node = null) -> ShaderMaterial:
	if _active_blend_mat != null and is_instance_valid(_active_blend_mat):
		return _active_blend_mat
	if root != null and root.get("material_manager") != null:
		for m in root.material_manager.materials:
			if m is ShaderMaterial and HFBlendMaterialHelperType.is_blend_material(m as Material):
				return m as ShaderMaterial
	return null


func set_weight_preview(enabled: bool, root: Node = null) -> void:
	weight_preview = enabled
	_sync_weight_preview_for_level(root)


func _sync_weight_preview_for_level(root: Node) -> void:
	var mats: Array = []
	if _active_blend_mat != null and is_instance_valid(_active_blend_mat):
		mats.append(_active_blend_mat)
	if root != null and root.get("material_manager") != null:
		for m in root.material_manager.materials:
			if m != null and not mats.has(m):
				mats.append(m)
	HFBlendMaterialHelperType.set_weight_preview_on_materials(mats, weight_preview)


## Core paint operation at a world-space point on a quad brush face.
## Auto-creates a flat zero-displacement grid if the face has none yet.
func paint_at_world(
	brush: Node3D,
	face_index: int,
	world_hit: Vector3,
	erase: bool = false
) -> bool:
	if brush == null or not is_instance_valid(brush):
		return false
	if not world_hit.is_finite() or radius <= 0.0:
		return false
	var faces: Array = brush.get("faces") if brush.get("faces") is Array else []
	if face_index < 0 or face_index >= faces.size():
		return false
	var face = faces[face_index]
	if face == null or face.local_verts.size() != 4:
		return false

	# Auto zero-displacement subdivision on first stroke (preserves silhouette & collision).
	if face.displacement == null:
		var disp := HFDisplacementData.new()
		disp.init_flat(clampi(subdiv_power, 2, 4))
		face.displacement = disp
	var disp_data: HFDisplacementData = face.displacement
	disp_data.ensure_blend_colors()

	var d: int = disp_data.get_dim()
	var corners: Array[Vector3] = [
		face.local_verts[0], face.local_verts[1], face.local_verts[3], face.local_verts[2]
	]
	var basis: Basis = brush.global_transform.basis
	var origin: Vector3 = brush.global_transform.origin
	var modified := false
	var eff_erase := erase or active_channel == 0
	var inner_ratio := clampf(hardness * 0.85, 0.0, 0.85)

	for row in range(d):
		for col in range(d):
			var local_pos: Vector3 = disp_data.get_displaced_position(row, col, corners, face.normal)
			var global_pos: Vector3 = origin + basis * local_pos
			var dist: float = global_pos.distance_to(world_hit)
			if dist > radius:
				continue
			var t := clampf(dist / radius, 0.0, 1.0)
			var falloff := 1.0
			if t > inner_ratio:
				var edge_t := (t - inner_ratio) / maxf(1.0 - inner_ratio, 0.001)
				falloff = 1.0 - smoothstep(0.0, 1.0, edge_t)
			var amount := clampf(strength * falloff * 0.45, 0.0, 1.0)
			if amount <= 0.0005:
				continue

			var cur := disp_data.get_blend_color(row, col)
			var r := cur.r
			var g := cur.g
			var b := cur.b
			if eff_erase:
				var keep := 1.0 - amount
				r *= keep
				g *= keep
				b *= keep
			else:
				match active_channel:
					1:
						r = lerpf(r, 1.0, amount)
						g *= 1.0 - amount * 0.5
						b *= 1.0 - amount * 0.5
					2:
						g = lerpf(g, 1.0, amount)
						r *= 1.0 - amount * 0.5
						b *= 1.0 - amount * 0.5
					3:
						b = lerpf(b, 1.0, amount)
						r *= 1.0 - amount * 0.5
						g *= 1.0 - amount * 0.5
				var total := r + g + b
				if total > 1.0:
					var inv := 1.0 / total
					r *= inv
					g *= inv
					b *= inv

			disp_data.set_blend_color(row, col, Color(r, g, b, 1.0))
			modified = true

	if modified:
		if brush.has_method("rebuild_preview"):
			brush.rebuild_preview()
		if "geometry_dirty" in brush:
			brush.geometry_dirty = true
	return modified


func reset_face_weights(brush: Node3D, face_index: int) -> bool:
	if brush == null or not is_instance_valid(brush):
		return false
	var faces: Array = brush.get("faces") if brush.get("faces") is Array else []
	if face_index < 0 or face_index >= faces.size():
		return false
	var face = faces[face_index]
	if face == null or face.displacement == null:
		return false
	var disp: HFDisplacementData = face.displacement
	var count: int = disp.get_vertex_count()
	disp.blend_colors = PackedColorArray()
	disp.blend_colors.resize(count)
	disp.blend_colors.fill(Color(0.0, 0.0, 0.0, 1.0))
	disp.alphas = PackedFloat32Array()
	disp.alphas.resize(count)
	disp.alphas.fill(0.0)
	if brush.has_method("rebuild_preview"):
		brush.rebuild_preview()
	if "geometry_dirty" in brush:
		brush.geometry_dirty = true
	return true


func reset_selected_or_hovered(plugin: Object, root: Node) -> bool:
	var targets: Array = []
	if plugin != null and plugin.get("hf_selection") is Array:
		for node in plugin.hf_selection:
			if node is Node3D and is_instance_valid(node) and node.get("faces") is Array:
				targets.append(node)
	if targets.is_empty() and _last_hover_brush != null and is_instance_valid(_last_hover_brush):
		targets.append(_last_hover_brush)
	if targets.is_empty():
		return false

	var before_states: Dictionary = {}
	var after_states: Dictionary = {}
	var target_map: Dictionary = {}
	var changed := false
	for brush in targets:
		var bid := _brush_key(brush)
		var snap: Dictionary = brush.geometry_state() if brush.has_method("geometry_state") else {}
		var faces: Array = brush.faces
		var brush_changed := false
		for fi in range(faces.size()):
			var f = faces[fi]
			if f != null and f.displacement != null and f.displacement.has_blend_weights():
				if brush == _last_hover_brush and targets.size() == 1 and _last_hover_face_idx >= 0:
					if fi != _last_hover_face_idx:
						continue
				if reset_face_weights(brush, fi):
					brush_changed = true
		if brush_changed:
			changed = true
			if not snap.is_empty():
				before_states[bid] = snap
				after_states[bid] = brush.geometry_state()
				target_map[bid] = brush
	if changed and root != null and root.has_method("mark_dirty_for_bake"):
		for brush in target_map.values():
			root.mark_dirty_for_bake(brush)
	if changed and plugin != null and plugin.get("undo_redo_manager") != null and not before_states.is_empty():
		_commit_undo(plugin.undo_redo_manager, "Reset Blend Weights", target_map, before_states, after_states, root)
	return changed


func handle_input(
	plugin: Object, event: InputEvent, root: Node, camera: Camera3D, pos: Vector2
) -> int:
	if not active or root == null:
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	# Hotkeys while Blend Paint is active
	if event is InputEventKey and not (event as InputEventKey).echo:
		var kev := event as InputEventKey
		if kev.keycode == KEY_SHIFT:
			_shift_held = kev.pressed
			if _cursor_node and _cursor_node.visible:
				_draw_cursor(_last_hover_pos, _last_hover_normal, _shift_held)
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		if kev.pressed:
			var no_mods := (
				not kev.ctrl_pressed
				and not kev.alt_pressed
				and not kev.shift_pressed
				and not kev.meta_pressed
			)
			match kev.keycode:
				KEY_ESCAPE:
					if _stroking:
						end_stroke(plugin, root)
					if plugin and plugin.has_method("set_edit_submode"):
						plugin.set_edit_submode("object", root)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_T:
					if no_mods:
						if _stroking:
							end_stroke(plugin, root)
						if plugin and plugin.has_method("set_edit_submode"):
							plugin.set_edit_submode("object", root)
						return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_B:
					if no_mods:
						if _stroking:
							end_stroke(plugin, root)
						if plugin and plugin.has_method("set_edit_submode"):
							plugin.set_edit_submode("object", root)
						if plugin:
							HFPluginToolModesType.switch_to_tool(plugin, 0)
						return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_V:
					if no_mods:
						if _stroking:
							end_stroke(plugin, root)
						if plugin and plugin.has_method("set_edit_submode"):
							plugin.set_edit_submode("object", root)
						return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_1:
					set_channel(0)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_2:
					set_channel(1)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_3:
					set_channel(2)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_4:
					set_channel(3)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_BRACKETLEFT:
					set_radius(radius - 0.25)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_BRACKETRIGHT:
					set_radius(radius + 0.25)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP

	# Ctrl+Wheel adjusts brush radius smoothly.
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.ctrl_pressed and mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var delta := 0.25 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -0.25
			set_radius(radius + delta)
			_refresh_ui(plugin)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_shift_held = mb.shift_pressed
			if mb.pressed:
				if camera != null:
					begin_stroke(root, camera, pos, mb.shift_pressed, plugin)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			else:
				if _stroking:
					end_stroke(plugin, root)
					return EditorPlugin.AFTER_GUI_INPUT_STOP

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		_shift_held = mm.shift_pressed
		if camera != null:
			_update_hover(root, camera, pos)
		if _stroking and camera != null:
			if (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
				end_stroke(plugin, root)
			else:
				continue_stroke(root, camera, pos, mm.shift_pressed, plugin)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _ensure_face_has_blend_material(
	brush: Node3D, face_index: int, root: Node, plugin: Object = null
) -> bool:
	if brush == null or not is_instance_valid(brush):
		return false
	var faces: Array = brush.get("faces") if brush.get("faces") is Array else []
	if face_index < 0 or face_index >= faces.size():
		return false
	var face = faces[face_index]
	if face == null:
		return false
	var mat_mgr = root.get("material_manager") if root != null else null
	if face.material_idx >= 0 and mat_mgr != null:
		var cur_mat: Material = mat_mgr.get_material(face.material_idx)
		if cur_mat != null and HFBlendMaterialHelperType.is_blend_material(cur_mat):
			return true
	var b_override: Variant = brush.get("material_override")
	if b_override is Material and HFBlendMaterialHelperType.is_blend_material(b_override as Material):
		return true
	var blend_mat := get_active_blend_material(root)
	if blend_mat == null:
		var eff_plugin := plugin if plugin != null else _stroke_plugin
		var dock = eff_plugin.get("dock") if eff_plugin != null else null
		if dock and dock.has_method("show_toast"):
			dock.show_toast(
				HFTranslationType.t("Select or create a Blend Material (+ Blend) first"), 1
			)
		return false
	if mat_mgr == null:
		return false
	var mat_idx := -1
	for i in range(mat_mgr.materials.size()):
		if mat_mgr.materials[i] == blend_mat:
			mat_idx = i
			break
	if mat_idx < 0:
		mat_idx = mat_mgr.materials.size()
		mat_mgr.materials.append(blend_mat)
		var eff_plugin2 := plugin if plugin != null else _stroke_plugin
		var dock2 = eff_plugin2.get("dock") if eff_plugin2 != null else null
		if dock2 and dock2.has_method("_refresh_material_browser"):
			dock2._refresh_material_browser()
	face.material_idx = mat_idx
	face.face_type = FaceDataType.FaceType.NORMAL
	if brush.has_method("rebuild_preview"):
		brush.rebuild_preview()
	return true


func _check_carved_guard(
	brush: Node3D, root: Node, plugin: Object, is_stroke_start: bool
) -> bool:
	if brush == null or root == null:
		return true
	var sp = root.get("subtract_preview")
	if sp == null or not sp.has_method("is_enabled") or not bool(sp.is_enabled()):
		return true
	if not sp.has_method("is_brush_carved") or not bool(sp.is_brush_carved(brush)):
		return true
	if _suspended_carved_brushes.has(brush):
		return true
	var bid := _brush_key(brush)
	if is_stroke_start and _warned_carved_brush_ids.has(bid):
		if sp.has_method("suspend_brush"):
			sp.suspend_brush(brush)
		_suspended_carved_brushes.append(brush)
		return true
	if is_stroke_start:
		_warned_carved_brush_ids[bid] = true
		var eff_plugin := plugin if plugin != null else _stroke_plugin
		var dock = eff_plugin.get("dock") if eff_plugin != null else null
		if dock and dock.has_method("show_toast"):
			dock.show_toast(
				HFTranslationType.t(
					"This brush has unapplied Cut(s). Paint again to temporarily hide live cut preview, or Apply cuts first."
				),
				2
			)
	return false


func begin_stroke(
	root: Node, camera: Camera3D, pos: Vector2, erase: bool, plugin: Object = null
) -> bool:
	_stroke_plugin = plugin if plugin != null else _stroke_plugin
	var hit := _update_hover(root, camera, pos)
	if hit.is_empty():
		_stroking = false
		return false
	var brush: Node3D = hit.get("brush") as Node3D
	var face_idx := int(hit.get("face_idx", -1))
	if brush == null or face_idx < 0:
		_stroking = false
		return false
	if not _check_carved_guard(brush, root, _stroke_plugin, true):
		_stroking = false
		return false
	if not _ensure_face_has_blend_material(brush, face_idx, root, _stroke_plugin):
		_stroking = false
		return false
	_stroking = true
	_stroke_before.clear()
	_stroke_brushes.clear()
	return continue_stroke(root, camera, pos, erase, _stroke_plugin)


func continue_stroke(
	root: Node, camera: Camera3D, pos: Vector2, erase: bool, plugin: Object = null
) -> bool:
	var eff_plugin := plugin if plugin != null else _stroke_plugin
	var hit := _update_hover(root, camera, pos)
	if hit.is_empty():
		return false
	var brush: Node3D = hit.get("brush") as Node3D
	var face_idx := int(hit.get("face_idx", -1))
	var hit_pos: Vector3 = hit.get("position", Vector3.ZERO)
	if brush == null or face_idx < 0:
		return false
	if not _check_carved_guard(brush, root, eff_plugin, false):
		return false
	var bid := _brush_key(brush)
	if not _stroke_before.has(bid) and brush.has_method("geometry_state"):
		_stroke_before[bid] = brush.geometry_state()
		_stroke_brushes[bid] = brush
	if not _ensure_face_has_blend_material(brush, face_idx, root, eff_plugin):
		return false
	var painted := paint_at_world(brush, face_idx, hit_pos, erase)
	if painted and root != null and root.has_method("mark_dirty_for_bake"):
		root.mark_dirty_for_bake(brush)
	return painted


func end_stroke(plugin: Object, root: Node) -> void:
	if not _stroking:
		return
	_stroking = false
	if _stroke_before.is_empty() or plugin == null or plugin.get("undo_redo_manager") == null:
		_stroke_before.clear()
		_stroke_brushes.clear()
		return
	var after_states: Dictionary = {}
	for bid in _stroke_brushes.keys():
		var brush: Node3D = _stroke_brushes[bid]
		if is_instance_valid(brush) and brush.has_method("geometry_state"):
			after_states[bid] = brush.geometry_state()
	if not after_states.is_empty():
		_commit_undo(
			plugin.undo_redo_manager,
			"Blend Paint",
			_stroke_brushes.duplicate(),
			_stroke_before.duplicate(),
			after_states,
			root
		)
	_stroke_before.clear()
	_stroke_brushes.clear()


func _commit_undo(
	urm: Object,
	action_name: String,
	brushes: Dictionary,
	before_states: Dictionary,
	after_states: Dictionary,
	root: Node
) -> void:
	if urm == null:
		return
	urm.create_action(action_name)
	for bid in before_states.keys():
		var brush: Node3D = brushes.get(bid) as Node3D
		if brush == null or not is_instance_valid(brush):
			continue
		urm.add_do_method(brush, "apply_geometry_state", after_states[bid])
		urm.add_undo_method(brush, "apply_geometry_state", before_states[bid])
		if root != null and root.has_method("mark_dirty_for_bake"):
			urm.add_do_method(root, "mark_dirty_for_bake", brush)
			urm.add_undo_method(root, "mark_dirty_for_bake", brush)
	urm.commit_action(false)


func _update_hover(root: Node, camera: Camera3D, pos: Vector2) -> Dictionary:
	if root == null or not root.has_method("pick_face"):
		_hide_cursor()
		return {}
	var hit: Dictionary = root.pick_face(camera, pos)
	var brush := hit.get("brush", null) as Node3D
	var face_idx := int(hit.get("face_idx", -1))
	if brush == null or face_idx < 0:
		_hide_cursor()
		return {}
	var hit_pos: Vector3 = hit.get("position", Vector3.ZERO) as Vector3
	var hit_n: Vector3 = hit.get("normal", Vector3.UP) as Vector3
	if hit_n.length_squared() < 0.0001:
		hit_n = Vector3.UP
	_last_hover_brush = brush
	_last_hover_face_idx = face_idx
	_last_hover_pos = hit_pos
	_last_hover_normal = hit_n.normalized()
	_ensure_cursor_node(root)
	_draw_cursor(_last_hover_pos, _last_hover_normal, _shift_held)
	return hit


func _ensure_cursor_node(root: Node) -> void:
	if root == null:
		return
	if _cursor_node != null and is_instance_valid(_cursor_node):
		if _cursor_node.get_parent() != root:
			if _cursor_node.get_parent():
				_cursor_node.get_parent().remove_child(_cursor_node)
			root.add_child(_cursor_node)
		return
	_cursor_mesh = ImmediateMesh.new()
	_cursor_mat = StandardMaterial3D.new()
	_cursor_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_cursor_mat.vertex_color_use_as_albedo = true
	_cursor_mat.no_depth_test = true
	_cursor_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_cursor_mat.render_priority = 50
	_cursor_node = MeshInstance3D.new()
	_cursor_node.name = CURSOR_NODE_NAME
	_cursor_node.mesh = _cursor_mesh
	_cursor_node.material_override = _cursor_mat
	_cursor_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(_cursor_node)


func _draw_cursor(center: Vector3, normal: Vector3, is_erase: bool) -> void:
	if _cursor_node == null or _cursor_mesh == null:
		return
	var n := normal.normalized()
	var tangent := Vector3.RIGHT if absf(n.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
	var u := tangent.cross(n).normalized()
	var v := n.cross(u).normalized()
	var lift := n * 0.015
	var outer_col := Color(1.0, 0.35, 0.32, 0.95) if is_erase else Color(0.98, 0.98, 1.0, 0.95)
	var inner_col := Color(1.0, 0.45, 0.40, 0.55) if is_erase else Color(0.35, 0.72, 1.0, 0.65)
	var inner_r := radius * clampf(hardness * 0.85, 0.15, 0.85)

	_cursor_mesh.clear_surfaces()
	_cursor_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for ring in [[radius, outer_col], [inner_r, inner_col]]:
		var rr: float = ring[0]
		var cc: Color = ring[1]
		for i in range(CURSOR_SEGMENTS):
			var a0 := TAU * float(i) / float(CURSOR_SEGMENTS)
			var a1 := TAU * float(i + 1) / float(CURSOR_SEGMENTS)
			var p0 := center + lift + (u * cos(a0) + v * sin(a0)) * rr
			var p1 := center + lift + (u * cos(a1) + v * sin(a1)) * rr
			_cursor_mesh.surface_set_color(cc)
			_cursor_mesh.surface_add_vertex(p0)
			_cursor_mesh.surface_set_color(cc)
			_cursor_mesh.surface_add_vertex(p1)
	_cursor_mesh.surface_end()
	_cursor_node.visible = true


func _hide_cursor() -> void:
	if _cursor_node and is_instance_valid(_cursor_node):
		_cursor_node.visible = false


func _refresh_ui(plugin: Object) -> void:
	if plugin != null and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


static func _brush_key(brush: Node3D) -> String:
	var bid: Variant = brush.get("brush_id")
	if bid != null and str(bid) != "":
		return str(bid)
	return "node:%d" % brush.get_instance_id()
