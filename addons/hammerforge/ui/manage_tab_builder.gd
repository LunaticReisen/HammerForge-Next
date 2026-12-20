@tool
extends RefCounted
## Builds the Level (Manage) tab UI and connects its signals.
## Keeps Play, LightmapGI, Check, Bake Options, Export, Level File, and Cuts
## clearly grouped while moving Settings, Agent Bridge, and Examples into dialogs.

const HFUIFactoryType = preload("hf_ui_factory.gd")
const HFEditorTheme = preload("hf_editor_theme.gd")
@warning_ignore_start("shadowed_global_identifier")
const HFThemeUtils = preload("hf_theme_utils.gd")
@warning_ignore_restore("shadowed_global_identifier")
const MapIOType = preload("../map_io.gd")
const HFBakeProfilesType = preload("../hf_bake_profiles.gd")
const HFMcpPanelType = preload("hf_mcp_panel.gd")
const HFOverlayColorsPanelType = preload("hf_overlay_colors_panel.gd")
const HFStatusBoardType = preload("../hf_status_board.gd")
const HFAccessibilityType = preload("../hf_accessibility.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

var dock  # HammerForgeDock reference


func _init(p_dock) -> void:
	dock = p_dock


static func _add_sub_header(parent: Control, text: String) -> Label:
	if parent.get_child_count() > 0:
		var spacer := Control.new()
		spacer.custom_minimum_size = Vector2(0, 3)
		parent.add_child(spacer)
	var lbl := Label.new()
	lbl.text = text
	lbl.set_meta("hf_theme_role", "muted")
	var base: Control = EditorInterface.get_base_control() if Engine.is_editor_hint() else null
	lbl.add_theme_color_override("font_color", HFThemeUtils.muted_text(base))
	parent.add_child(lbl)
	return lbl


static func _make_dialog(parent_dock: Node, title: String, min_size: Vector2) -> Array:
	var dlg := AcceptDialog.new()
	dlg.title = title
	dlg.min_size = Vector2i(int(min_size.x), int(min_size.y))
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = min_size
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(vbox)
	dlg.add_child(scroll)
	parent_dock.add_child(dlg)
	return [dlg, vbox]


func build(parent: Control) -> void:
	var root_vbox = parent
	if not root_vbox:
		return

	var hf_collapsible_section = dock.HFCollapsibleSection

	# --- 1. Playtest & Bake (expanded by default) ---
	var play_sec = hf_collapsible_section.create("Playtest & Bake", true)
	root_vbox.add_child(play_sec)
	dock._register_section(play_sec, "Playtest & Bake")
	var ply = play_sec.get_content()

	dock.primary_quick_play_btn = dock._make_button("Test Level  (Bake + Play)")
	dock.primary_quick_play_btn.name = "PrimaryQuickPlay"
	dock.primary_quick_play_btn.custom_minimum_size.y = 28
	dock._set_tooltip(dock.primary_quick_play_btn, "Bake and run the current level in one step")
	var has_root = dock.level_root != null
	var disabled_hint = (
		"Wait for the current bake to finish"
		if has_root and dock._bake_disabled
		else "Requires a LevelRoot — use Create Starter or Create Empty above"
	)
	dock._set_control_disabled_hint(
		dock.primary_quick_play_btn, not has_root or dock._bake_disabled, disabled_hint
	)
	dock.primary_quick_play_btn.pressed.connect(dock._on_quick_play)
	ply.add_child(dock.primary_quick_play_btn)

	var play_modes_row := HBoxContainer.new()
	play_modes_row.add_theme_constant_override("separation", 4)
	ply.add_child(play_modes_row)
	dock.quick_play_camera_btn = dock._make_button("Play from Camera")
	dock.quick_play_camera_btn.tooltip_text = ("Teleport spawn to current editor camera position and play")
	dock.quick_play_camera_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.quick_play_camera_btn.clip_text = true
	play_modes_row.add_child(dock.quick_play_camera_btn)
	dock.quick_play_area_btn = dock._make_button("Play Selected Area")
	dock.quick_play_area_btn.tooltip_text = ("Auto-cordon to selection, bake only that area, and play")
	dock.quick_play_area_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.quick_play_area_btn.clip_text = true
	play_modes_row.add_child(dock.quick_play_area_btn)

	var profile_box := HBoxContainer.new()
	profile_box.add_theme_constant_override("separation", 4)
	dock.bake_profile_opt = HFUIFactoryType.fit_option(OptionButton.new())
	dock.bake_profile_opt.name = "BakeProfile"
	dock.bake_profile_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	profile_box.add_child(dock.bake_profile_opt)
	dock.bake_estimate_label = Label.new()
	dock.bake_estimate_label.text = "Est: — "
	dock.bake_estimate_label.set_meta("hf_theme_role", "muted")
	dock.bake_estimate_label.add_theme_color_override(
		"font_color", HFThemeUtils.muted_text(dock.editor_base_control)
	)
	profile_box.add_child(dock.bake_estimate_label)
	ply.add_child(dock._make_label_row("Profile", profile_box))

	var base_c: Control = dock.editor_base_control if dock else null
	ply.add_child(HFEditorTheme.make_thin_divider(base_c, ply))
	_add_sub_header(ply, "Bake only")
	var bake_only_row := HBoxContainer.new()
	bake_only_row.name = "BakeOnlyRow"
	bake_only_row.add_theme_constant_override("separation", 4)
	ply.add_child(bake_only_row)
	dock.bake_btn = dock._make_button("Bake All")
	dock.bake_btn.tooltip_text = "Bake the level without starting play mode"
	dock.bake_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.bake_btn.clip_text = true
	bake_only_row.add_child(dock.bake_btn)
	dock.bake_changed_btn = dock._make_button("Bake Changed")
	dock.bake_changed_btn.tooltip_text = "Bake only brushes modified since last bake"
	dock.bake_changed_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.bake_changed_btn.clip_text = true
	bake_only_row.add_child(dock.bake_changed_btn)
	dock.bake_selected_btn = dock._make_button("Bake Selected")
	dock.bake_selected_btn.tooltip_text = "Bake only the currently selected brushes"
	dock.bake_selected_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.bake_selected_btn.clip_text = true
	bake_only_row.add_child(dock.bake_selected_btn)

	ply.add_child(HFEditorTheme.make_thin_divider(base_c, ply))
	_add_sub_header(ply, "Bake Pipeline")
	var pipe_checks := HBoxContainer.new()
	pipe_checks.add_theme_constant_override("separation", 6)
	ply.add_child(pipe_checks)
	var chk_geom := CheckBox.new()
	chk_geom.text = HFTranslationType.t("Geometry")
	chk_geom.button_pressed = true
	pipe_checks.add_child(chk_geom)
	var chk_occ := CheckBox.new()
	chk_occ.text = HFTranslationType.t("Occluder")
	chk_occ.button_pressed = true
	pipe_checks.add_child(chk_occ)
	var chk_nav := CheckBox.new()
	chk_nav.text = HFTranslationType.t("NavMesh")
	chk_nav.button_pressed = true
	pipe_checks.add_child(chk_nav)
	var chk_lm := CheckBox.new()
	chk_lm.text = HFTranslationType.t("Lightmap")
	chk_lm.button_pressed = false
	pipe_checks.add_child(chk_lm)

	var pipe_btns := HBoxContainer.new()
	pipe_btns.add_theme_constant_override("separation", 4)
	ply.add_child(pipe_btns)
	var pipe_run_btn: Button = dock._make_button("Run Full Pipeline")
	pipe_run_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pipe_run_btn.clip_text = true
	pipe_run_btn.pressed.connect(func():
		const ManageHandlerType = preload("res://addons/hammerforge/dock_manage_handler.gd")
		ManageHandlerType.on_run_bake_pipeline(dock, {
			"sanity": true,
			"geometry": chk_geom.button_pressed,
			"occluder": chk_occ.button_pressed,
			"navmesh": chk_nav.button_pressed,
			"lightmap": chk_lm.button_pressed,
		})
	)
	pipe_btns.add_child(pipe_run_btn)
	var sanity_btn: Button = dock._make_button("8-Point Sanity Check")
	sanity_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sanity_btn.clip_text = true
	sanity_btn.pressed.connect(func():
		const ManageHandlerType = preload("res://addons/hammerforge/dock_manage_handler.gd")
		ManageHandlerType.on_run_sanity_checks(dock)
	)
	pipe_btns.add_child(sanity_btn)

	const HFScenePathPickerType = preload("res://addons/hammerforge/ui/hf_scene_path_picker.gd")
	var picker := HFScenePathPickerType.new()
	var player_row: HBoxContainer = dock._make_label_row("Playtest Player", picker)
	player_row.tooltip_text = HFTranslationType.t(
		"Scene spawned by Test Level / Export Playtest Build.\n"
		+ "Leave empty to use HammerForge's built-in debug player."
	)
	picker.tooltip_text = player_row.tooltip_text
	dock._playtest_player_picker = picker
	ply.add_child(player_row)

	dock._playtest_player_feet_check = CheckBox.new()
	dock._playtest_player_feet_check.button_pressed = true
	dock._playtest_player_feet_check.tooltip_text = HFTranslationType.t(
		"Lower the custom player by half a player height so feet-origin\n"
		+ "controllers stand on the floor instead of spawning mid-air."
	)
	ply.add_child(
		HFUIFactoryType.make_check_row(
			"Player Origin at Feet", dock._playtest_player_feet_check, dock.editor_base_control
		)
	)

	dock.live_sync_bake_check = CheckBox.new()
	dock.live_sync_bake_check.button_pressed = true
	dock.live_sync_bake_check.tooltip_text = HFTranslationType.t(
		"Keep BakedGeometry synced when editing DraftBrushes and eliminate Z-fighting"
	)
	ply.add_child(
		HFUIFactoryType.make_check_row(
			"Live Sync Bake", dock.live_sync_bake_check, dock.editor_base_control
		)
	)

	dock.lock_baked_check = CheckBox.new()
	dock.lock_baked_check.button_pressed = true
	dock.lock_baked_check.tooltip_text = HFTranslationType.t(
		"Prevent clicking or moving BakedGeometry in the 3D viewport (still selectable in the Scene tree)"
	)
	ply.add_child(
		HFUIFactoryType.make_check_row(
			"Lock Baked Geometry", dock.lock_baked_check, dock.editor_base_control
		)
	)

	# --- 2. LightmapGI (expanded by default) ---
	var lm_sec = hf_collapsible_section.create("LightmapGI", true)
	root_vbox.add_child(lm_sec)
	dock._register_section(lm_sec, "LightmapGI")
	var lmc = lm_sec.get_content()

	var lm_target_box := HBoxContainer.new()
	lm_target_box.add_theme_constant_override("separation", 3)
	dock.lm_target_opt = HFUIFactoryType.fit_option(OptionButton.new())
	dock.lm_target_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lm_target_box.add_child(dock.lm_target_opt)
	dock.lm_use_selected_btn = HFUIFactoryType.make_flat_icon_button(
		["EditorInternalHandle", "Node", "Object", "Search"],
		"Use Selected", "Pick", dock.editor_base_control, dock
	)
	dock.lm_use_selected_btn.tooltip_text = HFTranslationType.t(
		"Use the LightmapGI selected in the Scene tree"
	)
	lm_target_box.add_child(dock.lm_use_selected_btn)
	lmc.add_child(dock._make_label_row("Target GI", lm_target_box))

	dock.lm_preset_opt = HFUIFactoryType.fit_option(OptionButton.new())
	dock.lm_preset_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.lm_preset_opt.add_item("Draft (fast test)", 0)
	dock.lm_preset_opt.add_item("Preview (medium)", 1)
	dock.lm_preset_opt.add_item("Final (export)", 2)
	dock.lm_preset_opt.add_item("Keep current settings", 3)
	dock.lm_preset_opt.select(0)
	lmc.add_child(dock._make_label_row("Preset", dock.lm_preset_opt))

	var lm_btn_row := HBoxContainer.new()
	lm_btn_row.add_theme_constant_override("separation", 4)
	lmc.add_child(lm_btn_row)
	dock.lm_bake_btn = dock._make_button("Bake Lightmap")
	dock.lm_bake_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.lm_bake_btn.clip_text = true
	lm_btn_row.add_child(dock.lm_bake_btn)
	dock.lm_bake_geo_btn = dock._make_button("Bake Geo + Lightmap")
	dock.lm_bake_geo_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.lm_bake_geo_btn.clip_text = true
	dock.lm_bake_geo_btn.tooltip_text = (
		"HammerForge bake (with Lightmap UV2) first, then bake the LightmapGI"
	)
	lm_btn_row.add_child(dock.lm_bake_geo_btn)

	dock.lm_status_label = Label.new()
	dock.lm_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dock.lm_status_label.visible = false
	lmc.add_child(dock.lm_status_label)

	# --- 3. Check (collapsed by default) ---
	var check_sec = hf_collapsible_section.create("Check", false)
	root_vbox.add_child(check_sec)
	dock._register_section(check_sec, "Check")
	var chc = check_sec.get_content()

	var check_row1 := HBoxContainer.new()
	check_row1.add_theme_constant_override("separation", 4)
	chc.add_child(check_row1)
	dock.validate_btn = dock._make_button("Check Only")
	dock.validate_btn.tooltip_text = "Check the level without baking or running it"
	dock.validate_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check_row1.add_child(dock.validate_btn)
	dock.validate_fix_btn = dock._make_button("Validate + Fix")
	dock.validate_fix_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check_row1.add_child(dock.validate_fix_btn)

	var check_row2 := HBoxContainer.new()
	check_row2.add_theme_constant_override("separation", 4)
	chc.add_child(check_row2)
	dock.bake_dry_run_btn = dock._make_button("Bake Dry Run")
	dock.bake_dry_run_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check_row2.add_child(dock.bake_dry_run_btn)
	dock.bake_check_issues_btn = dock._make_button("Check Bake Issues")
	dock.bake_check_issues_btn.tooltip_text = ("Scan for bake problems: degenerate brushes, floating cuts, overlapping cuts")
	dock.bake_check_issues_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	check_row2.add_child(dock.bake_check_issues_btn)

	dock.bake_issue_list = VBoxContainer.new()
	dock.bake_issue_list.name = "BakeIssueList"
	dock.bake_issue_list.visible = false
	chc.add_child(dock.bake_issue_list)

	dock.findings_tools_row = HBoxContainer.new()
	dock.findings_tools_row.name = "FindingsTools"
	dock.findings_tools_row.add_theme_constant_override("separation", 4)
	dock.show_accepted_findings = CheckBox.new()
	dock.show_accepted_findings.text = "Show accepted (0)"
	dock.show_accepted_findings.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.show_accepted_findings.tooltip_text = ("List the findings accepted for this level, with Un-accept")
	dock.findings_tools_row.add_child(dock.show_accepted_findings)
	dock.validate_checks_btn = MenuButton.new()
	dock.validate_checks_btn.text = "Checks"
	dock.validate_checks_btn.flat = false
	dock.validate_checks_btn.tooltip_text = (
		"Which kinds of check Validate runs. Kept for the whole project in "
		+ "hammerforge_presets/validation_checks.json"
	)
	dock.validate_checks_btn.get_popup().hide_on_checkable_item_selection = false
	dock.findings_tools_row.add_child(dock.validate_checks_btn)
	chc.add_child(dock.findings_tools_row)

	_add_sub_header(chc, "Spawn")
	var spawn_row := HBoxContainer.new()
	spawn_row.add_theme_constant_override("separation", 4)
	chc.add_child(spawn_row)
	dock._spawn_validate_btn = dock._make_button("Validate Spawn")
	dock._spawn_validate_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spawn_row.add_child(dock._spawn_validate_btn)
	dock._spawn_auto_create_btn = dock._make_button("Create Default Spawn")
	dock._spawn_auto_create_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spawn_row.add_child(dock._spawn_auto_create_btn)

	dock._show_spawn_debug = CheckBox.new()
	dock._show_spawn_debug.button_pressed = false
	chc.add_child(
		HFUIFactoryType.make_check_row(
			"Preview Spawn Debug", dock._show_spawn_debug, dock.editor_base_control
		)
	)

	# --- 4. Bake Options (collapsed by default) ---
	var adv_sec = hf_collapsible_section.create("Bake Options", false)
	root_vbox.add_child(adv_sec)
	dock._register_section(adv_sec, "Bake Options")
	var adv = adv_sec.get_content()

	var profile_save_row := HBoxContainer.new()
	profile_save_row.name = "BakeProfileSaveRow"
	profile_save_row.add_theme_constant_override("separation", 3)
	dock.bake_profile_name = LineEdit.new()
	dock.bake_profile_name.placeholder_text = "Name"
	dock.bake_profile_name.max_length = HFBakeProfilesType.MAX_NAME_LENGTH
	dock.bake_profile_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	profile_save_row.add_child(dock.bake_profile_name)
	dock.bake_profile_project_check = dock._make_check("Project")
	dock.bake_profile_project_check.tooltip_text = "Save into the project, so the team has it"
	profile_save_row.add_child(dock.bake_profile_project_check)
	dock.bake_profile_save_btn = HFUIFactoryType.make_flat_icon_button(
		["Save"], "Save", "Save", dock.editor_base_control, dock
	)
	profile_save_row.add_child(dock.bake_profile_save_btn)
	dock.bake_profile_delete_btn = HFUIFactoryType.make_flat_icon_button(
		["Remove", "Delete"], "Delete", "Del", dock.editor_base_control, dock
	)
	profile_save_row.add_child(dock.bake_profile_delete_btn)
	adv.add_child(dock._make_label_row("Save Profile", profile_save_row))

	_add_sub_header(adv, "Geometry")
	dock.bake_merge_meshes = CheckBox.new()
	adv.add_child(HFUIFactoryType.make_check_row("Merge Meshes", dock.bake_merge_meshes, dock.editor_base_control))
	dock.bake_generate_lods = CheckBox.new()
	adv.add_child(HFUIFactoryType.make_check_row("Generate LODs", dock.bake_generate_lods, dock.editor_base_control))
	dock.bake_use_face_materials = CheckBox.new()
	dock.bake_use_face_materials.button_pressed = true
	adv.add_child(HFUIFactoryType.make_check_row("Use Face Materials", dock.bake_use_face_materials, dock.editor_base_control))
	dock.bake_use_atlas_check = CheckBox.new()
	dock.bake_use_atlas_check.tooltip_text = ("Pack material textures into a single atlas to reduce draw calls (requires Face Materials)")
	adv.add_child(HFUIFactoryType.make_check_row("Material Atlas", dock.bake_use_atlas_check, dock.editor_base_control))
	dock.bake_unwrap_uv0 = CheckBox.new()
	adv.add_child(HFUIFactoryType.make_check_row("Unwrap UV0", dock.bake_unwrap_uv0, dock.editor_base_control))
	dock.bake_visible_only_check = CheckBox.new()
	dock.bake_visible_only_check.tooltip_text = "Skip hidden visgroups and invisible brushes during bake"
	adv.add_child(HFUIFactoryType.make_check_row("Bake Visible Only", dock.bake_visible_only_check, dock.editor_base_control))

	dock.bake_chunk_size_spin = HFUIFactoryType.make_editor_spin(
		0.0, LevelRoot.MAX_BAKE_CHUNK_SIZE, 1.0, 0.0, "m"
	)
	dock.bake_chunk_size_spin.tooltip_text = (
		"Spatial chunk size for bake grouping (0 = no chunking)\nThe status board"
		+ " recommends one once the level is big enough to want it"
	)
	adv.add_child(dock._make_label_row("Chunk Size", dock.bake_chunk_size_spin))

	dock.bake_cast_shadows_opt = HFUIFactoryType.make_cast_shadow_option(false)
	dock.bake_cast_shadows_opt.name = "BakeCastShadows"
	dock.bake_cast_shadows_opt.tooltip_text = (
		"How baked meshes cast shadows. A brush in Selection Tools, or a visgroup, can "
		+ "choose its own; Shadows Only casts shadows without being seen"
	)
	HFUIFactoryType.select_cast_shadow(
		dock.bake_cast_shadows_opt, GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	)
	adv.add_child(dock._make_label_row("Cast Shadows", dock.bake_cast_shadows_opt))

	dock.bake_preview_mode_opt = HFUIFactoryType.fit_option(OptionButton.new())
	dock.bake_preview_mode_opt.add_item("Full", 0)
	dock.bake_preview_mode_opt.add_item("Wireframe", 1)
	dock.bake_preview_mode_opt.add_item("Proxy", 2)
	dock.bake_preview_mode_opt.select(0)
	dock.bake_preview_mode_opt.tooltip_text = ("Full: normal solid result (default). Wireframe: diagnostic topology view. Proxy: low-res solid.")
	dock.bake_preview_mode_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	adv.add_child(dock._make_label_row("Preview", dock.bake_preview_mode_opt))

	_add_sub_header(adv, "Lightmap")
	dock.bake_lightmap_uv2 = CheckBox.new()
	adv.add_child(HFUIFactoryType.make_check_row("Lightmap UV2", dock.bake_lightmap_uv2, dock.editor_base_control))
	dock.bake_lightmap_texel = HFUIFactoryType.make_editor_spin(0.01, 4.0, 0.01, 0.1, "m")
	dock.bake_lightmap_texel_row = dock._make_label_row("Texel Size", dock.bake_lightmap_texel)
	adv.add_child(dock.bake_lightmap_texel_row)

	_add_sub_header(adv, "Navmesh")
	dock.bake_navmesh = CheckBox.new()
	adv.add_child(HFUIFactoryType.make_check_row("Bake Navmesh", dock.bake_navmesh, dock.editor_base_control))

	var nav_cell_box := HBoxContainer.new()
	nav_cell_box.add_theme_constant_override("separation", 3)
	dock.bake_navmesh_cell_size = HFUIFactoryType.make_editor_spin(0.05, 2.0, 0.01, 0.3, "m")
	dock.bake_navmesh_cell_size.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav_cell_box.add_child(dock.bake_navmesh_cell_size)
	dock.bake_navmesh_cell_height = HFUIFactoryType.make_editor_spin(0.05, 2.0, 0.01, 0.2, "m")
	dock.bake_navmesh_cell_height.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav_cell_box.add_child(dock.bake_navmesh_cell_height)
	dock.bake_navmesh_cell_row = dock._make_label_row("Navmesh Cell", nav_cell_box)
	adv.add_child(dock.bake_navmesh_cell_row)

	var nav_agent_box := HBoxContainer.new()
	nav_agent_box.add_theme_constant_override("separation", 3)
	dock.bake_navmesh_agent_height = HFUIFactoryType.make_editor_spin(0.5, 5.0, 0.1, 2.0, "m", "h")
	dock.bake_navmesh_agent_height.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav_agent_box.add_child(dock.bake_navmesh_agent_height)
	dock.bake_navmesh_agent_radius = HFUIFactoryType.make_editor_spin(0.1, 2.0, 0.05, 0.4, "m", "r")
	dock.bake_navmesh_agent_radius.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nav_agent_box.add_child(dock.bake_navmesh_agent_radius)
	dock.bake_navmesh_agent_row = dock._make_label_row("Agent Size", nav_agent_box)
	adv.add_child(dock.bake_navmesh_agent_row)

	var nav_limits_box := HBoxContainer.new()
	nav_limits_box.add_theme_constant_override("separation", 3)
	dock.bake_navmesh_agent_max_climb = HFUIFactoryType.make_editor_spin(0.0, 4.0, 0.01, 0.25, "m")
	dock.bake_navmesh_agent_max_climb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.bake_navmesh_agent_max_climb.tooltip_text = (
		"The tallest step an agent can walk up. Below the stair height this level "
		+ "builds, and nothing in the game can use its stairs."
	)
	nav_limits_box.add_child(dock.bake_navmesh_agent_max_climb)
	dock.bake_navmesh_agent_max_slope = HFUIFactoryType.make_editor_spin(0.0, 90.0, 0.5, 45.0, "\u00b0")
	dock.bake_navmesh_agent_max_slope.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.bake_navmesh_agent_max_slope.tooltip_text = ("The steepest slope an agent can walk, in degrees. The same question for ramps.")
	nav_limits_box.add_child(dock.bake_navmesh_agent_max_slope)
	dock.bake_navmesh_limits_row = dock._make_label_row("Climb / Slope", nav_limits_box)
	adv.add_child(dock.bake_navmesh_limits_row)

	_add_sub_header(adv, "Occluders")
	dock.bake_occluder_rows.clear()
	dock.bake_generate_occluders_check = CheckBox.new()
	dock.bake_generate_occluders_check.tooltip_text = (
		"Auto-generate OccluderInstance3D nodes from large flat surfaces"
		+ "\nReduces draw calls via occlusion culling without manual placement"
		+ "\nOnly geometry that stays put gets one: not a door, a physbox, a func_illusionary"
		+ " brush or a brush that takes inputs"
	)
	adv.add_child(
		HFUIFactoryType.make_check_row(
			"Generate Occluders", dock.bake_generate_occluders_check, dock.editor_base_control
		)
	)

	dock.bake_occluder_min_area_spin = HFUIFactoryType.make_editor_spin(0.5, 100.0, 0.5, 4.0, "m²")
	dock.bake_occluder_min_area_spin.tooltip_text = "Minimum coplanar face group area (world units²) to generate an occluder"
	dock.bake_occluder_min_area_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var occl_row: HBoxContainer = dock._make_label_row("Min Area", dock.bake_occluder_min_area_spin)
	adv.add_child(occl_row)
	dock.bake_occluder_rows.append(occl_row)

	# Keep Auto Connector controls intact inside a hidden group for legacy save compatibility
	var conn_hidden := VBoxContainer.new()
	conn_hidden.visible = false
	adv.add_child(conn_hidden)
	dock.bake_connector_rows.clear()
	dock.bake_auto_connectors_check = dock._make_check("Auto Connectors")
	conn_hidden.add_child(dock.bake_auto_connectors_check)

	var conn_row := HBoxContainer.new()
	conn_hidden.add_child(conn_row)
	dock.bake_connector_mode_opt = HFUIFactoryType.fit_option(OptionButton.new())
	dock.bake_connector_mode_opt.add_item("Ramp", 0)
	dock.bake_connector_mode_opt.add_item("Stairs", 1)
	dock.bake_connector_mode_opt.add_item("Auto", 2)
	conn_row.add_child(dock.bake_connector_mode_opt)
	dock.bake_connector_rows.append(conn_row)

	var conn_settings_row := HBoxContainer.new()
	conn_hidden.add_child(conn_settings_row)
	dock.bake_connector_stair_height_spin = HFUIFactoryType.make_editor_spin(0.05, 2.0, 0.05, 0.25, "m")
	conn_settings_row.add_child(dock.bake_connector_stair_height_spin)
	dock.bake_connector_width_spin = HFUIFactoryType.make_editor_spin(1, 8, 1, 2)
	conn_settings_row.add_child(dock.bake_connector_width_spin)
	dock.bake_connector_rows.append(conn_settings_row)

	var threshold_row := HBoxContainer.new()
	conn_hidden.add_child(threshold_row)
	dock.bake_connector_stair_threshold_spin = HFUIFactoryType.make_editor_spin(
		LevelRoot.MIN_CONNECTOR_STAIR_THRESHOLD,
		LevelRoot.MAX_CONNECTOR_STAIR_THRESHOLD,
		0.01,
		2.0,
		"m"
	)
	threshold_row.add_child(dock.bake_connector_stair_threshold_spin)
	dock.bake_connector_rows.append(threshold_row)

	# --- 5. Export (collapsed by default) ---
	var exp_sec = hf_collapsible_section.create("Export", false)
	root_vbox.add_child(exp_sec)
	dock._register_section(exp_sec, "Export")
	var exc = exp_sec.get_content()

	dock.export_game_scene_btn = dock._make_button("Export Game Scene")
	dock.export_game_scene_btn.tooltip_text = (
		"Save a .tscn the game loads: the same geometry and the same real lights,\n"
		+ "doors and triggers as a playtest, with no debug player, sun or environment"
	)
	exc.add_child(dock.export_game_scene_btn)

	dock.export_profile_opt = HFUIFactoryType.fit_option(OptionButton.new())
	dock.export_profile_opt.name = "ExportProfile"
	dock.export_profile_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dock.export_profile_opt.tooltip_text = (
		"The bake profile Export Game Scene bakes with. The level's own options\n"
		+ "come back afterwards, with no undo step, so editing carries on as it was"
	)
	exc.add_child(dock._make_label_row("Export with", dock.export_profile_opt))

	dock.export_level_environment_check = CheckBox.new()
	dock.export_level_environment_check.tooltip_text = (
		"Export Game Scene takes the level's own WorldEnvironment with it.\n"
		+ "Off, the game supplies its own. A playtest always uses the level's"
	)
	exc.add_child(
		HFUIFactoryType.make_check_row(
			"Include Level Environment", dock.export_level_environment_check, dock.editor_base_control
		)
	)

	dock.export_playtest_btn = dock._make_button("Export Playtest Build")
	dock.export_playtest_btn.tooltip_text = ("Validate, bake optimized, and launch as playable scene")
	exc.add_child(dock.export_playtest_btn)

	var exp_other_row := HBoxContainer.new()
	exp_other_row.add_theme_constant_override("separation", 4)
	exc.add_child(exp_other_row)
	dock.export_glb_btn = dock._make_button("Export .glb")
	dock.export_glb_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	exp_other_row.add_child(dock.export_glb_btn)
	dock.export_plan_btn = dock._make_button("Export Plan...")
	dock.export_plan_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	exp_other_row.add_child(dock.export_plan_btn)

	_add_sub_header(exc, ".map")
	dock.map_format_select = HFUIFactoryType.fit_option(OptionButton.new())
	dock.map_format_select.add_item("Classic Quake", 0)
	dock.map_format_select.add_item("Valve 220", 1)
	dock.map_format_select.tooltip_text = "Map export format"
	dock.map_format_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	exc.add_child(dock._make_label_row("Format", dock.map_format_select))

	var scale_row := HFUIFactoryType.make_spin_row(
		"Map units/m", 0.001, 4096.0, 0.001, MapIOType.QUAKE_UNITS_PER_METRE
	)
	dock.map_scale_spin = scale_row.get_child(1)
	exc.add_child(scale_row)

	var map_io_row := HBoxContainer.new()
	map_io_row.add_theme_constant_override("separation", 4)
	exc.add_child(map_io_row)
	dock.import_map_btn = dock._make_button("Import .map")
	dock.import_map_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_io_row.add_child(dock.import_map_btn)
	dock.export_map_btn = dock._make_button("Export .map")
	dock.export_map_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_io_row.add_child(dock.export_map_btn)

	# --- 6. Level File (collapsed by default) ---
	var file_sec = hf_collapsible_section.create("Level File", false)
	root_vbox.add_child(file_sec)
	dock._register_section(file_sec, "Level File")
	var flc = file_sec.get_content()

	var create_row := HBoxContainer.new()
	create_row.add_theme_constant_override("separation", 4)
	flc.add_child(create_row)
	dock.new_level_btn = dock._make_button("New HammerForge Level")
	dock.new_level_btn.tooltip_text = "Create a starter level with floor, sun light, and player spawn"
	dock.new_level_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	create_row.add_child(dock.new_level_btn)
	dock.floor_btn = dock._make_button("Create Floor")
	dock.floor_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	create_row.add_child(dock.floor_btn)

	var hflevel_row := HBoxContainer.new()
	hflevel_row.add_theme_constant_override("separation", 4)
	flc.add_child(hflevel_row)
	dock.save_hflevel_btn = dock._make_button("Save .hflevel")
	dock.save_hflevel_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hflevel_row.add_child(dock.save_hflevel_btn)
	dock.load_hflevel_btn = dock._make_button("Load .hflevel")
	dock.load_hflevel_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hflevel_row.add_child(dock.load_hflevel_btn)

	dock.compare_hflevel_btn = dock._make_button("Compare With...")
	flc.add_child(dock.compare_hflevel_btn)

	# --- 7. Cuts (collapsed by default) ---
	var cuts_sec = hf_collapsible_section.create("Cuts", false)
	root_vbox.add_child(cuts_sec)
	dock._register_section(cuts_sec, "Cuts")
	var cc = cuts_sec.get_content()

	var cuts_row1 := HBoxContainer.new()
	cuts_row1.add_theme_constant_override("separation", 4)
	cc.add_child(cuts_row1)
	dock.apply_cuts_btn = dock._make_button("Apply Cuts")
	dock.apply_cuts_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cuts_row1.add_child(dock.apply_cuts_btn)
	dock.commit_cuts_btn = dock._make_button("Commit Cuts (Bake)")
	dock.commit_cuts_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cuts_row1.add_child(dock.commit_cuts_btn)

	dock.restore_cuts_btn = dock._make_button("Restore Committed Cuts")
	cc.add_child(dock.restore_cuts_btn)

	_add_sub_header(cc, "Danger zone")
	var danger_row := HBoxContainer.new()
	danger_row.add_theme_constant_override("separation", 4)
	cc.add_child(danger_row)
	dock.clear_cuts_btn = dock._make_button("Clear Pending Cuts")
	dock.clear_cuts_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	danger_row.add_child(dock.clear_cuts_btn)
	dock.clear_btn = dock._make_button("Clear All Brushes")
	dock.clear_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	danger_row.add_child(dock.clear_btn)
	var err_col := HFThemeUtils.error_color(dock.editor_base_control)
	dock.clear_cuts_btn.set_meta("hf_theme_role", "error")
	dock.clear_cuts_btn.add_theme_color_override("font_color", err_col)
	dock.clear_btn.set_meta("hf_theme_role", "error")
	dock.clear_btn.add_theme_color_override("font_color", err_col)

	# --- Presets section (moved to Build tab by _arrange_level_tab) ---
	var preset_sec = hf_collapsible_section.create("Presets", false)
	root_vbox.add_child(preset_sec)
	dock._register_section(preset_sec, "Presets")
	var pc = preset_sec.get_content()

	dock.save_preset_btn = dock._make_button("Save Current")
	pc.add_child(dock.save_preset_btn)

	dock.preset_grid = GridContainer.new()
	dock.preset_grid.columns = 2
	pc.add_child(dock.preset_grid)

	# --- Prefabs section (moved to Objects tab by _arrange_level_tab) ---
	var prefab_sec = hf_collapsible_section.create("Prefabs", false)
	root_vbox.add_child(prefab_sec)
	dock._register_section(prefab_sec, "Prefabs")
	var HFPrefabLibrary = preload("res://addons/hammerforge/ui/hf_prefab_library.gd")
	dock._prefab_library = HFPrefabLibrary.new()
	prefab_sec.get_content().add_child(dock._prefab_library)

	# --- 8. History section (collapsed by default) ---
	var hist_sec = hf_collapsible_section.create("History", false)
	root_vbox.add_child(hist_sec)
	dock._register_section(hist_sec, "History")
	var hc = hist_sec.get_content()

	var HFHistoryBrowserScript = preload("res://addons/hammerforge/ui/hf_history_browser.gd")
	dock.history_browser = HFHistoryBrowserScript.new()
	hc.add_child(dock.history_browser)
	dock.undo_btn = dock.history_browser.get_undo_button()
	dock.redo_btn = dock.history_browser.get_redo_button()

	# --- 9. Performance section (collapsed by default) ---
	var perf_sec = hf_collapsible_section.create("Performance", false)
	root_vbox.add_child(perf_sec)
	dock._register_section(perf_sec, "Performance")
	var pfc = perf_sec.get_content()

	dock.perf_health_label = Label.new()
	dock.perf_health_label.text = "Healthy"
	dock.perf_health_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pfc.add_child(dock.perf_health_label)

	dock.perf_brush_bar = ProgressBar.new()
	dock.perf_brush_bar.min_value = 0
	dock.perf_brush_bar.max_value = HFStatusBoardType.GEOMETRY_PROBLEM
	dock.perf_brush_bar.value = 0
	dock.perf_brush_bar.show_percentage = false
	dock.perf_brush_bar.custom_minimum_size = Vector2(0, 14)
	dock.perf_brush_bar.tooltip_text = (
		HFTranslationType
		. t(
			(
				"Brushes against the {limit} past which every edit pauses the editor.\n"
				+ "Measured in docs/HammerForge_Performance.md."
			)
		)
		. format({"limit": HFStatusBoardType.GEOMETRY_PROBLEM})
	)
	pfc.add_child(dock.perf_brush_bar)

	var perf_grid = GridContainer.new()
	perf_grid.columns = 2
	pfc.add_child(perf_grid)

	var perf_labels = [
		["Active Brushes", "0"],
		["Entities", "0"],
		["Vertices (est)", "0"],
		["Paint Memory", "0 KB"],
		["Bake Chunks", "0"],
		["Last Bake", "0 ms"],
		["Rec. Chunk Size", "-"],
	]
	var perf_value_nodes: Array[Label] = []
	for pair in perf_labels:
		var key_label = Label.new()
		key_label.text = pair[0]
		var val_label = Label.new()
		val_label.text = pair[1]
		if pair[0] == "Paint Memory":
			key_label.visible = false
			val_label.visible = false
		perf_grid.add_child(key_label)
		perf_grid.add_child(val_label)
		perf_value_nodes.append(val_label)
	dock.perf_brushes_value = perf_value_nodes[0]
	dock.perf_entity_value = perf_value_nodes[1]
	dock.perf_vertex_value = perf_value_nodes[2]
	dock.perf_paint_mem_value = perf_value_nodes[3]
	dock.perf_bake_chunks_value = perf_value_nodes[4]
	dock.perf_bake_time_value = perf_value_nodes[5]
	dock.perf_chunk_rec_value = perf_value_nodes[6]

	# Keep native vertical order across narrow/wide docks so _arrange_level_tab() ordering never gets scrambled.

	# --- Dialogs (opened from toolbar menu) ---
	var settings_pair := _make_dialog(dock, "HammerForge Settings", Vector2(420, 520))
	dock.settings_dialog = settings_pair[0]
	var stc: VBoxContainer = settings_pair[1]

	dock.commit_freeze = dock._make_check("Freeze Commit (keep CSG hidden)", true)
	HFUIFactoryType.wrap_text(dock.commit_freeze)
	stc.add_child(dock.commit_freeze)

	dock.show_hud = dock._make_check("Show HUD", true)
	stc.add_child(dock.show_hud)

	dock.ui_motion = HFUIFactoryType.make_option(HFAccessibilityType.MOTION_LABELS)
	dock.ui_motion.tooltip_text = (
		"Whether toasts, the HUD and the context toolbar slide and fade\n"
		+ "Follow system does what the system's own setting asks"
	)
	stc.add_child(dock._make_label_row("Motion:", dock.ui_motion))

	dock.ui_language = HFUIFactoryType.make_option(HFTranslationType.language_labels())
	dock.ui_language.tooltip_text = (
		"Whether HammerForge's words follow the editor's language or are shown\n"
		+ "in English or Chinese. The dock reloads when this changes."
	)
	stc.add_child(dock._make_label_row("Language:", dock.ui_language))

	dock.translate_status = dock._make_check("Translate the Status board", false)
	dock.translate_status.tooltip_text = (
		"The Console's Status page stays in English by default: its rows are\n"
		+ "diagnostics next to log lines. Turn this on to read it in the language\n"
		+ "above."
	)
	stc.add_child(dock.translate_status)

	dock.power_user_overlays = dock._make_check("Power-user overlays", false)
	stc.add_child(dock.power_user_overlays)

	dock.size_at_cursor = dock._make_check("Size at cursor", true)
	stc.add_child(dock.size_at_cursor)

	dock.draw_hover_preview = dock._make_check("Draw hover preview", true)
	stc.add_child(dock.draw_hover_preview)

	dock.show_selection_size = dock._make_check("Show selection size", false)
	stc.add_child(dock.show_selection_size)

	dock.show_grid = dock._make_check("Show Grid", false)
	stc.add_child(dock.show_grid)

	dock.follow_grid = dock._make_check("Grid follows cursor", false)
	stc.add_child(dock.follow_grid)

	dock.debug_logs = dock._make_check("Debug Logs", false)
	stc.add_child(dock.debug_logs)

	dock._show_io_lines = dock._make_check("Show I/O Lines", false)
	stc.add_child(dock._show_io_lines)
	dock.io_wire_mode_opt = OptionButton.new()
	dock.io_wire_mode_opt.add_item("All wires", 0)
	dock.io_wire_mode_opt.add_item("Chain from selection", 1)
	dock.io_wire_mode_opt.add_item("Selection only", 2)
	dock.io_wire_mode_opt.tooltip_text = (
		"Every wire; every wire reachable from the selected entities, outputs to their "
		+ "targets and inputs back to their sources, faded by hop; or only the selection's own"
	)
	stc.add_child(HFUIFactoryType.make_label_row("Wires:", dock.io_wire_mode_opt))

	dock._show_subtract_preview = dock._make_check("Cut Preview", false)
	stc.add_child(dock._show_subtract_preview)

	dock.autosave_enabled = dock._make_check("Enable Autosave", true)
	stc.add_child(dock.autosave_enabled)

	dock.autosave_minutes = dock._make_spin(1, 60, 1, 5)
	stc.add_child(dock._make_label_row("Autosave Minutes", dock.autosave_minutes))

	dock.autosave_keep = dock._make_spin(1, 50, 1, 5)
	stc.add_child(dock._make_label_row("Keep Backups", dock.autosave_keep))

	dock.autosave_path_btn = dock._make_button("Set Autosave Path")
	stc.add_child(dock.autosave_path_btn)

	dock.export_settings_btn = dock._make_button("Export Settings")
	stc.add_child(dock.export_settings_btn)

	dock.import_settings_btn = dock._make_button("Import Settings")
	stc.add_child(dock.import_settings_btn)

	dock.reset_tool_settings_btn = dock._make_button("Reset Tool Settings")
	stc.add_child(dock.reset_tool_settings_btn)
	stc.add_child(HFUIFactoryType.make_separator())
	dock.overlay_colors_panel = HFOverlayColorsPanelType.new()
	stc.add_child(dock.overlay_colors_panel)

	var bridge_pair := _make_dialog(dock, "Agent Bridge", Vector2(420, 400))
	dock.agent_bridge_dialog = bridge_pair[0]
	dock.mcp_panel = HFMcpPanelType.new()
	(bridge_pair[1] as VBoxContainer).add_child(dock.mcp_panel)

	var ex_pair := _make_dialog(dock, "Examples", Vector2(420, 400))
	dock.examples_dialog = ex_pair[0]
	var HFExampleLibrary = preload("res://addons/hammerforge/ui/hf_example_library.gd")
	dock._example_library = HFExampleLibrary.new()
	(ex_pair[1] as VBoxContainer).add_child(dock._example_library)


func connect_signals() -> void:
	if dock.bake_btn:
		dock.bake_btn.pressed.connect(dock._on_bake)
	if dock.bake_dry_run_btn:
		dock.bake_dry_run_btn.pressed.connect(dock._on_bake_dry_run)
	if dock.bake_profile_opt:
		dock.bake_profile_opt.item_selected.connect(dock._on_bake_profile_selected)
	if dock.bake_profile_name:
		dock.bake_profile_name.text_changed.connect(dock._on_bake_profile_name_changed)
		dock.bake_profile_name.text_submitted.connect(
			func(_text: String) -> void: dock._on_bake_profile_save()
		)
	if dock.bake_profile_project_check:
		dock.bake_profile_project_check.toggled.connect(dock._on_bake_profile_project_toggled)
	if dock.bake_profile_save_btn:
		dock.bake_profile_save_btn.pressed.connect(dock._on_bake_profile_save)
	if dock.bake_profile_delete_btn:
		dock.bake_profile_delete_btn.pressed.connect(dock._on_bake_profile_delete)
	if dock.validate_btn:
		dock.validate_btn.pressed.connect(dock._on_validate_level)
	if dock.validate_fix_btn:
		dock.validate_fix_btn.pressed.connect(dock._on_validate_fix)
	if dock.clear_btn:
		dock.clear_btn.pressed.connect(
			func() -> void:
				dock._confirm_then(
					"Remove every brush in this level? (Undo still works)", dock._on_clear
				)
		)
	if dock.save_hflevel_btn:
		dock.save_hflevel_btn.pressed.connect(dock._on_save_hflevel)
	if dock.load_hflevel_btn:
		dock.load_hflevel_btn.pressed.connect(dock._on_load_hflevel)
	if dock.compare_hflevel_btn:
		dock.compare_hflevel_btn.pressed.connect(dock.open_compare_dialog)
	if dock.import_map_btn:
		dock.import_map_btn.pressed.connect(dock._on_import_map)
	if dock.export_map_btn:
		dock.export_map_btn.pressed.connect(dock._on_export_map)
	if dock.export_glb_btn:
		dock.export_glb_btn.pressed.connect(dock._on_export_glb)
	if dock.export_plan_btn:
		dock.export_plan_btn.pressed.connect(dock._on_export_plan)
	if dock.autosave_path_btn:
		dock.autosave_path_btn.pressed.connect(dock._on_set_autosave_path)
	if dock.export_settings_btn:
		dock.export_settings_btn.pressed.connect(dock._on_export_settings)
	if dock.import_settings_btn:
		dock.import_settings_btn.pressed.connect(dock._on_import_settings)
	if dock.reset_tool_settings_btn:
		dock.reset_tool_settings_btn.pressed.connect(dock._on_reset_tool_settings)
	if dock.new_level_btn:
		dock.new_level_btn.pressed.connect(dock._on_new_level)
	if dock.floor_btn:
		dock.floor_btn.pressed.connect(dock._on_floor)
	if dock.apply_cuts_btn:
		dock.apply_cuts_btn.pressed.connect(dock._on_apply_cuts)
	if dock.clear_cuts_btn:
		dock.clear_cuts_btn.pressed.connect(
			func() -> void:
				dock._confirm_then("Throw away all pending cuts?", dock._on_clear_cuts)
		)
	if dock.commit_cuts_btn:
		dock.commit_cuts_btn.pressed.connect(dock._on_commit_cuts)
	if dock.restore_cuts_btn:
		dock.restore_cuts_btn.pressed.connect(dock._on_restore_cuts)
	if dock.undo_btn:
		dock.undo_btn.pressed.connect(dock._on_history_undo)
	if dock.redo_btn:
		dock.redo_btn.pressed.connect(dock._on_history_redo)
	if dock.history_browser:
		dock.history_browser.navigate_requested.connect(dock._on_history_navigate)
	if dock.save_preset_btn:
		dock.save_preset_btn.pressed.connect(dock._on_save_preset)
	if dock.show_hud:
		dock.show_hud.toggled.connect(dock._on_show_hud_toggled)
	if dock.ui_motion:
		dock.ui_motion.item_selected.connect(dock._on_ui_motion_selected)
	if dock.ui_language:
		dock.ui_language.item_selected.connect(dock._on_ui_language_selected)
	if dock.translate_status:
		dock.translate_status.toggled.connect(dock._on_translate_status_toggled)
	if dock.power_user_overlays:
		dock.power_user_overlays.toggled.connect(dock._on_power_user_overlays_toggled)
	if dock.size_at_cursor:
		dock.size_at_cursor.toggled.connect(dock._on_size_at_cursor_toggled)
	if dock.draw_hover_preview:
		dock.draw_hover_preview.toggled.connect(dock._on_draw_hover_preview_toggled)
	if dock.show_selection_size:
		dock.show_selection_size.toggled.connect(dock._on_show_selection_size_toggled)
	if dock.overlay_colors_panel:
		dock.overlay_colors_panel.colors_changed.connect(dock._on_overlay_colors_changed)
	if dock.show_grid:
		dock.show_grid.toggled.connect(dock._on_show_grid_toggled)
	if dock.follow_grid:
		dock.follow_grid.toggled.connect(dock._on_follow_grid_toggled)
	if dock.debug_logs:
		dock.debug_logs.toggled.connect(dock._on_debug_logs_toggled)
	if dock._show_io_lines:
		dock._show_io_lines.toggled.connect(dock._on_show_io_lines_toggled)
	if dock.io_wire_mode_opt:
		dock.io_wire_mode_opt.item_selected.connect(dock._on_io_wire_mode_selected)
	if dock._show_subtract_preview:
		dock._show_subtract_preview.toggled.connect(dock._on_show_subtract_preview_toggled)
	if dock._prefab_library and dock._prefab_library.has_signal("save_requested"):
		dock._prefab_library.save_requested.connect(dock._on_prefab_save_requested)
	if dock._prefab_library and dock._prefab_library.has_signal("save_linked_requested"):
		dock._prefab_library.save_linked_requested.connect(dock._on_prefab_save_linked_requested)
	if dock._prefab_library and dock._prefab_library.has_signal("delete_requested"):
		dock._prefab_library.delete_requested.connect(dock._on_prefab_delete_requested)
	if dock._prefab_library and dock._prefab_library.has_signal("variant_add_requested"):
		dock._prefab_library.variant_add_requested.connect(dock._on_prefab_variant_add_requested)
	if dock._prefab_library and dock._prefab_library.has_signal("variant_remove_requested"):
		dock._prefab_library.variant_remove_requested.connect(
			dock._on_prefab_variant_remove_requested
		)
	if dock.bake_lightmap_uv2:
		dock.bake_lightmap_uv2.toggled.connect(dock._on_bake_lightmap_uv2_toggled)
	if dock.bake_navmesh:
		dock.bake_navmesh.toggled.connect(dock._on_bake_navmesh_toggled)
	if dock.bake_generate_occluders_check:
		dock.bake_generate_occluders_check.toggled.connect(
			func(_p: bool) -> void: dock._sync_bake_option_visibility()
		)
	if dock.bake_auto_connectors_check:
		dock.bake_auto_connectors_check.toggled.connect(
			func(_p: bool) -> void: dock._sync_bake_option_visibility()
		)
	if dock.bake_selected_btn:
		dock.bake_selected_btn.pressed.connect(dock._on_bake_selected)
	if dock.bake_changed_btn:
		dock.bake_changed_btn.pressed.connect(dock._on_bake_changed)
	if dock.bake_check_issues_btn:
		dock.bake_check_issues_btn.pressed.connect(dock._on_bake_check_issues)
	if dock.show_accepted_findings:
		dock.show_accepted_findings.toggled.connect(dock._on_show_accepted_toggled)
	if dock.validate_checks_btn:
		var checks_popup: PopupMenu = dock.validate_checks_btn.get_popup()
		dock.validate_checks_btn.about_to_popup.connect(dock._on_validate_checks_about_to_popup)
		checks_popup.index_pressed.connect(dock._on_validate_check_toggled)
	if dock.quick_play_camera_btn:
		dock.quick_play_camera_btn.pressed.connect(dock._on_quick_play_from_camera)
	if dock.quick_play_area_btn:
		dock.quick_play_area_btn.pressed.connect(dock._on_quick_play_selected_area)
	if dock.export_playtest_btn:
		dock.export_playtest_btn.pressed.connect(dock._on_export_playtest)
	if dock.export_game_scene_btn:
		dock.export_game_scene_btn.pressed.connect(dock._on_export_game_scene)
	if dock._spawn_validate_btn:
		dock._spawn_validate_btn.pressed.connect(dock._on_spawn_validate)
	if dock._spawn_auto_create_btn:
		dock._spawn_auto_create_btn.pressed.connect(dock._on_spawn_auto_create)
	if dock._show_spawn_debug:
		dock._show_spawn_debug.toggled.connect(dock._on_show_spawn_debug_toggled)
	if dock._playtest_player_picker and dock._playtest_player_picker.has_signal("resource_changed"):
		dock._playtest_player_picker.connect("resource_changed", dock._on_playtest_player_changed)
	if dock._playtest_player_feet_check:
		dock._playtest_player_feet_check.toggled.connect(dock._on_playtest_player_feet_toggled)
	if dock.live_sync_bake_check:
		dock.live_sync_bake_check.toggled.connect(dock._on_live_sync_bake_toggled)
	if dock.lock_baked_check:
		dock.lock_baked_check.toggled.connect(dock._on_lock_baked_toggled)
	if dock._example_library and dock._example_library.has_signal("load_requested"):
		dock._example_library.load_requested.connect(dock._on_example_load_requested)
	if dock.lm_target_opt:
		dock.lm_target_opt.get_popup().about_to_popup.connect(dock._refresh_lightmap_targets)
	if dock.lm_use_selected_btn:
		dock.lm_use_selected_btn.pressed.connect(dock._on_lightmap_use_selected)
	if dock.lm_preset_opt:
		dock.lm_preset_opt.item_selected.connect(
			func(idx: int) -> void: dock._save_user_pref("lightmap_preset", idx)
		)
	if dock.lm_bake_btn:
		dock.lm_bake_btn.pressed.connect(dock._on_lightmap_bake.bind(false))
	if dock.lm_bake_geo_btn:
		dock.lm_bake_geo_btn.pressed.connect(dock._on_lightmap_bake.bind(true))
