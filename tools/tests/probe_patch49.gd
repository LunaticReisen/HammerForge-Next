@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFVertexSystemType = preload("res://addons/hammerforge/systems/hf_vertex_system.gd")
const HFUserPrefsType = preload("res://addons/hammerforge/hf_user_prefs.gd")
const HFExtrudeToolType = preload("res://addons/hammerforge/hf_extrude_tool.gd")
const HFPluginVertexInputType = preload("res://addons/hammerforge/plugin_vertex_input.gd")
const HFPluginTransformToolsType = preload("res://addons/hammerforge/plugin_transform_tools.gd")
const HFShortcutOverlayType = preload("res://addons/hammerforge/ui/hf_shortcut_overlay.gd")
const HFFacePushType = preload("res://addons/hammerforge/hf_face_push.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")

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


func _make_box_brush(lr: LevelRootType, pos: Vector3, size: Vector3) -> DraftBrushType:
	var b = lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": size,
		"position": pos,
		"operation": CSGShape3D.OPERATION_UNION,
	})
	return b as DraftBrushType


func _find_top_face_idx(brush: DraftBrushType) -> int:
	var best_i := -1
	var best_dot := -1.0
	for i in range(brush.faces.size()):
		var f = brush.faces[i]
		if f == null:
			continue
		f.ensure_geometry()
		var d := f.normal_through(brush.global_transform.basis).dot(Vector3.UP)
		if d > best_dot:
			best_dot = d
			best_i = i
	return best_i


func _avg_face_y(brush: DraftBrushType, face_idx: int) -> float:
	var f = brush.faces[face_idx]
	var sum := 0.0
	for v in f.local_verts:
		sum += (brush.global_transform * v).y
	return sum / float(f.local_verts.size())


class DummyPlugin:
	extends RefCounted
	var _vertex_drag_axis_lock: int = 0
	var _user_prefs = null
	var _vertex_drag_active := false
	var _vertex_modal_grab := false
	var _vertex_numeric_buffer := ""
	var _offset_last := Vector3(1.25, 2.5, 3.75)
	var _offset_local := false
	var undo_redo_manager = null

	func _record_history(_label: String) -> void:
		pass


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p49", "HFVersion.DEV_BUILD == p49")

	# 2. DragAxisLock enum & labels
	_check(HFVertexSystemType.DragAxisLock.PLANE_YZ == 4, "PLANE_YZ == 4")
	_check(HFVertexSystemType.DragAxisLock.PLANE_XZ == 5, "PLANE_XZ == 5")
	_check(HFVertexSystemType.DragAxisLock.PLANE_XY == 6, "PLANE_XY == 6")
	_check(HFVertexSystemType.is_plane_lock(HFVertexSystemType.DragAxisLock.PLANE_XZ), "is_plane_lock(PLANE_XZ)")
	_check(not HFVertexSystemType.is_plane_lock(HFVertexSystemType.DragAxisLock.Y), "not is_plane_lock(Y)")
	_check(HFVertexSystemType.axis_lock_label(HFVertexSystemType.DragAxisLock.PLANE_XZ) == "XZ", "axis_lock_label(PLANE_XZ)")

	# 3. Screen-to-world projection with angled 3D perspective camera
	var vp := SubViewport.new()
	vp.size = Vector2i(1280, 720)
	root.add_child(vp)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = 70.0
	vp.add_child(cam)
	cam.global_position = Vector3(6.0, 5.0, 6.0)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	var anchor := Vector3(0.0, 1.0, 0.0)
	var s0 := Vector2(640.0, 360.0)
	var s1 := Vector2(720.0, 280.0)

	var py := HFVertexSystemType.screen_to_world_drag_delta(cam, s0, s1, anchor, HFVertexSystemType.DragAxisLock.Y)
	_check(bool(py.get("valid", false)), "Y-lock projection valid")
	var dy: Vector3 = py.get("delta", Vector3.ZERO)
	_check(is_zero_approx(dy.x) and is_zero_approx(dy.z) and dy.y > 0.05, "Y-lock moves strictly vertically (%s)" % str(dy))

	var pxz := HFVertexSystemType.screen_to_world_drag_delta(cam, s0, s1, anchor, HFVertexSystemType.DragAxisLock.PLANE_XZ)
	_check(bool(pxz.get("valid", false)), "PLANE_XZ projection valid")
	var dxz: Vector3 = pxz.get("delta", Vector3.ZERO)
	_check(is_zero_approx(dxz.y) and (absf(dxz.x) > 0.05 or absf(dxz.z) > 0.05), "PLANE_XZ stays flat on XZ (%s)" % str(dxz))

	var pyz := HFVertexSystemType.screen_to_world_drag_delta(cam, s0, s1, anchor, HFVertexSystemType.DragAxisLock.PLANE_YZ)
	_check(bool(pyz.get("valid", false)) and is_zero_approx((pyz["delta"] as Vector3).x), "PLANE_YZ locks X=0")

	var pxy := HFVertexSystemType.screen_to_world_drag_delta(cam, s0, s1, anchor, HFVertexSystemType.DragAxisLock.PLANE_XY)
	_check(bool(pxy.get("valid", false)) and is_zero_approx((pxy["delta"] as Vector3).z), "PLANE_XY locks Z=0")

	# 4. UserPref vertex_drag_ground_plane defaults to false & round-trips
	var prefs := HFUserPrefsType.new()
	_check(prefs.get_pref("vertex_drag_ground_plane", true) == false, "vertex_drag_ground_plane defaults to false")
	prefs.set_pref("vertex_drag_ground_plane", true)
	_check(prefs.get_pref("vertex_drag_ground_plane", false) == true, "vertex_drag_ground_plane toggles to true")

	# 5. effective_vertex_axis_lock precedence
	var dp := DummyPlugin.new()
	dp._user_prefs = prefs
	var lr := LevelRootType.new()
	root.add_child(lr)
	_check(HFPluginVertexInputType.effective_vertex_axis_lock(dp, lr, false) == HFVertexSystemType.DragAxisLock.PLANE_XZ, "Plan B idle -> PLANE_XZ")
	_check(HFPluginVertexInputType.effective_vertex_axis_lock(dp, lr, true) == HFVertexSystemType.DragAxisLock.Y, "Plan B Shift -> Y")
	dp._vertex_drag_axis_lock = HFVertexSystemType.DragAxisLock.X
	_check(HFPluginVertexInputType.effective_vertex_axis_lock(dp, lr, true) == HFVertexSystemType.DragAxisLock.X, "Explicit X overrides Plan B Shift")
	dp._vertex_drag_axis_lock = 0
	prefs.set_pref("vertex_drag_ground_plane", false)
	_check(HFPluginVertexInputType.effective_vertex_axis_lock(dp, lr, false) == HFVertexSystemType.DragAxisLock.NONE, "Plan B OFF -> NONE")

	# 6. Vertex centroid & apply_corners_offset_preview
	var box := _make_box_brush(lr, Vector3(0.0, 1.0, 0.0), Vector3(2.0, 2.0, 2.0))
	_check(box != null, "Created test box brush")
	var top_idx := _find_top_face_idx(box)
	_check(top_idx >= 0, "Found top face")
	var orig_top_y := _avg_face_y(box, top_idx)

	var vs = lr.vertex_system
	vs.set_selection([box])
	var verts: PackedVector3Array = vs.get_brush_vertices(box)
	var top_indices := PackedInt32Array()
	for i in range(verts.size()):
		if (box.global_transform * verts[i]).y > orig_top_y - 0.01:
			top_indices.append(i)
	vs.selected_vertices[box.brush_id] = top_indices
	var centroid: Vector3 = vs.get_selection_centroid()
	_check(absf(centroid.y - orig_top_y) < 0.001, "get_selection_centroid matches top face Y (%s)" % str(centroid))

	var orig_state: Dictionary = HFFacePushType.state_of(box)
	var top_corners := {box.brush_id: box.faces[top_idx].local_verts.duplicate()}
	var preview_up: Dictionary = vs.apply_corners_offset_preview(top_corners, Vector3(0.0, 0.5, 0.0))
	_check(bool(preview_up.get("ok", false)), "apply_corners_offset_preview +0.5Y ok")
	var new_top_idx := _find_top_face_idx(box)
	_check(absf(_avg_face_y(box, new_top_idx) - (orig_top_y + 0.5)) < 0.01, "Top face moved +0.5Y")
	HFFacePushType.restore(box, orig_state)
	_check(absf(_avg_face_y(box, _find_top_face_idx(box)) - orig_top_y) < 0.01, "Restored original top face Y")

	# 7. HFExtrudeTool push axis lock on a tilted face (+0.5Y / -0.5Y + cancel restore)
	var tilted := _make_box_brush(lr, Vector3(5.0, 1.0, 0.0), Vector3(2.0, 2.0, 2.0))
	tilted.rotation_degrees = Vector3(0.0, 0.0, 25.0)
	var tilted_top := _find_top_face_idx(tilted)
	var tilted_orig_y := _avg_face_y(tilted, tilted_top)
	var et := HFExtrudeToolType.new(lr)
	lr.extrude_tool = et
	lr.face_selection = {tilted.brush_id: [tilted_top]}
	_check(et.begin_push_on_face(tilted, tilted_top, cam, s0, [tilted]), "begin_push_on_face on tilted brush")
	_check(et.toggle_push_axis_lock(HFVertexSystemType.DragAxisLock.Y, cam, s0) == HFVertexSystemType.DragAxisLock.Y, "toggle_push_axis_lock -> Y")
	et.set_height(0.5)
	var tilted_after_up := _avg_face_y(tilted, _find_top_face_idx(tilted))
	_check(absf(tilted_after_up - (tilted_orig_y + 0.5)) < 0.02, "Tilted face Y-locked +0.5m moved strictly +Y (got %.3f vs %.3f)" % [tilted_after_up, tilted_orig_y + 0.5])
	et.set_height(-0.5)
	var tilted_after_dn := _avg_face_y(tilted, _find_top_face_idx(tilted))
	_check(absf(tilted_after_dn - (tilted_orig_y - 0.5)) < 0.02, "Tilted face Y-locked -0.5m moved strictly -Y (got %.3f vs %.3f)" % [tilted_after_dn, tilted_orig_y - 0.5])
	et.cancel_extrude()
	_check(absf(_avg_face_y(tilted, _find_top_face_idx(tilted)) - tilted_orig_y) < 0.01, "cancel_extrude restored tilted face")

	# 8. HFPluginTransformTools.nudge_selected_faces does not touch _offset_last
	var box2 := _make_box_brush(lr, Vector3(-5.0, 1.0, 0.0), Vector3(2.0, 2.0, 2.0))
	var top2 := _find_top_face_idx(box2)
	var y2 := _avg_face_y(box2, top2)
	lr.face_selection = {box2.brush_id: [top2]}
	var prev_last := dp._offset_last
	_check(HFPluginTransformToolsType.nudge_selected_faces(dp, lr, Vector3(0.0, 0.5, 0.0)), "nudge_selected_faces +0.5Y ok")
	_check(absf(_avg_face_y(box2, _find_top_face_idx(box2)) - (y2 + 0.5)) < 0.01, "Face nudged +0.5Y")
	_check(dp._offset_last == prev_last, "nudge_selected_faces preserved _offset_last")
	_check(HFPluginTransformToolsType.nudge_selected_faces(dp, lr, Vector3(0.0, -0.5, 0.0)), "nudge_selected_faces -0.5Y ok")
	_check(absf(_avg_face_y(box2, _find_top_face_idx(box2)) - y2) < 0.01, "Face nudged back -0.5Y")

	# 9. Shortcut overlay entries & source checks
	var v_keys := HFShortcutOverlayType.shortcuts_for_mode("vertex")
	var e_keys := HFShortcutOverlayType.shortcuts_for_mode("edge")
	var f_keys := HFShortcutOverlayType.shortcuts_for_mode("face")
	_check(str(v_keys).contains("Move (X/Y/Z)") and str(v_keys).contains("Vertical Nudge"), "Vertex HUD lists G and Shift+Up/Down")
	_check(str(e_keys).contains("Move (X/Y/Z)") and str(e_keys).contains("Vertical Nudge"), "Edge HUD lists G and Shift+Up/Down")
	_check(str(f_keys).contains("Move (Normal/XYZ)") and str(f_keys).contains("PgUp/Dn"), "Face HUD lists G and PgUp/Dn")

	var pvi_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_vertex_input.gd")
	_check(pvi_src.contains("not bool(plugin.get(\"_vertex_modal_grab\"))"), "plugin_vertex_input guards modal grab from LMB cancel")
	_check(pvi_src.contains("event.shift_pressed and (event.keycode == KEY_UP or event.keycode == KEY_DOWN)"), "plugin_vertex_input has Shift+Up/Down vertical nudge")
	var pir_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_input_router.gd")
	_check(pir_src.contains("nudge_selected_faces"), "plugin_input_router routes Face mode PgUp/PgDn")
	var emo_src := FileAccess.get_file_as_string("res://addons/hammerforge/ui/hf_edit_mode_overlay.gd")
	_check(emo_src.contains("_draw_axis_lock_guides"), "hf_edit_mode_overlay draws 2D axis lock guides")
	_check(emo_src.count("_draw_axis_lock_guides(") >= 3, "hf_edit_mode_overlay calls guide helper in vertex, edge, and face modes")

	print("PROBE_PATCH49: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
