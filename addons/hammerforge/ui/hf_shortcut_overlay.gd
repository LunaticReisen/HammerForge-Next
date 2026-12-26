@tool
class_name HFShortcutOverlay
extends PanelContainer
## Top-right translucent context shortcut HUD (HardOps / MACHIN3tools style).
## Purely informational: mouse_filter = MOUSE_FILTER_IGNORE on self and children
## so it never blocks 3D viewport picking or gizmo drags.

const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFEditorThemeType = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")

const PANEL_WIDTH := 168.0

var _keymap = null
var _user_prefs = null
var _drag_snap := ""
var _last_mode_key := ""
var _last_ctx: Dictionary = {}
var _hud_scale := 1.0

var _margin: MarginContainer = null
var _root_box: VBoxContainer = null
var _header: HBoxContainer = null
var _dot_wrap: PanelContainer = null
var _dot: ColorRect = null
var _title_label: Label = null
var _toggle_hint_lbl: Label = null
var _rows_box: VBoxContainer = null
var _snap_label: Label = null

var _mono_font: Font = null
var _keycap_sb: StyleBoxFlat = null
var _hint_sb: StyleBoxFlat = null
var _title_color := Color(0.95, 0.96, 0.98, 0.92)
var _muted_color := Color(0.84, 0.88, 0.94, 0.78)
var _hint_color := Color(0.80, 0.85, 0.92, 0.56)


func _init() -> void:
	name = "HFShortcutOverlay"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(PANEL_WIDTH, 0.0)
	_build_ui()
	apply_theme(null)


func _build_ui() -> void:
	var margin := MarginContainer.new()
	_margin = margin
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	add_child(margin)

	var root_box := VBoxContainer.new()
	_root_box = root_box
	root_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_box.add_theme_constant_override("separation", 4)
	margin.add_child(root_box)

	var header := HBoxContainer.new()
	_header = header
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_theme_constant_override("separation", 5)
	root_box.add_child(header)

	var dot_wrap := PanelContainer.new()
	_dot_wrap = dot_wrap
	dot_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var dot_sb := StyleBoxFlat.new()
	dot_sb.bg_color = Color(0.40, 0.91, 0.98, 1.0)
	dot_sb.set_corner_radius_all(99)
	dot_sb.set_content_margin_all(0)
	dot_wrap.add_theme_stylebox_override("panel", dot_sb)
	dot_wrap.custom_minimum_size = Vector2(6, 6)
	_dot = ColorRect.new()
	_dot.visible = false
	_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot_wrap.set_meta(&"hf_dot_sb", dot_sb)
	dot_wrap.name = "ModeDot"
	header.add_child(dot_wrap)

	_title_label = Label.new()
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.clip_text = true
	_title_label.add_theme_font_size_override("font_size", 10)
	header.add_child(_title_label)

	var hint_wrap := PanelContainer.new()
	hint_wrap.name = "ToggleHintBadge"
	hint_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hint_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_hint_sb = StyleBoxFlat.new()
	_hint_sb.bg_color = Color(1.0, 1.0, 1.0, 0.03)
	_hint_sb.border_color = Color(1.0, 1.0, 1.0, 0.12)
	_hint_sb.set_border_width_all(1)
	_hint_sb.set_corner_radius_all(3)
	_hint_sb.content_margin_left = 3
	_hint_sb.content_margin_right = 3
	_hint_sb.content_margin_top = 0
	_hint_sb.content_margin_bottom = 0
	hint_wrap.add_theme_stylebox_override("panel", _hint_sb)
	_toggle_hint_lbl = Label.new()
	_toggle_hint_lbl.name = "ToggleHintLabel"
	_toggle_hint_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toggle_hint_lbl.text = "F2"
	_toggle_hint_lbl.add_theme_font_size_override("font_size", 9)
	hint_wrap.add_child(_toggle_hint_lbl)
	header.add_child(hint_wrap)

	var sep := ColorRect.new()
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sep.custom_minimum_size = Vector2(0, 1)
	sep.color = Color(1.0, 1.0, 1.0, 0.08)
	root_box.add_child(sep)

	_rows_box = VBoxContainer.new()
	_rows_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows_box.add_theme_constant_override("separation", 2)
	root_box.add_child(_rows_box)

	_snap_label = Label.new()
	_snap_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_snap_label.visible = false
	_snap_label.add_theme_font_size_override("font_size", 10)
	_snap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	root_box.add_child(_snap_label)


func apply_theme(base_control: Control = null) -> void:
	if base_control and base_control.theme:
		theme = base_control.theme
	_mono_font = null
	if base_control and base_control.has_theme_font("source", "EditorFonts"):
		_mono_font = base_control.get_theme_font("source", "EditorFonts")
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.06, 0.08, 0.38)
	sb.border_color = Color(1.0, 1.0, 1.0, 0.10)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.shadow_size = 0
	add_theme_stylebox_override("panel", sb)

	_keycap_sb = StyleBoxFlat.new()
	_keycap_sb.bg_color = Color(1.0, 1.0, 1.0, 0.05)
	_keycap_sb.border_color = Color(1.0, 1.0, 1.0, 0.12)
	_keycap_sb.set_border_width_all(1)
	_keycap_sb.set_corner_radius_all(3)
	_keycap_sb.content_margin_left = 4
	_keycap_sb.content_margin_right = 4
	_keycap_sb.content_margin_top = 0
	_keycap_sb.content_margin_bottom = 0

	_title_color = Color(0.95, 0.96, 0.98, 0.92)
	_muted_color = Color(0.84, 0.88, 0.94, 0.78)
	_hint_color = Color(0.80, 0.85, 0.92, 0.56)
	if _title_label:
		_title_label.add_theme_color_override("font_color", _title_color)
		if _mono_font:
			_title_label.add_theme_font_override("font", _mono_font)
	if _toggle_hint_lbl:
		_toggle_hint_lbl.add_theme_color_override("font_color", _hint_color)
		if _mono_font:
			_toggle_hint_lbl.add_theme_font_override("font", _mono_font)
	if _snap_label:
		_snap_label.add_theme_color_override("font_color", Color(0.98, 0.82, 0.42, 0.92))
		if _mono_font:
			_snap_label.add_theme_font_override("font", _mono_font)
	_last_mode_key = ""


func refresh_translations() -> void:
	_last_mode_key = ""


func apply_hud_scale(scale: float) -> void:
	var s := clampf(scale, 0.5, 3.0)
	if absf(s - _hud_scale) <= 0.005:
		return
	_hud_scale = s
	custom_minimum_size = Vector2(roundi(PANEL_WIDTH * s), 0.0)
	if _margin:
		var mx := maxi(5, roundi(8.0 * s))
		var my := maxi(4, roundi(6.0 * s))
		_margin.add_theme_constant_override("margin_left", mx)
		_margin.add_theme_constant_override("margin_right", mx)
		_margin.add_theme_constant_override("margin_top", my)
		_margin.add_theme_constant_override("margin_bottom", my)
	if _root_box:
		_root_box.add_theme_constant_override("separation", maxi(2, roundi(4.0 * s)))
	if _header:
		_header.add_theme_constant_override("separation", maxi(3, roundi(5.0 * s)))
	if _dot_wrap:
		var ds := maxi(5, roundi(6.0 * s))
		_dot_wrap.custom_minimum_size = Vector2(ds, ds)
	if _rows_box:
		_rows_box.add_theme_constant_override("separation", maxi(1, roundi(2.0 * s)))
	var title_fs := maxi(9, roundi(11.0 * s))
	var hint_fs := maxi(8, roundi(10.0 * s))
	if _title_label:
		_title_label.add_theme_font_size_override("font_size", title_fs)
	if _toggle_hint_lbl:
		_toggle_hint_lbl.add_theme_font_size_override("font_size", hint_fs)
	if _snap_label:
		_snap_label.add_theme_font_size_override("font_size", title_fs)
	if _keycap_sb:
		var cx := maxi(3, roundi(4.0 * s))
		_keycap_sb.content_margin_left = cx
		_keycap_sb.content_margin_right = cx
	_last_mode_key = ""
	if not _last_ctx.is_empty():
		update_context(_last_ctx)
	update_minimum_size()


func set_keymap(keymap) -> void:
	_keymap = keymap


func set_user_prefs(prefs) -> void:
	_user_prefs = prefs


func shown_drag_snap() -> String:
	return _drag_snap


static func mode_descriptor(ctx: Dictionary) -> Dictionary:
	if bool(ctx.get("knife_active", false)):
		return {"key": "cut_through", "title": "Knife Cut", "color": Color(0.40, 0.91, 0.98, 1.0)}
	if bool(ctx.get("blend_paint_active", false)):
		return {"key": "blend", "title": "Blend Paint", "color": Color(0.77, 0.71, 0.99, 1.0)}
	if bool(ctx.get("bevel_active", false)):
		return {"key": "bevel", "title": "Bevel", "color": Color(0.99, 0.78, 0.28, 1.0)}
	if bool(ctx.get("loop_cut_active", false)):
		return {"key": "loop_cut", "title": "Loop Cut", "color": Color(0.52, 0.94, 0.67, 1.0)}
	if bool(ctx.get("vertex_mode", false)):
		match int(ctx.get("vertex_sub_mode", 0)):
			1:
				return {"key": "edge", "title": "Edge Mode", "color": Color(0.53, 0.94, 0.67, 1.0)}
			2:
				return {"key": "face", "title": "Face Mode", "color": Color(0.99, 0.65, 0.65, 1.0)}
			_:
				return {"key": "vertex", "title": "Vertex Mode", "color": Color(0.58, 0.77, 0.99, 1.0)}
	if bool(ctx.get("face_select_mode", false)):
		return {"key": "face", "title": "Face Mode", "color": Color(0.99, 0.65, 0.65, 1.0)}
	var tool_id := int(ctx.get("tool", 1))
	if tool_id == 0:
		return {"key": "draw", "title": "Draw Mode", "color": Color(0.49, 0.83, 0.99, 1.0)}
	if tool_id == 2 or tool_id == 3:
		return {"key": "extrude", "title": "Extrude", "color": Color(0.99, 0.62, 0.36, 1.0)}
	return {"key": "object", "title": "Object Mode", "color": Color(0.96, 0.72, 0.31, 1.0)}


static func shortcuts_for_mode(mode_key: String) -> Array:
	match mode_key:
		"vertex":
			return [
				["G", "Move (X/Y/Z)"],
				["Shift+↑↓", "Vertical Nudge"],
				["M", "Merge"],
				["Ctrl+X", "Erase Topology"],
				["J", "Connect Faces"],
				["Ctrl+B", "Vertex Bevel"],
				["Shift+S", "Snap to Grid"],
				["Tab", "Object Mode"],
			]
		"edge":
			return [
				["G", "Move (X/Y/Z)"],
				["Shift+↑↓", "Vertical Nudge"],
				["Ctrl+E", "Split Edge"],
				["Ctrl+X", "Erase Topology"],
				["Ctrl+R", "Loop Cut"],
				["Ctrl+B", "Bevel"],
				["Tab", "Object Mode"],
			]
		"face":
			return [
				["G", "Move (Normal/XYZ)"],
				["PgUp/Dn", "Vertical Nudge"],
				["E", "Extrude"],
				["I", "Inset"],
				["F", "Bridge"],
				["Ctrl+X", "Merge Faces"],
				["Tab", "Object Mode"],
			]
		"cut_through":
			return [
				["Drag", "Quick Cut"],
				["2pts+Enter", "Confirm Cut"],
				["Tab", "Keep Side"],
				["Shift / Alt", "45° / Free"],
				["Backspace", "Undo Point"],
				["Esc", "Exit"],
			]
		"blend":
			return [
				["LMB Drag", "Paint Weight"],
				["1 – 4", "Base / R / G / B"],
				["[ / ]", "Brush Radius"],
				["Esc", "Exit"],
			]
		"bevel":
			return [
				["Move", "Radius"],
				["Wheel", "Segments"],
				["LMB / Enter", "Apply"],
				["RMB / Esc", "Cancel"],
			]
		"loop_cut":
			return [
				["Wheel", "Cuts"],
				["LMB", "Apply"],
				["RMB / Esc", "Cancel"],
			]
		"draw":
			return [
				["Drag", "Draw Brush"],
				["Shift+F", "Draw on Face"],
				["Shift+S", "Snap to Grid"],
				["RMB / Esc", "Cancel"],
			]
		"extrude":
			return [
				["Drag", "Outward / Inward Cut"],
				["Release", "Confirm"],
				["Esc", "Cancel"],
			]
		_:
			return [
				["B", "Draw Brush"],
				["C", "Knife"],
				["Tab", "Edit Mode"],
				["Shift+S", "Snap to Grid"],
				["Ctrl+G", "Group"],
			]


func update_context(ctx: Dictionary) -> void:
	_last_ctx = ctx
	_drag_snap = str(ctx.get("drag_snap", ""))
	if _snap_label:
		_snap_label.text = HFTranslationType.t(_drag_snap) if _drag_snap != "" else ""
		_snap_label.visible = _drag_snap != ""

	var desc := mode_descriptor(ctx)
	var mkey := str(desc["key"])
	var title_text := HFTranslationType.t(str(desc["title"]))
	var dot_color: Color = desc["color"]

	var dot_wrap := find_child("ModeDot", true, false) as PanelContainer
	if dot_wrap and dot_wrap.has_meta(&"hf_dot_sb"):
		var dsb := dot_wrap.get_meta(&"hf_dot_sb") as StyleBoxFlat
		if dsb:
			dsb.bg_color = dot_color

	if _title_label:
		_title_label.text = title_text

	var toggle_key := str(ctx.get("hud_toggle_key", ""))
	if toggle_key == "":
		toggle_key = _keymap.get_display_string("toggle_shortcut_hud") if (_keymap != null and _keymap.has_method("get_display_string")) else "F2"
	if toggle_key == "":
		toggle_key = "F2"
	if _toggle_hint_lbl:
		_toggle_hint_lbl.text = toggle_key

	var custom_lines: PackedStringArray = ctx.get("external_shortcuts", PackedStringArray())
	if mkey == _last_mode_key and custom_lines.is_empty():
		return
	_last_mode_key = mkey

	if _rows_box == null:
		return
	for ch in _rows_box.get_children():
		_rows_box.remove_child(ch)
		ch.queue_free()

	var pairs: Array = []
	if not custom_lines.is_empty():
		for raw_line in custom_lines:
			var s := str(raw_line)
			var sep_idx := s.find(":")
			if sep_idx > 0:
				pairs.append([s.substr(0, sep_idx).strip_edges(), s.substr(sep_idx + 1).strip_edges()])
			else:
				pairs.append(["", s])
	else:
		pairs = shortcuts_for_mode(mkey)

	for pair in pairs:
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", maxi(4, roundi(6.0 * _hud_scale)))
		var key_str := str(pair[0])
		if key_str != "":
			var cap_panel := PanelContainer.new()
			cap_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cap_panel.add_theme_stylebox_override("panel", _keycap_sb)
			var cap_lbl := Label.new()
			cap_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
			cap_lbl.text = key_str
			cap_lbl.add_theme_font_size_override("font_size", maxi(9, roundi(11.0 * _hud_scale)))
			cap_lbl.add_theme_color_override("font_color", dot_color)
			if _mono_font:
				cap_lbl.add_theme_font_override("font", _mono_font)
			cap_panel.add_child(cap_lbl)
			row.add_child(cap_panel)
		var desc_lbl := Label.new()
		desc_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		desc_lbl.text = HFTranslationType.t(str(pair[1]))
		desc_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		desc_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		desc_lbl.add_theme_font_size_override("font_size", maxi(9, roundi(11.0 * _hud_scale)))
		desc_lbl.add_theme_color_override("font_color", _muted_color)
		if _mono_font:
			desc_lbl.add_theme_font_override("font", _mono_font)
		row.add_child(desc_lbl)
		_rows_box.add_child(row)
