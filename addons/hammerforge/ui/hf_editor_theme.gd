@tool
class_name HFEditorTheme
extends RefCounted
## Static helpers for resolving editor icons, colors, and styleboxes from the
## current EditorInterface base control.  Extracted from dock.gd so any UI
## module (panels, toolbars, popups) can pull editor-themed visuals without
## reaching into the dock.
##
## All helpers fall back gracefully when the base_control is null (e.g. when
## the dock is constructed in a test harness without the editor).


static func find_editor_icon(base: Control, fallback: Control, icon_names: Array) -> Texture2D:
	for icon_name in icon_names:
		if has_editor_icon(base, fallback, icon_name):
			return get_editor_icon(base, fallback, icon_name)
	return null


static func has_editor_icon(base: Control, fallback: Control, icon_name: String) -> bool:
	if base and base.has_theme_icon(icon_name, "EditorIcons"):
		return true
	if fallback and fallback.has_theme_icon(icon_name, "EditorIcons"):
		return true
	return false


static func get_editor_icon(base: Control, fallback: Control, icon_name: String) -> Texture2D:
	if base and base.has_theme_icon(icon_name, "EditorIcons"):
		return base.get_theme_icon(icon_name, "EditorIcons")
	if fallback:
		return fallback.get_theme_icon(icon_name, "EditorIcons")
	return null


static func get_editor_color(
	base: Control, fallback: Control, color_name: String, default: Color
) -> Color:
	if base and base.has_theme_color(color_name, "Editor"):
		return base.get_theme_color(color_name, "Editor")
	if base and base.has_theme_color(color_name, "EditorStyles"):
		return base.get_theme_color(color_name, "EditorStyles")
	if fallback and fallback.has_theme_color(color_name, "Editor"):
		return fallback.get_theme_color(color_name, "Editor")
	if Engine.is_editor_hint():
		var ed_theme := EditorInterface.get_editor_theme()
		if ed_theme:
			if ed_theme.has_color(color_name, "Editor"):
				return ed_theme.get_color(color_name, "Editor")
			if ed_theme.has_color(color_name, "EditorStyles"):
				return ed_theme.get_color(color_name, "EditorStyles")
	return default


static func resolve_stylebox(base: Control, name: String, type_name: String) -> StyleBox:
	if not base:
		return null
	if base.has_theme_stylebox(name, type_name):
		return base.get_theme_stylebox(name, type_name)
	if base.theme and base.theme.has_stylebox(name, type_name):
		return base.theme.get_stylebox(name, type_name)
	return null


## Apply icon + flat/focus styling to a toolbar button. icon_names is a
## priority list — the first one found in editor theme wins.
##
## The dock's tool strip and the Console header share one type scale: a 30px row
## with a 13px label. Godot's own toolbar buttons are about that size, so the
## strip reads as part of the editor instead of a cramped add-on row.
const TOOLBAR_BUTTON_HEIGHT := 26
const TOOLBAR_FONT_SIZE := 13


static func style_toolbar_button(
	base: Control, fallback: Control, button: Button, icon_names: Array, fallback_text: String
) -> void:
	if not button:
		return
	var icon := find_editor_icon(base, fallback, icon_names)
	if icon:
		button.icon = icon
	button.text = fallback_text
	# Use Godot's native FlatButton / FlatMenuButton variation so toolbar buttons
	# stay clean at rest and paint Godot's rounded hover/pressed background pill.
	button.flat = false
	if button is MenuButton:
		button.theme_type_variation = "FlatMenuButton"
	else:
		button.theme_type_variation = "FlatButton"
	button.focus_mode = Control.FOCUS_NONE
	if icon == null:
		button.add_theme_font_size_override("font_size", TOOLBAR_FONT_SIZE)
	else:
		button.remove_theme_font_size_override("font_size")
	button.custom_minimum_size.y = TOOLBAR_BUTTON_HEIGHT


static func is_light_editor(base: Control, fallback: Control = null) -> bool:
	var bg := get_editor_color(base, fallback, "base_color", Color(0.18, 0.2, 0.24))
	return bg.get_luminance() > 0.45


static func get_button_corner_radius(
	base: Control, fallback: Control = null, default_radius: int = 4
) -> int:
	var sb := resolve_stylebox(base, "normal", "Button")
	if sb == null and fallback:
		sb = resolve_stylebox(fallback, "normal", "Button")
	if sb == null and Engine.is_editor_hint():
		var ed := EditorInterface.get_editor_theme()
		if ed and ed.has_stylebox("normal", "Button"):
			sb = ed.get_stylebox("normal", "Button")
	if sb is StyleBoxFlat:
		return (sb as StyleBoxFlat).corner_radius_top_left
	return default_radius


static func make_hud_surface_stylebox(
	base: Control, fallback: Control = null, corner_radius: int = -1, alpha: float = 0.86
) -> StyleBoxFlat:
	var bg := get_editor_color(base, fallback, "dark_color_1", Color(0.14, 0.16, 0.19))
	if bg.get_luminance() > 0.45:
		bg = get_editor_color(base, fallback, "base_color", bg).lightened(0.06)
	bg.a = alpha
	var border := get_editor_color(base, fallback, "font_disabled_color", Color(0.5, 0.5, 0.5))
	border.a = 0.30
	var radius := corner_radius if corner_radius >= 0 else get_button_corner_radius(base, fallback, 4) + 4
	var is_light := bg.get_luminance() > 0.45
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.14 if is_light else 0.36)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(0.0, 2.0)
	return sb


const HUD_ROW_HEIGHT := 28.0
const HUD_TRAY_ITEM_HEIGHT := 22.0
const HUD_ICON_SIZE := 14
const HUD_SEP_HEIGHT := 18.0
const HUD_FONT_SIZE := 12

static var _grabber_tex_cache: Dictionary = {}


static func style_hud_slider(slider: HSlider, base: Control, fallback: Control = null) -> void:
	if slider == null:
		return
	var is_light := is_light_editor(base, fallback)
	var accent_col := get_editor_color(base, fallback, "accent_color", Color(0.22, 0.48, 0.96))
	var track_col := Color(0.0, 0.0, 0.0, 0.16) if is_light else Color(1.0, 1.0, 1.0, 0.18)

	var track_sb := StyleBoxFlat.new()
	track_sb.bg_color = track_col
	track_sb.set_corner_radius_all(2)
	track_sb.content_margin_top = 2
	track_sb.content_margin_bottom = 1

	var fill_sb := StyleBoxFlat.new()
	fill_sb.bg_color = accent_col
	fill_sb.set_corner_radius_all(2)
	fill_sb.content_margin_top = 2
	fill_sb.content_margin_bottom = 1

	slider.add_theme_stylebox_override("slider", track_sb)
	slider.add_theme_stylebox_override("grabber_area", fill_sb)
	slider.add_theme_stylebox_override("grabber_area_highlight", fill_sb)

	var gkey := accent_col.to_html()
	if not _grabber_tex_cache.has(gkey):
		var svg_g := "<svg xmlns='http://www.w3.org/2000/svg' width='12' height='12' viewBox='0 0 12 12'><circle cx='6' cy='6' r='4.6' fill='#%s' stroke='#ffffff' stroke-width='1.5'/></svg>" % accent_col.to_html(false)
		var img := Image.new()
		if img.load_svg_from_string(svg_g, 1.0) == OK:
			_grabber_tex_cache[gkey] = ImageTexture.create_from_image(img)
	var gtex: Texture2D = _grabber_tex_cache.get(gkey, null)
	if gtex:
		slider.add_theme_icon_override("grabber", gtex)
		slider.add_theme_icon_override("grabber_highlight", gtex)


static func make_hud_pill_stylebox(
	color: Color,
	fill_alpha: float = 0.15,
	border_alpha: float = 0.42,
	corner_radius: int = 5,
	compact: bool = false,
	in_tray: bool = false
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(color.r, color.g, color.b, fill_alpha)
	if border_alpha > 0.0:
		sb.border_color = Color(color.r, color.g, color.b, border_alpha)
		sb.set_border_width_all(1)
	sb.set_corner_radius_all(4 if in_tray else corner_radius)
	var pad_h: int
	var pad_v: int
	if in_tray:
		pad_h = 4 if compact else 6
		pad_v = 2
	else:
		pad_h = 4 if compact else 8
		pad_v = 4 if compact else 3
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb


static func _make_empty_pill_stylebox(compact: bool = false, in_tray: bool = false) -> StyleBoxEmpty:
	var sb := StyleBoxEmpty.new()
	var pad_h := 4 if compact else (6 if in_tray else 8)
	var pad_v := 2 if in_tray else (4 if compact else 3)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb


static func style_hud_button(
	btn: Button, base: Control, fallback: Control = null, state: String = "normal"
) -> void:
	if btn == null:
		return
	var font_col := get_editor_color(base, fallback, "font_color", Color(0.9, 0.9, 0.9))
	var accent_col := get_editor_color(base, fallback, "accent_color", Color(0.35, 0.62, 1.0))
	var is_light := is_light_editor(base, fallback)
	var compact := btn.text.is_empty()
	var in_tray := bool(btn.get_meta("hf_in_tray", false))
	var custom_inner := bool(btn.get_meta("hf_custom_inner", false))
	var cache_key := "%s|%s|%s|%s|%s|%s" % [
		state, str(compact), str(in_tray), str(is_light), font_col.to_html(), accent_col.to_html()
	]
	if str(btn.get_meta("hf_hud_style_key", "")) == cache_key:
		return
	btn.set_meta("hf_hud_style_key", cache_key)
	# Keep flat = false so Godot draws normal/hover/pressed StyleBoxFlat overrides.
	btn.flat = false
	btn.focus_mode = Control.FOCUS_NONE
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.add_theme_constant_override("icon_max_width", HUD_ICON_SIZE)
	btn.add_theme_constant_override("h_separation", 5)
	if in_tray:
		if not custom_inner:
			btn.custom_minimum_size = Vector2(26.0, HUD_TRAY_ITEM_HEIGHT) if compact else Vector2(0.0, HUD_TRAY_ITEM_HEIGHT)
			btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT
	else:
		if custom_inner:
			btn.custom_minimum_size.y = HUD_ROW_HEIGHT
		elif compact:
			btn.custom_minimum_size = Vector2(HUD_ROW_HEIGHT, HUD_ROW_HEIGHT)
			btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		else:
			var min_w := float(btn.get_meta("hf_min_width", 0.0))
			btn.custom_minimum_size = Vector2(min_w, HUD_ROW_HEIGHT)
			btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.add_theme_font_size_override("font_size", HUD_FONT_SIZE)
	var muted_col := get_editor_color(base, fallback, "font_disabled_color", Color(0.55, 0.58, 0.62))
	var warn_col := get_editor_color(base, fallback, "warning_color", Color(0.85, 0.48, 0.16))
	var err_col := get_editor_color(base, fallback, "error_color", Color(0.86, 0.28, 0.24))
	var ok_col := get_editor_color(base, fallback, "success_color", Color(0.24, 0.68, 0.40))

	var target := font_col
	var hover_target := font_col
	match state:
		"active":
			target = accent_col
			hover_target = accent_col
		"warn":
			target = warn_col
			hover_target = warn_col
		"ok":
			target = ok_col
			hover_target = ok_col
		"danger":
			target = font_col
			hover_target = err_col
		"close":
			target = font_col
			hover_target = warn_col
		"chip":
			target = font_col
			hover_target = font_col

	btn.add_theme_color_override("font_color", target)
	btn.add_theme_color_override("font_hover_color", hover_target)
	btn.add_theme_color_override("font_pressed_color", hover_target)
	btn.add_theme_color_override("font_focus_color", target)
	btn.add_theme_color_override("font_disabled_color", muted_col)
	btn.add_theme_color_override("icon_normal_color", target)
	btn.add_theme_color_override("icon_hover_color", hover_target)
	btn.add_theme_color_override("icon_pressed_color", hover_target)
	btn.add_theme_color_override("icon_focus_color", target)
	btn.add_theme_color_override("icon_disabled_color", muted_col)

	var radius := 4 if in_tray else 5

	# V8.3 calm template: zero heavy outline borders on active/warn/ok toggles.
	if state == "active":
		var n_a := 0.14 if is_light else 0.20
		var h_a := 0.22 if is_light else 0.28
		var p_a := 0.28 if is_light else 0.36
		btn.add_theme_stylebox_override("normal", make_hud_pill_stylebox(accent_col, n_a, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("hover", make_hud_pill_stylebox(accent_col, h_a, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("pressed", make_hud_pill_stylebox(accent_col, p_a, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("hover_pressed", make_hud_pill_stylebox(accent_col, p_a, 0.0, radius, compact, in_tray))
	elif state == "warn" or state == "ok":
		var w_a := 0.16 if is_light else 0.22
		btn.add_theme_stylebox_override("normal", make_hud_pill_stylebox(target, w_a, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("hover", make_hud_pill_stylebox(target, w_a + 0.08, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("pressed", make_hud_pill_stylebox(target, w_a + 0.14, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("hover_pressed", make_hud_pill_stylebox(target, w_a + 0.14, 0.0, radius, compact, in_tray))
	elif state == "danger" or state == "close":
		var d_h := 0.14 if is_light else 0.22
		var d_p := 0.22 if is_light else 0.30
		btn.add_theme_stylebox_override("normal", _make_empty_pill_stylebox(compact, in_tray))
		btn.add_theme_stylebox_override("hover", make_hud_pill_stylebox(hover_target, d_h, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("pressed", make_hud_pill_stylebox(hover_target, d_p, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("hover_pressed", make_hud_pill_stylebox(hover_target, d_p, 0.0, radius, compact, in_tray))
	elif state == "chip":
		btn.add_theme_stylebox_override("normal", make_hud_pill_stylebox(font_col, 0.08, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("hover", make_hud_pill_stylebox(font_col, 0.12, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("pressed", make_hud_pill_stylebox(font_col, 0.18, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("hover_pressed", make_hud_pill_stylebox(font_col, 0.18, 0.0, radius, compact, in_tray))
	else:
		btn.add_theme_stylebox_override("normal", _make_empty_pill_stylebox(compact, in_tray))
		btn.add_theme_stylebox_override("hover", make_hud_pill_stylebox(font_col, 0.10, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("pressed", make_hud_pill_stylebox(font_col, 0.18, 0.0, radius, compact, in_tray))
		btn.add_theme_stylebox_override("hover_pressed", make_hud_pill_stylebox(font_col, 0.18, 0.0, radius, compact, in_tray))
	btn.add_theme_stylebox_override("disabled", _make_empty_pill_stylebox(compact, in_tray))


## Recessed segmented control tray for mutually exclusive HUD button groups
## (e.g. Cut Through/Surface, Keep Both/Front/Back).
static func make_hud_segmented_tray_stylebox(base: Control, fallback: Control = null) -> StyleBoxFlat:
	var light := is_light_editor(base, fallback)
	var sb := StyleBoxFlat.new()
	if light:
		sb.bg_color = Color(0.894, 0.894, 0.894, 0.96)
		sb.border_color = Color(0.820, 0.820, 0.820, 1.0)
	else:
		var base_col := get_editor_color(base, fallback, "base_color", Color(0.18, 0.20, 0.24))
		sb.bg_color = base_col.darkened(0.18)
		sb.border_color = base_col.lightened(0.14)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 2
	sb.content_margin_right = 2
	sb.content_margin_top = 2
	sb.content_margin_bottom = 2
	return sb


static func make_inset_card_stylebox(base: Control, fallback: Control = null) -> StyleBoxFlat:
	var item_sb := resolve_stylebox(base, "panel", "ItemList")
	if item_sb == null:
		item_sb = resolve_stylebox(base, "panel", "Tree")
	var sb: StyleBoxFlat = null
	if item_sb is StyleBoxFlat:
		sb = (item_sb as StyleBoxFlat).duplicate()
	else:
		sb = StyleBoxFlat.new()
		var light := is_light_editor(base, fallback)
		sb.bg_color = Color(0.949, 0.949, 0.949) if light else get_editor_color(base, fallback, "dark_color_1", Color(0.118, 0.137, 0.169))
		sb.border_color = Color(0.835, 0.835, 0.835) if light else Color(0.188, 0.220, 0.275)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(4)
	sb.content_margin_left = 4
	sb.content_margin_right = 4
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb


static func get_palette(base: Control, fallback: Control = null) -> Dictionary:
	var light := is_light_editor(base, fallback)
	if light:
		return {
			"light": true,
			"well": Color(0.902, 0.902, 0.902),
			"well_border": Color(0.0, 0.0, 0.0, 0.0),
			"canvas": Color(0.925, 0.925, 0.925),
			"canvas_border": Color(0.847, 0.847, 0.847),
			"tabbar": Color(0.894, 0.894, 0.894),
			"card_cap": Color(1.0, 1.0, 1.0),
			"card_cap_line": Color(0.922, 0.922, 0.922),
			"card": Color(0.965, 0.965, 0.965),
			"card_border": Color(0.867, 0.867, 0.867),
			"band": Color(0.937, 0.937, 0.937),
			"row_alt": Color(0.945, 0.945, 0.945),
			"divider": Color(0.918, 0.918, 0.918),
			"tile": Color(1.0, 1.0, 1.0),
			"tile_border": Color(0.878, 0.878, 0.878),
		}
	var base_col := get_editor_color(base, fallback, "base_color", Color(0.137, 0.137, 0.137))
	return {
		"light": false,
		"well": base_col.darkened(0.24),
		"well_border": Color(0.0, 0.0, 0.0, 0.0),
		"canvas": base_col,
		"canvas_border": base_col.lightened(0.11),
		"tabbar": base_col.darkened(0.18),
		"card_cap": base_col.lightened(0.12),
		"card_cap_line": base_col.lightened(0.06),
		"card": base_col.lightened(0.07),
		"card_border": base_col.lightened(0.17),
		"band": base_col.darkened(0.03),
		"row_alt": base_col.lightened(0.04),
		"divider": base_col.lightened(0.11),
		"tile": base_col.lightened(0.10),
		"tile_border": base_col.lightened(0.15),
	}


static func make_l0_well_stylebox(
	base: Control, fallback: Control = null, pad: int = 2, radius: int = 0
) -> StyleBoxFlat:
	var pal := get_palette(base, fallback)
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["well"]
	sb.set_border_width_all(0)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(pad)
	return sb


static func make_l1_pane_card_stylebox(
	base: Control, fallback: Control = null, radius: int = 7
) -> StyleBoxFlat:
	var pal := get_palette(base, fallback)
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["canvas"]
	sb.border_color = pal["canvas_border"]
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.corner_detail = 8
	sb.set_content_margin_all(1)
	return sb


static func make_l2_flat_header_stylebox(
	base: Control, fallback: Control = null, collapsed: bool = true, radius: int = 6
) -> StyleBoxFlat:
	var pal := get_palette(base, fallback)
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["card_cap"]
	sb.border_color = pal["card_border"]
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1 if collapsed else 0
	sb.corner_radius_top_left = radius
	sb.corner_radius_top_right = radius
	sb.corner_radius_bottom_left = radius if collapsed else 0
	sb.corner_radius_bottom_right = radius if collapsed else 0
	sb.corner_detail = 8
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 7
	sb.content_margin_bottom = 7
	return sb


static func make_l2_flat_body_stylebox(
	base: Control, fallback: Control = null, radius: int = 6
) -> StyleBoxFlat:
	var pal := get_palette(base, fallback)
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["card"]
	sb.border_color = pal["card_border"]
	sb.border_width_left = 1
	sb.border_width_right = 1
	sb.border_width_top = 1
	sb.border_width_bottom = 1
	sb.corner_radius_top_left = 0
	sb.corner_radius_top_right = 0
	sb.corner_radius_bottom_left = radius
	sb.corner_radius_bottom_right = radius
	sb.corner_detail = 8
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 6
	sb.content_margin_bottom = 8
	return sb


static func make_subband_stylebox(
	base: Control,
	fallback: Control = null,
	pad_h: int = 2,
	pad_v: int = 7,
	expand_h: int = 7,
	expand_bottom: int = 8
) -> StyleBoxFlat:
	var pal := get_palette(base, fallback)
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["band"]
	sb.set_border_width_all(0)
	sb.set_corner_radius_all(0)
	sb.expand_margin_left = float(expand_h)
	sb.expand_margin_right = float(expand_h)
	sb.expand_margin_bottom = float(expand_bottom)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb


static func make_thin_divider(base: Control, fallback: Control = null) -> ColorRect:
	var pal := get_palette(base, fallback)
	var sep := ColorRect.new()
	sep.color = pal["divider"]
	sep.custom_minimum_size = Vector2(0, 1)
	sep.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sep.set_meta("hf_thin_divider", true)
	return sep


static func make_l2_inner_card_stylebox(
	base: Control, fallback: Control = null, pad_h: int = 8, pad_v: int = 6, radius: int = 6
) -> StyleBoxFlat:
	var pal := get_palette(base, fallback)
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["card"]
	sb.border_color = pal["card_border"]
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb


static func make_section_card_stylebox(
	base: Control, fallback: Control = null, with_border: bool = true, radius: int = 4
) -> StyleBoxFlat:
	var sb := make_l2_inner_card_stylebox(base, fallback, 6, 6, radius)
	if not with_border:
		sb.set_border_width_all(0)
	return sb


static func _make_pill_grabber_texture(width: int, height: int, col: Color) -> ImageTexture:
	var img := Image.create(width, height, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)


static func _apply_split_grabber_icons(split: SplitContainer, hovered: bool) -> void:
	if split == null or not is_instance_valid(split):
		return
	var g_meta: Variant = split.get_meta("hf_split_grabbers", {})
	if not (g_meta is Dictionary):
		return
	var g := g_meta as Dictionary
	var empty_tex: Texture2D = g.get("empty", null)
	var h_tex: Texture2D = g.get("hover_h" if hovered else "rest_h", null)
	var v_tex: Texture2D = g.get("hover_v" if hovered else "rest_v", null)
	split.add_theme_icon_override("grabber", v_tex if split.vertical else h_tex)
	split.add_theme_icon_override("h_grabber", empty_tex if split.vertical else h_tex)
	split.add_theme_icon_override("v_grabber", v_tex if split.vertical else empty_tex)


static func style_split_container(split: SplitContainer, base_control: Control = null) -> void:
	if split == null or not is_instance_valid(split):
		return
	split.dragger_visibility = SplitContainer.DRAGGER_VISIBLE
	split.add_theme_constant_override("separation", 6)
	split.add_theme_constant_override("minimum_grab_thickness", 10)
	split.add_theme_constant_override("autohide", 0)
	var accent := get_editor_color(base_control, split, "accent_color", Color(0.32, 0.62, 0.96))
	var font_col := get_editor_color(base_control, split, "font_color", Color(0.75, 0.78, 0.82))
	var rest_col := Color(font_col.r, font_col.g, font_col.b, 0.28)
	var hover_col := Color(accent.r, accent.g, accent.b, 0.92)
	var empty_tex := _make_pill_grabber_texture(1, 1, Color(0, 0, 0, 0))
	var rest_h := _make_pill_grabber_texture(3, 40, rest_col)
	var rest_v := _make_pill_grabber_texture(40, 3, rest_col)
	var hover_h := _make_pill_grabber_texture(3, 48, hover_col)
	var hover_v := _make_pill_grabber_texture(48, 3, hover_col)
	split.set_meta("hf_split_grabbers", {
		"rest_h": rest_h,
		"rest_v": rest_v,
		"hover_h": hover_h,
		"hover_v": hover_v,
		"empty": empty_tex,
	})
	_apply_split_grabber_icons(split, false)
	var empty_sb := StyleBoxEmpty.new()
	split.add_theme_stylebox_override("split_bar_background", empty_sb)
	if split.has_method("get_drag_area_control"):
		var area: Control = split.call("get_drag_area_control") as Control
		if area != null and not bool(area.get_meta("hf_split_hover_wired", false)):
			area.set_meta("hf_split_hover_wired", true)
			area.mouse_entered.connect(func(): _apply_split_grabber_icons(split, true))
			area.mouse_exited.connect(func(): _apply_split_grabber_icons(split, false))


## Godot's current editor UI scale factor (1.0 outside the editor).
static func get_editor_scale() -> float:
	if Engine.is_editor_hint():
		return maxf(0.5, EditorInterface.get_editor_scale())
	return 1.0


## Subtle viewport-size multiplier derived from logical viewport dimensions
## (normalized against 1280x720) so floating HUD overlays adapt cleanly when
## docks are widened or viewports are split without mutating the user's saved scale.
static func compute_viewport_auto_scale(viewport_size: Vector2, editor_scale: float = 1.0) -> float:
	if viewport_size.x <= 10.0 or viewport_size.y <= 10.0:
		return 1.0
	var ed := maxf(0.5, editor_scale)
	var lw := viewport_size.x / ed
	var lh := viewport_size.y / ed
	var ratio := minf(lw / 1280.0, lh / 720.0)
	return clampf(lerpf(1.0, ratio, 0.45), 0.82, 1.15)


## Effective 3D viewport HUD scale:
##   editor_scale * viewport_auto_factor * user_hud_scale
## Never writes back to `prefs`.
static func get_hud_scale(
	host: Control = null, prefs = null, editor_scale_override: float = -1.0
) -> float:
	var ed := editor_scale_override if editor_scale_override > 0.0 else get_editor_scale()
	var user_scale := 1.0
	var auto_on := true
	if prefs != null and prefs.has_method("get_pref"):
		user_scale = clampf(float(prefs.get_pref("viewport_hud_scale", 1.0)), 0.75, 1.5)
		auto_on = bool(prefs.get_pref("viewport_hud_auto_scale", true))
	var auto_factor := (
		compute_viewport_auto_scale(host.size, ed)
		if (auto_on and host != null and is_instance_valid(host))
		else 1.0
	)
	return ed * auto_factor * user_scale
