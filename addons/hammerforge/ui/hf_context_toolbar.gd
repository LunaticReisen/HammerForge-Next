@tool
extends PanelContainer
## Unified translucent bottom floating island over the 3D viewport.
## Absorbs all 7 contextual modes (Draw, Drag, Brush Select, Face Select,
## Vertex Edit, Paint, Entity) using native Godot EditorTheme tokens.

const HFKeymapType = preload("res://addons/hammerforge/hf_keymap.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFShapeIconsType = preload("res://addons/hammerforge/ui/hf_shape_icons.gd")
const HFCommandAvailabilityType = preload("res://addons/hammerforge/hf_command_availability.gd")
const HFAccessibility = preload("res://addons/hammerforge/hf_accessibility.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")

signal action_requested(action: String, args: Array)
signal operation_toggle_requested
signal material_quick_apply(index: int)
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
	OBJECT_STAMP,
	INSET,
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
var _popover_cb: Callable = Callable()
var _last_state: Dictionary = {}
var _grid_text := "0.5 · Y 0"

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
	_layout.add_child(_island)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 6)
	margin.add_theme_constant_override("margin_right", 6)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 4)
	_island.add_child(margin)

	_content = HBoxContainer.new()
	_content.add_theme_constant_override("separation", 4)
	_content.custom_minimum_size.y = 30
	margin.add_child(_content)

	_mode_chip = Button.new()
	_mode_chip.flat = true
	_mode_chip.focus_mode = Control.FOCUS_NONE
	_mode_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(_mode_chip)

	_mode_sep = VSeparator.new()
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
	_build_stamp_section()
	_build_inset_section()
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


func _close_overlay_menu() -> void:
	if _menu_backdrop and is_instance_valid(_menu_backdrop):
		_menu_backdrop.visible = false
	_menu_mode = ""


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
	for i in range(HFMaterialBrowserType.FAVORITE_SLOTS):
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
	toggle.add_theme_constant_override("icon_max_width", 16)
	toggle.set_meta("hf_icon_names", ["BoxMesh", "Edit"])
	toggle.set_meta("hf_tooltip_source", "Toggle Solid/Cut ({toggle_operation})")
	toggle.tooltip_text = _chords(toggle.get_meta("hf_tooltip_source"))
	toggle.pressed.connect(func(): operation_toggle_requested.emit())
	sec.add_child(toggle)

	_add_sep(sec)

	var grid_btn := Button.new()
	grid_btn.name = "GridBtn"
	grid_btn.text = _grid_text
	grid_btn.add_theme_constant_override("icon_max_width", 16)
	grid_btn.set_meta("hf_icon_names", ["Grid"])
	grid_btn.tooltip_text = HFTranslationType.t("Grid Snap & Build Parameters")
	grid_btn.pressed.connect(func():
		if _popover_cb.is_valid():
			_popover_cb.call()
	)
	sec.add_child(grid_btn)

	var repeat_btn := _add_tool_button(
		sec,
		"Repeat",
		"Repeat the last brush ({repeat_brush}): each click places one, Esc or right-click stops",
		"repeat_brush",
		["Loop", "Reload"]
	)
	repeat_btn.name = "RepeatBtn"
	repeat_btn.disabled = true

	var draw_face_btn := Button.new()
	draw_face_btn.name = "DrawOnFaceBtn"
	draw_face_btn.text = HFTranslationType.t("Draw on Face")
	draw_face_btn.toggle_mode = true
	draw_face_btn.add_theme_constant_override("icon_max_width", 16)
	draw_face_btn.set_meta("hf_icon_names", ["Grid", "Orientation"])
	draw_face_btn.tooltip_text = HFTranslationType.t("Draw directly on the hovered face or slope")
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
	cut_through_btn.tooltip_text = HFTranslationType.t("Cut-Through (Shift+Z)")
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
	dec_btn.custom_minimum_size = Vector2(20, 22)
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
	inc_btn.custom_minimum_size = Vector2(20, 22)
	inc_btn.tooltip_text = HFTranslationType.t("Increase sides (Ctrl+Wheel)")
	inc_btn.pressed.connect(func(): action_requested.emit("step_draw_sides", [1]))
	box.add_child(inc_btn)
	parent.add_child(box)


func _build_brush_section() -> void:
	var sec := _make_section(Context.BRUSH_SELECTED)

	_add_tool_button(
		sec, "Extrude", "Extrude Up ({tool_extrude} / {tool_extrude_up})", "extrude_up", ["ArrowUp", "MoveUp"]
	)
	_add_tool_button(sec, "Hollow", "Hollow ({hollow})", "hollow", ["Unlinked", "Cube", "Object"])
	_add_tool_button(sec, "Clip", "Clip ({clip})", "clip", ["ActionCut", "ToolSelect"])
	_add_tool_button(sec, "Loop Cut", "Loop Cut — bisect keeping both halves", "loop_cut", ["CurveLinear", "ActionCut"])

	var bool_btn := Button.new()
	bool_btn.name = "BoolBtn"
	bool_btn.text = HFTranslationType.t("Bool")
	bool_btn.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	bool_btn.add_theme_constant_override("icon_max_width", 12)
	bool_btn.set_meta("hf_icon_names", ["GuiOptionArrow", "GuiDropdown", "ArrowDown"])
	bool_btn.tooltip_text = HFTranslationType.t("Carve / Merge / Intersect / Hull / Clip to Face / Flip")
	bool_btn.pressed.connect(_open_bool_menu.bind(bool_btn))
	sec.add_child(bool_btn)

	var vol_btn := Button.new()
	vol_btn.name = "VolumeBtn"
	vol_btn.text = HFTranslationType.t("Volume")
	vol_btn.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	vol_btn.add_theme_constant_override("icon_max_width", 12)
	vol_btn.set_meta("hf_icon_names", ["GuiOptionArrow", "GuiDropdown", "ArrowDown"])
	vol_btn.tooltip_text = HFTranslationType.t("Convert selected brushes to a Volume Brush")
	vol_btn.pressed.connect(_open_volume_menu.bind(vol_btn))
	sec.add_child(vol_btn)

	_add_sep(sec)
	_add_tool_button(
		sec, "", "Rotate counter-clockwise ({rotate_ccw})", "rotate_ccw", ["RotateLeft", "UndoRedo"], "CCW"
	)
	_add_tool_button(
		sec, "", "Rotate clockwise ({rotate_cw})", "rotate_cw", ["RotateRight", "Redo"], "CW"
	)
	_add_tool_button(sec, "", "Snap to Grid ({snap_to_grid})", "snap_to_grid", ["SnapGrid", "Grid"], "Snap")
	_add_tool_button(sec, "", "Duplicate ({duplicate})", "duplicate", ["Duplicate", "ActionCopy"], "Dup")
	_add_tool_button(sec, "Array", "Duplicate Array", "quick_array", ["Grid", "Duplicate"])
	var del_btn := _add_tool_button(sec, "", "Delete ({delete})", "delete", ["Remove", "Clear"], "Del")
	del_btn.name = "BrushDelBtn"

	_add_sep(sec)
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

	_add_tool_button(sec, "Inset", "Inset Face (Recess / Frame)", "inset_face_quick", ["Edit", "ControlAlignCenter"])
	_add_tool_button(sec, "Bridge", "Bridge 2 selected faces across brushes", "bridge_faces", ["Link", "Signals"])
	_add_tool_button(sec, "Merge Faces", "Merge selected adjacent coplanar faces", "merge_faces", ["Merge", "Signals"])
	_add_tool_button(sec, "NoDraw", "Mark selected faces as Hidden / NoDraw", "mark_faces_nodraw", ["GuiVisibilityHidden", "Remove"])
	_add_sep(sec)

	_face_uv_toggle_btn = Button.new()
	_face_uv_toggle_btn.name = "FaceUVToggleBtn"
	_face_uv_toggle_btn.text = "%s ▴" % HFTranslationType.t("UV")
	_face_uv_toggle_btn.toggle_mode = true
	_face_uv_toggle_btn.add_theme_constant_override("icon_max_width", 16)
	_face_uv_toggle_btn.set_meta("hf_icon_names", ["ImageTexture", "Grid"])
	_face_uv_toggle_btn.tooltip_text = HFTranslationType.t("UV Tools (Fit / Center / Gizmo / Pick / Paste)")
	_face_uv_toggle_btn.toggled.connect(func(pressed: bool): _set_uv_subbar_open(pressed))
	sec.add_child(_face_uv_toggle_btn)

	var uv_target: Control = _uv_subbar_row if _uv_subbar_row != null else sec
	_add_tool_button(uv_target, "Fit", "UV Fit", "justify_fit", ["ZoomReset", "ControlAlignFullRect"])
	_add_tool_button(uv_target, "Center", "UV Center", "justify_center", ["ControlAlignCenter", "CenterView"])

	var gizmo_btn := Button.new()
	gizmo_btn.name = "TextureGizmoBtn"
	gizmo_btn.text = HFTranslationType.t("Tex Gizmo")
	gizmo_btn.add_theme_constant_override("icon_max_width", 16)
	gizmo_btn.set_meta("hf_icon_names", ["ToolMove", "Gizmo"])
	gizmo_btn.tooltip_text = HFTranslationType.t(
		"Texture Gizmo: drag in the viewport to slide, stretch and turn the texture"
	)
	gizmo_btn.toggle_mode = true
	gizmo_btn.toggled.connect(
		func(pressed: bool): action_requested.emit("texture_gizmo", [pressed])
	)
	_tex_gizmo_btn = gizmo_btn
	uv_target.add_child(gizmo_btn)

	_add_tool_button(uv_target, "Whole Brush", "Apply to Whole Brush", "apply_to_brush", ["Cube", "Object"])
	_add_tool_button(uv_target, "Align", "Align Grid to Selection ({grid_align})", "grid_align", ["Grid"])
	_add_tool_button(uv_target, "World", "Align UV to World", "uv_align_world", ["WorldEnvironment", "Grid"])
	_add_tool_button(uv_target, "Pick", "Eyedropper (Shift+I)", "texture_picker", ["ColorPick", "Edit"])
	_add_tool_button(uv_target, "Paste Look", "Apply Picked Look", "apply_picked_look", ["ActionPaste", "Duplicate"])

	_add_sep(sec)
	var more_btn := _make_more_button(sec, "UV Justify & Face Selection")
	more_btn.name = "FaceMoreBtn"


func _build_vertex_section() -> void:
	var sec := _make_section(Context.VERTEX_EDIT)

	_add_tool_button(sec, "Merge", "Merge vertices ({vertex_merge})", "vertex_merge", ["Merge", "Signals"])
	_add_tool_button(sec, "Dissolve", "Dissolve redundant vertices/edges ({vertex_dissolve})", "vertex_dissolve", ["Remove", "Clear"])
	_add_tool_button(sec, "Split", "Split edge ({vertex_split_edge})", "vertex_split", ["ActionCut"])
	_add_tool_button(sec, "Connect", "Connect 2 selected vertices to split a face ({vertex_connect})", "vertex_connect", ["CurveLinear", "ActionCut"])
	_add_tool_button(sec, "Force Slice", "Force slice brush through 2 selected vertices ({vertex_force_slice})", "vertex_force_slice", ["ActionCut"])
	_add_tool_button(sec, "Loop Cut", "Loop Cut on edge", "loop_cut", ["CurveLinear", "ActionCut"])
	_add_tool_button(sec, "Bevel", "Bevel selected edge", "bevel_edge", ["CurveLinear", "Edit"])
	_add_tool_button(sec, "Convex", "Clip to convex hull", "vertex_clip_convex", ["Polygon2D", "Object"])
	_add_tool_button(sec, "", "Snap selected vertices to the grid ({vertex_snap_to_grid})", "vertex_snap_to_grid", ["SnapGrid", "Grid"], "Snap")
	_add_tool_button(sec, "Align", "Align Grid to Selection ({grid_align})", "grid_align", ["Grid"])
	_add_sep(sec)
	var exit_btn := _add_tool_button(sec, "", "Exit vertex mode ({vertex_edit})", "vertex_exit", ["Close", "Back"], "Exit")
	exit_btn.name = "ExitVtxBtn"


func _build_paint_section() -> void:
	var sec := _make_section(Context.PAINT)

	var grid_btn := Button.new()
	grid_btn.name = "PaintGridBtn"
	grid_btn.text = _grid_text
	grid_btn.add_theme_constant_override("icon_max_width", 16)
	grid_btn.set_meta("hf_icon_names", ["Grid"])
	grid_btn.tooltip_text = HFTranslationType.t("Grid Snap & Build Parameters")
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

	var io_btn := _add_tool_button(sec, "I/O", "Edit I/O Connections", "entity_io", ["Signals"])
	io_btn.name = "EntityIOBtn"
	_add_tool_button(sec, "Props", "Quick-Edit Properties", "entity_props", ["Edit", "Tools"])

	var hl_btn := Button.new()
	hl_btn.name = "HighlightBtn"
	hl_btn.text = HFTranslationType.t("Highlight")
	hl_btn.add_theme_constant_override("icon_max_width", 16)
	hl_btn.set_meta("hf_icon_names", ["GuiVisibilityVisible"])
	hl_btn.tooltip_text = HFTranslationType.t("Highlight Connected — pulse linked entities")
	hl_btn.toggle_mode = true
	hl_btn.toggled.connect(
		func(pressed: bool): action_requested.emit("highlight_connected", [pressed])
	)
	sec.add_child(hl_btn)

	_add_sep(sec)
	_add_tool_button(sec, "", "Duplicate ({duplicate})", "duplicate", ["Duplicate", "ActionCopy"], "Dup")
	_add_tool_button(sec, "Array", "Duplicate Array", "quick_array", ["Grid", "Duplicate"])
	_add_tool_button(sec, "Prefab", "Save selection as Prefab ({quick_save_prefab})", "quick_save_prefab", ["PackedScene", "Save"])
	var del_btn := _add_tool_button(sec, "", "Delete ({delete})", "delete", ["Remove", "Clear"], "Del")
	del_btn.name = "EntityDelBtn"

	var more_btn := _make_more_button(sec, "Prefab instance actions")
	more_btn.name = "EntityMoreBtn"


func _make_more_button(parent: Control, tip: String) -> Button:
	var btn := Button.new()
	btn.add_theme_constant_override("icon_max_width", 16)
	btn.set_meta("hf_icon_names", ["GuiTabMenuHl", "GuiTabMenu", "TripleBar"])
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


func _apply_button_icon(btn: Button) -> void:
	if btn == null or not btn.has_meta("hf_icon_names"):
		return
	var icon_names: Array = btn.get_meta("hf_icon_names", [])
	var ic := HFEditorTheme.find_editor_icon(_base_control, self, icon_names)
	btn.icon = ic
	if bool(btn.get_meta("hf_icon_only", false)):
		btn.text = "" if ic != null else str(btn.get_meta("hf_fallback_text", ""))


func _add_sep(parent: Control) -> VSeparator:
	var sep := VSeparator.new()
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
				btn.text = _grid_text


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
	for sec in _sections.values():
		for child in sec.get_children():
			if child is Button:
				_apply_button_icon(child)
				var st := "normal"
				if child.toggle_mode and child.button_pressed:
					st = "active"
				HFEditorTheme.style_hud_button(child, _base_control, self, st)
	if _uv_subbar_row:
		for child in _uv_subbar_row.get_children():
			if child is Button:
				_apply_button_icon(child)
				var st := "normal"
				if child.toggle_mode and child.button_pressed:
					st = "active"
				HFEditorTheme.style_hud_button(child, _base_control, self, st)
	_apply_dynamic_button_states(_last_state)


func set_keymap(keymap) -> void:
	_keymap = keymap
	_refresh_tooltips(self)


func _chords(text: String) -> String:
	if _keymap == null:
		_keymap = HFKeymapType.load_or_default("")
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


func _build_blend_paint_section() -> void:
	var sec := _make_section(Context.BLEND_PAINT)
	var ch_names := ["1 Base", "2 R", "3 G", "4 B"]
	for i in range(4):
		var btn := Button.new()
		btn.name = "BlendChBtn%d" % i
		btn.text = HFTranslationType.t(ch_names[i])
		btn.toggle_mode = true
		btn.focus_mode = Control.FOCUS_NONE
		btn.tooltip_text = HFTranslationType.t("Blend layer channel %d") % (i + 1)
		btn.pressed.connect(func(): action_requested.emit("blend_paint_channel", [i]))
		sec.add_child(btn)

	_add_sep(sec)

	var r_lbl := Label.new()
	r_lbl.text = HFTranslationType.t("Radius")
	r_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	r_lbl.add_theme_font_size_override("font_size", 11)
	sec.add_child(r_lbl)

	var r_slider := HSlider.new()
	r_slider.name = "BlendRadiusSlider"
	r_slider.min_value = 0.2
	r_slider.max_value = 12.0
	r_slider.step = 0.1
	r_slider.value = 1.5
	r_slider.custom_minimum_size = Vector2(76, 22)
	r_slider.mouse_filter = Control.MOUSE_FILTER_STOP
	r_slider.focus_mode = Control.FOCUS_NONE
	r_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r_slider.tooltip_text = HFTranslationType.t("Brush radius (Ctrl+Wheel or [ / ])")
	r_slider.drag_started.connect(func(): _blend_slider_dragging = true)
	r_slider.drag_ended.connect(func(_changed: bool): _blend_slider_dragging = false)
	r_slider.value_changed.connect(func(v: float): action_requested.emit("blend_paint_radius", [v]))
	sec.add_child(r_slider)

	var s_lbl := Label.new()
	s_lbl.text = HFTranslationType.t("Strength")
	s_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	s_lbl.add_theme_font_size_override("font_size", 11)
	sec.add_child(s_lbl)

	var s_slider := HSlider.new()
	s_slider.name = "BlendStrengthSlider"
	s_slider.min_value = 0.05
	s_slider.max_value = 1.0
	s_slider.step = 0.05
	s_slider.value = 0.65
	s_slider.custom_minimum_size = Vector2(68, 22)
	s_slider.mouse_filter = Control.MOUSE_FILTER_STOP
	s_slider.focus_mode = Control.FOCUS_NONE
	s_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s_slider.drag_started.connect(func(): _blend_slider_dragging = true)
	s_slider.drag_ended.connect(func(_changed: bool): _blend_slider_dragging = false)
	s_slider.value_changed.connect(func(v: float): action_requested.emit("blend_paint_strength", [v]))
	sec.add_child(s_slider)

	_add_sep(sec)

	var prev_btn := Button.new()
	prev_btn.name = "BlendWeightsBtn"
	prev_btn.text = HFTranslationType.t("Weights")
	prev_btn.toggle_mode = true
	prev_btn.focus_mode = Control.FOCUS_NONE
	prev_btn.tooltip_text = HFTranslationType.t("Toggle vertex blend weight heatmap preview")
	prev_btn.toggled.connect(func(p: bool): action_requested.emit("blend_paint_toggle_preview", [p]))
	sec.add_child(prev_btn)

	var reset_btn := Button.new()
	reset_btn.name = "BlendResetBtn"
	reset_btn.text = HFTranslationType.t("Reset")
	reset_btn.focus_mode = Control.FOCUS_NONE
	reset_btn.tooltip_text = HFTranslationType.t("Reset blend weights to Base on selected/hovered face")
	reset_btn.pressed.connect(func(): action_requested.emit("blend_paint_reset", []))
	sec.add_child(reset_btn)

	var done_btn := Button.new()
	done_btn.name = "BlendDoneBtn"
	done_btn.text = HFTranslationType.t("Done")
	done_btn.focus_mode = Control.FOCUS_NONE
	done_btn.tooltip_text = HFTranslationType.t("Exit Blend Paint (T / B / V / Esc)")
	done_btn.pressed.connect(func(): action_requested.emit("blend_paint_exit", []))
	sec.add_child(done_btn)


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
	if bool(state.get("inset_active", false)):
		return Context.INSET
	if bool(state.get("object_stamp_active", false)):
		return Context.OBJECT_STAMP
	if state.get("mixed_selection", false):
		return Context.NONE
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
	if is_prefab_context:
		var badge := pfb_src.get_file().get_basename()
		if pfb_variant != "" and pfb_variant != "base":
			badge += " (%s)" % pfb_variant
		if pfb_linked:
			badge += " · Linked"
		_mode_chip.text = badge
		return

	match _context:
		Context.BRUSH_SELECTED:
			var bc: int = state.get("brush_count", 0)
			var ec: int = state.get("entity_count", 0)
			if ec > 0:
				_mode_chip.text = "%s + %s" % [_brushes(bc), _entities(ec)]
			else:
				_mode_chip.text = _brushes(bc)
		Context.FACE_SELECTED:
			_mode_chip.text = _faces(state.get("face_count", 0))
		Context.ENTITY_SELECTED:
			_mode_chip.text = _entities(state.get("entity_count", 0))
		Context.DRAW_IDLE:
			_mode_chip.text = HFTranslationType.t("Draw")
		Context.DRAGGING:
			_mode_chip.text = HFTranslationType.t("Drawing")
		Context.VERTEX_EDIT:
			_mode_chip.text = HFTranslationType.t("Vertex")
		Context.PAINT:
			_mode_chip.text = HFTranslationType.t("Sculpt")
		Context.BLEND_PAINT:
			_mode_chip.text = HFTranslationType.t("Blend Paint")
		Context.OBJECT_STAMP:
			_mode_chip.text = str(state.get("object_stamp_label", HFTranslationType.t("Place")))
		Context.INSET:
			_mode_chip.text = HFTranslationType.t("Inset")
		_:
			_mode_chip.text = ""


func _update_dynamic_content(state: Dictionary) -> void:
	if _context == Context.BLEND_PAINT:
		var bsec = _sections.get(Context.BLEND_PAINT)
		if bsec:
			var active_ch := int(state.get("blend_paint_channel", 1))
			for i in range(4):
				var cbtn := bsec.get_node_or_null("BlendChBtn%d" % i) as Button
				if cbtn:
					cbtn.set_pressed_no_signal(i == active_ch)
					HFEditorTheme.style_hud_button(
						cbtn, _base_control, self, "active" if i == active_ch else "normal"
					)
			var r_sl := bsec.get_node_or_null("BlendRadiusSlider") as HSlider
			if r_sl and not _blend_slider_dragging:
				var rv := float(state.get("blend_paint_radius", 1.5))
				if not is_equal_approx(r_sl.value, rv):
					r_sl.set_value_no_signal(rv)
			var s_sl := bsec.get_node_or_null("BlendStrengthSlider") as HSlider
			if s_sl and not _blend_slider_dragging:
				var sv := float(state.get("blend_paint_strength", 0.65))
				if not is_equal_approx(s_sl.value, sv):
					s_sl.set_value_no_signal(sv)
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

	if _context == Context.FACE_SELECTED and state.has("texture_gizmo"):
		if _tex_gizmo_btn:
			_tex_gizmo_btn.set_pressed_no_signal(bool(state["texture_gizmo"]))

	if _context == Context.DRAW_IDLE:
		var sec = _sections.get(Context.DRAW_IDLE)
		if sec:
			var toggle = sec.get_node_or_null("OpToggle") as Button
			if toggle:
				var is_sub: bool = state.get("is_subtract", false)
				toggle.text = HFTranslationType.t("Cut" if is_sub else "Solid")
				toggle.set_meta(
					"hf_icon_names",
					["ActionCut", "Remove"] if is_sub else ["BoxMesh", "Edit"],
				)
				_apply_button_icon(toggle)
			_update_repeat_button(sec.get_node_or_null("RepeatBtn") as Button, state)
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
						_set_reason(btn, HFCommandAvailabilityType.BAKING if bake_dis else "")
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
				HFEditorTheme.style_hud_button(exit_paint, _base_control, self, "warn")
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
				HFEditorTheme.style_hud_button(cancel_btn, _base_control, self, "warn")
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
				HFEditorTheme.style_hud_button(exit_btn, _base_control, self, "warn")
	elif _context == Context.BRUSH_SELECTED:
		var sec = _sections.get(Context.BRUSH_SELECTED)
		if sec:
			var del_btn = sec.get_node_or_null("BrushDelBtn") as Button
			if del_btn:
				HFEditorTheme.style_hud_button(del_btn, _base_control, self, "warn")
	elif _context == Context.ENTITY_SELECTED:
		var sec = _sections.get(Context.ENTITY_SELECTED)
		if sec:
			var del_btn = sec.get_node_or_null("EntityDelBtn") as Button
			if del_btn:
				HFEditorTheme.style_hud_button(del_btn, _base_control, self, "warn")


func _update_repeat_button(button: Button, state: Dictionary) -> void:
	if button == null:
		return
	var label := str(state.get("repeat_label", ""))
	_set_reason(button, HFCommandAvailabilityType.NOTHING_DRAWN if label == "" else "")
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


static func _brushes(count: int) -> String:
	return HFTranslationType.tn("{count} brush", "{count} brushes", count).format({"count": count})


static func _faces(count: int) -> String:
	return HFTranslationType.tn("{count} face", "{count} faces", count).format({"count": count})


static func _entities(count: int) -> String:
	return HFTranslationType.tn("{count} entity", "{count} entities", count).format({"count": count})
