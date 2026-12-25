@tool
extends SceneTree
## Patch 64 regression probe (v0.3.2-p64):
## 1. Smart Guides threshold restored [0.05..0.28], pre-drag extension active, jump clamp kept
## 2. Array 2.0: plain Wheel PASS, Ctrl+Wheel adjusts count, default grid-snap vs Shift fine,
##    relative.x drag accumulates cleanly, Tab/F9 toggle numeric popup
## 3. Blend Material recipe snapshot/restore round-trip + drawer undo callback
## 4. level_root.create_floor() creates 64x1x64 native HF DraftBrush at (0, -0.5, 0)
## 5. Level (Manage) tab has 5 consolidated V8 cards, no History/Performance cards,
##    external lighting auto-collapse works cleanly with zero null errors

const LevelRootScript = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushScript = preload("res://addons/hammerforge/brush_instance.gd")
const HFArrayModalToolScript = preload("res://addons/hammerforge/systems/hf_array_modal_tool.gd")
const HFBlendMaterialHelperScript = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFBlendRecipeDrawerScript = preload("res://addons/hammerforge/ui/hf_blend_recipe_drawer.gd")
const HFVersionScript = preload("res://addons/hammerforge/hf_version.gd")
const HFDockScene = preload("res://addons/hammerforge/dock.tscn")
const HFCollapsibleSectionScript = preload("res://addons/hammerforge/ui/collapsible_section.gd")

var _pass := 0
var _fail := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("[PASS] ", msg)
	else:
		_fail += 1
		print("[FAIL] ", msg)


func _collect_top_sections(container: Node) -> Array[String]:
	var names: Array[String] = []
	for ch in container.get_children():
		if ch is HFCollapsibleSectionScript and not (ch as HFCollapsibleSectionScript).is_sub_section():
			names.append((ch as HFCollapsibleSectionScript).get_section_key())
	return names


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_check(HFVersionScript.DEV_BUILD == "p64", "HFVersion.DEV_BUILD == p64")

	var host := Node3D.new()
	get_root().add_child(host)

	var vp := SubViewport.new()
	vp.size = Vector2i(800, 600)
	host.add_child(vp)

	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 4.0, 10.0)
	vp.add_child(cam)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.current = true

	var level_root: Node3D = LevelRootScript.new()
	vp.add_child(level_root)
	await process_frame
	await process_frame

	# 1. Smart Guides threshold & pre-drag extension
	var snap_sys = level_root.snap_system
	var sg_t: float = snap_sys._smart_guide_threshold(Vector3.ZERO)
	_check(sg_t >= 0.049 and sg_t <= 0.281, "Smart Guides threshold in [0.05..0.28] (got %.3f)" % sg_t)
	var snap_src := (snap_sys.get_script() as GDScript).source_code
	_check(
		snap_src.contains("var ext_cap := max_scan if has_anchor else minf(max_scan, 4.0)"),
		"Smart Guides allows close pre-drag extensions"
	)
	_check(
		snap_src.contains("maxf(eff_thresh * 1.5, 0.45)"),
		"Smart Guides preserves jump clamp"
	)

	# 4. Default floor is 64x1x64 native HF DraftBrush at (0, -0.5, 0)
	level_root.create_floor()
	await process_frame
	_check(level_root.get_node_or_null("TempFloor") == null, "create_floor() does not spawn legacy CSG TempFloor")
	var floor_brush: Node3D = null
	for child in level_root.draft_brushes_node.get_children():
		if child is DraftBrushScript and bool(child.get_meta(&"_hf_default_floor", false)):
			floor_brush = child as Node3D
			break
	_check(floor_brush != null, "create_floor() creates native DraftBrush tagged _hf_default_floor")
	if floor_brush != null:
		_check(
			floor_brush.size.is_equal_approx(Vector3(64.0, 1.0, 64.0)),
			"Default floor size is 64x1x64 (got %s)" % str(floor_brush.size)
		)
		_check(
			floor_brush.position.is_equal_approx(Vector3(0.0, -0.5, 0.0)),
			"Default floor top surface is flush with Y=0 (pos=%s)" % str(floor_brush.position)
		)

	# 2. Array 2.0 controls
	var atool = HFArrayModalToolScript.new()
	var ids := PackedStringArray([floor_brush.brush_id]) if floor_brush != null else PackedStringArray()
	_check(atool.start(null, level_root, ids), "Array 2.0 starts cleanly")

	var wheel_plain := InputEventMouseButton.new()
	wheel_plain.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_plain.pressed = true
	wheel_plain.ctrl_pressed = false
	var plain_res: int = atool.handle_input(null, wheel_plain, level_root, cam, Vector2(400, 300))
	_check(
		plain_res == EditorPlugin.AFTER_GUI_INPUT_PASS and atool.count == 3,
		"Array 2.0 passes plain Wheel to camera zoom"
	)

	var wheel_ctrl := InputEventMouseButton.new()
	wheel_ctrl.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_ctrl.pressed = true
	wheel_ctrl.ctrl_pressed = true
	var ctrl_res: int = atool.handle_input(null, wheel_ctrl, level_root, cam, Vector2(400, 300))
	_check(
		ctrl_res == EditorPlugin.AFTER_GUI_INPUT_STOP and atool.count == 4,
		"Array 2.0 Ctrl+Wheel increments count (got %d)" % atool.count
	)

	atool.set_relative(false)
	level_root.grid_snap = 1.0
	atool._drag_accum = 0.0
	atool.apply_drag_delta(40.0, false)  # 40 * 0.03 = 1.2 -> snaps to 1.0
	_check(is_equal_approx(atool.offset_scalar, 1.0), "Array 2.0 snaps to grid_snap by default (got %.2f)" % atool.offset_scalar)
	atool._drag_accum = 0.0
	atool.apply_drag_delta(40.0, true)   # 40 * 0.005 = 0.2 (unsnapped fine)
	_check(absf(atool.offset_scalar - 0.2) < 0.01, "Array 2.0 Shift enables fine continuous offset (got %.3f)" % atool.offset_scalar)

	var tab_ev := InputEventKey.new()
	tab_ev.keycode = KEY_TAB
	tab_ev.pressed = true
	atool.handle_input(null, tab_ev, level_root, cam, Vector2(400, 300))
	_check(atool.numeric_popup_open, "Array 2.0 Tab opens numeric popup")
	var f9_ev := InputEventKey.new()
	f9_ev.keycode = KEY_F9
	f9_ev.pressed = true
	atool.handle_input(null, f9_ev, level_root, cam, Vector2(400, 300))
	_check(not atool.numeric_popup_open, "Array 2.0 F9 closes numeric popup")
	atool.cleanup(level_root)

	# 3. Blend recipe snapshot/restore + drawer undo callback
	var bmat := HFBlendMaterialHelperScript.create_blend_material("", [], true)
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	var tex_a := ImageTexture.create_from_image(img)
	var img2 := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img2.fill(Color.BLUE)
	var tex_b := ImageTexture.create_from_image(img2)
	HFBlendMaterialHelperScript.apply_source_to_slot(bmat, 0, tex_a, false)
	HFBlendMaterialHelperScript.set_height_contrast(bmat, 0.35, false)
	var snap_before := HFBlendMaterialHelperScript.capture_recipe_snapshot(bmat)
	HFBlendMaterialHelperScript.apply_source_to_slot(bmat, 0, tex_b, false)
	HFBlendMaterialHelperScript.set_height_contrast(bmat, 0.90, false)
	HFBlendMaterialHelperScript.restore_recipe_snapshot(bmat, snap_before, false)
	_check(
		bmat.get_shader_parameter("albedo_base") == tex_a,
		"restore_recipe_snapshot restores original slot texture"
	)
	_check(
		absf(float(bmat.get_shader_parameter("height_contrast")) - 0.35) < 0.01,
		"restore_recipe_snapshot restores height_contrast"
	)

	var drawer: Control = HFBlendRecipeDrawerScript.new()
	host.add_child(drawer)
	var undo_calls := []
	drawer.set_undo_commit_callback(func(action_name: String, _m, _b, _a): undo_calls.append(action_name))
	drawer.set_blend_material(bmat)
	var rmb := InputEventMouseButton.new()
	rmb.button_index = MOUSE_BUTTON_RIGHT
	rmb.pressed = true
	drawer._on_slot_gui_input(rmb, 0)
	_check(undo_calls.size() == 1 and undo_calls[0] == "Clear Blend Material Slot", "HFBlendRecipeDrawer emits UndoRedo callback on slot clear")
	drawer.queue_free()

	# 5. Level (Manage) tab V8 layout & null safety
	var dock: Control = HFDockScene.instantiate()
	host.add_child(dock)
	await process_frame
	var manage_vbox := dock.manage_tab.get_node_or_null("ManageMargin/ManageVBox") as VBoxContainer if dock.manage_tab else null
	_check(manage_vbox != null, "ManageVBox exists")
	if manage_vbox != null:
		var keys := _collect_top_sections(manage_vbox)
		_check(keys.has("Playtest & Bake"), "Level tab has Playtest & Bake")
		_check(keys.has("LightmapGI"), "Level tab has LightmapGI")
		_check(keys.has("Bake & Check"), "Level tab has Bake & Check")
		_check(keys.has("Level & Export"), "Level tab has Level & Export")
		_check(keys.has("Cuts"), "Level tab has Cuts")
		_check(not keys.has("History"), "Level tab removed History card")
		_check(not keys.has("Performance"), "Level tab removed standalone Performance card")
	dock.sync_external_lighting_collapse(true)
	_check(dock._lightmap_section != null and not dock._lightmap_section.is_expanded(), "LightmapGI auto-collapses when external lighting mounts")
	dock.sync_external_lighting_collapse(false)
	_check(dock._lightmap_section != null and dock._lightmap_section.is_expanded(), "LightmapGI re-expands when external lighting unmounts")
	dock._update_disabled_hints()
	dock._update_perf_panel()
	_check(dock._perf_summary_label != null, "Playtest & Bake bottom 1-line perf summary label exists")

	host.queue_free()
	await process_frame
	print("=== probe_patch64: %d/%d PASS ===" % [_pass, _pass + _fail])
	quit(0 if _fail == 0 else 1)
