@tool
class_name HFObjectLogicInspector
extends PanelContainer
## Compact quick-logic & script inspector embedded directly inside the Objects tab.
## Allows attaching puzzle scripts, editing @export parameters, and wiring LogicNode targets
## without switching to Godot's right-hand Inspector dock.

const HFEditorTheme = preload("hf_editor_theme.gd")
const HFThemeUtils = preload("hf_theme_utils.gd")
const HFUIFactoryType = preload("hf_ui_factory.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFLogicRegistryType = preload("res://addons/hammerforge/hf_logic_registry.gd")

const LIGHT_BUILTIN_PROPS := ["light_color", "light_energy", "omni_range", "spot_range", "spot_angle"]

var _base_control: Control = null
var _undo_redo = null
var _target: Node = null

var _vbox: VBoxContainer
var _header_panel: PanelContainer
var _body_panel: PanelContainer
var _title_lbl: Label
var _open_script_btn: Button
var _attach_row: HBoxContainer
var _preset_opt: OptionButton
var _pick_script_btn: Button
var _convert_static_btn: Button
var _script_dialog: FileDialog = null
var _available_presets: Array[Dictionary] = []
var _anim_row: HBoxContainer
var _props_vbox: VBoxContainer
var _targets_vbox: VBoxContainer
var _purify_dialog: ConfirmationDialog = null
var _pending_script: Script = null


func _init() -> void:
	name = "HFObjectLogicInspector"
	visible = false
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_vbox = VBoxContainer.new()
	_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vbox.add_theme_constant_override("separation", 0)
	add_child(_vbox)

	_header_panel = PanelContainer.new()
	_header_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vbox.add_child(_header_panel)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 4)
	_header_panel.add_child(hdr)

	_title_lbl = Label.new()
	_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_lbl.clip_text = true
	_title_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	hdr.add_child(_title_lbl)

	_open_script_btn = Button.new()
	_open_script_btn.text = HFTranslationType.t("Open Script")
	_open_script_btn.flat = true
	_open_script_btn.focus_mode = Control.FOCUS_NONE
	_open_script_btn.visible = false
	_open_script_btn.pressed.connect(_on_open_script_pressed)
	hdr.add_child(_open_script_btn)

	_body_panel = PanelContainer.new()
	_body_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vbox.add_child(_body_panel)

	var body_vbox := VBoxContainer.new()
	body_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_vbox.add_theme_constant_override("separation", 6)
	_body_panel.add_child(body_vbox)

	_attach_row = HBoxContainer.new()
	_attach_row.add_theme_constant_override("separation", 4)
	body_vbox.add_child(_attach_row)

	_preset_opt = HFUIFactoryType.fit_option(OptionButton.new())
	_reload_available_presets()
	_attach_row.add_child(_preset_opt)

	var attach_btn := Button.new()
	attach_btn.name = "AttachScriptBtn"
	attach_btn.text = "+ " + HFTranslationType.t("Attach Logic Script")
	attach_btn.focus_mode = Control.FOCUS_NONE
	attach_btn.pressed.connect(_on_attach_script_pressed)
	_attach_row.add_child(attach_btn)

	_pick_script_btn = Button.new()
	_pick_script_btn.name = "PickScriptBtn"
	_pick_script_btn.text = HFTranslationType.t("Pick .gd...")
	_pick_script_btn.focus_mode = Control.FOCUS_NONE
	_pick_script_btn.pressed.connect(_on_pick_script_pressed)
	_attach_row.add_child(_pick_script_btn)

	_convert_static_btn = Button.new()
	_convert_static_btn.name = "ConvertStaticBtn"
	_convert_static_btn.text = HFTranslationType.t("Convert to prop_detail")
	_convert_static_btn.focus_mode = Control.FOCUS_NONE
	_convert_static_btn.pressed.connect(_on_convert_static_pressed)
	_attach_row.add_child(_convert_static_btn)

	_anim_row = HBoxContainer.new()
	_anim_row.name = "ModelAnimationRow"
	_anim_row.add_theme_constant_override("separation", 4)
	_anim_row.visible = false
	body_vbox.add_child(_anim_row)

	_props_vbox = VBoxContainer.new()
	_props_vbox.add_theme_constant_override("separation", 3)
	body_vbox.add_child(_props_vbox)

	_targets_vbox = VBoxContainer.new()
	_targets_vbox.add_theme_constant_override("separation", 3)
	body_vbox.add_child(_targets_vbox)


func setup(base_control: Control, undo_redo_mgr) -> void:
	_base_control = base_control
	_undo_redo = undo_redo_mgr
	_apply_style()


func _apply_style() -> void:
	var base := _base_control
	if base == null and Engine.is_editor_hint():
		base = EditorInterface.get_base_control()
	add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	if _header_panel:
		_header_panel.add_theme_stylebox_override(
			"panel", HFEditorTheme.make_l2_flat_header_stylebox(base, self, false, 6)
		)
	if _body_panel:
		var body_sb := HFEditorTheme.make_l2_flat_body_stylebox(base, self, 6)
		body_sb.content_margin_left = 10
		body_sb.content_margin_right = 10
		body_sb.content_margin_top = 8
		body_sb.content_margin_bottom = 10
		_body_panel.add_theme_stylebox_override("panel", body_sb)
	if _title_lbl and base and base.has_theme_font("bold", "EditorFonts"):
		_title_lbl.add_theme_font_override("font", base.get_theme_font("bold", "EditorFonts"))


static func _is_draft_brush(node: Node) -> bool:
	if node == null or not is_instance_valid(node) or node.get_script() == null:
		return false
	return str((node.get_script() as Resource).resource_path).ends_with("brush_instance.gd")


func set_target(node: Node) -> void:
	if node == null or not is_instance_valid(node) or not (node is Node3D):
		_target = null
		visible = false
		return
	if node.get_script() != null:
		var sp := str((node.get_script() as Resource).resource_path)
		if sp.ends_with("level_root.gd") or sp.ends_with("draft_entity.gd"):
			_target = null
			visible = false
			return
	_target = node
	visible = true
	_rebuild()


func _rebuild() -> void:
	for ch in _props_vbox.get_children():
		_props_vbox.remove_child(ch)
		ch.queue_free()
	for ch in _targets_vbox.get_children():
		_targets_vbox.remove_child(ch)
		ch.queue_free()

	if _target == null or not is_instance_valid(_target):
		visible = false
		return

	var is_brush := _is_draft_brush(_target)
	var script_res: Script = _target.get_script() as Script
	var script_name := script_res.resource_path.get_file().get_basename() if script_res else _target.get_class()
	_title_lbl.text = "%s [Brush → prop_detail]" % _target.name if is_brush else "%s [%s]" % [_target.name, script_name]
	_open_script_btn.visible = false
	_reload_available_presets()
	var has_presets := not _available_presets.is_empty()
	_attach_row.visible = is_brush or not _is_logic_node(_target)
	var attach_btn := _attach_row.get_node_or_null("AttachScriptBtn") as Button
	if attach_btn:
		attach_btn.visible = has_presets
		attach_btn.text = "+ " + HFTranslationType.t("Convert Brush to prop_detail" if is_brush else "Attach Logic Script")
	if _preset_opt:
		_preset_opt.visible = has_presets
	if _convert_static_btn:
		_convert_static_btn.visible = is_brush
	if _anim_row:
		for ch in _anim_row.get_children():
			_anim_row.remove_child(ch)
			ch.queue_free()
		_anim_row.visible = false
	if is_brush:
		return

	# 0) Embedded AnimationPlayer preview & autoplay selector
	_build_animation_row(_target)

	# 1) Optional script preview toggle (hf_preview_toggle / registry / set_open)
	var pm := HFLogicRegistryType.get_preview_method(_target)
	if pm != "":
		var preview_btn := Button.new()
		preview_btn.text = "▶ " + HFTranslationType.t("Preview Toggle")
		preview_btn.focus_mode = Control.FOCUS_NONE
		preview_btn.pressed.connect(func():
			if is_instance_valid(_target):
				if pm == "set_open":
					var cur := bool(_target.get("_is_open"))
					_target.call("set_open", not cur)
				else:
					_target.call(pm)
		)
		_props_vbox.add_child(preview_btn)

	# 2) @export script properties + key Light3D properties
	for info in _target.get_property_list():
		var pname := str(info.get("name", ""))
		if pname == "" or pname == "targets":
			continue
		var usage := int(info.get("usage", 0))
		var is_script_var := (usage & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0 and (usage & PROPERTY_USAGE_EDITOR) != 0
		var is_light_prop := (_target is Light3D) and LIGHT_BUILTIN_PROPS.has(pname)
		if not is_script_var and not is_light_prop:
			continue
		var row := _build_prop_row(info)
		if row != null:
			_props_vbox.add_child(row)

	# 3) LogicNode targets quick wiring
	if "targets" in _target:
		_build_targets_ui()


static func _parse_range_hint(hint: int, hint_str: String, default_step: float) -> Dictionary:
	if hint != PROPERTY_HINT_RANGE or hint_str.is_empty():
		return {"has_range": false, "min": -1000000.0, "max": 1000000.0, "step": default_step}
	var parts := hint_str.split(",")
	if parts.size() < 2:
		return {"has_range": false, "min": -1000000.0, "max": 1000000.0, "step": default_step}
	var min_v := float(parts[0].strip_edges())
	var max_v := float(parts[1].strip_edges())
	var step_v := float(parts[2].strip_edges()) if parts.size() >= 3 and parts[2].strip_edges().is_valid_float() else default_step
	return {"has_range": true, "min": min_v, "max": max_v, "step": maxf(step_v, 0.001)}


func _build_prop_row(info: Dictionary) -> Control:
	var pname := str(info.get("name", ""))
	var ptype := int(info.get("type", TYPE_NIL))
	var hint := int(info.get("hint", PROPERTY_HINT_NONE))
	var hint_str := str(info.get("hint_string", ""))
	var val: Variant = _target.get(pname)
	var scr_res: Script = _target.get_script() as Script if _target else null
	var spath := scr_res.resource_path if scr_res else ""
	var custom_label := HFLogicRegistryType.get_prop_label(pname, spath)
	var label: String = custom_label if custom_label != "" else pname.capitalize()

	match ptype:
		TYPE_BOOL:
			var cb := CheckBox.new()
			cb.button_pressed = bool(val)
			cb.focus_mode = Control.FOCUS_NONE
			cb.toggled.connect(func(v: bool): _commit_prop(pname, v))
			return HFUIFactoryType.make_check_row(label, cb, _base_control)
		TYPE_INT:
			if hint == PROPERTY_HINT_ENUM and hint_str != "":
				var opt := HFUIFactoryType.fit_option(OptionButton.new())
				var items := hint_str.split(",")
				for i in items.size():
					opt.add_item(items[i].get_slice(":", 0).strip_edges(), i)
				opt.select(clampi(int(val), 0, maxi(0, opt.item_count - 1)))
				opt.item_selected.connect(func(idx: int): _commit_prop(pname, idx))
				return HFUIFactoryType.make_label_row(label, opt)
			var ri := _parse_range_hint(hint, hint_str, 1.0)
			var spin_i := HFUIFactoryType.make_editor_spin(
				float(ri["min"]), float(ri["max"]), float(ri["step"]), float(val),
				"", "", Color(0, 0, 0, 0), 0 if bool(ri["has_range"]) else 1
			)
			spin_i.rounded = true
			spin_i.value_changed.connect(func(v: float): _commit_prop(pname, int(roundf(v))))
			return HFUIFactoryType.make_label_row(label, spin_i)
		TYPE_FLOAT:
			var rf := _parse_range_hint(hint, hint_str, 0.1)
			var spin_f := HFUIFactoryType.make_editor_spin(
				float(rf["min"]), float(rf["max"]), float(rf["step"]), float(val),
				"", "", Color(0, 0, 0, 0), 0 if bool(rf["has_range"]) else 1
			)
			spin_f.value_changed.connect(func(v: float): _commit_prop(pname, v))
			return HFUIFactoryType.make_label_row(label, spin_f)
		TYPE_STRING:
			var le := LineEdit.new()
			le.text = str(val)
			le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			le.text_submitted.connect(func(t: String): _commit_prop(pname, t))
			le.focus_exited.connect(func():
				if is_instance_valid(_target) and str(_target.get(pname)) != le.text:
					_commit_prop(pname, le.text)
			)
			return HFUIFactoryType.make_label_row(label, le)
		TYPE_COLOR:
			var cp := ColorPickerButton.new()
			cp.color = val if val is Color else Color.WHITE
			cp.custom_minimum_size = Vector2(48, 22)
			cp.color_changed.connect(func(c: Color): _commit_prop(pname, c))
			return HFUIFactoryType.make_label_row(label, cp)
		TYPE_VECTOR3:
			var vec: Vector3 = val if val is Vector3 else Vector3.ZERO
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 2)
			var sx := HFUIFactoryType.make_editor_spin(-9999.0, 9999.0, 0.1, vec.x, "", "X", HFUIFactoryType.axis_color("x", _base_control), 1)
			var sy := HFUIFactoryType.make_editor_spin(-9999.0, 9999.0, 0.1, vec.y, "", "Y", HFUIFactoryType.axis_color("y", _base_control), 1)
			var sz := HFUIFactoryType.make_editor_spin(-9999.0, 9999.0, 0.1, vec.z, "", "Z", HFUIFactoryType.axis_color("z", _base_control), 1)
			for s in [sx, sy, sz]:
				s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				row.add_child(s)
			var apply_v := func(_v: float):
				_commit_prop(pname, Vector3(sx.value, sy.value, sz.value))
			sx.value_changed.connect(apply_v)
			sy.value_changed.connect(apply_v)
			sz.value_changed.connect(apply_v)
			return HFUIFactoryType.make_label_row(label, row)
	return null


func _build_targets_ui() -> void:
	var sep := HSeparator.new()
	_targets_vbox.add_child(sep)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 4)
	_targets_vbox.add_child(hdr)

	var lbl := Label.new()
	lbl.text = HFTranslationType.t("Targets") + ":"
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(lbl)

	var link_menu := MenuButton.new()
	link_menu.text = "+ " + HFTranslationType.t("Link Target")
	link_menu.flat = false
	link_menu.theme_type_variation = "FlatMenuButton"
	link_menu.focus_mode = Control.FOCUS_NONE
	var popup := link_menu.get_popup()
	var candidates: Array[Node3D] = []
	link_menu.about_to_popup.connect(func():
		popup.clear()
		candidates.clear()
		var root := _target.get_tree().edited_scene_root if (_target and _target.is_inside_tree() and Engine.is_editor_hint()) else null
		if root == null and _target:
			root = _target.get_parent()
		if root:
			_collect_target_candidates(root, candidates)
		if candidates.is_empty():
			popup.add_item(HFTranslationType.t("No linkable targets"), -1)
			popup.set_item_disabled(0, true)
			return
		for i in candidates.size():
			var c := candidates[i]
			popup.add_item("%s (%s)" % [c.name, c.get_class()], i)
	)
	popup.id_pressed.connect(func(id: int):
		if id >= 0 and id < candidates.size() and is_instance_valid(_target):
			_add_target_node(candidates[id])
	)
	hdr.add_child(link_menu)

	var raw_targets = _target.get("targets")
	if raw_targets is Array:
		for i in raw_targets.size():
			var path: NodePath = raw_targets[i]
			var resolved := _target.get_node_or_null(path)
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 4)
			var tl := Label.new()
			tl.text = "→ " + (resolved.name if resolved else str(path))
			tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			tl.clip_text = true
			row.add_child(tl)
			var rm := Button.new()
			rm.text = "×"
			rm.flat = true
			rm.focus_mode = Control.FOCUS_NONE
			var idx: int = i
			rm.pressed.connect(func(): _remove_target_index(idx))
			row.add_child(rm)
			_targets_vbox.add_child(row)


func _collect_target_candidates(node: Node, out: Array[Node3D]) -> void:
	if node != _target and node is Node3D:
		if _is_logic_node(node) or node.has_method("trigger"):
			out.append(node as Node3D)
	for ch in node.get_children():
		_collect_target_candidates(ch, out)


func _add_target_node(target_node: Node3D) -> void:
	if _target == null or not is_instance_valid(_target):
		return
	var rel: NodePath = _target.get_path_to(target_node)
	var arr: Array = Array(_target.get("targets")) if _target.get("targets") is Array else []
	if not arr.has(rel):
		arr.append(rel)
		var typed: Array[NodePath] = []
		for p in arr:
			typed.append(p)
		_commit_prop("targets", typed)
		_rebuild()


func _remove_target_index(idx: int) -> void:
	if _target == null or not is_instance_valid(_target):
		return
	var arr: Array = Array(_target.get("targets")) if _target.get("targets") is Array else []
	if idx >= 0 and idx < arr.size():
		arr.remove_at(idx)
		var typed: Array[NodePath] = []
		for p in arr:
			typed.append(p)
		_commit_prop("targets", typed)
		_rebuild()


func _commit_prop(pname: String, new_val: Variant) -> void:
	if _target == null or not is_instance_valid(_target):
		return
	var old_val: Variant = _target.get(pname)
	if old_val == new_val:
		return
	if _undo_redo != null and Engine.is_editor_hint():
		_undo_redo.create_action("Edit %s.%s" % [_target.name, pname])
		_undo_redo.add_do_property(_target, pname, new_val)
		_undo_redo.add_undo_property(_target, pname, old_val)
		_undo_redo.commit_action()
	else:
		_target.set(pname, new_val)
	_target.notify_property_list_changed()


func _on_attach_script_pressed() -> void:
	if _target == null or not is_instance_valid(_target):
		return
	var idx := _preset_opt.selected
	if idx < 0 or idx >= _available_presets.size():
		return
	var spath := str(_available_presets[idx]["path"])
	var scr := ResourceLoader.load(spath)
	if not (scr is Script):
		return
	if _is_draft_brush(_target):
		_convert_brush_to_prop_detail(_target, scr)
		return
	if _is_complex_prefab(_target):
		_pending_script = scr
		_show_purify_dialog()
		return
	_apply_script_directly(_target, scr)


func _convert_brush_to_prop_detail(brush_node: Node, scr: Script) -> StaticBody3D:
	if brush_node == null or not is_instance_valid(brush_node) or not (brush_node is Node3D):
		return null
	var src := brush_node as Node3D
	var mesh_inst: MeshInstance3D = src.get("mesh_instance") as MeshInstance3D
	if mesh_inst == null or mesh_inst.mesh == null:
		return null
	var level_root: Node = src.get_parent()
	while level_root != null and not level_root.has_method("create_brush_from_info"):
		level_root = level_root.get_parent()
	var target_parent: Node = src.get_parent()
	if level_root != null:
		var ent_node: Variant = level_root.get("entities_node")
		if ent_node is Node and is_instance_valid(ent_node):
			target_parent = ent_node as Node
		else:
			target_parent = level_root
	if target_parent == null:
		return null
	var owner_root: Node = (
		src.get_tree().edited_scene_root
		if (src.is_inside_tree() and Engine.is_editor_hint())
		else src.owner
	)
	var prop := StaticBody3D.new()
	prop.name = "%s_Prop" % src.name
	var src_xf := src.global_transform if src.is_inside_tree() else src.transform
	if target_parent is Node3D and (target_parent as Node3D).is_inside_tree():
		prop.transform = (target_parent as Node3D).global_transform.affine_inverse() * src_xf
	else:
		prop.transform = src_xf
	prop.set_meta(&"hf_prop_detail", true)
	prop.set_script(scr)

	var vis := MeshInstance3D.new()
	vis.name = "Mesh"
	vis.mesh = mesh_inst.mesh.duplicate()
	if src.get("material_override") is Material:
		vis.material_override = src.get("material_override")
	elif mesh_inst.material_override is Material:
		vis.material_override = mesh_inst.material_override
	prop.add_child(vis)

	var col := CollisionShape3D.new()
	col.name = "Collision"
	var shape: Shape3D = vis.mesh.create_convex_shape()
	if shape == null:
		shape = vis.mesh.create_trimesh_shape()
	col.shape = shape
	prop.add_child(col)

	var was_visible: bool = src.visible
	if _undo_redo != null and Engine.is_editor_hint():
		_undo_redo.create_action("Convert Brush to Logic prop_detail")
		_undo_redo.add_do_method(target_parent, "add_child", prop)
		if owner_root:
			_undo_redo.add_do_method(self, "_assign_owner_recursive", prop, owner_root)
		_undo_redo.add_do_property(src, "visible", false)
		_undo_redo.add_do_reference(prop)
		_undo_redo.add_undo_method(target_parent, "remove_child", prop)
		_undo_redo.add_undo_property(src, "visible", was_visible)
		_undo_redo.commit_action()
	else:
		target_parent.add_child(prop)
		if owner_root:
			_assign_owner_recursive(prop, owner_root)
		src.visible = false
	_target = prop
	if Engine.is_editor_hint():
		var sel := EditorInterface.get_selection()
		sel.clear()
		sel.add_node(prop)
	_rebuild()
	return prop


func _apply_script_directly(node: Node, scr: Script) -> void:
	var old_scr = node.get_script()
	if _undo_redo != null and Engine.is_editor_hint():
		_undo_redo.create_action("Attach Logic Script")
		_undo_redo.add_do_method(node, "set_script", scr)
		_undo_redo.add_undo_method(node, "set_script", old_scr)
		_undo_redo.commit_action()
	else:
		node.set_script(scr)
	_rebuild()


func _reload_available_presets() -> void:
	_available_presets = HFLogicRegistryType.get_available_scripts()
	if _preset_opt == null:
		return
	var prev_sel := _preset_opt.selected
	_preset_opt.clear()
	for p in _available_presets:
		_preset_opt.add_item(str(p.get("label", "")))
	if prev_sel >= 0 and prev_sel < _preset_opt.item_count:
		_preset_opt.select(prev_sel)
	_preset_opt.visible = not _available_presets.is_empty()


func _on_pick_script_pressed() -> void:
	if _target == null or not is_instance_valid(_target):
		return
	if _script_dialog == null or not is_instance_valid(_script_dialog):
		_script_dialog = FileDialog.new()
		_script_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_script_dialog.access = FileDialog.ACCESS_RESOURCES
		_script_dialog.title = HFTranslationType.t("Select Logic Script (.gd)")
		_script_dialog.filters = PackedStringArray(["*.gd ; GDScript"])
		_script_dialog.file_selected.connect(_on_custom_script_selected)
		add_child(_script_dialog)
	_script_dialog.popup_centered_ratio(0.55)


func _on_custom_script_selected(path: String) -> void:
	if _target == null or not is_instance_valid(_target):
		return
	var scr := ResourceLoader.load(path)
	if not (scr is Script):
		return
	if _is_draft_brush(_target):
		_convert_brush_to_prop_detail(_target, scr as Script)
		return
	if _is_complex_prefab(_target):
		_pending_script = scr as Script
		_show_purify_dialog()
		return
	_apply_script_directly(_target, scr as Script)


func _on_convert_static_pressed() -> void:
	if _target == null or not is_instance_valid(_target) or not _is_draft_brush(_target):
		return
	_convert_brush_to_prop_detail(_target, null)


static func _find_animation_player(node: Node) -> AnimationPlayer:
	if node == null:
		return null
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for ch in node.get_children():
		var found := _find_animation_player(ch)
		if found != null:
			return found
	return null


func _build_animation_row(node: Node) -> void:
	if _anim_row == null:
		return
	var ap := _find_animation_player(node)
	if ap == null:
		return
	var anims := ap.get_animation_list()
	if anims.is_empty():
		return
	_anim_row.visible = true
	var lbl := Label.new()
	lbl.text = HFTranslationType.t("Animation")
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_anim_row.add_child(lbl)

	var opt := HFUIFactoryType.fit_option(OptionButton.new())
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var selected_idx := 0
	var active_name := ap.autoplay if ap.autoplay != "" else ap.current_animation
	for i in range(anims.size()):
		var aname := str(anims[i])
		opt.add_item(aname)
		if aname == active_name:
			selected_idx = i
	opt.select(selected_idx)
	_anim_row.add_child(opt)

	var play_btn := Button.new()
	play_btn.text = HFTranslationType.t("Play")
	play_btn.focus_mode = Control.FOCUS_NONE
	play_btn.pressed.connect(func():
		if is_instance_valid(ap) and opt.selected >= 0:
			ap.play(opt.get_item_text(opt.selected))
	)
	_anim_row.add_child(play_btn)

	var stop_btn := Button.new()
	stop_btn.text = HFTranslationType.t("Stop")
	stop_btn.focus_mode = Control.FOCUS_NONE
	stop_btn.pressed.connect(func():
		if is_instance_valid(ap):
			ap.stop()
	)
	_anim_row.add_child(stop_btn)

	var auto_btn := CheckBox.new()
	auto_btn.text = HFTranslationType.t("Autoplay")
	auto_btn.focus_mode = Control.FOCUS_NONE
	auto_btn.button_pressed = (ap.autoplay != "" and opt.selected >= 0 and ap.autoplay == opt.get_item_text(opt.selected))
	auto_btn.toggled.connect(func(on: bool):
		if not is_instance_valid(ap) or opt.selected < 0:
			return
		var target_anim := opt.get_item_text(opt.selected) if on else ""
		var old_anim := ap.autoplay
		if _undo_redo != null and Engine.is_editor_hint():
			_undo_redo.create_action("Set Model Autoplay Animation")
			_undo_redo.add_do_property(ap, "autoplay", target_anim)
			_undo_redo.add_undo_property(ap, "autoplay", old_anim)
			_undo_redo.commit_action()
		else:
			ap.autoplay = target_anim
	)
	_anim_row.add_child(auto_btn)


static func _is_logic_node(node: Node) -> bool:
	return HFLogicRegistryType.is_logic_node(node)


static func _is_complex_prefab(node: Node) -> bool:
	if node.get_script() != null and not _is_logic_node(node):
		return true
	return _has_non_static_child(node)


static func _has_non_static_child(node: Node) -> bool:
	for ch in node.get_children():
		if not (ch is MeshInstance3D or ch is CollisionShape3D or ch is StaticBody3D or ch is Node3D):
			return true
		if ch.get_script() != null:
			return true
		if _has_non_static_child(ch):
			return true
	return false


func _show_purify_dialog() -> void:
	if not _purify_dialog:
		_purify_dialog = ConfirmationDialog.new()
		_purify_dialog.title = HFTranslationType.t("Convert to Static Logic Prop (prop_detail)")
		_purify_dialog.dialog_text = HFTranslationType.t(
			"This prefab contains scripts or non-static nodes. Attaching a Logic script will strip all children except Mesh and Collision in this level instance, converting it to a static/mover prop_detail (the source .tscn on disk is not modified).\n\nContinue?"
		)
		_purify_dialog.confirmed.connect(_on_purify_confirmed)
		add_child(_purify_dialog)
	_purify_dialog.popup_centered()


func _on_purify_confirmed() -> void:
	if _target == null or not is_instance_valid(_target) or _pending_script == null:
		return
	var src := _target as Node3D
	var parent := src.get_parent()
	if parent == null:
		return
	var scr := _pending_script
	_pending_script = null
	var owner_root := src.get_tree().edited_scene_root if (src.is_inside_tree() and Engine.is_editor_hint()) else src.owner
	var prop := StaticBody3D.new()
	prop.name = src.name
	prop.transform = src.transform
	prop.set_script(scr)
	_extract_mesh_and_collision(src, src.global_transform.affine_inverse(), prop)

	var idx := src.get_index()
	if _undo_redo != null and Engine.is_editor_hint():
		_undo_redo.create_action("Convert Prefab to Logic prop_detail")
		_undo_redo.add_do_method(parent, "remove_child", src)
		_undo_redo.add_do_method(parent, "add_child", prop)
		_undo_redo.add_do_method(parent, "move_child", prop, idx)
		if owner_root:
			_undo_redo.add_do_method(self, "_assign_owner_recursive", prop, owner_root)
		_undo_redo.add_do_reference(prop)
		_undo_redo.add_undo_method(parent, "remove_child", prop)
		_undo_redo.add_undo_method(parent, "add_child", src)
		_undo_redo.add_undo_method(parent, "move_child", src, idx)
		_undo_redo.add_undo_reference(src)
		_undo_redo.commit_action()
	else:
		parent.remove_child(src)
		parent.add_child(prop)
		parent.move_child(prop, idx)
		if owner_root:
			_assign_owner_recursive(prop, owner_root)
	_target = prop
	if Engine.is_editor_hint():
		var sel := EditorInterface.get_selection()
		sel.clear()
		sel.add_node(prop)
	_rebuild()


static func _extract_mesh_and_collision(node: Node, root_inv: Transform3D, dst: Node3D) -> void:
	for ch in node.get_children():
		if ch is MeshInstance3D:
			var m := (ch as MeshInstance3D).duplicate() as MeshInstance3D
			m.transform = root_inv * (ch as Node3D).global_transform
			dst.add_child(m)
		elif ch is CollisionShape3D:
			var c := (ch as CollisionShape3D).duplicate() as CollisionShape3D
			c.transform = root_inv * (ch as Node3D).global_transform
			dst.add_child(c)
		_extract_mesh_and_collision(ch, root_inv, dst)


func _assign_owner_recursive(node: Node, owner_root: Node) -> void:
	if node != owner_root:
		node.owner = owner_root
	for ch in node.get_children():
		_assign_owner_recursive(ch, owner_root)


func _on_open_script_pressed() -> void:
	if _target == null or not is_instance_valid(_target):
		return
	var scr := _target.get_script() as Script
	if scr and Engine.is_editor_hint():
		EditorInterface.edit_script(scr)
