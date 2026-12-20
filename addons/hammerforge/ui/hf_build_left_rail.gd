@tool
class_name HFBuildLeftRail
extends PanelContainer
## Translucent 3D-viewport left vertical icon rail for HammerForge.
## Replaces the solid CONTAINER_SPATIAL_EDITOR_SIDE_LEFT sidebar while keeping
## the detached Build tab accessible inside an on-demand viewport overlay popover.

const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFPluginToolModes = preload("res://addons/hammerforge/plugin_tool_modes.gd")
const HFPluginOverlays = preload("res://addons/hammerforge/plugin_overlays.gd")

const FLAT_SHAPE_SVGS := {
	"BOX": '<rect x="2" y="2" width="12" height="12" rx="1.5" fill="#ffffff"/>',
	"CYLINDER": '<ellipse cx="8" cy="4" rx="5.5" ry="2" fill="#ffffff"/><path d="M2.5 5.6V12c0 1.1 2.46 2 5.5 2s5.5-.9 5.5-2V5.6C12.2 6.5 10.2 7 8 7s-4.2-.5-5.5-1.4Z" fill="#ffffff"/>',
	"WEDGE": '<polygon points="2,14 14,14 2,2" fill="#ffffff"/>',
	"SPHERE": '<circle cx="8" cy="8" r="6" fill="#ffffff"/>',
	"CONE": '<polygon points="8,2 14,14 2,14" fill="#ffffff"/>',
}
const SUBMODE_SVGS := {
	"VERTEX": '<rect x="3" y="3" width="10" height="10" fill="none" stroke="#ffffff" stroke-width="1.3" stroke-opacity="0.55"/><circle cx="3" cy="3" r="2.2" fill="#ffffff"/><circle cx="13" cy="3" r="2.2" fill="#ffffff"/><circle cx="3" cy="13" r="2.2" fill="#ffffff"/><circle cx="13" cy="13" r="2.2" fill="#ffffff"/>',
	"EDGE": '<rect x="3" y="3" width="10" height="10" fill="none" stroke="#ffffff" stroke-width="1.2" stroke-opacity="0.45"/><line x1="3" y1="3" x2="13" y2="3" stroke="#ffffff" stroke-width="3" stroke-linecap="round"/><circle cx="3" cy="3" r="1.7" fill="#ffffff"/><circle cx="13" cy="3" r="1.7" fill="#ffffff"/>',
	"FACE": '<rect x="2.5" y="2.5" width="11" height="11" rx="1" fill="#ffffff" fill-opacity="0.88" stroke="#ffffff" stroke-width="1.2"/>',
	"BLEND_PAINT": '<path d="M12.8 2.2a1.7 1.7 0 0 1 1 2.9L7.6 11.3l-2.9-2.9 6.2-6.2a1.7 1.7 0 0 1 1.9 0z" fill="#ffffff" fill-opacity="0.30" stroke="#ffffff" stroke-width="1.3" stroke-linejoin="round"/><path d="M4.7 8.4c-1.4.4-2.2 1.7-2.2 3.1 0 .9-.4 1.5-1 2 1.7.6 3.7.2 4.8-1 .7-.8.9-1.8.6-2.8" fill="none" stroke="#ffffff" stroke-width="1.4" stroke-linecap="round"/>',
}
static var _flat_shape_icon_cache: Dictionary = {}

const BTN_SIZE := Vector2(30, 30)
const ICON_MAX_WIDTH := 18
const QUICK_SHAPES := [
	{"value": 0, "key": "BOX", "label": "Box", "fallback": "□"},
	{"value": 1, "key": "CYLINDER", "label": "Cylinder", "fallback": "○"},
	{"value": 4, "key": "WEDGE", "label": "Wedge", "fallback": "◣"},
	{"value": 2, "key": "SPHERE", "label": "Sphere", "fallback": "●"},
	{"value": 3, "key": "CONE", "label": "Cone", "fallback": "▲"},
]
const SELECT_SUBMODES := [
	{"id": "vertex", "key": "VERTEX", "tip": "Vertex Mode (1)", "fallback": "V"},
	{"id": "edge", "key": "EDGE", "tip": "Edge Mode (2)", "fallback": "E"},
	{"id": "face", "key": "FACE", "tip": "Face Mode (3)", "fallback": "F"},
]

var _plugin: Object = null
var _base_control: Control = null
var _vbox: VBoxContainer = null
var _mode_buttons: Dictionary = {}  # mode_id -> Button
var _shapes_sep: HSeparator = null
var _shapes_box: VBoxContainer = null
var _submodes_box: VBoxContainer = null
var _submode_buttons: Dictionary = {}  # submode_id -> Button
var _shape_buttons: Dictionary = {}  # shape_value -> Button
var _more_btn: Button = null
var _popup_backdrop: Control = null
var _build_popup: PanelContainer = null
var _popup_host: VBoxContainer = null
var _content: Control = null
var _last_state: Dictionary = {}


func _init() -> void:
	name = "HFBuildLeftRail"
	mouse_filter = Control.MOUSE_FILTER_STOP

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 5)
	margin.add_theme_constant_override("margin_right", 5)
	margin.add_theme_constant_override("margin_top", 5)
	margin.add_theme_constant_override("margin_bottom", 5)
	add_child(margin)

	_vbox = VBoxContainer.new()
	_vbox.add_theme_constant_override("separation", 3)
	margin.add_child(_vbox)

	_build_mode_buttons()

	_shapes_sep = HSeparator.new()
	_vbox.add_child(_shapes_sep)

	_shapes_box = VBoxContainer.new()
	_shapes_box.add_theme_constant_override("separation", 3)
	_vbox.add_child(_shapes_box)
	_build_shape_buttons()

	_submodes_box = VBoxContainer.new()
	_submodes_box.add_theme_constant_override("separation", 3)
	_submodes_box.visible = false
	_vbox.add_child(_submodes_box)
	_build_submode_buttons()

	_vbox.add_child(HSeparator.new())

	_more_btn = _make_icon_button(
		["GuiTabMenuHl", "GuiTabMenu", "TripleBar", "Tools"],
		"Build Parameters & Structures",
		"..."
	)
	_more_btn.pressed.connect(open_build_popover)
	_vbox.add_child(_more_btn)

	_popup_backdrop = Control.new()
	_popup_backdrop.name = "HFBuildPopoverBackdrop"
	_popup_backdrop.visible = false
	_popup_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_popup_backdrop.focus_mode = Control.FOCUS_NONE
	_popup_backdrop.gui_input.connect(_on_backdrop_gui_input)

	_build_popup = PanelContainer.new()
	_build_popup.name = "HFBuildPopover"
	_build_popup.mouse_filter = Control.MOUSE_FILTER_STOP
	_popup_backdrop.add_child(_build_popup)

	var pop_margin := MarginContainer.new()
	pop_margin.add_theme_constant_override("margin_left", 8)
	pop_margin.add_theme_constant_override("margin_right", 8)
	pop_margin.add_theme_constant_override("margin_top", 8)
	pop_margin.add_theme_constant_override("margin_bottom", 8)
	_build_popup.add_child(pop_margin)

	var pop_scroll := ScrollContainer.new()
	pop_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	pop_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pop_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pop_margin.add_child(pop_scroll)

	_popup_host = VBoxContainer.new()
	_popup_host.add_theme_constant_override("separation", 2)
	_popup_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_popup_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pop_scroll.add_child(_popup_host)
	add_child(_popup_backdrop)


func _exit_tree() -> void:
	if _popup_backdrop and is_instance_valid(_popup_backdrop) and _popup_backdrop.get_parent() != self:
		_popup_backdrop.queue_free()


func _unhandled_input(event: InputEvent) -> void:
	if _popup_backdrop and _popup_backdrop.visible and event is InputEventKey:
		var kev := event as InputEventKey
		if kev.pressed and not kev.echo and kev.keycode == KEY_ESCAPE:
			close_build_popover()
			get_viewport().set_input_as_handled()


func _on_backdrop_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		if _build_popup and is_instance_valid(_build_popup):
			var local_pos := (event as InputEventMouseButton).position
			if not _build_popup.get_rect().has_point(local_pos):
				close_build_popover()
				_popup_backdrop.accept_event()


func setup(plugin: Object, base_control: Control = null) -> void:
	_plugin = plugin
	refresh_theme_colors(base_control)


func attach_content(content: Control) -> void:
	if content == null or not is_instance_valid(content):
		return
	if content.get_parent() and content.get_parent() != _popup_host:
		content.get_parent().remove_child(content)
	if content.get_parent() != _popup_host:
		_popup_host.add_child(content)
	content.visible = true
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content = content


func set_collapsed(collapsed: bool) -> void:
	visible = true
	if collapsed and _popup_backdrop and _popup_backdrop.visible:
		close_build_popover()


func close_build_popover() -> void:
	if _popup_backdrop and is_instance_valid(_popup_backdrop):
		_popup_backdrop.visible = false
	_apply_visual_states(_last_state)


func open_build_popover() -> void:
	if _popup_backdrop == null or not is_instance_valid(_popup_backdrop) or _build_popup == null:
		return
	if _popup_backdrop.visible:
		close_build_popover()
		return
	var dock = _plugin.get("dock") if _plugin else null
	if dock and dock.has_method("sync_build_mode_visibility"):
		dock.sync_build_mode_visibility()
	var host := get_parent()
	if host and is_instance_valid(host):
		if _popup_backdrop.get_parent() != host:
			if _popup_backdrop.get_parent():
				_popup_backdrop.get_parent().remove_child(_popup_backdrop)
			host.add_child(_popup_backdrop)
		_popup_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
		_popup_backdrop.offset_left = 0.0
		_popup_backdrop.offset_top = 0.0
		_popup_backdrop.offset_right = 0.0
		_popup_backdrop.offset_bottom = 0.0
		_popup_backdrop.move_to_front()
	refresh_theme_colors(_base_control)
	var host_size := (host as Control).size if host is Control else Vector2(1280.0, 720.0)
	var pop_w := 296.0
	var max_h := maxf(240.0, host_size.y - 24.0)
	var pop_h := minf(460.0, max_h)
	var origin_x := clampf(position.x + size.x + 8.0, 10.0, maxf(10.0, host_size.x - pop_w - 10.0))
	var origin_y := clampf(position.y - 40.0, 10.0, maxf(10.0, host_size.y - pop_h - 10.0))
	_build_popup.position = Vector2(origin_x, origin_y)
	_build_popup.size = Vector2(pop_w, pop_h)
	_popup_backdrop.visible = true
	_apply_visual_states(_last_state)


func refresh_theme_colors(base_control: Control = null) -> void:
	if base_control:
		_base_control = base_control
	var sb := HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 9, 0.86)
	add_theme_stylebox_override("panel", sb)
	if _build_popup:
		if _base_control and _base_control.theme:
			_build_popup.theme = _base_control.theme
		var pop_sb := HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 10, 0.86)
		_build_popup.add_theme_stylebox_override("panel", pop_sb)
	_refresh_button_icons()
	_apply_visual_states(_last_state)


func sync_state(state: Dictionary) -> void:
	_last_state = state.duplicate()
	_apply_visual_states(_last_state)


func _build_mode_buttons() -> void:
	var specs := [
		{"id": "draw", "icons": ["Edit", "ToolEdit"], "tip": "Draw (B)", "fallback": "B"},
		{"id": "select", "icons": ["ToolSelect", "Select"], "tip": "Select (V)", "fallback": "V"},
		{"id": "blend_paint", "icons": [], "svg_key": "BLEND_PAINT", "tip": "Blend Paint (T)", "fallback": "T"},
	]
	for spec in specs:
		var btn := _make_icon_button(spec["icons"], spec["tip"], spec["fallback"])
		var svg_key := str(spec.get("svg_key", ""))
		if svg_key != "":
			btn.remove_theme_constant_override("icon_max_width")
			btn.set_meta("hf_svg_key", svg_key)
			var icon := _make_flat_shape_icon(svg_key)
			if icon:
				btn.icon = icon
				btn.text = ""
		btn.pressed.connect(_on_mode_pressed.bind(spec["id"]))
		_vbox.add_child(btn)
		_mode_buttons[spec["id"]] = btn


func _build_submode_buttons() -> void:
	for spec in SELECT_SUBMODES:
		var btn := _make_icon_button([], spec["tip"], spec["fallback"])
		btn.remove_theme_constant_override("icon_max_width")
		var icon := _make_flat_shape_icon(str(spec["key"]))
		if icon:
			btn.icon = icon
			btn.text = ""
		btn.pressed.connect(_on_mode_pressed.bind(spec["id"]))
		_submodes_box.add_child(btn)
		_submode_buttons[spec["id"]] = btn


func _build_shape_buttons() -> void:
	for spec in QUICK_SHAPES:
		var btn := _make_icon_button([], spec["label"], spec["fallback"])
		btn.remove_theme_constant_override("icon_max_width")
		var icon := _make_flat_shape_icon(str(spec["key"]))
		if icon:
			btn.icon = icon
			btn.text = ""
		btn.pressed.connect(_on_shape_pressed.bind(int(spec["value"])))
		_shapes_box.add_child(btn)
		_shape_buttons[int(spec["value"])] = btn


static func _make_flat_shape_icon(shape_key: String) -> Texture2D:
	var scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	var cache_key := "%s@%.2f" % [shape_key, scale]
	if _flat_shape_icon_cache.has(cache_key):
		return _flat_shape_icon_cache[cache_key] as Texture2D
	var body := str(FLAT_SHAPE_SVGS.get(shape_key, SUBMODE_SVGS.get(shape_key, "")))
	if body == "":
		return null
	var svg := (
		'<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">'
		+ body
		+ '</svg>'
	)
	var img := Image.new()
	if img.load_svg_from_string(svg, scale) != OK:
		return null
	var tex := ImageTexture.create_from_image(img)
	_flat_shape_icon_cache[cache_key] = tex
	return tex


func _make_icon_button(icon_names: Array, tip: String, fallback: String) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = BTN_SIZE
	btn.flat = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.tooltip_text = HFTranslationType.t(tip)
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.add_theme_constant_override("icon_max_width", ICON_MAX_WIDTH)
	btn.set_meta("hf_icon_names", icon_names)
	btn.set_meta("hf_fallback_text", fallback)
	var icon := HFEditorTheme.find_editor_icon(_base_control, self, icon_names) if not icon_names.is_empty() else null
	btn.icon = icon
	btn.text = "" if icon else fallback
	return btn


func _refresh_button_icons() -> void:
	for btn in _mode_buttons.values():
		var svg_key := str(btn.get_meta("hf_svg_key", ""))
		if svg_key != "":
			var sicon := _make_flat_shape_icon(svg_key)
			if sicon:
				btn.icon = sicon
				btn.text = ""
		else:
			_refresh_single_icon(btn)
	for spec in QUICK_SHAPES:
		var sbtn: Button = _shape_buttons.get(int(spec["value"]))
		if sbtn:
			var icon := _make_flat_shape_icon(str(spec["key"]))
			if icon:
				sbtn.icon = icon
				sbtn.text = ""
	for spec in SELECT_SUBMODES:
		var smbtn: Button = _submode_buttons.get(str(spec["id"]))
		if smbtn:
			var icon := _make_flat_shape_icon(str(spec["key"]))
			if icon:
				smbtn.icon = icon
				smbtn.text = ""
	if _more_btn:
		_refresh_single_icon(_more_btn)


func _refresh_single_icon(btn: Button) -> void:
	if btn == null:
		return
	var icon_names: Array = btn.get_meta("hf_icon_names", [])
	if icon_names.is_empty():
		return
	var icon := HFEditorTheme.find_editor_icon(_base_control, self, icon_names)
	if icon:
		btn.icon = icon
		btn.text = ""
	else:
		btn.text = str(btn.get_meta("hf_fallback_text", ""))


func _apply_visual_states(state: Dictionary) -> void:
	var dock = _plugin.get("dock") if _plugin else null
	var vtx_on := bool(state.get("vertex_mode", _plugin.get("_vertex_mode") if _plugin else false))
	var face_on := (
		bool(dock.is_face_select_mode_enabled())
		if dock and dock.has_method("is_face_select_mode_enabled")
		else int(state.get("face_count", 0)) > 0
	)
	var tool_id := int(state.get("tool", dock.get_tool() if dock else 0))
	var vtx_sub := int(state.get("vertex_sub_mode", 0))
	var blend_on := bool(state.get("blend_paint_mode", false))

	var is_draw := (not vtx_on and not face_on and not blend_on and tool_id == 0)
	var active_main := "blend_paint" if blend_on else ("draw" if is_draw else "select")
	var active_sub := ""
	if not blend_on:
		if vtx_on:
			active_sub = "edge" if vtx_sub == 1 else "vertex"
		elif face_on:
			active_sub = "face"

	for mode_id in _mode_buttons:
		var btn: Button = _mode_buttons[mode_id]
		HFEditorTheme.style_hud_button(
			btn, _base_control, self, "active" if mode_id == active_main else "normal"
		)

	for sub_id in _submode_buttons:
		var sbtn: Button = _submode_buttons[sub_id]
		HFEditorTheme.style_hud_button(
			sbtn, _base_control, self, "active" if sub_id == active_sub else "normal"
		)

	var changed_vis := false
	var show_sub_section := is_draw or (not blend_on)
	if _shapes_sep and _shapes_sep.visible != show_sub_section:
		_shapes_sep.visible = show_sub_section
		changed_vis = true
	if _shapes_box and _shapes_box.visible != is_draw:
		_shapes_box.visible = is_draw
		changed_vis = true
	var show_submodes := (not is_draw) and (not blend_on)
	if _submodes_box and _submodes_box.visible != show_submodes:
		_submodes_box.visible = show_submodes
		changed_vis = true

	var cur_shape := int(dock.active_shape) if dock and "active_shape" in dock else 0
	for shape_val in _shape_buttons:
		var sbtn: Button = _shape_buttons[shape_val]
		HFEditorTheme.style_hud_button(
			sbtn, _base_control, self, "active" if int(shape_val) == cur_shape else "normal"
		)

	if _more_btn:
		var pop_open := _popup_backdrop != null and _popup_backdrop.visible
		HFEditorTheme.style_hud_button(
			_more_btn, _base_control, self, "active" if pop_open else "normal"
		)

	if changed_vis and _plugin:
		HFPluginOverlays.refresh_viewport_overlay_placement(_plugin)


func _on_mode_pressed(mode_id: String) -> void:
	if _plugin == null:
		return
	var dock = _plugin.get("dock")
	var vtx_on := bool(_plugin.get("_vertex_mode"))
	var face_on := bool(dock and dock.has_method("is_face_select_mode_enabled") and dock.is_face_select_mode_enabled())
	var root = _plugin.active_root if _plugin.get("active_root") else _plugin._get_level_root()
	var vtx_sub := int(root.vertex_system.sub_mode) if (root and root.get("vertex_system")) else 0
	match mode_id:
		"draw":
			HFPluginToolModes.switch_to_tool(_plugin, 0)
		"select":
			if _plugin.has_method("set_edit_submode"):
				_plugin.set_edit_submode("object", root)
			else:
				HFPluginToolModes.switch_to_tool(_plugin, 1)
		"vertex":
			if _plugin.has_method("set_edit_submode") and not (vtx_on and vtx_sub == 0):
				_plugin.set_edit_submode("vertex", root)
		"edge":
			if _plugin.has_method("set_edit_submode") and not (vtx_on and vtx_sub == 1):
				_plugin.set_edit_submode("edge", root)
		"face":
			if _plugin.has_method("set_edit_submode") and not face_on:
				_plugin.set_edit_submode("face", root)
		"blend_paint":
			var bt = _plugin.get("_blend_paint_tool")
			var bt_on: bool = bt != null and bool(bt.get("active"))
			if _plugin.has_method("set_edit_submode"):
				_plugin.set_edit_submode("object" if bt_on else "blend_paint", root)
	if _plugin.has_method("_update_hud_context"):
		_plugin._update_hud_context()


func _on_shape_pressed(shape_value: int) -> void:
	if _plugin == null:
		return
	var dock = _plugin.get("dock")
	HFPluginToolModes.close_face_select(_plugin)
	if dock and dock.has_method("_set_active_shape"):
		dock._set_active_shape(shape_value)
	HFPluginToolModes.switch_to_tool(_plugin, 0)
	if _plugin.has_method("_update_hud_context"):
		_plugin._update_hud_context()
