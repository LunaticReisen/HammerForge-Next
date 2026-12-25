extends SceneTree
## Probe: Patch 20 (Step 2 hide dot grid + Materials wide layout redesign)

const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFDragSystemType = preload("res://addons/hammerforge/systems/hf_drag_system.gd")
const HFGridSystemType = preload("res://addons/hammerforge/systems/hf_grid_system.gd")
const HFUserPrefsType = preload("res://addons/hammerforge/hf_user_prefs.gd")
const HFUpdateCheckType = preload("res://addons/hammerforge/hf_update_check.gd")
const HFConsolePanelType = preload("res://addons/hammerforge/ui/hf_console_panel.gd")
const HFPluginViewportInputType = preload("res://addons/hammerforge/plugin_viewport_input.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")

var _failed := 0


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("ok   ", label)
	else:
		_failed += 1
		print("FAIL ", label, "  ", detail)


class _DummyRoot extends Node3D:
	enum AxisLock { NONE = 0, X = 1, Y = 2, Z = 3 }
	var _grid_visible := true
	var _grid_snap := 0.5
	var grid_snap := 0.5
	var grid_major_line_frequency := 4
	var grid_plane_origin := Vector3.ZERO
	var last_brush_center := Vector3.ZERO
	var grid_axis_preference := AxisLock.Y
	var manual_axis_lock := false
	var axis_lock := AxisLock.NONE
	var grid_follow_brush := false
	var grid_mesh: MeshInstance3D = null
	var grid_material: ShaderMaterial = null
	var grid_system = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# T1: Step 2 (DRAG_HEIGHT) hides dot grid via set_cursor(Vector3.ZERO, false).
	var lroot := _DummyRoot.new()
	get_root().add_child(lroot)
	var gs := HFGridSystemType.new(lroot)
	lroot.grid_system = gs
	lroot.grid_mesh = MeshInstance3D.new()
	lroot.grid_material = ShaderMaterial.new()
	lroot.grid_material.shader = load("res://addons/hammerforge/editor_grid.gdshader") as Shader
	lroot.grid_mesh.material_override = lroot.grid_material
	lroot.add_child(lroot.grid_mesh)

	var ds := HFDragSystemType.new(lroot)
	ds.input_state.begin_drag(Vector3.ZERO, CSGShape3D.OPERATION_UNION, 0, 4, 2.0, Vector3.ONE, Vector2.ZERO, null)
	gs.set_cursor(Vector3(1.0, 0.0, 1.0), true)
	var visible_step1: bool = bool(lroot.grid_material.get_shader_parameter("cursor_visible"))
	ds.input_state.advance_to_height(Vector2.ZERO, false)
	ds.sync_drag_grid_visual()
	var visible_step2: bool = bool(lroot.grid_material.get_shader_parameter("cursor_visible"))
	_check("T1_step1_visible_step2_hidden", visible_step1 and not visible_step2, "s1=%s s2=%s" % [visible_step1, visible_step2])

	# T2: MaterialBrowser switches to wide single-row toolbar & hides drawer by default (0px).
	var mb := HFMaterialBrowserType.new()
	get_root().add_child(mb)
	var footer := HBoxContainer.new()
	var save_btn := Button.new()
	footer.add_child(save_btn)
	get_root().add_child(footer)
	mb.attach_footer_controls(footer, save_btn)
	await process_frame
	mb.size = Vector2(960, 260)
	mb._update_responsive_layout()
	var t2_ok := (
		mb.is_wide_layout()
		and not mb.is_blend_drawer_visible()
		and mb._wide_top_row.visible
		and not mb._search_row.visible
		and not mb._filter_row.visible
		and mb._layout_box.vertical
		and mb.is_footer_attached()
		and mb.hidden_swatch.get_parent() == footer
		and mb._new_blend_btn.get_parent() == footer
		and mb._size_slider.get_parent() == footer
		and mb._new_blend_btn.get_parent() != mb._wide_top_row
	)
	_check(
		"T2_wide_single_row_footer_controls_and_drawer_hidden",
		t2_ok,
		"wide=%s drawer=%s top=%s footer=%s" % [mb.is_wide_layout(), mb.is_blend_drawer_visible(), mb._wide_top_row.visible, mb.is_footer_attached()]
	)

	# T3: Narrow layout restores multi-row stacked controls cleanly while NoDraw stays docked in footer.
	mb.size = Vector2(320, 640)
	mb._update_responsive_layout()
	var t3_ok := (
		not mb.is_wide_layout()
		and not mb._wide_top_row.visible
		and mb._search_row.visible
		and mb._filter_row.visible
		and mb.hidden_swatch.get_parent() == footer
	)
	_check("T3_narrow_layout_restores_rows_keeps_nodraw", t3_ok)

	# T4: Non-PROTOTYPES view hides prototype color filter row.
	mb.size = Vector2(960, 260)
	mb._update_responsive_layout()
	mb._view_mode = HFMaterialBrowserType.ViewMode.IMPORTED
	mb._sync_filter_row_visibility()
	var t4_imported := not mb._color_filter_row.visible
	mb._view_mode = HFMaterialBrowserType.ViewMode.PROTOTYPES
	mb._sync_filter_row_visibility()
	var t4_proto := mb._color_filter_row.visible
	_check("T4_color_row_hidden_outside_prototypes", t4_imported and t4_proto)

	# T5: Blend recipe drawer opens on demand when given a Blend ShaderMaterial and closes cleanly.
	var shader := load("res://addons/hammerforge/shaders/hf_vertex_blend.gdshader") as Shader
	var bmat := ShaderMaterial.new()
	bmat.shader = shader
	bmat.set_meta("hf_blend_slot_paths", ["", "", "", ""])
	mb.show_blend_drawer_for(bmat)
	var shown := mb.is_blend_drawer_visible()
	mb.hide_blend_drawer()
	var hidden := not mb.is_blend_drawer_visible()
	_check("T5_blend_drawer_on_demand_toggle", shown and hidden)

	# T6: MenuButton multi-select folders & AME-139 refresh stability.
	var mm := MaterialManager.new()
	var m1 := StandardMaterial3D.new()
	m1.take_over_path("res://textures/alpha/a1.tres")
	var m2 := StandardMaterial3D.new()
	m2.take_over_path("res://textures/beta/b1.tres")
	mm.materials.append(m1)
	mm.materials.append(m2)
	mb.set_material_manager(mm)
	mb._view_mode = HFMaterialBrowserType.ViewMode.PALETTE
	mb.set_active_folders(["res://textures/alpha", "res://textures/beta"])
	var multi_ok: bool = (
		mb.get_active_folders().size() == 2
		and mb._passes_folder_filter("res://textures/alpha/a1.tres")
		and mb._passes_folder_filter("res://textures/beta/b1.tres")
		and not mb._passes_folder_filter("res://textures/gamma/c1.tres")
		and mb._view_toggle.text.contains("2")
	)
	mb._refresh_view_toggle_folders(true)
	var stay_ok: bool = (
		mb._view_mode == HFMaterialBrowserType.ViewMode.PALETTE
		and mb.get_active_folders().size() == 2
	)
	_check("T6_multiselect_folders_and_refresh_stability", multi_ok and stay_ok, "multi=%s stay=%s txt=%s" % [multi_ok, stay_ok, mb._view_toggle.text])

	# T7: Patch 22 defaults (layout, auto_spawn_player=true, safe missing is_dragging).
	var defs := HFUserPrefsType._defaults()
	var lr_probe := LevelRootType.new()
	var layout_ok: bool = (
		defs.get("bottom_modules") == ["materials"]
		and defs.get("workspace_layout", {}).get("split_mode") == 2
		and defs.get("bottom_workspace_layout", {}).get("split_mode") == 3
		and lr_probe.auto_spawn_player == true
	)
	var vs_stub := RefCounted.new()
	var plugin_stub := Node.new()
	var root_gd := GDScript.new()
	root_gd.source_code = "extends Node3D\nvar grid_system = null\nvar vertex_system = null\nvar input_state = null\nvar snap_system = null\nvar extrude_tool = null\n"
	root_gd.reload()
	var root_stub: Node3D = root_gd.new()
	root_stub.grid_system = gs
	root_stub.vertex_system = vs_stub
	HFPluginViewportInputType.sync_dot_grid_context(plugin_stub, root_stub, null, Vector2.ZERO, false)
	_check("T7_patch22_defaults_and_safe_bool", layout_ok, "bm=%s asp=%s" % [defs.get("bottom_modules"), lr_probe.auto_spawn_player])
	root_stub.free()
	plugin_stub.free()
	lr_probe.free()

	# T8: GitHub Releases update check parsing, comparison, snooze/disable/manual, and header button state.
	var sample_json := '{"tag_name":"v0.3.2","html_url":"https://github.com/LunaticReisen/HammerForge-Next/releases/tag/v0.3.2","name":"v0.3.2"}'.to_utf8_buffer()
	var rel := HFUpdateCheckType.release_from(sample_json)
	var newer_ok := HFUpdateCheckType.newer("0.3.2", "0.3.1a") and HFUpdateCheckType.newer("0.3.1", "0.3.1a") and not HFUpdateCheckType.newer("0.3.1a", "0.3.1a")
	var prefs := HFUserPrefsType.new()
	prefs.data = HFUserPrefsType._defaults()
	var now_t := 1000000.0
	prefs.set_pref(HFUpdateCheckType.LATER_UNTIL, now_t + 3600.0)
	var snoozed_auto := HFUpdateCheckType.why_not("0.3.1a", prefs, true, true, now_t, false) != ""
	var manual_bypass := HFUpdateCheckType.why_not("0.3.1a", prefs, true, true, now_t, true) == ""
	prefs.set_pref(HFUpdateCheckType.LATER_UNTIL, 0.0)
	prefs.set_pref(HFUpdateCheckType.ENABLED, false)
	var disabled_auto := HFUpdateCheckType.why_not("0.3.1a", prefs, true, true, now_t, false) != ""
	var cp := HFConsolePanelType.new()
	cp.set_prefs(prefs)
	var idle_txt := cp._version_btn.text
	cp.record_update({"latest": "0.3.2", "current": "0.3.1a", "url": str(rel.get("url", ""))})
	var update_txt := cp._version_btn.text
	var t8_ok: bool = (
		str(rel.get("version", "")) == "0.3.2"
		and newer_ok
		and snoozed_auto
		and manual_bypass
		and disabled_auto
		and not idle_txt.begins_with("↑")
		and update_txt == "v0.3.2"
		and cp._version_btn.icon != null
	)
	_check("T8_github_update_check_and_header_btn", t8_ok, "rel=%s idle=%s upd=%s" % [rel.get("version"), idle_txt, update_txt])
	cp.free()

	footer.free()
	mb.free()
	lroot.free()
	quit(1 if _failed > 0 else 0)
