@tool
class_name HFViewportCornerBar
extends PanelContainer
## Translucent bottom-right 3D viewport pill for View Filters and LevelRoot-ordered Visgroups.
## Popovers open upwards above the pill so they stay clear of the top-right XYZ gizmo.

const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFViewFiltersType = preload("res://addons/hammerforge/hf_view_filters.gd")
const HFPluginViewCommands = preload("res://addons/hammerforge/plugin_view_commands.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

var _plugin: Object = null
var _base_control: Control = null
var _margin: MarginContainer
var _hbox: HBoxContainer
var _filter_btn: Button
var _group_btn: Button
var _shading_btn: Button
var _hud_scale := 1.0

var _backdrop: Control = null
var _popover: PanelContainer = null
var _pop_vbox: VBoxContainer = null
var _active_kind := ""  # "filter" | "group" | "shading" | ""


func _init() -> void:
	name = "HFViewportCornerBar"
	mouse_filter = Control.MOUSE_FILTER_STOP

	var margin := MarginContainer.new()
	_margin = margin
	margin.add_theme_constant_override("margin_left", 4)
	margin.add_theme_constant_override("margin_right", 4)
	margin.add_theme_constant_override("margin_top", 3)
	margin.add_theme_constant_override("margin_bottom", 3)
	add_child(margin)

	_hbox = HBoxContainer.new()
	_hbox.add_theme_constant_override("separation", 3)
	margin.add_child(_hbox)

	_filter_btn = Button.new()
	_filter_btn.flat = true
	_filter_btn.focus_mode = Control.FOCUS_NONE
	_filter_btn.text = HFTranslationType.t("Filter") + " ▾"
	_filter_btn.tooltip_text = HFTranslationType.t("View Filters")
	_filter_btn.add_theme_constant_override("icon_max_width", 14)
	_filter_btn.pressed.connect(toggle_menu.bind("filter"))
	_hbox.add_child(_filter_btn)

	_hbox.add_child(VSeparator.new())

	_group_btn = Button.new()
	_group_btn.flat = true
	_group_btn.focus_mode = Control.FOCUS_NONE
	_group_btn.text = HFTranslationType.t("Groups") + " ▾"
	_group_btn.tooltip_text = HFTranslationType.t("Visgroups & Groups")
	_group_btn.add_theme_constant_override("icon_max_width", 14)
	_group_btn.pressed.connect(toggle_menu.bind("group"))
	_hbox.add_child(_group_btn)

	_hbox.add_child(VSeparator.new())

	_shading_btn = Button.new()
	_shading_btn.flat = true
	_shading_btn.focus_mode = Control.FOCUS_NONE
	_shading_btn.text = HFTranslationType.t("Solid") + " ▾"
	_shading_btn.tooltip_text = HFTranslationType.t("Viewport Shading — X-Ray (Alt+Z) / Wireframe (Shift+Z)")
	_shading_btn.add_theme_constant_override("icon_max_width", 14)
	_shading_btn.pressed.connect(toggle_menu.bind("shading"))
	_hbox.add_child(_shading_btn)

	_backdrop = Control.new()
	_backdrop.name = "HFCornerPopoverBackdrop"
	_backdrop.visible = false
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.focus_mode = Control.FOCUS_NONE
	_backdrop.gui_input.connect(_on_backdrop_input)

	_popover = PanelContainer.new()
	_popover.name = "HFCornerPopover"
	_popover.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.add_child(_popover)

	var pm := MarginContainer.new()
	pm.add_theme_constant_override("margin_left", 8)
	pm.add_theme_constant_override("margin_right", 8)
	pm.add_theme_constant_override("margin_top", 8)
	pm.add_theme_constant_override("margin_bottom", 8)
	_popover.add_child(pm)

	_pop_vbox = VBoxContainer.new()
	_pop_vbox.add_theme_constant_override("separation", 4)
	pm.add_child(_pop_vbox)
	add_child(_backdrop)


func _exit_tree() -> void:
	if _backdrop and is_instance_valid(_backdrop) and _backdrop.get_parent() != self:
		_backdrop.queue_free()


func setup(plugin: Object, base_control: Control = null) -> void:
	_plugin = plugin
	refresh_theme_colors(base_control)


func refresh_theme_colors(base_control: Control = null) -> void:
	if base_control != null:
		_base_control = base_control
	var base := _base_control
	if base == null and Engine.is_editor_hint():
		base = EditorInterface.get_base_control()
	var sb := HFEditorTheme.make_hud_surface_stylebox(base, self)
	add_theme_stylebox_override("panel", sb)
	if _popover:
		_popover.add_theme_stylebox_override("panel", HFEditorTheme.make_hud_surface_stylebox(base, self))
	if base:
		if base.has_theme_icon("GuiVisibilityVisible", "EditorIcons"):
			_filter_btn.icon = base.get_theme_icon("GuiVisibilityVisible", "EditorIcons")
		if base.has_theme_icon("Groups", "EditorIcons"):
			_group_btn.icon = base.get_theme_icon("Groups", "EditorIcons")
		if _shading_btn and base.has_theme_icon("CubeMesh", "EditorIcons"):
			_shading_btn.icon = base.get_theme_icon("CubeMesh", "EditorIcons")
	sync_badge()
	_apply_scale_metrics()


func apply_hud_scale(scale: float) -> void:
	var s := clampf(scale, 0.5, 3.0)
	if absf(s - _hud_scale) <= 0.005:
		return
	_hud_scale = s
	_apply_scale_metrics()
	update_minimum_size()


func _apply_scale_metrics() -> void:
	var s := _hud_scale
	if _margin:
		var mx := maxi(3, roundi(4.0 * s))
		var my := maxi(2, roundi(3.0 * s))
		_margin.add_theme_constant_override("margin_left", mx)
		_margin.add_theme_constant_override("margin_right", mx)
		_margin.add_theme_constant_override("margin_top", my)
		_margin.add_theme_constant_override("margin_bottom", my)
	if _hbox:
		_hbox.add_theme_constant_override("separation", maxi(2, roundi(3.0 * s)))
	var fs := maxi(9, roundi(12.0 * s))
	var icon_max := maxi(10, roundi(14.0 * s))
	var bh := maxi(20, roundi(26.0 * s))
	for btn in [_filter_btn, _group_btn, _shading_btn]:
		if btn and is_instance_valid(btn):
			btn.add_theme_font_size_override("font_size", fs)
			btn.add_theme_constant_override("icon_max_width", icon_max)
			btn.custom_minimum_size.y = bh


func sync_badge() -> void:
	var root = _plugin.active_root if _plugin and _plugin.active_root else (_plugin._get_level_root() if _plugin else null)
	var hidden: Dictionary = root.view_filters if root and root.get("view_filters") is Dictionary else {}
	if hidden.is_empty():
		_filter_btn.text = HFTranslationType.t("Filter") + " ▾"
	else:
		_filter_btn.text = "%s (%d) ▾" % [HFTranslationType.t("Filter"), hidden.size()]
	if _shading_btn and is_instance_valid(_shading_btn):
		var sh = _plugin.get("_viewport_shading") if _plugin else null
		var is_xray := sh != null and bool(sh.get("xray_enabled"))
		var is_wire := sh != null and bool(sh.get("wireframe_enabled"))
		var is_wire_ov := sh != null and bool(sh.get("wireframe_overlay_enabled"))
		if is_xray and is_wire:
			_shading_btn.text = HFTranslationType.t("X-Ray") + "+" + HFTranslationType.t("Wire") + " ▾"
		elif is_xray and is_wire_ov:
			_shading_btn.text = HFTranslationType.t("X-Ray") + "+" + HFTranslationType.t("Wire Overlay") + " ▾"
		elif is_xray:
			_shading_btn.text = HFTranslationType.t("X-Ray") + " ▾"
		elif is_wire:
			_shading_btn.text = HFTranslationType.t("Wire") + " ▾"
		elif is_wire_ov:
			_shading_btn.text = HFTranslationType.t("Solid") + "+" + HFTranslationType.t("Wire") + " ▾"
		else:
			_shading_btn.text = HFTranslationType.t("Solid") + " ▾"
		var active_col := HFEditorTheme.get_editor_color(_base_control, self, "accent_color", Color(0.35, 0.72, 1.0))
		var normal_col := HFEditorTheme.get_editor_color(_base_control, self, "font_color", Color.WHITE)
		_shading_btn.add_theme_color_override("icon_normal_color", active_col if (is_xray or is_wire or is_wire_ov) else normal_col)


func toggle_menu(kind: String) -> void:
	if _backdrop.visible and _active_kind == kind:
		close_menu()
		return
	_active_kind = kind
	_rebuild_popover(kind)
	var host := get_parent() as Control
	if host == null:
		return
	if _backdrop.get_parent() != host:
		if _backdrop.get_parent():
			_backdrop.get_parent().remove_child(_backdrop)
		host.add_child(_backdrop)
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.visible = true
	host.move_child(_backdrop, host.get_child_count() - 1)
	_position_popover_above(host)


func close_menu() -> void:
	_active_kind = ""
	if _backdrop:
		_backdrop.visible = false


func _on_backdrop_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
		if not _popover.get_rect().has_point((event as InputEventMouseButton).position):
			close_menu()
			_backdrop.accept_event()


func _position_popover_above(host: Control) -> void:
	var pop_size := _popover.get_combined_minimum_size()
	var w := maxf(248.0, pop_size.x)
	var h := maxf(140.0, pop_size.y)
	var right_x := clampf(position.x + size.x, w + 8.0, maxf(w + 8.0, host.size.x - 10.0))
	var top_y := clampf(position.y - h - 6.0, 8.0, maxf(8.0, host.size.y - h - 8.0))
	_popover.position = Vector2(right_x - w, top_y)
	_popover.size = Vector2(w, h)


func _rebuild_popover(kind: String) -> void:
	for ch in _pop_vbox.get_children():
		_pop_vbox.remove_child(ch)
		ch.queue_free()
	if kind == "filter":
		_build_filter_popover()
	elif kind == "shading":
		_build_shading_popover()
	else:
		_build_groups_popover()


func _build_shading_popover() -> void:
	var root = _plugin.active_root if _plugin and _plugin.active_root else (_plugin._get_level_root() if _plugin else null)
	var sh = _plugin.get("_viewport_shading") if _plugin else null
	var title := Label.new()
	title.text = HFTranslationType.t("Viewport Shading")
	_pop_vbox.add_child(title)

	var xray_cb := CheckBox.new()
	xray_cb.text = HFTranslationType.t("X-Ray") + " (Alt+Z)"
	xray_cb.button_pressed = sh != null and bool(sh.get("xray_enabled"))
	xray_cb.focus_mode = Control.FOCUS_NONE
	xray_cb.toggled.connect(func(pressed: bool):
		if _plugin and _plugin.has_method("set_viewport_xray"):
			_plugin.set_viewport_xray(pressed, root)
		sync_badge()
	)
	_pop_vbox.add_child(xray_cb)

	var wire_cb := CheckBox.new()
	wire_cb.text = HFTranslationType.t("Wire") + " (Shift+Z)"
	wire_cb.button_pressed = sh != null and bool(sh.get("wireframe_enabled"))
	wire_cb.focus_mode = Control.FOCUS_NONE
	wire_cb.toggled.connect(func(pressed: bool):
		if _plugin and _plugin.has_method("set_viewport_wireframe"):
			_plugin.set_viewport_wireframe(pressed)
		sync_badge()
	)
	_pop_vbox.add_child(wire_cb)

	var wire_ov_cb := CheckBox.new()
	wire_ov_cb.text = HFTranslationType.t("Wireframe Overlay") + " (Shift+W)"
	wire_ov_cb.button_pressed = sh != null and bool(sh.get("wireframe_overlay_enabled"))
	wire_ov_cb.focus_mode = Control.FOCUS_NONE
	wire_ov_cb.toggled.connect(func(pressed: bool):
		if _plugin and _plugin.has_method("set_viewport_wireframe_overlay"):
			_plugin.set_viewport_wireframe_overlay(pressed, root)
		sync_badge()
	)
	_pop_vbox.add_child(wire_ov_cb)

	_pop_vbox.add_child(HSeparator.new())
	var style_lbl := Label.new()
	style_lbl.text = HFTranslationType.t("X-Ray rendering mode")
	_pop_vbox.add_child(style_lbl)

	var style_opt := OptionButton.new()
	style_opt.focus_mode = Control.FOCUS_NONE
	style_opt.add_item(HFTranslationType.t("Smooth (Dual-Pass)"), 0)
	style_opt.add_item(HFTranslationType.t("Anti-Flip (Alpha Hash)"), 1)
	if sh != null:
		style_opt.select(clampi(int(sh.get("xray_style")), 0, 1))
	style_opt.item_selected.connect(func(idx: int):
		var prefs = _plugin.get("_user_prefs") if _plugin else null
		if prefs != null:
			prefs.set_pref("xray_style", idx)
			prefs.save()
		if _plugin and _plugin.has_method("_sync_viewport_shading_prefs"):
			_plugin._sync_viewport_shading_prefs()
	)
	_pop_vbox.add_child(style_opt)


func _build_filter_popover() -> void:
	var dock = _plugin.get("dock") if _plugin else null
	var root = _plugin.active_root if _plugin and _plugin.active_root else (_plugin._get_level_root() if _plugin else null)
	var hidden: Dictionary = root.view_filters if root and root.get("view_filters") is Dictionary else {}

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 4)
	_pop_vbox.add_child(hdr)
	var title := Label.new()
	title.text = HFTranslationType.t("View Filters")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	var show_all := Button.new()
	show_all.text = HFTranslationType.t("Show All")
	show_all.pressed.connect(func():
		Engine.set_meta("hf_hide_puzzle_wires", false)
		if dock and dock.has_method("_on_view_filters_show_all"):
			dock._on_view_filters_show_all()
		sync_badge()
		_rebuild_popover("filter")
	)
	hdr.add_child(show_all)

	var iso_btn := Button.new()
	iso_btn.text = HFTranslationType.t("Isolate") + " (/)"
	iso_btn.pressed.connect(func():
		if _plugin and root:
			HFPluginViewCommands.isolate_selection(_plugin, root)
		close_menu()
	)
	hdr.add_child(iso_btn)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 2)
	_pop_vbox.add_child(grid)

	for k in HFViewFiltersType.KINDS:
		var cb := CheckBox.new()
		cb.text = HFTranslationType.t(HFViewFiltersType.LABELS.get(k, k))
		cb.button_pressed = not hidden.has(k)
		cb.focus_mode = Control.FOCUS_NONE
		cb.toggled.connect(func(shown: bool):
			if dock and dock.has_method("_on_view_filter_toggled"):
				dock._on_view_filter_toggled(shown, k)
			sync_badge()
		)
		grid.add_child(cb)

	var wire_cb := CheckBox.new()
	wire_cb.text = HFTranslationType.t("Puzzle Wires")
	wire_cb.button_pressed = not bool(Engine.get_meta("hf_hide_puzzle_wires", false))
	wire_cb.focus_mode = Control.FOCUS_NONE
	wire_cb.toggled.connect(func(pressed: bool):
		Engine.set_meta("hf_hide_puzzle_wires", not pressed)
	)
	grid.add_child(wire_cb)


func _build_groups_popover() -> void:
	var dock = _plugin.get("dock") if _plugin else null
	var root = _plugin.active_root if _plugin and _plugin.active_root else (_plugin._get_level_root() if _plugin else null)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 4)
	_pop_vbox.add_child(hdr)
	var title := Label.new()
	title.text = HFTranslationType.t("Visgroups & Groups")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	var show_all := Button.new()
	show_all.text = HFTranslationType.t("Show All")
	show_all.pressed.connect(func():
		if root:
			HFPluginViewCommands.show_hidden(_plugin, root)
			if root.visgroup_system:
				for vg_name in root.visgroup_system.get_visgroup_names():
					root.set_visgroup_visible(vg_name, true)
		_rebuild_popover("group")
	)
	hdr.add_child(show_all)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(240, 150)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_pop_vbox.add_child(scroll)

	var list_box := VBoxContainer.new()
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_box.add_theme_constant_override("separation", 2)
	scroll.add_child(list_box)

	var ordered_names := _ordered_visgroups_by_level_root(root)
	if ordered_names.is_empty():
		var empty_lbl := Label.new()
		empty_lbl.text = HFTranslationType.t("No visgroups in level")
		list_box.add_child(empty_lbl)
		return

	for vg_name in ordered_names:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		list_box.add_child(row)

		var is_vis: bool = root.visgroup_system.is_visgroup_visible(vg_name) if root and root.visgroup_system else true
		var eye := CheckBox.new()
		eye.button_pressed = is_vis
		eye.focus_mode = Control.FOCUS_NONE
		eye.text = vg_name
		eye.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		eye.toggled.connect(func(shown: bool):
			if root and root.has_method("set_visgroup_visible"):
				root.set_visgroup_visible(vg_name, shown)
		)
		row.add_child(eye)

		var sel_btn := Button.new()
		sel_btn.text = HFTranslationType.t("Select")
		sel_btn.pressed.connect(func():
			if dock and dock.has_method("_select_visgroup_members"):
				dock._select_visgroup_members(vg_name)
			close_menu()
		)
		row.add_child(sel_btn)


## Sort visgroups by first appearance order in LevelRoot's scene tree hierarchy.
static func _ordered_visgroups_by_level_root(root: Node) -> Array[String]:
	var out: Array[String] = []
	if root == null or not root.get("visgroup_system"):
		return out
	var vgs = root.visgroup_system
	var all_names: Array = vgs.get_visgroup_names()
	var seen := {}
	if root.has_method("_iter_pick_nodes"):
		for node in root._iter_pick_nodes():
			for vg in vgs.get_visgroups_of(node):
				var s := str(vg)
				if not seen.has(s):
					seen[s] = true
					out.append(s)
	for vg in all_names:
		var s := str(vg)
		if not seen.has(s):
			seen[s] = true
			out.append(s)
	return out
