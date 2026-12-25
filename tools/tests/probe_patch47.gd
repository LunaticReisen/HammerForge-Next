@tool
extends SceneTree

const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const HFBakeSystemType = preload("res://addons/hammerforge/systems/hf_bake_system.gd")
const HFKeymapType = preload("res://addons/hammerforge/hf_keymap.gd")
const HFShapeIconsType = preload("res://addons/hammerforge/ui/hf_shape_icons.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFPlaytestRequestType = preload("res://addons/hammerforge/hf_playtest_request.gd")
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
	_check(HFVersionType.DEV_BUILD == "p47", "HFVersion.DEV_BUILD == p47")

	# 2. Shift+F Draw on Face shortcut
	var km := HFKeymapType.load_or_default("")
	var dof_chord := km.chord_of("toggle_draw_on_face", 0)
	_check(int(dof_chord.get("keycode", 0)) == KEY_F and bool(dof_chord.get("shift", false)), "toggle_draw_on_face defaults to Shift+F")
	var hud_src := FileAccess.get_file_as_string("res://addons/hammerforge/ui/hf_shortcut_overlay.gd")
	_check(hud_src.contains('["Shift+F", "Draw on Face"]'), "hf_shortcut_overlay.gd lists Shift+F Draw on Face")

	# 3. 6 new HUD SVG icons load as valid textures
	for key in ["draw_on_face", "blend_brush", "brush_radius", "brush_strength", "weight_heatmap", "reset_undo"]:
		var tex := HFShapeIconsType.get_hud_icon(key)
		_check(tex != null, "HUD icon loaded: " + key)

	# 4. HFContextToolbar Blend Paint bar: Option A (wide) vs Option B (compact/high-DPI)
	var host := Control.new()
	host.size = Vector2(1280, 720)
	root.add_child(host)
	var tb := HFContextToolbarType.new()
	host.add_child(tb)
	var emitted_radii: Array = []
	tb.action_requested.connect(func(act: String, args: Array):
		if act == "blend_paint_radius" and not args.is_empty():
			emitted_radii.append(float(args[0]))
	)
	tb.set_viewport_width(1280.0)
	tb.update_state({
		"has_root": true,
		"blend_paint_mode": true,
		"blend_paint_channel": 1,
		"blend_paint_radius": 1.5,
		"blend_paint_strength": 0.65,
		"blend_paint_weight_preview": false,
	})
	var bsec: HBoxContainer = tb._sections.get(HFContextToolbarType.Context.BLEND_PAINT)
	var inline_box := bsec.get_node_or_null("BlendParamsInline") as Control
	var pills_box := bsec.get_node_or_null("BlendParamsPills") as Control
	_check(tb._mode_chip.icon != null and tb._mode_chip.text == "", "Blend Paint mode chip is icon-only")
	_check(inline_box != null and inline_box.visible, "Option A BlendParamsInline visible at 1280px")
	_check(pills_box != null and not pills_box.visible, "Option B BlendParamsPills hidden at 1280px")
	_check(bsec.find_child("BlendChTray", true, false) != null, "BlendChTray exists")
	for i in range(4):
		_check(bsec.find_child("BlendChBtn%d" % i, true, false) != null, "BlendChBtn%d exists" % i)
	var w_btn := bsec.get_node_or_null("BlendWeightsBtn") as Button
	var r_btn := bsec.get_node_or_null("BlendResetBtn") as Button
	var d_btn := bsec.get_node_or_null("BlendDoneBtn") as Button
	_check(w_btn != null and w_btn.icon != null and w_btn.text == "", "BlendWeightsBtn is icon-only")
	_check(r_btn != null and r_btn.icon != null and r_btn.text == "", "BlendResetBtn is icon-only")
	_check(d_btn != null and d_btn.icon != null and d_btn.text == "", "BlendDoneBtn is icon-only")

	# Switch to compact (simulating narrow / high-DPI viewport)
	tb.set_viewport_width(800.0)
	_check(not inline_box.visible, "BlendParamsInline hidden in compact/high-DPI mode")
	_check(pills_box.visible, "BlendParamsPills visible in compact/high-DPI mode")
	var r_pill := pills_box.get_node_or_null("BlendRadiusPillBtn") as Button
	_check(r_pill != null and r_pill.text.begins_with("1.5m"), "BlendRadiusPillBtn shows 1.5m")
	tb._open_blend_param_popover("radius", r_pill)
	var pop_sl := tb._blend_pop_slider
	_check(pop_sl != null and is_instance_valid(pop_sl), "Blend popover slider created")
	var pop_sl_id := pop_sl.get_instance_id()
	pop_sl.value = 3.0
	_check(tb._blend_pop_slider != null and tb._blend_pop_slider.get_instance_id() == pop_sl_id, "Blend popover slider NOT rebuilt on value_changed")
	_check(tb._blend_pop_val_lbl != null and tb._blend_pop_val_lbl.text == "3.0m", "Blend popover readout updates in place")
	tb._close_overlay_menu()

	# Wheel on radius pill adjusts radius and emits signal
	var wheel_up := InputEventMouseButton.new()
	wheel_up.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_up.pressed = true
	tb._on_blend_param_gui_input(wheel_up, "radius", r_pill)
	_check(not emitted_radii.is_empty() and absf(emitted_radii[emitted_radii.size() - 1] - 3.2) < 0.01, "Wheel up on BlendRadiusPillBtn steps 3.0 -> 3.2")

	# 5. Geometry fingerprint & stale bake / LightmapGI detection
	var scene_holder := Node3D.new()
	root.add_child(scene_holder)
	var lr := LevelRootType.new()
	scene_holder.add_child(lr)
	var b1 := lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2.0, 2.0, 2.0),
		"center": Vector3(0.0, 1.0, 0.0),
		"operation": CSGShape3D.OPERATION_UNION,
		"brush_id": "fp_b1",
	})
	_check(b1 != null, "Created brush fp_b1")
	var h1: int = lr.bake_system.compute_geometry_fingerprint()
	var baked := Node3D.new()
	baked.name = "BakedGeometry"
	lr.add_child(baked)
	lr.baked_container = baked
	baked.add_child(MeshInstance3D.new())
	baked.set_meta(HFBakeSystemType.BAKED_GEO_HASH_META, h1)
	baked.set_meta(HFBakeSystemType.BAKED_TIME_META, int(Time.get_unix_time_from_system()))
	lr.consume_dirty_tags()
	lr.tag_full_reconcile()  # Simulate fresh scene open
	_check(lr.can_reuse_baked_for_playtest(), "can_reuse_baked_for_playtest true when fingerprint matches even with load-time _full_reconcile_needed")
	_check(not lr.should_runtime_playtest_rebake({}), "should_runtime_playtest_rebake false when fingerprint matches")

	# Add a new box without re-baking -> fingerprint changes!
	lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2.0, 2.0, 2.0),
		"center": Vector3(5.0, 1.0, 0.0),
		"operation": CSGShape3D.OPERATION_UNION,
		"brush_id": "fp_b2",
	})
	var h2: int = lr.bake_system.compute_geometry_fingerprint()
	_check(h2 != h1, "Adding a new brush changes geometry fingerprint")
	_check(lr.should_runtime_playtest_rebake({}), "should_runtime_playtest_rebake TRUE after adding new box (fixes F6 missing boxes)")
	_check(not lr.can_reuse_baked_for_playtest(), "can_reuse_baked_for_playtest FALSE after adding new box")

	# Stale LightmapGI runtime disable test
	var lgi := LightmapGI.new()
	lgi.name = "TestLightmapGI"
	var ldata := LightmapGIData.new()
	lgi.light_data = ldata
	scene_holder.add_child(lgi)
	var disabled_fresh: int = lr._disable_stale_lightmaps_for_playtest(false)
	_check(disabled_fresh == 0 and lgi.light_data != null, "Fresh LightmapGI preserved when geo_just_rebaked == false")
	var disabled_stale: int = lr._disable_stale_lightmaps_for_playtest(true)
	_check(disabled_stale == 1 and lgi.light_data == null, "Stale LightmapGI temporarily cleared in memory when geo_just_rebaked == true")

	# 6. HFPlaytestRequest geo_rebaked round-trip
	HFPlaytestRequestType.write({"geo_rebaked": true})
	var req := HFPlaytestRequestType.consume()
	_check(bool(req.get("geo_rebaked", false)), "HFPlaytestRequest preserves geo_rebaked flag")

	host.free()
	scene_holder.free()

	print("PROBE_PATCH47: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
