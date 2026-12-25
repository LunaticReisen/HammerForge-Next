@tool
class_name HFBlendRecipeDrawer
extends PanelContainer
## Collapsible left-side 4-slot Blend Material recipe drawer inside Material Browser.
## Shown on demand when a Blend ShaderMaterial is selected or created (0px when hidden).

signal close_requested
signal paint_requested(material: ShaderMaterial)
signal inspect_requested(material: ShaderMaterial)
signal slot_changed(material: ShaderMaterial, slot_idx: int)
signal rename_requested(material: ShaderMaterial, new_name: String)
signal delete_requested(material: ShaderMaterial)

const HFBlendMaterialHelperType = preload("../systems/hf_blend_material_helper.gd")
const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFShapeIconsType = preload("res://addons/hammerforge/ui/hf_shape_icons.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

const DRAWER_WIDTH := 268.0
const SLOT_ACCENTS := [
	Color(0.56, 0.58, 0.62, 0.90),  # Base
	Color(0.76, 0.44, 0.36, 0.90),  # R
	Color(0.42, 0.64, 0.40, 0.90),  # G
	Color(0.42, 0.55, 0.74, 0.90),  # B
]

var _material: ShaderMaterial = null
var _material_resolver: Callable = Callable()
var _undo_commit_cb: Callable = Callable()
var _contrast_before_snap: Dictionary = {}
var _badge_label: Label = null
var _title_label: Label = null
var _title_edit: LineEdit = null
var _rename_btn: Button = null
var _delete_btn: Button = null
var _renaming_active := false
var _slot_panels: Array[PanelContainer] = []
var _slot_thumbs: Array[TextureRect] = []
var _slot_color_rects: Array[ColorRect] = []
var _slot_key_labels: Array[Label] = []
var _slot_names: Array[Label] = []
var _slot_hovered: Array[bool] = [false, false, false, false]
var _contrast_slider: HSlider = null
var _contrast_val_label: Label = null
var _paint_btn: Button = null
var _inspect_btn: Button = null
var _syncing_ui := false
var _applying_theme := false


func _init() -> void:
	name = "HFBlendRecipeDrawer"
	custom_minimum_size.x = DRAWER_WIDTH
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	visible = false

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 7)
	margin.add_theme_constant_override("margin_right", 7)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(root)

	# Header: subtle Godot-native tag + file name + close button
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 5)
	root.add_child(header)

	_badge_label = Label.new()
	_badge_label.text = "BLEND"
	_badge_label.add_theme_font_size_override("font_size", 9)
	header.add_child(_badge_label)

	_title_label = Label.new()
	_title_label.text = ""
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title_label.add_theme_font_size_override("font_size", 12)
	_title_label.mouse_filter = Control.MOUSE_FILTER_STOP
	_title_label.tooltip_text = HFTranslationType.t("Click to rename blend material")
	_title_label.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			begin_rename()
	)
	header.add_child(_title_label)

	_title_edit = LineEdit.new()
	_title_edit.name = "BlendTitleEdit"
	_title_edit.visible = false
	_title_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_edit.custom_minimum_size.y = 22
	_title_edit.add_theme_font_size_override("font_size", 11)
	_title_edit.text_submitted.connect(_commit_rename)
	_title_edit.focus_exited.connect(func():
		if _renaming_active:
			_commit_rename(_title_edit.text)
	)
	_title_edit.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventKey and (ev as InputEventKey).pressed and (ev as InputEventKey).keycode == KEY_ESCAPE:
			_cancel_rename()
			_title_edit.accept_event()
	)
	header.add_child(_title_edit)

	_rename_btn = Button.new()
	_rename_btn.name = "BlendRenameBtn"
	_rename_btn.theme_type_variation = "FlatButton"
	_rename_btn.flat = false
	_rename_btn.focus_mode = Control.FOCUS_NONE
	_rename_btn.custom_minimum_size = Vector2(20, 20)
	_rename_btn.tooltip_text = HFTranslationType.t("Rename blend material")
	_rename_btn.pressed.connect(begin_rename)
	header.add_child(_rename_btn)

	var close_btn := Button.new()
	close_btn.text = "×"
	close_btn.theme_type_variation = "FlatButton"
	close_btn.flat = false
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.custom_minimum_size = Vector2(20, 20)
	close_btn.tooltip_text = HFTranslationType.t("Close blend drawer")
	close_btn.pressed.connect(func(): close_requested.emit())
	header.add_child(close_btn)

	# Scrollable body keeps drawer safe inside short 198px 1920x1200 bottom docks
	var scroll := ScrollContainer.new()
	scroll.name = "BlendBodyScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(scroll)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 5)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)

	# 2x2 slot grid (Base / R / G / B)
	var slots_grid := GridContainer.new()
	slots_grid.columns = 2
	slots_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slots_grid.add_theme_constant_override("h_separation", 4)
	slots_grid.add_theme_constant_override("v_separation", 4)
	body.add_child(slots_grid)

	for i in range(4):
		var slot_card := _build_slot_card(i)
		slots_grid.add_child(slot_card)

	# Height blend contrast slider
	var contrast_row := HBoxContainer.new()
	contrast_row.add_theme_constant_override("separation", 5)
	body.add_child(contrast_row)

	var c_lbl := Label.new()
	c_lbl.text = HFTranslationType.t("Height Blend")
	c_lbl.add_theme_font_size_override("font_size", 11)
	contrast_row.add_child(c_lbl)

	_contrast_slider = HSlider.new()
	_contrast_slider.min_value = 0.0
	_contrast_slider.max_value = 1.0
	_contrast_slider.step = 0.05
	_contrast_slider.value = 0.65
	_contrast_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_contrast_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_contrast_slider.value_changed.connect(_on_contrast_changed)
	_contrast_slider.drag_started.connect(_on_contrast_drag_started)
	_contrast_slider.drag_ended.connect(_on_contrast_drag_ended)
	contrast_row.add_child(_contrast_slider)

	_contrast_val_label = Label.new()
	_contrast_val_label.text = "0.65"
	_contrast_val_label.custom_minimum_size.x = 30
	_contrast_val_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_contrast_val_label.add_theme_font_size_override("font_size", 11)
	contrast_row.add_child(_contrast_val_label)

	# Pinned compact footer actions: Paint / Inspector / Delete icon
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 4)
	root.add_child(footer)

	_paint_btn = Button.new()
	_paint_btn.name = "BlendPaintBtn"
	_paint_btn.text = HFTranslationType.t("Paint in 3D")
	_paint_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_paint_btn.custom_minimum_size.y = 24
	_paint_btn.focus_mode = Control.FOCUS_NONE
	_paint_btn.pressed.connect(func():
		if _material != null:
			paint_requested.emit(_material)
	)
	footer.add_child(_paint_btn)

	_inspect_btn = Button.new()
	_inspect_btn.name = "BlendInspectBtn"
	_inspect_btn.text = HFTranslationType.t("Inspector")
	_inspect_btn.custom_minimum_size.y = 24
	_inspect_btn.focus_mode = Control.FOCUS_NONE
	_inspect_btn.tooltip_text = HFTranslationType.t(
		"Inspect ShaderMaterial in Godot Inspector (supports custom shaders)"
	)
	_inspect_btn.pressed.connect(func():
		if _material != null:
			inspect_requested.emit(_material)
	)
	footer.add_child(_inspect_btn)

	_delete_btn = Button.new()
	_delete_btn.name = "BlendDeleteBtn"
	_delete_btn.text = ""
	_delete_btn.custom_minimum_size = Vector2(24, 24)
	_delete_btn.focus_mode = Control.FOCUS_NONE
	_delete_btn.tooltip_text = HFTranslationType.t("Delete blend material (moves .tres to Trash)")
	_delete_btn.pressed.connect(func():
		if _material != null:
			delete_requested.emit(_material)
	)
	footer.add_child(_delete_btn)

	apply_theme()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		apply_theme()


func set_material_resolver(cb: Callable) -> void:
	_material_resolver = cb


func set_undo_commit_callback(cb: Callable) -> void:
	_undo_commit_cb = cb


func apply_theme() -> void:
	if _applying_theme:
		return
	_applying_theme = true
	var base: Control = EditorInterface.get_base_control() if Engine.is_editor_hint() else self
	var pal := HFEditorTheme.get_palette(base, self)
	var font_col := HFEditorTheme.get_editor_color(base, self, "font_color", Color(0.18, 0.19, 0.21))
	var muted_col := HFEditorTheme.get_editor_color(base, self, "font_disabled_color", Color(0.48, 0.50, 0.54))
	add_theme_stylebox_override("panel", HFEditorTheme.make_l2_inner_card_stylebox(base, self, 0, 0, 4))
	if _badge_label and is_instance_valid(_badge_label):
		var badge_sb := StyleBoxFlat.new()
		badge_sb.bg_color = pal["band"]
		badge_sb.set_corner_radius_all(2)
		badge_sb.content_margin_left = 4
		badge_sb.content_margin_right = 4
		badge_sb.content_margin_top = 1
		badge_sb.content_margin_bottom = 1
		_badge_label.add_theme_stylebox_override("normal", badge_sb)
		_badge_label.add_theme_color_override("font_color", muted_col)
	if _title_label and is_instance_valid(_title_label):
		_title_label.add_theme_color_override("font_color", font_col)
	if _rename_btn and is_instance_valid(_rename_btn):
		var edit_ic := HFShapeIconsType.get_hud_icon("pencil")
		if edit_ic == null:
			edit_ic = HFEditorTheme.find_editor_icon(base, self, ["Edit", "Tools"])
		_rename_btn.icon = edit_ic
		_rename_btn.text = "" if edit_ic != null else "✎"
		_rename_btn.add_theme_constant_override("icon_max_width", 13)
		_rename_btn.remove_meta("hf_hud_style_key")
		HFEditorTheme.style_hud_button(_rename_btn, base, self, "normal")
	if _paint_btn and is_instance_valid(_paint_btn):
		_paint_btn.remove_meta("hf_hud_style_key")
		HFEditorTheme.style_hud_button(_paint_btn, base, self, "active")
	if _inspect_btn and is_instance_valid(_inspect_btn):
		_inspect_btn.remove_meta("hf_hud_style_key")
		HFEditorTheme.style_hud_button(_inspect_btn, base, self, "normal")
	if _delete_btn and is_instance_valid(_delete_btn):
		var del_ic := HFShapeIconsType.get_hud_icon("trash")
		if del_ic == null:
			del_ic = HFEditorTheme.find_editor_icon(base, self, ["Remove", "Clear"])
		_delete_btn.icon = del_ic
		_delete_btn.text = "" if del_ic != null else "×"
		_delete_btn.add_theme_constant_override("icon_max_width", 14)
		_delete_btn.remove_meta("hf_hud_style_key")
		HFEditorTheme.style_hud_button(_delete_btn, base, self, "danger")
	for i in range(_slot_key_labels.size()):
		if _slot_key_labels[i] and is_instance_valid(_slot_key_labels[i]):
			_slot_key_labels[i].add_theme_color_override("font_color", font_col)
	for i in range(_slot_names.size()):
		if _slot_names[i] and is_instance_valid(_slot_names[i]):
			_slot_names[i].add_theme_color_override("font_color", muted_col)
	for i in range(_slot_panels.size()):
		var panel := _slot_panels[i]
		if panel and is_instance_valid(panel):
			panel.add_theme_stylebox_override("panel", _make_slot_stylebox(_slot_hovered[i]))
	_applying_theme = false


func get_blend_material() -> ShaderMaterial:
	return _material


func begin_rename() -> void:
	if _material == null or _title_edit == null or _title_label == null:
		return
	_renaming_active = true
	var cur := _material.resource_path.get_file().get_basename()
	if cur == "":
		cur = str(_material.get_meta(HFBlendMaterialHelperType.META_PROPOSED_NAME, _material.resource_name))
	if cur == "":
		cur = "blend_mat"
	_title_label.visible = false
	_title_edit.visible = true
	_title_edit.text = cur
	_title_edit.grab_focus()
	_title_edit.select_all()


func _cancel_rename() -> void:
	_renaming_active = false
	if _title_edit:
		_title_edit.visible = false
	if _title_label:
		_title_label.visible = true


func _commit_rename(new_text: String) -> void:
	if not _renaming_active:
		return
	_renaming_active = false
	if _title_edit:
		_title_edit.visible = false
	if _title_label:
		_title_label.visible = true
	var cleaned := new_text.strip_edges()
	if _material != null and cleaned != "":
		rename_requested.emit(_material, cleaned)


func set_blend_material(mat: ShaderMaterial) -> void:
	_cancel_rename()
	_material = mat
	if mat == null:
		visible = false
		return
	visible = true
	refresh()


func refresh() -> void:
	if _material == null:
		return
	var is_draft := HFBlendMaterialHelperType.is_ephemeral(_material)
	if _badge_label:
		_badge_label.text = "DRAFT" if is_draft else "BLEND"
		_badge_label.tooltip_text = (
			HFTranslationType.t("Unsaved draft — add a 2nd slot, rename, adjust blend, inspect, or paint to save")
			if is_draft
			else HFTranslationType.t("4-layer vertex-color blend material")
		)
	var title := _material.resource_path.get_file()
	if title == "":
		title = _material.resource_name if _material.resource_name != "" else "Blend Material"
	if _title_label:
		_title_label.text = title
		_title_label.tooltip_text = (
			(_material.resource_path + "\n" if _material.resource_path != "" else "")
			+ HFTranslationType.t("Click to rename blend material")
		)

	for i in range(4):
		var info := HFBlendMaterialHelperType.get_slot_info(_material, i)
		if info.is_empty():
			continue
		var tex: Texture2D = info.get("texture") as Texture2D
		var tint: Color = info.get("tint", Color.WHITE) as Color
		if i < _slot_thumbs.size():
			_slot_thumbs[i].texture = tex
			_slot_thumbs[i].visible = tex != null
		if i < _slot_color_rects.size():
			_slot_color_rects[i].color = tint
			_slot_color_rects[i].visible = tex == null
		if i < _slot_names.size():
			_slot_names[i].text = str(info.get("name", "(empty)"))
			_slot_names[i].tooltip_text = str(info.get("path", ""))

	var hc := HFBlendMaterialHelperType.get_height_contrast(_material)
	_syncing_ui = true
	if _contrast_slider:
		_contrast_slider.value = hc
	if _contrast_val_label:
		_contrast_val_label.text = "%.2f" % hc
	_syncing_ui = false


func _build_slot_card(slot_idx: int) -> PanelContainer:
	var card := PanelContainer.new()
	card.name = "BlendSlot%d" % slot_idx
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0, 36)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.tooltip_text = HFTranslationType.t(
		"Drop a material or texture here. Right-click to clear."
	)
	card.set_drag_forwarding(
		Callable(),
		_can_drop_on_slot.bind(slot_idx),
		_drop_on_slot.bind(slot_idx)
	)
	card.gui_input.connect(_on_slot_gui_input.bind(slot_idx))
	card.mouse_entered.connect(func():
		_slot_hovered[slot_idx] = true
		card.add_theme_stylebox_override("panel", _make_slot_stylebox(true))
	)
	card.mouse_exited.connect(func():
		_slot_hovered[slot_idx] = false
		card.add_theme_stylebox_override("panel", _make_slot_stylebox(false))
	)
	card.add_theme_stylebox_override("panel", _make_slot_stylebox(false))

	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 3)
	m.add_theme_constant_override("margin_right", 4)
	m.add_theme_constant_override("margin_top", 3)
	m.add_theme_constant_override("margin_bottom", 3)
	card.add_child(m)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 5)
	hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(hbox)

	var accent_bar := ColorRect.new()
	accent_bar.custom_minimum_size = Vector2(3, 24)
	accent_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	accent_bar.color = SLOT_ACCENTS[slot_idx]
	accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(accent_bar)

	var sw_wrap := Control.new()
	sw_wrap.custom_minimum_size = Vector2(24, 24)
	sw_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sw_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(sw_wrap)

	var color_rect := ColorRect.new()
	color_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	color_rect.color = HFBlendMaterialHelperType.DEFAULT_TINTS[slot_idx]
	color_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sw_wrap.add_child(color_rect)

	var tex_rect := TextureRect.new()
	tex_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tex_rect.visible = false
	sw_wrap.add_child(tex_rect)

	var text_col := VBoxContainer.new()
	text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	text_col.add_theme_constant_override("separation", 0)
	text_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hbox.add_child(text_col)

	var key_lbl := Label.new()
	key_lbl.text = "[%d] %s" % [slot_idx + 1, str(HFBlendMaterialHelperType.SLOT_LABELS[slot_idx])]
	key_lbl.add_theme_font_size_override("font_size", 10)
	key_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text_col.add_child(key_lbl)

	var name_lbl := Label.new()
	name_lbl.text = "(empty)"
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.add_theme_font_size_override("font_size", 10)
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text_col.add_child(name_lbl)

	_slot_panels.append(card)
	_slot_thumbs.append(tex_rect)
	_slot_color_rects.append(color_rect)
	_slot_key_labels.append(key_lbl)
	_slot_names.append(name_lbl)
	return card


func _make_slot_stylebox(highlighted: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	var base: Control = EditorInterface.get_base_control() if Engine.is_editor_hint() else self
	var pal := HFEditorTheme.get_palette(base, self)
	var accent := HFEditorTheme.get_editor_color(base, self, "accent_color", Color(0.35, 0.58, 0.90))
	sb.bg_color = pal["row_alt"] if not highlighted else pal["tile"]
	if highlighted:
		sb.border_color = Color(accent.r, accent.g, accent.b, 0.65)
		sb.set_border_width_all(1)
	else:
		sb.set_border_width_all(0)
	sb.set_corner_radius_all(3)
	return sb


func _extract_drop_source(data: Variant) -> Variant:
	if not (data is Dictionary):
		return null
	var dtype := str(data.get("type", ""))
	if dtype == "hammerforge_material":
		if bool(data.get("hidden", false)):
			return null
		var idx := int(data.get("index", -1))
		if idx >= 0 and _material_resolver.is_valid():
			var mat: Variant = _material_resolver.call(idx)
			if mat is Material and not HFBlendMaterialHelperType.is_blend_material(mat as Material):
				return mat
		return null
	if dtype == "files" or dtype == "files_and_dirs":
		var files: Variant = data.get("files", [])
		if files is Array or files is PackedStringArray:
			for raw in files:
				var p := str(raw)
				var ext := p.get_extension().to_lower()
				if ext in ["tres", "material", "png", "jpg", "jpeg", "webp"]:
					return p
	return null


func _can_drop_on_slot(_at_pos: Vector2, data: Variant, _slot_idx: int) -> bool:
	return _material != null and _extract_drop_source(data) != null


func _drop_on_slot(_at_pos: Vector2, data: Variant, slot_idx: int) -> void:
	if _material == null:
		return
	var src: Variant = _extract_drop_source(data)
	if src == null:
		return
	var before_snap := HFBlendMaterialHelperType.capture_recipe_snapshot(_material)
	if HFBlendMaterialHelperType.apply_source_to_slot(_material, slot_idx, src):
		var after_snap := HFBlendMaterialHelperType.capture_recipe_snapshot(_material)
		refresh()
		slot_changed.emit(_material, slot_idx)
		if _undo_commit_cb.is_valid():
			_undo_commit_cb.call("Edit Blend Material Slot", _material, before_snap, after_snap)


func _on_slot_gui_input(event: InputEvent, slot_idx: int) -> void:
	if _material == null:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			var before_snap := HFBlendMaterialHelperType.capture_recipe_snapshot(_material)
			HFBlendMaterialHelperType.clear_slot(_material, slot_idx)
			var after_snap := HFBlendMaterialHelperType.capture_recipe_snapshot(_material)
			refresh()
			slot_changed.emit(_material, slot_idx)
			if _undo_commit_cb.is_valid():
				_undo_commit_cb.call("Clear Blend Material Slot", _material, before_snap, after_snap)


func _on_contrast_drag_started() -> void:
	if _material != null:
		_contrast_before_snap = HFBlendMaterialHelperType.capture_recipe_snapshot(_material)
	else:
		_contrast_before_snap = {}


func _on_contrast_drag_ended(changed: bool) -> void:
	if changed and _material != null and not _contrast_before_snap.is_empty():
		var after_snap := HFBlendMaterialHelperType.capture_recipe_snapshot(_material)
		if _undo_commit_cb.is_valid():
			_undo_commit_cb.call(
				"Adjust Blend Height Contrast", _material, _contrast_before_snap, after_snap
			)
	_contrast_before_snap = {}


func _on_contrast_changed(value: float) -> void:
	if _contrast_val_label:
		_contrast_val_label.text = "%.2f" % value
	if _syncing_ui or _material == null:
		return
	HFBlendMaterialHelperType.set_height_contrast(_material, value)
