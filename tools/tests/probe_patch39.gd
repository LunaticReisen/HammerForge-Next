@tool
extends SceneTree

const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const HFPluginHudType = preload("res://addons/hammerforge/plugin_hud.gd")
const HFPluginKnifeToolType = preload("res://addons/hammerforge/plugin_knife_tool.gd")
const HFPluginOverlaysType = preload("res://addons/hammerforge/plugin_overlays.gd")
const HFShortcutOverlayType = preload("res://addons/hammerforge/ui/hf_shortcut_overlay.gd")
const HFModeBannerType = preload("res://addons/hammerforge/ui/hf_mode_banner.gd")
const HFFaceSelectionOverlayType = preload("res://addons/hammerforge/hf_face_selection_overlay.gd")
const HFExtrudeToolType = preload("res://addons/hammerforge/hf_extrude_tool.gd")
const HFOutlineUtilType = preload("res://addons/hammerforge/hf_outline_util.gd")
const HFLiveBakeSyncType = preload("res://addons/hammerforge/hf_live_bake_sync.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFShapeIconsType = preload("res://addons/hammerforge/ui/hf_shape_icons.gd")
const HFKeymapType = preload("res://addons/hammerforge/hf_keymap.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")

var _pass := 0
var _fail := 0


class _DummyBlendTool:
	extends RefCounted
	var active := false
	var active_channel := 1
	var radius := 1.5
	var strength := 0.65
	var weight_preview := false


class _DummyContextToolbar:
	extends Control
	var last_state: Dictionary = {}
	var update_calls := 0

	func update_state(state: Dictionary) -> void:
		last_state = state.duplicate()
		update_calls += 1

	func update_grid_info(_snap: float, _axis: String, _origin: float) -> void:
		pass

	func set_favorite_materials(_list: Array) -> void:
		pass


class _DummyDock:
	extends Node
	var face_mode := false
	var tool_id := 1
	var paint_on := false
	var last_mode_name := ""
	var material_browser = null
	var _bake_disabled := false

	func get_tool() -> int:
		return tool_id

	func is_paint_mode_enabled() -> bool:
		return paint_on

	func get_paint_target() -> int:
		return 0

	func is_face_select_mode_enabled() -> bool:
		return face_mode

	func is_face_xray_enabled() -> bool:
		return false

	func wheel_sides() -> int:
		return 0

	func set_mode_indicator(mode_name: String, _stage_hint: String = "", _numeric: String = "") -> void:
		last_mode_name = mode_name

	func is_texture_gizmo_enabled() -> bool:
		return false

	func get_operation() -> int:
		return CSGShape3D.OPERATION_UNION

	func get_sides() -> int:
		return 16

	func get_paint_mirror_x_enabled() -> bool:
		return false

	func get_paint_mirror_z_enabled() -> bool:
		return false


class _DummyPlugin:
	extends Node
	var hud: Control = null
	var _mode_banner: Control = null
	var _context_toolbar: Control = null
	var _hotkey_palette: Control = null
	var _build_left_rail: Control = null
	var _viewport_overlay_host: Control = null
	var _viewport_toast: Control = null
	var _viewport_corner_bar: Control = null
	var _viewport_shading = null
	var _tool_registry = null
	var _keymap = null
	var _user_prefs = null
	var _knife_tool = null
	var _blend_paint_tool = null
	var _inset_tool = null
	var _loop_cut_tool = null
	var _bevel_tool = null
	var _brush_stamp = null
	var _vertex_mode := false
	var _vertex_drag_active := false
	var _pivot_pick_armed := false
	var _nudge_readout: Array = []
	var _cursor_size_text := ""
	var _bake_preview_active := false
	var _stamp_object_data: Dictionary = {}
	var numeric_buffer := ""
	var active_root: Node = null
	var dock = null
	var hf_selection: Array = []
	var recent_commands: Array = []
	var last_repeatable_command := ""
	var run_steps: Array = []
	var run_root := 0
	var overlay_update_count := 0

	func is_knife_tool_active() -> bool:
		return _knife_tool != null and bool(_knife_tool.active)

	func is_cut_mode_active() -> bool:
		return is_knife_tool_active()

	func get_cut_submode() -> String:
		if is_knife_tool_active():
			return "through" if bool(_knife_tool.cut_through) else "surface"
		return ""

	func is_loop_cut_tool_active() -> bool:
		return false

	func is_bevel_tool_active() -> bool:
		return false

	func is_inset_tool_active() -> bool:
		return false

	func is_object_stamp_active() -> bool:
		return false

	func _get_level_root() -> Node:
		return active_root

	func _current_selection_nodes() -> Array:
		return hf_selection

	func _hammerforge_selection_nodes(_root: Node, _brushes_only: bool = false) -> Array:
		return hf_selection

	func classify_selection_scope(_nodes: Array, _root: Node) -> int:
		return 0

	func _brush_gizmo_action_active() -> bool:
		return false

	func update_overlays() -> void:
		overlay_update_count += 1


func _init() -> void:
	call_deferred("_run")


func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
	else:
		_fail += 1
		printerr("FAIL: ", msg)


func _run() -> void:
	_check(HFVersionType.DEV_BUILD == "p39", "Version DEV_BUILD == p39")

	var lr := LevelRootType.new()
	root.add_child(lr)

	# 1. plugin_hud.gd regression: knife_tool active (true/false), blend paint, face, vertex must NOT abort
	var plug := _DummyPlugin.new()
	root.add_child(plug)
	plug.active_root = lr
	var dk := _DummyDock.new()
	root.add_child(dk)
	plug.dock = dk
	var km := HFKeymapType.load_or_default("")
	plug._keymap = km
	var hud := HFShortcutOverlayType.new()
	root.add_child(hud)
	plug.hud = hud
	var banner := HFModeBannerType.new()
	root.add_child(banner)
	plug._mode_banner = banner
	var ctx_tb := _DummyContextToolbar.new()
	root.add_child(ctx_tb)
	plug._context_toolbar = ctx_tb

	var kt := HFPluginKnifeToolType.new()
	kt.active = true
	kt.cut_through = true
	plug._knife_tool = kt
	HFPluginHudType.update_hud_context(plug)
	_check(ctx_tb.update_calls == 1, "update_hud_context reached _context_toolbar with knife cut_through=true")
	_check(hud._last_mode_key == "cut_through", "HUD switched to cut_through")

	kt.cut_through = false
	HFPluginHudType.update_hud_context(plug)
	_check(ctx_tb.update_calls == 2, "update_hud_context reached _context_toolbar with knife cut_through=false")
	_check(hud._last_mode_key == "cut_surface", "HUD switched to cut_surface")

	kt.active = false
	var bt := _DummyBlendTool.new()
	bt.active = true
	plug._blend_paint_tool = bt
	HFPluginHudType.update_hud_context(plug)
	_check(hud._last_mode_key == "blend", "HUD switched to blend paint mode")

	bt.active = false
	dk.face_mode = true
	HFPluginHudType.update_hud_context(plug)
	_check(hud._last_mode_key == "face", "HUD switched to face mode")

	dk.face_mode = false
	plug._vertex_mode = true
	HFPluginHudType.update_hud_context(plug)
	_check(hud._last_mode_key == "vertex", "HUD switched to vertex mode")

	# 2. HFFaceSelectionOverlay synchronous refresh + on_refreshed callback
	var face_box := DraftBrushType.new()
	face_box.brush_id = "p39_face_box"
	face_box.shape = DraftBrushType.BrushShape.BOX
	face_box.size = Vector3(2.0, 2.0, 2.0)
	lr.draft_brushes_node.add_child(face_box)
	face_box.rebuild_preview()

	var f_ov := HFFaceSelectionOverlayType.new()
	var refreshed_hits := [0]
	f_ov.on_refreshed = func(): refreshed_hits[0] += 1
	f_ov.watch(lr)
	var before_hits: int = refreshed_hits[0]
	lr.face_selection = {str(face_box.brush_id): [0]}
	lr.face_selection_changed.emit()
	_check(f_ov.get_entries().size() == 1, "Face selection overlay refreshed synchronously on signal")
	_check(refreshed_hits[0] == before_hits + 1, "Face selection overlay invoked on_refreshed callback immediately")
	f_ov.reset()

	# 3. Extrude inward -> destructive recess (Carve, zero lingering SUBTRACTION brush)
	var lr_cut := LevelRootType.new()
	root.add_child(lr_cut)
	var wall := DraftBrushType.new()
	wall.brush_id = "p39_wall"
	wall.shape = DraftBrushType.BrushShape.BOX
	wall.size = Vector3(4.0, 2.0, 2.0)
	lr_cut.draft_brushes_node.add_child(wall)
	wall.rebuild_preview()
	var top_idx := -1
	for i in range(wall.faces.size()):
		wall.faces[i].ensure_geometry()
		if wall.faces[i].normal.dot(Vector3.UP) > 0.9:
			top_idx = i
			break
	_check(top_idx >= 0, "Found top face for destructive recess test")
	var ext := HFExtrudeToolType.new(lr_cut)
	ext.begin_on_face(wall, top_idx, HFExtrudeToolType.Direction.UP)
	ext.set_height(-0.5)
	var rec_info := ext.end_extrude_info()
	_check(bool(rec_info.get("destructive_recess", false)), "Negative extrude marks destructive_recess=true")
	_check(str(rec_info.get("recess_source_brush_id", "")) == "p39_wall", "Negative extrude records source brush id")
	var carver = lr_cut.create_brush_from_info(rec_info)
	_check(carver != null, "Created temporary carver brush")
	if carver != null:
		var carve_res = lr_cut.carve_with_brush(str(carver.brush_id))
		_check(carve_res != null and carve_res.ok, "carve_with_brush succeeded for recess")
	var sub_count := 0
	for b in lr_cut.get_all_draft_brushes():
		if int(b.operation) == CSGShape3D.OPERATION_SUBTRACTION:
			sub_count += 1
	_check(sub_count == 0, "Zero lingering OPERATION_SUBTRACTION brushes remain after recess carve")

	# 4. AME-210: biased_face_boundary_lines + _AdditiveWireOverlay + live bake hide toggle
	var raw_lines := HFOutlineUtilType.face_boundary_lines(face_box.faces)
	var biased_lines := HFOutlineUtilType.biased_face_boundary_lines(face_box.faces, 0.003)
	_check(biased_lines.size() == raw_lines.size() and raw_lines.size() == 24, "Biased lines match raw edge count (24 verts)")
	var max_shift := 0.0
	for i in range(raw_lines.size()):
		max_shift = maxf(max_shift, raw_lines[i].distance_to(biased_lines[i]))
	_check(max_shift > 0.002, "Biased boundary lines offset outward (>0.002m, got %.5f)" % max_shift)
	var add_wire: MeshInstance3D = null
	for ch in face_box.get_children(true):
		if ch is MeshInstance3D and str(ch.name).begins_with("_AdditiveWireOverlay"):
			add_wire = ch as MeshInstance3D
			break
	if Engine.is_editor_hint():
		_check(add_wire != null and add_wire.visible, "DraftBrush created visible _AdditiveWireOverlay in editor mode")
		HFLiveBakeSyncType._set_brush_mesh_hidden(face_box, true)
		_check(add_wire != null and not add_wire.visible, "_AdditiveWireOverlay hidden when hf_live_bake_hidden=true")
		HFLiveBakeSyncType._set_brush_mesh_hidden(face_box, false)
		_check(add_wire != null and add_wire.visible, "_AdditiveWireOverlay restored when hf_live_bake_hidden cleared")
	else:
		_check(true, "Skipped editor-only _AdditiveWireOverlay check outside editor hint")

	# 5. MaterialBrowser top-right NoDraw button + dashed hollow cube icon + clean footer
	var mb := HFMaterialBrowserType.new()
	root.add_child(mb)
	var foot := HBoxContainer.new()
	root.add_child(foot)
	mb.attach_footer_controls(foot)
	mb._reparent_controls_for_layout(true)
	_check(mb.hidden_swatch.get_parent() == mb._wide_top_row, "NoDraw button placed in _wide_top_row")
	_check(mb.hidden_swatch.get_parent() != foot, "NoDraw button NOT in footer bar")
	_check(mb.hidden_swatch.get_index() == mb._new_blend_btn.get_index() - 1, "NoDraw sits right before + Blend button")
	_check(mb.hidden_swatch.text == "NoDraw", "NoDraw label text == 'NoDraw'")
	_check(mb.hidden_swatch.icon != null and HFShapeIconsType.get_hud_icon("nodraw_cube") != null, "NoDraw uses dashed hollow cube icon")

	# 6. Geek Shortcut HUD redesign + XYZ gizmo avoidance + F2 binding
	_check(is_equal_approx(HFShortcutOverlayType.PANEL_WIDTH, 158.0), "ShortcutOverlay PANEL_WIDTH == 158.0")
	var anchor_cfg: Array = HFPluginOverlaysType.VIEWPORT_OVERLAY_ANCHORS.get("hud", [])
	_check(anchor_cfg.size() == 2 and str(anchor_cfg[0]) == "top_right" and anchor_cfg[1] == Vector2(12.0, 108.0), "HUD anchored at top_right Vector2(12, 108) below XYZ gizmo")
	_check(hud._toggle_hint_lbl != null and hud._toggle_hint_lbl.text == "F2", "HUD header shows F2 toggle hint")
	_check(km.get_display_string("toggle_shortcut_hud") == "F2", "HFKeymap binds toggle_shortcut_hud to F2")
	_check(HFKeymapType.EVERY_MODE.has("toggle_shortcut_hud"), "toggle_shortcut_hud is in EVERY_MODE")
	var conflicts := km.conflicts_for("toggle_shortcut_hud")
	_check(conflicts.is_empty(), "toggle_shortcut_hud (F2) has zero keymap conflicts (got %s)" % str(conflicts))

	print("PATCH39_PROBE: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)
