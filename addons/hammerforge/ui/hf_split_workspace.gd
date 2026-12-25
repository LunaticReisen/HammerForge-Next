@tool
class_name HFSplitWorkspace
extends VBoxContainer
## Native Godot 4.8-style tabbed & splittable workspace for HammerForge Next.
## Supports dual-workspace cross-docking (right dock <-> bottom panel),
## drag-tab-to-split with translucent drop-zone preview, live drag pill preview,
## and direct pop-out to themed floating windows.

signal layout_changed(state: Dictionary)
signal popout_requested(module_id: String, screen_pos: Vector2)
signal cross_drop_requested(
	module_id: String, from_workspace: String, to_workspace: String, target_pane: int, zone: String
)
signal dock_move_requested(module_id: String, target_workspace: String)
signal reclaim_drop_requested(module_id: String, target_pane: int, zone: String)
signal reset_layout_requested()

const HFEditorTheme = preload("hf_editor_theme.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

enum SplitMode {
	SINGLE = 0,
	AUTO = 1,
	VERTICAL = 2,
	HORIZONTAL = 3,
}

const DEFAULT_PANE_A: Array[String] = ["uv", "objects", "level"]
const DEFAULT_PANE_B: Array[String] = ["materials"]

const MODULE_ICONS := {
	"uv": ["Texture2D", "Uv", "ImageTexture"],
	"materials": ["StandardMaterial3D", "MaterialPreviewSphere", "CanvasItemMaterial"],
	"objects": ["PackedScene", "Node3D"],
	"level": ["World3D", "Environment", "Bake"],
	"console": ["Terminal", "Tools", "Window", "Script"],
}

static var _dynamic_module_icons: Dictionary = {}  # mod_id -> Array[String]


static func set_module_icon_names(mod_id: String, names: Array) -> void:
	var cleaned: Array[String] = []
	for item in names:
		var s := str(item).strip_edges()
		if s != "":
			cleaned.append(s)
	if cleaned.is_empty():
		_dynamic_module_icons.erase(mod_id)
	else:
		_dynamic_module_icons[mod_id] = cleaned


static func clear_module_icon_names(mod_id: String) -> void:
	_dynamic_module_icons.erase(mod_id)


static func get_module_icon_names(mod_id: String) -> Array:
	if _dynamic_module_icons.has(mod_id):
		return _dynamic_module_icons[mod_id]
	return MODULE_ICONS.get(mod_id, [])

static var _active_drag_consumed: bool = false
static var _dragging_tab_active: bool = false
static var _active_hover_pane: _PaneSurface = null


static func _set_active_hover_pane(pane: _PaneSurface) -> void:
	if _active_hover_pane != null and is_instance_valid(_active_hover_pane) and _active_hover_pane != pane:
		_active_hover_pane._clear_hover()
	_active_hover_pane = pane


static func clear_all_hover_overlays() -> void:
	if _active_hover_pane != null and is_instance_valid(_active_hover_pane):
		_active_hover_pane._clear_hover()
	_active_hover_pane = null

var workspace_id: String = "main"
var _base_control: Control = null
var _well: PanelContainer = null
var _split: SplitContainer = null
var _pane_a: _PaneSurface = null
var _pane_b: _PaneSurface = null
var _split_btn: Button = null
var _context_menu: PopupMenu = null
var _context_module := ""
var _context_pane := 0

var _modules: Dictionary = {}  # id -> {"id": String, "title_key": String, "control": Control}
var _pane_a_ids: Array[String] = []
var _pane_b_ids: Array[String] = []
var _active_a := "uv"
var _active_b := "materials"
var _split_mode: int = SplitMode.AUTO
var _restoring := false
var _dragging_module := ""
var auto_hide_single_header: bool = false


class _DragPreviewBadge extends PanelContainer:
	var _hint_label: Label = null
	var _sep: Control = null
	var _from_ws: String = "main"
	var _editor_win: Window = null

	func setup_badge(
		base_ctrl: Control, mod_id: String, title_text: String, from_ws: String
	) -> void:
		_from_ws = from_ws
		_editor_win = base_ctrl.get_window() if base_ctrl else null
		mouse_filter = Control.MOUSE_FILTER_IGNORE

		var light := HFEditorTheme.is_light_editor(base_ctrl, self)
		var accent := HFEditorTheme.get_editor_color(
			base_ctrl, self, "accent_color", Color(0.26, 0.56, 0.92)
		)
		var font_col := HFEditorTheme.get_editor_color(
			base_ctrl, self, "font_color", Color(0.16, 0.16, 0.16) if light else Color(0.9, 0.9, 0.9)
		)

		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.969, 0.969, 0.969, 0.96) if light else Color(0.13, 0.15, 0.19, 0.96)
		sb.border_color = accent
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(6)
		sb.content_margin_left = 10
		sb.content_margin_right = 10
		sb.content_margin_top = 5
		sb.content_margin_bottom = 5
		sb.shadow_color = Color(0.0, 0.0, 0.0, 0.22 if light else 0.48)
		sb.shadow_size = 8
		sb.shadow_offset = Vector2(0.0, 2.0)
		add_theme_stylebox_override("panel", sb)

		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 6)
		add_child(row)

		var icon_list: Array = HFSplitWorkspace.get_module_icon_names(mod_id)
		if not icon_list.is_empty():
			var ic := HFEditorTheme.find_editor_icon(base_ctrl, self, icon_list)
			if ic:
				var tex := TextureRect.new()
				tex.texture = ic
				tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				tex.custom_minimum_size = Vector2(14, 14)
				tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
				row.add_child(tex)

		var title_lbl := Label.new()
		title_lbl.text = title_text
		title_lbl.add_theme_color_override("font_color", font_col)
		title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(title_lbl)

		var sep := VSeparator.new()
		sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(sep)
		_sep = sep

		var hint := Label.new()
		hint.add_theme_color_override("font_color", accent)
		hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(hint)
		_hint_label = hint
		_update_hint()

	func _process(_delta: float) -> void:
		_update_hint()

	func _update_hint() -> void:
		if not _hint_label or not _sep:
			return
		var text := ""
		var hp := HFSplitWorkspace._active_hover_pane
		if hp != null and is_instance_valid(hp) and hp.workspace != null:
			var target_ws := hp.workspace.workspace_id
			if target_ws == "bottom" and _from_ws != "bottom":
				text = HFTranslationType.t("Drop to dock in bottom")
			elif target_ws == "main" and _from_ws != "main":
				text = HFTranslationType.t("Drop to dock in main")
			else:
				text = ""
		elif DisplayServer.get_name() != "headless" and _editor_win and is_instance_valid(_editor_win):
			var mp := Vector2(DisplayServer.mouse_get_position())
			var wpos := Vector2(_editor_win.position)
			var wsz := Vector2(_editor_win.size)
			if wsz.x > 100.0 and wsz.y > 100.0:
				var rel := (mp - wpos) / wsz
				if _from_ws != "floating" and (rel.x < 0.0 or rel.x > 1.0 or rel.y < 0.0 or rel.y > 1.0):
					text = HFTranslationType.t("Drop to pop out window")
				elif _from_ws != "floating" and rel.x < 0.74 and rel.y < 0.74:
					text = HFTranslationType.t("Drop to pop out window")
		_hint_label.text = text
		_hint_label.visible = text != ""
		_sep.visible = text != ""


class _PaneSurface extends Control:
	var pane_index: int = 0
	var workspace: HFSplitWorkspace = null
	var card_frame: PanelContainer = null
	var vbox: VBoxContainer = null
	var header_bg: PanelContainer = null
	var header_bar: HBoxContainer = null
	var tab_strip: HBoxContainer = null
	var right_slot: HBoxContainer = null
	var body_frame: PanelContainer = null
	var body_stack: Control = null
	var empty_hint: Label = null
	var drop_overlay: Control = null
	var _hover_zone := ""

	func _init(p_idx: int, ws: HFSplitWorkspace) -> void:
		pane_index = p_idx
		workspace = ws
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		clip_contents = true

		card_frame = PanelContainer.new()
		card_frame.set_anchors_preset(Control.PRESET_FULL_RECT)
		card_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
		card_frame.clip_contents = true
		add_child(card_frame)

		vbox = VBoxContainer.new()
		vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
		vbox.add_theme_constant_override("separation", 0)
		card_frame.add_child(vbox)

		header_bg = PanelContainer.new()
		header_bg.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.add_child(header_bg)

		header_bar = HBoxContainer.new()
		header_bar.add_theme_constant_override("separation", 2)
		header_bg.add_child(header_bar)

		tab_strip = HBoxContainer.new()
		tab_strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab_strip.add_theme_constant_override("separation", 1)
		header_bar.add_child(tab_strip)

		right_slot = HBoxContainer.new()
		right_slot.add_theme_constant_override("separation", 2)
		header_bar.add_child(right_slot)

		body_frame = PanelContainer.new()
		body_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
		body_frame.clip_contents = true
		vbox.add_child(body_frame)

		body_stack = Control.new()
		body_stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		body_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
		body_stack.clip_contents = true
		body_frame.add_child(body_stack)

		empty_hint = Label.new()
		empty_hint.set_anchors_preset(Control.PRESET_FULL_RECT)
		empty_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		empty_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		empty_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		empty_hint.visible = false
		body_stack.add_child(empty_hint)

		drop_overlay = _DropOverlay.new(self)
		drop_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
		drop_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		drop_overlay.visible = false
		add_child(drop_overlay)

	func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
		if not (data is Dictionary) or str(data.get("type", "")) != "hf_workspace_tab":
			_clear_hover()
			return false
		HFSplitWorkspace._set_active_hover_pane(self)
		_hover_zone = _zone_for_pos(at_position)
		if drop_overlay:
			drop_overlay.visible = true
			drop_overlay.queue_redraw()
		return true

	func _drop_data(at_position: Vector2, data: Variant) -> void:
		var zone := _zone_for_pos(at_position)
		_clear_hover()
		if not (data is Dictionary) or str(data.get("type", "")) != "hf_workspace_tab":
			return
		var mod_id := str(data.get("module_id", ""))
		if mod_id == "" or workspace == null:
			return
		HFSplitWorkspace._active_drag_consumed = true
		var from_ws := str(data.get("from_workspace", workspace.workspace_id))
		var from_pane := int(data.get("from_pane", 0))
		if from_ws == workspace.workspace_id:
			workspace.apply_drop(mod_id, from_pane, pane_index, zone)
		else:
			workspace.cross_drop_requested.emit(
				mod_id, from_ws, workspace.workspace_id, pane_index, zone
			)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_DRAG_BEGIN and HFSplitWorkspace._dragging_tab_active:
			if drop_overlay:
				drop_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
				drop_overlay.visible = true
				drop_overlay.queue_redraw()
		elif what == NOTIFICATION_DRAG_END:
			_hover_zone = ""
			if HFSplitWorkspace._active_hover_pane == self:
				HFSplitWorkspace._active_hover_pane = null
			if drop_overlay:
				drop_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
				drop_overlay.visible = false
				drop_overlay.queue_redraw()
		elif what == NOTIFICATION_MOUSE_EXIT:
			_clear_hover()

	func _clear_hover() -> void:
		if HFSplitWorkspace._active_hover_pane == self:
			HFSplitWorkspace._active_hover_pane = null
		var changed := (_hover_zone != "")
		_hover_zone = ""
		if drop_overlay:
			if not HFSplitWorkspace._dragging_tab_active:
				drop_overlay.visible = false
			elif changed:
				drop_overlay.queue_redraw()

	func _zone_for_pos(pos: Vector2) -> String:
		if pos.y <= header_bg.size.y + 6.0:
			return "merge"
		if workspace and workspace.get_module_count() == 0:
			return "merge"
		# Avoid fake fractal sub-split previews when both panes are already visible.
		if workspace != null and workspace.is_split_active():
			return "merge"
		var w := maxf(size.x, 1.0)
		var h := maxf(size.y, 1.0)
		var rx := pos.x / w
		var ry := pos.y / h
		var allow_v := workspace == null or workspace._allows_vertical_split()
		var allow_h := workspace == null or workspace._allows_horizontal_split()
		if allow_v:
			if ry < 0.28:
				return "top"
			if ry > 0.72:
				return "bottom"
		if allow_h:
			if rx < 0.28:
				return "left"
			if rx > 0.72:
				return "right"
		return "merge"


class _DropOverlay extends Control:
	var owner_pane: _PaneSurface = null

	func _init(p: _PaneSurface) -> void:
		owner_pane = p

	func _can_drop_data(at_position: Vector2, data: Variant) -> bool:
		if owner_pane == null:
			return false
		return owner_pane._can_drop_data(at_position, data)

	func _drop_data(at_position: Vector2, data: Variant) -> void:
		if owner_pane == null:
			return
		owner_pane._drop_data(at_position, data)

	func _notification(what: int) -> void:
		if owner_pane == null:
			return
		if what == NOTIFICATION_MOUSE_EXIT:
			owner_pane._clear_hover()
		elif what == NOTIFICATION_DRAG_END:
			owner_pane._clear_hover()
			mouse_filter = Control.MOUSE_FILTER_IGNORE
			visible = false

	func _draw() -> void:
		if owner_pane == null or owner_pane._hover_zone == "":
			return
		var r := Rect2(Vector2.ZERO, size)
		match owner_pane._hover_zone:
			"top":
				r = Rect2(0, 0, size.x, size.y * 0.5)
			"bottom":
				r = Rect2(0, size.y * 0.5, size.x, size.y * 0.5)
			"left":
				r = Rect2(0, 0, size.x * 0.5, size.y)
			"right":
				r = Rect2(size.x * 0.5, 0, size.x * 0.5, size.y)
			_:
				r = Rect2(4, 4, maxf(0.0, size.x - 8.0), maxf(0.0, size.y - 8.0))
		var accent := HFEditorTheme.get_editor_color(
			owner_pane.workspace._base_control if owner_pane.workspace else null,
			self,
			"accent_color",
			Color(0.26, 0.56, 0.92)
		)
		draw_rect(r, Color(accent.r, accent.g, accent.b, 0.22), true)
		draw_rect(r, Color(accent.r, accent.g, accent.b, 0.85), false, 2.0)


class FloatDragButton extends Button:
	signal drag_ended_unconsumed(mod_id: String, screen_pos: Vector2)
	var module_id := ""
	var label_text := ""
	var base_control: Control = null
	var _dragging := false

	func _get_drag_data(_at_position: Vector2) -> Variant:
		HFSplitWorkspace._active_drag_consumed = false
		HFSplitWorkspace._dragging_tab_active = true
		_dragging = true
		var preview := HFSplitWorkspace.build_drag_preview(
			base_control, module_id, label_text, "floating"
		)
		set_drag_preview(preview)
		return {
			"type": "hf_workspace_tab",
			"module_id": module_id,
			"from_workspace": "floating",
			"from_pane": -1,
		}

	func _notification(what: int) -> void:
		if what == NOTIFICATION_DRAG_END and _dragging:
			_dragging = false
			HFSplitWorkspace._dragging_tab_active = false
			HFSplitWorkspace.clear_all_hover_overlays()
			if not HFSplitWorkspace._active_drag_consumed:
				drag_ended_unconsumed.emit(module_id, Vector2(DisplayServer.mouse_get_position()))


static func build_drag_preview(
	base_ctrl: Control, mod_id: String, title_text: String, from_ws: String
) -> Control:
	var badge := _DragPreviewBadge.new()
	badge.setup_badge(base_ctrl, mod_id, title_text, from_ws)
	return badge


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)

	_well = PanelContainer.new()
	_well.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_well.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_well.add_theme_stylebox_override("panel", HFEditorTheme.make_l0_well_stylebox(_base_control, self, 2, 0))
	add_child(_well)

	_split = SplitContainer.new()
	_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_split.dragged.connect(func(_off: int): _emit_layout_changed())
	HFEditorTheme.style_split_container(_split, _base_control)
	_well.add_child(_split)

	_pane_a = _PaneSurface.new(0, self)
	_pane_b = _PaneSurface.new(1, self)
	_split.add_child(_pane_a)
	_split.add_child(_pane_b)

	_split_btn = Button.new()
	_split_btn.flat = true
	_split_btn.focus_mode = Control.FOCUS_NONE
	_split_btn.custom_minimum_size = Vector2(24, 24)
	_split_btn.tooltip_text = HFTranslationType.t("Change Split Mode")
	_split_btn.pressed.connect(cycle_split_mode)
	_pane_a.right_slot.add_child(_split_btn)

	resized.connect(_update_split_orientation)


const MIN_HORIZONTAL_SPLIT_WIDTH := 560.0


func _allows_vertical_split() -> bool:
	return workspace_id != "bottom"


func _allows_horizontal_split() -> bool:
	if workspace_id == "bottom":
		return size.x <= 0.0 or size.x >= MIN_HORIZONTAL_SPLIT_WIDTH
	return size.x >= MIN_HORIZONTAL_SPLIT_WIDTH


func is_split_active() -> bool:
	return _split_mode != SplitMode.SINGLE and _pane_b != null and _pane_b.visible and not _pane_b_ids.is_empty()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END:
		HFSplitWorkspace.clear_all_hover_overlays()
		if _dragging_module != "":
			var mod := _dragging_module
			var consumed := _active_drag_consumed
			_dragging_module = ""
			_active_drag_consumed = false
			_dragging_tab_active = false
			if not consumed and is_inside_tree():
				var mouse_screen := Vector2(DisplayServer.mouse_get_position())
				var win := get_window()
				var win_pos := Vector2(win.position) if win else Vector2.ZERO
				var g := get_global_rect()
				var screen_rect := Rect2(win_pos + g.position, g.size)
				if not screen_rect.has_point(mouse_screen):
					popout_requested.emit(mod, mouse_screen)


func setup(base_control: Control) -> void:
	_base_control = base_control
	HFTranslationType.adopt(self)
	refresh_theme(_base_control)


func get_module_count() -> int:
	return _modules.size()


func has_module(id: String) -> bool:
	return _modules.has(id)


func register_module(
	id: String, title_key: String, ctrl: Control, default_pane: int = 0
) -> void:
	if ctrl == null or not is_instance_valid(ctrl):
		return
	HFTranslationType.adopt(ctrl)
	_modules[id] = {"id": id, "title_key": title_key, "control": ctrl}
	if not _pane_a_ids.has(id) and not _pane_b_ids.has(id):
		if default_pane == 1 or (DEFAULT_PANE_B.has(id) and workspace_id == "main"):
			_pane_b_ids.append(id)
			if default_pane == 1 and _split_mode == SplitMode.SINGLE and not _pane_a_ids.is_empty():
				_split_mode = SplitMode.HORIZONTAL if not _allows_vertical_split() else SplitMode.AUTO
		else:
			_pane_a_ids.append(id)
	ctrl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ctrl.offset_left = 0.0
	ctrl.offset_top = 0.0
	ctrl.offset_right = 0.0
	ctrl.offset_bottom = 0.0
	ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctrl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_sync_panes()


func unregister_module(id: String) -> Control:
	var entry: Dictionary = _modules.get(id, {})
	var ctrl: Control = entry.get("control")
	_modules.erase(id)
	_pane_a_ids.erase(id)
	_pane_b_ids.erase(id)
	if ctrl and is_instance_valid(ctrl) and ctrl.get_parent():
		ctrl.get_parent().remove_child(ctrl)
	if _pane_b_ids.is_empty() and _split_mode != SplitMode.SINGLE:
		_split_mode = SplitMode.SINGLE
	elif _pane_a_ids.is_empty() and not _pane_b_ids.is_empty():
		_pane_a_ids = _pane_b_ids.duplicate()
		_pane_b_ids.clear()
		_active_a = _active_b
		_split_mode = SplitMode.SINGLE
	_sync_panes()
	_emit_layout_changed()
	return ctrl


func reclaim_module(id: String, title_key: String, ctrl: Control, target_pane: int = 0) -> void:
	if ctrl == null or not is_instance_valid(ctrl):
		return
	if ctrl.get_parent():
		ctrl.get_parent().remove_child(ctrl)
	HFTranslationType.adopt(ctrl)
	_modules[id] = {"id": id, "title_key": title_key, "control": ctrl}
	_pane_a_ids.erase(id)
	_pane_b_ids.erase(id)
	if target_pane == 1 and _split_mode != SplitMode.SINGLE:
		_pane_b_ids.append(id)
		_active_b = id
	else:
		_pane_a_ids.append(id)
		_active_a = id
	ctrl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ctrl.offset_left = 0.0
	ctrl.offset_top = 0.0
	ctrl.offset_right = 0.0
	ctrl.offset_bottom = 0.0
	ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctrl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_sync_panes()
	_emit_layout_changed()


func focus_module(id: String) -> bool:
	if not _modules.has(id):
		return false
	if _pane_b_ids.has(id) and _split_mode != SplitMode.SINGLE:
		_active_b = id
	elif _pane_a_ids.has(id):
		_active_a = id
	else:
		_pane_a_ids.append(id)
		_active_a = id
	_sync_panes()
	return true


func cycle_split_mode() -> void:
	if not _allows_vertical_split():
		if _allows_horizontal_split():
			match _split_mode:
				SplitMode.AUTO:
					_split_mode = SplitMode.HORIZONTAL
				SplitMode.HORIZONTAL:
					_split_mode = SplitMode.SINGLE
				_:
					_split_mode = SplitMode.HORIZONTAL
		else:
			_split_mode = SplitMode.SINGLE
	elif not _allows_horizontal_split():
		match _split_mode:
			SplitMode.AUTO:
				_split_mode = SplitMode.VERTICAL
			SplitMode.VERTICAL:
				_split_mode = SplitMode.SINGLE
			_:
				_split_mode = SplitMode.AUTO
	else:
		match _split_mode:
			SplitMode.AUTO:
				_split_mode = SplitMode.VERTICAL
			SplitMode.VERTICAL:
				_split_mode = SplitMode.HORIZONTAL
			SplitMode.HORIZONTAL:
				_split_mode = SplitMode.SINGLE
			_:
				_split_mode = SplitMode.AUTO
	if _split_mode != SplitMode.SINGLE and _pane_b_ids.is_empty() and _pane_a_ids.size() >= 2:
		var moved: String = _pane_a_ids.pop_back()
		_pane_b_ids.append(moved)
		_active_b = moved
	_sync_panes()
	_emit_layout_changed()


func apply_drop(module_id: String, from_pane: int, target_pane: int, zone: String) -> void:
	if from_pane == -1:
		reclaim_drop_requested.emit(module_id, target_pane, zone)
		return
	if not _modules.has(module_id):
		return
	if not _allows_vertical_split():
		if zone == "top":
			zone = "left"
		elif zone == "bottom":
			zone = "right"
	if not _allows_horizontal_split():
		if zone == "left":
			zone = "top" if _allows_vertical_split() else "merge"
		elif zone == "right":
			zone = "bottom" if _allows_vertical_split() else "merge"
	_pane_a_ids.erase(module_id)
	_pane_b_ids.erase(module_id)

	if zone == "merge":
		if target_pane == 1 and _split_mode != SplitMode.SINGLE:
			if not _pane_b_ids.has(module_id):
				_pane_b_ids.append(module_id)
			_active_b = module_id
		else:
			if not _pane_a_ids.has(module_id):
				_pane_a_ids.append(module_id)
			_active_a = module_id
		if _pane_b_ids.is_empty():
			_split_mode = SplitMode.SINGLE
		elif _pane_a_ids.is_empty():
			_pane_a_ids = _pane_b_ids.duplicate()
			_pane_b_ids.clear()
			_active_a = _active_b
			_split_mode = SplitMode.SINGLE
	else:
		_split_mode = SplitMode.VERTICAL if (zone == "top" or zone == "bottom") else SplitMode.HORIZONTAL
		var put_first := (zone == "top" or zone == "left")
		var others: Array[String] = []
		for id in _pane_a_ids + _pane_b_ids:
			if id != module_id and not others.has(id):
				others.append(id)
		if put_first:
			_pane_a_ids = [module_id]
			_active_a = module_id
			_pane_b_ids = others
			if not _pane_b_ids.is_empty() and not _pane_b_ids.has(_active_b):
				_active_b = _pane_b_ids[0]
		else:
			_pane_a_ids = others
			_pane_b_ids = [module_id]
			_active_b = module_id
			if not _pane_a_ids.is_empty() and not _pane_a_ids.has(_active_a):
				_active_a = _pane_a_ids[0]
		if _pane_a_ids.is_empty() or _pane_b_ids.is_empty():
			_pane_a_ids = _pane_a_ids + _pane_b_ids
			_pane_b_ids.clear()
			_split_mode = SplitMode.SINGLE

	_sync_panes()
	_emit_layout_changed()


func export_state() -> Dictionary:
	return {
		"split_mode": _split_mode,
		"pane_a": Array(_pane_a_ids),
		"pane_b": Array(_pane_b_ids),
		"active_a": _active_a,
		"active_b": _active_b,
		"split_offset": _split.split_offset if _split else 0,
	}


func apply_state(state: Dictionary) -> void:
	if state.is_empty():
		return
	_restoring = true
	if state.has("split_mode"):
		_split_mode = clampi(int(state["split_mode"]), 0, 3)
		if not _allows_vertical_split() and _split_mode == SplitMode.VERTICAL:
			_split_mode = SplitMode.HORIZONTAL
		if not _allows_horizontal_split() and _split_mode == SplitMode.HORIZONTAL:
			_split_mode = SplitMode.VERTICAL if _allows_vertical_split() else SplitMode.SINGLE
	if state.get("pane_a") is Array:
		_pane_a_ids.clear()
		for id in state["pane_a"]:
			var s := str(id)
			if _modules.has(s) and not _pane_a_ids.has(s):
				_pane_a_ids.append(s)
	if state.get("pane_b") is Array:
		_pane_b_ids.clear()
		for id in state["pane_b"]:
			var s := str(id)
			if _modules.has(s) and not _pane_a_ids.has(s) and not _pane_b_ids.has(s):
				_pane_b_ids.append(s)
	for id in _modules.keys():
		if not _pane_a_ids.has(id) and not _pane_b_ids.has(id):
			_pane_a_ids.append(id)
	_active_a = str(state.get("active_a", _active_a))
	_active_b = str(state.get("active_b", _active_b))
	_restoring = false
	_sync_panes()
	if state.has("split_offset") and _split:
		var off := int(state["split_offset"])
		_split.split_offset = off
		call_deferred("_apply_deferred_split_offset", off)


func _apply_deferred_split_offset(off: int) -> void:
	if _split and is_instance_valid(_split):
		_split.split_offset = off


func refresh_translations() -> void:
	_rebuild_tab_strips()
	_update_split_button_icon()
	if _pane_a and _pane_a.empty_hint:
		_pane_a.empty_hint.text = HFTranslationType.t("Drag a tab here to dock or split")


func _resolve_tabbar_bg_color() -> Color:
	var pal := HFEditorTheme.get_palette(_base_control, self)
	return pal["tabbar"]


func _resolve_panel_bg_color() -> Color:
	var pal := HFEditorTheme.get_palette(_base_control, self)
	return pal["canvas"]


func refresh_theme(base_control: Control) -> void:
	_base_control = base_control
	if _well and is_instance_valid(_well):
		_well.add_theme_stylebox_override("panel", HFEditorTheme.make_l0_well_stylebox(_base_control, self, 2, 0))
	if _split and is_instance_valid(_split):
		HFEditorTheme.style_split_container(_split, _base_control)
	var slot_bg := _resolve_tabbar_bg_color()
	var panel_bg := _resolve_panel_bg_color()
	var font_col := HFEditorTheme.get_editor_color(_base_control, self, "font_color", Color(0.85, 0.85, 0.85))

	var pal := HFEditorTheme.get_palette(_base_control, self)
	var card_sb := HFEditorTheme.make_l1_pane_card_stylebox(_base_control, self, 7)

	var header_sb := StyleBoxFlat.new()
	header_sb.bg_color = slot_bg
	header_sb.corner_radius_top_left = 6
	header_sb.corner_radius_top_right = 6
	header_sb.corner_radius_bottom_left = 0
	header_sb.corner_radius_bottom_right = 0
	header_sb.corner_detail = 8
	header_sb.border_width_bottom = 1
	header_sb.border_color = pal["canvas_border"]
	header_sb.content_margin_left = 0
	header_sb.content_margin_right = 4
	header_sb.content_margin_top = 0
	header_sb.content_margin_bottom = 0

	var pane_sb := StyleBoxFlat.new()
	pane_sb.bg_color = panel_bg
	pane_sb.corner_radius_top_left = 0
	pane_sb.corner_radius_top_right = 0
	pane_sb.corner_radius_bottom_left = 6
	pane_sb.corner_radius_bottom_right = 6
	pane_sb.corner_detail = 8
	pane_sb.set_border_width_all(0)
	pane_sb.content_margin_left = 6
	pane_sb.content_margin_right = 6
	pane_sb.content_margin_top = 6
	pane_sb.content_margin_bottom = 6

	if _pane_a:
		if _pane_a.card_frame:
			_pane_a.card_frame.add_theme_stylebox_override("panel", card_sb)
		if _pane_a.header_bg:
			_pane_a.header_bg.add_theme_stylebox_override("panel", header_sb)
		if _pane_a.body_frame:
			_pane_a.body_frame.add_theme_stylebox_override("panel", pane_sb)
		if _pane_a.empty_hint:
			var muted := HFEditorTheme.get_editor_color(
				_base_control, self, "font_disabled_color", Color(0.48, 0.48, 0.48)
			)
			_pane_a.empty_hint.add_theme_color_override("font_color", muted)
			_pane_a.empty_hint.text = HFTranslationType.t("Drag a tab here to dock or split")

	if _pane_b:
		if _pane_b.card_frame:
			_pane_b.card_frame.add_theme_stylebox_override("panel", card_sb.duplicate())
		if _pane_b.header_bg:
			_pane_b.header_bg.add_theme_stylebox_override("panel", header_sb.duplicate())
		if _pane_b.body_frame:
			_pane_b.body_frame.add_theme_stylebox_override("panel", pane_sb.duplicate())

	_update_split_button_icon()
	_rebuild_tab_strips()


func _update_split_orientation() -> void:
	if not _split:
		return
	var prev_vert := _split.vertical
	if not _allows_vertical_split():
		_split.vertical = false
	elif not _allows_horizontal_split():
		_split.vertical = true
	elif _split_mode == SplitMode.AUTO:
		var want_horiz := size.x >= 560.0 and size.x > size.y * 1.35
		_split.vertical = not want_horiz
	elif _split_mode == SplitMode.HORIZONTAL:
		_split.vertical = false
	else:
		_split.vertical = true
	if _split.vertical != prev_vert:
		HFEditorTheme.style_split_container(_split, _base_control)
	_update_split_button_icon()


func _update_split_button_icon() -> void:
	if not _split_btn:
		return
	_split_btn.visible = _modules.size() >= 2
	var icon_names: Array[String] = ["Panels2Alt", "Panels2"]
	var mode_tip := "Auto Split"
	match _split_mode:
		SplitMode.SINGLE:
			icon_names = ["Panels1", "PanelLeft"]
			mode_tip = "Single View"
		SplitMode.VERTICAL:
			icon_names = ["Panels2", "SplitContainer"]
			mode_tip = "Vertical Split"
		SplitMode.HORIZONTAL:
			icon_names = ["Panels2Alt", "HSplitContainer"]
			mode_tip = "Horizontal Split"
	var ic := HFEditorTheme.find_editor_icon(_base_control, self, icon_names)
	if ic:
		_split_btn.icon = ic
		_split_btn.text = ""
	else:
		_split_btn.text = "Split"
	_split_btn.tooltip_text = "%s (%s)" % [HFTranslationType.t("Change Split Mode"), HFTranslationType.t(mode_tip)]


func _sync_panes() -> void:
	if not _pane_a or not _pane_b:
		return
	var show_b := (_split_mode != SplitMode.SINGLE and not _pane_b_ids.is_empty())
	_pane_b.visible = show_b

	var display_a: Array[String] = _pane_a_ids.duplicate()
	if not show_b:
		for id in _pane_b_ids:
			if not display_a.has(id):
				display_a.append(id)

	if not display_a.has(_active_a) and not display_a.is_empty():
		_active_a = display_a[0]
	if show_b and not _pane_b_ids.has(_active_b) and not _pane_b_ids.is_empty():
		_active_b = _pane_b_ids[0]

	for id in _modules.keys():
		var ctrl: Control = _modules[id]["control"]
		if ctrl == null or not is_instance_valid(ctrl):
			continue
		var target_pane := _pane_b if (show_b and _pane_b_ids.has(id)) else _pane_a
		if ctrl.get_parent() != target_pane.body_stack:
			if ctrl.get_parent():
				ctrl.get_parent().remove_child(ctrl)
			target_pane.body_stack.add_child(ctrl)
		ctrl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		ctrl.offset_left = 0.0
		ctrl.offset_top = 0.0
		ctrl.offset_right = 0.0
		ctrl.offset_bottom = 0.0
		ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ctrl.size_flags_vertical = Control.SIZE_EXPAND_FILL
		ctrl.visible = (id == _active_b) if target_pane == _pane_b else (id == _active_a)

	if _pane_a.empty_hint:
		_pane_a.empty_hint.visible = display_a.is_empty()
		if _pane_a.empty_hint.visible:
			_pane_a.empty_hint.text = HFTranslationType.t("Drag a tab here to dock or split")

	var hide_a_header := auto_hide_single_header and not show_b and display_a.size() <= 1
	if _pane_a.header_bg:
		_pane_a.header_bg.visible = not hide_a_header
	if _pane_a.body_frame:
		var bf_sb := _pane_a.body_frame.get_theme_stylebox("panel")
		if bf_sb is StyleBoxFlat:
			var r_top := 6 if hide_a_header else 0
			(bf_sb as StyleBoxFlat).corner_radius_top_left = r_top
			(bf_sb as StyleBoxFlat).corner_radius_top_right = r_top
	if _pane_b.header_bg:
		_pane_b.header_bg.visible = true
	if _split_btn != null and is_instance_valid(_split_btn):
		var target_slot: Control = _pane_b.right_slot if (hide_a_header and show_b and _pane_b.right_slot != null) else _pane_a.right_slot
		if target_slot != null and _split_btn.get_parent() != target_slot:
			if _split_btn.get_parent():
				_split_btn.get_parent().remove_child(_split_btn)
			target_slot.add_child(_split_btn)

	_update_split_orientation()
	_rebuild_tab_strips(display_a, show_b)


func _rebuild_tab_strips(display_a: Array[String] = [], show_b: bool = false) -> void:
	if display_a.is_empty() and not _modules.is_empty():
		show_b = (_split_mode != SplitMode.SINGLE and not _pane_b_ids.is_empty())
		display_a = _pane_a_ids.duplicate()
		if not show_b:
			for id in _pane_b_ids:
				if not display_a.has(id):
					display_a.append(id)
	_fill_strip(_pane_a, display_a, _active_a, 0)
	if show_b:
		_fill_strip(_pane_b, _pane_b_ids, _active_b, 1)


func _make_tab_styles(pane_bg: Color, font_col: Color) -> Dictionary:
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = 11
	empty.content_margin_right = 11
	empty.content_margin_top = 4
	empty.content_margin_bottom = 4

	var hover := StyleBoxFlat.new()
	hover.bg_color = Color(font_col.r, font_col.g, font_col.b, 0.08)
	hover.corner_radius_top_left = 4
	hover.corner_radius_top_right = 4
	hover.corner_radius_bottom_left = 0
	hover.corner_radius_bottom_right = 0
	hover.content_margin_left = 11
	hover.content_margin_right = 11
	hover.content_margin_top = 4
	hover.content_margin_bottom = 4

	# Godot 4.8 modern TabContainer style: zero top accent line, flush bottom join
	var selected := StyleBoxFlat.new()
	selected.bg_color = pane_bg
	selected.set_border_width_all(0)
	selected.corner_radius_top_left = 4
	selected.corner_radius_top_right = 4
	selected.corner_radius_bottom_left = 0
	selected.corner_radius_bottom_right = 0
	selected.content_margin_left = 11
	selected.content_margin_right = 11
	selected.content_margin_top = 4
	selected.content_margin_bottom = 4

	return {"normal": empty, "hover": hover, "selected": selected}


func _fill_strip(pane: _PaneSurface, ids: Array[String], active_id: String, pane_idx: int) -> void:
	if not pane or not pane.tab_strip:
		return
	for ch in pane.tab_strip.get_children():
		pane.tab_strip.remove_child(ch)
		ch.queue_free()
	var font_col := HFEditorTheme.get_editor_color(_base_control, self, "font_color", Color(0.85, 0.85, 0.85))
	var muted_col := Color(font_col.r, font_col.g, font_col.b, 0.68)
	var pane_bg := _resolve_panel_bg_color()
	var styles := _make_tab_styles(pane_bg, font_col)

	for id in ids:
		if not _modules.has(id):
			continue
		var title_key: String = str(_modules[id]["title_key"])
		var label_text := HFTranslationType.t(title_key)
		var is_sel := (id == active_id)
		var btn := Button.new()
		btn.text = label_text
		var icon_list: Array = HFSplitWorkspace.get_module_icon_names(id)
		if not icon_list.is_empty():
			var ic := HFEditorTheme.find_editor_icon(_base_control, self, icon_list)
			if ic:
				btn.icon = ic
		btn.add_theme_constant_override("icon_max_width", 14)
		btn.add_theme_constant_override("h_separation", 6)
		btn.toggle_mode = false
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size.y = 30
		btn.add_theme_stylebox_override("normal", styles["selected"] if is_sel else styles["normal"])
		btn.add_theme_stylebox_override("hover", styles["selected"] if is_sel else styles["hover"])
		btn.add_theme_stylebox_override("pressed", styles["selected"])
		btn.add_theme_color_override("font_color", font_col if is_sel else muted_col)
		btn.add_theme_color_override("font_hover_color", font_col)
		btn.add_theme_color_override("font_pressed_color", font_col)
		var mod_id := id
		btn.pressed.connect(func():
			if _dragging_module != "":
				return
			if pane_idx == 0:
				_active_a = mod_id
			else:
				_active_b = mod_id
			_sync_panes()
			_emit_layout_changed()
		)
		btn.gui_input.connect(func(ev: InputEvent):
			if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
				_show_tab_menu(mod_id, pane_idx, ev.global_position)
		)
		var ws_ref := self
		var base_ref := _base_control
		var ws_id_val := workspace_id
		btn.set_drag_forwarding(
			func(_pos: Vector2):
				HFSplitWorkspace._active_drag_consumed = false
				HFSplitWorkspace._dragging_tab_active = true
				ws_ref._dragging_module = mod_id
				var preview := HFSplitWorkspace.build_drag_preview(
					base_ref, mod_id, label_text, ws_id_val
				)
				btn.set_drag_preview(preview)
				return {
					"type": "hf_workspace_tab",
					"module_id": mod_id,
					"from_workspace": ws_id_val,
					"from_pane": pane_idx,
				},
			Callable(),
			Callable()
		)
		pane.tab_strip.add_child(btn)


func _show_tab_menu(module_id: String, pane_idx: int, global_pos: Vector2) -> void:
	_context_module = module_id
	_context_pane = pane_idx
	if not _context_menu:
		_context_menu = PopupMenu.new()
		_context_menu.id_pressed.connect(_on_tab_menu_id)
		add_child(_context_menu)
	_context_menu.clear()
	if _modules.size() >= 2:
		_context_menu.add_item(HFTranslationType.t("Move to Other Split"), 1)
	_context_menu.add_item(HFTranslationType.t("Pop Out to Window"), 2)
	if workspace_id == "main":
		_context_menu.add_item(HFTranslationType.t("Move to Bottom Workspace"), 3)
	else:
		_context_menu.add_item(HFTranslationType.t("Move to Main Workspace"), 3)
	_context_menu.add_separator()
	_context_menu.add_item(HFTranslationType.t("Reset Layout / Reclaim All Floating"), 4)
	_context_menu.position = Vector2i(global_pos)
	_context_menu.popup()


func _on_tab_menu_id(id: int) -> void:
	if id == 4:
		reset_layout_requested.emit()
		return
	if _context_module == "":
		return
	match id:
		1:
			var target_pane := 1 if _context_pane == 0 else 0
			var zone := "bottom" if target_pane == 1 else "top"
			if not _allows_vertical_split() or _split_mode == SplitMode.HORIZONTAL:
				zone = "right" if target_pane == 1 else "left"
			apply_drop(_context_module, _context_pane, target_pane, zone)
		2:
			popout_requested.emit(_context_module, Vector2(DisplayServer.mouse_get_position()))
		3:
			dock_move_requested.emit(_context_module, "bottom" if workspace_id == "main" else "main")


func _emit_layout_changed() -> void:
	if not _restoring:
		layout_changed.emit(export_state())
