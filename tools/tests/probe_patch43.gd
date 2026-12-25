@tool
extends SceneTree

const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const DraftEntityType = preload("res://addons/hammerforge/draft_entity.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFKeymapType = preload("res://addons/hammerforge/hf_keymap.gd")
const HFCommandRegistryType = preload("res://addons/hammerforge/hf_command_registry.gd")
const HFPluginInputRouterType = preload("res://addons/hammerforge/plugin_input_router.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: " + label)


class _MockDock extends RefCounted:
	var play_from_cam_calls := 0

	func is_face_select_mode_enabled() -> bool:
		return false

	func _on_quick_play_from_camera() -> void:
		play_from_cam_calls += 1


class _MockPlugin extends RefCounted:
	var dock = null
	var _keymap = null
	var _hotkey_palette = null
	var _vertex_mode := false
	var _tool_registry = null
	var active_root: Node = null

	func _current_selection_nodes() -> Array:
		return []

	func classify_selection_scope(_nodes: Array, _root: Node) -> int:
		return 0

	func _cancel_escape_step(_root: Node) -> bool:
		return false


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p43", "HFVersion.DEV_BUILD == p43")

	# 2. Mid-drag X Solid <-> Cut live toggle
	var lr := LevelRootType.new()
	root.add_child(lr)
	var ds = lr.drag_system
	var ist = lr.input_state
	ist.begin_drag(Vector3.ZERO, CSGShape3D.OPERATION_UNION, DraftBrushType.BrushShape.BOX, 4, 2.0, Vector3(2, 2, 2), Vector2.ZERO)
	ist.drag_end = Vector3(2, 0, 2)
	ds._ensure_preview(DraftBrushType.BrushShape.BOX, CSGShape3D.OPERATION_UNION, Vector3(2, 2, 2), 4)
	ds._update_preview(ist.drag_origin, ist.drag_end, ist.drag_height, ist.drag_shape, ist.drag_size_default, lr.AxisLock.NONE, false, false)
	_check(lr.preview_brush != null, "Preview brush created for drag")
	_check(lr.preview_brush.operation == CSGShape3D.OPERATION_UNION, "Initial preview brush is UNION")
	_check(lr.preview_brush.get_parent() == lr.draft_brushes_node, "Initial preview parent is draft_brushes_node")

	var sw1: bool = lr.set_drag_operation(CSGShape3D.OPERATION_SUBTRACTION)
	_check(sw1, "set_drag_operation(SUBTRACTION) returns true")
	_check(ist.drag_operation == CSGShape3D.OPERATION_SUBTRACTION, "drag_operation switched to SUBTRACTION")
	_check(lr.preview_brush.operation == CSGShape3D.OPERATION_SUBTRACTION, "preview_brush.operation switched to SUBTRACTION")
	_check(lr.preview_brush.get_parent() == lr.pending_node, "preview_brush reparented to pending_node")
	var bbox_mat := ds._preview_bbox.material_override as StandardMaterial3D if ds._preview_bbox else null
	_check(bbox_mat != null and bbox_mat.albedo_color.r > 0.8, "BBox outline turns warm red for Cut")

	# Toggle cut-through ON, then switch back to Solid -> cut-through clears and returns to draft_brushes_node
	ds.toggle_drag_cut_through()
	_check(ist.drag_cut_through == true, "drag_cut_through enabled in Cut mode")
	var sw2: bool = lr.set_drag_operation(CSGShape3D.OPERATION_UNION)
	_check(sw2, "set_drag_operation(UNION) returns true")
	_check(ist.drag_cut_through == false, "drag_cut_through cleared on switch back to Solid")
	_check(lr.preview_brush.operation == CSGShape3D.OPERATION_UNION, "preview_brush.operation switched back to UNION")
	_check(lr.preview_brush.get_parent() == lr.draft_brushes_node, "preview_brush reparented back to draft_brushes_node")
	bbox_mat = ds._preview_bbox.material_override as StandardMaterial3D if ds._preview_bbox else null
	_check(bbox_mat != null and bbox_mat.albedo_color.b > 0.8, "BBox outline turns cyan for Solid")

	# Face-base drag height direction flips between Solid (+h) and Cut (-h)
	ist.drag_on_face = true
	ds._frame_from_grid = false
	ist.drag_height = 1.5
	lr.set_drag_operation(CSGShape3D.OPERATION_SUBTRACTION)
	_check(ist.drag_height < 0.0, "Face-base Cut flips drag_height negative")
	lr.set_drag_operation(CSGShape3D.OPERATION_UNION)
	_check(ist.drag_height > 0.0, "Face-base Solid flips drag_height positive")
	ds.cancel_drag()

	# 3. Material Browser Recent thumbnails 1:1 square & layout styling
	var mb := HFMaterialBrowserType.new()
	root.add_child(mb)
	_check(mb._recent_row.size_flags_vertical == Control.SIZE_SHRINK_CENTER, "_recent_row uses SIZE_SHRINK_CENTER")
	_check(mb._recent_cells.size_flags_vertical == Control.SIZE_SHRINK_CENTER, "_recent_cells uses SIZE_SHRINK_CENTER")
	_check(mb._recent_row.get_node_or_null("RecentSep") != null, "RecentSep exists inside _recent_row")
	var sample_mat := StandardMaterial3D.new()
	mb._wide_mode_active = true
	var btn_wide := mb._make_recent_button("res://sample_wide.tres", sample_mat, -1)
	_check(btn_wide.custom_minimum_size == Vector2(26, 26), "Wide recent button is 26x26 square")
	_check(btn_wide.size_flags_horizontal == Control.SIZE_SHRINK_CENTER, "Recent button H flag SIZE_SHRINK_CENTER")
	_check(btn_wide.size_flags_vertical == Control.SIZE_SHRINK_CENTER, "Recent button V flag SIZE_SHRINK_CENTER")
	_check(btn_wide.clip_contents == true, "Recent button clips contents")
	var norm_sb := btn_wide.get_theme_stylebox("normal") as StyleBoxFlat
	_check(norm_sb != null and norm_sb.border_width_left == 1, "Recent button normal stylebox is 1px bordered StyleBoxFlat")
	btn_wide.free()
	mb._wide_mode_active = false
	var btn_narrow := mb._make_recent_button("res://sample_narrow.tres", sample_mat, -1)
	_check(btn_narrow.custom_minimum_size == Vector2(28, 28), "Narrow recent button is 28x28 square")
	btn_narrow.free()
	mb.free()

	# 4. AME-17: End key Drop to Floor (brushes + entities)
	var km := HFKeymapType.load_or_default()
	var mtf_bind: Dictionary = km.chord_of("move_to_floor", 0)
	_check(int(mtf_bind.get("keycode", 0)) == KEY_END, "move_to_floor defaults to KEY_END")
	_check(km.get_display_string("move_to_floor") == "End", "move_to_floor display string is 'End'")

	var floor_b: DraftBrushType = lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(10, 1, 10),
		"center": Vector3(0, 0, 0),
	}) as DraftBrushType
	var float_b: DraftBrushType = lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(0, 5, 0),
	}) as DraftBrushType
	var ent := DraftEntityType.new()
	ent.name = "DropTestEnt"
	lr.add_child(ent)
	ent.global_position = Vector3(2, 4, 0)
	var ent_void := DraftEntityType.new()
	ent_void.name = "VoidTestEnt"
	lr.add_child(ent_void)
	ent_void.global_position = Vector3(50, 4, 50)

	lr.move_managed_nodes_to_floor([float_b.brush_id], [str(lr.get_path_to(ent)), str(lr.get_path_to(ent_void))])
	_check(absf(float_b.global_position.y - 1.5) < 0.02, "Floating brush dropped onto floor top (y=1.5), got %.3f" % float_b.global_position.y)
	_check(absf(ent.global_position.y - 0.5) < 0.02, "Floating entity dropped onto floor top (y=0.5), got %.3f" % ent.global_position.y)
	_check(absf(ent_void.global_position.y - 4.0) < 0.02 and ent_void.global_position.is_finite(), "Entity over void stays unchanged at y=4.0")
	_check(floor_b != null, "Floor brush remains valid")

	# 5. AME-14: Alt+P Play from Camera
	var qpc_bind: Dictionary = km.chord_of("quick_play_from_camera", 0)
	_check(int(qpc_bind.get("keycode", 0)) == KEY_P and bool(qpc_bind.get("alt", false)) == true, "quick_play_from_camera defaults to Alt+P")
	_check(HFKeymapType.EVERY_MODE.has("quick_play_from_camera"), "quick_play_from_camera is in EVERY_MODE")
	_check(not HFCommandRegistryType.find("quick_play_from_camera").is_empty(), "quick_play_from_camera registered in HFCommandRegistry")

	var mp := _MockPlugin.new()
	var md := _MockDock.new()
	mp.dock = md
	mp._keymap = km
	mp.active_root = lr
	var alt_p := InputEventKey.new()
	alt_p.keycode = KEY_P
	alt_p.alt_pressed = true
	alt_p.pressed = true
	var res_p: int = HFPluginInputRouterType.handle_keyboard(mp, alt_p, lr, 0, false)
	_check(res_p == EditorPlugin.AFTER_GUI_INPUT_STOP, "Alt+P consumed by input router")
	_check(md.play_from_cam_calls == 1, "Alt+P invokes dock._on_quick_play_from_camera()")

	lr.free()

	print("PROBE_PATCH43: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
