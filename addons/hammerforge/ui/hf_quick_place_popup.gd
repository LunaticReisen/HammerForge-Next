@tool
class_name HFQuickPlacePopup
extends PanelContainer
## Blender Shift+A style quick search-and-place popup over the 3D viewport.
## Searches object templates, custom .tscn favorites, and brush prefabs.

const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFPrefabType = preload("res://addons/hammerforge/hf_prefab.gd")
const HFPluginDropHandler = preload("res://addons/hammerforge/plugin_drop_handler.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

var _plugin: Object = null
var _base_control: Control = null
var _backdrop: Control = null
var _search: LineEdit = null
var _list: ItemList = null
var _entries: Array[Dictionary] = []
var _filtered: Array[Dictionary] = []


func _init() -> void:
	name = "HFQuickPlacePopup"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(310, 260)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)

	_search = LineEdit.new()
	_search.placeholder_text = HFTranslationType.t("Shift+A Quick Place (object / .tscn / prefab)...")
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String): _apply_filter())
	_search.gui_input.connect(_on_search_key)
	vbox.add_child(_search)

	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.custom_minimum_size = Vector2(290, 190)
	_list.item_activated.connect(_on_item_activated)
	_list.item_clicked.connect(func(index: int, _at_position: Vector2, mouse_button_index: int):
		if mouse_button_index == MOUSE_BUTTON_LEFT:
			_on_item_activated(index)
	)
	_list.gui_input.connect(_on_list_gui_input)
	vbox.add_child(_list)

	var hint := Label.new()
	hint.text = HFTranslationType.t("Enter: Stamp Place · Esc: Close")
	hint.add_theme_font_size_override("font_size", 11)
	vbox.add_child(hint)

	_backdrop = Control.new()
	_backdrop.name = "HFQuickPlaceBackdrop"
	_backdrop.visible = false
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton:
			var mb := ev as InputEventMouseButton
			if mb.pressed and (mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT):
				if not get_rect().has_point(mb.position):
					hide_popup()
			_backdrop.accept_event()
		elif ev is InputEventMouseMotion:
			_backdrop.accept_event()
	)


func _exit_tree() -> void:
	if _backdrop and is_instance_valid(_backdrop) and _backdrop.get_parent() != null:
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
	add_theme_stylebox_override("panel", HFEditorTheme.make_hud_surface_stylebox(base, self))
	if _search and base and base.has_theme_icon("Search", "EditorIcons"):
		_search.right_icon = base.get_theme_icon("Search", "EditorIcons")


func is_active() -> bool:
	return visible


func show_popup() -> void:
	_rebuild_entries()
	var host := get_parent() as Control
	if host != null:
		if _backdrop.get_parent() != host:
			if _backdrop.get_parent():
				_backdrop.get_parent().remove_child(_backdrop)
			host.add_child(_backdrop)
		_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_backdrop.visible = true
		host.move_child(_backdrop, host.get_child_count() - 1)
		host.move_child(self, host.get_child_count() - 1)
		var pos: Vector2 = _plugin.last_3d_mouse_pos if _plugin else host.size * 0.5
		position = Vector2(
			clampf(pos.x - size.x * 0.5, 12.0, maxf(12.0, host.size.x - custom_minimum_size.x - 12.0)),
			clampf(pos.y - 30.0, 12.0, maxf(12.0, host.size.y - custom_minimum_size.y - 12.0))
		)
	visible = true
	_search.text = ""
	_apply_filter()
	_search.grab_focus()


func hide_popup() -> void:
	visible = false
	if _backdrop:
		_backdrop.visible = false


func _rebuild_entries() -> void:
	_entries.clear()
	var dock = _plugin.get("dock") if _plugin else null
	if dock and dock.get("object_browser"):
		for item in dock.object_browser.get_items():
			var drag_data: Dictionary = dock.object_browser._build_drag_data(item)
			_entries.append({
				"label": "%s [%s]" % [item["display_name"], HFTranslationType.t("Object")],
				"search": str(item["search"]),
				"kind": "object",
				"data": drag_data,
			})
	# Include brush prefabs from Prefab Library
	if dock and dock.get("_prefab_library"):
		var lib = dock.get("_prefab_library")
		if lib.has_method("get_prefab_paths"):
			for p in lib.get_prefab_paths():
				var path := str(p)
				var pname := path.get_file().get_basename()
				_entries.append({
					"label": "%s [%s]" % [pname, HFTranslationType.t("Prefab")],
					"search": (pname + " " + path + " prefab").to_lower(),
					"kind": "prefab",
					"path": path,
				})


func _apply_filter() -> void:
	var q := _search.text.strip_edges().to_lower() if _search else ""
	_filtered.clear()
	_list.clear()
	for e in _entries:
		if q == "" or str(e["search"]).contains(q) or str(e["label"]).to_lower().contains(q):
			_filtered.append(e)
			_list.add_item(str(e["label"]))
	if _list.item_count > 0:
		_list.select(0)


func _on_search_key(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed:
		return
	var kev := event as InputEventKey
	if kev.keycode == KEY_ESCAPE:
		hide_popup()
		_search.accept_event()
	elif kev.keycode == KEY_DOWN and _list.item_count > 0:
		var sel: PackedInt32Array = _list.get_selected_items()
		var idx: int = (sel[0] + 1) % _list.item_count if not sel.is_empty() else 0
		_list.select(idx)
		_list.ensure_current_is_visible()
		_search.accept_event()
	elif kev.keycode == KEY_UP and _list.item_count > 0:
		var sel: PackedInt32Array = _list.get_selected_items()
		var idx: int = (sel[0] - 1 + _list.item_count) % _list.item_count if not sel.is_empty() else 0
		_list.select(idx)
		_list.ensure_current_is_visible()
		_search.accept_event()
	elif kev.keycode == KEY_ENTER or kev.keycode == KEY_KP_ENTER:
		var sel: PackedInt32Array = _list.get_selected_items()
		if not sel.is_empty():
			_on_item_activated(sel[0])
		_search.accept_event()


func _gui_input(event: InputEvent) -> void:
	if visible and (event is InputEventMouseButton or event is InputEventMouseMotion):
		accept_event()


func _on_list_gui_input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT:
			var idx := _list.get_item_at_position(mb.position, true)
			if idx >= 0:
				_on_item_activated(idx)
				_list.accept_event()
	elif event is InputEventKey and event.pressed:
		var kev := event as InputEventKey
		if kev.keycode == KEY_ESCAPE:
			hide_popup()
			_list.accept_event()
		elif kev.keycode == KEY_ENTER or kev.keycode == KEY_KP_ENTER:
			var sel: PackedInt32Array = _list.get_selected_items()
			if not sel.is_empty():
				_on_item_activated(sel[0])
			_list.accept_event()


func _on_item_activated(index: int) -> void:
	if not visible or index < 0 or index >= _filtered.size():
		return
	var entry: Dictionary = _filtered[index]
	hide_popup()
	if entry["kind"] == "object" and _plugin and _plugin.has_method("start_object_stamp"):
		_plugin.start_object_stamp(entry["data"])
	elif entry["kind"] == "prefab" and _plugin:
		var root = _plugin.active_root if _plugin.active_root else _plugin._get_level_root()
		var prefab = HFPrefabType.load_from_file(str(entry["path"]))
		if root and prefab:
			HFPluginDropHandler.handle_prefab_drop(_plugin, _plugin.last_3d_mouse_pos, {"type": "hammerforge_prefab", "path": entry["path"]})
