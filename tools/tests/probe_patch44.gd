@tool
extends SceneTree

const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const HFKeymapType = preload("res://addons/hammerforge/hf_keymap.gd")
const HFUserPrefsType = preload("res://addons/hammerforge/hf_user_prefs.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: " + label)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p44", "HFVersion.DEV_BUILD == p44")

	# 2. T Cut-Through depth uses face.local_verts (not face.vertices)
	var lr := LevelRootType.new()
	root.add_child(lr)
	var wall := lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4.0, 3.0, 2.0),
		"center": Vector3(0.0, 1.5, 0.0),
		"operation": CSGShape3D.OPERATION_UNION,
		"brush_id": "wall_ct",
	}) as DraftBrushType
	_check(wall != null and not wall.faces.is_empty(), "wall created and has faces")
	var front_face_frame := Transform3D(Basis(Vector3.RIGHT, Vector3.BACK, Vector3.DOWN), Vector3(0.0, 1.5, 1.0))
	var ds = lr.drag_system
	var depth: float = ds._compute_cut_through_depth(wall, front_face_frame, Vector3(0.0, 1.5, 1.0))
	_check(absf(depth - 2.0) < 0.05, "Cut-through depth through 2m wall is ~2.0m (got %.3f)" % depth)
	# Ensure height-stage update_drag does not overwrite locked cut-through depth
	var ist = lr.input_state
	ist.begin_drag(Vector3.ZERO, CSGShape3D.OPERATION_SUBTRACTION, DraftBrushType.BrushShape.BOX, 4, -0.5, Vector3(2, 2, 2), Vector2(100, 100), front_face_frame)
	ist.drag_source_brush = wall
	ist.drag_cut_through_depth = depth
	var toggled: bool = ds.toggle_drag_cut_through()
	_check(toggled and ist.drag_cut_through, "toggle_drag_cut_through enables cut-through")
	_check(absf(ist.drag_height - (-depth)) < 0.01, "drag_height set to -depth")
	ist.advance_to_height(Vector2(100, 100), false)
	ds.update_drag(null, Vector2(100, 260))
	_check(absf(ist.drag_height - (-depth)) < 0.01, "update_drag height stage keeps locked cut-through depth")
	ist.cancel()

	# Also check world-space (no frame) cut-through depth
	var world_depth: float = ds._compute_cut_through_depth(wall, null, Vector3(0.0, 3.0, 0.0))
	_check(absf(world_depth - 3.0) < 0.05, "World-space cut-through depth is ~3.0m (got %.3f)" % world_depth)

	# 3. Runtime level_root._ready() enforces baked_container.visible = true
	var lr_src := FileAccess.get_file_as_string("res://addons/hammerforge/level_root.gd")
	_check(lr_src.contains("baked_container.visible = true"), "level_root.gd sets baked_container.visible = true in runtime _ready()")

	# 4. Baked-mode hide/isolate toast mentions temporary Draft view
	var vc_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_view_commands.gd")
	_check(vc_src.contains("temporarily switched to Draft view; Alt+H restores Baked view"), "plugin_view_commands.gd explains temporary Draft view on hide")
	_check(vc_src.contains("End Isolate restores Baked view"), "plugin_view_commands.gd explains temporary Draft view on isolate")

	# 5. Unified Knife shortcut C only (remove duplicate K)
	var km := HFKeymapType.load_or_default("")
	var kn_chord := km.chord_of("knife_tool", 0)
	var cl_chord := km.chord_of("tool_clip", 0)
	_check(int(kn_chord.get("keycode", 0)) == KEY_C, "knife_tool default keycode is KEY_C")
	_check(cl_chord.is_empty(), "tool_clip has no default binding")
	var rail_src := FileAccess.get_file_as_string("res://addons/hammerforge/ui/hf_build_left_rail.gd")
	var hud_src := FileAccess.get_file_as_string("res://addons/hammerforge/ui/hf_shortcut_overlay.gd")
	_check(rail_src.contains('"Cut / Knife (C)"') and not rail_src.contains("(C / K)"), "left rail tooltip shows C only")
	_check(hud_src.contains('["C", "Knife"]') and not hud_src.contains('["K", "Knife"]'), "shortcut overlay shows C for Knife")

	# 6. Modal tools precede _vertex_mode in plugin_viewport_input.gd
	var vi_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_viewport_input.gd")
	var idx_vtx := vi_src.find("if plugin._vertex_mode and root.vertex_system")
	var idx_inset := vi_src.find("is_inset_tool_active()")
	var idx_lc := vi_src.find("is_loop_cut_tool_active()")
	var idx_bv := vi_src.find("is_bevel_tool_active()")
	var idx_kn := vi_src.find("is_knife_tool_active()")
	_check(idx_vtx > 0 and idx_inset > 0 and idx_inset < idx_vtx, "Inset tool runs before _vertex_mode")
	_check(idx_lc > 0 and idx_lc < idx_vtx, "Loop Cut tool runs before _vertex_mode")
	_check(idx_bv > 0 and idx_bv < idx_vtx, "Bevel tool runs before _vertex_mode")
	_check(idx_kn > 0 and idx_kn < idx_vtx, "Knife tool runs before _vertex_mode")

	# 7. HFUserPrefs grid_snap_slider_step & grid_snap_presets
	var prefs := HFUserPrefsType.new()
	prefs.persistence_enabled = false
	prefs.data = HFUserPrefsType._defaults()
	_check(is_equal_approx(float(prefs.get_pref("grid_snap_slider_step")), 0.05), "Default grid_snap_slider_step is 0.05")
	_check(str(prefs.get_pref("grid_snap_presets")) == "0.125, 0.25, 0.5, 1.0, 2.0", "Default grid_snap_presets string")
	var parsed: Array[float] = HFUserPrefsType.parse_grid_snap_presets("2, 0.25; 1.0 0.25 bad -3 0.05")
	_check(parsed.size() == 4 and is_equal_approx(parsed[0], 0.05) and is_equal_approx(parsed[1], 0.25) and is_equal_approx(parsed[2], 1.0) and is_equal_approx(parsed[3], 2.0), "parse_grid_snap_presets sorts/dedups/filters")
	var fallback: Array[float] = HFUserPrefsType.parse_grid_snap_presets("invalid")
	_check(fallback.size() == 5 and is_equal_approx(fallback[0], 0.125), "parse_grid_snap_presets falls back on invalid input")

	# 8. HFContextToolbar slider stays alive in-place (no rebuild), 0.05 step, wheel preset cycling, cut chip width
	var host := Control.new()
	root.add_child(host)
	var tb := HFContextToolbarType.new()
	tb.set_user_prefs(prefs)
	host.add_child(tb)
	var received_snaps: Array = []
	tb.action_requested.connect(func(act: String, args: Array):
		if act == "set_grid_snap" and not args.is_empty():
			received_snaps.append(float(args[0]))
	)
	tb.update_state({"has_root": true, "brush_count": 1, "tool": 1, "grid_snap_size": 0.15, "grid_snap_enabled": true})
	var snap_btn := tb.find_child("BrushSnapGridBtn", true, false) as Button
	_check(snap_btn != null, "BrushSnapGridBtn exists")
	tb._open_snap_popover(snap_btn)
	var sl_before := tb._snap_slider
	_check(sl_before != null and is_instance_valid(sl_before), "SnapStepSlider created")
	_check(is_equal_approx(sl_before.step, 0.05), "SnapStepSlider step is 0.05")
	var sl_id := sl_before.get_instance_id()
	sl_before.value = 0.35
	_check(tb._snap_slider != null and is_instance_valid(tb._snap_slider) and tb._snap_slider.get_instance_id() == sl_id, "SnapStepSlider NOT destroyed/rebuilt on value_changed")
	_check(tb._snap_val_lbl != null and tb._snap_val_lbl.text == "0.35m", "SnapValLbl updates in place to 0.35m")

	# Wheel cycle presets directly on # button (0.15 -> up 0.25, down 0.125)
	_check(is_equal_approx(HFContextToolbarType._cycle_preset_value(0.15, [0.125, 0.25, 0.5, 1.0, 2.0], 1), 0.25), "Preset wheel up from 0.15 -> 0.25")
	_check(is_equal_approx(HFContextToolbarType._cycle_preset_value(0.15, [0.125, 0.25, 0.5, 1.0, 2.0], -1), 0.125), "Preset wheel down from 0.15 -> 0.125")
	_check(is_equal_approx(HFContextToolbarType._cycle_preset_value(0.125, [0.125, 0.25, 0.5, 1.0, 2.0], -1), 0.125), "Preset wheel down clamps at min")
	_check(is_equal_approx(HFContextToolbarType._cycle_preset_value(2.0, [0.125, 0.25, 0.5, 1.0, 2.0], 1), 2.0), "Preset wheel up clamps at max")

	# Cut mode chip has no fixed 52px blank space
	tb.update_state({"has_root": true, "cut_mode": true, "knife_points": 0, "knife_live_angle": -1.0})
	_check(tb._mode_chip.custom_minimum_size.x == 0.0, "CUT _mode_chip custom_minimum_size.x is 0.0")
	_check(tb._mode_chip.text == "", "CUT _mode_chip text is empty when idle")

	# 9. dock.tscn GridSnap step = 0.001
	var dock_tscn := FileAccess.get_file_as_string("res://addons/hammerforge/dock.tscn")
	var gs_pos := dock_tscn.find('[node name="GridSnap"')
	var gs_slice := dock_tscn.substr(gs_pos, 180)
	_check(gs_slice.contains("step = 0.001"), "dock.tscn GridSnap step is 0.001")

	# 10. HFMaterialBrowser.set_selected_index does not auto-open blend drawer unless requested
	var mb := HFMaterialBrowserType.new()
	root.add_child(mb)
	var blend_mat := HFBlendMaterialHelperType.create_blend_material("", [], true)
	if lr.material_manager != null and blend_mat != null:
		lr.material_manager.materials.append(blend_mat)
		var b_idx := lr.material_manager.materials.size() - 1
		mb._material_manager = lr.material_manager
		mb.set_selected_index(b_idx)
		_check(not mb.is_blend_drawer_visible(), "set_selected_index(blend_idx) does NOT auto-open blend drawer")
		mb.set_selected_index(b_idx, true)
		_check(mb.is_blend_drawer_visible(), "set_selected_index(blend_idx, true) DOES open blend drawer")
	else:
		_check(false, "Could not create blend material for probe")

	# 11. HFConsoleControls handles text/number rows in GROUPS
	var cc_src := FileAccess.get_file_as_string("res://addons/hammerforge/ui/hf_console_controls.gd")
	_check(cc_src.contains('elif rkind == "number":') and cc_src.contains('elif rkind == "text":'), "HFConsoleControls builds number & text rows in GROUPS")
	_check(cc_src.contains('"grid_snap_slider_step"') and cc_src.contains('"grid_snap_presets"'), "HFConsoleControls exposes grid snap step and presets")

	host.free()
	mb.free()
	lr.free()

	print("PROBE_PATCH44: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
