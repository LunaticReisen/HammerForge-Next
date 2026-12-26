@tool
extends PanelContainer
## Unified translucent bottom floating island over the 3D viewport.
## Absorbs all 7 contextual modes (Draw, Drag, Brush Select, Face Select,
## Vertex Edit, Paint, Entity) using native Godot EditorTheme tokens.

const HFShapeIconsType = preload("res://addons/hammerforge/ui/hf_shape_icons.gd")
const HFAccessibility = preload("res://addons/hammerforge/hf_accessibility.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")

const FAVORITE_SLOTS := 9
const REASON_BAKING := "Wait for the bake to finish"
const REASON_NOTHING_DRAWN := "Draw a brush first"
const KNIFE_ICON_SVG_BODY := '<path fill="#ffffff" fill-rule="evenodd" d="M11.8 1.6l2.6 2.6c.4.4.4 1.1 0 1.5l-5.3 5.3-4.1-4.1 5.3-5.3c.4-.4 1.1-.4 1.5 0zM9.2 5.4l1.4 1.4-2.1 2.1-1.4-1.4 2.1-2.1z"/><polygon points="4.6,7.3 8.7,11.4 5.2,13.6 1.5,14.5 2.4,10.8" fill="#ffffff" fill-opacity="0.92"/>'

static var _cached_keymap_script: Script = null
static var _cached_user_prefs_script: Script = null
static var _knife_icon_cache: Dictionary = {}


static func _keymap_script() -> Script:
	if _cached_keymap_script == null:
		_cached_keymap_script = load("res://addons/hammerforge/hf_keymap.gd")
	return _cached_keymap_script


static func _user_prefs_script() -> Script:
	if _cached_user_prefs_script == null:
		_cached_user_prefs_script = load("res://addons/hammerforge/hf_user_prefs.gd")
	return _cached_user_prefs_script


static func _get_knife_icon() -> Texture2D:
	var scale := EditorInterface.get_editor_scale() if Engine.is_editor_hint() else 1.0
	var cache_key := "%.2f" % scale
	if _knife_icon_cache.has(cache_key):
		return _knife_icon_cache[cache_key] as Texture2D
	var svg := (
		'<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">'
		+ KNIFE_ICON_SVG_BODY
		+ '</svg>'
	)
	var img := Image.new()
	if img.load_svg_from_string(svg, scale) != OK:
		return null
	var tex := ImageTexture.create_from_image(img)
	_knife_icon_cache[cache_key] = tex
	return tex

signal action_requested(action: String, args: Array)
signal operation_toggle_requested
signal material_quick_apply(index: int)
signal transform_preview_requested(kind: String, args: Array)
signal layout_changed

enum Context {
	NONE,
	BRUSH_SELECTED,
	FACE_SELECTED,
	ENTITY_SELECTED,
	DRAW_IDLE,
	DRAGGING,
	VERTEX_EDIT,
	PAINT,
	BLEND_PAINT,
	CUT,
	OBJECT_STAMP,
	INSET,
	ARRAY_MODAL,
}

var _context := Context.NONE
var _base_control: Control = null
var _layout: VBoxContainer
var _island: PanelContainer
var _content: HBoxContainer
var _mode_chip: Button
var _mode_sep: VSeparator
var _auto_hint_bar: PanelContainer
var _auto_hint_label: Label
var _auto_hint_btn: Button
var _auto_hint_tween: Tween
var _auto_hint_action := ""
var _sections: Dictionary = {}  # Context -> HBoxContainer
var _favorites_strip: HBoxContainer
var _material_thumbs: Array[Button] = []
var _favorite_materials: Array = []
var _keymap = null
var _user_prefs = null
var _popover_cb: Callable = Callable()
var _last_state: Dictionary = {}
var _grid_text := "0.5 · Y 0"
var _merge_menu_actions: Array = []
var _align_basis := "bounds"
var _flatten_target := "avg"
var _knife_live_angle := -1.0

var _menu_backdrop: Control = null
var _menu_panel: PanelContainer = null
var _menu_vbox: VBoxContainer = null
var _menu_mode := ""
var _bool_actions: Array[String] = []
var _volume_actions: Array[String] = []
var _more_entries: Array = []  # Array of {action, toggle, checked}
var _uv_subbar: PanelContainer = null
var _uv_subbar_row: HBoxContainer = null
var _face_uv_toggle_btn: Button = null
var _tex_gizmo_btn: Button = null
var _blend_slider_dragging := false
var _blend_pop_param := ""
var _blend_pop_slider: HSlider = null
var _blend_pop_val_lbl: Label = null
var _blend_pop_anchor: Button = null
var _blend_syncing := false
var _blend_ch_swatches: Array[TextureRect] = []
var _blend_ch_dots: Array[Control] = []
var _blend_inline_icons: Array[TextureRect] = []
var _compact_density := false
var _hud_scale := 1.0
const BLEND_CH_COLORS: Array[Color] = [
	Color(0.61, 0.64, 0.69, 1.0),  # Base
	Color(0.94, 0.27, 0.27, 1.0),  # R
	Color(0.13, 0.77, 0.37, 1.0),  # G
	Color(0.23, 0.51, 0.96, 1.0),  # B
]
var _last_viewport_width := 0.0
var _last_nonzero_snap := 0.5
var _snap_popover_anchor: Button = null
var _snap_popover_syncing := false
var _snap_slider_dragging := false
var _snap_val_lbl: Label = null
var _snap_master: CheckButton = null
var _snap_slider: HSlider = null
var _snap_preset_buttons: Array[Button] = []
var _island_margin: MarginContainer = null
const DEFAULT_SNAP_SLIDER_STEP := 0.05
const DEFAULT_SNAP_PRESETS: Array[float] = [0.125, 0.25, 0.5, 1.0, 2.0]


func _init() -> void:
	name = "HFBottomContextIsland"
	mouse_filter = Control.MOUSE_FILTER_STOP
	# Keep outer PanelContainer transparent; _island draws the frosted surface
	# so _auto_hint_bar can float cleanly above it without inflating one box.
	var empty := StyleBoxEmpty.new()
	add_theme_stylebox_override("panel", empty)

	_layout = VBoxContainer.new()
	_layout.add_theme_constant_override("separation", 6)
	add_child(_layout)

	_build_auto_hint_bar()
	_build_uv_subbar()

	_island = PanelContainer.new()
	_island.mouse_filter = Control.MOUSE_FILTER_STOP
	_island.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_island.gui_input.connect(func(ev: InputEvent): _consume_wheel_event(_island, ev))
	_layout.add_child(_island)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 6)
	margin.add_theme_constant_override("margin_right", 6)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 4)
	_island_margin = margin
	_island.add_child(margin)

	_content = HBoxContainer.new()
	_content.add_theme_constant_override("separation", 4)
	_content.custom_minimum_size.y = 28
	margin.add_child(_content)

	_mode_chip = Button.new()
	_mode_chip.flat = true
	_mode_chip.focus_mode = Control.FOCUS_NONE
	_mode_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mode_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_content.add_child(_mode_chip)

	_mode_sep = VSeparator.new()
	_mode_sep.custom_minimum_size.y = 18
	_mode_sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_content.add_child(_mode_sep)

	_build_favorites_strip()
	_build_brush_section()
	_build_face_section()
	_build_entity_section()
	_build_draw_section()
	_build_drag_section()
	_build_vertex_section()
	_build_paint_section()
	_build_blend_paint_section()
	_build_cut_section()
	_build_stamp_section()
	_build_inset_section()
	_build_array_modal_section()
	_build_popups()

	visible = false
	refresh_theme_colors()


func _build_popups() -> void:
	_menu_backdrop = Control.new()
	_menu_backdrop.name = "HFContextMenuBackdrop"
	_menu_backdrop.visible = false
	_menu_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu_backdrop.focus_mode = Control.FOCUS_NONE
	_menu_backdrop.gui_input.connect(_on_menu_backdrop_gui_input)

	_menu_panel = PanelContainer.new()
	_menu_panel.name = "HFContextMenuPanel"
	_menu_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_menu_panel.gui_input.connect(func(ev: InputEvent): _consume_wheel_event(_menu_panel, ev))
	_menu_backdrop.add_child(_menu_panel)

	var menu_margin := MarginContainer.new()
	menu_margin.add_theme_constant_override("margin_left", 4)
	menu_margin.add_theme_constant_override("margin_right", 4)
	menu_margin.add_theme_constant_override("margin_top", 4)
	menu_margin.add_theme_constant_override("margin_bottom", 4)
	_menu_panel.add_child(menu_margin)

	_menu_vbox = VBoxContainer.new()
	_menu_vbox.add_theme_constant_override("separation", 1)
	menu_margin.add_child(_menu_vbox)
	add_child(_menu_backdrop)


func _exit_tree() -> void:
	if _menu_backdrop and is_instance_valid(_menu_backdrop) and _menu_backdrop.get_parent() != self:
		_menu_backdrop.queue_free()


func _unhandled_input(event: InputEvent) -> void:
	if _menu_backdrop and _menu_backdrop.visible and event is InputEventKey:
		var kev := event as InputEventKey
		if kev.pressed and not kev.echo and kev.keycode == KEY_ESCAPE:
			_close_overlay_menu()
			get_viewport().set_input_as_handled()


func _on_menu_backdrop_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		if _menu_panel and is_instance_valid(_menu_panel):
			var local_pos := (event as InputEventMouseButton).position
			if not _menu_panel.get_rect().has_point(local_pos):
				_close_overlay_menu()
				_menu_backdrop.accept_event()


func close_overlay_menu() -> void:
	_close_overlay_menu()


func is_merge_menu_open() -> bool:
	return _menu_backdrop != null and is_instance_valid(_menu_backdrop) and _menu_backdrop.visible and _menu_mode == "merge"


func trigger_merge_menu_index(idx: int) -> bool:
	if not is_merge_menu_open() or idx < 0 or idx >= _merge_menu_actions.size():
		return false
	var mode := str(_merge_menu_actions[idx])
	_close_overlay_menu()
	action_requested.emit("vertex_merge_mode", [mode])
	return true


func open_merge_menu(is_edge: bool, edge_count: int = 0, _vert_count: int = 0, anchor: Button = null) -> void:
	if _menu_backdrop == null or _menu_vbox == null:
		return
	if is_merge_menu_open():
		_close_overlay_menu()
		return
	_clear_menu_items()
	_merge_menu_actions.clear()
	_menu_mode = "merge"
	var use_edge_pair := is_edge and edge_count == 2
	var title := Label.new()
	title.text = HFTranslationType.t("Merge Edges (M)" if use_edge_pair else "Merge Vertices (M)")
	title.add_theme_font_size_override("font_size", HFEditorTheme.HUD_FONT_SIZE)
	_menu_vbox.add_child(title)
	_menu_vbox.add_child(HSeparator.new())
	var items: Array = (
		[
			["1", "To Last Edge", "last"],
			["2", "To First Edge (Ctrl+X)", "first"],
			["3", "To Center Line", "center"],
			["4", "Collapse to One Point", "collapse"],
		]
		if use_edge_pair
		else [
			["1", "At Center", "center"],
			["2", "At First (Ctrl+X)", "first"],
			["3", "At Last", "last"],
		]
	)
	for idx in range(items.size()):
		var row := Button.new()
		row.text = "%s   %s" % [items[idx][0], HFTranslationType.t(items[idx][1])]
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		HFEditorTheme.style_hud_button(row, _base_control, self, "normal")
		row.pressed.connect(func():
			trigger_merge_menu_index(idx)
		)
		_menu_vbox.add_child(row)
		_merge_menu_actions.append(items[idx][2])
	var target_anchor := anchor
	if target_anchor == null:
		var vsec = _sections.get(Context.VERTEX_EDIT)
		if vsec:
			target_anchor = vsec.get_node_or_null("VtxMergeBtn") as Button
	if target_anchor != null:
		_popup_above_button(target_anchor)
	else:
		_popup_above_button(_mode_chip)


func _close_overlay_menu() -> void:
	if _menu_backdrop and is_instance_valid(_menu_backdrop):
		_menu_backdrop.visible = false
	_menu_mode = ""
	_merge_menu_actions.clear()
	_snap_slider_dragging = false
	_snap_val_lbl = null
	_snap_master = null
	_snap_slider = null
	_snap_preset_buttons.clear()
	_blend_pop_param = ""
	_blend_pop_slider = null
	_blend_pop_val_lbl = null
	_blend_pop_anchor = null
	_blend_slider_dragging = false
	transform_preview_requested.emit("clear", [])
	_sync_snap_buttons(
		float(_last_state.get("grid_snap_size", _last_nonzero_snap)),
		bool(_last_state.get("grid_snap_enabled", float(_last_state.get("grid_snap_size", _last_nonzero_snap)) > 0.0))
	)


func _consume_wheel_event(ctrl: Control, event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index in [
			MOUSE_BUTTON_WHEEL_UP,
			MOUSE_BUTTON_WHEEL_DOWN,
			MOUSE_BUTTON_WHEEL_LEFT,
			MOUSE_BUTTON_WHEEL_RIGHT,
		]:
			if ctrl and is_instance_valid(ctrl):
				ctrl.accept_event()
			var vp := get_viewport()
			if vp:
				vp.set_input_as_handled()
			return true
	return false


func is_point_over_interactive_ui(viewport_pos: Vector2) -> bool:
	if visible and _island and is_instance_valid(_island) and _island.get_global_rect().has_point(viewport_pos):
		return true
	if visible and _uv_subbar and is_instance_valid(_uv_subbar) and _uv_subbar.visible and _uv_subbar.get_global_rect().has_point(viewport_pos):
		return true
	if visible and get_rect().has_point(viewport_pos):
		return true
	if _menu_backdrop and is_instance_valid(_menu_backdrop) and _menu_backdrop.visible:
		if _menu_panel and is_instance_valid(_menu_panel) and _menu_panel.get_rect().has_point(viewport_pos):
			return true
	return false


func _clear_menu_items() -> void:
	if _menu_vbox == null:
		return
	for child in _menu_vbox.get_children():
		_menu_vbox.remove_child(child)
		child.queue_free()


func _append_menu_separator() -> void:
	if _menu_vbox == null or _menu_vbox.get_child_count() == 0:
		return
	var sep := HSeparator.new()
	_menu_vbox.add_child(sep)


func _append_menu_button(label: String, id: int, mode_tag: String, checked: bool = false, is_toggle: bool = false) -> void:
	if _menu_vbox == null:
		return
	var btn := Button.new()
	btn.text = label
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.add_theme_constant_override("icon_max_width", 14)
	btn.add_theme_constant_override("h_separation", 6)
	btn.custom_minimum_size = Vector2(148.0, 24.0)
	if is_toggle:
		var check_icon := HFEditorTheme.find_editor_icon(
			_base_control, self, ["GuiChecked"] if checked else ["GuiUnchecked"]
		)
		if check_icon:
			btn.icon = check_icon
		else:
			btn.text = ("[✓] " if checked else "[ ] ") + label
	HFEditorTheme.style_hud_button(btn, _base_control, self, "active" if (is_toggle and checked) else "normal")
	btn.pressed.connect(func():
		_close_overlay_menu()
		if mode_tag == "bool":
			_on_bool_menu_id(id)
		elif mode_tag == "volume":
			_on_volume_menu_id(id)
		else:
			_on_more_menu_id(id)
	)
	_menu_vbox.add_child(btn)


func _build_auto_hint_bar() -> void:
	_auto_hint_bar = PanelContainer.new()
	_auto_hint_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_auto_hint_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 3)
	margin.add_theme_constant_override("margin_bottom", 3)
	_auto_hint_bar.add_child(margin)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 8)
	margin.add_child(hbox)

	_auto_hint_label = Label.new()
	hbox.add_child(_auto_hint_label)

	_auto_hint_btn = Button.new()
	_auto_hint_btn.flat = true
	_auto_hint_btn.focus_mode = Control.FOCUS_NONE
	_auto_hint_btn.pressed.connect(_on_auto_hint_action)
	hbox.add_child(_auto_hint_btn)

	_auto_hint_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_auto_hint_bar.visible = false
	_layout.add_child(_auto_hint_bar)


func _build_favorites_strip() -> void:
	_favorites_strip = HBoxContainer.new()
	_favorites_strip.name = "FavoritesStrip"
	_favorites_strip.add_theme_constant_override("separation", 2)
	_favorites_strip.visible = false
	_content.add_child(_favorites_strip)
	for i in range(FAVORITE_SLOTS):
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(26, 28)
		btn.flat = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_on_material_thumb.bind(i))
		btn.visible = false
		_favorites_strip.add_child(btn)
		_material_thumbs.append(btn)
	_add_sep(_favorites_strip)


func _make_section(ctx: Context) -> HBoxContainer:
	var sec := HBoxContainer.new()
	sec.add_theme_constant_override("separation", 3)
	sec.visible = false
	_content.add_child(sec)
	_sections[ctx] = sec
	return sec


func _build_draw_section() -> void:
	var sec := _make_section(Context.DRAW_IDLE)

	var toggle := Button.new()
	toggle.name = "OpToggle"
	toggle.text = HFTranslationType.t("Solid")
	toggle.add_theme_constant_override("icon_max_width", 14)
	toggle.set_meta("hf_hud_icon", "brush_mode")
	toggle.set_meta("hf_tooltip_source", "Toggle Solid/Cut ({toggle_operation})")
	toggle.tooltip_text = _chords(toggle.get_meta("hf_tooltip_source"))
	_apply_button_icon(toggle)
	toggle.pressed.connect(func(): operation_toggle_requested.emit())
	sec.add_child(toggle)

	_add_sep(sec)

	var grid_btn := Button.new()
	grid_btn.name = "GridBtn"
	grid_btn.text = _grid_text + " ▾"
	grid_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	grid_btn.set_meta("hf_hud_icon", "snap_grid")
	grid_btn.tooltip_text = HFTranslationType.t("Grid Snap & Build Parameters (Wheel: cycle presets)")
	_apply_button_icon(grid_btn)
	grid_btn.pressed.connect(func():
		if _popover_cb.is_valid():
			_popover_cb.call()
	)
	grid_btn.gui_input.connect(_on_snap_button_gui_input.bind(grid_btn))
	sec.add_child(grid_btn)

	var repeat_btn := _add_hud_labeled_button(
		sec,
		"RepeatBtn",
		"reset_undo",
		"Repeat",
		"Repeat the last brush ({repeat_brush}): each click places one, Esc or right-click stops",
		"repeat_brush"
	)
	repeat_btn.disabled = true

	var draw_face_btn := Button.new()
	draw_face_btn.name = "DrawOnFaceBtn"
	var dof_lbl := HFTranslationType.t("On Face")
	draw_face_btn.text = dof_lbl
	draw_face_btn.set_meta("hf_full_text", dof_lbl)
	draw_face_btn.set_meta("hf_hide_text_compact", true)
	draw_face_btn.toggle_mode = true
	draw_face_btn.add_theme_constant_override("icon_max_width", 14)
	draw_face_btn.add_theme_constant_override("h_separation", 4)
	draw_face_btn.set_meta("hf_hud_icon", "draw_on_face")
	draw_face_btn.set_meta("hf_tooltip_source", "Draw on Face ({toggle_draw_on_face}) — build aligned to any hovered slope or wall")
	draw_face_btn.tooltip_text = _chords(draw_face_btn.get_meta("hf_tooltip_source"))
	_apply_button_icon(draw_face_btn)
	draw_face_btn.toggled.connect(func(_p: bool): action_requested.emit("toggle_draw_on_face", []))
	sec.add_child(draw_face_btn)

	_add_sides_stepper(sec, "DrawSidesBox")

	var cuts_sep := _add_sep(sec)
	cuts_sep.name = "CutsSep"
	cuts_sep.visible = false

	var cuts_badge := Button.new()
	cuts_badge.name = "CutsBadgeBtn"
	cuts_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cuts_badge.visible = false
	sec.add_child(cuts_badge)

	var apply_btn := _add_tool_button(sec, "Apply", "Apply Pending Cuts", "apply_pending_cuts", ["GuiChecked", "Play"])
	apply_btn.name = "ApplyCutsBtn"
	apply_btn.visible = false
	var commit_btn := _add_tool_button(sec, "Commit", "Commit Cuts (Apply + Bake)", "commit_cuts", ["Bake", "Save"])
	commit_btn.name = "CommitCutsBtn"
	commit_btn.visible = false
	var clear_btn := _add_tool_button(sec, "Clear", "Discard Pending Cuts", "clear_pending_cuts", ["Clear", "Remove"])
	clear_btn.name = "ClearCutsBtn"
	clear_btn.visible = false


func _build_drag_section() -> void:
	var sec := _make_section(Context.DRAGGING)

	var dim_btn := Button.new()
	dim_btn.name = "DimChip"
	dim_btn.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sec.add_child(dim_btn)

	_add_sep(sec)
	_add_tool_button(sec, "X", "Lock X axis", "axis_x").name = "AxisXBtn"
	_add_tool_button(sec, "Y", "Lock Y axis", "axis_y").name = "AxisYBtn"
	_add_tool_button(sec, "Z", "Lock Z axis", "axis_z").name = "AxisZBtn"
	var cut_through_btn := Button.new()
	cut_through_btn.name = "CutThroughBtn"
	cut_through_btn.text = HFTranslationType.t("Cut-Through")
	cut_through_btn.toggle_mode = true
	cut_through_btn.tooltip_text = HFTranslationType.t("Cut-Through (T)")
	cut_through_btn.visible = false
	cut_through_btn.pressed.connect(func(): action_requested.emit("toggle_cut_through", []))
	sec.add_child(cut_through_btn)
	_add_sides_stepper(sec, "DragSidesBox")
	_add_sep(sec)
	var cancel_btn := _add_tool_button(sec, "", "Cancel drag (Right-click)", "cancel_drag", ["Close", "Remove"], "Cancel")
	cancel_btn.name = "CancelDragBtn"


func _add_sides_stepper(parent: Control, box_name: String) -> void:
	var box := HBoxContainer.new()
	box.name = box_name
	box.add_theme_constant_override("separation", 2)
	box.visible = false
	var sep := _add_sep(box)
	sep.name = "SidesSep"
	var lbl := Label.new()
	lbl.name = "SidesPrefix"
	lbl.text = HFTranslationType.t("Sides")
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	box.add_child(lbl)
	var dec_btn := Button.new()
	dec_btn.name = "SidesDecBtn"
	dec_btn.text = "-"
	dec_btn.custom_minimum_size = Vector2(24, 24)
	dec_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dec_btn.tooltip_text = HFTranslationType.t("Decrease sides (Ctrl+Wheel)")
	dec_btn.pressed.connect(func(): action_requested.emit("step_draw_sides", [-1]))
	box.add_child(dec_btn)
	var val_lbl := Label.new()
	val_lbl.name = "SidesValLbl"
	val_lbl.text = "16"
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	val_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	val_lbl.custom_minimum_size = Vector2(22, 0)
	box.add_child(val_lbl)
	var inc_btn := Button.new()
	inc_btn.name = "SidesIncBtn"
	inc_btn.text = "+"
	inc_btn.custom_minimum_size = Vector2(24, 24)
	inc_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	inc_btn.tooltip_text = HFTranslationType.t("Increase sides (Ctrl+Wheel)")
	inc_btn.pressed.connect(func(): action_requested.emit("step_draw_sides", [1]))
	box.add_child(inc_btn)
	parent.add_child(box)


func _build_brush_section() -> void:
	var sec := _make_section(Context.BRUSH_SELECTED)

	_add_hud_labeled_button(sec, "BrushHollowBtn", "hollow", "Hollow", "Hollow ({hollow})", "hollow")

	var arr_btn := _add_hud_labeled_button(sec, "BrushArrayBtn", "array", "Array", "Duplicate Array", "quick_array")
	arr_btn.set_meta("hf_hide_text_compact", true)

	var bool_btn := Button.new()
	bool_btn.name = "BoolBtn"
	bool_btn.text = HFTranslationType.t("Bool") + " ▾"
	bool_btn.set_meta("hf_full_text", bool_btn.text)
	bool_btn.tooltip_text = HFTranslationType.t("Carve / Merge / Intersect / Hull / Clip to Face / Flip")
	bool_btn.pressed.connect(_open_bool_menu.bind(bool_btn))
	sec.add_child(bool_btn)

	var vol_btn := Button.new()
	vol_btn.name = "VolumeBtn"
	vol_btn.text = HFTranslationType.t("Volume") + " ▾"
	vol_btn.set_meta("hf_full_text", vol_btn.text)
	vol_btn.tooltip_text = HFTranslationType.t("Convert selected brushes to a Volume Brush")
	vol_btn.pressed.connect(_open_volume_menu.bind(vol_btn))
	sec.add_child(vol_btn)

	_add_sep(sec)
	var ccw_btn := _add_hud_icon_button(sec, "BrushRotCCWBtn", "rotate_ccw", "Rotate counter-clockwise ({rotate_ccw})", "rotate_ccw", "CCW")
	ccw_btn.mouse_entered.connect(func(): transform_preview_requested.emit("rotate", [1]))
	ccw_btn.mouse_exited.connect(func(): transform_preview_requested.emit("clear", []))
	var cw_btn := _add_hud_icon_button(sec, "BrushRotCWBtn", "rotate_cw", "Rotate clockwise ({rotate_cw})", "rotate_cw", "CW")
	cw_btn.mouse_entered.connect(func(): transform_preview_requested.emit("rotate", [-1]))
	cw_btn.mouse_exited.connect(func(): transform_preview_requested.emit("clear", []))

	var align_btn := Button.new()
	align_btn.name = "AlignBtn"
	align_btn.text = HFTranslationType.t("Align") + " ▾"
	align_btn.set_meta("hf_hud_icon", "align_menu")
	align_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	align_btn.add_theme_constant_override("h_separation", 4)
	align_btn.tooltip_text = HFTranslationType.t("Align & Distribute selected objects (hover for 3D preview)")
	_apply_button_icon(align_btn)
	align_btn.pressed.connect(_open_align_popover.bind(align_btn))
	sec.add_child(align_btn)

	var snap_btn := _make_snap_popover_button("BrushSnapGridBtn")
	sec.add_child(snap_btn)

	_add_sep(sec)
	var del_btn := _add_hud_icon_button(sec, "BrushDelBtn", "trash", "Delete ({delete})", "delete", "Del")
	del_btn.set_meta("hf_hud_variant", "danger")

	var more_btn := _make_more_button(sec, "Prefabs, Structures, Bake Preview & Selection")
	more_btn.name = "BrushMoreBtn"


func _build_uv_subbar() -> void:
	_uv_subbar = PanelContainer.new()
	_uv_subbar.name = "HFContextUVSubbar"
	_uv_subbar.visible = false
	_uv_subbar.mouse_filter = Control.MOUSE_FILTER_STOP
	_uv_subbar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 6)
	margin.add_theme_constant_override("margin_right", 6)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 4)
	_uv_subbar.add_child(margin)
	_uv_subbar_row = HBoxContainer.new()
	_uv_subbar_row.add_theme_constant_override("separation", 4)
	margin.add_child(_uv_subbar_row)
	_layout.add_child(_uv_subbar)


func _set_uv_subbar_open(open: bool) -> void:
	if _uv_subbar:
		_uv_subbar.visible = open
	if _face_uv_toggle_btn:
		_face_uv_toggle_btn.set_pressed_no_signal(open)
		_face_uv_toggle_btn.text = "%s %s" % [HFTranslationType.t("UV"), "▾" if open else "▴"]
	if has_meta("hf_overlay_placed_size"):
		remove_meta("hf_overlay_placed_size")
	update_minimum_size()
	call_deferred("emit_signal", "layout_changed")


func _build_face_section() -> void:
	var sec := _make_section(Context.FACE_SELECTED)

	_add_hud_labeled_button(sec, "FaceInsetBtn", "inset", "Inset", "Inset Face (Recess / Frame)", "inset_face_quick")
	_add_hud_labeled_button(sec, "FaceBridgeBtn", "bridge", "Bridge", "Bridge 2 selected faces across brushes", "bridge_faces")
	var face_knife_btn := _add_tool_button(sec, "Cut / Knife", "Knife Cut ({knife_tool})", "knife_tool", [])
	face_knife_btn.set_meta("hf_knife_icon", true)
	_apply_button_icon(face_knife_btn)
	_add_hud_labeled_button(sec, "FaceNoDrawBtn", "nodraw_eye", "NoDraw", "Mark selected faces as Hidden / NoDraw", "mark_faces_nodraw")
	_add_sep(sec)

	_face_uv_toggle_btn = Button.new()
	_face_uv_toggle_btn.name = "FaceUVToggleBtn"
	_face_uv_toggle_btn.text = "%s ▴" % HFTranslationType.t("UV")
	_face_uv_toggle_btn.toggle_mode = true
	_face_uv_toggle_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	_face_uv_toggle_btn.set_meta("hf_hud_icon", "uv_grid")
	_face_uv_toggle_btn.tooltip_text = HFTranslationType.t("UV Tools (Fit / Center / Gizmo / Pick / Paste)")
	_apply_button_icon(_face_uv_toggle_btn)
	_face_uv_toggle_btn.toggled.connect(func(pressed: bool): _set_uv_subbar_open(pressed))
	sec.add_child(_face_uv_toggle_btn)

	var outline_btn := Button.new()
	outline_btn.name = "FaceOutlineOnlyBtn"
	outline_btn.text = HFTranslationType.t("Outline")
	outline_btn.set_meta("hf_full_text", outline_btn.text)
	outline_btn.set_meta("hf_hide_text_compact", true)
	outline_btn.set_meta("hf_hud_icon", "highlight_eye")
	outline_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	outline_btn.add_theme_constant_override("h_separation", 4)
	outline_btn.toggle_mode = true
	outline_btn.focus_mode = Control.FOCUS_NONE
	outline_btn.tooltip_text = HFTranslationType.t(
		"Outline-only face highlight (hide fill to inspect UV & textures)"
	)
	_apply_button_icon(outline_btn)
	outline_btn.toggled.connect(func(pressed: bool): action_requested.emit("face_toggle_outline_only", [pressed]))
	sec.add_child(outline_btn)

	var uv_target: Control = _uv_subbar_row if _uv_subbar_row != null else sec
	_add_hud_labeled_button(uv_target, "UVFitBtn", "uv_fit", "Fit", "UV Fit", "justify_fit")
	_add_hud_labeled_button(uv_target, "UVCenterBtn", "uv_center", "Center", "UV Center", "justify_center")

	var gizmo_btn := Button.new()
	gizmo_btn.name = "TextureGizmoBtn"
	gizmo_btn.text = HFTranslationType.t("Tex Gizmo")
	gizmo_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	gizmo_btn.set_meta("hf_hud_icon", "tex_gizmo")
	_apply_button_icon(gizmo_btn)
	gizmo_btn.tooltip_text = HFTranslationType.t(
		"Texture Gizmo: drag in the viewport to slide, stretch and turn the texture"
	)
	gizmo_btn.toggle_mode = true
	gizmo_btn.toggled.connect(
		func(pressed: bool): action_requested.emit("texture_gizmo", [pressed])
	)
	_tex_gizmo_btn = gizmo_btn
	uv_target.add_child(gizmo_btn)

	_add_hud_labeled_button(uv_target, "UVWholeBtn", "brush_mode", "Whole Brush", "Apply to Whole Brush", "apply_to_brush")
	_add_hud_labeled_button(uv_target, "UVAlignBtn", "grid_align_sel", "Align", "Align Grid to Selection ({grid_align})", "grid_align")
	_add_hud_labeled_button(uv_target, "UVWorldBtn", "uv_world", "World", "Align UV to World", "uv_align_world")
	_add_hud_labeled_button(uv_target, "UVPickBtn", "eyedropper", "Pick", "Eyedropper (Shift+I)", "texture_picker")
	_add_hud_labeled_button(uv_target, "UVPasteBtn", "paste_look", "Paste Look", "Apply Picked Look", "apply_picked_look")

	_add_sep(sec)
	var more_btn := _make_more_button(sec, "UV Justify & Face Selection")
	more_btn.name = "FaceMoreBtn"


func _build_vertex_section() -> void:
	var sec := _make_section(Context.VERTEX_EDIT)

	var merge_btn := Button.new()
	merge_btn.name = "VtxMergeBtn"
	var merge_lbl := HFTranslationType.t("Merge")
	merge_btn.text = merge_lbl
	merge_btn.set_meta("hf_full_text", merge_lbl)
	merge_btn.set_meta("hf_hud_icon", "merge")
	merge_btn.set_meta("hf_submode", "both")
	merge_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	merge_btn.add_theme_constant_override("h_separation", 4)
	_apply_button_icon(merge_btn)
	merge_btn.set_meta("hf_tooltip_source", "Open Blender-style merge menu ({vertex_merge})")
	merge_btn.tooltip_text = _chords("Open Blender-style merge menu ({vertex_merge})")
	merge_btn.pressed.connect(func():
		var is_e := int(_last_state.get("vertex_sub_mode", 0)) == 1
		open_merge_menu(is_e, int(_last_state.get("edge_sel_count", 0)), int(_last_state.get("vertex_sel_count", 0)), merge_btn)
	)
	sec.add_child(merge_btn)

	var dissolve_btn := _add_hud_labeled_button(
		sec, "VtxDissolveBtn", "dissolve", "Erase Topology",
		"Erase redundant vertices/edges while keeping silhouette and faces intact ({vertex_dissolve})", "vertex_dissolve"
	)
	dissolve_btn.set_meta("hf_submode", "both")

	var split_btn := _add_hud_labeled_button(
		sec, "VtxSplitBtn", "split", "Split",
		"Insert a vertex on selected edge ({vertex_split_edge})", "vertex_split"
	)
	split_btn.set_meta("hf_submode", "edge")

	var connect_btn := _add_hud_labeled_button(
		sec, "VtxConnectBtn", "connect", "Connect",
		"Connect 2 non-adjacent vertices on the same face ({vertex_connect})", "vertex_connect"
	)
	connect_btn.set_meta("hf_submode", "vertex")

	var loop_btn := _add_hud_labeled_button(
		sec, "VtxLoopCutBtn", "loop_cut", "Loop Cut",
		"Loop Cut on edge — wheel for count ({loop_cut})", "loop_cut"
	)
	loop_btn.set_meta("hf_submode", "edge")

	var bevel_btn := _add_hud_labeled_button(
		sec, "VtxBevelBtn", "bevel", "Bevel",
		"Bevel selected vertex or edge ({bevel_edge})", "bevel_edge"
	)
	bevel_btn.set_meta("hf_submode", "both")

	_add_sep(sec)

	var auto_merge_btn := Button.new()
	auto_merge_btn.name = "VtxAutoMergeBtn"
	auto_merge_btn.text = ""
	auto_merge_btn.toggle_mode = true
	auto_merge_btn.set_meta("hf_hud_icon", "auto_merge")
	auto_merge_btn.set_meta("hf_icon_only", true)
	auto_merge_btn.set_meta("hf_fallback_text", "AM")
	auto_merge_btn.tooltip_text = HFTranslationType.t("Auto Merge coincident vertices on drag")
	_apply_button_icon(auto_merge_btn)
	auto_merge_btn.toggled.connect(func(p: bool): action_requested.emit("toggle_vertex_auto_merge", [p]))
	sec.add_child(auto_merge_btn)

	var vtx_flatten_btn := Button.new()
	vtx_flatten_btn.name = "VtxFlattenBtn"
	vtx_flatten_btn.text = HFTranslationType.t("Align") + " ▾"
	vtx_flatten_btn.set_meta("hf_hud_icon", "align_menu")
	vtx_flatten_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	vtx_flatten_btn.add_theme_constant_override("h_separation", 4)
	vtx_flatten_btn.tooltip_text = HFTranslationType.t("Flatten selected vertices/edges along X / Y / Z")
	_apply_button_icon(vtx_flatten_btn)
	vtx_flatten_btn.pressed.connect(_open_flatten_popover.bind(vtx_flatten_btn))
	sec.add_child(vtx_flatten_btn)

	var vtx_snap_btn := _make_snap_popover_button("VtxSnapGridBtn")
	sec.add_child(vtx_snap_btn)

	var more_btn := _make_more_button(sec, "Convex Hull & Force Slice")
	more_btn.name = "VtxMoreBtn"

	_add_sep(sec)
	var exit_btn := _add_hud_icon_button(sec, "ExitVtxBtn", "close_x", "Exit vertex mode ({vertex_edit})", "vertex_exit", "Exit")
	exit_btn.set_meta("hf_hud_variant", "close")


func _build_paint_section() -> void:
	var sec := _make_section(Context.PAINT)

	var grid_btn := Button.new()
	grid_btn.name = "PaintGridBtn"
	grid_btn.text = _grid_text
	grid_btn.add_theme_constant_override("icon_max_width", 14)
	grid_btn.set_meta("hf_hud_icon", "snap_grid")
	grid_btn.tooltip_text = HFTranslationType.t("Grid Snap & Build Parameters")
	_apply_button_icon(grid_btn)
	grid_btn.pressed.connect(func():
		if _popover_cb.is_valid():
			_popover_cb.call()
	)
	sec.add_child(grid_btn)
	_add_sep(sec)
	var exit_btn := _add_tool_button(
		sec, "", "Exit sculpt mode", "toggle_paint_mode", ["Close", "Back"], "Exit"
	)
	exit_btn.name = "ExitPaintBtn"


func _build_entity_section() -> void:
	var sec := _make_section(Context.ENTITY_SELECTED)

	var io_btn := _add_hud_labeled_button(sec, "EntityIOBtn", "io_signals", "I/O", "Edit I/O Connections", "entity_io")
	_add_hud_labeled_button(sec, "EntityPropsBtn", "props_edit", "Props", "Quick-Edit Properties", "entity_props")

	var hl_btn := Button.new()
	hl_btn.name = "HighlightBtn"
	hl_btn.text = HFTranslationType.t("Highlight")
	hl_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	hl_btn.set_meta("hf_hud_icon", "highlight_eye")
	_apply_button_icon(hl_btn)
	hl_btn.tooltip_text = HFTranslationType.t("Highlight Connected — pulse linked entities")
	hl_btn.toggle_mode = true
	hl_btn.toggled.connect(
		func(pressed: bool): action_requested.emit("highlight_connected", [pressed])
	)
	sec.add_child(hl_btn)

	_add_sep(sec)
	_add_hud_icon_button(sec, "EntityDupBtn", "duplicate", "Duplicate ({duplicate})", "duplicate", "Dup")
	_add_hud_labeled_button(sec, "EntityArrayBtn", "array", "Array", "Duplicate Array", "quick_array")
	var e_align_btn := Button.new()
	e_align_btn.name = "EntityAlignBtn"
	e_align_btn.text = HFTranslationType.t("Align") + " ▾"
	e_align_btn.set_meta("hf_hud_icon", "align_menu")
	e_align_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	e_align_btn.add_theme_constant_override("h_separation", 4)
	e_align_btn.tooltip_text = HFTranslationType.t("Align & Distribute selected objects (hover for 3D preview)")
	_apply_button_icon(e_align_btn)
	e_align_btn.pressed.connect(_open_align_popover.bind(e_align_btn))
	sec.add_child(e_align_btn)
	_add_hud_labeled_button(sec, "EntityPrefabBtn", "prefab_box", "Prefab", "Save selection as Prefab ({quick_save_prefab})", "quick_save_prefab")
	var del_btn := _add_hud_icon_button(sec, "EntityDelBtn", "trash", "Delete ({delete})", "delete", "Del")
	del_btn.set_meta("hf_hud_variant", "danger")

	var more_btn := _make_more_button(sec, "Prefab instance actions")
	more_btn.name = "EntityMoreBtn"


func _make_more_button(parent: Control, tip: String) -> Button:
	var btn := Button.new()
	btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	btn.set_meta("hf_hud_icon", "more_dots")
	btn.set_meta("hf_icon_only", true)
	btn.set_meta("hf_fallback_text", "...")
	_apply_button_icon(btn)
	btn.tooltip_text = HFTranslationType.t(tip)
	btn.pressed.connect(_open_more_menu.bind(btn))
	parent.add_child(btn)
	return btn


func _add_tool_button(
	parent: Control,
	text: String,
	tooltip: String,
	action: String,
	icon_names: Array = [],
	fallback_text: String = ""
) -> Button:
	var btn := Button.new()
	var shown := HFTranslationType.t(text) if text != "" else ""
	btn.text = shown
	btn.add_theme_constant_override("icon_max_width", 16)
	if not icon_names.is_empty():
		btn.set_meta("hf_icon_names", icon_names)
		btn.set_meta("hf_fallback_text", shown if shown != "" else fallback_text)
		btn.set_meta("hf_icon_only", text == "")
		_apply_button_icon(btn)
	btn.set_meta("hf_tooltip_source", tooltip)
	btn.tooltip_text = _chords(tooltip)
	btn.pressed.connect(func(): action_requested.emit(action, []))
	parent.add_child(btn)
	return btn


func _emit_action(action: String, args: Array = []) -> void:
	action_requested.emit(action, args)


func _on_knife_keep_pressed(idx: int) -> void:
	action_requested.emit("knife_set_keep", [idx])


func _make_snap_popover_button(btn_name: String) -> Button:
	var btn := Button.new()
	btn.name = btn_name
	btn.text = "0.5 ▾"
	btn.add_theme_constant_override("icon_max_width", 14)
	btn.add_theme_constant_override("h_separation", 4)
	btn.set_meta("hf_hud_icon", "snap_grid")
	btn.set_meta("hf_tooltip_source", "Grid Snap & Align menu (Wheel: cycle presets · Shift+S: snap selection)")
	btn.tooltip_text = _chords("Grid Snap & Align menu (Wheel: cycle presets · Shift+S: snap selection)")
	_apply_button_icon(btn)
	btn.pressed.connect(_open_snap_popover.bind(btn))
	btn.gui_input.connect(_on_snap_button_gui_input.bind(btn))
	return btn


func _add_hud_labeled_button(
	parent: Control, btn_name: String, hud_icon: String, text: String, tooltip: String, action: String
) -> Button:
	var btn := Button.new()
	btn.name = btn_name
	var shown := HFTranslationType.t(text)
	btn.text = shown
	btn.set_meta("hf_full_text", shown)
	btn.set_meta("hf_hud_icon", hud_icon)
	btn.add_theme_constant_override("icon_max_width", 14)
	btn.add_theme_constant_override("h_separation", 4)
	_apply_button_icon(btn)
	btn.set_meta("hf_tooltip_source", tooltip)
	btn.tooltip_text = _chords(tooltip)
	btn.pressed.connect(_emit_action.bind(action, []))
	parent.add_child(btn)
	return btn


func _add_hud_icon_button(
	parent: Control, btn_name: String, hud_icon: String, tooltip: String, action: String, fallback_text: String = ""
) -> Button:
	var btn := Button.new()
	btn.name = btn_name
	btn.set_meta("hf_hud_icon", hud_icon)
	btn.set_meta("hf_icon_only", true)
	btn.set_meta("hf_fallback_text", fallback_text)
	btn.add_theme_constant_override("icon_max_width", 15)
	_apply_button_icon(btn)
	btn.set_meta("hf_tooltip_source", tooltip)
	btn.tooltip_text = _chords(tooltip)
	btn.pressed.connect(_emit_action.bind(action, []))
	parent.add_child(btn)
	return btn


func _apply_button_icon(btn: Button) -> void:
	if btn == null:
		return
	if bool(btn.get_meta("hf_knife_icon", false)):
		btn.icon = _get_knife_icon()
		return
	if btn.has_meta("hf_hud_icon"):
		var key := str(btn.get_meta("hf_hud_icon", ""))
		var ic := HFShapeIconsType.get_hud_icon(key)
		btn.icon = ic
		if bool(btn.get_meta("hf_icon_only", false)):
			btn.text = "" if ic != null else str(btn.get_meta("hf_fallback_text", ""))
		return
	if not btn.has_meta("hf_icon_names"):
		return
	var icon_names: Array = btn.get_meta("hf_icon_names", [])
	var eic := HFEditorTheme.find_editor_icon(_base_control, self, icon_names)
	btn.icon = eic
	if bool(btn.get_meta("hf_icon_only", false)):
		btn.text = "" if eic != null else str(btn.get_meta("hf_fallback_text", ""))


func _add_sep(parent: Control) -> VSeparator:
	var sep := VSeparator.new()
	sep.custom_minimum_size.y = 18
	sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	parent.add_child(sep)
	return sep


# --- Public API ---


func set_popover_callback(cb: Callable) -> void:
	_popover_cb = cb


func update_grid_info(grid_snap: float, axis_name: String, plane_origin: float) -> void:
	var snap_str := String.num(grid_snap, 3)
	var orig_str := String.num(plane_origin, 2)
	_grid_text = "%s · %s %s" % [snap_str, axis_name, orig_str]
	for path in ["GridBtn", "PaintGridBtn"]:
		for sec in _sections.values():
			var btn = sec.get_node_or_null(path) as Button
			if btn:
				btn.text = _grid_text + (" ▾" if path == "GridBtn" else "")


func natural_row_width() -> float:
	var w: float = _island.get_combined_minimum_size().x if _island else get_combined_minimum_size().x
	if _uv_subbar and _uv_subbar.visible:
		w = maxf(w, _uv_subbar.get_combined_minimum_size().x)
	return w


func refresh_theme_colors(base_control: Control = null) -> void:
	if base_control:
		_base_control = base_control
	if _island:
		_island.add_theme_stylebox_override(
			"panel", HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 9, 0.86)
		)
	if _auto_hint_bar:
		_auto_hint_bar.add_theme_stylebox_override(
			"panel", HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 7, 0.92)
		)
	if _uv_subbar:
		_uv_subbar.add_theme_stylebox_override(
			"panel", HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 8, 0.90)
		)
	if _auto_hint_label:
		_auto_hint_label.add_theme_color_override(
			"font_color",
			HFEditorTheme.get_editor_color(_base_control, self, "font_color", Color.WHITE),
		)
	if _auto_hint_btn:
		HFEditorTheme.style_hud_button(_auto_hint_btn, _base_control, self, "active")
	if _menu_panel:
		if _base_control and _base_control.theme:
			_menu_panel.theme = _base_control.theme
		_menu_panel.add_theme_stylebox_override(
			"panel", HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 8, 0.90)
		)
	_restyle_all_controls()


func _restyle_all_controls() -> void:
	if _mode_chip:
		HFEditorTheme.style_hud_button(_mode_chip, _base_control, self, "chip")
	for btn in _material_thumbs:
		HFEditorTheme.style_hud_button(btn, _base_control, self, "normal")
	var icon_col := HFEditorTheme.get_editor_color(_base_control, self, "font_color", Color.WHITE)
	for ic_node in _blend_inline_icons:
		if ic_node and is_instance_valid(ic_node):
			ic_node.modulate = icon_col
	for sec in _sections.values():
		_restyle_container_recursive(sec)
	if _uv_subbar_row:
		_restyle_container_recursive(_uv_subbar_row)
	var bsec_sl = _sections.get(Context.BLEND_PAINT)
	if bsec_sl:
		for sname in ["BlendRadiusSlider", "BlendStrengthSlider"]:
			var sl := bsec_sl.find_child(sname, true, false) as HSlider
			if sl:
				HFEditorTheme.style_hud_slider(sl, _base_control, self)
	_apply_dynamic_button_states(_last_state)


func _restyle_container_recursive(container: Node) -> void:
	for child in container.get_children():
		if child is Button:
			var btn := child as Button
			_apply_button_icon(btn)
			var st := str(btn.get_meta("hf_hud_variant", ""))
			if st == "":
				st = "active" if (btn.toggle_mode and btn.button_pressed) else "normal"
			HFEditorTheme.style_hud_button(btn, _base_control, self, st)
		elif child is PanelContainer and bool(child.get_meta("hf_segmented_tray", false)):
			(child as PanelContainer).add_theme_stylebox_override(
				"panel", HFEditorTheme.make_hud_segmented_tray_stylebox(_base_control, self)
			)
			_restyle_container_recursive(child)
		elif child is HBoxContainer or child is PanelContainer:
			_restyle_container_recursive(child)


func set_viewport_width(width: float) -> void:
	if absf(width - _last_viewport_width) < 1.0:
		return
	_last_viewport_width = width
	var ui_scale := HFEditorTheme.get_editor_scale()
	var next_compact := width > 0.0 and (width < 980.0 * maxf(1.0, ui_scale) or ui_scale >= 1.35)
	if next_compact == _compact_density:
		return
	_compact_density = next_compact
	_apply_density_layout()


func apply_hud_scale(scale: float) -> void:
	var s := clampf(scale, 0.5, 3.0)
	if absf(s - _hud_scale) <= 0.005:
		return
	_hud_scale = s
	_apply_density_layout()


func is_compact_density() -> bool:
	return _compact_density


func _apply_density_layout() -> void:
	var s := _hud_scale
	if _island_margin:
		var h := maxi(3, roundi((4.0 if _compact_density else 6.0) * s))
		var v := maxi(2, roundi((3.0 if _compact_density else 4.0) * s))
		_island_margin.add_theme_constant_override("margin_left", h)
		_island_margin.add_theme_constant_override("margin_right", h)
		_island_margin.add_theme_constant_override("margin_top", v)
		_island_margin.add_theme_constant_override("margin_bottom", v)
	if _content:
		_content.add_theme_constant_override("separation", maxi(2, roundi((2.0 if _compact_density else 4.0) * s)))
	var fs := maxi(9, roundi(12.0 * s))
	var icon_max := maxi(10, roundi(15.0 * s))
	var bh := maxi(20, roundi(26.0 * s))
	if _mode_chip and is_instance_valid(_mode_chip):
		_mode_chip.add_theme_font_size_override("font_size", fs)
		_mode_chip.add_theme_constant_override("icon_max_width", icon_max)
		_mode_chip.custom_minimum_size.y = bh
	for sec in _sections.values():
		_apply_density_recursive(sec)
	_sync_blend_density_visibility()
	_apply_dynamic_button_states(_last_state)
	update_minimum_size()
	call_deferred("emit_signal", "layout_changed")


func _sync_blend_density_visibility() -> void:
	var bsec = _sections.get(Context.BLEND_PAINT)
	if bsec == null:
		return
	var inline_box := bsec.get_node_or_null("BlendParamsInline") as Control
	var pills_box := bsec.get_node_or_null("BlendParamsPills") as Control
	if inline_box:
		inline_box.visible = not _compact_density
	if pills_box:
		pills_box.visible = _compact_density


func _apply_density_recursive(node: Node) -> void:
	var fs := maxi(9, roundi(12.0 * _hud_scale))
	var icon_max := maxi(10, roundi(15.0 * _hud_scale))
	var bh := maxi(20, roundi(26.0 * _hud_scale))
	for child in node.get_children():
		if child is Button:
			var btn := child as Button
			if bool(btn.get_meta("hf_hide_text_compact", false)) and btn.has_meta("hf_full_text"):
				var full_t := str(btn.get_meta("hf_full_text", ""))
				btn.text = "" if _compact_density else full_t
				btn.remove_meta("hf_hud_style_key")
			btn.add_theme_font_size_override("font_size", fs)
			btn.add_theme_constant_override("icon_max_width", icon_max)
			btn.custom_minimum_size.y = bh
		elif child is Label:
			(child as Label).add_theme_font_size_override("font_size", fs)
		elif child is Container:
			_apply_density_recursive(child)


func set_keymap(keymap) -> void:
	_keymap = keymap
	_refresh_tooltips(self)


func set_user_prefs(prefs) -> void:
	_user_prefs = prefs


func _chords(text: String) -> String:
	if _keymap == null:
		_keymap = _keymap_script().load_or_default("")
	return _keymap.format_chords(HFTranslationType.t(text))


func _refresh_tooltips(node: Node) -> void:
	if node.has_meta("hf_tooltip_source"):
		node.tooltip_text = _tooltip_for(node)
	for child in node.get_children():
		_refresh_tooltips(child)


func _set_reason(button: Button, reason: String) -> void:
	button.disabled = reason != ""
	button.set_meta("hf_disabled_reason", reason)
	if button.has_meta("hf_tooltip_source"):
		button.tooltip_text = _tooltip_for(button)


func _tooltip_for(node: Node) -> String:
	var text := _chords(str(node.get_meta("hf_tooltip_source")))
	var reason := str(node.get_meta("hf_disabled_reason", ""))
	return text if reason == "" else "%s\n%s" % [text, reason]


func _build_stamp_section() -> void:
	var sec := _make_section(Context.OBJECT_STAMP)

	var cont_btn := Button.new()
	cont_btn.name = "StampContinuousBtn"
	cont_btn.text = HFTranslationType.t("Continuous Place")
	cont_btn.toggle_mode = true
	cont_btn.button_pressed = false
	cont_btn.toggled.connect(func(p: bool): action_requested.emit("stamp_toggle_continuous", [p]))
	sec.add_child(cont_btn)

	var align_btn := Button.new()
	align_btn.name = "StampAlignBtn"
	align_btn.text = HFTranslationType.t("Align to Wall")
	align_btn.toggle_mode = true
	align_btn.toggled.connect(func(p: bool): action_requested.emit("stamp_toggle_align", [p]))
	sec.add_child(align_btn)

	var yaw_btn := Button.new()
	yaw_btn.name = "StampRandomYawBtn"
	yaw_btn.text = HFTranslationType.t("Random Rotation")
	yaw_btn.toggle_mode = true
	yaw_btn.toggled.connect(func(p: bool): action_requested.emit("stamp_toggle_random_yaw", [p]))
	sec.add_child(yaw_btn)

	var rot_btn := Button.new()
	rot_btn.name = "StampRotateBtn"
	rot_btn.text = HFTranslationType.t("Rotate 90°") + " (R)"
	rot_btn.pressed.connect(func(): action_requested.emit("stamp_rotate_90", []))
	sec.add_child(rot_btn)

	var exit_btn := Button.new()
	exit_btn.name = "StampExitBtn"
	exit_btn.text = HFTranslationType.t("Exit") + " (Esc)"
	exit_btn.pressed.connect(func(): action_requested.emit("stamp_exit", []))
	sec.add_child(exit_btn)


func _build_inset_section() -> void:
	var sec := _make_section(Context.INSET)

	var status_lbl := Label.new()
	status_lbl.name = "InsetHudLabel"
	status_lbl.text = HFTranslationType.t("Inset")
	sec.add_child(status_lbl)

	var convex_btn := Button.new()
	convex_btn.name = "InsetConvexBtn"
	convex_btn.text = HFTranslationType.t("Split Convex Recess")
	convex_btn.toggle_mode = true
	convex_btn.button_pressed = true
	convex_btn.toggled.connect(func(p: bool): action_requested.emit("inset_toggle_convex", [p]))
	sec.add_child(convex_btn)

	var cancel_btn := Button.new()
	cancel_btn.name = "InsetCancelBtn"
	cancel_btn.text = HFTranslationType.t("Cancel") + " (Esc)"
	cancel_btn.pressed.connect(func(): action_requested.emit("inset_cancel", []))
	sec.add_child(cancel_btn)


func _build_array_modal_section() -> void:
	var sec := _make_section(Context.ARRAY_MODAL)

	var mode_tray := PanelContainer.new()
	mode_tray.name = "ArrayModeTray"
	mode_tray.set_meta("hf_segmented_tray", true)
	mode_tray.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sec.add_child(mode_tray)

	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 2)
	mode_tray.add_child(mode_row)

	for m_pair in [[0, "Linear", "Linear Array (1)"], [1, "Radial", "Radial Array (2)"]]:
		var mb := Button.new()
		mb.name = "ArrayModeBtn%d" % int(m_pair[0])
		mb.text = HFTranslationType.t(str(m_pair[1]))
		mb.set_meta("hf_in_tray", true)
		mb.toggle_mode = true
		mb.focus_mode = Control.FOCUS_NONE
		mb.tooltip_text = HFTranslationType.t(str(m_pair[2]))
		mb.pressed.connect(_emit_action.bind("array_modal_set_mode", [int(m_pair[0])]))
		mode_row.add_child(mb)

	_add_sep(sec)

	var axis_tray := PanelContainer.new()
	axis_tray.name = "ArrayAxisTray"
	axis_tray.set_meta("hf_segmented_tray", true)
	axis_tray.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sec.add_child(axis_tray)

	var axis_row := HBoxContainer.new()
	axis_row.add_theme_constant_override("separation", 2)
	axis_tray.add_child(axis_row)

	var axes := ["X", "Y", "Z"]
	for i in range(3):
		var ab := Button.new()
		ab.name = "ArrayAxisBtn%d" % i
		ab.text = axes[i]
		ab.set_meta("hf_in_tray", true)
		ab.custom_minimum_size = Vector2(26, 22)
		ab.toggle_mode = true
		ab.focus_mode = Control.FOCUS_NONE
		ab.tooltip_text = "%s (%s)" % [HFTranslationType.t("Axis"), axes[i]]
		ab.pressed.connect(_emit_action.bind("array_modal_set_axis", [i]))
		axis_row.add_child(ab)

	var rel_btn := Button.new()
	rel_btn.name = "ArrayRelBtn"
	rel_btn.text = HFTranslationType.t("Relative")
	rel_btn.toggle_mode = true
	rel_btn.focus_mode = Control.FOCUS_NONE
	rel_btn.tooltip_text = HFTranslationType.t("Toggle relative bounds offset vs constant meters (R)")
	rel_btn.toggled.connect(func(p: bool): action_requested.emit("array_modal_toggle_relative", [p]))
	sec.add_child(rel_btn)

	_add_sep(sec)

	var dec_btn := Button.new()
	dec_btn.name = "ArrayCountDecBtn"
	dec_btn.text = "-"
	dec_btn.custom_minimum_size = Vector2(22, 22)
	dec_btn.focus_mode = Control.FOCUS_NONE
	dec_btn.pressed.connect(_emit_action.bind("array_modal_step_count", [-1]))
	sec.add_child(dec_btn)

	var cnt_lbl := Label.new()
	cnt_lbl.name = "ArrayCountLabel"
	cnt_lbl.text = "3"
	cnt_lbl.custom_minimum_size.x = 22.0
	cnt_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cnt_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cnt_lbl.add_theme_font_size_override("font_size", HFEditorTheme.HUD_FONT_SIZE)
	sec.add_child(cnt_lbl)

	var inc_btn := Button.new()
	inc_btn.name = "ArrayCountIncBtn"
	inc_btn.text = "+"
	inc_btn.custom_minimum_size = Vector2(22, 22)
	inc_btn.focus_mode = Control.FOCUS_NONE
	inc_btn.pressed.connect(_emit_action.bind("array_modal_step_count", [1]))
	sec.add_child(inc_btn)

	var sum_lbl := Label.new()
	sum_lbl.name = "ArraySummaryLabel"
	sum_lbl.text = "X 1.00x"
	sum_lbl.custom_minimum_size.x = 84.0
	sum_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sum_lbl.add_theme_font_size_override("font_size", HFEditorTheme.HUD_FONT_SIZE)
	sec.add_child(sum_lbl)

	var num_btn := Button.new()
	num_btn.name = "ArrayNumericBtn"
	num_btn.text = HFTranslationType.t("Precision")
	num_btn.toggle_mode = true
	num_btn.focus_mode = Control.FOCUS_NONE
	num_btn.tooltip_text = HFTranslationType.t("Toggle precision numeric popup (Tab / F9)")
	num_btn.pressed.connect(_emit_action.bind("array_modal_toggle_numeric", []))
	sec.add_child(num_btn)

	_add_sep(sec)

	var ok_btn := _add_hud_labeled_button(
		sec, "ArrayConfirmBtn", "apply_check", "Confirm", "Apply array (Enter / LMB)", "array_modal_confirm"
	)
	ok_btn.focus_mode = Control.FOCUS_NONE

	var cancel_arr_btn := _add_hud_icon_button(
		sec, "ArrayCancelBtn", "close_x", "Cancel array (Esc / RMB)", "array_modal_cancel", "×"
	)
	cancel_arr_btn.focus_mode = Control.FOCUS_NONE
	cancel_arr_btn.set_meta("hf_hud_variant", "close")


func _build_blend_paint_section() -> void:
	var sec := _make_section(Context.BLEND_PAINT)
	_blend_ch_swatches.clear()
	_blend_ch_dots.clear()
	_blend_inline_icons.clear()

	# 4-channel segmented tray: real texture swatch (or colored dot) + key digit 1..4
	var ch_tray := PanelContainer.new()
	ch_tray.name = "BlendChTray"
	ch_tray.set_meta("hf_segmented_tray", true)
	ch_tray.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sec.add_child(ch_tray)

	var ch_row := HBoxContainer.new()
	ch_row.name = "BlendChRow"
	ch_row.add_theme_constant_override("separation", 2)
	ch_tray.add_child(ch_row)

	var ch_labels := ["Base", "R", "G", "B"]
	for i in range(4):
		var btn := Button.new()
		btn.name = "BlendChBtn%d" % i
		btn.text = ""
		btn.set_meta("hf_in_tray", true)
		btn.set_meta("hf_custom_inner", true)
		btn.custom_minimum_size = Vector2(44, 24)
		btn.clip_contents = true
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.tooltip_text = "%d · %s" % [i + 1, HFTranslationType.t(ch_labels[i])]
		btn.pressed.connect(func(): action_requested.emit("blend_paint_channel", [i]))

		var center := CenterContainer.new()
		center.set_anchors_preset(Control.PRESET_FULL_RECT)
		center.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(center)

		var inner := HBoxContainer.new()
		inner.add_theme_constant_override("separation", 4)
		inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		center.add_child(inner)

		var swatch_frame := PanelContainer.new()
		swatch_frame.name = "BlendSwatchFrame%d" % i
		swatch_frame.custom_minimum_size = Vector2(16, 16)
		swatch_frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		swatch_frame.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
		swatch_frame.clip_contents = true
		swatch_frame.visible = false
		swatch_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var sf_sb := StyleBoxFlat.new()
		sf_sb.bg_color = Color(0, 0, 0, 0.25)
		sf_sb.border_color = Color(0, 0, 0, 0.35)
		sf_sb.set_border_width_all(1)
		sf_sb.set_corner_radius_all(3)
		sf_sb.set_content_margin_all(1)
		swatch_frame.add_theme_stylebox_override("panel", sf_sb)
		inner.add_child(swatch_frame)

		var swatch := TextureRect.new()
		swatch.custom_minimum_size = Vector2(14, 14)
		swatch.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		swatch.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		swatch_frame.add_child(swatch)
		_blend_ch_swatches.append(swatch)

		var dot := PanelContainer.new()
		dot.custom_minimum_size = Vector2(10, 10)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var dot_sb := StyleBoxFlat.new()
		dot_sb.bg_color = BLEND_CH_COLORS[i]
		dot_sb.set_corner_radius_all(2)
		dot.add_theme_stylebox_override("panel", dot_sb)
		inner.add_child(dot)
		_blend_ch_dots.append(dot)

		var num_lbl := Label.new()
		num_lbl.text = str(i + 1)
		num_lbl.add_theme_font_size_override("font_size", HFEditorTheme.HUD_FONT_SIZE)
		num_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		num_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(num_lbl)

		ch_row.add_child(btn)

	_add_sep(sec)

	# Option A (default wide viewports): icon + inline slider + tabular readout
	var inline_box := HBoxContainer.new()
	inline_box.name = "BlendParamsInline"
	inline_box.add_theme_constant_override("separation", 6)
	sec.add_child(inline_box)

	var r_wrap := HBoxContainer.new()
	r_wrap.add_theme_constant_override("separation", 4)
	r_wrap.tooltip_text = HFTranslationType.t("Brush radius (Ctrl+Wheel or [ / ])")
	inline_box.add_child(r_wrap)

	var r_icon := TextureRect.new()
	r_icon.texture = HFShapeIconsType.get_hud_icon("brush_radius")
	r_icon.custom_minimum_size = Vector2(14, 14)
	r_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	r_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r_wrap.add_child(r_icon)
	_blend_inline_icons.append(r_icon)

	var r_slider := HSlider.new()
	r_slider.name = "BlendRadiusSlider"
	r_slider.min_value = 0.2
	r_slider.max_value = 12.0
	r_slider.step = 0.1
	r_slider.value = 1.5
	r_slider.scrollable = true
	r_slider.custom_minimum_size = Vector2(68, 22)
	r_slider.mouse_filter = Control.MOUSE_FILTER_STOP
	r_slider.focus_mode = Control.FOCUS_NONE
	r_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r_slider.tooltip_text = HFTranslationType.t("Brush radius (Ctrl+Wheel or [ / ])")
	r_slider.drag_started.connect(func(): _blend_slider_dragging = true)
	r_slider.drag_ended.connect(func(_changed: bool): _blend_slider_dragging = false)
	r_slider.value_changed.connect(func(v: float): _apply_blend_radius_in_place(v))
	r_slider.gui_input.connect(_on_blend_param_gui_input.bind("radius", r_slider))
	r_wrap.add_child(r_slider)

	var r_read := Label.new()
	r_read.name = "BlendRadiusReadout"
	r_read.text = "1.5m"
	r_read.custom_minimum_size.x = 36.0
	r_read.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	r_read.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	r_read.add_theme_font_size_override("font_size", HFEditorTheme.HUD_FONT_SIZE)
	r_wrap.add_child(r_read)

	var s_wrap := HBoxContainer.new()
	s_wrap.add_theme_constant_override("separation", 4)
	s_wrap.tooltip_text = HFTranslationType.t("Brush strength (Wheel to adjust)")
	inline_box.add_child(s_wrap)

	var s_icon := TextureRect.new()
	s_icon.texture = HFShapeIconsType.get_hud_icon("brush_strength")
	s_icon.custom_minimum_size = Vector2(14, 14)
	s_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	s_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	s_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s_wrap.add_child(s_icon)
	_blend_inline_icons.append(s_icon)

	var s_slider := HSlider.new()
	s_slider.name = "BlendStrengthSlider"
	s_slider.min_value = 0.05
	s_slider.max_value = 1.0
	s_slider.step = 0.05
	s_slider.value = 0.65
	s_slider.scrollable = true
	s_slider.custom_minimum_size = Vector2(58, 22)
	s_slider.mouse_filter = Control.MOUSE_FILTER_STOP
	s_slider.focus_mode = Control.FOCUS_NONE
	s_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s_slider.drag_started.connect(func(): _blend_slider_dragging = true)
	s_slider.drag_ended.connect(func(_changed: bool): _blend_slider_dragging = false)
	s_slider.value_changed.connect(func(v: float): _apply_blend_strength_in_place(v))
	s_slider.gui_input.connect(_on_blend_param_gui_input.bind("strength", s_slider))
	s_wrap.add_child(s_slider)

	var s_read := Label.new()
	s_read.name = "BlendStrengthReadout"
	s_read.text = "65%"
	s_read.custom_minimum_size.x = 32.0
	s_read.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	s_read.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	s_read.add_theme_font_size_override("font_size", HFEditorTheme.HUD_FONT_SIZE)
	s_wrap.add_child(s_read)

	# Option B (high-DPI / compact viewports): wheel-scrub pills + slider popover
	var pills_box := HBoxContainer.new()
	pills_box.name = "BlendParamsPills"
	pills_box.add_theme_constant_override("separation", 3)
	pills_box.visible = false
	sec.add_child(pills_box)

	var r_pill := Button.new()
	r_pill.name = "BlendRadiusPillBtn"
	r_pill.text = "1.5m ▾"
	r_pill.set_meta("hf_hud_icon", "brush_radius")
	r_pill.add_theme_constant_override("icon_max_width", 14)
	r_pill.add_theme_constant_override("h_separation", 4)
	r_pill.focus_mode = Control.FOCUS_NONE
	r_pill.tooltip_text = HFTranslationType.t("Brush radius (Wheel: adjust · Click: slider)")
	_apply_button_icon(r_pill)
	r_pill.pressed.connect(func(): _open_blend_param_popover("radius", r_pill))
	r_pill.gui_input.connect(_on_blend_param_gui_input.bind("radius", r_pill))
	pills_box.add_child(r_pill)

	var s_pill := Button.new()
	s_pill.name = "BlendStrengthPillBtn"
	s_pill.text = "65% ▾"
	s_pill.set_meta("hf_hud_icon", "brush_strength")
	s_pill.add_theme_constant_override("icon_max_width", 14)
	s_pill.add_theme_constant_override("h_separation", 4)
	s_pill.focus_mode = Control.FOCUS_NONE
	s_pill.tooltip_text = HFTranslationType.t("Brush strength (Wheel: adjust · Click: slider)")
	_apply_button_icon(s_pill)
	s_pill.pressed.connect(func(): _open_blend_param_popover("strength", s_pill))
	s_pill.gui_input.connect(_on_blend_param_gui_input.bind("strength", s_pill))
	pills_box.add_child(s_pill)

	_add_sep(sec)

	var lock_btn := Button.new()
	lock_btn.name = "BlendLockBtn"
	lock_btn.text = HFTranslationType.t("Lock")
	lock_btn.set_meta("hf_full_text", lock_btn.text)
	lock_btn.set_meta("hf_hud_icon", "lock")
	lock_btn.add_theme_constant_override("icon_max_width", 14)
	lock_btn.add_theme_constant_override("h_separation", 4)
	lock_btn.toggle_mode = true
	lock_btn.focus_mode = Control.FOCUS_NONE
	lock_btn.tooltip_text = HFTranslationType.t("Lock painting to a single brush (ignore neighboring brushes)")
	_apply_button_icon(lock_btn)
	lock_btn.toggled.connect(func(p: bool): action_requested.emit("blend_paint_lock_toggle", [p]))
	sec.add_child(lock_btn)

	var prev_btn := Button.new()
	prev_btn.name = "BlendWeightsBtn"
	prev_btn.set_meta("hf_hud_icon", "weight_heatmap")
	prev_btn.set_meta("hf_icon_only", true)
	prev_btn.set_meta("hf_fallback_text", "W")
	prev_btn.add_theme_constant_override("icon_max_width", 15)
	prev_btn.toggle_mode = true
	prev_btn.focus_mode = Control.FOCUS_NONE
	prev_btn.tooltip_text = HFTranslationType.t("Toggle vertex blend weight heatmap preview")
	_apply_button_icon(prev_btn)
	prev_btn.toggled.connect(func(p: bool): action_requested.emit("blend_paint_toggle_preview", [p]))
	sec.add_child(prev_btn)

	var reset_btn := _add_hud_icon_button(
		sec, "BlendResetBtn", "reset_undo",
		"Reset blend weights to Base on selected/hovered face", "blend_paint_reset", "R"
	)
	reset_btn.focus_mode = Control.FOCUS_NONE

	_add_sep(sec)

	var done_btn := _add_hud_icon_button(
		sec, "BlendDoneBtn", "close_x",
		"Exit Blend Paint (T / B / V / Esc)", "blend_paint_exit", "×"
	)
	done_btn.focus_mode = Control.FOCUS_NONE
	done_btn.set_meta("hf_hud_variant", "close")


func _on_blend_param_gui_input(event: InputEvent, param: String, ctrl: Control) -> void:
	if not _consume_wheel_event(ctrl, event):
		return
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return
	var dir := 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else (-1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN else 0.0)
	if dir == 0.0:
		return
	if param == "radius":
		var cur := float(_last_state.get("blend_paint_radius", 1.5))
		_apply_blend_radius_in_place(clampf(snappedf(cur + dir * 0.2, 0.1), 0.2, 12.0))
	else:
		var cur_s := float(_last_state.get("blend_paint_strength", 0.65))
		_apply_blend_strength_in_place(clampf(snappedf(cur_s + dir * 0.05, 0.05), 0.05, 1.0))


func _apply_blend_radius_in_place(v: float) -> void:
	var rv := clampf(v, 0.2, 12.0)
	_last_state["blend_paint_radius"] = rv
	_sync_blend_readouts_in_place(rv, float(_last_state.get("blend_paint_strength", 0.65)))
	if not _blend_syncing:
		action_requested.emit("blend_paint_radius", [rv])


func _apply_blend_strength_in_place(v: float) -> void:
	var sv := clampf(v, 0.05, 1.0)
	_last_state["blend_paint_strength"] = sv
	_sync_blend_readouts_in_place(float(_last_state.get("blend_paint_radius", 1.5)), sv)
	if not _blend_syncing:
		action_requested.emit("blend_paint_strength", [sv])


func _sync_blend_readouts_in_place(rv: float, sv: float) -> void:
	var bsec = _sections.get(Context.BLEND_PAINT)
	if bsec != null:
		var r_txt := "%.1fm" % rv
		var s_txt := "%d%%" % int(round(sv * 100.0))
		var r_read := bsec.find_child("BlendRadiusReadout", true, false) as Label
		if r_read:
			r_read.text = r_txt
		var s_read := bsec.find_child("BlendStrengthReadout", true, false) as Label
		if s_read:
			s_read.text = s_txt
		var r_pill := bsec.find_child("BlendRadiusPillBtn", true, false) as Button
		if r_pill:
			r_pill.text = r_txt + " ▾"
		var s_pill := bsec.find_child("BlendStrengthPillBtn", true, false) as Button
		if s_pill:
			s_pill.text = s_txt + " ▾"
		var r_sl := bsec.find_child("BlendRadiusSlider", true, false) as HSlider
		if r_sl and not _blend_slider_dragging and not is_equal_approx(r_sl.value, rv):
			r_sl.set_value_no_signal(rv)
		var s_sl := bsec.find_child("BlendStrengthSlider", true, false) as HSlider
		if s_sl and not _blend_slider_dragging and not is_equal_approx(s_sl.value, sv):
			s_sl.set_value_no_signal(sv)
	if _blend_pop_val_lbl and is_instance_valid(_blend_pop_val_lbl):
		_blend_pop_val_lbl.text = ("%.1fm" % rv) if _blend_pop_param == "radius" else ("%d%%" % int(round(sv * 100.0)))
	if _blend_pop_slider and is_instance_valid(_blend_pop_slider) and not _blend_slider_dragging:
		var target_v := rv if _blend_pop_param == "radius" else sv
		if not is_equal_approx(_blend_pop_slider.value, target_v):
			_blend_pop_slider.set_value_no_signal(target_v)


func _open_blend_param_popover(param: String, anchor: Button) -> void:
	if _menu_backdrop == null or _menu_vbox == null or anchor == null:
		return
	if _menu_backdrop.visible and _menu_mode == "blend_param" and _blend_pop_param == param:
		_close_overlay_menu()
		return
	_clear_menu_items()
	_menu_mode = "blend_param"
	_blend_pop_param = param
	_blend_pop_anchor = anchor

	var row := HBoxContainer.new()
	row.custom_minimum_size.x = 220.0
	row.add_theme_constant_override("separation", 8)
	_menu_vbox.add_child(row)

	var is_rad := param == "radius"
	var cur_v := float(_last_state.get("blend_paint_radius" if is_rad else "blend_paint_strength", 1.5 if is_rad else 0.65))
	var title := Label.new()
	title.text = HFTranslationType.t("Radius" if is_rad else "Strength")
	row.add_child(title)

	var sl := HSlider.new()
	sl.name = "BlendPopoverSlider"
	HFEditorTheme.style_hud_slider(sl, _base_control, self)
	sl.min_value = 0.2 if is_rad else 0.05
	sl.max_value = 12.0 if is_rad else 1.0
	sl.step = 0.1 if is_rad else 0.05
	sl.value = cur_v
	sl.scrollable = true
	sl.mouse_filter = Control.MOUSE_FILTER_STOP
	sl.focus_mode = Control.FOCUS_NONE
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sl.drag_started.connect(func(): _blend_slider_dragging = true)
	sl.drag_ended.connect(func(_changed: bool): _blend_slider_dragging = false)
	sl.value_changed.connect(func(val: float):
		if is_rad:
			_apply_blend_radius_in_place(val)
		else:
			_apply_blend_strength_in_place(val)
	)
	sl.gui_input.connect(_on_blend_param_gui_input.bind(param, sl))
	_blend_pop_slider = sl
	row.add_child(sl)

	var val_lbl := Label.new()
	val_lbl.name = "BlendPopoverReadout"
	val_lbl.text = ("%.1fm" % cur_v) if is_rad else ("%d%%" % int(round(cur_v * 100.0)))
	val_lbl.custom_minimum_size.x = 38.0
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_blend_pop_val_lbl = val_lbl
	row.add_child(val_lbl)

	_popup_above_button(anchor)


func _build_cut_section() -> void:
	var sec := _make_section(Context.CUT)

	# Segmented tray: Keep side
	var keep_tray := PanelContainer.new()
	keep_tray.name = "KnifeKeepBox"
	keep_tray.set_meta("hf_segmented_tray", true)
	keep_tray.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sec.add_child(keep_tray)

	var keep_row := HBoxContainer.new()
	keep_row.name = "KnifeKeepRow"
	keep_row.add_theme_constant_override("separation", 2)
	keep_tray.add_child(keep_row)

	var keep_defs := [
		["Both Sides", "keep_both", "Keep both split halves"],
		["Front Side", "keep_front", "Keep front half (discard red side)"],
		["Back Side", "keep_back", "Keep back half (discard red side)"],
	]
	for i in range(3):
		var nkbtn := Button.new()
		nkbtn.name = "KnifeKeepBtn%d" % i
		var klbl := HFTranslationType.t(keep_defs[i][0])
		nkbtn.text = klbl
		nkbtn.set_meta("hf_in_tray", true)
		nkbtn.set_meta("hf_full_text", klbl)
		nkbtn.set_meta("hf_hide_text_compact", true)
		nkbtn.set_meta("hf_hud_icon", keep_defs[i][1])
		nkbtn.add_theme_constant_override("icon_max_width", 14)
		nkbtn.add_theme_constant_override("h_separation", 4)
		nkbtn.tooltip_text = HFTranslationType.t(keep_defs[i][2])
		_apply_button_icon(nkbtn)
		nkbtn.toggle_mode = true
		nkbtn.focus_mode = Control.FOCUS_NONE
		nkbtn.pressed.connect(_on_knife_keep_pressed.bind(i))
		keep_row.add_child(nkbtn)

	var ang_btn := Button.new()
	ang_btn.name = "KnifeAngleSnapBtn"
	ang_btn.text = "∠ 15°"
	ang_btn.focus_mode = Control.FOCUS_NONE
	ang_btn.tooltip_text = HFTranslationType.t("Cycle angle snap (Off / 15° / 45°). Hold Shift for 45°, Alt for free snap")
	ang_btn.pressed.connect(_emit_action.bind("knife_cycle_angle_snap", []))
	sec.add_child(ang_btn)

	var cross_btn := Button.new()
	cross_btn.name = "KnifeCrossBrushBtn"
	var cr_lbl := HFTranslationType.t("Cross-Brush")
	cross_btn.text = cr_lbl
	cross_btn.set_meta("hf_full_text", cr_lbl)
	cross_btn.set_meta("hf_hide_text_compact", true)
	cross_btn.set_meta("hf_hud_icon", "cross_brush")
	cross_btn.add_theme_constant_override("icon_max_width", 14)
	_apply_button_icon(cross_btn)
	cross_btn.toggle_mode = true
	cross_btn.focus_mode = Control.FOCUS_NONE
	cross_btn.tooltip_text = HFTranslationType.t("Allow Knife points and plane cuts across multiple brushes (off by default)")
	cross_btn.pressed.connect(_emit_action.bind("knife_toggle_cross_brush", []))
	sec.add_child(cross_btn)

	_add_sep(sec)

	var undo_pt_btn := _add_hud_icon_button(sec, "KnifeUndoPtBtn", "undo_pt", "Undo last cut point (Backspace)", "knife_undo_point", "Undo")
	undo_pt_btn.focus_mode = Control.FOCUS_NONE

	var apply_kn_btn := _add_hud_labeled_button(sec, "KnifeApplyBtn", "apply_check", "Apply", "Commit cut (Enter)", "knife_commit")
	apply_kn_btn.set_meta("hf_hide_text_compact", true)

	_add_sep(sec)

	var exit_btn := _add_hud_icon_button(sec, "CutExitBtn", "close_x", "Done cutting (Esc)", "cut_exit", "Done")
	exit_btn.set_meta("hf_hud_variant", "close")


func update_knife_live_angle(angle_deg: float) -> void:
	_knife_live_angle = angle_deg
	if _context != Context.CUT:
		return
	var csec = _sections.get(Context.CUT)
	if csec == null:
		return
	var ang_btn := csec.get_node_or_null("KnifeAngleSnapBtn") as Button
	if ang_btn == null:
		return
	var ang_snap := int(_last_state.get("knife_angle_snap", 15))
	var txt := ("∠ %.0f°" % angle_deg) if angle_deg >= 0.0 else (("∠ " + HFTranslationType.t("Free")) if ang_snap <= 0 else ("∠ %d°" % ang_snap))
	if ang_btn.text != txt:
		ang_btn.text = txt
		ang_btn.remove_meta("hf_hud_style_key")
		HFEditorTheme.style_hud_button(ang_btn, _base_control, self, "active" if (angle_deg >= 0.0 or ang_snap > 0) else "normal")


func update_state(state: Dictionary) -> void:
	if state == _last_state and not state.is_empty():
		return
	_last_state = state.duplicate()
	var new_context := _determine_context(state)
	var should_show: bool = new_context != Context.NONE and bool(state.get("has_root", false))
	_context = new_context
	_apply_context(state)
	_update_dynamic_content(state)
	_apply_dynamic_button_states(state)
	visible = should_show
	_update_auto_hint(state)
	if has_meta("hf_overlay_placed_size"):
		remove_meta("hf_overlay_placed_size")


func set_favorite_materials(materials: Array) -> void:
	_favorite_materials = materials
	_refresh_material_thumbs()


# --- Context Logic ---


func _determine_context(state: Dictionary) -> Context:
	if not state.get("has_root", false):
		return Context.NONE
	if bool(state.get("array_modal_active", false)):
		return Context.ARRAY_MODAL
	if bool(state.get("inset_active", false)):
		return Context.INSET
	if bool(state.get("object_stamp_active", false)):
		return Context.OBJECT_STAMP
	if state.get("mixed_selection", false):
		return Context.NONE
	if state.get("cut_mode", false):
		return Context.CUT
	if state.get("blend_paint_mode", false):
		return Context.BLEND_PAINT
	if state.get("paint_mode", false):
		return Context.PAINT
	var mode: int = state.get("input_mode", 0)
	if state.get("vertex_mode", false) or mode == 5:
		return Context.VERTEX_EDIT
	if mode == 1 or mode == 2:
		return Context.DRAGGING
	if state.get("face_count", 0) > 0:
		return Context.FACE_SELECTED
	if state.get("entity_count", 0) > 0:
		return Context.ENTITY_SELECTED
	if state.get("brush_count", 0) > 0:
		return Context.BRUSH_SELECTED
	var tool_id: int = state.get("tool", 0)
	if tool_id == 0 and mode == 0:
		return Context.DRAW_IDLE
	return Context.NONE


func _apply_context(state: Dictionary) -> void:
	for ctx_key in _sections:
		var want_vis: bool = (ctx_key == _context)
		if _sections[ctx_key].visible != want_vis:
			_sections[ctx_key].visible = want_vis
	if _context != Context.FACE_SELECTED:
		_set_uv_subbar_open(false)
	_update_favorites_strip()

	var pfb_src: String = state.get("prefab_source", "")
	var pfb_variant: String = state.get("prefab_variant", "")
	var pfb_linked: bool = state.get("prefab_linked", false)
	var is_prefab_context: bool = (
		pfb_src != ""
		and (_context == Context.BRUSH_SELECTED or _context == Context.ENTITY_SELECTED)
	)
	_mode_chip.icon = null
	_mode_chip.custom_minimum_size = Vector2(28.0, 28.0)
	_mode_chip.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_mode_chip.add_theme_constant_override("icon_max_width", 14)
	_mode_chip.add_theme_constant_override("h_separation", 4)
	_mode_chip.tooltip_text = ""
	if is_prefab_context:
		var badge := pfb_src.get_file().get_basename()
		if pfb_variant != "" and pfb_variant != "base":
			badge += " (%s)" % pfb_variant
		if pfb_linked:
			badge += " · Linked"
		_mode_chip.icon = HFShapeIconsType.get_hud_icon("brush_mode")
		_mode_chip.text = badge
		_mode_chip.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_mode_chip.tooltip_text = badge
		_mode_chip.remove_meta("hf_hud_style_key")
		HFEditorTheme.style_hud_button(_mode_chip, _base_control, self, "chip")
		return

	match _context:
		Context.BRUSH_SELECTED:
			var bc: int = state.get("brush_count", 0)
			var ec: int = state.get("entity_count", 0)
			_mode_chip.icon = HFShapeIconsType.get_hud_icon("brush_mode")
			if ec > 0:
				_mode_chip.text = "%d+%d" % [bc, ec]
				_mode_chip.tooltip_text = "%s + %s" % [_brushes(bc), _entities(ec)]
			else:
				_mode_chip.text = str(bc)
				_mode_chip.tooltip_text = _brushes(bc)
		Context.FACE_SELECTED:
			var fc: int = state.get("face_count", 0)
			_mode_chip.icon = HFShapeIconsType.get_hud_icon("face_mode")
			_mode_chip.text = str(fc)
			_mode_chip.tooltip_text = _faces(fc)
		Context.ENTITY_SELECTED:
			var ec2: int = state.get("entity_count", 0)
			_mode_chip.text = _entities(ec2)
			_mode_chip.tooltip_text = _entities(ec2)
		Context.DRAW_IDLE:
			_mode_chip.icon = HFShapeIconsType.get_hud_icon("pencil")
			_mode_chip.text = ""
			_mode_chip.tooltip_text = HFTranslationType.t("Draw (B)")
		Context.DRAGGING:
			_mode_chip.icon = HFShapeIconsType.get_hud_icon("pencil")
			_mode_chip.text = ""
			_mode_chip.tooltip_text = HFTranslationType.t("Drawing")
		Context.VERTEX_EDIT:
			var vsub := int(state.get("vertex_sub_mode", 0))
			_mode_chip.icon = HFShapeIconsType.get_hud_icon("edge_mode" if vsub == 1 else "vertex_mode")
			var v_lbl := HFTranslationType.t("Edge" if vsub == 1 else "Vertex")
			var cnt := int(state.get("edge_sel_count", 0) if vsub == 1 else state.get("vertex_sel_count", 0))
			_mode_chip.text = str(cnt) if cnt > 0 else ""
			_mode_chip.tooltip_text = v_lbl if cnt <= 0 else "%s (%d)" % [v_lbl, cnt]
		Context.PAINT:
			_mode_chip.text = HFTranslationType.t("Sculpt")
		Context.BLEND_PAINT:
			_mode_chip.icon = HFShapeIconsType.get_hud_icon("blend_brush")
			_mode_chip.text = ""
			_mode_chip.tooltip_text = HFTranslationType.t("Blend Paint (T)")
		Context.CUT:
			var base_chip := HFTranslationType.t("Knife Cut")
			_mode_chip.icon = _get_knife_icon()
			_mode_chip.text = ""
			_mode_chip.tooltip_text = base_chip
		Context.OBJECT_STAMP:
			_mode_chip.text = str(state.get("object_stamp_label", HFTranslationType.t("Place")))
		Context.INSET:
			_mode_chip.text = HFTranslationType.t("Inset")
		Context.ARRAY_MODAL:
			_mode_chip.icon = HFShapeIconsType.get_hud_icon("array")
			_mode_chip.text = HFTranslationType.t("Array")
			_mode_chip.tooltip_text = HFTranslationType.t("Array 2.0 (Drag: grid-step · Shift: fine · Ctrl+Wheel: count · Tab/F9: precision · X/Y/Z: axis · R: relative · 1/2: mode · Enter/LMB: confirm · Esc/RMB: cancel)")
		_:
			_mode_chip.text = ""
	if _mode_chip.text != "":
		_mode_chip.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_mode_chip.remove_meta("hf_hud_style_key")
	HFEditorTheme.style_hud_button(_mode_chip, _base_control, self, "chip")


func _update_dynamic_content(state: Dictionary) -> void:
	var snap_val := float(state.get("grid_snap_size", _last_nonzero_snap))
	var snap_on := bool(state.get("grid_snap_enabled", snap_val > 0.0))
	if snap_val > 0.0:
		_last_nonzero_snap = snap_val
	_sync_snap_buttons(snap_val, snap_on)

	if _context == Context.VERTEX_EDIT:
		var vsec = _sections.get(Context.VERTEX_EDIT)
		if vsec:
			var sub_mode := int(state.get("vertex_sub_mode", 0))
			var is_edge := sub_mode == 1
			var v_cnt := int(state.get("vertex_sel_count", 0))
			var e_cnt := int(state.get("edge_sel_count", 0))
			var merge_b := vsec.get_node_or_null("VtxMergeBtn") as Button
			var dissolve_b := vsec.get_node_or_null("VtxDissolveBtn") as Button
			var split_b := vsec.get_node_or_null("VtxSplitBtn") as Button
			var connect_b := vsec.get_node_or_null("VtxConnectBtn") as Button
			var loop_b := vsec.get_node_or_null("VtxLoopCutBtn") as Button
			var bevel_b := vsec.get_node_or_null("VtxBevelBtn") as Button
			if merge_b:
				merge_b.visible = true
				var need_m := (e_cnt < 1) if is_edge else (v_cnt < 2)
				_set_reason(
					merge_b,
					HFTranslationType.t("Select 2 edges or 1 edge to merge" if is_edge else "Select at least 2 vertices") if need_m else ""
				)
			var auto_merge_b := vsec.get_node_or_null("VtxAutoMergeBtn") as Button
			if auto_merge_b:
				var am_on := bool(state.get("vertex_auto_merge", false))
				auto_merge_b.set_pressed_no_signal(am_on)
				HFEditorTheme.style_hud_button(auto_merge_b, _base_control, self, "active" if am_on else "normal")
			if connect_b:
				connect_b.visible = not is_edge
				_set_reason(connect_b, HFTranslationType.t("Select 2 vertices on the same face") if v_cnt < 2 else "")
			if split_b:
				split_b.visible = is_edge
				_set_reason(split_b, HFTranslationType.t("Select at least 1 edge") if e_cnt < 1 else "")
			if loop_b:
				loop_b.visible = is_edge
			if dissolve_b:
				var need_d := (e_cnt < 1) if is_edge else (v_cnt < 1)
				_set_reason(
					dissolve_b,
					HFTranslationType.t("Select an edge to erase" if is_edge else "Select a vertex to erase") if need_d else ""
				)
			if bevel_b:
				var need_b := (e_cnt < 1) if is_edge else (v_cnt < 1)
				_set_reason(
					bevel_b,
					HFTranslationType.t("Select an edge to bevel" if is_edge else "Select a vertex to bevel") if need_b else ""
				)
		return

	if _context == Context.CUT:
		var csec = _sections.get(Context.CUT)
		if csec:
			var nk_box := csec.get_node_or_null("KnifeKeepBox") as Control
			if nk_box:
				nk_box.visible = true
				var nk_val := int(state.get("knife_keep", 0))
				for i in range(3):
					var nkbtn := nk_box.find_child("KnifeKeepBtn%d" % i, true, false) as Button
					if nkbtn:
						nkbtn.set_pressed_no_signal(i == nk_val)
						HFEditorTheme.style_hud_button(nkbtn, _base_control, self, "active" if i == nk_val else "normal")
			var ang_snap := int(state.get("knife_angle_snap", 15))
			var ang_btn := csec.get_node_or_null("KnifeAngleSnapBtn") as Button
			if ang_btn:
				ang_btn.text = ("∠ " + HFTranslationType.t("Free")) if ang_snap <= 0 else ("∠ %d°" % ang_snap)
				ang_btn.remove_meta("hf_hud_style_key")
				HFEditorTheme.style_hud_button(ang_btn, _base_control, self, "active" if ang_snap > 0 else "normal")
			var cross_on := bool(state.get("knife_cross_brush", false))
			var cross_btn := csec.get_node_or_null("KnifeCrossBrushBtn") as Button
			if cross_btn:
				cross_btn.visible = true
				cross_btn.set_pressed_no_signal(cross_on)
				HFEditorTheme.style_hud_button(cross_btn, _base_control, self, "active" if cross_on else "normal")
			var kn_apply := csec.get_node_or_null("KnifeApplyBtn") as Button
			if kn_apply:
				kn_apply.disabled = int(state.get("knife_points", 0)) < 2
		return
	if _context == Context.BLEND_PAINT:
		_sync_blend_density_visibility()
		var bsec = _sections.get(Context.BLEND_PAINT)
		if bsec:
			var active_ch := int(state.get("blend_paint_channel", 1))
			var slot_texs: Variant = state.get("blend_paint_slot_textures", [])
			var slot_names: Variant = state.get("blend_paint_slot_names", [])
			var ch_labels := ["Base", "R", "G", "B"]
			for i in range(4):
				var cbtn := bsec.find_child("BlendChBtn%d" % i, true, false) as Button
				if cbtn:
					cbtn.set_pressed_no_signal(i == active_ch)
					HFEditorTheme.style_hud_button(
						cbtn, _base_control, self, "active" if i == active_ch else "normal"
					)
					var sname := str((slot_names as Array)[i]) if (slot_names is Array and i < (slot_names as Array).size()) else ""
					if sname != "" and sname != "(empty)":
						cbtn.tooltip_text = "%d · %s (%s)" % [i + 1, sname, HFTranslationType.t(ch_labels[i])]
					else:
						cbtn.tooltip_text = "%d · %s" % [i + 1, HFTranslationType.t(ch_labels[i])]
				var tex: Texture2D = ((slot_texs as Array)[i] as Texture2D) if (slot_texs is Array and i < (slot_texs as Array).size() and (slot_texs as Array)[i] is Texture2D) else null
				if i < _blend_ch_swatches.size() and is_instance_valid(_blend_ch_swatches[i]):
					_blend_ch_swatches[i].texture = tex
					var sframe := _blend_ch_swatches[i].get_parent() as Control
					if sframe != null and is_instance_valid(sframe):
						sframe.visible = tex != null
					else:
						_blend_ch_swatches[i].visible = tex != null
				if i < _blend_ch_dots.size() and is_instance_valid(_blend_ch_dots[i]):
					_blend_ch_dots[i].visible = tex == null
			_blend_syncing = true
			_sync_blend_readouts_in_place(
				float(state.get("blend_paint_radius", 1.5)),
				float(state.get("blend_paint_strength", 0.65))
			)
			_blend_syncing = false
			var l_btn := bsec.get_node_or_null("BlendLockBtn") as Button
			if l_btn:
				var l_on := bool(state.get("blend_paint_lock_single", false))
				l_btn.set_pressed_no_signal(l_on)
				HFEditorTheme.style_hud_button(
					l_btn, _base_control, self, "active" if l_on else "normal"
				)
			var p_btn := bsec.get_node_or_null("BlendWeightsBtn") as Button
			if p_btn:
				var p_on := bool(state.get("blend_paint_weight_preview", false))
				p_btn.set_pressed_no_signal(p_on)
				HFEditorTheme.style_hud_button(
					p_btn, _base_control, self, "active" if p_on else "normal"
				)
		return
	if _context == Context.INSET:
		var isec = _sections.get(Context.INSET)
		if isec:
			var lbl = isec.get_node_or_null("InsetHudLabel") as Label
			if lbl:
				lbl.text = str(state.get("inset_hud_text", HFTranslationType.t("Inset")))
			var cbtn = isec.get_node_or_null("InsetConvexBtn") as Button
			if cbtn:
				cbtn.set_pressed_no_signal(bool(state.get("inset_split_convex", true)))
		return
	if _context == Context.ARRAY_MODAL:
		var asec = _sections.get(Context.ARRAY_MODAL)
		if asec:
			var a_mode := int(state.get("array_modal_mode", 0))
			for mi in range(2):
				var mb := asec.find_child("ArrayModeBtn%d" % mi, true, false) as Button
				if mb:
					mb.set_pressed_no_signal(mi == a_mode)
					HFEditorTheme.style_hud_button(
						mb, _base_control, self, "active" if mi == a_mode else "normal"
					)
			var a_axis := int(state.get("array_modal_axis", 0))
			for ai in range(3):
				var ab := asec.find_child("ArrayAxisBtn%d" % ai, true, false) as Button
				if ab:
					ab.set_pressed_no_signal(ai == a_axis)
					HFEditorTheme.style_hud_button(
						ab, _base_control, self, "active" if ai == a_axis else "normal"
					)
			var rbtn := asec.get_node_or_null("ArrayRelBtn") as Button
			if rbtn:
				var r_on := bool(state.get("array_modal_relative", true))
				rbtn.set_pressed_no_signal(r_on)
				HFEditorTheme.style_hud_button(
					rbtn, _base_control, self, "active" if r_on else "normal"
				)
			var clbl := asec.get_node_or_null("ArrayCountLabel") as Label
			if clbl:
				clbl.text = str(int(state.get("array_modal_count", 3)))
			var slbl := asec.get_node_or_null("ArraySummaryLabel") as Label
			if slbl:
				slbl.text = str(state.get("array_modal_summary", ""))
			var nbtn := asec.get_node_or_null("ArrayNumericBtn") as Button
			if nbtn:
				var n_on := bool(state.get("array_modal_numeric_open", false))
				nbtn.set_pressed_no_signal(n_on)
				HFEditorTheme.style_hud_button(
					nbtn, _base_control, self, "active" if n_on else "normal"
				)
		return
	if _context == Context.OBJECT_STAMP:
		var ssec = _sections.get(Context.OBJECT_STAMP)
		if ssec:
			var cb = ssec.get_node_or_null("StampContinuousBtn") as Button
			if cb:
				cb.set_pressed_no_signal(bool(state.get("object_stamp_continuous", false)))
			var ab = ssec.get_node_or_null("StampAlignBtn") as Button
			if ab:
				ab.set_pressed_no_signal(bool(state.get("object_stamp_align", false)))
			var rb = ssec.get_node_or_null("StampRandomYawBtn") as Button
			if rb:
				rb.set_pressed_no_signal(bool(state.get("object_stamp_random_yaw", false)))
			var rotb = ssec.get_node_or_null("StampRotateBtn") as Button
			if rotb:
				rotb.text = "%s (R): %d°" % [HFTranslationType.t("Rotate 90°"), int(state.get("object_stamp_yaw", 0.0))]
		return
	if _context == Context.ENTITY_SELECTED:
		var sec = _sections.get(Context.ENTITY_SELECTED)
		if sec:
			var io_btn = sec.get_node_or_null("EntityIOBtn") as Button
			if io_btn:
				var io_text: String = state.get("io_summary", "")
				io_btn.text = ("I/O · " + io_text) if io_text != "" else "I/O"
			var hl_btn = sec.get_node_or_null("HighlightBtn") as Button
			if hl_btn and state.has("highlight_connected"):
				hl_btn.set_pressed_no_signal(bool(state["highlight_connected"]))
			var pfb_more = sec.get_node_or_null("EntityMoreBtn") as Button
			if pfb_more:
				pfb_more.visible = str(state.get("prefab_source", "")) != ""

	if _context == Context.FACE_SELECTED:
		if state.has("texture_gizmo") and _tex_gizmo_btn:
			_tex_gizmo_btn.set_pressed_no_signal(bool(state["texture_gizmo"]))
		var fsec = _sections.get(Context.FACE_SELECTED)
		if fsec:
			var obtn := fsec.get_node_or_null("FaceOutlineOnlyBtn") as Button
			if obtn:
				var o_on := bool(state.get("face_outline_only", false))
				obtn.set_pressed_no_signal(o_on)
				HFEditorTheme.style_hud_button(
					obtn, _base_control, self, "active" if o_on else "normal"
				)

	if _context == Context.DRAW_IDLE:
		var sec = _sections.get(Context.DRAW_IDLE)
		if sec:
			var toggle = sec.get_node_or_null("OpToggle") as Button
			if toggle:
				var is_sub: bool = state.get("is_subtract", false)
				toggle.text = HFTranslationType.t("Cut" if is_sub else "Solid")
				toggle.set_meta("hf_hud_icon", "cut_through" if is_sub else "brush_mode")
				_apply_button_icon(toggle)
			_update_repeat_button(sec.get_node_or_null("RepeatBtn") as Button, state)
			var dof_btn := sec.get_node_or_null("DrawOnFaceBtn") as Button
			if dof_btn:
				dof_btn.set_pressed_no_signal(bool(state.get("draw_on_face", false)))
			var pcount: int = state.get("pending_cut_count", 0)
			var show_cuts := pcount > 0
			for n in ["CutsSep", "CutsBadgeBtn", "ApplyCutsBtn", "CommitCutsBtn", "ClearCutsBtn"]:
				var child = sec.get_node_or_null(n)
				if child:
					child.visible = show_cuts
			if show_cuts:
				var badge = sec.get_node_or_null("CutsBadgeBtn") as Button
				if badge:
					badge.text = HFTranslationType.t("{count} pending").format({"count": pcount})
				var bake_dis: bool = state.get("bake_disabled", false)
				for n2 in ["ApplyCutsBtn", "CommitCutsBtn", "ClearCutsBtn"]:
					var btn = sec.get_node_or_null(n2) as Button
					if btn:
						_set_reason(btn, REASON_BAKING if bake_dis else "")
			_sync_sides_stepper(sec.get_node_or_null("DrawSidesBox"), state)

	if _context == Context.DRAGGING:
		var sec = _sections.get(Context.DRAGGING)
		if sec:
			var dim_btn = sec.get_node_or_null("DimChip") as Button
			if dim_btn:
				var dims: String = state.get("dimensions", "")
				dim_btn.text = dims if dims != "" else "..."
			var ct_btn = sec.get_node_or_null("CutThroughBtn") as Button
			if ct_btn:
				var show_ct := bool(state.get("is_subtract", false))
				ct_btn.visible = show_ct
				ct_btn.set_pressed_no_signal(bool(state.get("drag_cut_through", false)))
			_sync_sides_stepper(sec.get_node_or_null("DragSidesBox"), state)


func _sync_sides_stepper(box: Node, state: Dictionary) -> void:
	if not (box is Control):
		return
	var uses_sides := bool(state.get("draw_shape_uses_sides", false))
	(box as Control).visible = uses_sides
	if uses_sides:
		var val_lbl := box.get_node_or_null("SidesValLbl") as Label
		if val_lbl:
			val_lbl.text = str(int(state.get("draw_sides", 16)))


func _apply_dynamic_button_states(state: Dictionary) -> void:
	if _context == Context.DRAW_IDLE:
		var sec = _sections.get(Context.DRAW_IDLE)
		if sec:
			var toggle = sec.get_node_or_null("OpToggle") as Button
			if toggle:
				var is_sub := bool(state.get("is_subtract", false))
				HFEditorTheme.style_hud_button(toggle, _base_control, self, "warn" if is_sub else "active")
			var rep = sec.get_node_or_null("RepeatBtn") as Button
			if rep:
				HFEditorTheme.style_hud_button(
					rep, _base_control, self, "active" if bool(state.get("repeat_armed", false)) else "normal"
				)
			var cuts_badge = sec.get_node_or_null("CutsBadgeBtn") as Button
			if cuts_badge:
				HFEditorTheme.style_hud_button(cuts_badge, _base_control, self, "warn")
			var commit_btn = sec.get_node_or_null("CommitCutsBtn") as Button
			if commit_btn:
				HFEditorTheme.style_hud_button(commit_btn, _base_control, self, "ok")
	elif _context == Context.PAINT:
		var sec = _sections.get(Context.PAINT)
		if sec:
			var exit_paint = sec.get_node_or_null("ExitPaintBtn") as Button
			if exit_paint:
				HFEditorTheme.style_hud_button(exit_paint, _base_control, self, "close")
	elif _context == Context.DRAGGING:
		var sec = _sections.get(Context.DRAGGING)
		if sec:
			var dim_btn = sec.get_node_or_null("DimChip") as Button
			if dim_btn:
				HFEditorTheme.style_hud_button(dim_btn, _base_control, self, "active")
			var axis_lock := int(state.get("axis_lock", 0))
			for idx_pair in [["AxisXBtn", 1], ["AxisYBtn", 2], ["AxisZBtn", 3]]:
				var abtn = sec.get_node_or_null(idx_pair[0]) as Button
				if abtn:
					HFEditorTheme.style_hud_button(
						abtn, _base_control, self, "active" if axis_lock == idx_pair[1] else "normal"
					)
			var cancel_btn = sec.get_node_or_null("CancelDragBtn") as Button
			if cancel_btn:
				HFEditorTheme.style_hud_button(cancel_btn, _base_control, self, "close")
			var ct_btn = sec.get_node_or_null("CutThroughBtn") as Button
			if ct_btn:
				HFEditorTheme.style_hud_button(
					ct_btn,
					_base_control,
					self,
					"active" if bool(state.get("drag_cut_through", false)) else "normal"
				)
	elif _context == Context.VERTEX_EDIT:
		var sec = _sections.get(Context.VERTEX_EDIT)
		if sec:
			var exit_btn = sec.get_node_or_null("ExitVtxBtn") as Button
			if exit_btn:
				HFEditorTheme.style_hud_button(exit_btn, _base_control, self, "close")
	elif _context == Context.BRUSH_SELECTED:
		var sec = _sections.get(Context.BRUSH_SELECTED)
		if sec:
			var del_btn = sec.get_node_or_null("BrushDelBtn") as Button
			if del_btn:
				HFEditorTheme.style_hud_button(del_btn, _base_control, self, "danger")
	elif _context == Context.ENTITY_SELECTED:
		var sec = _sections.get(Context.ENTITY_SELECTED)
		if sec:
			var del_btn = sec.get_node_or_null("EntityDelBtn") as Button
			if del_btn:
				HFEditorTheme.style_hud_button(del_btn, _base_control, self, "danger")


func _update_repeat_button(button: Button, state: Dictionary) -> void:
	if button == null:
		return
	var label := str(state.get("repeat_label", ""))
	_set_reason(button, REASON_NOTHING_DRAWN if label == "" else "")
	button.text = label if label != "" else HFTranslationType.t("Repeat")
	button.icon = (
		HFShapeIconsType.get_icon(str(state.get("repeat_shape", ""))) if label != "" else null
	)


func _open_bool_menu(anchor: Button) -> void:
	if _menu_backdrop == null or _menu_vbox == null:
		return
	if _menu_backdrop.visible and _menu_mode == "bool":
		_close_overlay_menu()
		return
	_clear_menu_items()
	_bool_actions.clear()
	_menu_mode = "bool"
	var items := [
		["Carve", "carve"],
		["Merge Brushes", "merge"],
		["Intersect", "intersect"],
		["Hull of Selection", "hull"],
		["Clip to Face Plane", "clip_to_face"],
		["Flip", "flip_selection"],
		["Extrude Down", "extrude_down"],
	]
	for idx in range(items.size()):
		_append_menu_button(HFTranslationType.t(items[idx][0]), idx, "bool")
		_bool_actions.append(items[idx][1])
	_popup_above_button(anchor)


func _on_bool_menu_id(id: int) -> void:
	if id >= 0 and id < _bool_actions.size():
		action_requested.emit(_bool_actions[id], [])


func _open_volume_menu(anchor: Button) -> void:
	if _menu_backdrop == null or _menu_vbox == null:
		return
	if _menu_backdrop.visible and _menu_mode == "volume":
		_close_overlay_menu()
		return
	_clear_menu_items()
	_volume_actions.clear()
	_menu_mode = "volume"
	var items := [
		["Trigger Once (trigger_once)", "trigger_once"],
		["Trigger Multiple (trigger_multiple)", "trigger_multiple"],
		["Clip (func_clip)", "func_clip"],
		["Player Clip (func_playerclip)", "func_playerclip"],
		["Monster Clip (func_monsterclip)", "func_monsterclip"],
		["Sky Volumes (func_sky)", "func_sky"],
		["Water Volumes (func_water)", "func_water"],
		["Ladder Volumes (func_ladder)", "func_ladder"],
		["Breakable (func_breakable)", "func_breakable"],
		["Zone Volume (func_zone)", "func_zone"],
		["Reverb Volume (func_reverb)", "func_reverb"],
		["World Brush (Clear Volume)", ""],
	]
	for idx in range(items.size()):
		if idx == 11:
			_menu_vbox.add_child(HSeparator.new())
		_append_menu_button(HFTranslationType.t(items[idx][0]), idx, "volume")
		_volume_actions.append(items[idx][1])
	_popup_above_button(anchor)


func _on_volume_menu_id(id: int) -> void:
	if id >= 0 and id < _volume_actions.size():
		action_requested.emit("set_volume_type", [_volume_actions[id]])


func _open_more_menu(anchor: Button) -> void:
	if _menu_backdrop == null or _menu_vbox == null:
		return
	if _menu_backdrop.visible and _menu_mode == "more":
		_close_overlay_menu()
		return
	_clear_menu_items()
	_more_entries.clear()
	_menu_mode = "more"
	match _context:
		Context.DRAW_IDLE:
			_add_more_item("Box", "shape_box")
			_add_more_item("Cylinder", "shape_cylinder")
			_add_more_item("Sphere", "shape_sphere")
			_add_more_item("Cone", "shape_cone")
		Context.BRUSH_SELECTED:
			_add_more_check("Bake Preview", "bake_preview_toggle", bool(_last_state.get("bake_preview_active", false)))
			_append_menu_separator()
			_add_more_item("Save selection as Prefab", "quick_save_prefab")
			_add_more_item("Save as Live-Linked Prefab", "quick_save_linked_prefab")
			if str(_last_state.get("prefab_source", "")) != "":
				_append_menu_separator()
				_add_more_item("Cycle Variant", "cycle_variant")
				_add_more_item("Push changes to prefab source", "push_to_source")
				_add_more_item("Propagate source to all linked instances", "propagate_prefab")
				_add_more_item("Select every copy of this prefab", "select_linked_copies")
				_add_more_item("Unlink prefab copy", "unlink_prefab_copy")
				_add_more_item("Discard prefab changes", "discard_prefab_changes")
			if str(_last_state.get("structure_type", "")) != "":
				_append_menu_separator()
				_add_more_item("Update Structure", "update_structure")
				_add_more_item("Detach Structure", "detach_structure")
			_append_menu_separator()
			_add_more_item("Select Similar", "select_similar")
			_add_more_item("Select All", "select_all")
			_add_more_item("Selection Filters", "selection_filter")
			_add_more_item("Reset Rotation", "reset_rotation")
		Context.FACE_SELECTED:
			_add_more_item("UV Left", "justify_left")
			_add_more_item("UV Right", "justify_right")
			_add_more_item("UV Top", "justify_top")
			_add_more_item("UV Bottom", "justify_bottom")
			_append_menu_separator()
			_add_more_item("Apply Last Texture", "apply_last_texture")
			_add_more_item("Select Similar faces", "select_similar")
		Context.VERTEX_EDIT:
			_add_more_item("Clip to Convex Hull", "vertex_clip_convex")
			_add_more_item("Force Slice through 2 Vertices", "vertex_force_slice")
			_append_menu_separator()
			_add_more_item("Knife Cut", "knife_tool")
		Context.ENTITY_SELECTED:
			if str(_last_state.get("prefab_source", "")) != "":
				_add_more_item("Cycle Variant", "cycle_variant")
				_add_more_item("Push changes to prefab source", "push_to_source")
				_add_more_item("Propagate source to all linked instances", "propagate_prefab")
				_add_more_item("Select every copy of this prefab", "select_linked_copies")
				_add_more_item("Unlink prefab copy", "unlink_prefab_copy")
				_add_more_item("Discard prefab changes", "discard_prefab_changes")
	if _more_entries.is_empty():
		_menu_mode = ""
		return
	_popup_above_button(anchor)


func _add_more_item(label: String, action: String) -> void:
	var id := _more_entries.size()
	_append_menu_button(HFTranslationType.t(label), id, "more")
	_more_entries.append({"action": action, "toggle": false, "checked": false})


func _add_more_check(label: String, action: String, checked: bool) -> void:
	var id := _more_entries.size()
	_append_menu_button(HFTranslationType.t(label), id, "more", checked, true)
	_more_entries.append({"action": action, "toggle": true, "checked": checked})


func _on_more_menu_id(id: int) -> void:
	if id < 0 or id >= _more_entries.size():
		return
	var entry: Dictionary = _more_entries[id]
	var action: String = entry["action"]
	if bool(entry["toggle"]):
		action_requested.emit(action, [not bool(entry["checked"])])
	else:
		action_requested.emit(action, [])


func _popup_above_button(anchor: Button) -> void:
	if _menu_backdrop == null or _menu_panel == null or anchor == null:
		return
	var host := get_parent()
	if host and is_instance_valid(host):
		if _menu_backdrop.get_parent() != host:
			if _menu_backdrop.get_parent():
				_menu_backdrop.get_parent().remove_child(_menu_backdrop)
			host.add_child(_menu_backdrop)
		_menu_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
		_menu_backdrop.offset_left = 0.0
		_menu_backdrop.offset_top = 0.0
		_menu_backdrop.offset_right = 0.0
		_menu_backdrop.offset_bottom = 0.0
		_menu_backdrop.move_to_front()
	if _base_control and _base_control.theme:
		_menu_panel.theme = _base_control.theme
	_menu_panel.add_theme_stylebox_override(
		"panel", HFEditorTheme.make_hud_surface_stylebox(_base_control, self, 8, 0.90)
	)
	_menu_panel.reset_size()
	var m_size := _menu_panel.get_combined_minimum_size()
	var host_rect := (host as Control).get_global_rect() if host is Control else get_global_rect()
	var anchor_rect := anchor.get_global_rect()
	var local_x := anchor_rect.position.x - host_rect.position.x
	var local_y := anchor_rect.position.y - host_rect.position.y - m_size.y - 6.0
	local_x = clampf(local_x, 8.0, maxf(8.0, host_rect.size.x - m_size.x - 8.0))
	local_y = clampf(local_y, 8.0, maxf(8.0, host_rect.size.y - m_size.y - 8.0))
	_menu_panel.position = Vector2(local_x, local_y)
	_menu_panel.size = m_size
	_menu_backdrop.visible = true


func _update_auto_hint(state: Dictionary) -> void:
	var mode: int = state.get("input_mode", 0)
	var tool_id: int = state.get("tool", 0)
	if mode == 1 and tool_id == 0:
		var is_sub: bool = state.get("is_subtract", false)
		if is_sub:
			_show_auto_hint("Drawing cut brushes", "Switch to Solid", "toggle_add")
		else:
			_show_auto_hint("Drawing solid brushes", "Switch to Cut", "toggle_subtract")
		return
	_hide_auto_hint()


func _show_auto_hint(text: String, btn_text: String, action: String) -> void:
	_auto_hint_label.text = HFTranslationType.t(text)
	_auto_hint_btn.text = HFTranslationType.t(btn_text)
	_auto_hint_action = action
	if not _auto_hint_bar.visible:
		_auto_hint_bar.visible = true
		if _auto_hint_tween and _auto_hint_tween.is_valid():
			_auto_hint_tween.kill()
		if HFAccessibility.reduce_motion():
			_auto_hint_bar.modulate = Color(1, 1, 1, 1)
			return
		_auto_hint_bar.modulate = Color(1, 1, 1, 0)
		_auto_hint_tween = create_tween()
		_auto_hint_tween.tween_property(_auto_hint_bar, "modulate:a", 1.0, 0.16)


func _hide_auto_hint() -> void:
	if _auto_hint_bar.visible:
		_auto_hint_bar.visible = false
		if _auto_hint_tween and _auto_hint_tween.is_valid():
			_auto_hint_tween.kill()


func _on_auto_hint_action() -> void:
	operation_toggle_requested.emit()
	_hide_auto_hint()


func _on_material_thumb(index: int) -> void:
	if index < _favorite_materials.size():
		var mat_idx: int = _favorite_materials[index].get("index", -1)
		if mat_idx >= 0:
			material_quick_apply.emit(mat_idx)


func _refresh_material_thumbs() -> void:
	for i in range(_material_thumbs.size()):
		var btn := _material_thumbs[i]
		if i < _favorite_materials.size():
			var info = _favorite_materials[i]
			btn.text = str(i + 1)
			var unnamed := HFTranslationType.t("Material {number}")
			var shown_name: String = info.get(
				"name", unnamed.format({"number": info.get("index", i)})
			)
			btn.tooltip_text = HFTranslationType.t("Apply: {material} ({keys})").format(
				{"material": shown_name, "keys": _chords("{apply_favorite_%d}" % (i + 1))}
			)
			btn.visible = true
		else:
			btn.visible = false
	_update_favorites_strip()


func _update_favorites_strip() -> void:
	if not _favorites_strip:
		return
	_favorites_strip.visible = (
		(_context == Context.FACE_SELECTED or _context == Context.BRUSH_SELECTED)
		and not _favorite_materials.is_empty()
	)


func _sync_snap_buttons(snap_val: float, snap_on: bool) -> void:
	var label_txt := (HFTranslationType.t("Off") if not snap_on else String.num(snap_val, 3)) + " ▾"
	for path_info in [[Context.BRUSH_SELECTED, "BrushSnapGridBtn"], [Context.VERTEX_EDIT, "VtxSnapGridBtn"]]:
		var sec = _sections.get(path_info[0])
		if sec == null:
			continue
		var btn := sec.get_node_or_null(path_info[1]) as Button
		if btn:
			btn.text = label_txt
			btn.remove_meta("hf_hud_style_key")
			var is_open := _menu_backdrop != null and _menu_backdrop.visible and _menu_mode == "snap" and _snap_popover_anchor == btn
			var variant := "active" if is_open else ("normal" if snap_on else "chip")
			HFEditorTheme.style_hud_button(btn, _base_control, self, variant)


func _grid_snap_slider_step() -> float:
	var s := DEFAULT_SNAP_SLIDER_STEP
	if _user_prefs != null and _user_prefs.has_method("get_pref"):
		s = float(_user_prefs.get_pref("grid_snap_slider_step", DEFAULT_SNAP_SLIDER_STEP))
	return clampf(s, 0.01, 1.0)


func _grid_snap_presets() -> Array[float]:
	if _user_prefs != null and _user_prefs.has_method("get_pref"):
		var raw := str(_user_prefs.get_pref("grid_snap_presets", ""))
		if raw.strip_edges() != "":
			return _user_prefs_script().parse_grid_snap_presets(raw)
	return DEFAULT_SNAP_PRESETS.duplicate()


func _snap_slider_max() -> float:
	var presets := _grid_snap_presets()
	return maxf(4.0, presets[presets.size() - 1]) if not presets.is_empty() else 4.0


func _on_snap_button_gui_input(event: InputEvent, btn: Button) -> void:
	if not _consume_wheel_event(btn, event):
		return
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return
	var dir := 0
	if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
		dir = 1
	elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		dir = -1
	else:
		return
	var presets := _grid_snap_presets()
	if presets.is_empty():
		return
	var cur := float(_last_state.get("grid_snap_size", _last_nonzero_snap))
	if cur <= 0.0:
		cur = _last_nonzero_snap
	var next_val := _cycle_preset_value(cur, presets, dir)
	_apply_snap_value_in_place(next_val, true)


static func _cycle_preset_value(cur: float, presets: Array[float], dir: int) -> float:
	if presets.is_empty():
		return cur
	for i in range(presets.size()):
		if absf(presets[i] - cur) <= 0.0005:
			return presets[clampi(i + dir, 0, presets.size() - 1)]
	if dir > 0:
		for p in presets:
			if p > cur + 0.0005:
				return p
		return presets[presets.size() - 1]
	for i in range(presets.size() - 1, -1, -1):
		if presets[i] < cur - 0.0005:
			return presets[i]
	return presets[0]


func _open_snap_popover(anchor: Button) -> void:
	if _menu_backdrop == null or _menu_vbox == null or anchor == null:
		return
	if _menu_backdrop.visible and _menu_mode == "snap":
		_close_overlay_menu()
		return
	_snap_popover_anchor = anchor
	_clear_menu_items()
	_snap_preset_buttons.clear()
	_snap_slider_dragging = false
	_menu_mode = "snap"
	_snap_popover_syncing = true

	var cur_val := float(_last_state.get("grid_snap_size", _last_nonzero_snap))
	var snap_on := bool(_last_state.get("grid_snap_enabled", cur_val > 0.0))
	if cur_val > 0.0:
		_last_nonzero_snap = cur_val
	var shown_val := cur_val if snap_on else _last_nonzero_snap
	var step := _grid_snap_slider_step()
	var presets := _grid_snap_presets()
	var max_v := maxf(4.0, presets[presets.size() - 1])

	var container := VBoxContainer.new()
	container.custom_minimum_size.x = 248.0
	container.add_theme_constant_override("separation", 7)
	_menu_vbox.add_child(container)

	# Top row: icon + title + readout + master switch
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 6)
	container.add_child(top)

	var ic_rect := TextureRect.new()
	ic_rect.texture = HFShapeIconsType.get_hud_icon("snap_grid")
	ic_rect.custom_minimum_size = Vector2(14, 14)
	ic_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ic_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	ic_rect.modulate = HFEditorTheme.get_editor_color(_base_control, self, "accent_color", Color(0.3, 0.6, 1.0))
	ic_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(ic_rect)

	var title_lbl := Label.new()
	title_lbl.text = HFTranslationType.t("Grid Snap")
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title_lbl)

	var val_lbl := Label.new()
	val_lbl.name = "SnapValLbl"
	val_lbl.text = "%sm" % String.num(shown_val, 3) if snap_on else HFTranslationType.t("Off")
	_snap_val_lbl = val_lbl
	top.add_child(val_lbl)

	var master := CheckButton.new()
	master.name = "SnapMasterToggle"
	master.button_pressed = snap_on
	master.focus_mode = Control.FOCUS_NONE
	master.toggled.connect(_on_snap_master_toggled)
	_snap_master = master
	top.add_child(master)

	# Middle row: - / Slider / +
	var sl_row := HBoxContainer.new()
	sl_row.add_theme_constant_override("separation", 4)
	container.add_child(sl_row)

	var dec_btn := Button.new()
	dec_btn.text = "−"
	dec_btn.custom_minimum_size = Vector2(24, 24)
	HFEditorTheme.style_hud_button(dec_btn, _base_control, self, "chip")
	dec_btn.pressed.connect(_on_snap_step_delta.bind(-1))
	sl_row.add_child(dec_btn)

	var slider := HSlider.new()
	slider.name = "SnapStepSlider"
	slider.min_value = step
	slider.max_value = max_v
	slider.step = step
	slider.scrollable = true
	slider.mouse_filter = Control.MOUSE_FILTER_STOP
	slider.value = clampf(shown_val, step, max_v)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.focus_mode = Control.FOCUS_NONE
	slider.drag_started.connect(func(): _snap_slider_dragging = true)
	slider.drag_ended.connect(func(_changed: bool):
		_snap_slider_dragging = false
		_refresh_snap_popover_in_place(
			float(_last_state.get("grid_snap_size", _last_nonzero_snap)),
			bool(_last_state.get("grid_snap_enabled", true))
		)
	)
	slider.value_changed.connect(_on_snap_slider_changed)
	slider.gui_input.connect(_on_snap_slider_gui_input.bind(slider))
	HFEditorTheme.style_hud_slider(slider, _base_control, self)
	_snap_slider = slider
	sl_row.add_child(slider)

	var inc_btn := Button.new()
	inc_btn.text = "+"
	inc_btn.custom_minimum_size = Vector2(24, 24)
	HFEditorTheme.style_hud_button(inc_btn, _base_control, self, "chip")
	inc_btn.pressed.connect(_on_snap_step_delta.bind(1))
	sl_row.add_child(inc_btn)

	# Quick presets
	var presets_row := HBoxContainer.new()
	presets_row.add_theme_constant_override("separation", 3)
	container.add_child(presets_row)
	for p in presets:
		var pb := Button.new()
		pb.text = String.num(p, 3)
		pb.set_meta("hf_snap_preset_val", float(p))
		pb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pb.custom_minimum_size.y = 22
		var is_cur := snap_on and absf(cur_val - p) <= 0.0005
		HFEditorTheme.style_hud_button(pb, _base_control, self, "active" if is_cur else "chip")
		pb.pressed.connect(_on_snap_preset_clicked.bind(float(p)))
		presets_row.add_child(pb)
		_snap_preset_buttons.append(pb)

	container.add_child(HSeparator.new())

	# Bottom immediate actions
	var in_vertex := _context == Context.VERTEX_EDIT
	var pos_btn := Button.new()
	pos_btn.text = HFTranslationType.t("Snap Position to Grid") + " (Shift+S)"
	pos_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	pos_btn.custom_minimum_size.y = 24
	HFEditorTheme.style_hud_button(pos_btn, _base_control, self, "normal")
	pos_btn.pressed.connect(_on_snap_action_clicked.bind("vertex_snap_to_grid" if in_vertex else "snap_to_grid"))
	container.add_child(pos_btn)

	var vert_btn := Button.new()
	vert_btn.text = HFTranslationType.t("Snap Size & Vertices")
	vert_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	vert_btn.custom_minimum_size.y = 24
	vert_btn.visible = not in_vertex
	HFEditorTheme.style_hud_button(vert_btn, _base_control, self, "normal")
	vert_btn.pressed.connect(_on_snap_action_clicked.bind("snap_brush_vertices_to_grid"))
	container.add_child(vert_btn)

	var ga_btn := Button.new()
	ga_btn.text = HFTranslationType.t("Align Grid to Selection")
	ga_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	ga_btn.custom_minimum_size.y = 24
	ga_btn.set_meta("hf_hud_icon", "grid_align_sel")
	ga_btn.add_theme_constant_override("icon_max_width", HFEditorTheme.HUD_ICON_SIZE)
	_apply_button_icon(ga_btn)
	HFEditorTheme.style_hud_button(ga_btn, _base_control, self, "normal")
	ga_btn.pressed.connect(_on_snap_action_clicked.bind("grid_align"))
	container.add_child(ga_btn)

	_snap_popover_syncing = false
	_popup_above_button(anchor)
	_sync_snap_buttons(cur_val if snap_on else 0.0, snap_on)


func _open_align_popover(anchor: Button) -> void:
	if _menu_backdrop == null or _menu_vbox == null or anchor == null:
		return
	if _menu_backdrop.visible and _menu_mode == "align":
		_close_overlay_menu()
		return
	_clear_menu_items()
	_menu_mode = "align"
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	_menu_vbox.add_child(header)
	var title := Label.new()
	title.text = HFTranslationType.t("Align & Distribute")
	title.add_theme_font_size_override("font_size", HFEditorTheme.HUD_FONT_SIZE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var basis_tray := PanelContainer.new()
	basis_tray.set_meta("hf_segmented_tray", true)
	basis_tray.add_theme_stylebox_override("panel", HFEditorTheme.make_hud_segmented_tray_stylebox(_base_control, self))
	header.add_child(basis_tray)
	var basis_row := HBoxContainer.new()
	basis_row.add_theme_constant_override("separation", 2)
	basis_tray.add_child(basis_row)
	for pair in [["bounds", "Bounds"], ["active", "Active"]]:
		var bb := Button.new()
		bb.text = HFTranslationType.t(pair[1])
		bb.set_meta("hf_in_tray", true)
		bb.toggle_mode = true
		bb.button_pressed = (_align_basis == pair[0])
		HFEditorTheme.style_hud_button(bb, _base_control, self, "active" if _align_basis == pair[0] else "normal")
		bb.pressed.connect(func():
			_align_basis = pair[0]
			_menu_mode = ""
			_open_align_popover(anchor)
		)
		basis_row.add_child(bb)
	_menu_vbox.add_child(HSeparator.new())
	var axis_specs := [
		[0, "X", Color(0.90, 0.28, 0.30), "x"],
		[1, "Y", Color(0.19, 0.64, 0.42), "y"],
		[2, "Z", Color(0.23, 0.51, 0.96), "z"],
	]
	for spec in axis_specs:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		_menu_vbox.add_child(row)
		var dot := ColorRect.new()
		dot.color = spec[2]
		dot.custom_minimum_size = Vector2(7, 7)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(dot)
		var lbl := Label.new()
		lbl.text = spec[1]
		lbl.custom_minimum_size.x = 16.0
		lbl.add_theme_font_size_override("font_size", HFEditorTheme.HUD_FONT_SIZE)
		row.add_child(lbl)
		var ax_idx: int = spec[0]
		var ax_key: String = spec[3]
		var ops := [
			["min", "align_%s_min" % ax_key, "%s Min" % spec[1]],
			["center", "align_%s_center" % ax_key, "%s Center" % spec[1]],
			["max", "align_%s_max" % ax_key, "%s Max" % spec[1]],
			["distribute", "dist_%s" % ax_key, "%s Distribute" % spec[1]],
		]
		for oi in range(ops.size()):
			if oi == 3:
				_add_sep(row)
			var op_id: String = ops[oi][0]
			var ib := Button.new()
			ib.set_meta("hf_hud_icon", ops[oi][1])
			ib.set_meta("hf_icon_only", true)
			ib.tooltip_text = HFTranslationType.t(ops[oi][2])
			_apply_button_icon(ib)
			HFEditorTheme.style_hud_button(ib, _base_control, self, "normal")
			ib.mouse_entered.connect(func(): transform_preview_requested.emit("align", [ax_idx, op_id, _align_basis]))
			ib.mouse_exited.connect(func(): transform_preview_requested.emit("clear", []))
			ib.pressed.connect(func():
				_close_overlay_menu()
				action_requested.emit("align_objects", [ax_idx, op_id, _align_basis])
			)
			row.add_child(ib)
	_popup_above_button(anchor)


func _open_flatten_popover(anchor: Button) -> void:
	if _menu_backdrop == null or _menu_vbox == null or anchor == null:
		return
	if _menu_backdrop.visible and _menu_mode == "flatten":
		_close_overlay_menu()
		return
	_clear_menu_items()
	_menu_mode = "flatten"
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	_menu_vbox.add_child(header)
	var title := Label.new()
	title.text = HFTranslationType.t("Flatten Axis")
	title.add_theme_font_size_override("font_size", HFEditorTheme.HUD_FONT_SIZE)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var tray := PanelContainer.new()
	tray.set_meta("hf_segmented_tray", true)
	tray.add_theme_stylebox_override("panel", HFEditorTheme.make_hud_segmented_tray_stylebox(_base_control, self))
	header.add_child(tray)
	var trow := HBoxContainer.new()
	trow.add_theme_constant_override("separation", 2)
	tray.add_child(trow)
	for pair in [["avg", "Avg"], ["min", "Min"], ["max", "Max"]]:
		var tb := Button.new()
		tb.text = HFTranslationType.t(pair[1])
		tb.set_meta("hf_in_tray", true)
		tb.toggle_mode = true
		tb.button_pressed = (_flatten_target == pair[0])
		HFEditorTheme.style_hud_button(tb, _base_control, self, "active" if _flatten_target == pair[0] else "normal")
		tb.pressed.connect(func():
			_flatten_target = pair[0]
			_menu_mode = ""
			_open_flatten_popover(anchor)
		)
		trow.add_child(tb)
	_menu_vbox.add_child(HSeparator.new())
	var frow := HBoxContainer.new()
	frow.add_theme_constant_override("separation", 4)
	_menu_vbox.add_child(frow)
	for spec in [[0, "X"], [1, "Y"], [2, "Z"]]:
		var ax_i: int = spec[0]
		var fb := Button.new()
		fb.text = HFTranslationType.t("Flatten %s" % spec[1])
		HFEditorTheme.style_hud_button(fb, _base_control, self, "chip")
		fb.mouse_entered.connect(func(): transform_preview_requested.emit("flatten", [ax_i, _flatten_target]))
		fb.mouse_exited.connect(func(): transform_preview_requested.emit("clear", []))
		fb.pressed.connect(func():
			_close_overlay_menu()
			action_requested.emit("flatten_vertices", [ax_i, _flatten_target])
		)
		frow.add_child(fb)
	_popup_above_button(anchor)


func _on_snap_slider_gui_input(event: InputEvent, slider: HSlider) -> void:
	if not _consume_wheel_event(slider, event):
		return
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return
	if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
		_on_snap_step_delta(1)
	elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		_on_snap_step_delta(-1)


func _refresh_snap_popover_in_place(val: float, snap_on: bool) -> void:
	var shown := val if (snap_on and val > 0.0) else _last_nonzero_snap
	if _snap_val_lbl and is_instance_valid(_snap_val_lbl):
		_snap_val_lbl.text = "%sm" % String.num(shown, 3) if snap_on else HFTranslationType.t("Off")
	if _snap_master and is_instance_valid(_snap_master):
		_snap_master.set_pressed_no_signal(snap_on)
	if _snap_slider and is_instance_valid(_snap_slider) and not _snap_slider_dragging:
		_snap_slider.set_value_no_signal(clampf(shown, _snap_slider.min_value, _snap_slider.max_value))
	for pb in _snap_preset_buttons:
		if not is_instance_valid(pb):
			continue
		var pv := float(pb.get_meta("hf_snap_preset_val", -1.0))
		var is_cur := snap_on and absf(val - pv) <= 0.0005
		pb.remove_meta("hf_hud_style_key")
		HFEditorTheme.style_hud_button(pb, _base_control, self, "active" if is_cur else "chip")


func _apply_snap_value_in_place(val: float, enabled: bool) -> void:
	var next := val if enabled else 0.0
	if enabled and val > 0.0:
		_last_nonzero_snap = val
	_last_state["grid_snap_enabled"] = enabled
	_last_state["grid_snap_size"] = next
	_sync_snap_buttons(next, enabled)
	if _menu_backdrop and _menu_backdrop.visible and _menu_mode == "snap":
		_snap_popover_syncing = true
		_refresh_snap_popover_in_place(next, enabled)
		_snap_popover_syncing = false
	action_requested.emit("set_grid_snap", [next])


func _on_snap_master_toggled(enabled: bool) -> void:
	if _snap_popover_syncing:
		return
	_apply_snap_value_in_place(_last_nonzero_snap, enabled)


func _on_snap_slider_changed(val: float) -> void:
	if _snap_popover_syncing:
		return
	var step := _grid_snap_slider_step()
	var snapped_v := clampf(snappedf(val, step), step, _snap_slider_max())
	_apply_snap_value_in_place(snapped_v, true)


func _on_snap_step_delta(delta: int) -> void:
	var step := _grid_snap_slider_step()
	var cur := float(_last_state.get("grid_snap_size", _last_nonzero_snap))
	if cur <= 0.0:
		cur = _last_nonzero_snap
	var next_v := clampf(snappedf(cur + float(delta) * step, step), step, _snap_slider_max())
	_apply_snap_value_in_place(next_v, true)


func _on_snap_preset_clicked(val: float) -> void:
	_apply_snap_value_in_place(val, true)


func _on_snap_action_clicked(action: String) -> void:
	_close_overlay_menu()
	action_requested.emit(action, [])


static func _brushes(count: int) -> String:
	return HFTranslationType.tn("{count} brush", "{count} brushes", count).format({"count": count})


static func _faces(count: int) -> String:
	return HFTranslationType.tn("{count} face", "{count} faces", count).format({"count": count})


static func _entities(count: int) -> String:
	return HFTranslationType.tn("{count} entity", "{count} entities", count).format({"count": count})
