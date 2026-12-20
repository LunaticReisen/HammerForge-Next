@tool
extends VBoxContainer
class_name HFMaterialBrowser
## Visual texture browser with thumbnail grid, search, pattern/color filters,
## favorites, and drag-and-drop support.

signal material_selected(index: int)
signal material_double_clicked(index: int)
signal material_drag_started(index: int, at_position: Vector2)
signal material_context_menu(index: int, global_pos: Vector2)
signal material_hovered(index: int)
signal material_hover_ended
## The Hidden swatch was pressed: make the selected faces Hidden (#1719).
signal hidden_swatch_applied
## How many materials the grid shows, for the dock to put in the section header
## rather than on a row of its own.
signal status_changed(text: String)
## A Recent material the level's palette does not hold was clicked. The dock adds
## it to the palette, as the Add button would, and selects it.
signal material_add_requested(path: String)
## Image files, material resources, or folders dropped from Godot FileSystem.
signal files_dropped(paths: PackedStringArray)
signal blend_material_create_requested
signal blend_paint_requested(material: Material)
signal blend_inspect_requested(material: Material)
signal blend_slot_changed(material: Material, slot_idx: int)

const HFUIFactoryType = preload("hf_ui_factory.gd")
const HFHiddenFaces = preload("../hf_hidden_faces.gd")
const HFProjectMaterials = preload("../systems/hf_project_materials.gd")
const HFBlendMaterialHelperType = preload("../systems/hf_blend_material_helper.gd")
const HFBlendRecipeDrawerType = preload("hf_blend_recipe_drawer.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")

const THUMB_SIZE := 64
## The thumbnail sizes the size slider goes between, in pixels (#1725).
const THUMB_SIZE_MIN := 48
const THUMB_SIZE_MAX := 192
## The Recent row's thumbnails, smaller than the grid's so the row stays one line.
const RECENT_THUMB_SIZE := 32
## How many favourites have a number: the context toolbar's strip and Alt+1 to
## Alt+9 (#1439). The first nine in palette order, the order the strip shows.
const FAVORITE_SLOTS := 9
## Thumbnails a row before the browser knows its width. After that the row holds
## as many as fit, see _fit_grid_columns().
const GRID_COLUMNS := 5
## Rows of thumbnails the grid keeps however short the dock is. The grid takes
## whatever height the tab has left above that, so a 1200 px dock shows four
## rows (#1332). A floor of four held the Paint tab past a 1000 px dock, and the
## tab scrolled with the grid inside it (#1366).
const GRID_MIN_ROWS := 2

## The width the search field keeps when the filters share its row, so a narrow
## dock moves the view picker to a line of its own before the field gets too
## short to type in.
const SEARCH_MIN_WIDTH := 120

## Color swatches keyed by HFPrototypeTextures color name.
const COLOR_HEX: Dictionary = {
	"blue": Color(0.2, 0.4, 0.9),
	"brown": Color(0.55, 0.35, 0.17),
	"cyan": Color(0.0, 0.8, 0.8),
	"green": Color(0.2, 0.7, 0.2),
	"grey": Color(0.5, 0.5, 0.5),
	"orange": Color(0.95, 0.55, 0.1),
	"pink": Color(0.95, 0.45, 0.65),
	"purple": Color(0.55, 0.25, 0.85),
	"red": Color(0.85, 0.2, 0.2),
	"yellow": Color(0.95, 0.85, 0.15),
}

## In Use lists what the open level's faces wear, most used first (#1725).
## Imported lists non-addon materials, optionally narrowed to one folder.
enum ViewMode { PROTOTYPES, PALETTE, FAVORITES, IN_USE, IMPORTED }

## MenuButton item IDs for folder multi-select.
const FOLDER_ALL_ID := 999
const FOLDER_ITEM_ID_BASE := 1000

var _search_line: LineEdit
var _filter_row: HBoxContainer
var _pattern_filter: OptionButton
var _color_filter_row: HBoxContainer
var _view_toggle: MenuButton
var _scroll: ScrollContainer
var _grid: GridContainer
var _recent_row: HBoxContainer
var _recent_cells: HBoxContainer

## Maps grid child index -> palette material index, or -1 for a marker cell
## or a project-global material not yet bound to the open scene palette.
var _cell_to_palette_index: Array[int] = []
var _cell_to_project_path: Dictionary = {}  # cell_idx -> res:// path
var _project_paths: PackedStringArray = PackedStringArray()
var _project_mat_cache: Dictionary = {}  # res:// path -> Material
var _show_prototypes: bool = true
var ensure_slot_callback: Callable = Callable()
var _fs_timer: Timer = null
var _fs_wired: bool = false
## Marker cells by grid child index: {"favorite": path} for a starred material
## whose file is gone, {"slot": index} for an empty palette slot (#1422).
var _cell_markers: Dictionary = {}
## The path the marker menu was opened on.
var _marker_menu_path := ""
var _marker_menu: PopupMenu
## Recent materials the palette does not hold, loaded once for their thumbnail
## and name (path -> Material).
var _recent_loaded: Dictionary = {}
## Current selected palette index (-1 = none).
var _selected_index: int = -1
## View mode.
var _view_mode: int = ViewMode.PROTOTYPES
## Selected imported folders (folder_path -> true). Empty = all folders.
var _selected_folders: Dictionary = {}
## Cached folder list last written into `_view_toggle`.
var _shown_imported_folders: Array[Dictionary] = []
## Active color filter ("" = all).
var _active_color_filter: String = ""
## Active pattern filter ("" = all).
var _active_pattern_filter: String = ""
## Search text.
var _search_text: String = ""
## Favorites set (material resource paths).
var _favorites: Dictionary = {}
var _user_prefs = null  # HFUserPrefs
## Reference to the material manager.
var _material_manager: MaterialManager = null
## Cached textures for prototype materials (material_path -> Texture2D).
var _thumb_cache: Dictionary = {}
## How many faces of the open level use each palette slot, asked of
## `use_provider` at each redraw (#1725), and the switches that read it.
var use_provider: Callable = Callable()
var _use_counts: Dictionary = {}
var _size_slider: HSlider
## The Hidden swatch (#1719), beside the colour filters rather than in the grid, so
## it is there whatever the view and the search, and every cell of the grid is a slot.
var hidden_swatch: Button
## The thumbnail size, kept in the preferences as `material_thumb_size`.
var _thumb_size: int = THUMB_SIZE
var _layout_box: BoxContainer = null
var _controls_box: VBoxContainer = null
var _wide_top_row: HBoxContainer = null
var _search_row: HBoxContainer = null
var _body_split: HBoxContainer = null
var _blend_drawer: Control = null
var _new_blend_btn: Button = null
var _wide_spacer: Control = null
var _wide_mode_active: bool = false
var _footer_info_label: Label = null
var _footer_attached: bool = false
var _grid_box: VBoxContainer = null
var _grip: Control = null
var _saved_scroll_min_h: float = 0.0


func _ready() -> void:
	_layout_box = BoxContainer.new()
	_layout_box.vertical = true
	_layout_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_layout_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_layout_box.add_theme_constant_override("separation", 5)
	add_child(_layout_box)

	_controls_box = VBoxContainer.new()
	_controls_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_controls_box.add_theme_constant_override("separation", 4)
	_layout_box.add_child(_controls_box)

	# Single-row toolbar used in wide/bottom-dock layout to eliminate dead left space.
	_wide_top_row = HBoxContainer.new()
	_wide_top_row.name = "WideTopRow"
	_wide_top_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wide_top_row.add_theme_constant_override("separation", 5)
	_wide_top_row.visible = false
	_controls_box.add_child(_wide_top_row)

	_body_split = HBoxContainer.new()
	_body_split.name = "MaterialBodySplit"
	_body_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body_split.add_theme_constant_override("separation", 6)
	_layout_box.add_child(_body_split)

	_blend_drawer = HFBlendRecipeDrawerType.new()
	_blend_drawer.set_material_resolver(func(idx: int):
		return _material_manager.get_material(idx) if _material_manager else null
	)
	_blend_drawer.close_requested.connect(hide_blend_drawer)
	_blend_drawer.paint_requested.connect(func(mat: ShaderMaterial): blend_paint_requested.emit(mat))
	_blend_drawer.inspect_requested.connect(func(mat: ShaderMaterial): blend_inspect_requested.emit(mat))
	_blend_drawer.slot_changed.connect(func(mat: ShaderMaterial, slot_idx: int):
		var k := mat.resource_path if mat.resource_path != "" else "id:%d" % mat.get_instance_id()
		_thumb_cache.erase(k)
		rebuild()
		blend_slot_changed.emit(mat, slot_idx)
	)
	_body_split.add_child(_blend_drawer)

	_grid_box = VBoxContainer.new()
	_grid_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_grid_box.add_theme_constant_override("separation", 2)
	_body_split.add_child(_grid_box)

	# --- Search and filters, cleanly split into 2 rows in narrow docks ---
	var search_row := HBoxContainer.new()
	search_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	search_row.add_theme_constant_override("separation", 4)
	_controls_box.add_child(search_row)
	_search_row = search_row

	_search_line = LineEdit.new()
	_search_line.placeholder_text = "Search textures..."
	_search_line.clear_button_enabled = true
	_search_line.custom_minimum_size.x = SEARCH_MIN_WIDTH
	_search_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_line.text_changed.connect(_on_search_changed)
	search_row.add_child(_search_line)

	# How big the thumbnails are (#1725), parked in footer bar when attached.
	_size_slider = HSlider.new()
	_size_slider.name = "ThumbSize"
	_size_slider.min_value = THUMB_SIZE_MIN
	_size_slider.max_value = THUMB_SIZE_MAX
	_size_slider.step = 8
	_size_slider.value = _thumb_size
	_size_slider.custom_minimum_size = Vector2(64, 20)
	_size_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_size_slider.tooltip_text = "Thumbnail size"
	_size_slider.value_changed.connect(_on_thumb_size_changed)
	search_row.add_child(_size_slider)

	_new_blend_btn = Button.new()
	_new_blend_btn.name = "NewBlendBtn"
	_new_blend_btn.text = HFTranslationType.t("+ Blend")
	_new_blend_btn.flat = true
	_new_blend_btn.focus_mode = Control.FOCUS_NONE
	_new_blend_btn.custom_minimum_size.y = 24
	_new_blend_btn.add_theme_font_size_override("font_size", 11)
	_new_blend_btn.tooltip_text = HFTranslationType.t(
		"Create a 4-layer vertex-color Blend ShaderMaterial (.tres)"
	)
	_new_blend_btn.pressed.connect(func(): blend_material_create_requested.emit())
	search_row.add_child(_new_blend_btn)

	_footer_info_label = Label.new()
	_footer_info_label.name = "FooterInfoLabel"
	_footer_info_label.text = ""
	_footer_info_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_footer_info_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_footer_info_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_footer_info_label.clip_text = true
	_footer_info_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_footer_info_label.add_theme_font_size_override("font_size", 10)
	_footer_info_label.add_theme_color_override("font_color", HFThemeUtils.muted_text())
	_footer_info_label.mouse_filter = Control.MOUSE_FILTER_IGNORE

	_wide_spacer = Control.new()
	_wide_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wide_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var filter_row := HBoxContainer.new()
	filter_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filter_row.add_theme_constant_override("separation", 4)
	_controls_box.add_child(filter_row)
	_filter_row = filter_row

	# Pattern dropdown
	_pattern_filter = OptionButton.new()
	_pattern_filter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pattern_filter.custom_minimum_size.x = 0
	_pattern_filter.fit_to_longest_item = false
	_pattern_filter.clip_text = true
	_pattern_filter.add_item("All Patterns", 0)
	for i in range(HFPrototypeTextures.PATTERNS.size()):
		_pattern_filter.add_item(
			HFPrototypeTextures.PATTERNS[i].replace("_", " ").capitalize(), i + 1
		)
	_pattern_filter.item_selected.connect(_on_pattern_filter_changed)
	filter_row.add_child(_pattern_filter)

	# Scope + multi-select folder menu button
	_view_toggle = MenuButton.new()
	_view_toggle.name = "ViewFolderMenuBtn"
	_view_toggle.flat = false
	_view_toggle.focus_mode = Control.FOCUS_NONE
	_view_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_view_toggle.clip_text = true
	_view_toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view_toggle.custom_minimum_size.x = 122
	var v_popup := _view_toggle.get_popup()
	v_popup.hide_on_checkable_item_selection = false
	v_popup.id_pressed.connect(_on_view_menu_id_pressed)
	_populate_view_toggle([])
	filter_row.add_child(_view_toggle)

	# --- Color swatch row ---
	_color_filter_row = HBoxContainer.new()
	_color_filter_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_color_filter_row.clip_contents = true
	_color_filter_row.add_theme_constant_override("separation", 2)
	_controls_box.add_child(_color_filter_row)
	_build_color_swatches()

	# Not a material: a face made Hidden keeps its slot, wears these stripes in
	# the editor and is left out of the bake's mesh and lightmap (#1719).
	# Lives permanently in the footer bar when attached (supports click + drag-drop).
	hidden_swatch = Button.new()
	hidden_swatch.name = "HiddenSwatch"
	hidden_swatch.text = HFTranslationType.t("NoDraw")
	hidden_swatch.icon = _make_hidden_icon(16)
	hidden_swatch.flat = true
	hidden_swatch.focus_mode = Control.FOCUS_NONE
	hidden_swatch.custom_minimum_size = Vector2(0, 24)
	hidden_swatch.add_theme_font_size_override("font_size", 11)
	hidden_swatch.add_theme_constant_override("h_separation", 4)
	hidden_swatch.tooltip_text = (
		"Hidden (NoDraw): for a face nobody will see, such as the underside of a floor or the"
		+ " back of a wall against another. It keeps its collision, and the bake leaves"
		+ " it out of the mesh and the lightmap."
		+ "\n\nClick: make the selected faces Hidden"
		+ "\nDrag onto a face: make it Hidden"
		+ "\nA material applied to a Hidden face shows it again"
	)
	hidden_swatch.pressed.connect(func(): hidden_swatch_applied.emit())
	hidden_swatch.set_drag_forwarding(_hidden_drag_data, Callable(), Callable())
	_color_filter_row.add_child(hidden_swatch)

	# --- Recent materials, newest first, hidden while there are none ---
	_recent_row = HBoxContainer.new()
	_recent_row.name = "RecentRow"
	_recent_row.visible = false
	_controls_box.add_child(_recent_row)
	var recent_label := Label.new()
	recent_label.text = "Recent"
	recent_label.add_theme_font_size_override("font_size", 10)
	recent_label.add_theme_color_override("font_color", HFThemeUtils.muted_text())
	_recent_row.add_child(recent_label)
	_recent_cells = HBoxContainer.new()
	_recent_cells.name = "RecentCells"
	_recent_cells.add_theme_constant_override("separation", 2)
	_recent_row.add_child(_recent_cells)

	# --- Scroll + Grid ---
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Not DISABLED: that makes the grid's width the browser's minimum width, and
	# five thumbnails a row held the Paint tab at 376 px however narrow the dock.
	# The columns follow the width instead, so nothing needs scrolling sideways.
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_scroll.resized.connect(_fit_grid_columns)
	_apply_scroll_theme()
	_grid_box.add_child(_scroll)

	_grid = GridContainer.new()
	_grid.columns = GRID_COLUMNS
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_grid)
	var gap := _grid.get_theme_constant("v_separation")
	_saved_scroll_min_h = GRID_MIN_ROWS * (THUMB_SIZE + 22) + (GRID_MIN_ROWS - 1) * gap
	_scroll.custom_minimum_size.y = _saved_scroll_min_h
	var mat_grip := HFUIFactory.make_vertical_resize_handle(
		_scroll, 140.0, 720.0,
		func(new_h: int):
			_saved_scroll_min_h = float(new_h)
			if _user_prefs and _user_prefs.has_method("set_material_grid_height"):
				_user_prefs.set_material_grid_height(new_h)
	)
	_grip = mat_grip
	_grid_box.add_child(mat_grip)
	resized.connect(_update_responsive_layout)
	# The preferences may have been handed over before the row existed.
	refresh_recent()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		_apply_scroll_theme()


func _exit_tree() -> void:
	if _fs_wired and Engine.is_editor_hint():
		var fs := EditorInterface.get_resource_filesystem()
		if fs and fs.filesystem_changed.is_connected(_on_editor_filesystem_changed):
			fs.filesystem_changed.disconnect(_on_editor_filesystem_changed)
	_fs_wired = false


func _apply_scroll_theme() -> void:
	if not _scroll or not is_instance_valid(_scroll):
		return
	var base: Control = EditorInterface.get_base_control() if Engine.is_editor_hint() else self
	_scroll.add_theme_stylebox_override("panel", HFEditorTheme.make_l2_inner_card_stylebox(base, self, 5, 5, 4))


func _update_responsive_layout() -> void:
	if not _layout_box or not _controls_box or not _scroll or not _wide_top_row:
		return
	var want_horiz := size.x >= 520.0 and size.x > size.y * 1.45
	if want_horiz != _wide_mode_active:
		_wide_mode_active = want_horiz
		_reparent_controls_for_layout(want_horiz)
	_layout_box.vertical = true
	_controls_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_controls_box.custom_minimum_size.x = 0.0
	_sync_filter_row_visibility()
	if want_horiz:
		_scroll.custom_minimum_size.y = 0.0
		if _grip:
			_grip.visible = false
	else:
		if _scroll.custom_minimum_size.y <= 0.0:
			_scroll.custom_minimum_size.y = maxf(140.0, _saved_scroll_min_h)
		if _grip:
			_grip.visible = true
	_fit_grid_columns()
	if _footer_info_label:
		_footer_info_label.visible = size.x >= 380.0
	call_deferred("_fit_grid_columns")


static func _make_hidden_icon(px: int = 16) -> Texture2D:
	var tex := HFHiddenFaces.swatch_texture(px)
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return tex
	img = img.duplicate() as Image
	if img.get_width() != px or img.get_height() != px:
		img.resize(px, px, Image.INTERPOLATE_NEAREST)
	return ImageTexture.create_from_image(img)


## Move NoDraw, + Blend, hover path label, and thumbnail size slider into the Materials footer bar.
func attach_footer_controls(bar: HBoxContainer, insert_before: Control = null) -> void:
	if bar == null or not is_instance_valid(bar):
		return
	var controls: Array[Control] = []
	var sep := VSeparator.new()
	sep.name = "FooterToolsSep"
	controls.append(sep)
	if hidden_swatch and is_instance_valid(hidden_swatch):
		controls.append(hidden_swatch)
	if _new_blend_btn and is_instance_valid(_new_blend_btn):
		controls.append(_new_blend_btn)
	if _footer_info_label and is_instance_valid(_footer_info_label):
		controls.append(_footer_info_label)
	if _size_slider and is_instance_valid(_size_slider):
		_size_slider.custom_minimum_size = Vector2(64, 20)
		controls.append(_size_slider)
	var insert_idx := insert_before.get_index() if (insert_before != null and insert_before.get_parent() == bar) else bar.get_child_count()
	for ctrl in controls:
		if ctrl.get_parent():
			ctrl.get_parent().remove_child(ctrl)
		bar.add_child(ctrl)
		bar.move_child(ctrl, insert_idx)
		insert_idx += 1
	_footer_attached = true
	if _footer_info_label:
		_footer_info_label.visible = size.x >= 380.0
	_reparent_controls_for_layout(_wide_mode_active)


func is_footer_attached() -> bool:
	return _footer_attached


func is_wide_layout() -> bool:
	return _wide_mode_active


func _reparent_controls_for_layout(wide: bool) -> void:
	if not _wide_top_row or not _search_row or not _filter_row or not _color_filter_row or not _recent_row:
		return
	var move_list: Array = [_search_line, _view_toggle, _recent_row, _wide_spacer]
	if not _footer_attached:
		move_list.append(_size_slider)
		move_list.append(_new_blend_btn)
	for c in move_list:
		if c and c.get_parent():
			c.get_parent().remove_child(c)
	if wide:
		_wide_top_row.visible = true
		_search_row.visible = false
		_filter_row.visible = false
		_search_line.custom_minimum_size.x = 136.0
		_search_line.size_flags_horizontal = Control.SIZE_FILL
		_view_toggle.custom_minimum_size.x = 122.0
		_view_toggle.size_flags_horizontal = Control.SIZE_FILL
		_wide_top_row.add_child(_search_line)
		_wide_top_row.add_child(_view_toggle)
		_wide_top_row.add_child(_recent_row)
		_wide_top_row.add_child(_wide_spacer)
		if not _footer_attached:
			_size_slider.custom_minimum_size.x = 64.0
			_wide_top_row.add_child(_size_slider)
			_wide_top_row.add_child(_new_blend_btn)
	else:
		_wide_top_row.visible = false
		_search_row.visible = true
		_filter_row.visible = true
		_search_line.custom_minimum_size.x = SEARCH_MIN_WIDTH
		_search_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_view_toggle.custom_minimum_size.x = 104.0
		_view_toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_search_row.add_child(_search_line)
		if not _footer_attached:
			_size_slider.custom_minimum_size.x = 52.0
			_search_row.add_child(_size_slider)
			_search_row.add_child(_new_blend_btn)
		_filter_row.add_child(_view_toggle)
		_controls_box.add_child(_recent_row)
	refresh_recent()


func _sync_filter_row_visibility() -> void:
	var is_proto := _view_mode == ViewMode.PROTOTYPES
	if _color_filter_row:
		_color_filter_row.visible = is_proto
	if _pattern_filter:
		_pattern_filter.visible = is_proto
	if _filter_row and not _wide_mode_active:
		_filter_row.visible = true


func show_blend_drawer_for(mat: Material) -> void:
	if not _blend_drawer:
		return
	if mat is ShaderMaterial and HFBlendMaterialHelperType.is_blend_material(mat):
		_blend_drawer.set_blend_material(mat as ShaderMaterial)
		_fit_grid_columns()
		call_deferred("_fit_grid_columns")
	else:
		hide_blend_drawer()


func hide_blend_drawer() -> void:
	if _blend_drawer and _blend_drawer.visible:
		_blend_drawer.visible = false
		_fit_grid_columns()
		call_deferred("_fit_grid_columns")


func is_blend_drawer_visible() -> bool:
	return _blend_drawer != null and _blend_drawer.visible


func refresh_blend_drawer() -> void:
	if _blend_drawer and _blend_drawer.visible:
		_blend_drawer.refresh()


func set_material_manager(manager: MaterialManager) -> void:
	_material_manager = manager
	if _material_manager != null and _view_mode == ViewMode.PROTOTYPES and not _filters_active():
		var proto_count := 0
		var imported_count := 0
		var non_null_count := 0
		for mat in _material_manager.materials:
			if mat == null:
				continue
			non_null_count += 1
			var mp: String = mat.resource_path
			if mp.begins_with(HFPrototypeTextures.MATERIALS_DIR):
				proto_count += 1
			elif is_imported_path(mp):
				imported_count += 1
		if proto_count == 0:
			if imported_count > 0:
				_view_mode = ViewMode.IMPORTED
				_selected_folders.clear()
			elif non_null_count > 0:
				_view_mode = ViewMode.PALETTE
			_sync_view_toggle_selection()
	rebuild()
	refresh_recent()


## Hand the browser the preferences its favourites live in.
##
## Without this the stars lived on the control and the control is rebuilt by the
## dock, so they were gone at the next theme change or project reload.
func set_user_prefs(prefs) -> void:
	_user_prefs = prefs
	_favorites.clear()
	if _user_prefs:
		for path in _user_prefs.get_favorite_materials():
			var text := str(path)
			if text != "":
				_favorites[text] = true
		_thumb_size = clampi(
			int(_user_prefs.get_pref("material_thumb_size", THUMB_SIZE)),
			THUMB_SIZE_MIN,
			THUMB_SIZE_MAX
		)
		if _size_slider:
			_size_slider.set_value_no_signal(_thumb_size)
		if _scroll and _user_prefs.has_method("get_material_grid_height"):
			_scroll.custom_minimum_size.y = float(_user_prefs.get_material_grid_height())
		_show_prototypes = bool(_user_prefs.get_pref("show_prototype_materials", false))
		if not _show_prototypes and _view_mode == ViewMode.PROTOTYPES:
			_view_mode = ViewMode.IMPORTED
			_selected_folders.clear()
		_wire_editor_filesystem()
		_sync_prototype_filter_visibility()
		refresh_project_materials()
		return
	rebuild()
	refresh_recent()


func set_show_prototypes(enabled: bool) -> void:
	_show_prototypes = enabled
	if not enabled and _view_mode == ViewMode.PROTOTYPES:
		_view_mode = ViewMode.IMPORTED
		_selected_folders.clear()
		_active_color_filter = ""
		_active_pattern_filter = ""
	elif enabled and _view_mode == ViewMode.IMPORTED and _project_paths.is_empty():
		_view_mode = ViewMode.PROTOTYPES
	_sync_prototype_filter_visibility()
	_refresh_view_toggle_folders(true)
	rebuild()


func refresh_project_materials() -> void:
	var dirs: Array = []
	if _user_prefs:
		var raw_dirs = _user_prefs.get_pref("material_scan_dirs", HFProjectMaterials.DEFAULT_SCAN_DIRS)
		if raw_dirs is Array:
			dirs = raw_dirs
	_project_paths = HFProjectMaterials.scan_material_paths(dirs)
	var valid_set: Dictionary = {}
	for p in _project_paths:
		valid_set[p] = true
	for k in _project_mat_cache.keys().duplicate():
		if not valid_set.has(k):
			_project_mat_cache.erase(k)
	_refresh_view_toggle_folders(true)
	rebuild()
	refresh_recent()


func _wire_editor_filesystem() -> void:
	if _fs_wired or not Engine.is_editor_hint():
		return
	var fs := EditorInterface.get_resource_filesystem()
	if fs == null:
		return
	if not fs.filesystem_changed.is_connected(_on_editor_filesystem_changed):
		fs.filesystem_changed.connect(_on_editor_filesystem_changed)
	_fs_wired = true
	if _fs_timer == null:
		_fs_timer = Timer.new()
		_fs_timer.one_shot = true
		_fs_timer.wait_time = 0.35
		_fs_timer.timeout.connect(refresh_project_materials)
		add_child(_fs_timer)


func _on_editor_filesystem_changed() -> void:
	if _fs_timer and is_instance_valid(_fs_timer):
		_fs_timer.start()


func _sync_prototype_filter_visibility() -> void:
	var show_proto_ui := _show_prototypes or _view_mode == ViewMode.PROTOTYPES
	if _pattern_filter:
		_pattern_filter.visible = show_proto_ui
	if _color_filter_row:
		_color_filter_row.visible = show_proto_ui
	# hidden_swatch (NoDraw) stays permanently docked in the footer bar once attached.
	if not _footer_attached and hidden_swatch and is_instance_valid(hidden_swatch):
		var wanted_parent: Control = _color_filter_row if show_proto_ui else _filter_row
		if wanted_parent != null and hidden_swatch.get_parent() != wanted_parent:
			if hidden_swatch.get_parent():
				hidden_swatch.get_parent().remove_child(hidden_swatch)
			wanted_parent.add_child(hidden_swatch)


func get_selected_index() -> int:
	return _selected_index


## Show the palette, where a palette slot can be seen selected.
func show_palette() -> void:
	if _view_mode == ViewMode.PALETTE and _selected_folders.is_empty():
		return
	_view_mode = ViewMode.PALETTE
	_selected_folders.clear()
	_sync_view_toggle_selection()
	rebuild()


## Switch to the Imported view, optionally filtered to one folder path
## (e.g. `"res://textures/world"`), or `""` for every imported material.
func select_imported_folder(folder: String = "") -> void:
	_view_mode = ViewMode.IMPORTED
	_selected_folders.clear()
	if folder != "":
		_selected_folders[folder] = true
	_refresh_view_toggle_folders(true)
	rebuild()


## Active imported folder path when exactly one folder is selected, or `""`.
func get_active_imported_folder() -> String:
	if _selected_folders.size() == 1:
		return str(_selected_folders.keys()[0])
	return ""


## All currently selected folder paths (empty array = all folders).
func get_active_folders() -> Array[String]:
	var out: Array[String] = []
	for k in _selected_folders.keys():
		out.append(str(k))
	out.sort()
	return out


func set_active_folders(folders: Array[String]) -> void:
	_selected_folders.clear()
	for f in folders:
		if f != "":
			_selected_folders[f] = true
	_sync_view_toggle_selection()
	rebuild()


func _passes_folder_filter(mat_path: String) -> bool:
	if _selected_folders.is_empty():
		return true
	return _selected_folders.has(folder_of_path(mat_path))


## Whether `path` belongs to user/project imported materials rather than
## HammerForge's built-in prototypes or any addon under `res://addons/`.
static func is_imported_path(path: String) -> bool:
	var file_path := path.get_slice("::", 0).strip_edges()
	if file_path == "":
		return false
	if file_path.begins_with(HFPrototypeTextures.MATERIALS_DIR):
		return false
	if file_path.begins_with("res://addons/"):
		return false
	return true


## The directory `path` lives in (without trailing slash except `"res://"`).
static func folder_of_path(path: String) -> String:
	var file_path := path.get_slice("::", 0).strip_edges()
	if file_path == "":
		return ""
	var dir := file_path.get_base_dir()
	while dir.length() > "res://".length() and dir.ends_with("/"):
		dir = dir.left(-1)
	return dir


## Distinct imported folders present in `paths`, sorted by folder path.
## Each entry is `{folder, label, count}`. When two folders share the same
## leaf name (such as `res://textures/world` and `res://materials/world`),
## both use their project-relative path (`textures/world`, `materials/world`)
## so they stay distinguishable in the dropdown.
static func imported_folders(paths: PackedStringArray) -> Array[Dictionary]:
	var counts: Dictionary = {}
	for path in paths:
		if not is_imported_path(path):
			continue
		var dir := folder_of_path(path)
		if dir == "":
			continue
		counts[dir] = int(counts.get(dir, 0)) + 1

	var dirs: Array[String] = []
	for dir in counts.keys():
		dirs.append(str(dir))
	dirs.sort()

	var leaf_counts: Dictionary = {}
	for dir in dirs:
		var leaf := _folder_leaf(dir)
		leaf_counts[leaf] = int(leaf_counts.get(leaf, 0)) + 1

	var out: Array[Dictionary] = []
	for dir in dirs:
		var leaf := _folder_leaf(dir)
		var display := leaf
		if int(leaf_counts.get(leaf, 0)) > 1:
			display = dir.trim_prefix("res://")
		out.append({
			"folder": dir,
			"label": display,
			"count": int(counts[dir]),
		})
	return out


static func _folder_leaf(dir: String) -> String:
	if dir == "res://" or dir == "":
		return "res://"
	var leaf := dir.get_file()
	return leaf if leaf != "" else dir.trim_prefix("res://")


func set_selected_index(index: int) -> void:
	_selected_index = index
	_update_selection_visual()
	if _material_manager and index >= 0 and index < _material_manager.materials.size():
		var mat := _material_manager.get_material(index)
		if mat != null and HFBlendMaterialHelperType.is_blend_material(mat):
			show_blend_drawer_for(mat)
		else:
			hide_blend_drawer()


## Star a material. False when it cannot be starred, so the caller can say why.
##
## A material built in the editor session and not written to disk has an empty
## `resource_path`, and that is what a favourite is keyed on - so every unsaved
## material in the palette shared one key. Starring one starred the lot, and
## un-starring any one of them cleared them all. There is no way to tell two of
## them apart from here, and the palette index that could is only stable while
## the palette is, which is no good for something that outlives the level.
func add_favorite(resource_path: String) -> bool:
	if resource_path == "":
		return false
	_favorites[resource_path] = true
	_write_favorites()
	return true


func remove_favorite(resource_path: String) -> void:
	if resource_path == "":
		return
	_favorites.erase(resource_path)
	_write_favorites()


func is_favorite(resource_path: String) -> bool:
	return resource_path != "" and _favorites.has(resource_path)


func _write_favorites() -> void:
	if not _user_prefs:
		return
	var paths: Array = []
	for path in _favorites.keys():
		paths.append(str(path))
	_user_prefs.set_favorite_materials(paths)


## Returns up to `limit` favorite materials as [{index, name}] for the context
## toolbar, in palette order. Entry N - 1 is favourite N: the strip's button, Alt+N
## and the number on the Favorites view's thumbnail all read this order.
func get_favorite_infos(limit: int = FAVORITE_SLOTS) -> Array:
	var result: Array = []
	if not _material_manager:
		return result
	for i in range(_material_manager.materials.size()):
		if result.size() >= limit:
			break
		var mat = _material_manager.materials[i]
		if mat == null:
			continue
		var mat_path: String = mat.resource_path
		if not is_favorite(mat_path):
			continue
		result.append({"index": i, "name": MaterialManager.material_label(mat)})
	return result


## Full rebuild of the thumbnail grid.
func rebuild() -> void:
	if not _grid:
		return
	_refresh_view_toggle_folders()
	_sync_filter_row_visibility()
	_use_counts = use_provider.call() if use_provider.is_valid() else {}
	_clear_grid()

	if _view_mode == ViewMode.PROTOTYPES:
		_build_prototype_grid()
	elif _view_mode == ViewMode.PALETTE:
		_build_palette_grid()
	elif _view_mode == ViewMode.FAVORITES:
		_build_favorites_grid()
	elif _view_mode == ViewMode.IN_USE:
		_build_in_use_grid()
	elif _view_mode == ViewMode.IMPORTED:
		_build_imported_grid()

	_update_status()
	_update_selection_visual()


# ---------------------------------------------------------------------------
# Grid builders
# ---------------------------------------------------------------------------


func _build_prototype_grid() -> void:
	if not _material_manager:
		return
	for i in range(_material_manager.materials.size()):
		var mat = _material_manager.materials[i]
		if mat == null:
			continue
		var mat_path: String = mat.resource_path
		# Only show prototype materials in this view.
		if not mat_path.begins_with(HFPrototypeTextures.MATERIALS_DIR):
			continue
		if not _passes_filters(mat_path, mat):
			continue
		_add_thumb_cell(i, mat, mat_path)


## The materials the open level's faces wear, most used first, through the same
## search and filters (#1725).
func _build_in_use_grid() -> void:
	if not _material_manager:
		return
	var cells: Array = []
	for i in range(_material_manager.materials.size()):
		var mat = _material_manager.materials[i]
		if mat == null or use_count(i) == 0:
			continue
		var mat_path: String = mat.resource_path
		if not _passes_folder_filter(mat_path):
			continue
		if _passes_filters(mat_path, mat):
			cells.append([i, mat, mat_path])
	cells.sort_custom(func(a, b): return use_count(a[0]) > use_count(b[0]))
	for cell in cells:
		_add_thumb_cell(cell[0], cell[1], cell[2])


func _build_imported_grid() -> void:
	var seen_paths: Dictionary = {}
	if _material_manager:
		for i in range(_material_manager.materials.size()):
			var mat = _material_manager.materials[i]
			if mat == null:
				continue
			var mat_path: String = mat.resource_path
			if not is_imported_path(mat_path):
				continue
			if mat_path != "":
				seen_paths[mat_path] = true
			if not _passes_folder_filter(mat_path):
				continue
			if not _passes_filters(mat_path, mat):
				continue
			_add_thumb_cell(i, mat, mat_path)
	if _user_prefs != null:
		for mat_path in _project_paths:
			if seen_paths.has(mat_path):
				continue
			if not is_imported_path(mat_path):
				continue
			if not _passes_folder_filter(mat_path):
				continue
			var mat := _load_project_material(mat_path)
			if mat == null:
				continue
			if not _passes_filters(mat_path, mat):
				continue
			var cell_idx: int = _cell_to_palette_index.size()
			_add_thumb_cell(-1, mat, mat_path)
			_cell_to_project_path[cell_idx] = mat_path


func _load_project_material(path: String) -> Material:
	if _project_mat_cache.has(path):
		return _project_mat_cache[path]
	if path == "" or not ResourceLoader.exists(path):
		return null
	var res := ResourceLoader.load(path)
	if res is Material:
		_project_mat_cache[path] = res
		return res as Material
	return null


func _build_palette_grid() -> void:
	if not _material_manager:
		return
	for i in range(_material_manager.materials.size()):
		var mat = _material_manager.materials[i]
		if mat == null:
			# Faces index the palette, so an empty slot stays where it is, and is
			# shown there rather than left out with every later slot seeming to
			# move up one. A filter narrows materials, and this is not one.
			if not _filters_active():
				var empty_tip := (
					"Slot %d is empty: its material could not be found." % i
					+ "\nFaces that use it keep the slot."
				)
				_add_marker_cell({"slot": i}, "Slot %d" % i, empty_tip)
			continue
		var mat_path: String = mat.resource_path
		if not _passes_folder_filter(mat_path):
			continue
		if not _passes_filters(mat_path, mat):
			continue
		_add_thumb_cell(i, mat, mat_path)


func _build_favorites_grid() -> void:
	if not _material_manager:
		return
	var numbers := {}
	var infos := get_favorite_infos(FAVORITE_SLOTS)
	for n in infos.size():
		numbers[int(infos[n]["index"])] = n + 1
	for i in range(_material_manager.materials.size()):
		var mat = _material_manager.materials[i]
		if mat == null:
			continue
		var mat_path: String = mat.resource_path
		if not is_favorite(mat_path):
			continue
		if not _passes_folder_filter(mat_path):
			continue
		if not _passes_filters(mat_path, mat):
			continue
		_add_thumb_cell(i, mat, mat_path, str(numbers[i]) if numbers.has(i) else "")
	if _filters_active():
		return
	# A star whose file was moved or deleted used to vanish, with nothing to say
	# it had been there or where it lived.
	for path in missing_favorites():
		var missing_tip := (
			"Missing: %s" % path
			+ "\nThe file is gone, so it cannot be applied."
			+ "\n\nRight-click: Remove Favorite"
		)
		_add_marker_cell({"favorite": path}, path.get_file().get_basename(), missing_tip)


## Starred paths that no palette slot holds and whose file is gone, in the order
## they were starred.
func missing_favorites() -> Array[String]:
	var out: Array[String] = []
	for key in _favorites.keys():
		var path := str(key)
		if palette_slot_of(path) >= 0:
			continue
		# A material saved inside a scene is `scene.tscn::id`: the scene is the file.
		if ResourceLoader.exists(path.get_slice("::", 0)):
			continue
		out.append(path)
	return out


## The first palette slot holding the material saved at `path`, or -1.
func palette_slot_of(path: String) -> int:
	if not _material_manager:
		return -1
	return _material_manager.slot_of_path(path)


func _filters_active() -> bool:
	return _search_text != "" or _active_pattern_filter != "" or _active_color_filter != ""


## How many faces of the open level use `slot`.
func use_count(slot: int) -> int:
	return int(_use_counts.get(slot, 0))


## Ask how the level uses its materials again, and redraw when that moved. The
## dock calls this now and then while the browser is on screen.
func refresh_use() -> void:
	var now: Dictionary = use_provider.call() if use_provider.is_valid() else {}
	if now != _use_counts:
		rebuild()


## Whether every word of the search is in `haystack`, in any order (#1725), so
## `brick red` finds `wall_brick_red_02`.
static func matches_words(query: String, haystack: String) -> bool:
	var lower := haystack.to_lower()
	for word in query.to_lower().split(" ", false):
		if lower.find(word) < 0:
			return false
	return true


func _passes_filters(mat_path: String, mat: Material) -> bool:
	# Pattern filter
	if _active_pattern_filter != "":
		if mat_path.find(_active_pattern_filter) < 0:
			return false
	# Color filter
	if _active_color_filter != "":
		if (
			mat_path.find("_" + _active_color_filter + ".") < 0
			and mat_path.find("_" + _active_color_filter + "/") < 0
		):
			# For non-prototype materials, skip color filter entirely
			if not mat_path.begins_with(HFPrototypeTextures.MATERIALS_DIR):
				pass
			else:
				return false
	# Search text: every word, in the name or the path.
	if _search_text != "":
		if not matches_words(_search_text, MaterialManager.material_label(mat) + " " + mat_path):
			return false
	return true


func _on_thumb_size_changed(value: float) -> void:
	set_thumb_size(int(value))


## Draw the thumbnails `pixels` across, and remember it.
func set_thumb_size(pixels: int) -> void:
	_thumb_size = clampi(pixels, THUMB_SIZE_MIN, THUMB_SIZE_MAX)
	if _size_slider and int(_size_slider.value) != _thumb_size:
		_size_slider.set_value_no_signal(_thumb_size)
	if _user_prefs:
		_user_prefs.set_pref("material_thumb_size", _thumb_size)
		_user_prefs.save()
	_fit_grid_columns()
	call_deferred("_fit_grid_columns")
	rebuild()


func get_thumb_size() -> int:
	return _thumb_size


func _add_thumb_cell(
	palette_index: int, mat: Material, mat_path: String, badge: String = ""
) -> void:
	var cell = _create_thumb_button(palette_index, mat, mat_path)
	if badge != "":
		cell.add_child(_make_badge(badge))
	elif HFBlendMaterialHelperType.is_blend_material(mat):
		cell.add_child(_make_blend_badge())
	var used := use_count(palette_index)
	if used > 0:
		cell.add_child(_make_use_marker(used))
	_grid.add_child(cell)
	_cell_to_palette_index.append(palette_index)


func _make_blend_badge() -> Label:
	var badge := Label.new()
	badge.name = "BlendBadge"
	badge.text = "BLEND"
	badge.position = Vector2(4, 3)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_theme_font_size_override("font_size", 9)
	badge.add_theme_color_override("font_color", Color(0.92, 0.93, 0.95, 0.95))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.14, 0.15, 0.18, 0.84)
	sb.border_color = Color(1.0, 1.0, 1.0, 0.18)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(2)
	sb.content_margin_left = 4
	sb.content_margin_right = 4
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	badge.add_theme_stylebox_override("normal", sb)
	return badge


## A favourite's number in the corner of its thumbnail: the number its button on
## the context toolbar shows and the digit Alt applies it with.
## The corner mark of a material the open level uses, with how many faces.
func _make_use_marker(faces: int) -> Control:
	var tip := (
		HFTranslationType
		. tn("Used on {count} face", "Used on {count} faces", faces)
		. format({"count": faces})
	)
	var base: Control = EditorInterface.get_base_control() if Engine.is_editor_hint() else null
	var ok_col := HFEditorTheme.get_editor_color(base, self, "success_color", Color(0.35, 0.85, 0.45))
	var ic := HFEditorTheme.find_editor_icon(base, self, ["GuiChecked"])
	if ic:
		var rect := TextureRect.new()
		rect.name = "InUse"
		rect.texture = ic
		rect.tooltip_text = tip
		rect.custom_minimum_size = Vector2(14, 14)
		rect.size = Vector2(14, 14)
		rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		rect.position = Vector2(_thumb_size - 16, 2)
		rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rect.modulate = ok_col
		return rect
	var dot := Panel.new()
	dot.name = "InUse"
	dot.tooltip_text = tip
	dot.custom_minimum_size = Vector2(8, 8)
	dot.size = Vector2(8, 8)
	dot.position = Vector2(_thumb_size - 12, 4)
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = ok_col
	sb.set_corner_radius_all(4)
	sb.border_color = Color.BLACK
	sb.set_border_width_all(1)
	dot.add_theme_stylebox_override("panel", sb)
	return dot


func _make_badge(text: String) -> Label:
	var badge := Label.new()
	badge.name = "SlotNumber"
	badge.text = text
	badge.position = Vector2(4, 2)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_theme_font_size_override("font_size", 12)
	badge.add_theme_color_override("font_outline_color", Color.BLACK)
	badge.add_theme_constant_override("outline_size", 4)
	return badge


## What dragging the Hidden swatch carries: the viewport's drop makes the face it
## lands on Hidden.
func _hidden_drag_data(_at_position: Vector2) -> Variant:
	return {"type": "hammerforge_material", "index": -1, "hidden": true}


## A cell with no material to pick, a "!" with `label` under it. It takes no
## click, hover or drag, so nothing can select or apply what is not there.
func _add_marker_cell(marker: Dictionary, label: String, tip: String) -> void:
	var cell_idx: int = _cell_to_palette_index.size()
	var btn := Button.new()
	btn.flat = true
	btn.name = "Marker%d" % cell_idx
	btn.custom_minimum_size = Vector2(_thumb_size + 8, _thumb_size + 22)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.tooltip_text = tip
	btn.gui_input.connect(_on_cell_gui_input.bind(cell_idx))
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(box)
	var mark := Label.new()
	mark.name = "Mark"
	mark.text = "!"
	mark.custom_minimum_size = Vector2(_thumb_size, _thumb_size)
	mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mark.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mark.add_theme_font_size_override("font_size", 32)
	mark.add_theme_color_override("font_color", Color(0.95, 0.75, 0.2))
	box.add_child(mark)
	var name_label := Label.new()
	name_label.text = label
	name_label.add_theme_font_size_override("font_size", 10)
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_label.custom_minimum_size.x = _thumb_size
	box.add_child(name_label)
	_grid.add_child(btn)
	_cell_markers[cell_idx] = marker
	_cell_to_palette_index.append(-1)


func _create_thumb_button(_palette_index: int, mat: Material, mat_path: String) -> Control:
	var container = VBoxContainer.new()
	container.custom_minimum_size = Vector2(_thumb_size + 8, _thumb_size + 22)
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	# Thumbnail
	var tex_rect = TextureRect.new()
	tex_rect.custom_minimum_size = Vector2(_thumb_size, _thumb_size)
	tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex_rect.expand_mode = TextureRect.EXPAND_FIT_WIDTH
	tex_rect.texture = _get_thumbnail(mat, mat_path)
	container.add_child(tex_rect)

	# Label
	var label = Label.new()
	label.text = _get_short_label(mat, mat_path)
	label.add_theme_font_size_override("font_size", 10)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.custom_minimum_size.x = _thumb_size
	container.add_child(label)

	# Tooltip
	var tip := MaterialManager.material_label(mat)
	if is_favorite(mat_path):
		tip += " [Favorite]"
	var used := use_count(_palette_index)
	if used > 0:
		tip += "\nUsed on %d face%s" % [used, "" if used == 1 else "s"]
	var texture := _get_thumbnail(mat, mat_path)
	if texture != null:
		tip += "\n%d x %d px" % [texture.get_width(), texture.get_height()]
	if mat_path != "":
		tip += "\n%s" % mat_path
	tip += (
		"\n\nLeft-click: Select material"
		+ "\nHover: Preview on selected faces"
		+ "\nDouble-click: Apply to selected faces"
		+ "\nRight-click: Apply to whole brush, Active Material, favorite, copy name"
	)
	container.tooltip_text = tip

	# Wrap in a button-like panel for click/hover
	var btn = Button.new()
	btn.flat = true
	btn.custom_minimum_size = Vector2(_thumb_size + 8, _thumb_size + 22)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	btn.add_child(container)
	var cell_idx: int = _cell_to_palette_index.size()
	btn.pressed.connect(_on_cell_pressed.bind(cell_idx))
	btn.mouse_entered.connect(_on_cell_mouse_entered.bind(cell_idx))
	btn.mouse_exited.connect(_on_cell_mouse_exited)
	btn.gui_input.connect(_on_cell_gui_input.bind(cell_idx))
	btn.set_drag_forwarding(_get_drag_data_for_index.bind(cell_idx), Callable(), Callable())

	return btn


## The thumbnail the grid shows for `mat`. One made in the session has no path,
## so it is kept by its own id rather than under the empty one they all share.
func thumbnail_of(mat: Material) -> Texture2D:
	if mat == null:
		return null
	var key := mat.resource_path if mat.resource_path != "" else "id:%d" % mat.get_instance_id()
	return _get_thumbnail(mat, key)


func _get_thumbnail(mat: Material, mat_path: String) -> Texture2D:
	if _thumb_cache.has(mat_path):
		return _thumb_cache[mat_path]

	var tex: Texture2D = null
	# For prototype materials, load the matching SVG.
	if mat_path.begins_with(HFPrototypeTextures.MATERIALS_DIR):
		var filename: String = mat_path.get_file().trim_prefix("proto_").replace(".tres", ".svg")
		var svg_path: String = HFPrototypeTextures.BASE_DIR + filename
		if ResourceLoader.exists(svg_path):
			tex = ResourceLoader.load(svg_path)
	# For StandardMaterial3D, try albedo texture.
	if tex == null and mat is StandardMaterial3D:
		tex = (mat as StandardMaterial3D).albedo_texture
	# For 4-layer vertex-color Blend ShaderMaterials, preview the first assigned layer.
	if tex == null and HFBlendMaterialHelperType.is_blend_material(mat):
		tex = HFBlendMaterialHelperType.get_thumbnail_texture(mat as ShaderMaterial)
	_thumb_cache[mat_path] = tex
	return tex


func _get_short_label(mat: Material, _mat_path: String) -> String:
	var full := MaterialManager.material_label(mat)
	# Strip "proto_" prefix for prototype materials.
	if full.begins_with("proto_"):
		full = full.substr(6)
	return full


# ---------------------------------------------------------------------------
# Grid interaction
# ---------------------------------------------------------------------------


func _resolve_cell_palette_index(cell_index: int) -> int:
	if cell_index < 0 or cell_index >= _cell_to_palette_index.size():
		return -1
	var idx: int = _cell_to_palette_index[cell_index]
	if idx >= 0:
		return idx
	if _cell_to_project_path.has(cell_index):
		var path: String = _cell_to_project_path[cell_index]
		if ensure_slot_callback.is_valid():
			var bound := int(ensure_slot_callback.call(path))
			if bound >= 0:
				_cell_to_palette_index[cell_index] = bound
				_cell_to_project_path.erase(cell_index)
				return bound
		material_add_requested.emit.call_deferred(path)
	return -1


func _on_cell_pressed(cell_index: int) -> void:
	var palette_idx := _resolve_cell_palette_index(cell_index)
	if palette_idx < 0:
		return
	_selected_index = palette_idx
	_update_selection_visual()
	if _material_manager:
		var mat := _material_manager.get_material(palette_idx)
		if mat != null and HFBlendMaterialHelperType.is_blend_material(mat):
			show_blend_drawer_for(mat)
		else:
			hide_blend_drawer()
	material_selected.emit(_selected_index)


func _on_cell_mouse_entered(cell_index: int) -> void:
	if cell_index < 0 or cell_index >= _cell_to_palette_index.size():
		return
	var pal_idx := _cell_to_palette_index[cell_index]
	if _footer_info_label and is_instance_valid(_footer_info_label):
		var p := str(_cell_to_project_path.get(cell_index, ""))
		if p == "" and pal_idx >= 0 and _material_manager:
			var m := _material_manager.get_material(pal_idx)
			if m != null:
				p = m.resource_path
		_footer_info_label.text = p.trim_prefix("res://")
	if pal_idx < 0:
		return
	material_hovered.emit(pal_idx)


func _on_cell_mouse_exited() -> void:
	if _footer_info_label and is_instance_valid(_footer_info_label):
		_footer_info_label.text = ""
	material_hover_ended.emit()


func _on_cell_gui_input(event: InputEvent, cell_index: int) -> void:
	if cell_index < 0 or cell_index >= _cell_to_palette_index.size():
		return
	if event is InputEventMouseButton and event.pressed:
		var mb = event as InputEventMouseButton
		if _cell_markers.has(cell_index):
			if mb.button_index == MOUSE_BUTTON_RIGHT:
				_show_marker_menu(cell_index, mb.global_position)
			return
		var palette_idx := _resolve_cell_palette_index(cell_index)
		if palette_idx < 0:
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			material_context_menu.emit(palette_idx, mb.global_position)
		elif mb.button_index == MOUSE_BUTTON_LEFT and mb.double_click:
			# Double-click = select + apply immediately
			_selected_index = palette_idx
			_update_selection_visual()
			material_double_clicked.emit(palette_idx)


func _update_selection_visual() -> void:
	for i in range(_grid.get_child_count()):
		var btn = _grid.get_child(i) as Button
		if not btn:
			continue
		if (
			_selected_index >= 0
			and i < _cell_to_palette_index.size()
			and _cell_to_palette_index[i] == _selected_index
		):
			btn.add_theme_stylebox_override("normal", _make_selected_stylebox())
		else:
			btn.remove_theme_stylebox_override("normal")


func _make_selected_stylebox() -> StyleBox:
	var sb = StyleBoxFlat.new()
	sb.bg_color = Color(0.3, 0.5, 1.0, 0.3)
	sb.border_color = Color(0.4, 0.6, 1.0, 0.8)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(3)
	return sb


# ---------------------------------------------------------------------------
# Drag support
# ---------------------------------------------------------------------------


## Per-button drag forwarding callback. Bound with .bind(cell_idx) in
## _create_thumb_button() so each grid button provides its own drag data.
func _get_drag_data_for_index(at_position: Vector2, cell_idx: int) -> Variant:
	var palette_idx := _resolve_cell_palette_index(cell_idx)
	if palette_idx < 0:
		return null
	var mat = _material_manager.get_material(palette_idx) if _material_manager else null
	var preview = _build_drag_preview(mat)
	if preview:
		var used := false
		if get_viewport() and get_viewport().gui_is_dragging():
			var btn = _grid.get_child(cell_idx) as Control
			if btn:
				btn.set_drag_preview(preview)
				used = true
		if not used:
			preview.free()
	material_drag_started.emit(palette_idx, at_position)
	return {"type": "hammerforge_material", "index": palette_idx}


func _build_drag_preview(mat: Material) -> Control:
	if mat == null:
		return null
	var hbox = HBoxContainer.new()
	hbox.custom_minimum_size = Vector2(120, 36)
	var tex_rect = TextureRect.new()
	tex_rect.custom_minimum_size = Vector2(32, 32)
	tex_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex_rect.expand_mode = TextureRect.EXPAND_FIT_WIDTH
	tex_rect.texture = _get_thumbnail(mat, mat.resource_path)
	hbox.add_child(tex_rect)
	var lbl = Label.new()
	lbl.text = _get_short_label(mat, mat.resource_path)
	hbox.add_child(lbl)
	return hbox


# ---------------------------------------------------------------------------
# Filters
# ---------------------------------------------------------------------------


func _build_color_swatches() -> void:
	# "All" button
	var all_btn = Button.new()
	all_btn.text = "All"
	all_btn.custom_minimum_size = Vector2(26, 20)
	all_btn.add_theme_font_size_override("font_size", 10)
	all_btn.pressed.connect(_on_color_filter.bind(""))
	_color_filter_row.add_child(all_btn)
	# Color buttons
	for color_name in HFPrototypeTextures.COLORS:
		var btn = Button.new()
		# Narrow and stretched, so the eleven swatches fill the row at any dock width
		# rather than setting how narrow the dock can be.
		btn.custom_minimum_size = Vector2(8, 20)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.tooltip_text = color_name.capitalize()
		var sb = StyleBoxFlat.new()
		sb.bg_color = COLOR_HEX.get(color_name, Color.WHITE)
		sb.set_corner_radius_all(3)
		btn.add_theme_stylebox_override("normal", sb)
		var sb_hover = sb.duplicate()
		sb_hover.border_color = Color.WHITE
		sb_hover.set_border_width_all(2)
		btn.add_theme_stylebox_override("hover", sb_hover)
		btn.pressed.connect(_on_color_filter.bind(color_name))
		_color_filter_row.add_child(btn)


func _on_color_filter(color_name: String) -> void:
	_active_color_filter = color_name
	rebuild()


func _on_pattern_filter_changed(idx: int) -> void:
	if idx == 0:
		_active_pattern_filter = ""
	else:
		_active_pattern_filter = HFPrototypeTextures.PATTERNS[idx - 1]
	rebuild()


func _on_view_menu_id_pressed(id: int) -> void:
	if _view_toggle == null:
		return
	var popup := _view_toggle.get_popup()
	if id < FOLDER_ALL_ID:
		_view_mode = id
		_sync_view_toggle_selection()
		if popup:
			popup.hide()
		rebuild()
		return
	if id == FOLDER_ALL_ID:
		_selected_folders.clear()
		_sync_view_toggle_selection()
		rebuild()
		return
	if id >= FOLDER_ITEM_ID_BASE and popup:
		var idx := popup.get_item_index(id)
		if idx < 0:
			return
		var folder := str(popup.get_item_metadata(idx))
		if folder == "":
			return
		if Input.is_key_pressed(KEY_SHIFT):
			_selected_folders.clear()
			_selected_folders[folder] = true
			if _view_mode == ViewMode.PROTOTYPES:
				_view_mode = ViewMode.IMPORTED
			_sync_view_toggle_selection()
			popup.hide()
		else:
			if _selected_folders.has(folder):
				_selected_folders.erase(folder)
			else:
				_selected_folders[folder] = true
			if _view_mode == ViewMode.PROTOTYPES and not _selected_folders.is_empty():
				_view_mode = ViewMode.IMPORTED
			_sync_view_toggle_selection()
		rebuild()


func _refresh_view_toggle_folders(force: bool = false) -> void:
	if _view_toggle == null:
		return
	var paths := PackedStringArray()
	if _material_manager:
		for mat in _material_manager.materials:
			if mat != null:
				paths.append(str(mat.resource_path))
	if _user_prefs != null:
		for p in _project_paths:
			paths.append(p)
	var folders := imported_folders(paths)
	# Preserve user's active view_mode on filesystem refreshes;
	# only prune folders that no longer exist on disk or in palette.
	var valid_folders: Dictionary = {}
	for entry in folders:
		valid_folders[str(entry["folder"])] = true
	for k in _selected_folders.keys().duplicate():
		if not valid_folders.has(str(k)):
			_selected_folders.erase(k)
	var popup := _view_toggle.get_popup()
	if not force and folders == _shown_imported_folders and popup and popup.item_count >= 4:
		_sync_view_toggle_selection()
		return
	_shown_imported_folders = folders
	_populate_view_toggle(folders)


func _populate_view_toggle(folders: Array[Dictionary]) -> void:
	var popup := _view_toggle.get_popup()
	if popup == null:
		return
	popup.clear()
	if _show_prototypes or _user_prefs == null:
		popup.add_radio_check_item(HFTranslationType.t("Prototypes"), ViewMode.PROTOTYPES)
	popup.add_radio_check_item(HFTranslationType.t("Palette"), ViewMode.PALETTE)
	popup.add_radio_check_item(HFTranslationType.t("Favorites"), ViewMode.FAVORITES)
	popup.add_radio_check_item(HFTranslationType.t("In Use"), ViewMode.IN_USE)
	popup.add_radio_check_item(HFTranslationType.t("Imported"), ViewMode.IMPORTED)
	if not folders.is_empty():
		popup.add_separator(HFTranslationType.t("Folders (Multi-select)"))
		popup.add_check_item(HFTranslationType.t("All Folders"), FOLDER_ALL_ID)
		var shift_hint := HFTranslationType.t("Click: toggle · Shift+Click: solo folder")
		for i in range(folders.size()):
			var entry: Dictionary = folders[i]
			var label_text := "%s (%d)" % [str(entry["label"]), int(entry["count"])]
			var item_id := FOLDER_ITEM_ID_BASE + i
			popup.add_check_item(label_text, item_id)
			var idx := popup.get_item_index(item_id)
			if idx >= 0:
				var fpath := str(entry["folder"])
				popup.set_item_metadata(idx, fpath)
				popup.set_item_tooltip(idx, "%s\n%s" % [fpath, shift_hint])
	_sync_view_toggle_selection()


func _view_mode_label(mode: int) -> String:
	match mode:
		ViewMode.PROTOTYPES:
			return HFTranslationType.t("Prototypes")
		ViewMode.PALETTE:
			return HFTranslationType.t("Palette")
		ViewMode.FAVORITES:
			return HFTranslationType.t("Favorites")
		ViewMode.IN_USE:
			return HFTranslationType.t("In Use")
		ViewMode.IMPORTED:
			return HFTranslationType.t("Imported")
	return HFTranslationType.t("Palette")


func _sync_view_toggle_selection() -> void:
	if _view_toggle == null:
		return
	var popup := _view_toggle.get_popup()
	if popup:
		for idx in range(popup.item_count):
			var item_id := popup.get_item_id(idx)
			if item_id < FOLDER_ALL_ID and item_id >= 0:
				popup.set_item_checked(idx, item_id == _view_mode)
			elif item_id == FOLDER_ALL_ID:
				popup.set_item_checked(idx, _selected_folders.is_empty())
			elif item_id >= FOLDER_ITEM_ID_BASE:
				var fpath := str(popup.get_item_metadata(idx))
				popup.set_item_checked(idx, _selected_folders.has(fpath))
	var scope_name := _view_mode_label(_view_mode)
	var sel_count := _selected_folders.size()
	if sel_count == 0:
		_view_toggle.text = "%s ▾" % scope_name
		_view_toggle.tooltip_text = scope_name
	elif sel_count == 1:
		var only_dir := str(_selected_folders.keys()[0])
		var leaf := _folder_leaf(only_dir)
		var cnt := 0
		for entry in _shown_imported_folders:
			if str(entry["folder"]) == only_dir:
				cnt = int(entry["count"])
				leaf = str(entry["label"])
				break
		if _view_mode == ViewMode.IMPORTED and cnt > 0:
			_view_toggle.text = "%s (%d) ▾" % [leaf, cnt]
		elif _view_mode == ViewMode.IMPORTED:
			_view_toggle.text = "%s ▾" % leaf
		else:
			_view_toggle.text = "%s: %s ▾" % [scope_name, leaf]
		_view_toggle.tooltip_text = only_dir
	else:
		var names: PackedStringArray = PackedStringArray()
		for k in _selected_folders.keys():
			names.append(str(k).trim_prefix("res://"))
		names.sort()
		_view_toggle.text = "%d Folders ▾" % sel_count
		_view_toggle.tooltip_text = "\n".join(names)


func _on_search_changed(text: String) -> void:
	_search_text = text
	rebuild()


# ---------------------------------------------------------------------------
# Context menu
# ---------------------------------------------------------------------------


func create_context_popup() -> PopupMenu:
	var popup = PopupMenu.new()
	popup.add_item("Apply to Selected Faces", 0)
	popup.add_item("Apply to Whole Brush", 1)
	popup.add_item("Apply + Re-project (Box UV)", 4)
	popup.add_separator()
	popup.add_item("Set as Active Material", 5)
	popup.add_item("Replace Material...", 6)
	popup.add_separator()
	popup.add_item("Select Faces Using This", 7)
	popup.add_item("Select Brushes Using This", 8)
	popup.add_separator()
	popup.add_item("Toggle Favorite", 2)
	popup.add_separator()
	popup.add_item("Copy Name", 3)
	return popup


## The right-click menu of a marker cell. Only a missing favourite has one: its
## star is the one thing left to act on. An empty palette slot offers nothing.
func _show_marker_menu(cell_index: int, global_pos: Vector2) -> void:
	var marker: Dictionary = _cell_markers.get(cell_index, {})
	var path := str(marker.get("favorite", ""))
	if path == "":
		return
	_marker_menu_path = path
	if not _marker_menu:
		_marker_menu = PopupMenu.new()
		_marker_menu.name = "MarkerMenu"
		_marker_menu.add_item("Remove Favorite", 0)
		_marker_menu.id_pressed.connect(_on_marker_menu_id_pressed)
		add_child(_marker_menu)
	_marker_menu.position = Vector2i(int(global_pos.x), int(global_pos.y))
	_marker_menu.popup()


func _on_marker_menu_id_pressed(id: int) -> void:
	if id != 0 or _marker_menu_path == "":
		return
	remove_favorite(_marker_menu_path)
	_marker_menu_path = ""
	rebuild()


# ---------------------------------------------------------------------------
# Recent row
# ---------------------------------------------------------------------------


## Fill the Recent row from the preferences, newest first. The dock calls this
## when a material has been applied, and the row follows a change of palette or
## preferences. A recent material whose file is gone is left out.
func refresh_recent() -> void:
	if not _recent_cells:
		return
	for child in _recent_cells.get_children():
		_recent_cells.remove_child(child)
		child.free()
	if _user_prefs:
		for entry in _user_prefs.get_recent_materials():
			var path := str(entry)
			var slot := palette_slot_of(path)
			var mat: Material = _material_manager.get_material(slot) if slot >= 0 else null
			if mat == null:
				mat = _load_recent(path)
			if mat == null:
				continue
			_recent_cells.add_child(_make_recent_button(path, mat, slot))
	_recent_row.visible = _recent_cells.get_child_count() > 0


## The paths the Recent row shows, newest first.
func get_recent_paths() -> Array[String]:
	var out: Array[String] = []
	if _recent_cells:
		for child in _recent_cells.get_children():
			out.append(str(child.get_meta("hf_recent_path", "")))
	return out


func _load_recent(path: String) -> Material:
	if _recent_loaded.has(path):
		return _recent_loaded[path]
	if path == "" or not ResourceLoader.exists(path):
		return null
	var mat := ResourceLoader.load(path) as Material
	if mat:
		_recent_loaded[path] = mat
	return mat


func _make_recent_button(path: String, mat: Material, slot: int) -> Button:
	var btn := Button.new()
	btn.flat = false
	btn.focus_mode = Control.FOCUS_NONE
	var btn_px := 24 if _wide_mode_active else RECENT_THUMB_SIZE
	btn.custom_minimum_size = Vector2(btn_px, btn_px)
	var empty_sb := StyleBoxEmpty.new()
	empty_sb.set_content_margin_all(1)
	btn.add_theme_stylebox_override("normal", empty_sb)
	var hover_sb := StyleBoxFlat.new()
	hover_sb.bg_color = Color(0.5, 0.5, 0.5, 0.18)
	hover_sb.border_color = Color(0.5, 0.5, 0.5, 0.55)
	hover_sb.set_border_width_all(1)
	hover_sb.set_corner_radius_all(2)
	hover_sb.set_content_margin_all(1)
	btn.add_theme_stylebox_override("hover", hover_sb)
	btn.add_theme_stylebox_override("pressed", hover_sb)
	var thumb := _get_thumbnail(mat, path)
	if thumb != null:
		var tr := TextureRect.new()
		tr.set_anchors_preset(Control.PRESET_FULL_RECT)
		tr.offset_left = 1
		tr.offset_top = 1
		tr.offset_right = -1
		tr.offset_bottom = -1
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tr.texture = thumb
		btn.add_child(tr)
	else:
		btn.text = _get_short_label(mat, path).left(3)
		btn.add_theme_font_size_override("font_size", 9)
	btn.set_meta("hf_recent_path", path)
	var tip := "%s\n%s" % [MaterialManager.material_label(mat), path]
	if slot >= 0:
		tip += "\n\nClick: Select material"
	else:
		tip += "\n\nNot in this level's palette. Click: add it and select it"
	btn.tooltip_text = tip
	btn.pressed.connect(_on_recent_pressed.bind(path))
	return btn


## A Recent thumbnail selects its material as a grid cell does. One the palette
## does not hold has no slot to select until it is added.
func _on_recent_pressed(path: String) -> void:
	var slot := palette_slot_of(path)
	if slot < 0:
		# After the click: adding to the palette rebuilds this row, and the
		# button cannot be freed while it is still sending the click.
		material_add_requested.emit.call_deferred(path)
		return
	_selected_index = slot
	_update_selection_visual()
	material_selected.emit(slot)


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


## As many thumbnails a row as the browser is wide, and at least one.
func _fit_grid_columns() -> void:
	if not _grid or not _scroll:
		return
	var separation := _grid.get_theme_constant("h_separation")
	var cell := _thumb_size + 8 + separation
	_grid.columns = maxi(1, int((_scroll.size.x + separation) / cell))


func _clear_grid() -> void:
	_cell_to_palette_index.clear()
	_cell_to_project_path.clear()
	_cell_markers.clear()
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.free()


func _update_status() -> void:
	var shown := 0
	for cell_i in _cell_to_palette_index.size():
		if _cell_to_palette_index[cell_i] >= 0 or _cell_to_project_path.has(cell_i):
			shown += 1
	var total = _material_manager.materials.size() if _material_manager else 0
	var text := ""
	if shown == 0 and total == 0:
		text = HFTranslationType.t("No materials loaded. Refresh Prototypes is under Material Library.")
	elif shown == 0:
		text = HFTranslationType.t("No materials match filters (%d total)") % total
	elif shown == total:
		text = HFTranslationType.t("%d materials") % shown
	else:
		text = HFTranslationType.t("%d of %d materials") % [shown, total]
	status_changed.emit(text)


func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
	return _extract_dropped_material_paths(data).size() > 0


func _drop_data(_at_position: Vector2, data: Variant) -> void:
	var paths := _extract_dropped_material_paths(data)
	if paths.size() > 0:
		files_dropped.emit(paths)


static func _extract_dropped_material_paths(data: Variant) -> PackedStringArray:
	var result := PackedStringArray()
	if not (data is Dictionary):
		return result
	var dtype := str(data.get("type", ""))
	if dtype != "files" and dtype != "files_and_dirs":
		return result
	var files = data.get("files", [])
	if not (files is Array or files is PackedStringArray):
		return result
	for raw in files:
		var p := str(raw)
		if p == "":
			continue
		if p.ends_with("/") or DirAccess.dir_exists_absolute(p):
			result.append(p)
			continue
		var ext := p.get_extension().to_lower()
		if ext in ["png", "jpg", "jpeg", "webp", "tres", "material", "res"]:
			result.append(p)
	return result
