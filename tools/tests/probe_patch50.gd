@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFVertexSystemType = preload("res://addons/hammerforge/systems/hf_vertex_system.gd")
const HFUserPrefsType = preload("res://addons/hammerforge/hf_user_prefs.gd")
const HFAlignOpsType = preload("res://addons/hammerforge/hf_align_ops.gd")
const HFLightmapBakeType = preload("res://addons/hammerforge/hf_lightmap_bake.gd")
const HFShapeIconsType = preload("res://addons/hammerforge/ui/hf_shape_icons.gd")
const HFEditorThemeType = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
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


func _make_box(lr: LevelRootType, pos: Vector3, sz: Vector3) -> DraftBrushType:
	var b := lr.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": sz,
		"origin": pos,
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	if b != null:
		b.global_position = pos
	return b


func _find_edge_by_coords(vs, brush: DraftBrushType, predicate: Callable) -> Array:
	var verts: PackedVector3Array = vs.get_brush_vertices(brush)
	for e in vs.get_brush_edges(brush):
		var wa: Vector3 = brush.global_transform * verts[int(e[0])]
		var wb: Vector3 = brush.global_transform * verts[int(e[1])]
		if bool(predicate.call(wa, wb)):
			return e
	return []


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p50", "HFVersion.DEV_BUILD == p50")

	# 2. BakedGeometry auto-hide fix & Est label hidden & floating outline fix
	var dock_src := FileAccess.get_file_as_string("res://addons/hammerforge/dock.gd")
	var tick_idx := dock_src.find("func _tick_live_sync_bake(")
	var tick_body := dock_src.substr(tick_idx, 600) if tick_idx >= 0 else ""
	_check(not tick_body.contains("HFLiveBakeSync.sync_display(level_root, false)"), "dock._tick_live_sync_bake no longer forces BakedGeometry hidden")
	_check(dock_src.contains("if n is LightmapGI:"), "dock.set_selection_nodes reveals BakedGeometry when LightmapGI is selected")

	var mtb_src := FileAccess.get_file_as_string("res://addons/hammerforge/ui/manage_tab_builder.gd")
	_check(mtb_src.contains("dock.bake_estimate_label.visible = false"), "manage_tab_builder hides bake_estimate_label")

	var plugin_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin.gd")
	_check(plugin_src.contains("_sync_selection_overlay_redraw"), "plugin.gd syncs 2D selection overlay redraw on transform changes")
	_check(plugin_src.contains("func _move_selected_to_floor") and plugin_src.contains("HFPluginEditActions.move_selected_to_floor(self, root)"), "plugin.gd wraps move_selected_to_floor")
	var undo_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_undo_events.gd")
	_check(undo_src.contains("plugin.update_overlays()"), "plugin_undo_events calls update_overlays()")

	var dummy_scene := Node3D.new()
	var dummy_lr := Node3D.new()
	dummy_lr.name = "LevelRoot"
	var dummy_bg := Node3D.new()
	dummy_bg.name = "BakedGeometry"
	dummy_bg.visible = false
	dummy_lr.add_child(dummy_bg)
	dummy_scene.add_child(dummy_lr)
	root.add_child(dummy_scene)
	_check(HFLightmapBakeType.ensure_baked_geometry_visible(dummy_scene) == 1 and dummy_bg.visible, "ensure_baked_geometry_visible reveals hidden BakedGeometry")

	# 3. User pref default
	var prefs := HFUserPrefsType.new()
	_check(prefs.get_pref("vertex_auto_merge", true) == false, "vertex_auto_merge defaults to false")

	# 4. Edge-to-edge merge (turns box into 5-face wedge!) + smart Ctrl+X + Auto Merge
	var lr := LevelRootType.new()
	root.add_child(lr)
	var vs = lr.vertex_system

	for mode in ["last", "first", "center"]:
		var b := _make_box(lr, Vector3(0, 1, 0), Vector3(2, 2, 2))
		vs.set_selection([b])
		vs.sub_mode = vs.VertexSubMode.EDGE
		var e_top := _find_edge_by_coords(vs, b, func(a: Vector3, c: Vector3): return a.y > 1.9 and c.y > 1.9 and a.z > 0.9 and c.z > 0.9)
		var e_bot := _find_edge_by_coords(vs, b, func(a: Vector3, c: Vector3): return a.y < 0.1 and c.y < 0.1 and a.z > 0.9 and c.z > 0.9)
		_check(e_top.size() == 2 and e_bot.size() == 2, "Found parallel top/bottom edges for mode=" + mode)
		var ok_m: bool = vs.merge_two_edges(b.brush_id, e_top, e_bot, mode)
		_check(ok_m and b.faces.size() == 5, "merge_two_edges(%s) creates 5-face wedge (got %d faces)" % [mode, b.faces.size()])
		if ok_m:
			var v_after: PackedVector3Array = vs.get_brush_vertices(b)
			var max_y := -INF
			var min_y := INF
			var front_ys: Array[float] = []
			for lv in v_after:
				var w: Vector3 = b.global_transform * lv
				max_y = maxf(max_y, w.y)
				min_y = minf(min_y, w.y)
				if w.z > 0.9:
					front_ys.append(w.y)
			if mode == "last":
				_check(front_ys.size() == 2 and absf(front_ys[0]) < 0.02, "merge_two_edges(last) snaps front edge down to Y=0")
			elif mode == "first":
				_check(front_ys.size() == 2 and absf(front_ys[0] - 2.0) < 0.02, "merge_two_edges(first) snaps front edge up to Y=2")
			elif mode == "center":
				_check(front_ys.size() == 2 and absf(front_ys[0] - 1.0) < 0.02, "merge_two_edges(center) snaps front edge to Y=1")
		b.queue_free()

	# 4b. Smart Ctrl+X on 2 parallel edges -> merges to first edge
	var b_dx := _make_box(lr, Vector3(0, 1, 0), Vector3(2, 2, 2))
	vs.set_selection([b_dx])
	vs.sub_mode = vs.VertexSubMode.EDGE
	var et2 := _find_edge_by_coords(vs, b_dx, func(a: Vector3, c: Vector3): return a.y > 1.9 and c.y > 1.9 and a.z > 0.9 and c.z > 0.9)
	var eb2 := _find_edge_by_coords(vs, b_dx, func(a: Vector3, c: Vector3): return a.y < 0.1 and c.y < 0.1 and a.z > 0.9 and c.z > 0.9)
	vs.selected_edges = {b_dx.brush_id: [et2, eb2]}
	var snap_dx: Dictionary = vs.dissolve_selected()
	_check(not snap_dx.is_empty() and b_dx.faces.size() == 5, "Smart Ctrl+X on 2 parallel edges merges into 5-face wedge")
	b_dx.queue_free()

	# 4c. Smart Ctrl+X on 2 vertices -> merges to first vertex
	var b_vx := _make_box(lr, Vector3(0, 1, 0), Vector3(2, 2, 2))
	vs.set_selection([b_vx])
	vs.sub_mode = vs.VertexSubMode.VERTEX
	var vv: PackedVector3Array = vs.get_brush_vertices(b_vx)
	var i0 := -1
	var i1 := -1
	for i in range(vv.size()):
		var w: Vector3 = b_vx.global_transform * vv[i]
		if w.z > 0.9 and w.x > 0.9 and w.y > 1.9:
			i0 = i
		elif w.z > 0.9 and w.x > 0.9 and w.y < 0.1:
			i1 = i
	_check(i0 >= 0 and i1 >= 0, "Found 2 front-right vertices")
	vs.selected_edges.clear()
	vs.selected_vertices = {b_vx.brush_id: PackedInt32Array([i0, i1])}
	var p0_orig: Vector3 = b_vx.global_transform * vv[i0]
	var snap_vx: Dictionary = vs.dissolve_selected()
	_check(not snap_vx.is_empty() and b_vx.faces.size() >= 4, "Smart Ctrl+X on 2 vertices merges cleanly")
	var found_p0 := false
	for lv in vs.get_brush_vertices(b_vx):
		if (b_vx.global_transform * lv).distance_to(p0_orig) < 0.02:
			found_p0 = true
	_check(found_p0, "Smart Ctrl+X on 2 vertices kept first vertex position")
	b_vx.queue_free()

	# 4d. Auto Merge on drag commit
	var b_am := _make_box(lr, Vector3(0, 1, 0), Vector3(2, 2, 2))
	vs.set_selection([b_am])
	vs.sub_mode = vs.VertexSubMode.EDGE
	vs.auto_merge_enabled = true
	var e_top_am := _find_edge_by_coords(vs, b_am, func(a: Vector3, c: Vector3): return a.y > 1.9 and c.y > 1.9 and a.z > 0.9 and c.z > 0.9)
	vs.select_edge(b_am.brush_id, e_top_am, false)
	vs.begin_drag(Vector3(0, 2, 1))
	vs.update_drag_absolute(Vector3(0, -2, 0))
	var am_snaps: Dictionary = vs.end_drag()
	_check(not am_snaps.is_empty() and b_am.faces.size() == 5, "Auto Merge welds dragged coincident edge into 5-face wedge (snaps=%d, faces=%d)" % [am_snaps.size(), b_am.faces.size()])
	vs.auto_merge_enabled = false
	b_am.queue_free()

	# 5. HFAlignOps (align, distribute, flatten, rotate preview)
	var b1 := _make_box(lr, Vector3(0, 1, 0), Vector3(2, 2, 2))
	var b2 := _make_box(lr, Vector3(3, 4, 0), Vector3(2, 2, 2))
	var b3 := _make_box(lr, Vector3(10, 2, 0), Vector3(2, 2, 2))
	var al_min := HFAlignOpsType.compute_object_align_preview([b1, b2, b3], 1, "min", "bounds")
	_check(bool(al_min.get("ok", false)) and is_equal_approx(float(al_min.get("guide_val", -99)), 0.0), "Align Y min bounds -> guide_val == 0")
	var al_act := HFAlignOpsType.compute_object_align_preview([b1, b2, b3], 1, "max", "active")
	_check(bool(al_act.get("ok", false)) and is_equal_approx(float(al_act.get("guide_val", -99)), 3.0), "Align Y max active(b3) -> guide_val == 3")
	var dist_x := HFAlignOpsType.compute_object_align_preview([b1, b2, b3], 0, "distribute", "bounds")
	_check(bool(dist_x.get("ok", false)), "Distribute X ok")
	var d_items: Array = dist_x.get("items", [])
	_check(d_items.size() == 3 and absf((d_items[1]["aabb_after"] as AABB).get_center().x - 5.0) < 0.01, "Distribute X places middle brush at X=5.0")

	var rot_p := HFAlignOpsType.compute_rotate_preview(lr, [b1], 1)
	_check(bool(rot_p.get("ok", false)) and (rot_p.get("segments", []) as Array).size() >= 12, "compute_rotate_preview returns rotated wireframe segments")

	vs.set_selection([b1])
	var _fv: PackedVector3Array = vs.get_brush_vertices(b1)
	vs.selected_vertices = {b1.brush_id: PackedInt32Array([0, 1, 2, 3])}
	var fl_p := HFAlignOpsType.compute_vertex_flatten_preview(vs, 1, "avg")
	_check(bool(fl_p.get("ok", false)) and (fl_p.get("points", []) as Array).size() == 4, "compute_vertex_flatten_preview returns 4 points")

	# 6. 12 distinct X/Y/Z align/distribute icons + auto_merge + unified toolbar metrics
	for k in [
		"auto_merge", "hollow", "array", "rotate_ccw", "rotate_cw", "more_dots",
		"align_menu", "grid_align_sel",
		"align_x_min", "align_x_center", "align_x_max", "dist_x",
		"align_y_min", "align_y_center", "align_y_max", "dist_y",
		"align_z_min", "align_z_center", "align_z_max", "dist_z",
	]:
		_check(HFShapeIconsType.get_hud_icon(k) != null, "HFShapeIcons loaded " + k)
	_check(HFShapeIconsType.HUD_ICON_SVGS["align_x_min"] != HFShapeIconsType.HUD_ICON_SVGS["align_y_min"], "align_x_min != align_y_min")
	_check(HFShapeIconsType.HUD_ICON_SVGS["align_y_min"] != HFShapeIconsType.HUD_ICON_SVGS["align_z_min"], "align_y_min != align_z_min")

	var host := Control.new()
	host.size = Vector2(1280, 720)
	root.add_child(host)
	var tb := HFContextToolbarType.new()
	host.add_child(tb)

	tb.update_state({"has_root": true, "cut_mode": true, "knife_points": 0, "knife_angle_snap": 15, "knife_keep": 0})
	tb.update_knife_live_angle(45.0)
	_check(tb._mode_chip.text == "" and tb._mode_chip.custom_minimum_size == Vector2(28, 28), "CUT live angle keeps _mode_chip locked 28x28")
	var csec = tb._sections.get(HFContextToolbarType.Context.CUT)
	var ang_btn := csec.get_node_or_null("KnifeAngleSnapBtn") as Button
	_check(ang_btn != null and ang_btn.text == "∠ 45°", "CUT live angle displays inside KnifeAngleSnapBtn")

	tb.update_state({"has_root": true, "blend_paint_mode": true, "blend_paint_channel": 1})
	var bsec = tb._sections.get(HFContextToolbarType.Context.BLEND_PAINT)
	var ch0 := bsec.find_child("BlendChBtn0", true, false) as Button
	_check(ch0 != null and ch0.custom_minimum_size == Vector2(34, 22), "BLEND_PAINT channel button is 34x22")

	tb.update_state({"has_root": true, "vertex_mode": true, "vertex_sub_mode": 1, "edge_sel_count": 2, "vertex_auto_merge": true})
	var vsec = tb._sections.get(HFContextToolbarType.Context.VERTEX_EDIT)
	var v_merge := vsec.get_node_or_null("VtxMergeBtn") as Button
	var v_am := vsec.get_node_or_null("VtxAutoMergeBtn") as Button
	var v_fl := vsec.get_node_or_null("VtxFlattenBtn") as Button
	_check(v_merge != null and v_merge.visible, "VtxMergeBtn visible in Edge mode")
	_check(v_am != null and v_am.custom_minimum_size == Vector2(28, 28) and v_am.text == "", "VtxAutoMergeBtn is 28x28 icon-only")
	_check(v_fl != null and is_equal_approx(v_fl.custom_minimum_size.y, HFEditorThemeType.HUD_ROW_HEIGHT), "VtxFlattenBtn height is 28px")

	tb.update_state({"has_root": true, "brush_count": 2})
	var brsec = tb._sections.get(HFContextToolbarType.Context.BRUSH_SELECTED)
	var al_btn := brsec.get_node_or_null("AlignBtn") as Button
	_check(al_btn != null and is_equal_approx(al_btn.custom_minimum_size.y, HFEditorThemeType.HUD_ROW_HEIGHT), "Brush AlignBtn height is 28px")

	tb.open_merge_menu(true, 2, 4)
	_check(tb.is_merge_menu_open(), "open_merge_menu opens M menu")
	tb.close_overlay_menu()
	_check(not tb.is_merge_menu_open(), "close_overlay_menu closes M menu")

	print("PROBE_PATCH50: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
