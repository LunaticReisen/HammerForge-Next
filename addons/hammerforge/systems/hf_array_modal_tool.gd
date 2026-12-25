@tool
class_name HFArrayModalTool
extends RefCounted
## Interactive HardOps Array 2.0 modal tool for HammerForge Next.
##
## Features:
## - Live ghost preview via `level_root.preview_array()` + 3D axis guide line
##   and endpoint handle rendered with `ImmediateMesh`.
## - Default grid-snap stepping during visual drag (`grid_snap` in Constant mode,
##   0.25x steps in Relative mode); hold `Shift` for fine continuous adjustment.
## - Infinite mouse wrap using `InputEventMouseMotion.relative.x` + `warp_mouse`.
## - Plain Mouse Wheel stays free for Godot 3D camera zoom; `Ctrl+Wheel` (or `=`/`-`)
##   increments/decrements copy count (`1..64`).
## - `Tab` (Array modal only) or `F9` toggles a floating precision numeric popup
##   without losing the live ghost preview.
## - `X` / `Y` / `Z` switches active axis.
## - `R` toggles Relative (`1.0x` source AABB extent) vs Constant (meters) offset.
## - `1` / `2` switches Linear / Radial array mode.
## - `Left Click` / `Enter` confirms via single-step UndoRedo.
## - `Right Click` / `Esc` cancels without mutating the scene.

const HFDuplicatorType = preload("../hf_duplicator.gd")
const HFEditorTheme = preload("../ui/hf_editor_theme.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

const MIN_COUNT := 1
const MAX_COUNT := 64
const MIN_OFFSET := -64.0
const MAX_OFFSET := 64.0
const REL_SNAP_STEP := 0.25
const WRAP_EDGE_MARGIN := 10.0
const WRAP_INSET := 14.0
const GUIDE_NODE_NAME := "_HFArrayModalGuide"

var active: bool = false
var mode: int = 0  # 0 = Linear, 1 = Radial
var axis: int = 0  # 0 = X, 1 = Y, 2 = Z
var relative_offset: bool = true
var count: int = 3
var offset_scalar: float = 1.0  # In meters when constant; multiplier when relative
var radial_step_deg: float = 45.0
var radial_rise: float = 0.0
var radial_fill_360: bool = true
var numeric_popup_open: bool = false

var _root: Node3D = null
var _plugin: Object = null
var _source_ids: PackedStringArray = PackedStringArray()
var _source_center: Vector3 = Vector3.ZERO
var _source_size: Vector3 = Vector3.ONE
var _drag_accum: float = 1.0
var _ignore_next_warp_motion: bool = false
var _guide_node: MeshInstance3D = null
var _guide_mesh: ImmediateMesh = null
var _guide_mat: StandardMaterial3D = null

var _numeric_panel: PanelContainer = null
var _syncing_popup: bool = false
var _pop_mode_opt: OptionButton = null
var _pop_axis_opt: OptionButton = null
var _pop_rel_check: CheckBox = null
var _pop_count_spin: SpinBox = null
var _pop_offset_spin: SpinBox = null
var _pop_rise_row: HBoxContainer = null
var _pop_rise_spin: SpinBox = null


func start(plugin: Object, root: Node3D, brush_ids: PackedStringArray) -> bool:
	if root == null or brush_ids.is_empty():
		return false
	_plugin = plugin
	_root = root
	_source_ids = brush_ids.duplicate()
	_compute_source_bounds()
	active = true
	mode = 0
	axis = 0
	relative_offset = true
	count = 3
	offset_scalar = 1.0
	radial_step_deg = 45.0
	radial_rise = 0.0
	radial_fill_360 = true
	numeric_popup_open = false
	_drag_accum = offset_scalar
	_ignore_next_warp_motion = false
	_hide_numeric_panel()
	_update_preview()
	_refresh_hud()
	return true


func cancel() -> void:
	if not active:
		return
	active = false
	numeric_popup_open = false
	_ignore_next_warp_motion = false
	_hide_numeric_panel()
	_clear_visuals()
	_source_ids = PackedStringArray()
	_refresh_hud()


func cleanup(root: Node = null) -> void:
	active = false
	numeric_popup_open = false
	_ignore_next_warp_motion = false
	_clear_visuals()
	if _numeric_panel != null and is_instance_valid(_numeric_panel):
		if _numeric_panel.get_parent():
			_numeric_panel.get_parent().remove_child(_numeric_panel)
		_numeric_panel.queue_free()
	_numeric_panel = null
	_pop_mode_opt = null
	_pop_axis_opt = null
	_pop_rel_check = null
	_pop_count_spin = null
	_pop_offset_spin = null
	_pop_rise_row = null
	_pop_rise_spin = null
	if _guide_node != null and is_instance_valid(_guide_node):
		if _guide_node.get_parent():
			_guide_node.get_parent().remove_child(_guide_node)
		_guide_node.queue_free()
	_guide_node = null
	_guide_mesh = null
	_guide_mat = null
	if root != null and is_instance_valid(root) and root.has_method("clear_array_preview"):
		root.clear_array_preview()
	_root = null
	_plugin = null


func confirm() -> bool:
	if not active or _root == null or _source_ids.is_empty():
		cancel()
		return false
	var params := build_params()
	var ids := _source_ids.duplicate()
	var m := mode
	var r := _root
	var p := _plugin
	active = false
	numeric_popup_open = false
	_ignore_next_warp_motion = false
	_hide_numeric_panel()
	_clear_visuals()
	_source_ids = PackedStringArray()
	var dock = p.get("dock") if p != null else null
	if dock != null and dock.has_method("_commit_state_action"):
		match m:
			1:
				var axis_vec := Vector3.ZERO
				axis_vec[axis] = 1.0
				dock._commit_state_action(
					"Create Radial Array",
					"create_radial_array",
					[
						ids,
						int(params["count"]),
						params["pivot"],
						axis_vec,
						float(params["step_degrees"]),
						float(params["rise"]),
						bool(params["fill"]),
					]
				)
			_:
				dock._commit_state_action(
					"Create Duplicate Array",
					"create_duplicate_array",
					[ids, int(params["count"]), params["offset"]]
				)
	elif r.has_method("create_duplicate_array") and m == 0:
		r.create_duplicate_array(ids, int(params["count"]), params["offset"])
	_refresh_hud()
	return true


func set_mode(new_mode: int) -> void:
	mode = clampi(new_mode, 0, 1)
	if mode == 1 and count < 2:
		count = 4
	_drag_accum = radial_rise if mode == 1 else offset_scalar
	_update_preview()
	_sync_numeric_panel()
	_refresh_hud()


func set_axis(new_axis: int) -> void:
	var prev_axis := axis
	axis = clampi(new_axis, 0, 2)
	if not relative_offset and prev_axis != axis:
		offset_scalar = clampf(_source_size[axis], MIN_OFFSET, MAX_OFFSET)
		if mode == 0:
			_drag_accum = offset_scalar
	_update_preview()
	_sync_numeric_panel()
	_refresh_hud()


func set_relative(enabled: bool) -> void:
	if relative_offset == enabled:
		return
	var cur_meters := effective_linear_step()
	relative_offset = enabled
	if relative_offset:
		var ext := maxf(_source_size[axis], 0.1)
		offset_scalar = clampf(cur_meters / ext, -16.0, 16.0)
	else:
		offset_scalar = clampf(cur_meters, MIN_OFFSET, MAX_OFFSET)
	if mode == 0:
		_drag_accum = offset_scalar
	_update_preview()
	_sync_numeric_panel()
	_refresh_hud()


func set_count(new_count: int) -> void:
	count = clampi(new_count, MIN_COUNT, MAX_COUNT)
	_update_preview()
	_sync_numeric_panel()
	_refresh_hud()


func toggle_numeric_popup() -> bool:
	if numeric_popup_open:
		close_numeric_popup()
	else:
		open_numeric_popup()
	return numeric_popup_open


func open_numeric_popup() -> void:
	if not active:
		return
	numeric_popup_open = true
	_ensure_numeric_panel()
	_sync_numeric_panel()
	if _numeric_panel != null and is_instance_valid(_numeric_panel):
		_numeric_panel.visible = true
	_refresh_hud()


func close_numeric_popup() -> void:
	numeric_popup_open = false
	_drag_accum = radial_rise if mode == 1 else offset_scalar
	_hide_numeric_panel()
	_refresh_hud()


func _hide_numeric_panel() -> void:
	if _numeric_panel != null and is_instance_valid(_numeric_panel):
		_numeric_panel.visible = false


func _grid_step() -> float:
	if _root != null and "grid_snap" in _root and float(_root.grid_snap) > 0.0:
		return float(_root.grid_snap)
	return 0.25


func apply_drag_delta(dx: float, shift_fine: bool = false) -> void:
	if mode == 1:
		var r_sens := 0.004 if shift_fine else 0.02
		_drag_accum = clampf(_drag_accum + dx * r_sens, -32.0, 32.0)
		radial_rise = _drag_accum if shift_fine else clampf(snappedf(_drag_accum, _grid_step()), -32.0, 32.0)
	elif relative_offset:
		var rel_sens := 0.002 if shift_fine else 0.012
		_drag_accum = clampf(_drag_accum + dx * rel_sens, -16.0, 16.0)
		offset_scalar = _drag_accum if shift_fine else clampf(snappedf(_drag_accum, REL_SNAP_STEP), -16.0, 16.0)
	else:
		var c_sens := 0.005 if shift_fine else 0.03
		_drag_accum = clampf(_drag_accum + dx * c_sens, MIN_OFFSET, MAX_OFFSET)
		offset_scalar = _drag_accum if shift_fine else clampf(snappedf(_drag_accum, _grid_step()), MIN_OFFSET, MAX_OFFSET)
	_update_preview()
	_sync_numeric_panel()
	_refresh_hud()


func effective_linear_step() -> float:
	if relative_offset:
		return clampf(offset_scalar * maxf(_source_size[axis], 0.1), MIN_OFFSET, MAX_OFFSET)
	return clampf(offset_scalar, MIN_OFFSET, MAX_OFFSET)


func effective_offset_vector() -> Vector3:
	var v := Vector3.ZERO
	v[axis] = effective_linear_step()
	return v


func build_params() -> Dictionary:
	if mode == 1:
		var axis_vec := Vector3.ZERO
		axis_vec[axis] = 1.0
		return {
			"count": count,
			"pivot": _source_center,
			"axis": axis_vec,
			"step_degrees": radial_step_deg,
			"rise": radial_rise,
			"fill": radial_fill_360,
		}
	return {
		"count": count,
		"offset": effective_offset_vector(),
	}


func hud_summary_text() -> String:
	var axis_names := ["X", "Y", "Z"]
	if mode == 1:
		return "Radial %s · %d · Rise %.2fm" % [axis_names[axis], count, radial_rise]
	var step_m := effective_linear_step()
	if relative_offset:
		return "%s %.2fm (%.2fx)" % [axis_names[axis], step_m, offset_scalar]
	return "%s %.2fm" % [axis_names[axis], step_m]


func handle_input(
	plugin: Object, event: InputEvent, root: Node, camera: Camera3D, pos: Vector2
) -> int:
	if not active:
		return EditorPlugin.AFTER_GUI_INPUT_PASS
	_plugin = plugin
	if root is Node3D:
		_root = root as Node3D

	if event is InputEventKey and event.pressed and not event.echo:
		var kev := event as InputEventKey
		match kev.keycode:
			KEY_TAB, KEY_F9:
				toggle_numeric_popup()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			KEY_ESCAPE:
				cancel()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			KEY_ENTER, KEY_KP_ENTER:
				confirm()
				return EditorPlugin.AFTER_GUI_INPUT_STOP
		if not numeric_popup_open:
			match kev.keycode:
				KEY_X:
					set_axis(0)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_Y:
					set_axis(1)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_Z:
					set_axis(2)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_R:
					set_relative(not relative_offset)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_1:
					set_mode(0)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_2:
					set_mode(1)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_EQUAL, KEY_PLUS, KEY_KP_ADD:
					set_count(count + 1)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_MINUS, KEY_KP_SUBTRACT:
					set_count(count - 1)
					return EditorPlugin.AFTER_GUI_INPUT_STOP

	if numeric_popup_open:
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			if mb.ctrl_pressed:
				set_count(count + 1)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.ctrl_pressed:
				set_count(count - 1)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		if mb.button_index == MOUSE_BUTTON_LEFT:
			confirm()
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			cancel()
			return EditorPlugin.AFTER_GUI_INPUT_STOP

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _ignore_next_warp_motion:
			_ignore_next_warp_motion = false
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		apply_drag_delta(mm.relative.x, mm.shift_pressed)
		if camera != null and DisplayServer.get_name() != "headless":
			var vp := camera.get_viewport()
			if vp != null:
				var vp_size := vp.get_visible_rect().size
				if vp_size.x > 40.0:
					if pos.x <= WRAP_EDGE_MARGIN:
						_ignore_next_warp_motion = true
						vp.warp_mouse(Vector2(vp_size.x - WRAP_INSET, clampf(pos.y, 12.0, vp_size.y - 12.0)))
					elif pos.x >= vp_size.x - WRAP_EDGE_MARGIN:
						_ignore_next_warp_motion = true
						vp.warp_mouse(Vector2(WRAP_INSET, clampf(pos.y, 12.0, vp_size.y - 12.0)))
		return EditorPlugin.AFTER_GUI_INPUT_STOP

	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _ensure_numeric_panel() -> void:
	if _numeric_panel != null and is_instance_valid(_numeric_panel):
		return
	var host: Control = null
	if Engine.is_editor_hint():
		var vp3d: SubViewport = EditorInterface.get_editor_viewport_3d(0)
		if vp3d != null and vp3d.get_parent() is Control:
			host = vp3d.get_parent() as Control
	if host == null:
		return
	var base: Control = EditorInterface.get_base_control() if Engine.is_editor_hint() else host
	var panel := PanelContainer.new()
	panel.name = "HFArrayNumericPopup"
	panel.z_index = 200
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.custom_minimum_size = Vector2(236, 0)
	var pal := HFEditorTheme.get_palette(base, panel)
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["card_cap"]
	sb.border_color = pal["border"]
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	panel.add_child(vb)

	var title := Label.new()
	title.text = HFTranslationType.t("Array 2.0 Precision (Tab / F9)")
	title.add_theme_font_size_override("font_size", 12)
	vb.add_child(title)

	var mode_row := HBoxContainer.new()
	var m_lbl := Label.new()
	m_lbl.text = HFTranslationType.t("Mode")
	m_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_row.add_child(m_lbl)
	_pop_mode_opt = OptionButton.new()
	_pop_mode_opt.add_item(HFTranslationType.t("Linear"), 0)
	_pop_mode_opt.add_item(HFTranslationType.t("Radial"), 1)
	_pop_mode_opt.item_selected.connect(func(idx: int):
		if not _syncing_popup:
			set_mode(idx)
	)
	mode_row.add_child(_pop_mode_opt)
	vb.add_child(mode_row)

	var axis_row := HBoxContainer.new()
	var a_lbl := Label.new()
	a_lbl.text = HFTranslationType.t("Axis")
	a_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	axis_row.add_child(a_lbl)
	_pop_axis_opt = OptionButton.new()
	_pop_axis_opt.add_item("X", 0)
	_pop_axis_opt.add_item("Y", 1)
	_pop_axis_opt.add_item("Z", 2)
	_pop_axis_opt.item_selected.connect(func(idx: int):
		if not _syncing_popup:
			set_axis(idx)
	)
	axis_row.add_child(_pop_axis_opt)
	vb.add_child(axis_row)

	_pop_rel_check = CheckBox.new()
	_pop_rel_check.text = HFTranslationType.t("Relative Offset")
	_pop_rel_check.toggled.connect(func(on: bool):
		if not _syncing_popup:
			set_relative(on)
	)
	vb.add_child(_pop_rel_check)

	var cnt_row := HBoxContainer.new()
	var c_lbl := Label.new()
	c_lbl.text = HFTranslationType.t("Count")
	c_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cnt_row.add_child(c_lbl)
	_pop_count_spin = SpinBox.new()
	_pop_count_spin.min_value = MIN_COUNT
	_pop_count_spin.max_value = MAX_COUNT
	_pop_count_spin.step = 1
	_pop_count_spin.value_changed.connect(func(v: float):
		if not _syncing_popup:
			set_count(int(v))
	)
	cnt_row.add_child(_pop_count_spin)
	vb.add_child(cnt_row)

	var off_row := HBoxContainer.new()
	var o_lbl := Label.new()
	o_lbl.text = HFTranslationType.t("Offset")
	o_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	off_row.add_child(o_lbl)
	_pop_offset_spin = SpinBox.new()
	_pop_offset_spin.min_value = MIN_OFFSET
	_pop_offset_spin.max_value = MAX_OFFSET
	_pop_offset_spin.step = 0.05
	_pop_offset_spin.value_changed.connect(func(v: float):
		if not _syncing_popup:
			offset_scalar = clampf(v, MIN_OFFSET, MAX_OFFSET)
			if mode == 0:
				_drag_accum = offset_scalar
			_update_preview()
			_refresh_hud()
	)
	off_row.add_child(_pop_offset_spin)
	vb.add_child(off_row)

	_pop_rise_row = HBoxContainer.new()
	var r_lbl := Label.new()
	r_lbl.text = HFTranslationType.t("Rise")
	r_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pop_rise_row.add_child(r_lbl)
	_pop_rise_spin = SpinBox.new()
	_pop_rise_spin.min_value = -32.0
	_pop_rise_spin.max_value = 32.0
	_pop_rise_spin.step = 0.25
	_pop_rise_spin.value_changed.connect(func(v: float):
		if not _syncing_popup:
			radial_rise = clampf(v, -32.0, 32.0)
			if mode == 1:
				_drag_accum = radial_rise
			_update_preview()
			_refresh_hud()
	)
	_pop_rise_row.add_child(_pop_rise_spin)
	vb.add_child(_pop_rise_row)

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 6)
	var ok_b := Button.new()
	ok_b.text = HFTranslationType.t("Confirm")
	ok_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ok_b.pressed.connect(confirm)
	btns.add_child(ok_b)
	var ca_b := Button.new()
	ca_b.text = HFTranslationType.t("Cancel")
	ca_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ca_b.pressed.connect(cancel)
	btns.add_child(ca_b)
	vb.add_child(btns)

	host.add_child(panel)
	panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	panel.offset_left = -252
	panel.offset_right = -16
	panel.offset_top = -250
	panel.offset_bottom = -64
	_numeric_panel = panel


func _sync_numeric_panel() -> void:
	if _numeric_panel == null or not is_instance_valid(_numeric_panel):
		return
	_syncing_popup = true
	if _pop_mode_opt:
		_pop_mode_opt.selected = mode
	if _pop_axis_opt:
		_pop_axis_opt.selected = axis
	if _pop_rel_check:
		_pop_rel_check.button_pressed = relative_offset
	if _pop_count_spin:
		_pop_count_spin.value = count
	if _pop_offset_spin:
		_pop_offset_spin.step = 0.25 if relative_offset else _grid_step()
		_pop_offset_spin.value = offset_scalar
	if _pop_rise_row:
		_pop_rise_row.visible = (mode == 1)
	if _pop_rise_spin:
		_pop_rise_spin.value = radial_rise
	_syncing_popup = false


func _compute_source_bounds() -> void:
	_source_center = Vector3.ZERO
	_source_size = Vector3.ONE
	if _root == null:
		return
	var has_pt := false
	var aabb := AABB()
	for bid in _source_ids:
		var b: Node3D = _root.brush_system.find_brush_by_id(bid) if _root.get("brush_system") != null else null
		if b == null or not is_instance_valid(b):
			continue
		var xf := b.global_transform
		var faces: Variant = b.get("faces")
		if faces is Array and not (faces as Array).is_empty():
			for f in faces:
				if f == null:
					continue
				for lv in f.local_verts:
					var wp: Vector3 = xf * lv
					if not has_pt:
						aabb = AABB(wp, Vector3.ZERO)
						has_pt = true
					else:
						aabb = aabb.expand(wp)
		else:
			if not has_pt:
				aabb = AABB(xf.origin, Vector3.ZERO)
				has_pt = true
			else:
				aabb = aabb.expand(xf.origin)
	if has_pt:
		_source_center = aabb.get_center()
		_source_size = Vector3(
			maxf(aabb.size.x, 0.1), maxf(aabb.size.y, 0.1), maxf(aabb.size.z, 0.1)
		)


func _update_preview() -> void:
	if _root == null or not is_instance_valid(_root):
		return
	var params := build_params()
	var placements := HFDuplicatorType.placements_for(mode, params)
	if _root.has_method("preview_array"):
		_root.preview_array(_source_ids, placements)
	_draw_guide(params)


func _ensure_guide_node() -> void:
	if _root == null or not is_instance_valid(_root):
		return
	if _guide_node != null and is_instance_valid(_guide_node):
		if _guide_node.get_parent() != _root:
			if _guide_node.get_parent():
				_guide_node.get_parent().remove_child(_guide_node)
			_root.add_child(_guide_node)
		return
	_guide_mesh = ImmediateMesh.new()
	_guide_mat = StandardMaterial3D.new()
	_guide_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_guide_mat.vertex_color_use_as_albedo = true
	_guide_mat.no_depth_test = true
	_guide_mat.render_priority = 48
	_guide_node = MeshInstance3D.new()
	_guide_node.name = GUIDE_NODE_NAME
	_guide_node.mesh = _guide_mesh
	_guide_node.material_override = _guide_mat
	_guide_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(_guide_node)


func _draw_guide(params: Dictionary) -> void:
	_ensure_guide_node()
	if _guide_mesh == null or _guide_node == null:
		return
	var axis_cols := [Color(1.0, 0.32, 0.32, 1.0), Color(0.35, 0.92, 0.38, 1.0), Color(0.35, 0.65, 1.0, 1.0)]
	var line_col: Color = axis_cols[axis]
	var end_pt := _source_center
	if mode == 0:
		var step_v: Vector3 = params["offset"]
		end_pt = _source_center + step_v * float(count)
	else:
		var axis_v := Vector3.ZERO
		axis_v[axis] = 1.0
		end_pt = _source_center + axis_v * (radial_rise * float(count))
	_guide_mesh.clear_surfaces()
	_guide_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	_guide_mesh.surface_set_color(line_col)
	_guide_mesh.surface_add_vertex(_source_center)
	_guide_mesh.surface_set_color(line_col)
	_guide_mesh.surface_add_vertex(end_pt)
	var h := 0.22
	for dir in [Vector3.RIGHT, Vector3.UP, Vector3.FORWARD]:
		_guide_mesh.surface_set_color(Color(1.0, 0.85, 0.25, 1.0))
		_guide_mesh.surface_add_vertex(end_pt - dir * h)
		_guide_mesh.surface_set_color(Color(1.0, 0.85, 0.25, 1.0))
		_guide_mesh.surface_add_vertex(end_pt + dir * h)
	_guide_mesh.surface_end()
	_guide_node.visible = true


func _clear_visuals() -> void:
	if _root != null and is_instance_valid(_root) and _root.has_method("clear_array_preview"):
		_root.clear_array_preview()
	if _guide_node != null and is_instance_valid(_guide_node):
		_guide_node.visible = false


func _refresh_hud() -> void:
	if _plugin != null and _plugin.has_method("_update_hud_context"):
		_plugin._update_hud_context()
