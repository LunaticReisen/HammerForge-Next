@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFPluginUpdateCheckType = preload("res://addons/hammerforge/plugin_update_check.gd")
const HFProblemReportType = preload("res://addons/hammerforge/hf_problem_report.gd")
const HFPluginConsoleType = preload("res://addons/hammerforge/plugin_console.gd")
const HFPluginViewportInputType = preload("res://addons/hammerforge/plugin_viewport_input.gd")
const HFVertexSystemType = preload("res://addons/hammerforge/systems/hf_vertex_system.gd")
const HFSnapSystemType = preload("res://addons/hammerforge/hf_snap_system.gd")
const HFGridSystemType = preload("res://addons/hammerforge/systems/hf_grid_system.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFBlendPaintToolType = preload("res://addons/hammerforge/systems/hf_blend_paint_tool.gd")
const HFDisplacementDataType = preload("res://addons/hammerforge/displacement_data.gd")
const HFSubtractPreviewType = preload("res://addons/hammerforge/systems/hf_subtract_preview.gd")
const BakerType = preload("res://addons/hammerforge/baker.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const MaterialManagerType = preload("res://addons/hammerforge/material_manager.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


class MockDock extends Node:
	var tool_id := 0
	var face_select := false
	var paint_on := false
	func is_face_select_mode_enabled() -> bool:
		return face_select
	func is_paint_mode_enabled() -> bool:
		return paint_on
	func get_tool() -> int:
		return tool_id
	func get_operation() -> int:
		return CSGShape3D.OPERATION_UNION


class MockInputState extends RefCounted:
	var dragging := false
	var drag_on_face := false
	var drag_operation := CSGShape3D.OPERATION_UNION
	var drag_frame := Transform3D.IDENTITY
	var drag_origin := Vector3.ZERO
	var drag_end := Vector3.ZERO
	func is_dragging() -> bool:
		return dragging
	func is_extruding() -> bool:
		return false


class MockGrid extends RefCounted:
	const DOT_COLOR_SOLID := Color(0.24, 0.80, 1.0, 0.96)
	const DOT_COLOR_CUT := Color(1.0, 0.34, 0.24, 0.96)
	const DOT_COLOR_EDIT := Color(0.76, 0.86, 0.98, 0.82)
	var _context_visible := false
	var _active_tint := DOT_COLOR_SOLID
	var cursor_visible := false
	var cursor_point := Vector3.ZERO
	func set_context_visual(active: bool, tint: Color = DOT_COLOR_SOLID) -> void:
		_context_visible = active
		_active_tint = tint
	func set_cursor(pt: Vector3, shown: bool) -> void:
		cursor_point = pt
		cursor_visible = shown
	func grid_frame() -> Transform3D:
		return Transform3D.IDENTITY
	func effective_grid_axis() -> int:
		return 2
	func clear_temp_surface_frame() -> void:
		pass


class MockRmbNav extends RefCounted:
	var active := false


class MockPlugin extends Node:
	var dock: MockDock = null
	var active_root: Node = null
	var _vertex_mode := false
	var _vertex_drag_active := false
	var _blend_paint_tool = null
	var _tool_registry = null
	var _user_prefs = null
	var _rmb_camera_navigation := MockRmbNav.new()
	var last_3d_mouse_pos := Vector2.ZERO
	var last_3d_camera: Camera3D = null
	var _context_toolbar: Control = null
	var _adjust_last_panel: Control = null
	var _viewport_corner_bar: Control = null
	var _build_left_rail: Control = null
	var _quick_property: Control = null
	var _quick_place_popup: Control = null
	var gizmo_hidden := false
	func _get_level_root() -> Node:
		return active_root
	func _sync_vertex_gizmo_visibility(hide_handles: bool) -> void:
		gizmo_hidden = hide_handles
	func is_inset_tool_active() -> bool:
		return false


class MockRoot extends Node3D:
	var grid_system: MockGrid = null
	var snap_system = null
	var vertex_system = null
	var input_state: MockInputState = null
	var extrude_tool = null
	var draw_hover = null
	var drag_system = null
	var draft_brushes_node: Node3D = null
	var grid_plane_origin := Vector3.ZERO
	var face_direction_view := false
	const CONSTRUCTION_PLANE_HIT := "construction_plane"
	var material_manager = null
	func get_material_manager():
		return material_manager
	func _raycast(_cam, _pos):
		return {"position": Vector3(2, 0, 3), CONSTRUCTION_PLANE_HIT: true}
	func _iter_managed_brush_nodes() -> Array:
		var out: Array = []
		if draft_brushes_node:
			for c in draft_brushes_node.get_children():
				out.append(c)
		return out
	func _find_brush_by_id(bid: String):
		for c in _iter_managed_brush_nodes():
			if str(c.get("brush_id")) == bid:
				return c
		return null


func _make_box_brush(bid: String, pos: Vector3, sz: Vector3) -> Node3D:
	var b := DraftBrushType.new()
	b.brush_id = bid
	b.shape = 0
	b.size = sz
	b.position = pos
	return b


func _run() -> void:
	# T1: HFVersion unified single source of truth
	var base_rel := HFVersionType.release()
	var expected_disp := base_rel + ("-" + HFVersionType.DEV_BUILD if HFVersionType.DEV_BUILD != "" else "")
	_check(base_rel != "", "T1.1 HFVersion.release() non-empty (got %s)" % base_rel)
	_check(HFVersionType.display() == expected_disp, "T1.2 HFVersion.display() == %s (got %s)" % [expected_disp, HFVersionType.display()])
	_check(HFVersionType.display_tag() == "v" + expected_disp, "T1.3 HFVersion.display_tag() == v%s" % expected_disp)
	_check(HFPluginUpdateCheckType.current_version() == base_rel, "T1.4 UpdateCheck uses base release() %s" % base_rel)
	_check(HFProblemReportType.hammerforge_version() == expected_disp, "T1.5 ProblemReport uses display()")
	_check(HFPluginConsoleType._version() == expected_disp, "T1.6 PluginConsole uses display()")

	# T2: Real HFVertexSystem in sync_dot_grid_context + edit-mode idle off + anti-freeze
	var root_n := MockRoot.new()
	var db := Node3D.new()
	root_n.draft_brushes_node = db
	root_n.add_child(db)
	root_n.grid_system = MockGrid.new()
	root_n.input_state = MockInputState.new()
	var snap := HFSnapSystemType.new(root_n)
	root_n.snap_system = snap
	var vs := HFVertexSystemType.new(root_n)
	root_n.vertex_system = vs
	get_root().add_child(root_n)

	var plugin := MockPlugin.new()
	var dock := MockDock.new()
	plugin.dock = dock
	plugin.active_root = root_n
	var cam := Camera3D.new()
	cam.position = Vector3(0, 5, 10)
	root_n.add_child(cam)
	cam.look_at(Vector3.ZERO)
	plugin.last_3d_camera = cam
	get_root().add_child(plugin)
	plugin.add_child(dock)

	# Draw mode idle -> dot grid on, smart guides context on
	dock.tool_id = 0
	plugin._vertex_mode = false
	HFPluginViewportInputType.sync_dot_grid_context(plugin, root_n, cam, Vector2(100, 100), true)
	_check(snap.smart_guides_context_active == true, "T2.1 Draw mode enables smart_guides_context_active")
	_check(root_n.grid_system._context_visible == true, "T2.2 Draw mode shows dot grid")

	# Edit mode idle -> dot grid hidden, smart guides context on
	dock.tool_id = 1
	plugin._vertex_mode = true
	plugin._vertex_drag_active = false
	HFPluginViewportInputType.sync_dot_grid_context(plugin, root_n, cam, Vector2(100, 100), true)
	_check(snap.smart_guides_context_active == true, "T2.3 Edit mode enables smart_guides_context_active")
	_check(root_n.grid_system._context_visible == false, "T2.4 Edit mode idle hides dot grid")

	# Edit mode dragging -> dot grid shown
	plugin._vertex_drag_active = true
	HFPluginViewportInputType.sync_dot_grid_context(plugin, root_n, cam, Vector2(100, 100), true)
	_check(root_n.grid_system._context_visible == true, "T2.5 Edit mode dragging shows dot grid")
	plugin._vertex_drag_active = false

	# Middle mouse motion clears cursor_visible (anti-freeze)
	dock.tool_id = 0
	plugin._vertex_mode = false
	root_n.grid_system.cursor_visible = true
	var mm := InputEventMouseMotion.new()
	mm.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	mm.position = Vector2(200, 200)
	HFPluginViewportInputType._post_input_sync_dot_grid(plugin, cam, mm)
	_check(root_n.grid_system.cursor_visible == false, "T2.6 Middle mouse motion hides dot grid cursor")

	# T3: Smart Guides survive end_pointer_event(true)
	snap.begin_pointer_event()
	snap.show_smart_guides_result({
		"point": Vector3(1, 0, 0),
		"kind": HFSnapSystemType.KIND_SMART_ALIGN,
		"guides": [{"from": Vector3.ZERO, "to": Vector3(1, 0, 0), "color_role": "align"}],
	})
	snap.end_pointer_event(true)
	_check(not snap.active_smart_guides.is_empty(), "T3.1 Smart Guides survive end_pointer_event(true)")

	# T4: Blend Material fallback Color(0,0,0,1) & bake color preservation
	var mmgr := MaterialManagerType.new()
	root_n.material_manager = mmgr
	var blend_mat := ShaderMaterial.new()
	blend_mat.shader = load("res://addons/hammerforge/shaders/hf_vertex_blend.gdshader")
	blend_mat.set_meta(HFBlendMaterialHelperType.META_SLOT_PATHS, ["", "", "", ""])
	mmgr.materials.append(blend_mat)

	var plain_blend := _make_box_brush("b_plain_blend", Vector3.ZERO, Vector3(4, 2, 4))
	db.add_child(plain_blend)
	plain_blend.get_faces()
	for f in plain_blend.faces:
		f.material_idx = 0
	plain_blend.rebuild_preview()
	var pm: Mesh = plain_blend.mesh_instance.mesh if plain_blend.mesh_instance else null
	var pcolors: PackedColorArray = PackedColorArray()
	if pm != null and pm.get_surface_count() > 0:
		var arr := pm.surface_get_arrays(0)
		if arr[Mesh.ARRAY_COLOR] is PackedColorArray:
			pcolors = arr[Mesh.ARRAY_COLOR]
	_check(pcolors.size() > 0 and pcolors[0].r == 0.0 and pcolors[0].g == 0.0 and pcolors[0].b == 0.0, "T4.1 Plain blend DraftBrush emits Color(0,0,0,1) ARRAY_COLOR")

	# Blend-painted displacement face
	var painted_blend := _make_box_brush("b_painted", Vector3(10, 0, 0), Vector3(4, 2, 4))
	db.add_child(painted_blend)
	painted_blend.get_faces()
	for f in painted_blend.faces:
		f.material_idx = 0
	var top_face = null
	for f in painted_blend.faces:
		f.ensure_geometry()
		if f.normal.y > 0.9:
			top_face = f
			break
	if top_face != null:
		var disp := HFDisplacementDataType.new()
		disp.init_flat(2)
		var dim := disp.get_dim()
		disp.blend_colors.resize(dim * dim)
		for i in range(dim * dim):
			disp.blend_colors[i] = Color(0.8, 0.2, 0.0, 1.0)
		top_face.displacement = disp
	var baker := BakerType.new()
	root_n.add_child(baker)
	var baked_direct: Node3D = baker.bake_from_faces([painted_blend], mmgr, null, 1, 0, {"use_atlas": false})
	var found_painted := false
	var has_body := false
	if baked_direct != null:
		for ch in baked_direct.get_children():
			if ch is StaticBody3D:
				has_body = true
			if ch is MeshInstance3D and ch.mesh != null and ch.mesh.get_surface_count() > 0:
				var barr: Array = ch.mesh.surface_get_arrays(0)
				if barr[Mesh.ARRAY_COLOR] is PackedColorArray:
					var bc: PackedColorArray = barr[Mesh.ARRAY_COLOR]
					for c in bc:
						if absf(c.r - 0.8) < 0.02 and absf(c.g - 0.2) < 0.02:
							found_painted = true
							break
		baked_direct.free()
	_check(found_painted and has_body, "T4.2 Direct face bake preserves blend ARRAY_COLOR and collision body")

	# CSG reprojection test
	var re_arr := []
	re_arr.resize(Mesh.ARRAY_MAX)
	re_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(8, 1, -2), Vector3(12, 1, -2), Vector3(10, 1, 2)])
	re_arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	var src_mesh := ArrayMesh.new()
	src_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, re_arr)
	src_mesh.surface_set_material(0, blend_mat)
	var blend_src := [{
		"normal": Vector3.UP,
		"plane_d": 1.0,
		"bounds": AABB(Vector3(8, 1, -2), Vector3(4, 0.01, 4)),
		"has_disp_colors": true,
		"grid_pos": PackedVector3Array([Vector3(8, 1, -2), Vector3(12, 1, -2), Vector3(8, 1, 2), Vector3(12, 1, 2)]),
		"grid_colors": PackedColorArray([Color(0.75, 0.25, 0.0, 1.0), Color(0.75, 0.25, 0.0, 1.0), Color(0.75, 0.25, 0.0, 1.0), Color(0.75, 0.25, 0.0, 1.0)]),
	}]
	var re_mesh := BakerType._apply_blend_colors_to_mesh(src_mesh, blend_src)
	var re_ok := false
	if re_mesh != null and re_mesh.get_surface_count() > 0:
		var rarr := re_mesh.surface_get_arrays(0)
		if rarr[Mesh.ARRAY_COLOR] is PackedColorArray:
			var rc: PackedColorArray = rarr[Mesh.ARRAY_COLOR]
			re_ok = rc.size() == 3 and absf(rc[0].r - 0.75) < 0.02 and absf(rc[0].g - 0.25) < 0.02
	_check(re_ok, "T4.3 CSG reprojection restores blend ARRAY_COLOR weights")

	# T5: Blend-painted vertex-edit protection + convex hull skips HIDDEN & outward normals
	_check(HFVertexSystemType._brush_has_blend_displacement(painted_blend) == true, "T5.1 Detects blend-painted displacement brush")
	var corner_local: Vector3 = top_face.local_verts[0]
	var snap_before := vs.offset_corners({"b_painted": PackedVector3Array([corner_local])}, Vector3(0, 1.5, 0))
	_check(snap_before.is_empty() and top_face.displacement != null and top_face.displacement.has_blend_weights(), "T5.2 Bending blend-painted face is rejected and keeps displacement intact")

	var hull_box := _make_box_brush("b_hull", Vector3.ZERO, Vector3(4, 2, 4))
	db.add_child(hull_box)
	hull_box.get_faces()
	for fi in range(hull_box.faces.size()):
		hull_box.faces[fi].ensure_geometry()
		hull_box.faces[fi].face_type = FaceDataType.FaceType.HIDDEN if fi == 0 else FaceDataType.FaceType.NORMAL
	var hverts := vs.get_brush_vertices(hull_box)
	var hfaces := vs._faces_from_convex_hull(hverts, hull_box.faces)
	var any_hidden := false
	var all_outward := true
	var centroid := Vector3.ZERO
	for hv in hverts:
		centroid += hv
	centroid /= float(maxi(1, hverts.size()))
	for hf in hfaces:
		if hf.is_hidden():
			any_hidden = true
		var fc := Vector3.ZERO
		for fv in hf.local_verts:
			fc += fv
		fc /= float(maxi(1, hf.local_verts.size()))
		if (fc - centroid).dot(hf.normal) <= 0.0:
			all_outward = false
	_check(not hfaces.is_empty() and all_outward and not any_hidden, "T5.3 Convex hull produces outward normals and skips HIDDEN template faces")

	# T6: Blend Paint hides resize handles and restores on deactivate
	var bp := HFBlendPaintToolType.new()
	plugin.gizmo_hidden = true
	bp.set_active(true, root_n, plugin)
	bp.set_active(false, root_n, plugin)
	_check(plugin.gizmo_hidden == false, "T6.1 BlendPaint.set_active(false) restores resize handles")

	# T7: Subtract preview hides when draft_brushes_node.visible == false
	var sp := HFSubtractPreviewType.new(root_n)
	sp.set_enabled(true)
	sp._active_count = 1
	root_n.draft_brushes_node.visible = false
	sp.sync_visibility()
	var sp_hidden: bool = sp._preview_container != null and not sp._preview_container.visible
	root_n.draft_brushes_node.visible = true
	sp.sync_visibility()
	sp.destroy()
	_check(sp_hidden, "T7.1 SubtractPreview hides _preview_container when draft_brushes_node hidden")

	# Cleanup
	baker.free()
	plugin.free()
	root_n.free()

	if _fails.is_empty():
		print("ALL PATCH 23 CHECKS PASSED (12/12)")
		quit(0)
	else:
		print("FAILED CHECKS: ", _fails)
		quit(1)
