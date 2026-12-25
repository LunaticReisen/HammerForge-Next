@tool
class_name HFUIFactory
extends RefCounted
## Static factory for the repeated dock UI patterns (labeled rows, spinboxes,
## checkboxes, buttons, sections). Replaces the 100+ inline copies of
## `var row = HBoxContainer.new(); var lbl = Label.new(); ...` scattered
## across dock.gd and the tab builders.
##
## All methods return ready-to-add Control nodes. Callers add them to their
## parent container. Sizing flags default to expand-fill where useful.

# Preloaded under its global name so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const HFBakeSplit = preload("../hf_bake_split.gd")
@warning_ignore_restore("shadowed_global_identifier")
const HFTranslationType = preload("../hf_translation.gd")
const HFEditorTheme = preload("hf_editor_theme.gd")


static func make_label_row(
	label_text: String, control: Control, label_min_width: int = 0
) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	var label := Label.new()
	label.text = label_text
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.tooltip_text = label_text
	if label_min_width > 0:
		label.custom_minimum_size.x = label_min_width
	else:
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.size_flags_stretch_ratio = 0.38
	row.add_child(label)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if label_min_width <= 0:
		control.size_flags_stretch_ratio = 0.62
	row.add_child(control)
	return row


static var _transparent_1px_tex: ImageTexture = null


static func _get_transparent_1px_tex() -> ImageTexture:
	if _transparent_1px_tex == null:
		var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		img.fill(Color(0, 0, 0, 0))
		_transparent_1px_tex = ImageTexture.create_from_image(img)
	return _transparent_1px_tex


## Styles a native EditorSpinSlider with the V8.2 recessed grey well and a sleek
## 2px accent_color bottom progress bar (hiding the bulky square grabber dot).
static func style_compact_spin_slider(
	slider: Control, base_control: Control = null, owner: Control = null
) -> void:
	if slider == null or not is_instance_valid(slider) or slider is SpinBox:
		return
	var resolved_base := base_control
	if resolved_base == null and Engine.is_editor_hint():
		resolved_base = EditorInterface.get_base_control()
	var is_light := HFEditorTheme.is_light_editor(resolved_base, owner if owner != null else slider)
	var accent_c := HFEditorTheme.get_editor_color(
		resolved_base, owner if owner != null else slider, "accent_color", Color(0.24, 0.52, 0.94)
	)
	var base_dark := HFEditorTheme.get_editor_color(
		resolved_base, owner if owner != null else slider, "base_color", Color(0.20, 0.22, 0.25)
	)
	var n_sb := StyleBoxFlat.new()
	n_sb.corner_radius_top_left = 4
	n_sb.corner_radius_top_right = 4
	n_sb.corner_radius_bottom_right = 4
	n_sb.corner_radius_bottom_left = 4
	n_sb.content_margin_left = 6
	n_sb.content_margin_right = 6
	n_sb.content_margin_top = 2
	n_sb.content_margin_bottom = 2
	n_sb.set_border_width_all(1)
	n_sb.bg_color = Color(0.918, 0.918, 0.918) if is_light else base_dark.darkened(0.22)
	n_sb.border_color = Color(0.855, 0.855, 0.855) if is_light else base_dark.lightened(0.08)
	var f_sb := n_sb.duplicate() as StyleBoxFlat
	f_sb.bg_color = Color(1.0, 1.0, 1.0) if is_light else base_dark.darkened(0.32)
	f_sb.border_color = accent_c
	var ro_sb := n_sb.duplicate() as StyleBoxFlat
	ro_sb.bg_color = Color(0.945, 0.945, 0.945) if is_light else base_dark.darkened(0.14)
	ro_sb.border_color = Color(0.886, 0.886, 0.886) if is_light else base_dark.lightened(0.04)
	slider.add_theme_stylebox_override("normal", n_sb)
	slider.add_theme_stylebox_override("focus", f_sb)
	slider.add_theme_stylebox_override("read_only", ro_sb)
	var empty_tex := _get_transparent_1px_tex()
	slider.add_theme_icon_override("grabber", empty_tex)
	slider.add_theme_icon_override("grabber_highlight", empty_tex)
	var area_sb := StyleBoxFlat.new()
	area_sb.bg_color = accent_c
	area_sb.content_margin_top = 1
	area_sb.content_margin_bottom = 1
	area_sb.corner_radius_bottom_left = 2
	area_sb.corner_radius_bottom_right = 2
	slider.add_theme_stylebox_override("grabber_area", area_sb)
	slider.add_theme_stylebox_override("grabber_area_highlight", area_sb)
	slider.add_theme_color_override("slider_color", accent_c)


static func make_spin(
	min_val: float, max_val: float, step_val: float, default_val: float
) -> Range:
	if Engine.is_editor_hint() and ClassDB.can_instantiate(&"EditorSpinSlider"):
		var slider := ClassDB.instantiate(&"EditorSpinSlider") as Range
		if slider:
			slider.min_value = min_val
			slider.max_value = max_val
			slider.step = step_val
			slider.value = default_val
			slider.set("flat", false)
			var is_int_or_wide := (
				is_equal_approx(step_val, 1.0)
				or (min_val <= -1000000.0 and max_val >= 1000000.0)
			)
			slider.set("hide_slider", is_int_or_wide)
			slider.custom_minimum_size.x = 0.0
			slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			return slider
	var spin := SpinBox.new()
	spin.min_value = min_val
	spin.max_value = max_val
	spin.step = step_val
	spin.value = default_val
	spin.custom_minimum_size.x = 0.0
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return spin


## Creates a native EditorSpinSlider (with optional suffix, axis tag, and slider bar),
## falling back cleanly to SpinBox outside the Godot editor.
static func make_editor_spin(
	min_val: float,
	max_val: float,
	step_val: float,
	default_val: float,
	suffix_str: String = "",
	axis_label: String = "",
	axis_color: Color = Color(0, 0, 0, 0),
	hide_slider_override: int = -1
) -> Range:
	var ctrl := make_spin(min_val, max_val, step_val, default_val)
	if not suffix_str.is_empty():
		ctrl.set("suffix", suffix_str)
	if not (ctrl is SpinBox):
		if not axis_label.is_empty():
			ctrl.set("label", axis_label)
		if axis_color.a > 0.01:
			ctrl.add_theme_color_override("label_color", axis_color)
		if hide_slider_override >= 0:
			ctrl.set("hide_slider", hide_slider_override > 0)
	return ctrl


static func set_spin_arrow_step(ctrl: Range, arrow_step: float) -> void:
	if ctrl is SpinBox:
		(ctrl as SpinBox).custom_arrow_step = arrow_step


## Places a CheckBox inside an EditorProperty-style rounded backing box next to its
## 38/62 property label, matching Godot 4.8's native Inspector boolean rows.
static func make_check_row(
	label_text: String, check: CheckBox, base: Control = null
) -> HBoxContainer:
	var resolved_base := base
	if resolved_base == null and Engine.is_editor_hint():
		resolved_base = EditorInterface.get_base_control()
	var box := PanelContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if check.text == "" or check.text == label_text:
		check.text = HFTranslationType.t("On")
	check.flat = true
	check.focus_mode = Control.FOCUS_NONE
	check.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.set_meta("hf_check_pill", check)
	box.add_child(check)
	refresh_check_row(box, resolved_base)
	return make_label_row(label_text, box)


static func refresh_check_row(box: PanelContainer, base: Control = null) -> void:
	if box == null or not is_instance_valid(box):
		return
	var check := box.get_meta("hf_check_pill", null) as CheckBox
	var resolved_base := base
	if resolved_base == null and Engine.is_editor_hint():
		resolved_base = EditorInterface.get_base_control()
	var base_col := HFEditorTheme.get_editor_color(
		resolved_base, box, "base_color", Color(0.22, 0.24, 0.28)
	)
	var font_col := HFEditorTheme.get_editor_color(
		resolved_base, box, "font_color", Color(0.85, 0.85, 0.85)
	)
	var is_light := base_col.get_luminance() > 0.45
	var pill_col := (
		base_col.lightened(0.06)
		if is_light
		else Color(font_col.r, font_col.g, font_col.b, 0.08)
	)
	var line_sb := HFEditorTheme.resolve_stylebox(resolved_base, "normal", "LineEdit")
	if line_sb is StyleBoxFlat:
		pill_col = (line_sb as StyleBoxFlat).bg_color
	var sb := StyleBoxFlat.new()
	sb.bg_color = pill_col
	sb.set_corner_radius_all(HFEditorTheme.get_button_corner_radius(resolved_base, box, 4))
	sb.content_margin_left = 5
	sb.content_margin_right = 5
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	box.add_theme_stylebox_override("panel", sb)
	if check and is_instance_valid(check):
		check.add_theme_color_override("font_color", font_col)
		check.add_theme_color_override("font_hover_color", font_col)
		check.add_theme_color_override("font_pressed_color", font_col)
		check.add_theme_color_override("font_hover_pressed_color", font_col)


## Wraps a list/palette widget in Godot's inset rounded Tree/ItemList panel style.
static func make_inset_panel(
	child: Control, base: Control = null, pad: int = 4
) -> PanelContainer:
	var resolved_base := base
	if resolved_base == null and Engine.is_editor_hint():
		resolved_base = EditorInterface.get_base_control()
	var pc := PanelContainer.new()
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := HFEditorTheme.resolve_stylebox(resolved_base, "panel", "Tree")
	if sb == null:
		sb = HFEditorTheme.resolve_stylebox(resolved_base, "panel", "ItemList")
	if sb != null:
		pc.add_theme_stylebox_override("panel", sb)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", pad)
	margin.add_theme_constant_override("margin_right", pad)
	margin.add_theme_constant_override("margin_top", pad)
	margin.add_theme_constant_override("margin_bottom", pad)
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(child)
	pc.add_child(margin)
	return pc


## Creates a native Godot FlatButton icon action button with automatic icon lookup.
static func make_flat_icon_button(
	icon_names: Array,
	tooltip: String,
	fallback_text: String = "",
	base: Control = null,
	fallback: Control = null,
	toggle: bool = false
) -> Button:
	var resolved_base := base
	if resolved_base == null and Engine.is_editor_hint():
		resolved_base = EditorInterface.get_base_control()
	var btn := Button.new()
	btn.theme_type_variation = "FlatButton"
	btn.flat = false
	btn.focus_mode = Control.FOCUS_NONE
	btn.toggle_mode = toggle
	btn.custom_minimum_size = Vector2(24, 24)
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.add_theme_constant_override("icon_max_width", 16)
	btn.tooltip_text = HFTranslationType.t(tooltip) if tooltip != "" else ""
	var ic := HFEditorTheme.find_editor_icon(resolved_base, fallback, icon_names)
	if ic:
		btn.icon = ic
		btn.text = ""
	else:
		btn.text = fallback_text
	return btn


static func make_check(label_text: String, default_on: bool = false) -> CheckBox:
	var check := CheckBox.new()
	check.text = label_text
	check.button_pressed = default_on
	return check


static func make_button(label_text: String, tooltip: String = "") -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if tooltip != "":
		btn.tooltip_text = tooltip
	elif label_text != "":
		btn.tooltip_text = label_text
	return btn


static func make_option(items: Array = []) -> OptionButton:
	var opt := fit_option(OptionButton.new())
	for item in items:
		opt.add_item(str(item))
	return opt


## A row of buttons that wraps onto another line when the dock is narrow. An
## HBoxContainer of buttons is as wide as all of them together, and a dock tab
## cannot be narrower than its widest row. Give the buttons expand-fill so each
## line is filled evenly.
static func make_wrap_row(h_sep: int = 4, v_sep: int = 4) -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.add_theme_constant_override("h_separation", h_sep)
	flow.add_theme_constant_override("v_separation", v_sep)
	return flow


## Let a dropdown take the width it is given. By default an OptionButton is as
## wide as its longest entry, so one long entry set the dock's minimum width.
static func fit_option(opt: OptionButton) -> OptionButton:
	opt.fit_to_longest_item = false
	opt.clip_text = true
	opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return opt


## Wrap a button's or a checkbox's text instead of letting it widen the dock.
static func wrap_text(button: Button) -> Button:
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return button


static func make_separator() -> HSeparator:
	return HSeparator.new()


## Constructs a labeled SpinBox row in one call. Returns the row;
## the SpinBox is exposed via `row.get_child(1)` or callers can hold the
## SpinBox reference passed in.
static func make_spin_row(
	label_text: String, min_val: float, max_val: float, step_val: float, default_val: float
) -> HBoxContainer:
	var spin := make_spin(min_val, max_val, step_val, default_val)
	return make_label_row(label_text, spin)


## A Cast Shadows dropdown: the four shadow casting settings, after Level Default
## when the control is a brush's or a visgroup's, which can leave the choice to
## the level (#1444). Each item carries its setting as metadata.
static func make_cast_shadow_option(with_level_default: bool) -> OptionButton:
	var opt := make_option()
	var values: Array[int] = []
	if with_level_default:
		values.append(HFBakeSplit.LEVEL_DEFAULT)
	values.append_array(HFBakeSplit.CAST_SHADOW_CHOICES)
	for value in values:
		opt.add_item(HFBakeSplit.cast_shadow_name(value))
		opt.set_item_metadata(opt.item_count - 1, value)
	return fit_option(opt)


## Show `value` on a dropdown from `make_cast_shadow_option()`, or nothing when it
## is not one of its settings, as when the brushes selected disagree.
static func select_cast_shadow(opt: OptionButton, value: int) -> void:
	for i in opt.item_count:
		if int(opt.get_item_metadata(i)) == value:
			opt.select(i)
			return
	opt.select(-1)


## The setting the item at `index` of such a dropdown stands for.
static func cast_shadow_at(opt: OptionButton, index: int) -> int:
	if index < 0 or index >= opt.item_count:
		return HFBakeSplit.LEVEL_DEFAULT
	return int(opt.get_item_metadata(index))


static func axis_color(axis: String, base: Control = null) -> Color:
	var resolved_base := base
	if resolved_base == null and Engine.is_editor_hint():
		resolved_base = EditorInterface.get_base_control()
	match axis.to_lower():
		"x":
			return HFEditorTheme.get_editor_color(
				resolved_base, null, "axis_x_color", Color(0.96, 0.27, 0.34)
			)
		"y":
			return HFEditorTheme.get_editor_color(
				resolved_base, null, "axis_y_color", Color(0.55, 0.85, 0.25)
			)
		"z":
			return HFEditorTheme.get_editor_color(
				resolved_base, null, "axis_z_color", Color(0.28, 0.62, 0.96)
			)
	return Color(0, 0, 0, 0)


## Clamps vertical padding on Buttons, OptionButtons, and MenuButtons inside
## `container` to match Godot 4.8's ~24px native EditorInspector controls.
static func apply_slim_inspector_button_theme(container: Control, base: Control = null) -> void:
	if container == null or not is_instance_valid(container):
		return
	var resolved_base := base
	if resolved_base == null and Engine.is_editor_hint():
		resolved_base = EditorInterface.get_base_control()
	if resolved_base == null:
		return
	var slim_theme := Theme.new()
	var is_light := HFEditorTheme.is_light_editor(resolved_base, container)
	var base_col := HFEditorTheme.get_editor_color(resolved_base, container, "base_color", Color(0.92, 0.92, 0.92) if is_light else Color(0.20, 0.22, 0.25))
	for type_name in ["Button", "OptionButton", "MenuButton"]:
		for state_name in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
			var sb := HFEditorTheme.resolve_stylebox(resolved_base, state_name, type_name)
			if sb != null:
				var cloned := sb.duplicate()
				cloned.content_margin_top = minf(cloned.content_margin_top, 2.0)
				cloned.content_margin_bottom = minf(cloned.content_margin_bottom, 2.0)
				cloned.content_margin_left = minf(cloned.content_margin_left, 7.0)
				cloned.content_margin_right = minf(cloned.content_margin_right, 7.0)
				if is_light and cloned is StyleBoxFlat:
					var flat := cloned as StyleBoxFlat
					match state_name:
						"normal":
							flat.bg_color = base_col.darkened(0.03)
							flat.border_color = base_col.darkened(0.10)
							flat.set_border_width_all(1)
						"hover":
							flat.bg_color = base_col.darkened(0.065)
							flat.border_color = base_col.darkened(0.14)
							flat.set_border_width_all(1)
						"pressed", "hover_pressed":
							flat.bg_color = base_col.darkened(0.11)
							flat.border_color = base_col.darkened(0.18)
							flat.set_border_width_all(1)
						"disabled":
							flat.bg_color = base_col.lightened(0.02)
							flat.border_color = base_col.darkened(0.05)
							flat.set_border_width_all(1)
				slim_theme.set_stylebox(state_name, type_name, cloned)
	for state_name in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var flat_sb := HFEditorTheme.resolve_stylebox(resolved_base, state_name, "FlatButton")
		var flat_cloned := StyleBoxFlat.new()
		flat_cloned.corner_radius_top_left = 4
		flat_cloned.corner_radius_top_right = 4
		flat_cloned.corner_radius_bottom_right = 4
		flat_cloned.corner_radius_bottom_left = 4
		flat_cloned.content_margin_left = 5
		flat_cloned.content_margin_right = 5
		flat_cloned.content_margin_top = 2
		flat_cloned.content_margin_bottom = 2
		if is_light:
			match state_name:
				"normal":
					var empty_n := StyleBoxEmpty.new()
					empty_n.content_margin_left = 5
					empty_n.content_margin_right = 5
					empty_n.content_margin_top = 2
					empty_n.content_margin_bottom = 2
					slim_theme.set_stylebox("normal", "FlatButton", empty_n)
					continue
				"hover":
					flat_cloned.bg_color = base_col.darkened(0.065)
					flat_cloned.border_color = base_col.darkened(0.14)
					flat_cloned.set_border_width_all(1)
				"pressed":
					flat_cloned.bg_color = base_col.darkened(0.11)
					flat_cloned.border_color = base_col.darkened(0.18)
					flat_cloned.set_border_width_all(1)
				"hover_pressed":
					flat_cloned.bg_color = base_col.darkened(0.09)
					flat_cloned.border_color = base_col.darkened(0.16)
					flat_cloned.set_border_width_all(1)
				"disabled":
					var empty_d := StyleBoxEmpty.new()
					empty_d.content_margin_left = 5
					empty_d.content_margin_right = 5
					empty_d.content_margin_top = 2
					empty_d.content_margin_bottom = 2
					slim_theme.set_stylebox("disabled", "FlatButton", empty_d)
					continue
			slim_theme.set_stylebox(state_name, "FlatButton", flat_cloned)
		elif flat_sb != null:
			var dark_flat := flat_sb.duplicate()
			dark_flat.content_margin_top = minf(dark_flat.content_margin_top, 2.0)
			dark_flat.content_margin_bottom = minf(dark_flat.content_margin_bottom, 2.0)
			slim_theme.set_stylebox(state_name, "FlatButton", dark_flat)
	slim_theme.set_stylebox("focus", "FlatButton", StyleBoxEmpty.new())
	slim_theme.set_stylebox("focus", "Button", StyleBoxEmpty.new())
	# Scheme 1: Recessed Grey Well for LineEdit & EditorSpinSlider (#EAEAEA + 1px #DADADA)
	var accent_c := HFEditorTheme.get_editor_color(resolved_base, container, "accent_color", Color(0.24, 0.52, 0.94))
	var base_dark := HFEditorTheme.get_editor_color(resolved_base, container, "base_color", Color(0.20, 0.22, 0.25))
	for input_type in ["LineEdit", "EditorSpinSlider"]:
		var n_sb := StyleBoxFlat.new()
		n_sb.corner_radius_top_left = 4
		n_sb.corner_radius_top_right = 4
		n_sb.corner_radius_bottom_right = 4
		n_sb.corner_radius_bottom_left = 4
		n_sb.content_margin_left = 6
		n_sb.content_margin_right = 6
		n_sb.content_margin_top = 2
		n_sb.content_margin_bottom = 2
		n_sb.set_border_width_all(1)
		n_sb.bg_color = Color(0.918, 0.918, 0.918) if is_light else base_dark.darkened(0.22)
		n_sb.border_color = Color(0.855, 0.855, 0.855) if is_light else base_dark.lightened(0.08)
		var f_sb := n_sb.duplicate() as StyleBoxFlat
		f_sb.bg_color = Color(1.0, 1.0, 1.0) if is_light else base_dark.darkened(0.32)
		f_sb.border_color = accent_c
		var ro_sb := n_sb.duplicate() as StyleBoxFlat
		ro_sb.bg_color = Color(0.945, 0.945, 0.945) if is_light else base_dark.darkened(0.14)
		ro_sb.border_color = Color(0.886, 0.886, 0.886) if is_light else base_dark.lightened(0.04)
		slim_theme.set_stylebox("normal", input_type, n_sb)
		slim_theme.set_stylebox("focus", input_type, f_sb)
		slim_theme.set_stylebox("read_only", input_type, ro_sb)
	var cb_empty := StyleBoxEmpty.new()
	cb_empty.content_margin_left = 4
	cb_empty.content_margin_right = 4
	cb_empty.content_margin_top = 1
	cb_empty.content_margin_bottom = 1
	var cb_hover: StyleBox = null
	var flat_hover := HFEditorTheme.resolve_stylebox(resolved_base, "hover", "FlatButton")
	if flat_hover != null:
		cb_hover = flat_hover.duplicate()
		cb_hover.content_margin_top = minf(cb_hover.content_margin_top, 1.0)
		cb_hover.content_margin_bottom = minf(cb_hover.content_margin_bottom, 1.0)
	for check_type in ["CheckButton", "CheckBox"]:
		for state_name in ["normal", "pressed", "disabled", "focus"]:
			slim_theme.set_stylebox(state_name, check_type, cb_empty)
		for state_name in ["hover", "hover_pressed"]:
			slim_theme.set_stylebox(
				state_name, check_type, cb_hover if cb_hover != null else cb_empty
			)
	container.theme = slim_theme


## Sleek centered vertical drag-resize handle placed beneath a ScrollContainer or canvas.
static func make_vertical_resize_handle(
	target: Control,
	min_h: float,
	max_h: float,
	on_commit: Callable = Callable(),
	base: Control = null,
	dynamic_max_cb: Callable = Callable()
) -> Control:
	var handle := CenterContainer.new()
	handle.custom_minimum_size = Vector2(0, 10)
	handle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	handle.mouse_default_cursor_shape = Control.CURSOR_VSIZE
	handle.tooltip_text = HFTranslationType.t("Drag to resize height")

	var pill := ColorRect.new()
	pill.custom_minimum_size = Vector2(36, 3)
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var font_col := HFEditorTheme.get_editor_color(base, handle, "font_color", Color(0.75, 0.78, 0.82))
	var accent_col := HFEditorTheme.get_editor_color(base, handle, "accent_color", Color(0.28, 0.56, 0.92))
	var idle_col := Color(font_col.r, font_col.g, font_col.b, 0.28)
	pill.color = idle_col
	handle.add_child(pill)

	var state := {"dragging": false, "start_y": 0.0, "start_h": 0.0}
	handle.mouse_entered.connect(func():
		if is_instance_valid(pill):
			pill.color = Color(accent_col.r, accent_col.g, accent_col.b, 0.85)
	)
	handle.mouse_exited.connect(func():
		if not state["dragging"] and is_instance_valid(pill):
			pill.color = idle_col
	)
	handle.gui_input.connect(func(event: InputEvent):
		if not is_instance_valid(target):
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				state["dragging"] = true
				state["start_y"] = event.global_position.y
				state["start_h"] = maxf(target.custom_minimum_size.y, target.size.y)
				pill.color = Color(accent_col.r, accent_col.g, accent_col.b, 0.95)
			else:
				if state["dragging"]:
					state["dragging"] = false
					pill.color = idle_col
					if on_commit.is_valid():
						on_commit.call(int(roundf(target.custom_minimum_size.y)))
		elif event is InputEventMouseMotion and state["dragging"]:
			var eff_max := max_h
			if dynamic_max_cb.is_valid():
				eff_max = clampf(float(dynamic_max_cb.call()), min_h, max_h)
			var new_h := clampf(float(state["start_h"]) + (event.global_position.y - float(state["start_y"])), min_h, eff_max)
			target.custom_minimum_size.y = new_h
			if on_commit.is_valid() and target.has_meta("hf_live_resize_cb"):
				var cb = target.get_meta("hf_live_resize_cb")
				if cb is Callable and cb.is_valid():
					cb.call(int(roundf(new_h)))
	)
	return handle
