@tool
class_name HFObjectBrowser
extends VBoxContainer
## Source 2-style compact visual asset browser for HammerForge Objects tab.
## Supports native Node3D/PackedScene presets, 4-5 column tile grid or compact list,
## drag-to-viewport placement, click-to-stamp, star favorites, multi-select categories,
## and .tscn drop-in pinning.

signal object_stamp_requested(drag_data: Dictionary)
signal status_changed(text: String)

const HFUIFactoryType = preload("hf_ui_factory.gd")
const HFThemeUtils = preload("hf_theme_utils.gd")
const HFEditorTheme = preload("hf_editor_theme.gd")
const HFCollapsibleSectionType = preload("collapsible_section.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

const THUMB_MIN := 44
const THUMB_MAX := 112
const THUMB_DEFAULT := 56

const CAT_FAV := "favorites"
const CAT_LIGHTS_AUDIO := "lights_audio"
const CAT_ENEMIES := "enemies"
const CAT_PICKUPS := "pickups"
const CAT_MECH := "mechanisms"
const CAT_CUSTOM := "custom"
const CAT_LEGACY := "legacy"

const CATEGORY_DEFS := [
	{"id": CAT_FAV, "label": "Favorites"},
	{"id": CAT_LIGHTS_AUDIO, "label": "Lights & Audio"},
	{"id": CAT_ENEMIES, "label": "Enemies"},
	{"id": CAT_PICKUPS, "label": "Props & Pickups"},
	{"id": CAT_MECH, "label": "Puzzles & Logic"},
	{"id": CAT_CUSTOM, "label": "Custom Scenes"},
	{"id": CAT_LEGACY, "label": "Legacy Entities"},
]

var _base_control: Control = null
var _user_prefs = null
var _definitions: Array = []
var _items: Array[Dictionary] = []

var _search_line: LineEdit
var _size_slider: HSlider
var _view_toggle_btn: Button
var _cat_section: HFCollapsibleSectionType
var _cat_toggle_btn: Button
var _cat_menu_btn: MenuButton
var _cat_reset_btn: Button
var _cat_box: PanelContainer
var _cat_checks: Dictionary = {}
var _selected_cats: Dictionary = {}

var _frame: PanelContainer
var _scroll: ScrollContainer
var _grid: GridContainer
var _drop_hint: Label

var _favorites: Dictionary = {}
var _thumb_size: int = THUMB_DEFAULT
var _list_mode: bool = false
var _active_key := ""
var _preview_cache: Dictionary = {}
var _preview_pending: Dictionary = {}
var _thumb_queue: Array[String] = []
var _thumb_rendering := false
var _svg_cache: Dictionary = {}
var _star_on_icon: Texture2D = null
var _star_off_icon: Texture2D = null
var _file_dialog: EditorFileDialog = null
var _dir_dialog: EditorFileDialog = null
var _context_menu: PopupMenu = null
var _context_item: Dictionary = {}
var _remove_btn: Button = null
var _layout_box: BoxContainer = null
var _controls_box: VBoxContainer = null
var _grid_box: VBoxContainer = null
var _grip: Control = null
var suppress_bottom_grip: bool = false
var _saved_frame_h: float = 300.0

const SUPPORTED_MODEL_EXTS := ["tscn", "scn", "glb", "gltf", "obj", "fbx"]


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 4)
	_build_star_icons()
	_build_ui()


func setup(base_control: Control, user_prefs) -> void:
	_base_control = base_control
	set_user_prefs(user_prefs)
	refresh_theme_colors()


func set_user_prefs(prefs) -> void:
	_user_prefs = prefs
	_favorites.clear()
	if _user_prefs:
		for k in _user_prefs.get_favorite_objects():
			var key := str(k)
			if key != "":
				_favorites[key] = true
		_thumb_size = _user_prefs.get_object_thumb_size()
		_list_mode = _user_prefs.get_object_view_list()
		if _frame and _user_prefs.has_method("get_object_grid_height"):
			_frame.custom_minimum_size.y = float(_user_prefs.get_object_grid_height())
		if _size_slider:
			_size_slider.set_value_no_signal(_thumb_size)
		if _view_toggle_btn:
			_view_toggle_btn.set_pressed_no_signal(_list_mode)
	_rebuild_items()


func set_definitions(defs: Array) -> void:
	_definitions = defs.duplicate()
	_rebuild_items()


func get_items() -> Array[Dictionary]:
	return _items.duplicate()


func set_active_key(key: String) -> void:
	_active_key = key
	_rebuild_grid()


func refresh_theme_colors() -> void:
	var base := _base_control
	if base == null and Engine.is_editor_hint():
		base = EditorInterface.get_base_control()
	if _frame and is_instance_valid(_frame):
		_frame.add_theme_stylebox_override("panel", HFEditorTheme.make_l2_inner_card_stylebox(base, self, 6, 6, 6))
	if _search_line and base and base.has_theme_icon("Search", "EditorIcons"):
		_search_line.right_icon = base.get_theme_icon("Search", "EditorIcons")
	if _view_toggle_btn and base and base.has_theme_icon("FileList", "EditorIcons"):
		_view_toggle_btn.icon = base.get_theme_icon("FileList", "EditorIcons")
	if _drop_hint:
		_drop_hint.add_theme_color_override("font_color", HFThemeUtils.muted_text(base))
	_rebuild_grid()


func _build_ui() -> void:
	_layout_box = BoxContainer.new()
	_layout_box.vertical = true
	_layout_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_layout_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_layout_box.add_theme_constant_override("separation", 6)
	add_child(_layout_box)

	_controls_box = VBoxContainer.new()
	_controls_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_controls_box.add_theme_constant_override("separation", 4)
	_layout_box.add_child(_controls_box)

	_grid_box = VBoxContainer.new()
	_grid_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_grid_box.add_theme_constant_override("separation", 2)
	_layout_box.add_child(_grid_box)

	# Row 1: Search + Density Slider + List/Grid Toggle
	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 4)
	_controls_box.add_child(top_row)

	_search_line = LineEdit.new()
	_search_line.placeholder_text = HFTranslationType.t("Filter objects (CN / EN)...")
	_search_line.clear_button_enabled = true
	_search_line.custom_minimum_size.x = 120
	_search_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_line.text_changed.connect(func(_t: String): _rebuild_grid())
	top_row.add_child(_search_line)

	_cat_menu_btn = MenuButton.new()
	_cat_menu_btn.flat = false
	_cat_menu_btn.focus_mode = Control.FOCUS_NONE
	_cat_menu_btn.text = HFTranslationType.t("All Categories")
	var cat_popup := _cat_menu_btn.get_popup()
	cat_popup.hide_on_checkable_item_selection = false
	for i in CATEGORY_DEFS.size():
		var def: Dictionary = CATEGORY_DEFS[i]
		cat_popup.add_check_item(HFTranslationType.t(str(def["label"])), i)
		cat_popup.set_item_metadata(i, str(def["id"]))
	cat_popup.add_separator()
	cat_popup.add_item(HFTranslationType.t("Reset"), 999)
	cat_popup.id_pressed.connect(_on_cat_menu_id_pressed)
	top_row.add_child(_cat_menu_btn)

	_size_slider = HSlider.new()
	_size_slider.min_value = THUMB_MIN
	_size_slider.max_value = THUMB_MAX
	_size_slider.step = 4
	_size_slider.value = _thumb_size
	_size_slider.custom_minimum_size.x = 50
	_size_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_size_slider.tooltip_text = HFTranslationType.t("Thumbnail size")
	_size_slider.value_changed.connect(_on_thumb_size_changed)
	top_row.add_child(_size_slider)

	_view_toggle_btn = Button.new()
	_view_toggle_btn.flat = true
	_view_toggle_btn.toggle_mode = true
	_view_toggle_btn.focus_mode = Control.FOCUS_NONE
	_view_toggle_btn.custom_minimum_size = Vector2(24, 24)
	_view_toggle_btn.tooltip_text = HFTranslationType.t("Toggle Grid / Compact List")
	_view_toggle_btn.toggled.connect(_on_view_mode_toggled)
	top_row.add_child(_view_toggle_btn)

	# Row 2: Hidden legacy section kept for compatibility; top_row _cat_menu_btn is primary.
	_cat_section = HFCollapsibleSectionType.create("Category Filter", false)
	_cat_section.visible = false
	_controls_box.add_child(_cat_section)
	var cat_content := _cat_section.get_content()

	var cat_grid := GridContainer.new()
	cat_grid.columns = 3
	cat_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cat_grid.add_theme_constant_override("h_separation", 8)
	cat_grid.add_theme_constant_override("v_separation", 4)
	cat_content.add_child(cat_grid)

	for def in CATEGORY_DEFS:
		var cid: String = def["id"]
		var cb := CheckBox.new()
		cb.text = HFTranslationType.t(def["label"])
		cb.focus_mode = Control.FOCUS_NONE
		cb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cb.add_theme_font_size_override("font_size", 11)
		cb.toggled.connect(_on_cat_toggled.bind(cid))
		cat_grid.add_child(cb)
		_cat_checks[cid] = cb

	var reset_slot := HBoxContainer.new()
	reset_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset_slot.alignment = BoxContainer.ALIGNMENT_END
	cat_grid.add_child(reset_slot)

	_cat_reset_btn = Button.new()
	_cat_reset_btn.text = HFTranslationType.t("Reset")
	_cat_reset_btn.focus_mode = Control.FOCUS_NONE
	_cat_reset_btn.visible = false
	_cat_reset_btn.pressed.connect(_reset_cats)
	reset_slot.add_child(_cat_reset_btn)
	_update_cat_header_text()

	# Row 3: Inset Source-2 Visual Grid Box (user-resizable height)
	_frame = PanelContainer.new()
	_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_frame.custom_minimum_size.y = 300
	_grid_box.add_child(_frame)

	var frame_vbox := VBoxContainer.new()
	frame_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame_vbox.add_theme_constant_override("separation", 3)
	_frame.add_child(frame_vbox)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.resized.connect(_fit_columns)
	frame_vbox.add_child(_scroll)

	_grid = GridContainer.new()
	_grid.columns = 4
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 4)
	_grid.add_theme_constant_override("v_separation", 4)
	_scroll.add_child(_grid)

	_drop_hint = Label.new()
	_drop_hint.text = HFTranslationType.t("Drop .tscn/.glb/.obj here · Click to stamp · Drag to 3D view")
	_drop_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_drop_hint.add_theme_font_size_override("font_size", 11)
	_drop_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	frame_vbox.add_child(_drop_hint)

	var mgmt_row := HBoxContainer.new()
	mgmt_row.add_theme_constant_override("separation", 4)
	frame_vbox.add_child(mgmt_row)

	var add_file_btn := HFUIFactoryType.make_flat_icon_button(
		["Add", "Load"], "Add Scene / Model", "+", _base_control, self
	)
	add_file_btn.tooltip_text = HFTranslationType.t("Add Scene or 3D Model (.tscn/.glb/.obj/.fbx)")
	add_file_btn.pressed.connect(_on_add_scene_pressed)
	mgmt_row.add_child(add_file_btn)

	var add_dir_btn := HFUIFactoryType.make_flat_icon_button(
		["Folder", "Load"], "Add Scan Folder", "Dir", _base_control, self
	)
	add_dir_btn.tooltip_text = HFTranslationType.t("Add Asset Scan Folder")
	add_dir_btn.pressed.connect(_on_add_scan_dir_pressed)
	mgmt_row.add_child(add_dir_btn)

	var refresh_btn := HFUIFactoryType.make_flat_icon_button(
		["Reload", "Refresh"], "Refresh Objects", "R", _base_control, self
	)
	refresh_btn.tooltip_text = HFTranslationType.t("Refresh Scan & 3D Thumbnails")
	refresh_btn.pressed.connect(_on_refresh_objects_pressed)
	mgmt_row.add_child(refresh_btn)

	var mgmt_spacer := Control.new()
	mgmt_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mgmt_row.add_child(mgmt_spacer)

	_remove_btn = HFUIFactoryType.make_flat_icon_button(
		["Remove", "Close"], "Remove Custom Scene", "-", _base_control, self
	)
	_remove_btn.tooltip_text = HFTranslationType.t("Remove Selected Pinned Scene")
	_remove_btn.disabled = true
	_remove_btn.pressed.connect(_on_remove_selected_pressed)
	mgmt_row.add_child(_remove_btn)

	var obj_grip := HFUIFactoryType.make_vertical_resize_handle(
		_frame, 160.0, 720.0,
		func(new_h: int):
			_saved_frame_h = float(new_h)
			if _user_prefs and _user_prefs.has_method("set_object_grid_height"):
				_user_prefs.set_object_grid_height(new_h),
		_base_control
	)
	_grip = obj_grip
	_grid_box.add_child(obj_grip)
	resized.connect(_update_responsive_layout)


func _update_responsive_layout() -> void:
	if not _layout_box or not _controls_box or not _frame:
		return
	# Keep a single top toolbar row above the full-width grid to avoid wasted side columns.
	if not _layout_box.vertical:
		_layout_box.vertical = true
	_controls_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_controls_box.custom_minimum_size.x = 0.0
	if suppress_bottom_grip:
		_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_frame.custom_minimum_size.y = 120.0
		if _grip:
			_grip.visible = false
	else:
		_frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		_frame.custom_minimum_size.y = maxf(160.0, _saved_frame_h)
		if _grip:
			_grip.visible = true
	_fit_columns()
	call_deferred("_fit_columns")


static func _is_supported_asset_path(path: String) -> bool:
	return path.get_extension().to_lower() in SUPPORTED_MODEL_EXTS


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	if not (data is Dictionary):
		return false
	var dtype := str(data.get("type", ""))
	if dtype == "files" or dtype == "files_and_dirs":
		var files = data.get("files", [])
		if files is PackedStringArray or files is Array:
			for f in files:
				var p := str(f)
				if _is_supported_asset_path(p) or p.ends_with("/") or DirAccess.dir_exists_absolute(p):
					return true
	return false


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	if not (data is Dictionary):
		return
	var dtype := str(data.get("type", ""))
	if dtype != "files" and dtype != "files_and_dirs":
		return
	var files = data.get("files", [])
	var scenes: Array = _user_prefs.get_custom_object_scenes() if _user_prefs else []
	var scan_dirs: Array = _user_prefs.get_object_scan_dirs() if (_user_prefs and _user_prefs.has_method("get_object_scan_dirs")) else []
	var added_scene := false
	var added_dir := false
	for f in files:
		var path := str(f)
		if path == "":
			continue
		if path.ends_with("/") or DirAccess.dir_exists_absolute(path):
			var clean_dir := path.trim_suffix("/")
			if not scan_dirs.has(clean_dir):
				scan_dirs.append(clean_dir)
				added_dir = true
			continue
		if _is_supported_asset_path(path) and not scenes.has(path):
			scenes.append(path)
			_favorites["scene:" + path] = true
			added_scene = true
	if _user_prefs:
		if added_scene:
			_user_prefs.set_custom_object_scenes(scenes)
			_user_prefs.set_favorite_objects(_favorites.keys())
		if added_dir and _user_prefs.has_method("set_object_scan_dirs"):
			_user_prefs.set_object_scan_dirs(scan_dirs)
	if added_scene or added_dir:
		_rebuild_items()


func _on_thumb_size_changed(val: float) -> void:
	_thumb_size = clampi(int(val), THUMB_MIN, THUMB_MAX)
	if _user_prefs:
		_user_prefs.set_object_thumb_size(_thumb_size)
	_rebuild_grid()


func _on_view_mode_toggled(pressed: bool) -> void:
	_list_mode = pressed
	if _user_prefs:
		_user_prefs.set_object_view_list(_list_mode)
	_rebuild_grid()


func _toggle_cat_box() -> void:
	if _cat_section:
		_cat_section.set_expanded(not _cat_section.is_expanded())
	elif _cat_box:
		_cat_box.visible = not _cat_box.visible
	_update_cat_header_text()


func _on_cat_toggled(pressed: bool, cid: String) -> void:
	if pressed:
		_selected_cats[cid] = true
	else:
		_selected_cats.erase(cid)
	_update_cat_header_text()
	_rebuild_grid()


func _on_cat_menu_id_pressed(id: int) -> void:
	if id == 999:
		_reset_cats()
		return
	if _cat_menu_btn == null:
		return
	var popup := _cat_menu_btn.get_popup()
	var idx := popup.get_item_index(id)
	if idx < 0:
		return
	var cid := str(popup.get_item_metadata(idx))
	var next_on := not popup.is_item_checked(idx)
	popup.set_item_checked(idx, next_on)
	if _cat_checks.has(cid):
		(_cat_checks[cid] as CheckBox).set_pressed_no_signal(next_on)
	_on_cat_toggled(next_on, cid)


func _reset_cats() -> void:
	_selected_cats.clear()
	for cid in _cat_checks:
		(_cat_checks[cid] as CheckBox).set_pressed_no_signal(false)
	if _cat_menu_btn and is_instance_valid(_cat_menu_btn):
		var popup := _cat_menu_btn.get_popup()
		for i in popup.item_count:
			if popup.is_item_checkable(i):
				popup.set_item_checked(i, false)
	_update_cat_header_text()
	_rebuild_grid()


func _update_cat_header_text() -> void:
	var count := _selected_cats.size()
	var suffix := (
		HFTranslationType.t("All")
		if count == 0
		else HFTranslationType.t("{count} selected").format({"count": count})
	)
	if _cat_menu_btn and is_instance_valid(_cat_menu_btn):
		_cat_menu_btn.text = (
			HFTranslationType.t("All Categories")
			if count == 0
			else "%s (%d)" % [HFTranslationType.t("Category Filter"), count]
		)
	if _cat_section:
		_cat_section.set_note(suffix)
	elif _cat_toggle_btn:
		var arrow := "▾ " if (_cat_box and _cat_box.visible) else "▸ "
		_cat_toggle_btn.text = arrow + HFTranslationType.t("Category Filter") + " (" + suffix + ")"
	if _cat_reset_btn:
		_cat_reset_btn.visible = count > 0


func _rebuild_items() -> void:
	_items.clear()
	var seen_scenes: Dictionary = {}
	for entry in _definitions:
		if not (entry is Dictionary):
			continue
		if bool(entry.get("is_brush_entity", false)):
			continue
		var entity_id := str(entry.get("id", entry.get("classname", entry.get("class", ""))))
		if entity_id == "":
			continue
		var spawn_mode := str(entry.get("spawn_mode", "draft")).to_lower()
		var cat := _classify_entity(entry, entity_id, spawn_mode)
		var display := str(entry.get("display_name", ""))
		if display == "":
			display = entity_id.trim_prefix("sd_").replace("_", " ").capitalize()
		var col := _parse_color(entry.get("color", null), Color(0.55, 0.62, 0.72))
		var ent_scene := str(entry.get("scene", ""))
		if ent_scene != "":
			seen_scenes[ent_scene] = true
		_items.append({
			"key": "ent:" + entity_id,
			"kind": "entity",
			"entity_id": entity_id,
			"display_name": display,
			"search": (display + " " + entity_id + " " + str(entry.get("description", "")) + " " + str(entry.get("class", ""))).to_lower(),
			"category": cat,
			"raw_category": str(entry.get("category", "")),
			"spawn_mode": spawn_mode,
			"scene": ent_scene,
			"node_class": str(entry.get("class", "")),
			"color": col,
			"pinned": false,
		})
	if _user_prefs:
		for path in _user_prefs.get_custom_object_scenes():
			var p := str(path)
			if p == "":
				continue
			seen_scenes[p] = true
			var label := p.get_file().get_basename()
			_items.append({
				"key": "scene:" + p,
				"kind": "scene",
				"entity_id": "",
				"display_name": label,
				"search": (label + " " + p).to_lower(),
				"category": CAT_CUSTOM,
				"raw_category": "Custom",
				"spawn_mode": "native",
				"scene": p,
				"node_class": "",
				"color": Color(0.48, 0.62, 0.78),
				"pinned": true,
			})
	var scan_dirs: Array = []
	if _user_prefs and _user_prefs.has_method("get_object_scan_dirs"):
		scan_dirs = _user_prefs.get_object_scan_dirs()
	elif DirAccess.dir_exists_absolute("res://prefab"):
		scan_dirs = ["res://prefab"]
	for root_dir in scan_dirs:
		var dir_path := str(root_dir).trim_suffix("/")
		if dir_path == "" or not DirAccess.dir_exists_absolute(dir_path):
			continue
		var scanned: Array[String] = []
		_scan_asset_dir(dir_path, scanned, 0)
		for sp in scanned:
			if seen_scenes.has(sp):
				continue
			seen_scenes[sp] = true
			var label := sp.get_file().get_basename().replace("_", " ").capitalize()
			var auto_cat := _classify_scanned_path(sp)
			_items.append({
				"key": "scene:" + sp,
				"kind": "scene",
				"entity_id": "",
				"display_name": label,
				"search": (label + " " + sp).to_lower(),
				"category": auto_cat,
				"raw_category": auto_cat,
				"spawn_mode": "native",
				"scene": sp,
				"node_class": "",
				"color": Color(0.48, 0.62, 0.78),
				"pinned": false,
			})
	_rebuild_grid()


static func _scan_asset_dir(dir_path: String, out: Array[String], depth: int) -> void:
	if depth > 4:
		return
	var da := DirAccess.open(dir_path)
	if not da:
		return
	da.list_dir_begin()
	var fname := da.get_next()
	while fname != "":
		if not fname.begins_with("."):
			var full := dir_path + "/" + fname
			if da.current_is_dir():
				_scan_asset_dir(full, out, depth + 1)
			elif _is_supported_asset_path(full):
				out.append(full)
		fname = da.get_next()
	da.list_dir_end()


static func _classify_scanned_path(path: String) -> String:
	var low := path.to_lower()
	if low.contains("/enem"):
		return CAT_ENEMIES
	if low.contains("/puzzle") or low.contains("/mech") or low.contains("/logic"):
		return CAT_MECH
	if low.contains("/light") or low.contains("/audio"):
		return CAT_LIGHTS_AUDIO
	if low.contains("/weapon") or low.contains("/pickup") or low.contains("/prop"):
		return CAT_PICKUPS
	return CAT_CUSTOM


static func _classify_entity(entry: Dictionary, entity_id: String, spawn_mode: String) -> String:
	var raw_cat := str(entry.get("category", "")).to_lower()
	var nclass := str(entry.get("class", "")).to_lower()
	if spawn_mode != "native":
		return CAT_LEGACY
	if raw_cat.contains("light") or raw_cat.contains("audio") or nclass.contains("light") or nclass.contains("audio"):
		return CAT_LIGHTS_AUDIO
	if raw_cat.contains("puzzle") or raw_cat.contains("mech") or raw_cat.contains("logic") or entity_id.contains("puzzle"):
		return CAT_MECH
	if raw_cat.contains("enem") or entity_id.contains("enemy"):
		return CAT_ENEMIES
	return CAT_PICKUPS


static func _parse_color(raw: Variant, fallback: Color) -> Color:
	if raw is Color:
		return raw
	if raw is String and Color.html_is_valid(str(raw)):
		return Color.from_string(str(raw), fallback)
	if raw is Array and raw.size() >= 3:
		return Color(float(raw[0]), float(raw[1]), float(raw[2]))
	return fallback


func _fit_columns() -> void:
	if not _scroll or not _grid:
		return
	if _list_mode:
		if _grid.columns != 1:
			_grid.columns = 1
		return
	var w := _scroll.size.x - 10.0
	if w <= 20.0:
		return
	var cell_w := float(_thumb_size + 16)
	var sep := float(_grid.get_theme_constant("h_separation"))
	var cols := maxi(2, int(floor((w + sep) / (cell_w + sep))))
	if _grid.columns != cols:
		_grid.columns = cols


func _rebuild_grid() -> void:
	if not _grid or not is_instance_valid(_grid):
		return
	for ch in _grid.get_children():
		_grid.remove_child(ch)
		ch.queue_free()

	var q := _search_line.text.strip_edges().to_lower() if _search_line else ""
	var shown := 0
	for item in _items:
		var key: String = item["key"]
		var cat: String = item["category"]
		if _selected_cats.is_empty():
			if cat == CAT_LEGACY and q == "":
				continue
		else:
			var hit_fav := _selected_cats.has(CAT_FAV) and _favorites.has(key)
			var hit_cat := _selected_cats.has(cat)
			if not hit_fav and not hit_cat:
				continue
		if q != "" and not str(item["search"]).contains(q):
			continue
		_grid.add_child(_make_list_row(item) if _list_mode else _make_card(item))
		shown += 1

	_fit_columns()
	call_deferred("_fit_columns")
	status_changed.emit(HFTranslationType.t("{count} objects").format({"count": shown}))


func _make_card(item: Dictionary) -> Control:
	var key: String = item["key"]
	var is_active := (_active_key != "" and _active_key == key)
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(_thumb_size + 14, _thumb_size + 22)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.tooltip_text = "%s (%s)" % [item["display_name"], item["entity_id"] if item["entity_id"] != "" else item["scene"]]
	card.add_theme_stylebox_override("panel", _card_style(is_active))

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 2)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(vbox)

	var preview_box := Control.new()
	preview_box.custom_minimum_size = Vector2(_thumb_size, _thumb_size - 6)
	preview_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_box.clip_contents = true
	preview_box.mouse_filter = Control.MOUSE_FILTER_PASS
	vbox.add_child(preview_box)

	var tex_rect := TextureRect.new()
	tex_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	tex_rect.offset_left = 4
	tex_rect.offset_top = 4
	tex_rect.offset_right = -4
	tex_rect.offset_bottom = -4
	tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_populate_preview_texture(tex_rect, item)
	preview_box.add_child(tex_rect)

	var click_btn := _make_card_hit_button(key, item)
	preview_box.add_child(click_btn)

	var type_badge := _make_type_badge(str(item.get("category", "")), item.get("color", Color.WHITE))
	type_badge.set_anchors_preset(Control.PRESET_TOP_LEFT)
	type_badge.offset_left = 5
	type_badge.offset_top = 5
	type_badge.offset_right = 23
	type_badge.offset_bottom = 23
	preview_box.add_child(type_badge)

	var star_btn := _make_star_button(key)
	star_btn.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	star_btn.offset_left = -23
	star_btn.offset_top = 5
	star_btn.offset_right = -5
	star_btn.offset_bottom = 23
	preview_box.add_child(star_btn)

	var lbl := Label.new()
	lbl.text = str(item["display_name"])
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(lbl)

	return card


func _make_list_row(item: Dictionary) -> Control:
	var key: String = item["key"]
	var is_active := (_active_key != "" and _active_key == key)
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(0, 26)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.tooltip_text = "%s (%s)" % [item["display_name"], item["entity_id"] if item["entity_id"] != "" else item["scene"]]
	card.add_theme_stylebox_override("panel", _card_style(is_active))

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 6)
	card.add_child(hbox)

	var tex_rect := TextureRect.new()
	tex_rect.custom_minimum_size = Vector2(18, 18)
	tex_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_populate_preview_texture(tex_rect, item)
	hbox.add_child(tex_rect)

	var btn := Button.new()
	btn.flat = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.text = str(item["display_name"])
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var drag_payload := _build_drag_data(item)
	btn.pressed.connect(func():
		_active_key = key
		_update_remove_btn_state()
		object_stamp_requested.emit(drag_payload)
		_rebuild_grid()
	)
	btn.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
			_show_item_context_menu(item, ev.global_position)
	)
	btn.set_drag_forwarding(func(_pos: Vector2): return drag_payload, Callable(), Callable())
	hbox.add_child(btn)

	hbox.add_child(_make_star_button(key))
	return card


func _card_style(is_active: bool) -> StyleBoxFlat:
	var base := _base_control
	var pal := HFEditorTheme.get_palette(base, self)
	var accent := HFEditorTheme.get_editor_color(base, self, "accent_color", Color(0.32, 0.58, 0.90))
	var is_light := HFEditorTheme.is_light_editor(base, self)
	var tile_bg: Color = pal["tile"]
	var sb := StyleBoxFlat.new()
	if is_active:
		var sel_bg := tile_bg.lerp(accent, 0.24 if is_light else 0.34)
		sel_bg.a = 1.0
		sb.bg_color = sel_bg
		sb.set_border_width_all(0)
	else:
		sb.bg_color = tile_bg
		sb.border_color = pal["tile_border"]
		sb.set_border_width_all(1)
	sb.set_corner_radius_all(5)
	sb.content_margin_left = 3
	sb.content_margin_right = 3
	sb.content_margin_top = 3
	sb.content_margin_bottom = 3
	return sb


func _make_star_button(key: String) -> Button:
	var star_btn := Button.new()
	star_btn.flat = true
	star_btn.focus_mode = Control.FOCUS_NONE
	star_btn.custom_minimum_size = Vector2(18, 18)
	star_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var empty := StyleBoxEmpty.new()
	for s in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		star_btn.add_theme_stylebox_override(s, empty)
	var starred := _favorites.has(key)
	star_btn.icon = _star_on_icon if starred else _star_off_icon
	star_btn.modulate.a = 1.0 if starred else 0.45
	star_btn.tooltip_text = HFTranslationType.t("Toggle Favorite")
	star_btn.pressed.connect(_toggle_favorite.bind(key))
	return star_btn


func _make_card_hit_button(key: String, item: Dictionary) -> Button:
	var click_btn := Button.new()
	click_btn.flat = true
	click_btn.focus_mode = Control.FOCUS_NONE
	click_btn.set_anchors_preset(Control.PRESET_FULL_RECT)
	click_btn.mouse_filter = Control.MOUSE_FILTER_PASS
	var empty := StyleBoxEmpty.new()
	for s in ["normal", "hover", "pressed", "focus"]:
		click_btn.add_theme_stylebox_override(s, empty)
	var drag_payload := _build_drag_data(item)
	click_btn.pressed.connect(func():
		_active_key = key
		_update_remove_btn_state()
		object_stamp_requested.emit(drag_payload)
		_rebuild_grid()
	)
	click_btn.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
			_show_item_context_menu(item, ev.global_position)
	)
	click_btn.set_drag_forwarding(func(_pos: Vector2): return drag_payload, Callable(), Callable())
	return click_btn


func _update_remove_btn_state() -> void:
	if not _remove_btn:
		return
	var can_remove := false
	for item in _items:
		if item["key"] == _active_key and bool(item.get("pinned", false)):
			can_remove = true
			break
	_remove_btn.disabled = not can_remove


func _on_add_scene_pressed() -> void:
	if not _file_dialog:
		_file_dialog = EditorFileDialog.new()
		_file_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_FILES
		_file_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		_file_dialog.filters = PackedStringArray([
			"*.tscn,*.scn ; Godot Scene",
			"*.glb,*.gltf,*.obj,*.fbx ; 3D Model",
		])
		_file_dialog.files_selected.connect(func(paths: PackedStringArray):
			if not _user_prefs:
				return
			var scenes: Array = _user_prefs.get_custom_object_scenes()
			var changed := false
			for p in paths:
				if not scenes.has(p):
					scenes.append(p)
					changed = true
			if changed:
				_user_prefs.set_custom_object_scenes(scenes)
				_rebuild_items()
		)
		add_child(_file_dialog)
	_file_dialog.popup_centered_ratio(0.55)


func _on_add_scan_dir_pressed() -> void:
	if not _dir_dialog:
		_dir_dialog = EditorFileDialog.new()
		_dir_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_DIR
		_dir_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		_dir_dialog.dir_selected.connect(func(dir_path: String):
			if not _user_prefs or not _user_prefs.has_method("get_object_scan_dirs"):
				return
			var clean := dir_path.trim_suffix("/")
			var dirs: Array = _user_prefs.get_object_scan_dirs()
			if not dirs.has(clean):
				dirs.append(clean)
				_user_prefs.set_object_scan_dirs(dirs)
				_rebuild_items()
		)
		add_child(_dir_dialog)
	_dir_dialog.popup_centered_ratio(0.55)


func _on_refresh_objects_pressed() -> void:
	_preview_cache.clear()
	_preview_pending.clear()
	_thumb_queue.clear()
	_rebuild_items()


func _on_remove_selected_pressed() -> void:
	if not _user_prefs or not _active_key.begins_with("scene:"):
		return
	var target_path := _active_key.trim_prefix("scene:")
	var scenes: Array = _user_prefs.get_custom_object_scenes()
	if scenes.has(target_path):
		scenes.erase(target_path)
		_user_prefs.set_custom_object_scenes(scenes)
		_active_key = ""
		_update_remove_btn_state()
		_rebuild_items()


func _show_item_context_menu(item: Dictionary, global_pos: Vector2) -> void:
	_context_item = item
	if not _context_menu:
		_context_menu = PopupMenu.new()
		_context_menu.id_pressed.connect(_on_context_menu_id)
		add_child(_context_menu)
	_context_menu.clear()
	var scene_path := str(item.get("scene", ""))
	if scene_path != "":
		_context_menu.add_item(HFTranslationType.t("Refresh 3D Thumbnail"), 1)
		_context_menu.add_item(HFTranslationType.t("Show in FileSystem"), 2)
	_context_menu.add_item(HFTranslationType.t("Toggle Favorite"), 3)
	_context_menu.position = Vector2i(global_pos)
	_context_menu.popup()


func _on_context_menu_id(id: int) -> void:
	var scene_path := str(_context_item.get("scene", ""))
	var key := str(_context_item.get("key", ""))
	match id:
		1:
			if scene_path != "":
				_preview_cache.erase(scene_path)
				_preview_pending.erase(scene_path)
				_rebuild_grid()
		2:
			if scene_path != "" and Engine.is_editor_hint():
				EditorInterface.select_file(scene_path)
		3:
			if key != "":
				_toggle_favorite(key)


func _build_drag_data(item: Dictionary) -> Dictionary:
	if item["kind"] == "scene":
		return {
			"type": "hammerforge_scene",
			"scene": item["scene"],
			"display_name": item["display_name"],
			"category": item["raw_category"],
			"spawn_mode": "native",
		}
	return {
		"type": "hammerforge_entity",
		"entity_id": item["entity_id"],
		"display_name": item["display_name"],
		"category": item["raw_category"],
		"spawn_mode": item["spawn_mode"],
		"scene": item["scene"],
		"node_class": item["node_class"],
	}


func _toggle_favorite(key: String) -> void:
	if _favorites.has(key):
		_favorites.erase(key)
	else:
		_favorites[key] = true
	if _user_prefs:
		_user_prefs.set_favorite_objects(_favorites.keys())
	_rebuild_grid()


func _populate_preview_texture(rect: TextureRect, item: Dictionary) -> void:
	var scene_path := str(item.get("scene", ""))
	if scene_path != "":
		if _preview_cache.has(scene_path) and _preview_cache[scene_path] is Texture2D:
			rect.texture = _preview_cache[scene_path]
			rect.modulate = Color.WHITE
			return
		if DisplayServer.get_name() != "headless" and ResourceLoader.exists(scene_path) and not _preview_pending.has(scene_path):
			_preview_pending[scene_path] = true
			_thumb_queue.append(scene_path)
			if not _thumb_rendering and is_inside_tree():
				call_deferred("_process_thumb_queue")
	# Crisp 64x64 vector SVG fallback (never stretched 16px EditorIcons)
	var col: Color = item.get("color", Color(0.55, 0.65, 0.78))
	rect.texture = _vector_icon_for_item(item, col)
	rect.modulate = Color.WHITE


func _vector_icon_for_item(item: Dictionary, col: Color) -> Texture2D:
	var nclass := str(item.get("node_class", "")).to_lower()
	var eid := str(item.get("entity_id", "")).to_lower()
	var cat := str(item.get("category", ""))
	var hex := "#" + col.to_html(false)
	var kind := "cube"
	if nclass.contains("spot"):
		kind = "spot"
	elif nclass.contains("light") or eid.contains("light"):
		kind = "light"
	elif nclass.contains("audio") or eid.contains("audio"):
		kind = "audio"
	elif cat == CAT_ENEMIES:
		kind = "enemy"
	elif cat == CAT_MECH:
		kind = "mech"
	elif eid.contains("med") or eid.contains("ammo"):
		kind = "med"
	var cache_key := "%s:%s" % [kind, hex]
	if _svg_cache.has(cache_key):
		return _svg_cache[cache_key]
	var inner := ""
	match kind:
		"light":
			inner = '<circle cx="14" cy="11" r="6" fill="%s" fill-opacity="0.28" stroke="%s" stroke-width="1.8"/><path d="M14 2v2.5M14 19.5V22M4.5 11H7M21 11h2.5M7 4.5l1.8 1.8M19.2 16.7l1.8 1.8M21 4.5l-1.8 1.8M8.8 16.7L7 18.5" stroke="%s" stroke-width="1.6" stroke-linecap="round"/><rect x="11" y="18.5" width="6" height="4" rx="1" fill="%s" fill-opacity="0.65"/>' % [hex, hex, hex, hex]
		"spot":
			inner = '<path d="M9 5h10l-2 6h-6L9 5z" fill="%s" fill-opacity="0.35" stroke="%s" stroke-width="1.6"/><path d="M11 11L5.5 23h17L17 11" fill="%s" fill-opacity="0.16" stroke="%s" stroke-width="1.4" stroke-dasharray="2.5 2"/>' % [hex, hex, hex, hex]
		"audio":
			inner = '<path d="M5 10.5h4.5l6-4.5v16l-6-4.5H5v-7z" fill="%s" fill-opacity="0.32" stroke="%s" stroke-width="1.6"/><path d="M18.5 9.5c1.8 2 1.8 7 0 9M21.5 6.8c3 3.5 3 10.9 0 14.4" fill="none" stroke="%s" stroke-width="1.7" stroke-linecap="round"/>' % [hex, hex, hex]
		"enemy":
			inner = '<path d="M14 3.5l8 4.5v11.5l-8 4.5-8-4.5V8l8-4.5z" fill="%s" fill-opacity="0.24" stroke="%s" stroke-width="1.6"/><circle cx="11" cy="13" r="1.6" fill="%s"/><circle cx="17" cy="13" r="1.6" fill="%s"/>' % [hex, hex, hex, hex]
		"mech":
			inner = '<rect x="5.5" y="5.5" width="17" height="17" rx="3" fill="%s" fill-opacity="0.22" stroke="%s" stroke-width="1.6"/><circle cx="14" cy="14" r="4.2" fill="%s" fill-opacity="0.4" stroke="%s" stroke-width="1.5"/>' % [hex, hex, hex, hex]
		"med":
			inner = '<rect x="4.5" y="6.5" width="19" height="15" rx="2.5" fill="%s" fill-opacity="0.24" stroke="%s" stroke-width="1.6"/><path d="M14 10v8M10 14h8" stroke="%s" stroke-width="2.2" stroke-linecap="round"/>' % [hex, hex, hex]
		_:
			inner = '<path d="M14 3.5l9 5v11l-9 5-9-5v-11l9-5z" fill="%s" fill-opacity="0.24" stroke="%s" stroke-width="1.6"/><path d="M5 8.5l9 5 9-5M14 13.5v11" fill="none" stroke="%s" stroke-width="1.4"/>' % [hex, hex, hex]
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 28 28">' + inner + '</svg>'
	var img := Image.new()
	if img.load_svg_from_string(svg) == OK:
		var tex := ImageTexture.create_from_image(img)
		_svg_cache[cache_key] = tex
		return tex
	return null


func _make_type_badge(cat: String, col: Color) -> Control:
	var badge := PanelContainer.new()
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	var base := _base_control
	var dark_bg := HFEditorTheme.get_editor_color(base, self, "dark_color_1", Color(0.12, 0.14, 0.17, 0.85))
	sb.bg_color = Color(dark_bg.r, dark_bg.g, dark_bg.b, 0.86)
	sb.border_color = Color(col.r, col.g, col.b, 0.65)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(3)
	sb.set_content_margin_all(2)
	badge.add_theme_stylebox_override("panel", sb)

	var hex := "#" + col.to_html(false)
	var cache_key := "badge:%s:%s" % [cat, hex]
	var tex: Texture2D = _svg_cache.get(cache_key)
	if tex == null:
		var inner := ""
		match cat:
			CAT_LIGHTS_AUDIO:
				inner = '<circle cx="8" cy="7" r="3" fill="none" stroke="%s" stroke-width="1.5"/><path d="M8 1v1.5M8 11.5V13M2.5 7H4M12 7h1.5" stroke="%s" stroke-width="1.4"/>' % [hex, hex]
			CAT_ENEMIES:
				inner = '<path d="M8 2l4.5 2.5v6L8 13 3.5 10.5v-6L8 2z" fill="none" stroke="%s" stroke-width="1.4"/><circle cx="6.5" cy="7.5" r="0.9" fill="%s"/><circle cx="9.5" cy="7.5" r="0.9" fill="%s"/>' % [hex, hex, hex]
			CAT_MECH:
				inner = '<path d="M2 8h3M11 8h3" stroke="%s" stroke-width="1.5"/><circle cx="8" cy="8" r="2.8" fill="none" stroke="%s" stroke-width="1.4"/>' % [hex, hex]
			CAT_PICKUPS:
				inner = '<rect x="3" y="4" width="10" height="8" rx="1.2" fill="none" stroke="%s" stroke-width="1.4"/><path d="M8 6v4M6 8h4" stroke="%s" stroke-width="1.4"/>' % [hex, hex]
			_:
				inner = '<path d="M8 2.2l5 2.8v6l-5 2.8-5-2.8V5l5-2.8z" fill="none" stroke="%s" stroke-width="1.4"/>' % hex
		var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">' + inner + '</svg>'
		var img := Image.new()
		if img.load_svg_from_string(svg) == OK:
			tex = ImageTexture.create_from_image(img)
			_svg_cache[cache_key] = tex
	var icon_rect := TextureRect.new()
	icon_rect.custom_minimum_size = Vector2(12, 12)
	icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon_rect.texture = tex
	badge.add_child(icon_rect)
	return badge


func _process_thumb_queue() -> void:
	if _thumb_rendering or _thumb_queue.is_empty() or not is_inside_tree():
		return
	if DisplayServer.get_name() == "headless":
		_thumb_queue.clear()
		return
	_thumb_rendering = true
	var sv := SubViewport.new()
	sv.size = Vector2i(128, 128)
	sv.own_world_3d = true
	sv.world_3d = World3D.new()
	sv.transparent_bg = true
	sv.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(sv)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.65, 0.68, 0.72)
	env.ambient_light_energy = 0.9
	var we := WorldEnvironment.new()
	we.environment = env
	sv.add_child(we)

	var key_light := DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-42.0, 38.0, 0.0)
	key_light.light_energy = 1.25
	sv.add_child(key_light)

	var fill_light := DirectionalLight3D.new()
	fill_light.rotation_degrees = Vector3(25.0, -140.0, 0.0)
	fill_light.light_energy = 0.45
	sv.add_child(fill_light)

	var cam := Camera3D.new()
	cam.fov = 34.0
	cam.near = 0.05
	cam.far = 200.0
	sv.add_child(cam)

	var any_new := false
	while not _thumb_queue.is_empty() and is_inside_tree():
		var path: String = _thumb_queue.pop_front()
		_preview_pending.erase(path)
		if _preview_cache.has(path) or not ResourceLoader.exists(path):
			continue
		var packed := ResourceLoader.load(path)
		if not (packed is PackedScene):
			continue
		var inst := (packed as PackedScene).instantiate()
		if inst == null:
			continue
		sv.add_child(inst)
		var aabb_box := _collect_visual_aabb(inst, Transform3D.IDENTITY)
		if aabb_box["valid"]:
			var aabb: AABB = aabb_box["aabb"]
			var center := aabb.get_center()
			var radius := maxf(aabb.size.length() * 0.5, 0.25)
			var dist := radius / sin(deg_to_rad(cam.fov * 0.5)) * 1.18
			var dir := Vector3(0.85, 0.62, 1.0).normalized()
			cam.look_at_from_position(center + dir * dist, center, Vector3.UP)
			sv.render_target_update_mode = SubViewport.UPDATE_ONCE
			await get_tree().process_frame
			await get_tree().process_frame
			if not is_inside_tree():
				inst.queue_free()
				break
			var img := sv.get_texture().get_image()
			if img != null and not img.is_empty():
				_preview_cache[path] = ImageTexture.create_from_image(img)
				any_new = true
		inst.queue_free()

	if is_instance_valid(sv):
		sv.queue_free()
	_thumb_rendering = false
	if any_new and is_inside_tree():
		_rebuild_grid()


static func _collect_visual_aabb(node: Node, parent_xform: Transform3D) -> Dictionary:
	var xform := parent_xform
	if node is Node3D:
		xform = parent_xform * (node as Node3D).transform
	var valid := false
	var combined := AABB()
	if node is VisualInstance3D and not (node is Light3D):
		var local_aabb := (node as VisualInstance3D).get_aabb()
		if local_aabb.size.length_squared() > 0.00001:
			var world_aabb := xform * local_aabb
			combined = world_aabb
			valid = true
	for ch in node.get_children():
		var sub := _collect_visual_aabb(ch, xform)
		if sub["valid"]:
			if not valid:
				combined = sub["aabb"]
				valid = true
			else:
				combined = combined.merge(sub["aabb"])
	return {"valid": valid, "aabb": combined}


func _build_star_icons() -> void:
	var svg_on := '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16"><path d="M8 1.5l2 4.1 4.5.6-3.2 3.2.8 4.5L8 11.7l-4.1 2.2.8-4.5L1.5 6.2 6 5.6z" fill="#f0b232" stroke="#c88a12" stroke-width="1"/></svg>'
	var svg_off := '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16"><path d="M8 1.5l2 4.1 4.5.6-3.2 3.2.8 4.5L8 11.7l-4.1 2.2.8-4.5L1.5 6.2 6 5.6z" fill="none" stroke="#9aa3b2" stroke-width="1.3"/></svg>'
	var img_on := Image.new()
	if img_on.load_svg_from_string(svg_on) == OK:
		_star_on_icon = ImageTexture.create_from_image(img_on)
	var img_off := Image.new()
	if img_off.load_svg_from_string(svg_off) == OK:
		_star_off_icon = ImageTexture.create_from_image(img_off)
