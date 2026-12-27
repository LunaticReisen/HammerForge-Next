@tool
class_name HFBuildLeftRail
extends PanelContainer
## Translucent 3D-viewport left vertical icon rail for HammerForge.
## Replaces the solid CONTAINER_SPATIAL_EDITOR_SIDE_LEFT sidebar while keeping
## the detached Build tab accessible inside an on-demand viewport overlay popover.

const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFUIFactory = preload("res://addons/hammerforge/ui/hf_ui_factory.gd")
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
	"CUT": '<path fill="#ffffff" fill-rule="evenodd" d="M11.8 1.6l2.6 2.6c.4.4.4 1.1 0 1.5l-5.3 5.3-4.1-4.1 5.3-5.3c.4-.4 1.1-.4 1.5 0zM9.2 5.4l1.4 1.4-2.1 2.1-1.4-1.4 2.1-2.1z"/><polygon points="4.6,7.3 8.7,11.4 5.2,13.6 1.5,14.5 2.4,10.8" fill="#ffffff" fill-opacity="0.92"/>',
	"STRUCTURES": '<path d="M2 13.5h12v-2.6h-3.2V8.2H7.6V5.5H4.4V2.8H2v10.7z" fill="#ffffff"/>',
}
static var _flat_shape_icon_cache: Dictionary = {}

const BTN_SIZE := Vector2(32, 32)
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
var _margin: MarginContainer = null
var _vbox: VBoxContainer = null
var _dividers: Array[Control] = []
var _hud_scale := 1.0
var _mode_buttons: Dictionary = {}  # mode_id -> Button
var _shapes_sep: Control = null
var _shapes_box: VBoxContainer = null
var _submodes_box: VBoxContainer = null
var _submode_buttons: Dictionary = {}  # submode_id -> Button
var _shape_buttons: Dictionary = {}  # shape_value -> Button
const QUICK_STRUCTURE_TYPES := [
	{"type": "stairs", "label": "Stairs"},
	{"type": "arch", "label": "Arch"},
	{"type": "spiral_stairs", "label": "Spiral"},
	{"type": "door_frame", "label": "Door Frame"},
]
const MORE_STRUCTURE_TYPES := [
	{"type": "dome", "label": "Dome"},
	{"type": "ring", "label": "Ring"},
	{"type": "trim_run", "label": "Trim Run"},
	{"type": "sweep", "label": "Sweep"},
]

var _more_btn: Button = null
var _struct_btn: Button = null
var _struct_popup: PanelContainer = null
var _struct_header: HBoxContainer = null
var _struct_badge_panel: PanelContainer = null
var _struct_badge: Label = null
var _struct_close_btn: Button = null
var _struct_type_row: HBoxContainer = null
var _struct_seg_tray: PanelContainer = null
var _struct_type_buttons: Dictionary = {}  # type_id -> Button
var _struct_more_btn: MenuButton = null
var _struct_place_row: HBoxContainer = null
var _struct_place_btn: Button = null
var _struct_rot_btn: Button = null
var _struct_reset_pos_btn: Button = null
const DOCK_SNAP_GAP := 8.0
const DOCK_DETACH_THRESHOLD := 28.0
const DOCK_REATTACH_THRESHOLD := 18.0

var _struct_scroll: ScrollContainer = null
var _struct_host: VBoxContainer = null
var _struct_resize_grip: Control = null
var _struct_corner_bars: Array[ColorRect] = []
var _struct_dragging := false
var _struct_drag_start_mouse := Vector2.ZERO
var _struct_drag_start_pos := Vector2.ZERO
var _struct_docked := true
var _struct_user_moved := false
var _struct_resizing := false
var _struct_resize_mode := ""
var _struct_resize_start_mouse := Vector2.ZERO
var _struct_resize_start_size := Vector2.ZERO
var _struct_user_resized := false
var _hosted_structure_section: Control = null
var _hosted_structure_content: Control = null
var _popup_backdrop: Control = null
var _build_popup: PanelContainer = null
var _build_header: HBoxContainer = null
var _build_close_btn: Button = null
var _build_resize_grip: Control = null
var _build_corner_bars: Array[ColorRect] = []
var _build_dragging := false
var _build_drag_start_mouse := Vector2.ZERO
var _build_drag_start_pos := Vector2.ZERO
var _build_docked := true
var _build_user_moved := false
var _build_resizing := false
var _build_resize_mode := ""
var _build_resize_start_mouse := Vector2.ZERO
var _build_resize_start_size := Vector2.ZERO
var _build_user_resized := false
var _popup_host: VBoxContainer = null
var _content: Control = null
var _last_state: Dictionary = {}


func _init() -> void:
	name = "HFBuildLeftRail"
	mouse_filter = Control.MOUSE_FILTER_STOP

	var margin := MarginContainer.new()
	_margin = margin
	margin.add_theme_constant_override("margin_left", 5)
	margin.add_theme_constant_override("margin_right", 5)
	margin.add_theme_constant_override("margin_top", 5)
	margin.add_theme_constant_override("margin_bottom", 5)
	add_child(margin)

	_vbox = VBoxContainer.new()
	_vbox.add_theme_constant_override("separation", 4)
	margin.add_child(_vbox)

	_build_mode_buttons()

	_shapes_sep = _make_rail_divider()
	_vbox.add_child(_shapes_sep)

	_shapes_box = VBoxContainer.new()
	_shapes_box.add_theme_constant_override("separation", 4)
	_vbox.add_child(_shapes_box)
	_build_shape_buttons()

	_submodes_box = VBoxContainer.new()
	_submodes_box.add_theme_constant_override("separation", 4)
	_submodes_box.visible = false
	_vbox.add_child(_submodes_box)
	_build_submode_buttons()

	_vbox.add_child(_make_rail_divider())

	_struct_btn = _make_rail_slot(
		[],
		"Parametric Structures (Stairs / Arch / Door Frame)",
		"S",
		"STRUCTURES"
	)
	_struct_btn.pressed.connect(open_structure_popover)
	_vbox.add_child(_struct_btn)

	_more_btn = _make_rail_slot(
		["GuiTabMenuHl", "GuiTabMenu", "TripleBar", "Tools"],
		"Build Parameters & Structures",
		"..."
	)
	_more_btn.pressed.connect(open_build_popover)
	_vbox.add_child(_more_btn)

	_struct_popup = PanelContainer.new()
	_struct_popup.name = "HFStructurePopover"
	_struct_popup.visible = false
	_struct_popup.mouse_filter = Control.MOUSE_FILTER_STOP
	var struct_margin := MarginContainer.new()
	struct_margin.add_theme_constant_override("margin_left", 10)
	struct_margin.add_theme_constant_override("margin_right", 10)
	struct_margin.add_theme_constant_override("margin_top", 8)
	struct_margin.add_theme_constant_override("margin_bottom", 10)
	_struct_popup.add_child(struct_margin)
	var struct_vbox := VBoxContainer.new()
	struct_vbox.add_theme_constant_override("separation", 6)
	struct_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	struct_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	struct_margin.add_child(struct_vbox)

	_struct_header = HBoxContainer.new()
	_struct_header.add_theme_constant_override("separation", 5)
	_struct_header.mouse_filter = Control.MOUSE_FILTER_STOP
	_struct_header.mouse_default_cursor_shape = Control.CURSOR_MOVE
	_struct_header.gui_input.connect(_on_struct_header_gui_input)
	struct_vbox.add_child(_struct_header)
	var drag_dots := Label.new()
	drag_dots.text = "⋮⋮"
	drag_dots.modulate = Color(1, 1, 1, 0.45)
	drag_dots.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_struct_header.add_child(drag_dots)
	var struct_title := Label.new()
	struct_title.text = HFTranslationType.t("Parametric Structures")
	struct_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_struct_header.add_child(struct_title)
	_struct_badge_panel = PanelContainer.new()
	_struct_badge_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_struct_badge = Label.new()
	_struct_badge.text = HFTranslationType.t("New Preview")
	_struct_badge.add_theme_font_size_override("font_size", 11)
	_struct_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_struct_badge_panel.add_child(_struct_badge)
	_struct_header.add_child(_struct_badge_panel)
	var hdr_spacer := Control.new()
	hdr_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_struct_header.add_child(hdr_spacer)
	_struct_close_btn = Button.new()
	_struct_close_btn.text = "✕"
	_struct_close_btn.flat = true
	_struct_close_btn.custom_minimum_size = Vector2(22, 22)
	_struct_close_btn.focus_mode = Control.FOCUS_NONE
	_struct_close_btn.pressed.connect(close_structure_popover)
	_struct_header.add_child(_struct_close_btn)

	_struct_type_row = HBoxContainer.new()
	_struct_type_row.add_theme_constant_override("separation", 4)
	struct_vbox.add_child(_struct_type_row)
	_struct_seg_tray = PanelContainer.new()
	_struct_seg_tray.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_struct_type_row.add_child(_struct_seg_tray)
	var seg_box := HBoxContainer.new()
	seg_box.add_theme_constant_override("separation", 2)
	_struct_seg_tray.add_child(seg_box)
	for spec in QUICK_STRUCTURE_TYPES:
		var tbtn := Button.new()
		tbtn.text = HFTranslationType.t(str(spec["label"]))
		tbtn.flat = true
		tbtn.focus_mode = Control.FOCUS_NONE
		tbtn.clip_text = true
		tbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tbtn.custom_minimum_size = Vector2(0, 22)
		tbtn.pressed.connect(_on_quick_structure_type_pressed.bind(str(spec["type"])))
		seg_box.add_child(tbtn)
		_struct_type_buttons[str(spec["type"])] = tbtn
	_struct_more_btn = MenuButton.new()
	_struct_more_btn.text = "▾"
	_struct_more_btn.flat = false
	_struct_more_btn.focus_mode = Control.FOCUS_NONE
	_struct_more_btn.custom_minimum_size = Vector2(26, 26)
	_struct_more_btn.tooltip_text = HFTranslationType.t("More")
	var more_popup := _struct_more_btn.get_popup()
	for i in MORE_STRUCTURE_TYPES.size():
		var mspec: Dictionary = MORE_STRUCTURE_TYPES[i]
		more_popup.add_item(HFTranslationType.t(str(mspec["label"])), i)
		more_popup.set_item_metadata(i, str(mspec["type"]))
	more_popup.id_pressed.connect(_on_more_structure_type_selected)
	_struct_type_row.add_child(_struct_more_btn)

	_struct_place_row = HBoxContainer.new()
	_struct_place_row.add_theme_constant_override("separation", 4)
	struct_vbox.add_child(_struct_place_row)
	_struct_place_btn = Button.new()
	_struct_place_btn.toggle_mode = true
	_struct_place_btn.focus_mode = Control.FOCUS_NONE
	_struct_place_btn.custom_minimum_size = Vector2(0, 24)
	_struct_place_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_struct_place_btn.text = HFTranslationType.t("Place Ghost")
	_struct_place_btn.tooltip_text = HFTranslationType.t(
		"Move mouse in 3D viewport to place ghost on floor/brush, press R to rotate 90°, left-click to pin"
	)
	_struct_place_btn.toggled.connect(_on_structure_place_toggled)
	_struct_place_row.add_child(_struct_place_btn)
	_struct_rot_btn = Button.new()
	_struct_rot_btn.focus_mode = Control.FOCUS_NONE
	_struct_rot_btn.custom_minimum_size = Vector2(54, 24)
	_struct_rot_btn.text = "↻ 90°"
	_struct_rot_btn.tooltip_text = HFTranslationType.t("Rotate ghost 90° clockwise (R while placing)")
	_struct_rot_btn.pressed.connect(_on_structure_rotate_pressed)
	_struct_place_row.add_child(_struct_rot_btn)
	_struct_reset_pos_btn = Button.new()
	_struct_reset_pos_btn.focus_mode = Control.FOCUS_NONE
	_struct_reset_pos_btn.custom_minimum_size = Vector2(46, 24)
	_struct_reset_pos_btn.text = HFTranslationType.t("Reset")
	_struct_reset_pos_btn.tooltip_text = HFTranslationType.t("Reset ghost placement & rotation")
	_struct_reset_pos_btn.pressed.connect(_on_structure_reset_pos_pressed)
	_struct_place_row.add_child(_struct_reset_pos_btn)

	_struct_scroll = ScrollContainer.new()
	_struct_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_struct_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_struct_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	struct_vbox.add_child(_struct_scroll)
	_struct_host = VBoxContainer.new()
	_struct_host.add_theme_constant_override("separation", 4)
	_struct_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_struct_scroll.add_child(_struct_host)
	_struct_resize_grip = _attach_overlay_resize_handles(_struct_popup, true)
	add_child(_struct_popup)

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
	pop_margin.add_theme_constant_override("margin_top", 6)
	pop_margin.add_theme_constant_override("margin_bottom", 8)
	_build_popup.add_child(pop_margin)

	var pop_vbox := VBoxContainer.new()
	pop_vbox.add_theme_constant_override("separation", 4)
	pop_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pop_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pop_margin.add_child(pop_vbox)

	_build_header = HBoxContainer.new()
	_build_header.add_theme_constant_override("separation", 5)
	_build_header.mouse_filter = Control.MOUSE_FILTER_STOP
	_build_header.mouse_default_cursor_shape = Control.CURSOR_MOVE
	_build_header.gui_input.connect(_on_popover_header_gui_input.bind(false))
	pop_vbox.add_child(_build_header)
	var b_drag_dots := Label.new()
	b_drag_dots.text = "⋮⋮"
	b_drag_dots.modulate = Color(1, 1, 1, 0.45)
	b_drag_dots.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_header.add_child(b_drag_dots)
	var b_title := Label.new()
	b_title.text = HFTranslationType.t("Build Parameters")
	b_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_header.add_child(b_title)
	var b_hdr_spacer := Control.new()
	b_hdr_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b_hdr_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_header.add_child(b_hdr_spacer)
	_build_close_btn = Button.new()
	_build_close_btn.text = "✕"
	_build_close_btn.flat = true
	_build_close_btn.custom_minimum_size = Vector2(22, 22)
	_build_close_btn.focus_mode = Control.FOCUS_NONE
	_build_close_btn.pressed.connect(close_build_popover)
	_build_header.add_child(_build_close_btn)

	var pop_scroll := ScrollContainer.new()
	pop_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	pop_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pop_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pop_vbox.add_child(pop_scroll)

	_popup_host = VBoxContainer.new()
	_popup_host.add_theme_constant_override("separation", 2)
	_popup_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_popup_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pop_scroll.add_child(_popup_host)
	_build_resize_grip = _attach_overlay_resize_handles(_build_popup, false)
	add_child(_popup_backdrop)


func _exit_tree() -> void:
	if _popup_backdrop and is_instance_valid(_popup_backdrop) and _popup_backdrop.get_parent() != self:
		_popup_backdrop.queue_free()
	if _struct_popup and is_instance_valid(_struct_popup) and _struct_popup.get_parent() != self:
		_struct_popup.queue_free()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var kev := event as InputEventKey
		if kev.pressed and not kev.echo and kev.keycode == KEY_ESCAPE:
			if _struct_popup and _struct_popup.visible:
				close_structure_popover()
				get_viewport().set_input_as_handled()
				return
			if _popup_backdrop and _popup_backdrop.visible:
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
	_ensure_structure_section_hosted()


func is_point_over_interactive_ui(pos: Vector2) -> bool:
	if visible and get_rect().has_point(pos):
		return true
	if _struct_popup and is_instance_valid(_struct_popup) and _struct_popup.visible and _struct_popup.get_rect().has_point(pos):
		return true
	if _popup_backdrop and is_instance_valid(_popup_backdrop) and _popup_backdrop.visible:
		return true
	return false


func is_structure_section_hosted(section: Control) -> bool:
	return (
		_hosted_structure_section != null
		and is_instance_valid(_hosted_structure_section)
		and _hosted_structure_section == section
	)


func _ensure_structure_section_hosted() -> Control:
	if _struct_host == null or not is_instance_valid(_struct_host):
		return null
	var dock = _plugin.get("dock") if _plugin else null
	var sec = dock.get("_structure_section") if dock else null
	if sec is Control and is_instance_valid(sec):
		var inner: Control = sec.get_content() if sec.has_method("get_content") else null
		if inner != null and is_instance_valid(inner):
			if inner.get_parent() != _struct_host:
				if inner.get_parent():
					inner.get_parent().remove_child(inner)
				_struct_host.add_child(inner)
			inner.visible = true
			inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_hosted_structure_content = inner
		(sec as Control).visible = false
		_hosted_structure_section = sec as Control
		# Hide the redundant legacy Type: dropdown row inside the direct content.
		var type_opt = dock.get("structure_type_option")
		if type_opt is Control and is_instance_valid(type_opt):
			var type_row := (type_opt as Control).get_parent() as Control
			if type_row:
				type_row.visible = false
		_style_preset_buttons(dock)
	return _hosted_structure_content


func _style_preset_buttons(dock: Object) -> void:
	if dock == null:
		return
	var save_btn := dock.get("structure_preset_save_btn") as Button
	if save_btn and is_instance_valid(save_btn):
		save_btn.custom_minimum_size = Vector2(26, 26)
		var save_ic := HFEditorTheme.find_editor_icon(_base_control, self, ["Save", "Filesystem", "ActionCopy"])
		if save_ic:
			save_btn.icon = save_ic
			save_btn.text = ""
		else:
			save_btn.text = "💾"
		save_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		HFEditorTheme.style_hud_button(save_btn, _base_control, self, "normal")
	var del_btn := dock.get("structure_preset_delete_btn") as Button
	if del_btn and is_instance_valid(del_btn):
		del_btn.custom_minimum_size = Vector2(26, 26)
		var del_ic := HFEditorTheme.find_editor_icon(_base_control, self, ["Remove", "Clear", "Close"])
		if del_ic:
			del_btn.icon = del_ic
			del_btn.text = ""
		else:
			del_btn.text = "✕"
		del_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		HFEditorTheme.style_hud_button(del_btn, _base_control, self, "danger")


func set_collapsed(collapsed: bool) -> void:
	visible = true
	if collapsed and _popup_backdrop and _popup_backdrop.visible:
		close_build_popover()
	if collapsed and _struct_popup and _struct_popup.visible:
		close_structure_popover()


func close_structure_popover() -> void:
	var dock = _plugin.get("dock") if _plugin else null
	if dock:
		dock._structure_placing = false
	if _struct_popup and is_instance_valid(_struct_popup):
		_struct_popup.visible = false
	if dock:
		var handler := load("res://addons/hammerforge/dock_brush_handler.gd")
		if handler and handler.has_method("refresh_structure_preview"):
			handler.refresh_structure_preview(dock)
	_apply_visual_states(_last_state)


func _attach_overlay_resize_handles(popup: PanelContainer, is_struct: bool) -> Control:
	var overlay := Control.new()
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.custom_minimum_size = Vector2.ZERO
	popup.add_child(overlay)

	var right_h := Control.new()
	right_h.mouse_filter = Control.MOUSE_FILTER_STOP
	right_h.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	right_h.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	right_h.offset_left = -6.0
	right_h.offset_right = 0.0
	right_h.offset_top = 10.0
	right_h.offset_bottom = -14.0
	right_h.gui_input.connect(_on_popover_resize_gui_input.bind(is_struct, "right"))
	overlay.add_child(right_h)

	var bottom_h := Control.new()
	bottom_h.mouse_filter = Control.MOUSE_FILTER_STOP
	bottom_h.mouse_default_cursor_shape = Control.CURSOR_VSIZE
	bottom_h.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom_h.offset_left = 10.0
	bottom_h.offset_right = -14.0
	bottom_h.offset_top = -6.0
	bottom_h.offset_bottom = 0.0
	bottom_h.gui_input.connect(_on_popover_resize_gui_input.bind(is_struct, "bottom"))
	overlay.add_child(bottom_h)

	var corner_h := Control.new()
	corner_h.mouse_filter = Control.MOUSE_FILTER_STOP
	corner_h.mouse_default_cursor_shape = Control.CURSOR_FDIAGSIZE
	corner_h.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	corner_h.offset_left = -14.0
	corner_h.offset_right = 0.0
	corner_h.offset_top = -14.0
	corner_h.offset_bottom = 0.0
	corner_h.gui_input.connect(_on_popover_resize_gui_input.bind(is_struct, "corner"))
	overlay.add_child(corner_h)

	var bar_h := ColorRect.new()
	bar_h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_h.visible = false
	bar_h.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	bar_h.offset_left = -11.0
	bar_h.offset_right = -4.0
	bar_h.offset_top = -6.0
	bar_h.offset_bottom = -4.0
	corner_h.add_child(bar_h)

	var bar_v := ColorRect.new()
	bar_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar_v.visible = false
	bar_v.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	bar_v.offset_left = -6.0
	bar_v.offset_right = -4.0
	bar_v.offset_top = -11.0
	bar_v.offset_bottom = -4.0
	corner_h.add_child(bar_v)

	var bars: Array[ColorRect] = [bar_h, bar_v]
	if is_struct:
		_struct_corner_bars = bars
	else:
		_build_corner_bars = bars

	corner_h.mouse_entered.connect(func(): _set_corner_bars_visible(is_struct, true))
	corner_h.mouse_exited.connect(func():
		var active_r := _struct_resizing if is_struct else _build_resizing
		if not active_r:
			_set_corner_bars_visible(is_struct, false)
	)
	return corner_h


func _set_corner_bars_visible(is_struct: bool, vis: bool) -> void:
	var bars := _struct_corner_bars if is_struct else _build_corner_bars
	var accent_c := HFEditorTheme.get_editor_color(_base_control, self, "accent_color", Color(0.24, 0.52, 0.94))
	for b in bars:
		if b and is_instance_valid(b):
			b.color = Color(accent_c.r, accent_c.g, accent_c.b, 0.85)
			b.visible = vis


func _compute_docked_popover_pos(host_size: Vector2, pop_size: Vector2) -> Vector2:
	var gap := DOCK_SNAP_GAP * _hud_scale
	var dock_x := clampf(position.x + size.x + gap, 10.0, maxf(10.0, host_size.x - pop_size.x - 10.0))
	var rail_center_y := position.y + size.y * 0.5
	var dock_y := clampf(rail_center_y - pop_size.y * 0.5, 10.0, maxf(10.0, host_size.y - pop_size.y - 10.0))
	return Vector2(dock_x, dock_y)


func _apply_dock_snap_move(is_struct: bool, global_mouse: Vector2, host_size: Vector2) -> void:
	var popup := _struct_popup if is_struct else _build_popup
	if popup == null or not is_instance_valid(popup):
		return
	var start_mouse := _struct_drag_start_mouse if is_struct else _build_drag_start_mouse
	var start_pos := _struct_drag_start_pos if is_struct else _build_drag_start_pos
	var docked := _struct_docked if is_struct else _build_docked
	var delta := global_mouse - start_mouse
	var dock_pos := _compute_docked_popover_pos(host_size, popup.size)
	var detach_px := DOCK_DETACH_THRESHOLD * _hud_scale
	var reattach_px := DOCK_REATTACH_THRESHOLD * _hud_scale

	if docked:
		if delta.length() < detach_px:
			popup.position = dock_pos
			return
		docked = false
		var nx := clampf(start_pos.x + delta.x, 6.0, maxf(6.0, host_size.x - popup.size.x - 6.0))
		var ny := clampf(start_pos.y + delta.y, 6.0, maxf(6.0, host_size.y - popup.size.y - 6.0))
		popup.position = Vector2(nx, ny)
		if is_struct:
			_struct_docked = false
			_struct_user_moved = true
		else:
			_build_docked = false
			_build_user_moved = true
		return

	var cx := clampf(start_pos.x + delta.x, 6.0, maxf(6.0, host_size.x - popup.size.x - 6.0))
	var cy := clampf(start_pos.y + delta.y, 6.0, maxf(6.0, host_size.y - popup.size.y - 6.0))
	var near_x := absf(cx - dock_pos.x) <= reattach_px
	var near_y := (cy + popup.size.y >= position.y - 24.0) and (cy <= position.y + size.y + 24.0)
	if near_x and near_y:
		popup.position = dock_pos
		if is_struct:
			_struct_docked = true
			_struct_user_moved = false
		else:
			_build_docked = true
			_build_user_moved = false
	else:
		popup.position = Vector2(cx, cy)


func _on_struct_header_gui_input(event: InputEvent) -> void:
	_on_popover_header_gui_input(event, true)


func _on_popover_header_gui_input(event: InputEvent, is_struct: bool) -> void:
	var popup := _struct_popup if is_struct else _build_popup
	var header := _struct_header if is_struct else _build_header
	if popup == null or not is_instance_valid(popup) or header == null:
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			if is_struct:
				_struct_dragging = true
				_struct_drag_start_mouse = get_global_mouse_position()
				_struct_drag_start_pos = popup.position
			else:
				_build_dragging = true
				_build_drag_start_mouse = get_global_mouse_position()
				_build_drag_start_pos = popup.position
			header.accept_event()
		else:
			if is_struct:
				_struct_dragging = false
			else:
				_build_dragging = false
	elif event is InputEventMouseMotion and (_struct_dragging if is_struct else _build_dragging):
		var host := get_parent() if is_struct else (_popup_backdrop.get_parent() if _popup_backdrop else get_parent())
		var host_size := (host as Control).size if host is Control else Vector2(1280.0, 720.0)
		_apply_dock_snap_move(is_struct, get_global_mouse_position(), host_size)
		header.accept_event()


func _on_struct_resize_gui_input(event: InputEvent) -> void:
	_on_popover_resize_gui_input(event, true, "corner")


func _on_popover_resize_gui_input(event: InputEvent, is_struct: bool, mode: String) -> void:
	var popup := _struct_popup if is_struct else _build_popup
	if popup == null or not is_instance_valid(popup):
		return
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			if is_struct:
				_struct_resizing = true
				_struct_resize_mode = mode
				_struct_resize_start_mouse = get_global_mouse_position()
				_struct_resize_start_size = popup.size
			else:
				_build_resizing = true
				_build_resize_mode = mode
				_build_resize_start_mouse = get_global_mouse_position()
				_build_resize_start_size = popup.size
			_set_corner_bars_visible(is_struct, true)
			accept_event()
		else:
			if is_struct:
				_struct_resizing = false
				_struct_resize_mode = ""
			else:
				_build_resizing = false
				_build_resize_mode = ""
			_set_corner_bars_visible(is_struct, false)
	elif event is InputEventMouseMotion and (_struct_resizing if is_struct else _build_resizing):
		var host := get_parent() if is_struct else (_popup_backdrop.get_parent() if _popup_backdrop else get_parent())
		var host_size := (host as Control).size if host is Control else Vector2(1280.0, 720.0)
		var start_mouse := _struct_resize_start_mouse if is_struct else _build_resize_start_mouse
		var start_size := _struct_resize_start_size if is_struct else _build_resize_start_size
		var active_mode := _struct_resize_mode if is_struct else _build_resize_mode
		var delta := get_global_mouse_position() - start_mouse
		var min_w := roundf(250.0 * _hud_scale)
		var min_h := roundf(180.0 * _hud_scale)
		var max_w := maxf(min_w, host_size.x - popup.position.x - 8.0)
		var max_h := maxf(min_h, host_size.y - popup.position.y - 8.0)
		var nw := start_size.x
		var nh := start_size.y
		if active_mode == "right" or active_mode == "corner":
			nw = clampf(start_size.x + delta.x, min_w, max_w)
		if active_mode == "bottom" or active_mode == "corner":
			nh = clampf(start_size.y + delta.y, min_h, max_h)
		popup.size = Vector2(nw, nh)
		if is_struct:
			_struct_user_resized = true
		else:
			_build_user_resized = true
		accept_event()


func on_structure_layout_changed() -> void:
	if _struct_popup and _struct_popup.visible and not _struct_user_resized:
		call_deferred("_fit_structure_popover_size")


func _fit_structure_popover_size() -> void:
	if _struct_popup == null or not is_instance_valid(_struct_popup):
		return
	var host := get_parent()
	var host_size := (host as Control).size if host is Control else Vector2(1280.0, 720.0)
	var pop_w := _struct_popup.size.x if _struct_user_resized else roundf(312.0 * HFEditorTheme.get_editor_scale())
	var hdr_h := _struct_header.get_combined_minimum_size().y if _struct_header else 24.0
	var type_h := _struct_type_row.get_combined_minimum_size().y if _struct_type_row else 26.0
	var place_h := _struct_place_row.get_combined_minimum_size().y if _struct_place_row else 24.0
	var body_h := _struct_host.get_combined_minimum_size().y if _struct_host else 150.0
	var total_h := hdr_h + type_h + place_h + body_h + 44.0
	var max_h := maxf(240.0, host_size.y - 28.0)
	var pop_h := _struct_popup.size.y if _struct_user_resized else clampf(total_h, 190.0, max_h)
	var target_size := Vector2(pop_w, pop_h)
	if _struct_docked and not _struct_user_moved:
		_struct_popup.position = _compute_docked_popover_pos(host_size, target_size)
	_struct_popup.size = target_size


func _style_soft_button(btn: Button, active: bool = false) -> void:
	if btn == null or not is_instance_valid(btn):
		return
	var is_light := HFEditorTheme.is_light_editor(_base_control, self)
	var accent_c := HFEditorTheme.get_editor_color(_base_control, self, "accent_color", Color(0.24, 0.52, 0.94))
	var base_dark := HFEditorTheme.get_editor_color(_base_control, self, "base_color", Color(0.20, 0.22, 0.25))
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
	if active:
		n_sb.bg_color = Color(accent_c.r, accent_c.g, accent_c.b, 0.16 if is_light else 0.24)
		n_sb.border_color = accent_c
	else:
		n_sb.bg_color = Color(0.918, 0.918, 0.918) if is_light else base_dark.lightened(0.08)
		n_sb.border_color = Color(0.824, 0.824, 0.824) if is_light else base_dark.lightened(0.18)
	var h_sb := n_sb.duplicate() as StyleBoxFlat
	h_sb.bg_color = Color(0.875, 0.875, 0.875) if is_light else base_dark.lightened(0.13)
	btn.add_theme_stylebox_override("normal", n_sb)
	btn.add_theme_stylebox_override("hover", h_sb)
	btn.add_theme_stylebox_override("pressed", h_sb)
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())


func sync_structure_card_state() -> void:
	var dock = _plugin.get("dock") if _plugin else null
	if dock == null:
		return
	var handler := load("res://addons/hammerforge/dock_brush_handler.gd")
	var cur_type: String = handler.structure_type(dock) if handler else "arch"
	var editing := str(dock.get("_active_generator_id")) != ""
	var placing := bool(dock.get("_structure_placing"))
	if _struct_badge:
		_struct_badge.text = HFTranslationType.t("Edit Selected") if editing else HFTranslationType.t("New Preview")
	for tid in _struct_type_buttons:
		var tbtn: Button = _struct_type_buttons[tid]
		HFEditorTheme.style_hud_button(
			tbtn, _base_control, self, "active" if str(tid) == cur_type else "normal"
		)
		for st_name in ["normal", "hover", "pressed", "hover_pressed"]:
			var sb := tbtn.get_theme_stylebox(st_name)
			if sb is StyleBoxFlat:
				var c := (sb as StyleBoxFlat).duplicate() as StyleBoxFlat
				c.content_margin_left = 4
				c.content_margin_right = 4
				tbtn.add_theme_stylebox_override(st_name, c)
	if _struct_more_btn:
		_style_soft_button(_struct_more_btn, false)
	if _struct_place_btn:
		_struct_place_btn.set_pressed_no_signal(placing)
		_struct_place_btn.text = HFTranslationType.t("Placing...") if placing else HFTranslationType.t("Place Ghost")
		_style_soft_button(_struct_place_btn, placing)
	if _struct_rot_btn:
		_style_soft_button(_struct_rot_btn, false)
	if _struct_reset_pos_btn:
		_style_soft_button(_struct_reset_pos_btn, false)
	_style_preset_buttons(dock)
	var fields = dock.get("structure_fields")
	if fields is Dictionary:
		for ctrl in (fields as Dictionary).values():
			if ctrl is Range and not (ctrl is SpinBox):
				HFUIFactory.style_compact_spin_slider(ctrl, _base_control, self)
	if _struct_popup and _struct_popup.visible and not _struct_user_resized:
		call_deferred("_fit_structure_popover_size")


func _select_structure_type(type_id: String) -> void:
	var dock = _plugin.get("dock") if _plugin else null
	if dock == null:
		return
	var opt: OptionButton = dock.get("structure_type_option")
	if opt == null:
		return
	for i in opt.item_count:
		if str(opt.get_item_metadata(i)) == type_id:
			opt.selected = i
			if dock.has_method("_on_structure_type_changed"):
				dock._on_structure_type_changed(i)
			break
	sync_structure_card_state()


func _on_quick_structure_type_pressed(type_id: String) -> void:
	_select_structure_type(type_id)


func _on_more_structure_type_selected(id: int) -> void:
	if _struct_more_btn == null:
		return
	var popup := _struct_more_btn.get_popup()
	var idx := popup.get_item_index(id)
	if idx < 0:
		return
	var tid := str(popup.get_item_metadata(idx))
	if tid != "":
		_select_structure_type(tid)


func _on_structure_place_toggled(enabled: bool) -> void:
	var dock = _plugin.get("dock") if _plugin else null
	if dock:
		dock._structure_placing = enabled
	sync_structure_card_state()


func _on_structure_rotate_pressed() -> void:
	var dock = _plugin.get("dock") if _plugin else null
	if dock == null:
		return
	dock._structure_yaw_steps = (int(dock.get("_structure_yaw_steps")) + 1) % 4
	var handler := load("res://addons/hammerforge/dock_brush_handler.gd")
	if handler and handler.has_method("refresh_structure_preview"):
		handler.refresh_structure_preview(dock)


func _on_structure_reset_pos_pressed() -> void:
	var dock = _plugin.get("dock") if _plugin else null
	if dock == null:
		return
	dock._structure_custom_origin_set = false
	dock._structure_yaw_steps = 0
	dock._structure_placing = false
	var handler := load("res://addons/hammerforge/dock_brush_handler.gd")
	if handler:
		if str(dock.get("_active_generator_id")) == "" and handler.has_method("init_structure_origin_from_camera"):
			var cam = _plugin.get("last_3d_camera") if _plugin else null
			handler.init_structure_origin_from_camera(dock, cam)
		if handler.has_method("refresh_structure_preview"):
			handler.refresh_structure_preview(dock)
	sync_structure_card_state()


func open_structure_popover() -> void:
	if _struct_popup == null or not is_instance_valid(_struct_popup):
		return
	if _struct_popup.visible:
		close_structure_popover()
		return
	if _popup_backdrop and _popup_backdrop.visible:
		close_build_popover()
	_ensure_structure_section_hosted()
	var host := get_parent()
	if host and is_instance_valid(host):
		if _struct_popup.get_parent() != host:
			if _struct_popup.get_parent():
				_struct_popup.get_parent().remove_child(_struct_popup)
			host.add_child(_struct_popup)
		_struct_popup.move_to_front()
	var dock = _plugin.get("dock") if _plugin else null
	if dock:
		if str(dock.get("_active_generator_id")) == "" and not bool(dock.get("_structure_custom_origin_set")):
			var handler := load("res://addons/hammerforge/dock_brush_handler.gd")
			var cam = _plugin.get("last_3d_camera") if _plugin else null
			if handler and handler.has_method("init_structure_origin_from_camera") and cam != null:
				handler.init_structure_origin_from_camera(dock, cam)
	_struct_popup.visible = true
	refresh_theme_colors(_base_control)
	if dock and dock.has_method("refresh_structure_section"):
		dock.refresh_structure_section()
	sync_structure_card_state()
	_fit_structure_popover_size()
	_apply_visual_states(_last_state)


func close_build_popover() -> void:
	if _popup_backdrop and is_instance_valid(_popup_backdrop):
		_popup_backdrop.visible = false
	_apply_visual_states(_last_state)


func get_stable_center_half_height() -> float:
	return roundf(168.0 * _hud_scale)


func _fit_build_popover_size() -> void:
	if _build_popup == null or not is_instance_valid(_build_popup):
		return
	var host := _popup_backdrop.get_parent() if (_popup_backdrop and is_instance_valid(_popup_backdrop)) else get_parent()
	var host_size := (host as Control).size if host is Control else Vector2(1280.0, 720.0)
	var pop_w := _build_popup.size.x if _build_user_resized else roundf(308.0 * _hud_scale)
	var max_h := maxf(240.0, host_size.y - 24.0)
	var hdr_h := _build_header.get_combined_minimum_size().y if _build_header else 24.0
	var body_h := 0.0
	if _content and is_instance_valid(_content):
		var inner_vbox := _content.get_node_or_null("BrushMargin/BrushVBox") as Control
		if inner_vbox and is_instance_valid(inner_vbox):
			body_h = inner_vbox.get_combined_minimum_size().y
		else:
			body_h = _content.get_combined_minimum_size().y
	if body_h <= 1.0 and _popup_host and is_instance_valid(_popup_host):
		body_h = _popup_host.get_combined_minimum_size().y
	var min_h := minf(roundf(180.0 * _hud_scale), max_h)
	var total_h := hdr_h + body_h + roundf(32.0 * _hud_scale)
	var pop_h := _build_popup.size.y if _build_user_resized else clampf(total_h, min_h, max_h)
	var target_size := Vector2(pop_w, pop_h)
	if _build_docked and not _build_user_moved:
		_build_popup.position = _compute_docked_popover_pos(host_size, target_size)
	else:
		_build_popup.position = Vector2(
			clampf(_build_popup.position.x, 10.0, maxf(10.0, host_size.x - target_size.x - 10.0)),
			clampf(_build_popup.position.y, 10.0, maxf(10.0, host_size.y - target_size.y - 10.0))
		)
	_build_popup.size = target_size


func open_build_popover() -> void:
	if _popup_backdrop == null or not is_instance_valid(_popup_backdrop) or _build_popup == null:
		return
	if _popup_backdrop.visible:
		close_build_popover()
		return
	if _struct_popup and _struct_popup.visible:
		close_structure_popover()
	var dock = _plugin.get("dock") if _plugin else null
	if dock and dock.has_method("sync_build_mode_visibility"):
		dock.sync_build_mode_visibility(true)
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
	_fit_build_popover_size()
	_popup_backdrop.visible = true
	call_deferred("_fit_build_popover_size")
	_apply_visual_states(_last_state)


func refresh_theme_colors(base_control: Control = null) -> void:
	if base_control:
		_base_control = base_control
	var sb := HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 9, 0.94)
	add_theme_stylebox_override("panel", sb)
	if _build_popup:
		if _base_control and _base_control.theme:
			_build_popup.theme = _base_control.theme
		var pop_sb := HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 10, 0.94)
		_build_popup.add_theme_stylebox_override("panel", pop_sb)
		HFUIFactory.apply_slim_inspector_button_theme(_build_popup, _base_control)
	if _struct_popup:
		if _base_control and _base_control.theme:
			_struct_popup.theme = _base_control.theme
		var spop_sb := HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 10, 0.94)
		_struct_popup.add_theme_stylebox_override("panel", spop_sb)
		HFUIFactory.apply_slim_inspector_button_theme(_struct_popup, _base_control)
	if _struct_seg_tray:
		_struct_seg_tray.add_theme_stylebox_override(
			"panel", HFEditorTheme.make_hud_segmented_tray_stylebox(_base_control, self)
		)
	if _struct_badge_panel:
		var badge_sb := HFEditorTheme.make_hud_segmented_tray_stylebox(_base_control, self)
		badge_sb.content_margin_left = 6
		badge_sb.content_margin_right = 6
		badge_sb.content_margin_top = 1
		badge_sb.content_margin_bottom = 1
		_struct_badge_panel.add_theme_stylebox_override("panel", badge_sb)
	if _struct_close_btn:
		HFEditorTheme.style_hud_button(_struct_close_btn, _base_control, self, "close")
	if _build_close_btn:
		HFEditorTheme.style_hud_button(_build_close_btn, _base_control, self, "close")
	sync_structure_card_state()
	_sync_build_popover_theme()
	_refresh_button_icons()
	_apply_visual_states(_last_state)


func _sync_build_popover_theme() -> void:
	var dock = _plugin.get("dock") if _plugin else null
	if dock == null:
		return
	var btn_add := dock.get("mode_add") as Button
	if btn_add and is_instance_valid(btn_add):
		HFEditorTheme.style_hud_button(
			btn_add, _base_control, self, "active" if btn_add.button_pressed else "normal"
		)
	var btn_sub := dock.get("mode_subtract") as Button
	if btn_sub and is_instance_valid(btn_sub):
		HFEditorTheme.style_hud_button(
			btn_sub, _base_control, self, "active" if btn_sub.button_pressed else "normal"
		)
	var adv_sec = dock.get("_advanced_build_section")
	if adv_sec and is_instance_valid(adv_sec):
		if adv_sec.has_method("set_sub_section"):
			adv_sec.set_sub_section(true)
		_connect_build_section_refit(adv_sec)
	var bevel_sec = dock.get("_bevel_section")
	if bevel_sec and is_instance_valid(bevel_sec):
		if bevel_sec.has_method("set_sub_section"):
			bevel_sec.set_sub_section(true)
		_connect_build_section_refit(bevel_sec)
	var all_secs = dock.get("_all_sections")
	if all_secs is Dictionary:
		var presets_sec = (all_secs as Dictionary).get("Presets")
		if presets_sec and is_instance_valid(presets_sec):
			if presets_sec.has_method("set_sub_section"):
				presets_sec.set_sub_section(true)
			_connect_build_section_refit(presets_sec)


func _connect_build_section_refit(sec: Object) -> void:
	if sec == null or not sec.has_signal("toggled"):
		return
	var cb := func(_expanded: bool): call_deferred("_fit_build_popover_size")
	if not sec.has_meta("hf_build_refit_bound"):
		sec.set_meta("hf_build_refit_bound", true)
		sec.connect("toggled", cb)


func sync_state(state: Dictionary) -> void:
	_last_state = state.duplicate()
	_apply_visual_states(_last_state)


func _build_mode_buttons() -> void:
	var specs := [
		{"id": "draw", "icons": ["Edit", "ToolEdit"], "tip": "Draw (B)", "fallback": "B"},
		{"id": "select", "icons": ["ToolSelect", "Select"], "tip": "Select (V)", "fallback": "V"},
		{"id": "blend_paint", "icons": [], "svg_key": "BLEND_PAINT", "tip": "Blend Paint (T)", "fallback": "T"},
		{"id": "cut", "icons": [], "svg_key": "CUT", "tip": "Cut / Knife (C)", "fallback": "C"},
	]
	for spec in specs:
		var btn := _make_rail_slot(
			spec["icons"], spec["tip"], spec["fallback"], str(spec.get("svg_key", ""))
		)
		btn.pressed.connect(_on_mode_pressed.bind(spec["id"]))
		_vbox.add_child(btn)
		_mode_buttons[spec["id"]] = btn


func _build_submode_buttons() -> void:
	for spec in SELECT_SUBMODES:
		var btn := _make_rail_slot([], spec["tip"], spec["fallback"], str(spec["key"]))
		btn.pressed.connect(_on_mode_pressed.bind(spec["id"]))
		_submodes_box.add_child(btn)
		_submode_buttons[spec["id"]] = btn


func _build_shape_buttons() -> void:
	for spec in QUICK_SHAPES:
		var btn := _make_rail_slot([], spec["label"], spec["fallback"], str(spec["key"]))
		btn.pressed.connect(_on_shape_pressed.bind(int(spec["value"])))
		_shapes_box.add_child(btn)
		_shape_buttons[int(spec["value"])] = btn


static func get_knife_icon() -> Texture2D:
	return _make_flat_shape_icon("CUT")


static func _make_flat_shape_icon(shape_key: String, scale_override: float = -1.0) -> Texture2D:
	var scale := scale_override if scale_override > 0.0 else (EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0)
	scale = clampf(scale, 0.5, 4.0)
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


func _make_rail_slot(
	icon_names: Array, tip: String, fallback: String, svg_key: String = ""
) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = BTN_SIZE
	btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	btn.flat = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.tooltip_text = HFTranslationType.t(tip)
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.expand_icon = false
	btn.add_theme_constant_override("icon_max_width", ICON_MAX_WIDTH)
	btn.set_meta("hf_icon_names", icon_names)
	btn.set_meta("hf_fallback_text", fallback)
	if svg_key != "":
		btn.set_meta("hf_svg_key", svg_key)
		var sicon := _make_flat_shape_icon(svg_key, _hud_scale)
		if sicon:
			btn.icon = sicon
			btn.text = ""
			return btn
	var icon := HFEditorTheme.find_editor_icon(_base_control, self, icon_names) if not icon_names.is_empty() else null
	btn.icon = icon
	btn.text = "" if icon else fallback
	return btn


func _make_rail_divider() -> Control:
	var wrap := MarginContainer.new()
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_theme_constant_override("margin_left", 4)
	wrap.add_theme_constant_override("margin_right", 4)
	wrap.add_theme_constant_override("margin_top", 3)
	wrap.add_theme_constant_override("margin_bottom", 3)
	var line := ColorRect.new()
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	line.custom_minimum_size = Vector2(0, 1)
	line.color = Color(1.0, 1.0, 1.0, 0.14)
	wrap.add_child(line)
	_dividers.append(wrap)
	return wrap


func _make_icon_button(icon_names: Array, tip: String, fallback: String) -> Button:
	return _make_rail_slot(icon_names, tip, fallback, "")


func apply_hud_scale(scale: float) -> void:
	var s := clampf(scale, 0.5, 3.0)
	if absf(s - _hud_scale) <= 0.005:
		return
	_hud_scale = s
	if _margin:
		var m := maxi(3, roundi(5.0 * s))
		_margin.add_theme_constant_override("margin_left", m)
		_margin.add_theme_constant_override("margin_right", m)
		_margin.add_theme_constant_override("margin_top", m)
		_margin.add_theme_constant_override("margin_bottom", m)
	var sep := maxi(2, roundi(4.0 * s))
	if _vbox:
		_vbox.add_theme_constant_override("separation", sep)
	if _shapes_box:
		_shapes_box.add_theme_constant_override("separation", sep)
	if _submodes_box:
		_submodes_box.add_theme_constant_override("separation", sep)
	var div_v := maxi(2, roundi(3.0 * s))
	var div_h := maxi(3, roundi(4.0 * s))
	for d in _dividers:
		if d and is_instance_valid(d):
			d.add_theme_constant_override("margin_top", div_v)
			d.add_theme_constant_override("margin_bottom", div_v)
			d.add_theme_constant_override("margin_left", div_h)
			d.add_theme_constant_override("margin_right", div_h)
	var bsize := Vector2(roundi(32.0 * s), roundi(32.0 * s))
	var icon_max := roundi(ICON_MAX_WIDTH * s)
	var all_btns: Array = []
	all_btns.append_array(_mode_buttons.values())
	all_btns.append_array(_shape_buttons.values())
	all_btns.append_array(_submode_buttons.values())
	if _struct_btn:
		all_btns.append(_struct_btn)
	if _more_btn:
		all_btns.append(_more_btn)
	for b in all_btns:
		var btn := b as Button
		if btn == null:
			continue
		btn.custom_minimum_size = bsize
		btn.add_theme_constant_override("icon_max_width", icon_max)
	_refresh_button_icons()
	update_minimum_size()


func _refresh_button_icons() -> void:
	for btn in _mode_buttons.values():
		var svg_key := str(btn.get_meta("hf_svg_key", ""))
		if svg_key != "":
			var sicon := _make_flat_shape_icon(svg_key, _hud_scale)
			if sicon:
				btn.icon = sicon
				btn.text = ""
		else:
			_refresh_single_icon(btn)
	for spec in QUICK_SHAPES:
		var sbtn: Button = _shape_buttons.get(int(spec["value"]))
		if sbtn:
			var icon := _make_flat_shape_icon(str(spec["key"]), _hud_scale)
			if icon:
				sbtn.icon = icon
				sbtn.text = ""
	for spec in SELECT_SUBMODES:
		var smbtn: Button = _submode_buttons.get(str(spec["id"]))
		if smbtn:
			var icon := _make_flat_shape_icon(str(spec["key"]), _hud_scale)
			if icon:
				smbtn.icon = icon
				smbtn.text = ""
	if _struct_btn:
		var st_icon := _make_flat_shape_icon("STRUCTURES", _hud_scale)
		if st_icon:
			_struct_btn.icon = st_icon
			_struct_btn.text = ""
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
	var cut_on := bool(state.get("cut_mode", false))

	var is_draw := (not vtx_on and not face_on and not blend_on and not cut_on and tool_id == 0)
	var active_main := "cut" if cut_on else ("blend_paint" if blend_on else ("draw" if is_draw else "select"))
	var active_sub := ""
	if not blend_on and not cut_on:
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
	var show_sub_section := is_draw or (not blend_on and not cut_on)
	if _shapes_sep and _shapes_sep.visible != show_sub_section:
		_shapes_sep.visible = show_sub_section
		changed_vis = true
	if _shapes_box and _shapes_box.visible != is_draw:
		_shapes_box.visible = is_draw
		changed_vis = true
	var show_submodes := (not is_draw) and (not blend_on) and (not cut_on)
	if _submodes_box and _submodes_box.visible != show_submodes:
		_submodes_box.visible = show_submodes
		changed_vis = true

	var cur_shape := int(dock.active_shape) if dock and "active_shape" in dock else 0
	for shape_val in _shape_buttons:
		var sbtn: Button = _shape_buttons[shape_val]
		HFEditorTheme.style_hud_button(
			sbtn, _base_control, self, "active" if int(shape_val) == cur_shape else "normal"
		)

	if _struct_btn:
		var spop_open := _struct_popup != null and _struct_popup.visible
		HFEditorTheme.style_hud_button(
			_struct_btn, _base_control, self, "active" if spop_open else "normal"
		)

	if _more_btn:
		var pop_open := _popup_backdrop != null and _popup_backdrop.visible
		HFEditorTheme.style_hud_button(
			_more_btn, _base_control, self, "active" if pop_open else "normal"
		)
		if pop_open:
			_sync_build_popover_theme()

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
		"cut":
			if _plugin.has_method("toggle_cut_mode"):
				_plugin.toggle_cut_mode(root)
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
