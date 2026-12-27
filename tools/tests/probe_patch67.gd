extends SceneTree

const HFUserPrefs = preload("res://addons/hammerforge/hf_user_prefs.gd")
const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFBuildLeftRail = preload("res://addons/hammerforge/ui/hf_build_left_rail.gd")
const HFShortcutOverlay = preload("res://addons/hammerforge/ui/hf_shortcut_overlay.gd")
const HFViewportCornerBar = preload("res://addons/hammerforge/ui/hf_viewport_corner_bar.gd")
const HFContextToolbar = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFConsoleControls = preload("res://addons/hammerforge/ui/hf_console_controls.gd")
const HFPluginOverlays = preload("res://addons/hammerforge/plugin_overlays.gd")
const LevelRootScript = preload("res://addons/hammerforge/level_root.gd")
const HFUpdateCheck = preload("res://addons/hammerforge/hf_update_check.gd")
const HFUpdateInstaller = preload("res://addons/hammerforge/hf_update_installer.gd")
const HFVersion = preload("res://addons/hammerforge/hf_version.gd")
const HFLogicRegistry = preload("res://addons/hammerforge/hf_logic_registry.gd")
const HFObjectLogicInspector = preload("res://addons/hammerforge/ui/hf_object_logic_inspector.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("[FAIL] %s" % label)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. HFUserPrefs defaults & clamping
	var prefs := HFUserPrefs.new()
	prefs.persistence_enabled = false
	_check(absf(float(prefs.get_pref("viewport_hud_scale", -1.0)) - 1.0) < 0.001, "default viewport_hud_scale == 1.0")
	_check(bool(prefs.get_pref("viewport_hud_auto_scale", false)) == true, "default viewport_hud_auto_scale == true")
	prefs.set_pref("viewport_hud_scale", 3.0)
	_check(absf(float(prefs.get_pref("viewport_hud_scale")) - 1.5) < 0.001, "viewport_hud_scale clamped to max 1.5")
	prefs.set_pref("viewport_hud_scale", 0.2)
	_check(absf(float(prefs.get_pref("viewport_hud_scale")) - 0.75) < 0.001, "viewport_hud_scale clamped to min 0.75")
	prefs.set_pref("viewport_hud_scale", 1.0)

	# 2. Auto-scale monotonicity & bounds
	var s_small := HFEditorTheme.compute_viewport_auto_scale(Vector2(640, 400), 1.0)
	var s_std := HFEditorTheme.compute_viewport_auto_scale(Vector2(1280, 720), 1.0)
	var s_big := HFEditorTheme.compute_viewport_auto_scale(Vector2(2560, 1440), 1.0)
	_check(s_small >= 0.82 and s_small < s_std, "auto scale shrinks cleanly for small viewport")
	_check(absf(s_std - 1.0) < 0.001, "auto scale == 1.0 at 1280x720")
	_check(s_big > s_std and s_big <= 1.15, "auto scale grows gently and caps at 1.15")

	# 3. Effective scale does not mutate saved preference
	var fake_host := Control.new()
	fake_host.size = Vector2(1280, 800)
	root.add_child(fake_host)
	var eff := HFEditorTheme.get_hud_scale(fake_host, prefs, 2.0)
	_check(eff > 1.5 and eff < 2.2, "effective scale respects editor_scale=2.0 with small logical viewport")
	_check(absf(float(prefs.get_pref("viewport_hud_scale")) - 1.0) < 0.001, "get_hud_scale never mutates saved pref")

	# 4. Left rail applies scale
	var rail := HFBuildLeftRail.new()
	root.add_child(rail)
	rail.apply_hud_scale(1.5)
	var draw_btn: Button = rail._mode_buttons.get("draw")
	_check(draw_btn != null and draw_btn.custom_minimum_size.x >= 46.0, "left rail buttons scale at 1.5x")
	rail.queue_free()

	# 5. Shortcut overlay applies scale
	var hud := HFShortcutOverlay.new()
	root.add_child(hud)
	hud.update_context({"tool": 1})
	hud.apply_hud_scale(1.5)
	_check(hud.custom_minimum_size.x >= 248.0, "shortcut overlay width scales at 1.5x")
	_check(hud._title_label.get_theme_font_size("font_size") >= 16, "shortcut overlay title font scales at 1.5x")

	# 6. Top-right anchor avoids XYZ gizmo at 2.0x editor_scale
	HFPluginOverlays._anchor_overlay(hud, ["top_right", Vector2(12.0, 108.0)], 2.0)
	_check(absf(hud.offset_top - 216.0) < 0.5, "top_right hud offset_top scales to 216px at 2.0x editor_scale")
	_check(absf(hud.offset_right + 24.0) < 0.5, "top_right hud offset_right scales to -24px at 2.0x editor_scale")
	hud.queue_free()

	# 7. Corner bar applies scale uniformly
	var corner := HFViewportCornerBar.new()
	root.add_child(corner)
	corner.apply_hud_scale(1.5)
	_check(corner._filter_btn.get_theme_font_size("font_size") == 18, "corner bar font_size scales to 18 at 1.5x")
	_check(corner._filter_btn.get_theme_constant("icon_max_width") == 21, "corner bar icon_max_width scales to 21 at 1.5x")
	_check(absf(corner._filter_btn.custom_minimum_size.y - 39.0) < 0.5, "corner bar button height scales to 39 at 1.5x")
	corner.queue_free()

	# 8. Context toolbar applies scale
	var ctx_bar := HFContextToolbar.new()
	root.add_child(ctx_bar)
	ctx_bar.apply_hud_scale(1.5)
	_check(ctx_bar._mode_chip.get_theme_font_size("font_size") == 18, "context toolbar mode_chip font scales to 18 at 1.5x")
	_check(absf(ctx_bar._mode_chip.custom_minimum_size.y - 39.0) < 0.5, "context toolbar mode_chip height scales to 39 at 1.5x")
	ctx_bar.queue_free()

	# 9. Console controls scale slider + Auto reset button
	var cc := HFConsoleControls.new()
	root.add_child(cc)
	cc.set_prefs(prefs)
	var scale_entry: Dictionary = {}
	for entry in cc._rows:
		if str(entry["spec"].get("pref", "")) == "viewport_hud_scale":
			scale_entry = entry
			break
	_check(not scale_entry.is_empty(), "HFConsoleControls has viewport_hud_scale row")
	if not scale_entry.is_empty():
		var sl: HSlider = scale_entry["control"]
		var rbtn: Button = scale_entry["reset_btn"]
		sl.value = 1.35
		_check(absf(float(prefs.get_pref("viewport_hud_scale")) - 1.35) < 0.001, "slider writes viewport_hud_scale pref")
		rbtn.pressed.emit()
		_check(absf(sl.value - 1.0) < 0.001, "Auto button resets slider to 1.0")
		_check(absf(float(prefs.get_pref("viewport_hud_scale")) - 1.0) < 0.001, "Auto button resets pref to 1.0")
		var sl_holder: Control = scale_entry["container"]
		var sl_lbl: Label = sl_holder.get_child(0).get_child(0) as Label
		_check(sl_lbl != null and not sl_lbl.clip_text and sl_lbl.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART, "scale slider label wraps without ellipsis clipping")
	_check(cc._columns is GridContainer, "HFConsoleControls uses responsive GridContainer")
	if not cc._group_boxes.is_empty():
		var first_box: PanelContainer = cc._group_boxes[0]["node"] as PanelContainer
		_check(first_box != null and first_box.custom_minimum_size.x >= 300.0, "group card min width >= 300")
		_check(first_box != null and first_box.size_flags_horizontal == Control.SIZE_EXPAND_FILL, "group card expands horizontally")
	cc._scroll.size = Vector2(360, 400)
	cc._update_column_count()
	_check(cc._columns.columns == 1, "narrow viewport collapses prefs to 1 column")
	cc._scroll.size = Vector2(1100, 400)
	cc._update_column_count()
	_check(cc._columns.columns >= 3, "wide viewport expands prefs to >= 3 columns")
	cc.queue_free()
	fake_host.queue_free()

	# 10. 3D ray height projection + top-down fallback + legacy pixel fallback
	_check(bool(prefs.get_pref("height_drag_legacy_pixel_mode", true)) == false, "default height_drag_legacy_pixel_mode == false")
	var lr: Node3D = LevelRootScript.new()
	root.add_child(lr)
	_check(absf(float(lr.height_pixels_per_unit) - 32.0) < 0.001, "default height_pixels_per_unit == 32.0")
	var ds = lr.drag_system
	ds.input_state.drag_origin = Vector3.ZERO
	ds.input_state.drag_end = Vector3(2.0, 0.0, 2.0)
	ds.input_state.drag_on_face = false

	var sv := SubViewport.new()
	sv.size = Vector2i(1280, 720)
	root.add_child(sv)
	var cam := Camera3D.new()
	sv.add_child(cam)
	cam.look_at_from_position(Vector3(8.0, 4.0, 8.0), Vector3(2.0, 0.0, 2.0), Vector3.UP)
	var start_px := cam.unproject_position(Vector3(2.0, 0.0, 2.0))
	var up_px := cam.unproject_position(Vector3(2.0, 2.0, 2.0))
	var down_px := cam.unproject_position(Vector3(2.0, -2.0, 2.0))
	var h_up: float = ds._height_from_mouse(cam, up_px, start_px, 0.5)
	var h_down: float = ds._height_from_mouse(cam, down_px, start_px, 0.5)
	_check(h_up > 1.5 and h_up < 3.5, "ray height tracks upward cursor movement (got %.2f)" % h_up)
	_check(h_down < -0.5 and h_down > -2.5, "ray height supports negative depth (got %.2f)" % h_down)

	# Extreme top-down camera falls back to damped pixel drag without exploding
	cam.look_at_from_position(Vector3(2.0, 20.0, 2.0), Vector3(2.0, 0.0, 2.0), Vector3.FORWARD)
	var h_top: float = ds._height_from_mouse(cam, Vector2(640, 296), Vector2(640, 360), 1.0)
	_check(absf(h_top - 3.0) < 0.05, "top-down view falls back to 32 px/m pixel drag (got %.2f)" % h_top)

	# Explicit legacy pixel mode uses 32 px/m even on angled camera
	lr.height_drag_legacy_pixel_mode = true
	cam.look_at_from_position(Vector3(8.0, 4.0, 8.0), Vector3(2.0, 0.0, 2.0), Vector3.UP)
	var h_leg: float = ds._height_from_mouse(cam, Vector2(640, 296), Vector2(640, 360), 1.0)
	_check(absf(h_leg - 3.0) < 0.05, "legacy pixel mode uses 32 px/m (got %.2f)" % h_leg)

	sv.queue_free()
	lr.queue_free()

	# 11. Version comparison, release ZIP parsing, and safe ZIP installer
	_check(HFVersion.display_tag(true) == "v0.3.7", "HFVersion.display_tag == v0.3.7")
	_check(HFUpdateCheck.newer("0.3.5.1", "0.3.5") == true, "0.3.5.1 > 0.3.5")
	_check(HFUpdateCheck.newer("0.3.5a", "0.3.5") == true, "0.3.5a > 0.3.5")
	_check(HFUpdateCheck.newer("0.3.5b", "0.3.5a") == true, "0.3.5b > 0.3.5a")
	_check(HFUpdateCheck.newer("0.3.6", "0.3.5b") == true, "0.3.6 > 0.3.5b")
	_check(HFUpdateCheck.newer("0.3.5", "0.3.5-alpha") == true, "0.3.5 > 0.3.5-alpha")
	_check(HFUpdateCheck.newer("0.3.5a", "0.3.5-alpha") == true, "0.3.5a > 0.3.5-alpha")
	_check(HFUpdateCheck.newer("0.3.5", "0.3.5a") == false, "0.3.5 is NOT newer than 0.3.5a")

	var json_with_asset := JSON.stringify({
		"tag_name": "v0.3.5.1",
		"html_url": "https://example.com/rel",
		"zipball_url": "https://example.com/zipball",
		"assets": [
			{"name": "notes.txt", "browser_download_url": "https://example.com/notes.txt"},
			{"name": "hammerforge-next.zip", "browser_download_url": "https://example.com/hf.zip"},
		],
		"body": "Bug fixes"
	}).to_utf8_buffer()
	var parsed_asset := HFUpdateCheck.release_from(json_with_asset)
	_check(str(parsed_asset.get("zip_url", "")) == "https://example.com/hf.zip", "release_from prefers .zip asset URL")

	var json_zipball := JSON.stringify({
		"tag_name": "v0.3.6",
		"zipball_url": "https://example.com/zipball",
	}).to_utf8_buffer()
	var parsed_zipball := HFUpdateCheck.release_from(json_zipball)
	_check(str(parsed_zipball.get("zip_url", "")) == "https://example.com/zipball", "release_from falls back to zipball_url")

	var tmp_zip := ProjectSettings.globalize_path("user://_probe_update_test.zip")
	var tmp_out := ProjectSettings.globalize_path("user://_probe_update_target")
	var packer := ZIPPacker.new()
	_check(packer.open(tmp_zip) == OK, "ZIPPacker opened temp archive")
	packer.start_file("HammerForge-Next-main/addons/hammerforge/plugin.cfg")
	packer.write_file('[plugin]\nversion="0.3.5.1"\n'.to_utf8_buffer())
	packer.close_file()
	packer.start_file("HammerForge-Next-main/addons/hammerforge/hello.txt")
	packer.write_file("hello-update".to_utf8_buffer())
	packer.close_file()
	packer.start_file("HammerForge-Next-main/addons/hammerforge/../evil.txt")
	packer.write_file("bad".to_utf8_buffer())
	packer.close_file()
	packer.close()

	var inst_res := HFUpdateInstaller.install_from_zip(tmp_zip, tmp_out)
	_check(bool(inst_res.get("ok", false)) == true, "install_from_zip succeeded")
	_check(int(inst_res.get("files_written", 0)) == 2, "install_from_zip wrote 2 safe files")
	_check(int(inst_res.get("skipped_unsafe", 0)) == 1, "install_from_zip skipped path traversal entry")
	_check(FileAccess.get_file_as_string(tmp_out.path_join("hello.txt")) == "hello-update", "installed file content matches")
	_check(not FileAccess.file_exists(tmp_out.get_base_dir().path_join("evil.txt")), "evil.txt was not written outside target")
	# Cleanup temp artifacts
	for fn in ["plugin.cfg", "hello.txt"]:
		if FileAccess.file_exists(tmp_out.path_join(fn)):
			DirAccess.remove_absolute(tmp_out.path_join(fn))
	if DirAccess.dir_exists_absolute(tmp_out):
		DirAccess.remove_absolute(tmp_out)
	if FileAccess.file_exists(tmp_zip):
		DirAccess.remove_absolute(tmp_zip)

	# 12. Left rail center_left top-locked anchor + uniform slot template
	var anchor_cfg: Array = HFPluginOverlays.VIEWPORT_OVERLAY_ANCHORS.get("_build_left_rail", [])
	_check(anchor_cfg.size() == 2 and str(anchor_cfg[0]) == "center_left", "left rail uses center_left anchor")
	var rail2 := HFBuildLeftRail.new()
	root.add_child(rail2)
	var b_draw: Button = rail2._mode_buttons.get("draw")
	var b_blend: Button = rail2._mode_buttons.get("blend_paint")
	var b_box: Button = rail2._shape_buttons.get(0)
	_check(b_draw != null and b_blend != null and b_box != null, "left rail slots created")
	if b_draw and b_blend and b_box:
		_check(b_draw.custom_minimum_size == b_blend.custom_minimum_size and b_blend.custom_minimum_size == b_box.custom_minimum_size, "all rail buttons share identical slot size")
		_check(not b_draw.expand_icon and not b_blend.expand_icon and not b_box.expand_icon, "all rail buttons share expand_icon=false")
		_check(b_draw.get_theme_constant("icon_max_width") == b_blend.get_theme_constant("icon_max_width"), "EditorIcon and SVG slots share icon_max_width")
	_check(rail2._dividers.size() == 2, "left rail uses uniform custom dividers")
	_check(rail2.get_stable_center_half_height() > 0.0, "left rail exposes stable center half height")
	rail2.sync_state({"tool": 0})
	HFPluginOverlays._anchor_overlay(rail2, anchor_cfg)
	var top_draw := rail2.offset_top
	rail2.sync_state({"tool": 1})
	HFPluginOverlays._anchor_overlay(rail2, anchor_cfg)
	var top_select := rail2.offset_top
	rail2.sync_state({"blend_paint_mode": true, "tool": 1})
	HFPluginOverlays._anchor_overlay(rail2, anchor_cfg)
	var top_blend := rail2.offset_top
	_check(is_equal_approx(top_draw, top_select) and is_equal_approx(top_select, top_blend), "left rail offset_top stays locked across mode switches")
	# 12b. Floating popover headers, invisible corner grips & dock-snap thresholds
	_check(rail2._build_header != null and rail2._build_close_btn != null, "build popover has draggable header and close button")
	_check(rail2._build_resize_grip != null and rail2._build_resize_grip.mouse_default_cursor_shape == Control.CURSOR_FDIAGSIZE, "build popover has invisible corner resize grip")
	_check(rail2._struct_resize_grip != null and rail2._struct_resize_grip.mouse_default_cursor_shape == Control.CURSOR_FDIAGSIZE, "struct popover has invisible corner resize grip")
	rail2.position = Vector2(12.0, 200.0)
	rail2.size = Vector2(42.0, 320.0)
	var dpos := rail2._compute_docked_popover_pos(Vector2(1280.0, 720.0), Vector2(308.0, 260.0))
	_check(is_equal_approx(dpos.x, 62.0) and is_equal_approx(dpos.y, 230.0), "docked popover centers vertically beside rail")
	rail2._build_popup.size = Vector2(308.0, 260.0)
	rail2._build_popup.position = dpos
	rail2._build_docked = true
	rail2._build_user_moved = false
	rail2._build_drag_start_mouse = Vector2(100.0, 250.0)
	rail2._build_drag_start_pos = dpos
	rail2._apply_dock_snap_move(false, Vector2(115.0, 255.0), Vector2(1280.0, 720.0))
	_check(rail2._build_docked and rail2._build_popup.position.is_equal_approx(dpos), "drag below detach threshold stays docked")
	rail2._apply_dock_snap_move(false, Vector2(160.0, 255.0), Vector2(1280.0, 720.0))
	_check(not rail2._build_docked and rail2._build_popup.position.x > dpos.x + 20.0, "drag past detach threshold detaches popover")
	rail2._build_drag_start_mouse = Vector2(160.0, 255.0)
	rail2._build_drag_start_pos = rail2._build_popup.position
	rail2._apply_dock_snap_move(false, Vector2(108.0, 255.0), Vector2(1280.0, 720.0))
	_check(rail2._build_docked and rail2._build_popup.position.is_equal_approx(dpos), "dragging back near rail re-snaps popover")
	rail2.refresh_theme_colors(null)
	var rail_sb := rail2.get_theme_stylebox("panel") as StyleBoxFlat
	var build_sb := rail2._build_popup.get_theme_stylebox("panel") as StyleBoxFlat
	var struct_sb := rail2._struct_popup.get_theme_stylebox("panel") as StyleBoxFlat
	_check(
		rail_sb != null and build_sb != null and struct_sb != null
		and is_equal_approx(rail_sb.bg_color.a, 0.94)
		and is_equal_approx(build_sb.bg_color.a, 0.94)
		and is_equal_approx(struct_sb.bg_color.a, 0.94),
		"left rail, build popover, and structure popover share 0.94 opacity"
	)
	rail2.queue_free()

	# 13. HFLogicRegistry + JSON config + Pick .gd + AnimationPlayer preview row
	HFLogicRegistry.clear()
	var reg_res := HFLogicRegistry.register_script("test_door", {
		"label": "Test Door",
		"script": "res://addons/hammerforge/hf_logic_registry.gd",
		"prop_labels": {"move_offset": "移动距离"},
		"preview_method": "hf_preview_toggle",
	})
	_check(bool(reg_res.get("ok", false)) == true, "HFLogicRegistry.register_script succeeds")
	_check(HFLogicRegistry.get_prop_label("move_offset", "res://addons/hammerforge/hf_logic_registry.gd") == "移动距离", "HFLogicRegistry resolves prop_labels")
	HFLogicRegistry.unregister_script("test_door")
	_check(HFLogicRegistry.get_prop_label("move_offset", "res://addons/hammerforge/hf_logic_registry.gd") == "", "HFLogicRegistry.unregister_script clears entry")

	var tmp_json := "user://_probe_logic.json"
	var jf := FileAccess.open(tmp_json, FileAccess.WRITE)
	jf.store_string(JSON.stringify({
		"logic_scripts": [{
			"label": "JSON Logic",
			"script": "res://addons/hammerforge/hf_logic_registry.gd",
			"prop_labels": {"delay": "延迟(秒)"}
		}]
	}))
	jf.close()
	var json_entries := HFLogicRegistry.load_project_config(tmp_json)
	_check(json_entries.size() == 1 and str(json_entries[0].get("label", "")) == "JSON Logic", "HFLogicRegistry loads project JSON config")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_json))

	var insp := HFObjectLogicInspector.new()
	root.add_child(insp)
	_check(insp._pick_script_btn != null and insp._convert_static_btn != null, "logic inspector exposes Pick .gd and Convert to prop_detail buttons")
	var anim_holder := Node3D.new()
	var ap := AnimationPlayer.new()
	var lib := AnimationLibrary.new()
	lib.add_animation("idle", Animation.new())
	ap.add_animation_library("", lib)
	anim_holder.add_child(ap)
	root.add_child(anim_holder)
	_check(HFObjectLogicInspector._find_animation_player(anim_holder) == ap, "_find_animation_player detects child AnimationPlayer")
	insp._target = anim_holder
	insp._rebuild()
	_check(insp._anim_row.visible == true, "logic inspector reveals AnimationPlayer preview row")
	insp.queue_free()
	anim_holder.queue_free()

	# 14. HFObjectBrowser keeps single top toolbar row (no wide left filter column)
	var obj_browser := HFObjectBrowser.new()
	root.add_child(obj_browser)
	obj_browser.size = Vector2(900.0, 260.0)
	obj_browser._update_responsive_layout()
	_check(obj_browser._layout_box.vertical == true, "HFObjectBrowser keeps vertical top-toolbar layout in wide mode")
	_check(obj_browser._cat_menu_btn != null and not obj_browser._cat_section.visible, "HFObjectBrowser uses top _cat_menu_btn instead of side _cat_section")
	obj_browser.queue_free()

	print("probe_patch67: %d/%d passed, %d failed" % [_passed, _passed + _failed, _failed])
	quit(0 if _failed == 0 else 1)
