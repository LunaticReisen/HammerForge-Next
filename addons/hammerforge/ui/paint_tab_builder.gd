@tool
extends RefCounted
## Builds the Paint tab UI and connects its signals.
## Extracted from dock.gd — purely organizational, no behavior changes.

const HFUIFactoryType = preload("hf_ui_factory.gd")
const HFEditorThemeType = preload("hf_editor_theme.gd")
@warning_ignore_start("shadowed_global_identifier")
const HFThemeUtils = preload("hf_theme_utils.gd")
@warning_ignore_restore("shadowed_global_identifier")
const FaceDataType = preload("../face_data.gd")
const HFTranslationType = preload("../hf_translation.gd")

static var _svg_icon_cache: Dictionary = {}


static func _svg_icon(svg_inner: String) -> ImageTexture:
	if _svg_icon_cache.has(svg_inner):
		return _svg_icon_cache[svg_inner]
	var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">' + svg_inner + '</svg>'
	var img := Image.new()
	if img.load_svg_from_string(svg) == OK:
		var tex := ImageTexture.create_from_image(img)
		_svg_icon_cache[svg_inner] = tex
		return tex
	return null


static func apply_svg_tint(btn: Button, base: Control = null) -> void:
	if btn == null:
		return
	var normal_c := HFEditorThemeType.get_editor_color(base, btn, "font_color", Color(0.22, 0.22, 0.22))
	var accent_c := HFEditorThemeType.get_editor_color(base, btn, "accent_color", Color(0.26, 0.56, 0.96))
	var hover_c := normal_c.lerp(accent_c, 0.35)
	btn.add_theme_color_override("icon_normal_color", normal_c)
	btn.add_theme_color_override("icon_focus_color", normal_c)
	btn.add_theme_color_override("icon_hover_color", hover_c)
	btn.add_theme_color_override("icon_pressed_color", accent_c)
	btn.add_theme_color_override("icon_hover_pressed_color", accent_c)
	btn.add_theme_color_override("icon_disabled_color", Color(normal_c.r, normal_c.g, normal_c.b, 0.38))


static func _make_svg_btn(svg_inner: String, tip: String, toggle: bool = false, base_control: Control = null) -> Button:
	var btn := Button.new()
	btn.flat = true
	btn.toggle_mode = toggle
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(24, 24)
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.add_theme_constant_override("icon_max_width", 15)
	btn.icon = _svg_icon(svg_inner)
	btn.tooltip_text = HFTranslationType.t(tip)
	btn.set_meta("hf_svg_tint", true)
	apply_svg_tint(btn, base_control)
	return btn

var dock  # HammerForgeDock reference


func _init(p_dock) -> void:
	dock = p_dock


func build(parent: Control) -> void:
	var root_vbox = parent
	if not root_vbox:
		return

	var hf_collapsible_section = dock.HFCollapsibleSection

	# Keep Floor Paint / Heightmap / Terrain controls instantiated inside a hidden
	# container for silent backend compatibility, completely out of the visible UI
	# and Dock search.
	var hidden_terrain_holder := VBoxContainer.new()
	hidden_terrain_holder.name = "HiddenFloorPaintCompat"
	hidden_terrain_holder.visible = false
	root_vbox.add_child(hidden_terrain_holder)

	# --- Floor Paint section (hidden) ---
	var floor_sec = hf_collapsible_section.create("Floor Paint", false)
	hidden_terrain_holder.add_child(floor_sec)
	var fc = floor_sec.get_content()

	dock.paint_tool_select = OptionButton.new()
	fc.add_child(dock._make_label_row("Tool", dock.paint_tool_select))

	dock.paint_radius = dock._make_spin(1, 16, 1, 1)
	fc.add_child(dock._make_label_row("Radius", dock.paint_radius))

	dock.brush_shape_select = OptionButton.new()
	fc.add_child(dock._make_label_row("Shape", dock.brush_shape_select))

	dock.paint_inference_check = dock._make_check("Inference cleanup", false)
	dock.paint_inference_check.tooltip_text = ("Opt-in one-cell cleanup: denoise, hole fill, gap bridge, corridor width")
	fc.add_child(dock.paint_inference_check)

	var mirror_row := HBoxContainer.new()
	dock.paint_mirror_x_check = dock._make_check("Mirror X", false)
	dock.paint_mirror_z_check = dock._make_check("Mirror Z", false)
	mirror_row.add_child(dock.paint_mirror_x_check)
	mirror_row.add_child(dock.paint_mirror_z_check)
	fc.add_child(mirror_row)

	var generative_row := HFUIFactoryType.make_wrap_row()
	dock.paint_raise_btn = Button.new()
	dock.paint_raise_btn.text = "Raise (Y)"
	dock.paint_raise_btn.tooltip_text = "Drag vertically to set wall height for the last paint footprint"
	dock.paint_raise_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	generative_row.add_child(dock.paint_raise_btn)
	dock.paint_room_btn = Button.new()
	dock.paint_room_btn.text = "Room (H)"
	dock.paint_room_btn.tooltip_text = "Stamp a room using the last Rect size"
	dock.paint_room_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	generative_row.add_child(dock.paint_room_btn)
	dock.paint_connector_confirm_btn = Button.new()
	dock.paint_connector_confirm_btn.text = "Connector (Enter)"
	dock.paint_connector_confirm_btn.tooltip_text = "Confirm the live ramp or stair ghost"
	dock.paint_connector_confirm_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	generative_row.add_child(dock.paint_connector_confirm_btn)
	fc.add_child(generative_row)

	dock.paint_inference_check.toggled.connect(
		func(_enabled: bool): dock.paint_options_changed.emit()
	)
	dock.paint_mirror_x_check.toggled.connect(
		func(_enabled: bool): dock.paint_options_changed.emit()
	)
	dock.paint_mirror_z_check.toggled.connect(
		func(_enabled: bool): dock.paint_options_changed.emit()
	)
	dock.paint_raise_btn.pressed.connect(func(): dock.paint_raise_requested.emit())
	dock.paint_room_btn.pressed.connect(func(): dock.paint_room_requested.emit())
	dock.paint_connector_confirm_btn.pressed.connect(
		func(): dock.paint_connector_confirm_requested.emit()
	)

	var layer_row = HBoxContainer.new()
	var layer_label = Label.new()
	layer_label.text = "Layer"
	layer_row.add_child(layer_label)
	dock.paint_layer_select = OptionButton.new()
	dock.paint_layer_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	layer_row.add_child(dock.paint_layer_select)
	dock.paint_layer_add = Button.new()
	dock.paint_layer_add.text = "+"
	dock.paint_layer_add.custom_minimum_size = Vector2(32, 0)
	layer_row.add_child(dock.paint_layer_add)
	dock.paint_layer_remove = Button.new()
	dock.paint_layer_remove.text = "-"
	dock.paint_layer_remove.custom_minimum_size = Vector2(32, 0)
	layer_row.add_child(dock.paint_layer_remove)
	dock.paint_layer_rename = Button.new()
	dock.paint_layer_rename.text = "R"
	dock.paint_layer_rename.custom_minimum_size = Vector2(32, 0)
	layer_row.add_child(dock.paint_layer_rename)

	dock.layer_y_spin = dock._make_spin(-1000, 1000, 0.5, 0.0)
	dock.height_scale_spin = dock._make_spin(0.1, 100, 0.1, 10.0)

	# --- Heightmap section ---
	var hm_sec = hf_collapsible_section.create("Heightmap", false)
	root_vbox.add_child(hm_sec)
	dock._register_section(hm_sec, "Heightmap")
	var hmc = hm_sec.get_content()

	hmc.add_child(layer_row)
	hmc.add_child(dock._make_label_row("Layer Y", dock.layer_y_spin))
	hmc.add_child(dock._make_label_row("Height Scale", dock.height_scale_spin))

	var hm_row = HBoxContainer.new()
	dock.heightmap_import = Button.new()
	dock.heightmap_import.text = "Import..."
	dock.heightmap_import.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hm_row.add_child(dock.heightmap_import)
	dock.heightmap_generate = Button.new()
	dock.heightmap_generate.text = "Generate Noise"
	dock.heightmap_generate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hm_row.add_child(dock.heightmap_generate)
	hmc.add_child(hm_row)

	dock.noise_seed_spin = dock._make_spin(-2147483648, 2147483647, 1, 0)
	dock.noise_seed_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var seed_box := HBoxContainer.new()
	seed_box.add_theme_constant_override("separation", 4)
	seed_box.add_child(dock.noise_seed_spin)
	var new_seed := HFUIFactoryType.make_flat_icon_button(
		["Reload", "RotateRight"], "New Seed", HFTranslationType.t("New Seed"), dock.editor_base_control, dock
	)
	seed_box.add_child(new_seed)
	hmc.add_child(dock._make_label_row(HFTranslationType.t("Seed"), seed_box))
	new_seed.pressed.connect(
		func(): dock.noise_seed_spin.value = randi_range(-2147483648, 2147483647)
	)
	dock.noise_scale_spin = dock._make_spin(0.001, 1000000.0, 0.0, 100.0)
	dock.noise_scale_spin.allow_greater = true
	dock.noise_scale_spin.allow_lesser = true
	dock.noise_scale_spin.tooltip_text = HFTranslationType.t("Larger values make wider hills.")
	hmc.add_child(dock._make_label_row(HFTranslationType.t("Noise Scale"), dock.noise_scale_spin))
	dock.noise_detail_spin = dock._make_spin(1, 10, 1, 4)
	dock.noise_detail_spin.tooltip_text = HFTranslationType.t(
		"Higher detail adds smaller features."
	)
	hmc.add_child(dock._make_label_row(HFTranslationType.t("Detail"), dock.noise_detail_spin))

	# Convert selection to heightmap
	dock.heightmap_convert_btn = Button.new()
	dock.heightmap_convert_btn.text = "Convert Selection → Heightmap"
	dock.heightmap_convert_btn.tooltip_text = "Convert selected solid brushes into a sculptable heightmap layer\nUses mesh bounds (including displacements). Cut brushes are skipped."
	HFUIFactoryType.wrap_text(dock.heightmap_convert_btn)
	hmc.add_child(dock.heightmap_convert_btn)

	# Sculpt tools
	var sculpt_label = Label.new()
	sculpt_label.text = "Sculpt:"
	hmc.add_child(sculpt_label)
	var sculpt_row = HFUIFactoryType.make_wrap_row()
	dock._sculpt_raise_btn = Button.new()
	dock._sculpt_raise_btn.text = "Raise"
	dock._sculpt_raise_btn.toggle_mode = true
	dock._sculpt_raise_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sculpt_row.add_child(dock._sculpt_raise_btn)
	dock._sculpt_lower_btn = Button.new()
	dock._sculpt_lower_btn.text = "Lower"
	dock._sculpt_lower_btn.toggle_mode = true
	dock._sculpt_lower_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sculpt_row.add_child(dock._sculpt_lower_btn)
	dock._sculpt_smooth_btn = Button.new()
	dock._sculpt_smooth_btn.text = "Smooth"
	dock._sculpt_smooth_btn.toggle_mode = true
	dock._sculpt_smooth_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sculpt_row.add_child(dock._sculpt_smooth_btn)
	dock._sculpt_flatten_btn = Button.new()
	dock._sculpt_flatten_btn.text = "Flatten"
	dock._sculpt_flatten_btn.toggle_mode = true
	dock._sculpt_flatten_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sculpt_row.add_child(dock._sculpt_flatten_btn)
	hmc.add_child(sculpt_row)
	dock._sculpt_strength_spin = dock._make_spin(0.1, 50.0, 0.5, 5.0)
	hmc.add_child(dock._make_label_row("Strength", dock._sculpt_strength_spin))
	dock._sculpt_radius_spin = dock._make_spin(1.0, 32.0, 1.0, 3.0)
	hmc.add_child(dock._make_label_row("Radius", dock._sculpt_radius_spin))
	dock._sculpt_falloff_spin = dock._make_spin(0.0, 1.0, 0.1, 0.5)
	hmc.add_child(dock._make_label_row("Falloff", dock._sculpt_falloff_spin))

	# --- Blend & Terrain section ---
	var blend_sec = hf_collapsible_section.create("Blend & Terrain", false)
	root_vbox.add_child(blend_sec)
	dock._register_section(blend_sec, "Blend & Terrain")
	var bc = blend_sec.get_content()

	dock._terrain_blend_btn = Button.new()
	dock._terrain_blend_btn.text = "Paint Terrain Blend"
	dock._terrain_blend_btn.tooltip_text = "Paint terrain blend weights on the active heightmap layer"
	dock._terrain_blend_btn.toggle_mode = true
	dock._terrain_blend_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bc.add_child(dock._terrain_blend_btn)

	dock.blend_strength_spin = dock._make_spin(0, 1, 0.05, 0.5)
	bc.add_child(dock._make_label_row("Strength", dock.blend_strength_spin))

	dock.blend_slot_select = HFUIFactoryType.fit_option(OptionButton.new())
	bc.add_child(dock._make_label_row("Blend Slot", dock.blend_slot_select))

	var slot_labels = ["Slot A", "Slot B", "Slot C", "Slot D"]
	var slot_buttons: Array[Button] = []
	var slot_scales: Array[Range] = []
	for i in range(4):
		var slot_box := HBoxContainer.new()
		slot_box.add_theme_constant_override("separation", 4)
		var tex_btn := Button.new()
		tex_btn.text = "Texture..."
		tex_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slot_box.add_child(tex_btn)
		# Values a hundredth apart, arrows a tenth. A step of 0.1 from 0.01 held
		# 0.01, 0.11, 1.01 and so on, so the default of 1 showed as 1.01 and a
		# typed 2 set 2.01 (#2030).
		var scale_spin = dock._make_spin(0.01, 100, 0.01, 1.0)
		HFUIFactoryType.set_spin_arrow_step(scale_spin, 0.1)
		scale_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slot_box.add_child(scale_spin)
		bc.add_child(dock._make_label_row(slot_labels[i], slot_box))
		slot_buttons.append(tex_btn)
		slot_scales.append(scale_spin)
	dock.terrain_slot_a_button = slot_buttons[0]
	dock.terrain_slot_b_button = slot_buttons[1]
	dock.terrain_slot_c_button = slot_buttons[2]
	dock.terrain_slot_d_button = slot_buttons[3]
	dock.terrain_slot_a_scale = slot_scales[0]
	dock.terrain_slot_b_scale = slot_scales[1]
	dock.terrain_slot_c_scale = slot_scales[2]
	dock.terrain_slot_d_scale = slot_scales[3]

	# --- Foliage & Scatter section ---
	var foliage_sec = hf_collapsible_section.create("Foliage & Scatter", false)
	root_vbox.add_child(foliage_sec)
	dock._register_section(foliage_sec, "Foliage & Scatter")
	var flc = foliage_sec.get_content()

	dock.scatter_mesh_btn = Button.new()
	dock.scatter_mesh_btn.text = "Pick Mesh..."
	dock.scatter_mesh_btn.tooltip_text = "Select a mesh resource for scattering"
	flc.add_child(dock.scatter_mesh_btn)

	dock.scatter_density_spin = dock._make_spin(0.01, 10.0, 0.1, 0.5)
	flc.add_child(dock._make_label_row("Density", dock.scatter_density_spin))

	dock.scatter_radius_spin = dock._make_spin(0.5, 100.0, 0.5, 5.0)
	flc.add_child(dock._make_label_row("Radius", dock.scatter_radius_spin))

	dock.scatter_min_height_spin = dock._make_spin(-1000, 1000, 1.0, -1000.0)
	flc.add_child(dock._make_label_row("Min Height", dock.scatter_min_height_spin))

	dock.scatter_max_height_spin = dock._make_spin(-1000, 1000, 1.0, 1000.0)
	flc.add_child(dock._make_label_row("Max Height", dock.scatter_max_height_spin))

	dock.scatter_max_slope_spin = dock._make_spin(0, 90, 1.0, 45.0)
	flc.add_child(dock._make_label_row("Max Slope", dock.scatter_max_slope_spin))

	dock.scatter_scale_min_spin = dock._make_spin(0.1, 5.0, 0.05, 0.8)
	dock.scatter_scale_max_spin = dock._make_spin(0.1, 5.0, 0.05, 1.2)
	var scale_box := HBoxContainer.new()
	scale_box.add_theme_constant_override("separation", 4)
	dock.scatter_scale_min_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.scatter_scale_max_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scale_box.add_child(dock.scatter_scale_min_spin)
	scale_box.add_child(dock.scatter_scale_max_spin)
	flc.add_child(dock._make_label_row("Scale", scale_box))

	dock.scatter_align_normal = CheckBox.new()
	dock.scatter_align_normal.tooltip_text = "Rotate instances to match terrain normal"
	flc.add_child(HFUIFactoryType.make_check_row("Align to Surface", dock.scatter_align_normal, dock.editor_base_control))

	dock.scatter_random_rotation = CheckBox.new()
	dock.scatter_random_rotation.button_pressed = true
	flc.add_child(HFUIFactoryType.make_check_row("Random Rotation", dock.scatter_random_rotation, dock.editor_base_control))

	dock.scatter_shape_select = HFUIFactoryType.fit_option(OptionButton.new())
	dock.scatter_shape_select.add_item("Circle", 0)
	dock.scatter_shape_select.add_item("Spline", 1)
	flc.add_child(dock._make_label_row("Shape", dock.scatter_shape_select))

	dock.scatter_spline_width_spin = dock._make_spin(0.5, 50.0, 0.5, 3.0)
	flc.add_child(dock._make_label_row("Spline Width", dock.scatter_spline_width_spin))

	dock.scatter_preview_select = HFUIFactoryType.fit_option(OptionButton.new())
	dock.scatter_preview_select.add_item("Dots", 0)
	dock.scatter_preview_select.add_item("Wireframe", 1)
	dock.scatter_preview_select.add_item("Full", 2)
	dock.scatter_preview_select.select(0)
	flc.add_child(dock._make_label_row("Preview", dock.scatter_preview_select))

	var scatter_btn_row = HBoxContainer.new()
	dock.scatter_preview_btn = Button.new()
	dock.scatter_preview_btn.text = "Preview"
	dock.scatter_preview_btn.tooltip_text = "Show density preview at current selection"
	dock.scatter_preview_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scatter_btn_row.add_child(dock.scatter_preview_btn)
	dock.scatter_commit_btn = Button.new()
	dock.scatter_commit_btn.text = "Scatter"
	dock.scatter_commit_btn.tooltip_text = "Place foliage instances permanently"
	dock.scatter_commit_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scatter_btn_row.add_child(dock.scatter_commit_btn)
	dock.scatter_clear_btn = Button.new()
	dock.scatter_clear_btn.text = "Clear"
	dock.scatter_clear_btn.tooltip_text = "Remove scatter preview"
	dock.scatter_clear_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scatter_btn_row.add_child(dock.scatter_clear_btn)
	flc.add_child(scatter_btn_row)

	# --- Regions section ---
	var region_sec = hf_collapsible_section.create("Regions", false)
	root_vbox.add_child(region_sec)
	dock._register_section(region_sec, "Regions")
	var rc = region_sec.get_content()

	dock.region_enable = CheckBox.new()
	rc.add_child(HFUIFactoryType.make_check_row("Streaming", dock.region_enable, dock.editor_base_control))

	dock.region_size_spin = dock._make_spin(64, 2048, 64, 512)
	rc.add_child(dock._make_label_row("Region Size", dock.region_size_spin))

	dock.region_radius_spin = dock._make_spin(0, 8, 1, 2)
	rc.add_child(dock._make_label_row("Stream Radius", dock.region_radius_spin))

	dock.region_memory_spin = dock._make_spin(32, 4096, 32, 256)
	rc.add_child(dock._make_label_row("Memory (MB)", dock.region_memory_spin))

	dock.region_grid_toggle = CheckBox.new()
	rc.add_child(HFUIFactoryType.make_check_row("Show Region Grid", dock.region_grid_toggle, dock.editor_base_control))

	# --- Materials section ---
	var mat_sec = hf_collapsible_section.create("Materials", true)
	dock._materials_module_section = mat_sec
	root_vbox.add_child(mat_sec)
	dock._register_section(mat_sec, "Materials")
	# The browser takes the height the tab has left, so a tall dock shows more
	# than the four rows of its floor, and the tab has nothing of its own to
	# scroll while Materials is the only section open. The tab's column and the
	# margin around it pass that height down from the tab's scroll.
	mat_sec.set_fills_height(true)
	root_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var column: Control = root_vbox.get_parent() as Control
	if column:
		column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var mc = mat_sec.get_content()

	# Visual material browser (standalone inset scroll + resize handle inside)
	dock.material_browser = HFMaterialBrowser.new()
	dock.material_browser.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.material_browser.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	# How the open level uses each material, counted once per face change (#1725).
	dock.material_browser.use_provider = dock.material_use_counts
	mc.add_child(dock.material_browser)
	# The count the grid shows goes in the header rather than on a row of its own.
	dock.material_browser.status_changed.connect(mat_sec.set_note)

	# Keep the legacy ItemList hidden for backwards compat with sync logic
	dock.materials_list = ItemList.new()
	dock.materials_list.visible = false
	mc.add_child(dock.materials_list)

	var mat_bar := HBoxContainer.new()
	mat_bar.add_theme_constant_override("separation", 2)
	dock.material_add = HFUIFactoryType.make_flat_icon_button(
		["Add"], "Add", "+", dock.editor_base_control, dock
	)
	mat_bar.add_child(dock.material_add)
	dock.material_add_texture_folder = HFUIFactoryType.make_flat_icon_button(
		["Folder", "Load"], "Add Texture Folder", "Dir", dock.editor_base_control, dock
	)
	mat_bar.add_child(dock.material_add_texture_folder)
	dock.material_remove = HFUIFactoryType.make_flat_icon_button(
		["Remove"], "Remove", "-", dock.editor_base_control, dock
	)
	mat_bar.add_child(dock.material_remove)
	mat_bar.add_child(VSeparator.new())
	dock.material_load_prototypes = HFUIFactoryType.make_flat_icon_button(
		["Reload", "RotateRight"], "Refresh Prototypes", "Proto", dock.editor_base_control, dock
	)
	mat_bar.add_child(dock.material_load_prototypes)
	dock.material_remove_unused = HFUIFactoryType.make_flat_icon_button(
		["Clear", "Eraser"], "Remove Unused", "Prune", dock.editor_base_control, dock
	)
	mat_bar.add_child(dock.material_remove_unused)
	dock.material_replace = HFUIFactoryType.make_flat_icon_button(
		["Search", "Find"], "Replace...", "Swap", dock.editor_base_control, dock
	)
	mat_bar.add_child(dock.material_replace)
	dock.material_clear = HFUIFactoryType.make_flat_icon_button(
		["Delete", "Close"], "Clear", "Clr", dock.editor_base_control, dock
	)
	mat_bar.add_child(dock.material_clear)
	var mat_spacer := VSeparator.new()
	mat_bar.add_child(mat_spacer)
	dock.material_save_library = HFUIFactoryType.make_flat_icon_button(
		["Save"], "Save Library", "Save", dock.editor_base_control, dock
	)
	mat_bar.add_child(dock.material_save_library)
	dock.material_load_library = HFUIFactoryType.make_flat_icon_button(
		["Load", "FileList"], "Load Library", "Load", dock.editor_base_control, dock
	)
	mat_bar.add_child(dock.material_load_library)
	if dock.material_browser and dock.material_browser.has_method("attach_footer_controls"):
		dock.material_browser.attach_footer_controls(mat_bar, mat_spacer)
	mc.add_child(mat_bar)

	dock._uv_hint_label = null

	# Keep Face Select Mode CheckBox & Assign button hidden for backend compatibility
	var compat_face_holder := HBoxContainer.new()
	compat_face_holder.visible = false
	hidden_terrain_holder.add_child(compat_face_holder)
	dock.material_assign = Button.new()
	dock.material_assign.text = "Assign to Selected Faces"
	compat_face_holder.add_child(dock.material_assign)
	dock.face_select_mode = CheckBox.new()
	dock.face_select_mode.text = "Face Select Mode"
	compat_face_holder.add_child(dock.face_select_mode)

	# --- Texture & UV section (TrenchBroom-style, placed ABOVE Materials grid) ---
	dock._face_tools_section = hf_collapsible_section.create("Texture & UV", false)
	root_vbox.add_child(dock._face_tools_section)
	root_vbox.move_child(dock._face_tools_section, mat_sec.get_index())
	dock._register_section(dock._face_tools_section, "Face Tools")
	var uc = dock._face_tools_section.get_content()

	# Hidden UV Editor section alias for search compatibility
	var uv_sec = hf_collapsible_section.create("UV Editor", true)
	uv_sec.visible = false
	hidden_terrain_holder.add_child(uv_sec)
	dock._register_section(uv_sec, "UV Editor")

	var uv_split_box := BoxContainer.new()
	uv_split_box.vertical = true
	uv_split_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uv_split_box.add_theme_constant_override("separation", 8)
	uc.add_child(uv_split_box)

	var uv_left_col := VBoxContainer.new()
	uv_left_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uv_left_col.add_theme_constant_override("separation", 3)
	uv_split_box.add_child(uv_left_col)

	var uv_right_col := VBoxContainer.new()
	uv_right_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uv_right_col.add_theme_constant_override("separation", 3)
	uv_split_box.add_child(uv_right_col)

	# 1) Row 1: Smart Snap Row (Checkbox + Preset Fraction + Smart Slider)
	var uv_snap_row := HBoxContainer.new()
	uv_snap_row.add_theme_constant_override("separation", 4)
	dock.uv_snap_check = CheckBox.new()
	dock.uv_snap_check.button_pressed = true
	dock.uv_snap_check.text = HFTranslationType.t("Snap")
	dock.uv_snap_check.tooltip_text = HFTranslationType.t("UV Snap")
	uv_snap_row.add_child(dock.uv_snap_check)
	dock.uv_snap_preset_opt = HFUIFactoryType.fit_option(OptionButton.new())
	for i in UVEditor.SNAP_PRESET_LABELS.size():
		dock.uv_snap_preset_opt.add_item(UVEditor.SNAP_PRESET_LABELS[i], i)
	dock.uv_snap_preset_opt.select(UVEditor.SNAP_PRESETS.find(UVEditor.DEFAULT_SNAP_STEP))
	dock.uv_snap_preset_opt.tooltip_text = HFTranslationType.t("UV Snap base step (updates slider range)")
	uv_snap_row.add_child(dock.uv_snap_preset_opt)
	dock.uv_snap_step_spin = dock._make_spin(0.03125, 0.5, 0.03125, UVEditor.DEFAULT_SNAP_STEP)
	dock.uv_snap_step_spin.allow_greater = true
	dock.uv_snap_step_spin.allow_lesser = true
	HFUIFactoryType.set_spin_arrow_step(dock.uv_snap_step_spin, 0.03125)
	dock.uv_snap_step_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uv_snap_row.add_child(dock.uv_snap_step_spin)
	uv_left_col.add_child(uv_snap_row)

	# 2) Row 2: Scheme A Segmented Mode Strip + Independent Reset UV & Clear
	var uv_mode_row := HBoxContainer.new()
	uv_mode_row.add_theme_constant_override("separation", 4)

	var mode_tray := PanelContainer.new()
	var tray_sb := StyleBoxFlat.new()
	var is_light_ui := HFEditorThemeType.is_light_editor(dock.editor_base_control, uc)
	tray_sb.bg_color = Color(0.937, 0.937, 0.937) if is_light_ui else Color(0.16, 0.17, 0.19)
	tray_sb.border_color = Color(0.886, 0.886, 0.886) if is_light_ui else Color(0.24, 0.26, 0.30)
	tray_sb.set_border_width_all(1)
	tray_sb.set_corner_radius_all(5)
	tray_sb.content_margin_left = 2
	tray_sb.content_margin_right = 2
	tray_sb.content_margin_top = 2
	tray_sb.content_margin_bottom = 2
	mode_tray.add_theme_stylebox_override("panel", tray_sb)

	var mode_strip := HBoxContainer.new()
	mode_strip.add_theme_constant_override("separation", 2)
	mode_tray.add_child(mode_strip)

	dock.uv_texture_lock_btn = _make_svg_btn(
		'<rect x="4" y="7.5" width="8" height="6.5" rx="1.2" fill="none" stroke="#ffffff" stroke-width="1.4"/><path d="M5.5 7.5V5.2a2.5 2.5 0 015 0v2.3" fill="none" stroke="#ffffff" stroke-width="1.4"/>',
		"Texture Lock (keep UV aligned when moving/resizing brushes)",
		true,
		dock.editor_base_control
	)
	mode_strip.add_child(dock.uv_texture_lock_btn)
	dock.uv_free_corner_btn = _make_svg_btn(
		'<polygon points="3,4 13,2.5 11.5,13 4.5,12" fill="none" stroke="#ffffff" stroke-width="1.3"/><circle cx="3" cy="4" r="1.4" fill="#ffffff"/><circle cx="13" cy="2.5" r="1.4" fill="#ffffff"/>',
		"Free Corner Mode (Trapezoid UV)",
		true,
		dock.editor_base_control
	)
	mode_strip.add_child(dock.uv_free_corner_btn)
	dock.face_select_xray = _make_svg_btn(
		'<rect x="3" y="3" width="10" height="10" rx="1" fill="none" stroke="#ffffff" stroke-width="1.4" stroke-dasharray="2 1.5"/><circle cx="8" cy="8" r="2" fill="none" stroke="#ffffff" stroke-width="1.4"/>',
		"X-ray ({toggle_face_xray}): Box takes covered and back faces",
		true,
		dock.editor_base_control
	)
	mode_strip.add_child(dock.face_select_xray)
	dock.uv_texture_gizmo_check = _make_svg_btn(
		'<path d="M8 2v12M2 8h12M6 4l2-2 2 2M6 12l2 2 2-2M4 6L2 8l2 2M12 6l2 2-2 2" fill="none" stroke="#ffffff" stroke-width="1.4"/>',
		"Texture Gizmo (drag UV directly in 3D viewport)",
		true,
		dock.editor_base_control
	)
	mode_strip.add_child(dock.uv_texture_gizmo_check)
	uv_mode_row.add_child(mode_tray)

	var mode_spacer := Control.new()
	mode_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uv_mode_row.add_child(mode_spacer)

	dock.uv_reset = _make_svg_btn(
		'<path d="M3 8a5 5 0 101.6-3.6L3 6" fill="none" stroke="#ffffff" stroke-width="1.5"/><path d="M3 2.5V6h3.5" fill="none" stroke="#ffffff" stroke-width="1.5"/><circle cx="8" cy="8" r="1.2" fill="#ffffff"/>',
		"Reset Projected UVs",
		false,
		dock.editor_base_control
	)
	dock.uv_reset.text = HFTranslationType.t("Reset UV")
	dock.uv_reset.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	dock.uv_reset.add_theme_constant_override("h_separation", 4)
	dock.uv_reset.custom_minimum_size = Vector2(0, 24)
	uv_mode_row.add_child(dock.uv_reset)

	dock.face_clear = _make_svg_btn(
		'<path d="M4 4l8 8M12 4l-8 8" fill="none" stroke="#ffffff" stroke-width="1.5"/>',
		"Clear Face Selection",
		false,
		dock.editor_base_control
	)
	uv_mode_row.add_child(dock.face_clear)
	uv_left_col.add_child(uv_mode_row)

	# 3) TOP: Strict 1:1 Clipped Square + Floating Zoom/Fit Pill + Safe Height Clamp
	var uv_editor_scene = dock.UVEditorScene
	var uv_instance = uv_editor_scene.instantiate()
	var uv_max_h := 248
	if dock.get("user_prefs") and dock.user_prefs and dock.user_prefs.has_method("get_uv_canvas_height"):
		uv_max_h = dock.user_prefs.get_uv_canvas_height()
	uv_instance.custom_minimum_size = Vector2(uv_max_h, uv_max_h)
	uv_instance.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	uv_instance.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dock.uv_editor = uv_instance as UVEditor

	var uv_canvas_overlay_wrap := Control.new()
	uv_canvas_overlay_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uv_canvas_overlay_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	var uv_center := CenterContainer.new()
	uv_center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uv_center.add_child(uv_instance)
	uv_canvas_overlay_wrap.add_child(uv_center)
	uv_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	uv_center.minimum_size_changed.connect(func():
		uv_canvas_overlay_wrap.custom_minimum_size = uv_center.get_combined_minimum_size()
	)
	uv_canvas_overlay_wrap.custom_minimum_size = Vector2(uv_max_h, uv_max_h)

	var zoom_pill := PanelContainer.new()
	var zp_sb := StyleBoxFlat.new()
	zp_sb.bg_color = Color(0.08, 0.09, 0.11, 0.78)
	zp_sb.border_color = Color(1.0, 1.0, 1.0, 0.16)
	zp_sb.set_border_width_all(1)
	zp_sb.set_corner_radius_all(5)
	zp_sb.content_margin_left = 4
	zp_sb.content_margin_right = 4
	zp_sb.content_margin_top = 2
	zp_sb.content_margin_bottom = 2
	zoom_pill.add_theme_stylebox_override("panel", zp_sb)
	zoom_pill.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	zoom_pill.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	zoom_pill.grow_vertical = Control.GROW_DIRECTION_BEGIN
	zoom_pill.offset_right = -6
	zoom_pill.offset_bottom = -6

	var zp_row := HBoxContainer.new()
	zp_row.add_theme_constant_override("separation", 2)
	zoom_pill.add_child(zp_row)
	var zoom_out_btn := Button.new()
	zoom_out_btn.flat = true
	zoom_out_btn.text = "-"
	zoom_out_btn.custom_minimum_size = Vector2(20, 20)
	zoom_out_btn.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	zoom_out_btn.tooltip_text = HFTranslationType.t("Zoom Out")
	zoom_out_btn.pressed.connect(func():
		if dock.uv_editor:
			dock.uv_editor.step_view_zoom(1.0 / 1.15)
	)
	zp_row.add_child(zoom_out_btn)

	var zoom_pct_btn := Button.new()
	zoom_pct_btn.flat = true
	zoom_pct_btn.text = "100%"
	zoom_pct_btn.custom_minimum_size = Vector2(38, 20)
	zoom_pct_btn.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	zoom_pct_btn.tooltip_text = HFTranslationType.t("Fit UV view to face bounds (100%)")
	zoom_pct_btn.pressed.connect(func():
		if dock.uv_editor:
			dock.uv_editor.fit_view_to_face()
	)
	zp_row.add_child(zoom_pct_btn)

	var zoom_in_btn := Button.new()
	zoom_in_btn.flat = true
	zoom_in_btn.text = "+"
	zoom_in_btn.custom_minimum_size = Vector2(20, 20)
	zoom_in_btn.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0))
	zoom_in_btn.tooltip_text = HFTranslationType.t("Zoom In")
	zoom_in_btn.pressed.connect(func():
		if dock.uv_editor:
			dock.uv_editor.step_view_zoom(1.15)
	)
	zp_row.add_child(zoom_in_btn)

	if dock.uv_editor:
		dock.uv_editor.view_zoom_changed.connect(func(z: float):
			if is_instance_valid(zoom_pct_btn):
				zoom_pct_btn.text = "%d%%" % int(roundf(z * 100.0))
		)
		zoom_pct_btn.text = "%d%%" % int(roundf(dock.uv_editor.get_view_zoom() * 100.0))
	uv_canvas_overlay_wrap.add_child(zoom_pill)

	var uv_frame := HFUIFactoryType.make_inset_panel(uv_canvas_overlay_wrap, dock.editor_base_control, 2)
	uv_left_col.add_child(uv_frame)

	var uv_safe_max_cb := func() -> float:
		var node: Node = uv_frame
		while node != null:
			if node is ScrollContainer:
				var sh := (node as ScrollContainer).size.y
				if sh > 180.0:
					return clampf(sh - 135.0, 180.0, 420.0)
			node = node.get_parent()
		return 420.0

	var uv_user_cap := [float(uv_max_h)]
	var uv_sync_square := func():
		if not is_instance_valid(uv_frame) or not is_instance_valid(uv_instance):
			return
		var avail_w := uv_frame.size.x - 10.0
		if avail_w > 40.0:
			var safe_h := float(uv_safe_max_cb.call())
			var max_cap := 204.0 if not uv_split_box.vertical else minf(float(uv_user_cap[0]), safe_h)
			var side := clampf(minf(avail_w, max_cap), 148.0, safe_h)
			if not is_equal_approx(uv_instance.custom_minimum_size.x, side) or not is_equal_approx(uv_instance.custom_minimum_size.y, side):
				uv_instance.custom_minimum_size = Vector2(side, side)
			uv_canvas_overlay_wrap.custom_minimum_size = Vector2(side, side)
	uv_frame.resized.connect(uv_sync_square)
	uv_frame.call_deferred("emit_signal", "resized")
	uv_instance.set_meta("hf_live_resize_cb", func(h: int):
		uv_user_cap[0] = float(h)
		uv_sync_square.call()
	)

	var uv_grip := HFUIFactoryType.make_vertical_resize_handle(
		uv_instance, 160.0, 420.0,
		func(new_h: int):
			uv_user_cap[0] = float(new_h)
			uv_sync_square.call()
			if dock.get("user_prefs") and dock.user_prefs and dock.user_prefs.has_method("set_uv_canvas_height"):
				dock.user_prefs.set_uv_canvas_height(new_h),
		dock.editor_base_control,
		uv_safe_max_cb
	)
	uv_left_col.add_child(uv_grip)

	var uv_sync_orientation := func():
		if not is_instance_valid(uc) or not is_instance_valid(uv_split_box):
			return
		var want_horiz: bool = (uc as Control).size.x >= 560.0
		if uv_split_box.vertical != (not want_horiz):
			uv_split_box.vertical = not want_horiz
		if want_horiz:
			uv_left_col.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			uv_left_col.custom_minimum_size.x = 248.0
			uv_grip.visible = false
		else:
			uv_left_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			uv_left_col.custom_minimum_size.x = 0.0
			uv_grip.visible = true
		uv_sync_square.call()
	uc.resized.connect(uv_sync_orientation)
	uc.call_deferred("emit_signal", "resized")

	# 3.5) UV Transform Header + Minimum Step Selector
	var uv_xform_hdr := HBoxContainer.new()
	uv_xform_hdr.add_theme_constant_override("separation", 4)
	var uv_xform_lbl := Label.new()
	uv_xform_lbl.text = HFTranslationType.t("UV Transform")
	uv_xform_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	uv_xform_hdr.add_child(uv_xform_lbl)
	var step_lbl := Label.new()
	step_lbl.text = HFTranslationType.t("Step")
	uv_xform_hdr.add_child(step_lbl)
	var uv_step_opt := HFUIFactoryType.fit_option(OptionButton.new())
	var uv_step_vals := [0.01, 0.05, 0.1, 0.25]
	for sv in uv_step_vals:
		uv_step_opt.add_item(str(sv))
	uv_step_opt.select(1)  # 0.05 default
	uv_step_opt.tooltip_text = HFTranslationType.t("Minimum drag step for UV Scale & Offset sliders")
	uv_xform_hdr.add_child(uv_step_opt)
	uv_right_col.add_child(uv_xform_hdr)

	# 4) UV Scale row (u + link + v + /2 + x2)
	var sc_box := HBoxContainer.new()
	sc_box.add_theme_constant_override("separation", 3)
	dock.uv_scale_x = HFUIFactoryType.make_editor_spin(
		0.05, 16.0, 0.05, 1.0,
		"", "u", HFUIFactoryType.axis_color("x", dock.editor_base_control)
	)
	dock.uv_scale_x.allow_greater = true
	dock.uv_scale_x.allow_lesser = true
	dock.uv_scale_x.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.uv_scale_x.tooltip_text = HFTranslationType.t("UV scale X")
	sc_box.add_child(dock.uv_scale_x)
	dock.uv_scale_link = HFUIFactoryType.make_flat_icon_button(
		["Link", "Lock", "Instance"], "Lock U/V scale ratio", "L", dock.editor_base_control, dock, true
	)
	dock.uv_scale_link.flat = true
	sc_box.add_child(dock.uv_scale_link)
	dock.uv_scale_y = HFUIFactoryType.make_editor_spin(
		0.05, 16.0, 0.05, 1.0,
		"", "v", HFUIFactoryType.axis_color("y", dock.editor_base_control)
	)
	dock.uv_scale_y.allow_greater = true
	dock.uv_scale_y.allow_lesser = true
	dock.uv_scale_y.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.uv_scale_y.tooltip_text = HFTranslationType.t("UV scale Y")
	sc_box.add_child(dock.uv_scale_y)
	dock.uv_scale_down_btn = Button.new()
	dock.uv_scale_down_btn.flat = true
	dock.uv_scale_down_btn.focus_mode = Control.FOCUS_NONE
	dock.uv_scale_down_btn.text = "/2"
	dock.uv_scale_down_btn.custom_minimum_size = Vector2(26, 22)
	dock.uv_scale_down_btn.tooltip_text = HFTranslationType.t("Halve UV scale")
	sc_box.add_child(dock.uv_scale_down_btn)
	dock.uv_scale_up_btn = Button.new()
	dock.uv_scale_up_btn.flat = true
	dock.uv_scale_up_btn.focus_mode = Control.FOCUS_NONE
	dock.uv_scale_up_btn.text = "x2"
	dock.uv_scale_up_btn.custom_minimum_size = Vector2(26, 22)
	dock.uv_scale_up_btn.tooltip_text = HFTranslationType.t("Double UV scale")
	sc_box.add_child(dock.uv_scale_up_btn)
	uv_right_col.add_child(dock._make_label_row("Scale", sc_box))

	# 5) UV Offset row (u + v + Flip U + Flip V icons)
	var off_box := HBoxContainer.new()
	off_box.add_theme_constant_override("separation", 3)
	dock.uv_offset_x = HFUIFactoryType.make_editor_spin(
		-4.0, 4.0, 0.05, 0.0,
		"", "u", HFUIFactoryType.axis_color("x", dock.editor_base_control)
	)
	dock.uv_offset_x.allow_greater = true
	dock.uv_offset_x.allow_lesser = true
	dock.uv_offset_x.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.uv_offset_x.tooltip_text = HFTranslationType.t("UV offset X")
	off_box.add_child(dock.uv_offset_x)
	dock.uv_offset_y = HFUIFactoryType.make_editor_spin(
		-4.0, 4.0, 0.05, 0.0,
		"", "v", HFUIFactoryType.axis_color("y", dock.editor_base_control)
	)
	dock.uv_offset_y.allow_greater = true
	dock.uv_offset_y.allow_lesser = true
	dock.uv_offset_y.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.uv_offset_y.tooltip_text = HFTranslationType.t("UV offset Y")
	off_box.add_child(dock.uv_offset_y)

	uv_step_opt.item_selected.connect(func(idx: int):
		if idx >= 0 and idx < uv_step_vals.size():
			var s := float(uv_step_vals[idx])
			for sp in [dock.uv_scale_x, dock.uv_scale_y, dock.uv_offset_x, dock.uv_offset_y]:
				if sp:
					sp.step = s
	)
	dock.uv_flip_u_btn = _make_svg_btn(
		'<path d="M8 2v12" stroke="#ffffff" stroke-width="1.4"/><polygon points="2,11 6,8 2,5" fill="#ffffff"/><polygon points="14,11 10,8 14,5" fill="none" stroke="#ffffff" stroke-width="1.3"/>',
		"Flip U"
	)
	off_box.add_child(dock.uv_flip_u_btn)
	dock.uv_flip_v_btn = _make_svg_btn(
		'<path d="M2 8h12" stroke="#ffffff" stroke-width="1.4"/><polygon points="5,2 8,6 11,2" fill="#ffffff"/><polygon points="5,14 8,10 11,14" fill="none" stroke="#ffffff" stroke-width="1.3"/>',
		"Flip V"
	)
	off_box.add_child(dock.uv_flip_v_btn)
	uv_right_col.add_child(dock._make_label_row("Offset", off_box))

	# 6) Rotate row (spin + Rotate -90 + Rotate +90, clean without duplicate reset)
	var rot_box := HBoxContainer.new()
	rot_box.add_theme_constant_override("separation", 3)
	dock.uv_rotation_spin = dock._make_spin(-360.0, 360.0, 5.0, 0.0)
	dock.uv_rotation_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.uv_rotation_spin.tooltip_text = HFTranslationType.t("UV rotation in degrees")
	dock.uv_rotation_spin.suffix = "\u00b0"
	rot_box.add_child(dock.uv_rotation_spin)
	var rot_ccw_btn := _make_svg_btn(
		'<path d="M4.5 6.5A4.5 4.5 0 1111 12" fill="none" stroke="#ffffff" stroke-width="1.5"/><path d="M4.5 3v3.5H8" fill="none" stroke="#ffffff" stroke-width="1.5"/>',
		"Rotate -90"
	)
	rot_ccw_btn.pressed.connect(func():
		if dock.uv_rotation_spin:
			dock.uv_rotation_spin.value = dock.uv_rotation_spin.value - 90.0
	)
	rot_box.add_child(rot_ccw_btn)
	dock.uv_rotate_90_btn = _make_svg_btn(
		'<path d="M11.5 6.5A4.5 4.5 0 105 12" fill="none" stroke="#ffffff" stroke-width="1.5"/><path d="M11.5 3v3.5H8" fill="none" stroke="#ffffff" stroke-width="1.5"/>',
		"Rotate +90"
	)
	rot_box.add_child(dock.uv_rotate_90_btn)
	uv_right_col.add_child(dock._make_label_row("Rotate", rot_box))

	# 7) Single-row 8-icon Justify strip inside subtle tray
	var justify_tray := PanelContainer.new()
	justify_tray.add_theme_stylebox_override("panel", tray_sb)
	var justify_row := HBoxContainer.new()
	justify_row.add_theme_constant_override("separation", 2)
	justify_tray.add_child(justify_row)
	dock.justify_fit_btn = _make_svg_btn('<rect x="2.5" y="2.5" width="11" height="11" rx="1" fill="none" stroke="#ffffff" stroke-width="1.4"/><path d="M4.5 8h7M8 4.5v7" stroke="#ffffff" stroke-width="1.4"/>', "Fit")
	dock.justify_fit_u_btn = _make_svg_btn('<path d="M2.5 3v10M13.5 3v10M4.5 8h7" fill="none" stroke="#ffffff" stroke-width="1.4"/>', "Fit U")
	dock.justify_fit_v_btn = _make_svg_btn('<path d="M3 2.5h10M3 13.5h10M8 4.5v7" fill="none" stroke="#ffffff" stroke-width="1.4"/>', "Fit V")
	dock.justify_left_btn = _make_svg_btn('<path d="M2.5 2.5v11" stroke="#ffffff" stroke-width="1.5"/><rect x="5" y="5" width="8" height="6" fill="#ffffff" fill-opacity="0.65"/>', "Left")
	dock.justify_center_btn = _make_svg_btn('<path d="M8 2v12M2 8h12" stroke="#ffffff" stroke-width="1.4"/><rect x="5" y="5" width="6" height="6" fill="#ffffff" fill-opacity="0.65"/>', "Center")
	dock.justify_right_btn = _make_svg_btn('<path d="M13.5 2.5v11" stroke="#ffffff" stroke-width="1.5"/><rect x="3" y="5" width="8" height="6" fill="#ffffff" fill-opacity="0.65"/>', "Right")
	dock.justify_top_btn = _make_svg_btn('<path d="M2.5 2.5h11" stroke="#ffffff" stroke-width="1.5"/><rect x="5" y="5" width="6" height="8" fill="#ffffff" fill-opacity="0.65"/>', "Top")
	dock.justify_bottom_btn = _make_svg_btn('<path d="M2.5 13.5h11" stroke="#ffffff" stroke-width="1.5"/><rect x="5" y="3" width="6" height="8" fill="#ffffff" fill-opacity="0.65"/>', "Bottom")
	for jb in [dock.justify_fit_btn, dock.justify_fit_u_btn, dock.justify_fit_v_btn, dock.justify_left_btn, dock.justify_center_btn, dock.justify_right_btn, dock.justify_top_btn, dock.justify_bottom_btn]:
		jb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		justify_row.add_child(jb)
	uv_right_col.add_child(justify_tray)

	# 7) Treat as One + 5 Compact Align / Wrap / Picked Look Icons
	var align_icon_row := HBoxContainer.new()
	align_icon_row.add_theme_constant_override("separation", 2)
	dock.justify_treat_as_one = CheckBox.new()
	dock.justify_treat_as_one.text = HFTranslationType.t("Treat as One")
	dock.justify_treat_as_one.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.justify_treat_as_one.tooltip_text = "Align selected faces as a single unified surface"
	align_icon_row.add_child(dock.justify_treat_as_one)

	dock.uv_align_world_btn = _make_svg_btn('<circle cx="8" cy="8" r="5.5" fill="none" stroke="#ffffff" stroke-width="1.4"/><path d="M2.5 8h11M8 2.5a8 8 0 010 11M8 2.5a8 8 0 000 11" fill="none" stroke="#ffffff" stroke-width="1.3"/>', "Align to World")
	dock.uv_align_face_btn = _make_svg_btn('<polygon points="8,2.5 13.5,6 13.5,13 2.5,13 2.5,6" fill="none" stroke="#ffffff" stroke-width="1.4"/>', "Align to Face")
	dock.uv_align_edge_btn = _make_svg_btn('<path d="M3 12L13 4" stroke="#ffffff" stroke-width="1.5"/><circle cx="3" cy="12" r="1.5" fill="#ffffff"/><circle cx="13" cy="4" r="1.5" fill="#ffffff"/>', "Align to Edge")
	dock.uv_wrap_btn = _make_svg_btn('<path d="M3 4h6v8h4M11 10l2 2-2 2" fill="none" stroke="#ffffff" stroke-width="1.4"/>', "Wrap")
	dock.uv_apply_look_btn = _make_svg_btn('<path d="M10.5 2.5l3 3-7 7H3.5v-3l7-7z" fill="none" stroke="#ffffff" stroke-width="1.4"/>', "Apply Picked Look")
	for ab in [dock.uv_align_world_btn, dock.uv_align_face_btn, dock.uv_align_edge_btn, dock.uv_wrap_btn, dock.uv_apply_look_btn]:
		align_icon_row.add_child(ab)
	uv_right_col.add_child(align_icon_row)

	# 8) Low-frequency Advanced Projection / Repeats / Trim / Smoothing (collapsed)
	var adv_uv_sec = hf_collapsible_section.create("Projection / Repeats / Trim / Smoothing", false)
	adv_uv_sec.set_sub_section(true)
	uv_right_col.add_child(adv_uv_sec)
	var auc: VBoxContainer = adv_uv_sec.get_content()

	var proj_box := HBoxContainer.new()
	proj_box.add_theme_constant_override("separation", 4)
	dock.uv_projection_opt = HFUIFactoryType.fit_option(OptionButton.new())
	dock.uv_projection_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.uv_projection_opt.add_item("Planar X", 0)
	dock.uv_projection_opt.add_item("Planar Y", 1)
	dock.uv_projection_opt.add_item("Planar Z", 2)
	dock.uv_projection_opt.add_item("Box UV", 3)
	dock.uv_projection_opt.add_item("Cylindrical", 4)
	dock.uv_projection_opt.add_item("Face", 5)
	dock.uv_projection_opt.selected = 3
	proj_box.add_child(dock.uv_projection_opt)
	dock.uv_reproject_btn = HFUIFactoryType.make_flat_icon_button(
		["Reload", "Grid"], "Re-project UVs", "Proj", dock.editor_base_control, dock
	)
	proj_box.add_child(dock.uv_reproject_btn)
	auc.add_child(dock._make_label_row("Projection", proj_box))

	dock.uv_smoothing_spin = dock._make_spin(0.0, FaceData.MAX_SMOOTHING_GROUP, 1.0, 0.0)
	dock.uv_smoothing_spin.tooltip_text = "Smoothing group of the selected faces"
	auc.add_child(dock._make_label_row("Smoothing", dock.uv_smoothing_spin))

	var rep_box := HBoxContainer.new()
	rep_box.add_theme_constant_override("separation", 4)
	dock.fit_repeats_u = HFUIFactoryType.make_editor_spin(
		0, 64, 1, 3, "", "u", HFUIFactoryType.axis_color("x", dock.editor_base_control)
	)
	dock.fit_repeats_u.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rep_box.add_child(dock.fit_repeats_u)
	dock.fit_repeats_v = HFUIFactoryType.make_editor_spin(
		0, 64, 1, 0, "", "v", HFUIFactoryType.axis_color("y", dock.editor_base_control)
	)
	dock.fit_repeats_v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rep_box.add_child(dock.fit_repeats_v)
	var repeats_btn := Button.new()
	repeats_btn.name = "FitRepeats"
	repeats_btn.text = "Fit"
	repeats_btn.pressed.connect(dock._on_fit_repeats)
	rep_box.add_child(repeats_btn)
	auc.add_child(dock._make_label_row("Repeats", rep_box))

	var strip_box := HBoxContainer.new()
	strip_box.add_theme_constant_override("separation", 4)
	dock.fit_strip_index = dock._make_spin(1, 4, 1, 1)
	dock.fit_strip_index.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip_box.add_child(dock.fit_strip_index)
	dock.fit_strip_count = dock._make_spin(1, 64, 1, 4)
	dock.fit_strip_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.fit_strip_count.value_changed.connect(dock._on_fit_strip_count_changed)
	strip_box.add_child(dock.fit_strip_count)
	var strip_btn := Button.new()
	strip_btn.name = "FitStrip"
	strip_btn.text = "Fit"
	strip_btn.pressed.connect(dock._on_fit_strip)
	strip_box.add_child(strip_btn)
	auc.add_child(dock._make_label_row("Strip", strip_box))

	var surface_row := HBoxContainer.new()
	surface_row.add_theme_constant_override("separation", 3)
	dock.uv_link_btn = Button.new()
	dock.uv_link_btn.text = "Link"
	dock.uv_link_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	surface_row.add_child(dock.uv_link_btn)
	dock.uv_unlink_btn = Button.new()
	dock.uv_unlink_btn.text = "Unlink"
	dock.uv_unlink_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	surface_row.add_child(dock.uv_unlink_btn)
	dock.uv_select_group_btn = Button.new()
	dock.uv_select_group_btn.text = "Select Group"
	dock.uv_select_group_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	surface_row.add_child(dock.uv_select_group_btn)
	auc.add_child(surface_row)

	# --- Surface Paint section ---
	var sp_sec = hf_collapsible_section.create("Surface Paint", false)
	root_vbox.add_child(sp_sec)
	dock._register_section(sp_sec, "Surface Paint")
	var sc = sp_sec.get_content()

	dock.paint_target_select = HFUIFactoryType.fit_option(OptionButton.new())
	sc.add_child(dock._make_label_row("Target", dock.paint_target_select))

	dock.surface_paint_radius = dock._make_spin(0.01, 0.5, 0.01, 0.1)
	sc.add_child(dock._make_label_row("Radius (UV)", dock.surface_paint_radius))

	dock.surface_paint_strength = dock._make_spin(0.0, 1.0, 0.05, 1.0)
	sc.add_child(dock._make_label_row("Strength", dock.surface_paint_strength))

	var sp_layer_ctrl := HBoxContainer.new()
	sp_layer_ctrl.add_theme_constant_override("separation", 3)
	dock.surface_paint_layer_select = HFUIFactoryType.fit_option(OptionButton.new())
	dock.surface_paint_layer_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp_layer_ctrl.add_child(dock.surface_paint_layer_select)
	dock.surface_paint_layer_add = HFUIFactoryType.make_flat_icon_button(
		["Add"], "Add", "+", dock.editor_base_control, dock
	)
	sp_layer_ctrl.add_child(dock.surface_paint_layer_add)
	dock.surface_paint_layer_remove = HFUIFactoryType.make_flat_icon_button(
		["Remove"], "Remove", "-", dock.editor_base_control, dock
	)
	sp_layer_ctrl.add_child(dock.surface_paint_layer_remove)
	sc.add_child(dock._make_label_row("Layer", sp_layer_ctrl))

	dock.surface_paint_texture = Button.new()
	dock.surface_paint_texture.text = "Pick Layer Texture"
	dock.surface_paint_texture.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(dock.surface_paint_texture)

	# Keep high-frequency material & face tools at top; place collapsed Terrain & Scatter below.
	for terrain_sec in [hm_sec, blend_sec, foliage_sec, region_sec]:
		root_vbox.move_child(terrain_sec, root_vbox.get_child_count() - 1)


func connect_signals() -> void:
	if dock.heightmap_convert_btn:
		dock.heightmap_convert_btn.pressed.connect(dock._on_heightmap_convert)
	if dock.paint_layer_select:
		dock.paint_layer_select.item_selected.connect(dock._on_paint_layer_selected)
	if dock.paint_layer_add:
		dock.paint_layer_add.pressed.connect(dock._on_paint_layer_add)
	if dock.paint_layer_remove:
		dock.paint_layer_remove.pressed.connect(dock._on_paint_layer_remove)
	if dock.paint_layer_rename:
		dock.paint_layer_rename.pressed.connect(dock._on_paint_layer_rename)
	if dock.heightmap_import:
		dock.heightmap_import.pressed.connect(dock._on_heightmap_import)
	if dock.heightmap_generate:
		dock.heightmap_generate.pressed.connect(dock._on_heightmap_generate)
	if dock.height_scale_spin:
		dock.height_scale_spin.value_changed.connect(dock._on_height_scale_changed)
	if dock._sculpt_raise_btn:
		dock._sculpt_raise_btn.toggled.connect(
			dock._on_sculpt_tool_toggled.bind(HFStroke.Tool.SCULPT_RAISE)
		)
	if dock._sculpt_lower_btn:
		dock._sculpt_lower_btn.toggled.connect(
			dock._on_sculpt_tool_toggled.bind(HFStroke.Tool.SCULPT_LOWER)
		)
	if dock._sculpt_smooth_btn:
		dock._sculpt_smooth_btn.toggled.connect(
			dock._on_sculpt_tool_toggled.bind(HFStroke.Tool.SCULPT_SMOOTH)
		)
	if dock._sculpt_flatten_btn:
		dock._sculpt_flatten_btn.toggled.connect(
			dock._on_sculpt_tool_toggled.bind(HFStroke.Tool.SCULPT_FLATTEN)
		)
	if dock._sculpt_strength_spin:
		dock._sculpt_strength_spin.value_changed.connect(dock._on_sculpt_strength_changed)
	if dock._sculpt_radius_spin:
		dock._sculpt_radius_spin.value_changed.connect(dock._on_sculpt_radius_changed)
	if dock._sculpt_falloff_spin:
		dock._sculpt_falloff_spin.value_changed.connect(dock._on_sculpt_falloff_changed)
	if dock.layer_y_spin:
		dock.layer_y_spin.value_changed.connect(dock._on_layer_y_changed)
	if dock.blend_strength_spin:
		dock.blend_strength_spin.value_changed.connect(dock._on_blend_strength_changed)
	if dock.region_enable:
		dock.region_enable.toggled.connect(dock._on_region_enable_toggled)
	if dock.region_size_spin:
		dock.region_size_spin.value_changed.connect(dock._on_region_size_changed)
	if dock.region_radius_spin:
		dock.region_radius_spin.value_changed.connect(dock._on_region_radius_changed)
	if dock.region_memory_spin:
		dock.region_memory_spin.value_changed.connect(dock._on_region_memory_changed)
	if dock.region_grid_toggle:
		dock.region_grid_toggle.toggled.connect(dock._on_region_grid_toggled)
	if dock.blend_slot_select:
		dock.blend_slot_select.item_selected.connect(dock._on_blend_slot_selected)
	for i in range(dock.terrain_slot_buttons.size()):
		var button = dock.terrain_slot_buttons[i]
		if button:
			button.pressed.connect(dock._on_terrain_slot_pressed.bind(i))
	for i in range(dock.terrain_slot_scales.size()):
		var spin = dock.terrain_slot_scales[i]
		if spin:
			spin.value_changed.connect(dock._on_terrain_slot_scale_changed.bind(i))
	if dock.heightmap_import_dialog:
		dock.heightmap_import_dialog.file_selected.connect(dock._on_heightmap_import_selected)
	if dock.terrain_slot_texture_dialog:
		dock.terrain_slot_texture_dialog.file_selected.connect(
			dock._on_terrain_slot_texture_selected
		)
	if dock.material_browser:
		dock.material_browser.material_selected.connect(dock._on_browser_material_selected)
		dock.material_browser.material_double_clicked.connect(
			dock._on_browser_material_double_clicked
		)
		dock.material_browser.material_context_menu.connect(dock._on_browser_context_menu)
		dock.material_browser.material_add_requested.connect(
			dock._on_browser_material_add_requested
		)
		dock.material_browser.ensure_slot_callback = dock._ensure_material_palette_slot
		dock.material_browser.files_dropped.connect(dock._on_material_files_dropped)
		dock.material_browser.material_hovered.connect(dock._on_browser_material_hovered)
		dock.material_browser.material_hover_ended.connect(dock._on_browser_material_hover_ended)
		dock.material_browser.hidden_swatch_applied.connect(dock._on_hidden_swatch_applied)
	if dock.materials_list:
		dock.materials_list.item_selected.connect(dock._on_material_selected)
	if dock.material_add:
		dock.material_add.pressed.connect(dock._on_material_add)
	if dock.material_add_texture_folder:
		dock.material_add_texture_folder.pressed.connect(dock._on_material_add_texture_folder)
	if dock.material_remove:
		dock.material_remove.pressed.connect(dock._on_material_remove)
	if dock.material_load_prototypes:
		dock.material_load_prototypes.pressed.connect(dock._on_material_load_prototypes)
	if dock.material_remove_unused:
		dock.material_remove_unused.pressed.connect(dock._on_material_remove_unused)
	if dock.material_replace:
		dock.material_replace.pressed.connect(dock.open_replace_material.bind(-1))
	if dock.material_clear:
		dock.material_clear.pressed.connect(dock._on_material_clear)
	if dock.material_save_library:
		dock.material_save_library.pressed.connect(dock._on_material_save_library)
	if dock.material_load_library:
		dock.material_load_library.pressed.connect(dock._on_material_load_library)
	if dock.material_assign:
		dock.material_assign.pressed.connect(dock._on_material_assign)
	if dock.face_clear:
		dock.face_clear.pressed.connect(dock._on_face_clear)
	if dock.face_select_mode:
		dock.face_select_mode.toggled.connect(dock._on_face_select_mode_toggled)
	if dock.face_select_xray:
		dock.face_select_xray.toggled.connect(dock._on_face_xray_toggled)
	if dock.uv_reset:
		dock.uv_reset.pressed.connect(dock._on_uv_reset)
	if dock.uv_reproject_btn:
		dock.uv_reproject_btn.pressed.connect(dock._on_uv_reproject)
	if dock.uv_scale_x:
		dock.uv_scale_x.value_changed.connect(dock._on_uv_param_changed.bind("scale_x"))
	if dock.uv_scale_y:
		dock.uv_scale_y.value_changed.connect(dock._on_uv_param_changed.bind("scale_y"))
	if dock.uv_offset_x:
		dock.uv_offset_x.value_changed.connect(dock._on_uv_param_changed.bind("offset_x"))
	if dock.uv_offset_y:
		dock.uv_offset_y.value_changed.connect(dock._on_uv_param_changed.bind("offset_y"))
	if dock.uv_rotation_spin:
		dock.uv_rotation_spin.value_changed.connect(dock._on_uv_param_changed.bind("rotation"))
	if dock.uv_smoothing_spin:
		dock.uv_smoothing_spin.value_changed.connect(dock._on_uv_smoothing_changed)
	if dock.uv_scale_link:
		dock.uv_scale_link.toggled.connect(dock._on_uv_scale_link_toggled)
	for edit_button in [
		[dock.uv_scale_up_btn, "scale_up"],
		[dock.uv_scale_down_btn, "scale_down"],
		[dock.uv_flip_u_btn, "flip_u"],
		[dock.uv_flip_v_btn, "flip_v"],
		[dock.uv_rotate_90_btn, "rotate_90"],
	]:
		if edit_button[0]:
			edit_button[0].pressed.connect(dock._on_uv_edit.bind(edit_button[1]))
	if dock.uv_texture_lock_btn:
		dock.uv_texture_lock_btn.toggled.connect(dock._on_texture_lock_toggled)
	if dock.uv_free_corner_btn:
		dock.uv_free_corner_btn.toggled.connect(func(pressed: bool):
			if dock.uv_editor:
				dock.uv_editor.free_corner_mode = pressed
				dock.uv_editor.queue_redraw()
		)
	if dock.uv_snap_check:
		dock.uv_snap_check.toggled.connect(dock._on_uv_snap_toggled)
	if dock.uv_texture_gizmo_check:
		dock.uv_texture_gizmo_check.toggled.connect(dock._on_texture_gizmo_toggled)
	if dock.uv_snap_preset_opt:
		dock.uv_snap_preset_opt.item_selected.connect(dock._on_uv_snap_preset_selected)
	if dock.uv_snap_step_spin:
		dock.uv_snap_step_spin.value_changed.connect(dock._on_uv_snap_step_changed)
	if dock.uv_editor:
		dock.uv_editor.uv_changed.connect(dock._on_uv_changed)
		dock.uv_editor.drag_started.connect(dock._on_uv_drag_started)
		dock.uv_editor.drag_finished.connect(dock._on_uv_drag_finished)
		dock.uv_editor.drag_canceled.connect(dock._on_uv_drag_canceled)
	if dock.surface_paint_layer_select:
		dock.surface_paint_layer_select.item_selected.connect(dock._on_surface_paint_layer_selected)
	if dock.surface_paint_layer_add:
		dock.surface_paint_layer_add.pressed.connect(dock._on_surface_paint_layer_add)
	if dock.surface_paint_layer_remove:
		dock.surface_paint_layer_remove.pressed.connect(dock._on_surface_paint_layer_remove)
	if dock.surface_paint_texture:
		dock.surface_paint_texture.pressed.connect(dock._on_surface_paint_texture)
	if dock.justify_fit_btn:
		dock.justify_fit_btn.pressed.connect(dock._on_justify.bind("fit"))
	if dock.justify_fit_u_btn:
		dock.justify_fit_u_btn.pressed.connect(dock._on_justify.bind("fit_u"))
	if dock.justify_fit_v_btn:
		dock.justify_fit_v_btn.pressed.connect(dock._on_justify.bind("fit_v"))
	if dock.justify_center_btn:
		dock.justify_center_btn.pressed.connect(dock._on_justify.bind("center"))
	if dock.justify_left_btn:
		dock.justify_left_btn.pressed.connect(dock._on_justify.bind("left"))
	if dock.justify_right_btn:
		dock.justify_right_btn.pressed.connect(dock._on_justify.bind("right"))
	if dock.justify_top_btn:
		dock.justify_top_btn.pressed.connect(dock._on_justify.bind("top"))
	if dock.justify_bottom_btn:
		dock.justify_bottom_btn.pressed.connect(dock._on_justify.bind("bottom"))
	if dock.uv_align_face_btn:
		dock.uv_align_face_btn.pressed.connect(
			dock._on_uv_align.bind(FaceDataType.UVProjection.FACE)
		)
	if dock.uv_align_world_btn:
		dock.uv_align_world_btn.pressed.connect(
			dock._on_uv_align.bind(FaceDataType.UVProjection.BOX_UV)
		)
	if dock.uv_align_edge_btn:
		dock.uv_align_edge_btn.pressed.connect(dock._on_align_to_edge.bind(null))
	if dock.uv_wrap_btn:
		dock.uv_wrap_btn.pressed.connect(dock._on_uv_wrap)
	if dock.uv_link_btn:
		dock.uv_link_btn.pressed.connect(dock._on_uv_link)
	if dock.uv_unlink_btn:
		dock.uv_unlink_btn.pressed.connect(dock._on_uv_unlink)
	if dock.uv_select_group_btn:
		dock.uv_select_group_btn.pressed.connect(dock._on_uv_select_group)
	if dock.uv_apply_look_btn:
		dock.uv_apply_look_btn.pressed.connect(dock._on_apply_picked_look)
	# Scatter / foliage signals
	if dock._terrain_blend_btn:
		dock._terrain_blend_btn.toggled.connect(
			dock._on_sculpt_tool_toggled.bind(HFStroke.Tool.BLEND)
		)
	if dock.scatter_mesh_btn:
		dock.scatter_mesh_btn.pressed.connect(dock._on_scatter_mesh_pick)
	if dock.scatter_preview_btn:
		dock.scatter_preview_btn.pressed.connect(dock._on_scatter_preview)
	if dock.scatter_commit_btn:
		dock.scatter_commit_btn.pressed.connect(dock._on_scatter_commit)
	if dock.scatter_clear_btn:
		dock.scatter_clear_btn.pressed.connect(dock._on_scatter_clear)
