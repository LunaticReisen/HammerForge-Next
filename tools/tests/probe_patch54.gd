@tool
extends SceneTree

const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const HFDisplacementDataType = preload("res://addons/hammerforge/displacement_data.gd")
const HFBakeSystemType = preload("res://addons/hammerforge/systems/hf_bake_system.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFBlendPaintToolType = preload("res://addons/hammerforge/systems/hf_blend_paint_tool.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFPluginEditActionsType = preload("res://addons/hammerforge/plugin_edit_actions.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFSubtractPreviewType = preload("res://addons/hammerforge/systems/hf_subtract_preview.gd")
const FaceSelectorType = preload("res://addons/hammerforge/face_selector.gd")
const MaterialManagerType = preload("res://addons/hammerforge/material_manager.gd")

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


func _make_solid_tex(color: Color, size_px: int = 16) -> ImageTexture:
	var img := Image.create(size_px, size_px, false, Image.FORMAT_RGBA8)
	img.fill(color)
	return ImageTexture.create_from_image(img)


func _make_polygon_prism_faces(sides: int, radius: float, height: float) -> Array[FaceDataType]:
	var faces: Array[FaceDataType] = []
	var half_h := height * 0.5
	var top_ring: Array[Vector3] = []
	var bot_ring: Array[Vector3] = []
	# Angle ascending around +Y makes (top[0], top[1], top[2]) clockwise from +Y (outward normal = +Y)
	for i in range(sides):
		var a := TAU * float(i) / float(sides)
		var x := cos(a) * radius
		var z := sin(a) * radius
		top_ring.append(Vector3(x, half_h, z))
		bot_ring.append(Vector3(x, -half_h, z))

	# Top cap (+Y outward)
	var f_top := FaceDataType.new()
	var tv := PackedVector3Array()
	for p in top_ring:
		tv.append(p)
	f_top.local_verts = tv
	f_top.ensure_geometry()
	if f_top.normal.y < 0.0:
		tv.reverse()
		f_top.local_verts = tv
		f_top.ensure_geometry()
	faces.append(f_top)

	# Bottom cap (-Y outward)
	var f_bot := FaceDataType.new()
	var bv := PackedVector3Array()
	for i in range(sides - 1, -1, -1):
		bv.append(bot_ring[i])
	f_bot.local_verts = bv
	f_bot.ensure_geometry()
	if f_bot.normal.y > 0.0:
		bv.reverse()
		f_bot.local_verts = bv
		f_bot.ensure_geometry()
	faces.append(f_bot)

	# Quad sides
	for i in range(sides):
		var ni := (i + 1) % sides
		var center_xz := (top_ring[i] + top_ring[ni]) * 0.5
		var expected_n := Vector3(center_xz.x, 0.0, center_xz.z).normalized()
		var f_side := FaceDataType.new()
		var sv := PackedVector3Array([top_ring[i], bot_ring[i], bot_ring[ni], top_ring[ni]])
		f_side.local_verts = sv
		f_side.ensure_geometry()
		if f_side.normal.dot(expected_n) < 0.0:
			sv.reverse()
			f_side.local_verts = sv
			f_side.ensure_geometry()
		faces.append(f_side)
	return faces


func _make_custom_prism_brush(lr, sides: int, radius: float, height: float, origin: Vector3) -> DraftBrushType:
	var b := DraftBrushType.new()
	b.shape = DraftBrushType.BrushShape.CUSTOM
	b.operation = CSGShape3D.OPERATION_UNION
	b.position = origin
	b.faces = _make_polygon_prism_faces(sides, radius, height)
	lr.draft_brushes_node.add_child(b)
	b.brush_id = lr._next_brush_id() if lr.has_method("_next_brush_id") else "custom_%d_%d" % [sides, b.get_instance_id()]
	b.rebuild_preview()
	return b


func _make_triangle_pyramid_brush(lr, origin: Vector3) -> DraftBrushType:
	var b := DraftBrushType.new()
	b.shape = DraftBrushType.BrushShape.CUSTOM
	b.operation = CSGShape3D.OPERATION_UNION
	b.position = origin
	var apex := Vector3(0.0, 2.0, 0.0)
	var base: Array[Vector3] = [
		Vector3(-2.0, 0.0, -2.0),
		Vector3(2.0, 0.0, -2.0),
		Vector3(2.0, 0.0, 2.0),
		Vector3(-2.0, 0.0, 2.0),
	]
	var faces: Array[FaceDataType] = []
	var centroid := Vector3(0.0, 0.5, 0.0)
	# Bottom quad
	var f_bot := FaceDataType.new()
	var bv := PackedVector3Array([base[0], base[1], base[2], base[3]])
	f_bot.local_verts = bv
	f_bot.ensure_geometry()
	if f_bot.normal.y > 0.0:
		bv.reverse()
		f_bot.local_verts = bv
		f_bot.ensure_geometry()
	faces.append(f_bot)
	# 4 triangular sides
	for i in range(4):
		var ni := (i + 1) % 4
		var fv := PackedVector3Array([base[i], base[ni], apex])
		var f := FaceDataType.new()
		f.local_verts = fv
		f.ensure_geometry()
		var out_dir: Vector3 = ((base[i] + base[ni] + apex) / 3.0) - centroid
		if f.normal.dot(out_dir) < 0.0:
			fv.reverse()
			f.local_verts = fv
			f.ensure_geometry()
		faces.append(f)
	b.faces = faces
	lr.draft_brushes_node.add_child(b)
	b.brush_id = lr._next_brush_id() if lr.has_method("_next_brush_id") else "tri_pyr_%d" % b.get_instance_id()
	b.rebuild_preview()
	return b


func _mesh_triangle_count(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var total := 0
	for s in range(mesh.get_surface_count()):
		var arr := mesh.surface_get_arrays(s)
		if arr.size() <= Mesh.ARRAY_VERTEX:
			continue
		var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr.size() > Mesh.ARRAY_INDEX and arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		if not idx.is_empty():
			total += idx.size() / 3
		else:
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			total += verts.size() / 3
	return total


func _mesh_world_aabb(container: Node3D) -> AABB:
	var out := AABB()
	var inited := false
	for node in container.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var local_box := mi.mesh.get_aabb()
		var corners: Array[Vector3] = [
			local_box.position,
			local_box.position + Vector3(local_box.size.x, 0, 0),
			local_box.position + Vector3(0, local_box.size.y, 0),
			local_box.position + Vector3(0, 0, local_box.size.z),
			local_box.position + Vector3(local_box.size.x, local_box.size.y, 0),
			local_box.position + Vector3(local_box.size.x, 0, local_box.size.z),
			local_box.position + Vector3(0, local_box.size.y, local_box.size.z),
			local_box.position + local_box.size,
		]
		for c in corners:
			var wp: Vector3 = mi.global_transform * c
			if not inited:
				out = AABB(wp, Vector3.ZERO)
				inited = true
			else:
				out = out.expand(wp)
	return out


func _check_triangle_winding(face: FaceDataType, label: String) -> void:
	var tri: Dictionary = face.triangulate()
	var verts: PackedVector3Array = tri.get("verts", PackedVector3Array())
	var uvs: PackedVector2Array = tri.get("uvs", PackedVector2Array())
	var normals: PackedVector3Array = tri.get("normals", PackedVector3Array())
	var colors: PackedColorArray = tri.get("colors", PackedColorArray())
	_check(verts.size() >= 3 and verts.size() % 3 == 0, "%s: triangulate emits valid triangles (%d verts)" % [label, verts.size()])
	_check(uvs.size() == verts.size(), "%s: uvs match verts" % label)
	_check(normals.size() == verts.size(), "%s: normals match verts" % label)
	_check(colors.size() == verts.size(), "%s: colors match verts" % label)
	var has_nonzero_weight := false
	var bad_winding := 0
	for i in range(0, verts.size(), 3):
		var p0 := verts[i]
		var p1 := verts[i + 1]
		var p2 := verts[i + 2]
		var wn := (p2 - p0).cross(p1 - p0)
		if wn.length_squared() > 1e-10 and wn.dot(face.normal) < -0.0001:
			bad_winding += 1
	for c in colors:
		if c.r > 0.0001 or c.g > 0.0001 or c.b > 0.0001:
			has_nonzero_weight = true
			break
	_check(bad_winding == 0, "%s: all triangles match clockwise outward winding (bad=%d)" % [label, bad_winding])
	_check(has_nonzero_weight, "%s: triangulate emits non-zero blend colors" % label)


func _collect_ordered_cell_paths(mb) -> Array[String]:
	var out: Array[String] = []
	for i in range(mb._cell_to_palette_index.size()):
		var slot: int = int(mb._cell_to_palette_index[i])
		if slot >= 0 and mb._material_manager != null and slot < mb._material_manager.materials.size():
			var mat = mb._material_manager.materials[slot]
			out.append(mat.resource_path if mat != null else "")
		else:
			out.append(str(mb._cell_to_project_path.get(i, "")))
	return out


class MockSelection:
	extends RefCounted
	var nodes: Array = []
	func clear() -> void:
		nodes.clear()
	func get_selected_nodes() -> Array:
		return nodes.duplicate()


class MockEditorInterface:
	extends RefCounted
	var sel := MockSelection.new()
	func get_selection():
		return sel


class MockDock:
	extends RefCounted
	var toasts: Array = []
	func show_toast(msg: String, level: int = 0) -> void:
		toasts.append({"msg": msg, "level": level})


class MockPlugin:
	extends Node
	var hf_selection: Array = []
	var editor_iface := MockEditorInterface.new()
	var undo_redo = null
	var dock := MockDock.new()
	var history_calls: Array = []
	var dialogs_added: Array = []

	func get_editor_interface():
		return editor_iface

	func _get_undo_redo():
		return undo_redo

	func _current_selection_nodes() -> Array:
		return editor_iface.sel.get_selected_nodes()

	func _managed_entity_owner(_root: Node, node: Node) -> Node:
		return node

	func _record_history(_action: String) -> void:
		history_calls.append(_action)

	func _add_confirmable_dialog(dlg: Node) -> void:
		dialogs_added.append(dlg)


class MockUserPrefs:
	extends RefCounted
	pass


func _run() -> void:
	var prev_lang := HFTranslationType.language

	# =====================================================================
	# Test 1: CSG Custom Brush + Auto NoDraw + Closed Hidden Mesh
	# =====================================================================
	var lr1 := LevelRootType.new()
	root.add_child(lr1)
	await process_frame
	lr1.bake_use_face_materials = true

	var prism6 := _make_custom_prism_brush(lr1, 6, 2.0, 2.0, Vector3(0.0, 1.0, 0.0))
	var touching_box := lr1.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4.0, 2.0, 4.0),
		"center": Vector3(3.5, 1.0, 0.0),
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	var cutter_box := lr1.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(1.0, 3.0, 1.0),
		"center": Vector3(3.5, 1.0, 0.0),
		"operation": CSGShape3D.OPERATION_SUBTRACTION,
	}) as DraftBrushType
	_check(prism6 != null and prism6.faces.size() == 8, "T1: Created 6-sided custom prism (2 caps + 6 sides)")
	_check(touching_box != null and cutter_box != null, "T1: Created touching box + CSG cutter")

	# Mark one face on the custom prism hidden and rebuild preview to verify _authored_brush_mesh stays closed
	var full_tri_count := 0
	for f in prism6.faces:
		f.ensure_geometry()
		var t: Dictionary = f.triangulate()
		full_tri_count += (t.get("verts", PackedVector3Array()) as PackedVector3Array).size() / 3
	prism6.faces[2].face_type = FaceDataType.FaceType.HIDDEN
	prism6.rebuild_preview()
	var authored_mesh := HFBakeSystemType._authored_brush_mesh(prism6)
	var authored_tris := _mesh_triangle_count(authored_mesh)
	_check(authored_mesh != null, "T1: _authored_brush_mesh returns mesh for CUSTOM brush with hidden face")
	_check(authored_tris == full_tri_count, "T1: _authored_brush_mesh includes hidden face (%d == %d)" % [authored_tris, full_tri_count])
	_check(full_tri_count == 20, "T1: 6-sided prism closed triangle count == 20 (got %d)" % full_tri_count)
	# Also verify the closed-mesh rebuild path ignores an open/empty mesh_instance.mesh
	var saved_mesh := prism6.mesh_instance.mesh
	prism6.mesh_instance.mesh = ArrayMesh.new()
	var closed_fallback := HFBakeSystemType._authored_brush_mesh(prism6)
	_check(_mesh_triangle_count(closed_fallback) == 20, "T1: _authored_brush_mesh rebuilds closed 20-tri mesh even when mesh_instance.mesh is open/empty")
	prism6.mesh_instance.mesh = saved_mesh

	# Restore face type for bake check
	prism6.faces[2].face_type = FaceDataType.FaceType.NORMAL
	prism6.rebuild_preview()

	# CSG bake with auto_nodraw enabled should skip Auto NoDraw on CSG path and keep custom brush solid
	var baked_ok: bool = await lr1.bake(false, false)
	_check(baked_ok, "T1: CSG bake() succeeds with custom prism + touching box + subtractor")
	_check(lr1.baked_container != null, "T1: baked_container exists after bake")
	var baked_box := _mesh_world_aabb(lr1.baked_container)
	_check(baked_box.size.x > 0.1 and baked_box.size.y > 0.1 and baked_box.size.z > 0.1, "T1: baked_container has non-empty mesh AABB (%s)" % baked_box)
	# Custom prism spans approximately x=[-2, 2], y=[0, 2], z=[-1.73, 1.73]
	_check(baked_box.position.x <= -1.9 and baked_box.end.x >= 1.9, "T1: baked AABB covers custom prism X bounds (%s)" % baked_box)
	_check(baked_box.position.y <= 0.05 and baked_box.end.y >= 1.95, "T1: baked AABB covers custom prism Y bounds (%s)" % baked_box)
	_check(baked_box.position.z <= -1.6 and baked_box.end.z >= 1.6, "T1: baked AABB covers custom prism Z bounds (%s)" % baked_box)

	# Test _collect_blend_color_sources() on polygon-subdivided 6-sided cap
	var paint_tool := HFBlendPaintToolType.new()
	paint_tool.radius = 2.0
	paint_tool.strength = 1.0
	paint_tool.set_channel(1)
	var painted_cap := paint_tool.paint_at_world(prism6, 0, Vector3(0.0, 2.0, 0.0), false)
	_check(painted_cap, "T1: paint_at_world succeeded on 6-sided prism cap")
	var sources: Array = lr1.bake_system._collect_blend_color_sources([prism6], Transform3D.IDENTITY)
	_check(sources.size() == 1, "T1: _collect_blend_color_sources returns 1 entry for polygon-subdivided face (got %d)" % sources.size())
	if sources.size() > 0:
		var gp: PackedVector3Array = sources[0].get("grid_pos", PackedVector3Array())
		var gc: PackedColorArray = sources[0].get("grid_colors", PackedColorArray())
		var expected_cnt: int = prism6.faces[0].displacement.get_vertex_count()
		_check(gp.size() == expected_cnt and gc.size() == expected_cnt, "T1: polygon blend source count matches vertex count (%d == %d)" % [gp.size(), expected_cnt])
		var any_nz := false
		for c in gc:
			if c.r > 0.0001 or c.g > 0.0001 or c.b > 0.0001:
				any_nz = true
				break
		_check(any_nz, "T1: polygon blend source contains non-zero blend colors")

	# =====================================================================
	# Test 2: Undo Restore Dirty Flag
	# =====================================================================
	var before_state: Dictionary = lr1.capture_state()
	var added_b := lr1.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2.0, 2.0, 2.0),
		"center": Vector3(10.0, 1.0, 0.0),
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	_check(added_b != null, "T2: added temporary brush before undo")
	lr1._full_reconcile_needed = false
	lr1.restore_state(before_state)
	_check(lr1._full_reconcile_needed == true, "T2: restore_state() sets _full_reconcile_needed == true")

	# restore_brush_scope(): modifying existing brush tags _dirty_brush_ids
	lr1._full_reconcile_needed = false
	lr1._dirty_brush_ids.clear()
	var modify_scope: Dictionary = lr1.capture_brush_scope([touching_box.brush_id], [])
	_check(not modify_scope.is_empty(), "T2: captured brush scope for touching_box")
	lr1.state_system.restore_brush_scope(modify_scope)
	_check(lr1._dirty_brush_ids.has(touching_box.brush_id), "T2: restore_brush_scope tags restored brush_id in _dirty_brush_ids")

	# restore_brush_scope(): non-empty remove sets _full_reconcile_needed
	lr1._full_reconcile_needed = false
	var rm_scope := {
		"brushes": [],
		"remove": ["nonexistent_id_for_flag_check"],
	}
	lr1.state_system.restore_brush_scope(rm_scope)
	_check(lr1._full_reconcile_needed == true, "T2: restore_brush_scope with non-empty remove sets _full_reconcile_needed == true")

	# can_reuse_baked_for_playtest() still returns true when BAKED_GEO_HASH_META matches
	var rebake_t2: bool = await lr1.bake(false, false)
	_check(rebake_t2, "T2: bake() succeeds for hash check")
	lr1._full_reconcile_needed = true
	_check(bool(lr1.can_reuse_baked_for_playtest()), "T2: can_reuse_baked_for_playtest() == true when BAKED_GEO_HASH_META matches even with _full_reconcile_needed")

	# =====================================================================
	# Test 3: 3D Del No Modal
	# =====================================================================
	var mock_plugin := MockPlugin.new()
	root.add_child(mock_plugin)
	var del_brushes: Array = []
	for k in range(4):
		var db := lr1.create_brush_from_info({
			"shape": DraftBrushType.BrushShape.BOX,
			"size": Vector3(1.0, 1.0, 1.0),
			"center": Vector3(20.0 + float(k) * 2.0, 1.0, 0.0),
			"operation": CSGShape3D.OPERATION_UNION,
		}) as DraftBrushType
		del_brushes.append(db)
		mock_plugin.editor_iface.sel.nodes.append(db)
	var count_before_del := lr1.draft_brushes_node.get_child_count()
	var dlg_count_before := 0
	for n in root.find_children("*", "ConfirmationDialog", true, false):
		dlg_count_before += 1

	HFTranslationType.apply_language("en")
	var del_ok: bool = HFPluginEditActionsType.delete_selected(mock_plugin, lr1)
	var count_after_del := lr1.draft_brushes_node.get_child_count()
	var dlg_count_after := 0
	for n in root.find_children("*", "ConfirmationDialog", true, false):
		dlg_count_after += 1

	_check(del_ok, "T3: delete_selected() returns true")
	_check(mock_plugin.dialogs_added.is_empty() and dlg_count_after == dlg_count_before, "T3: delete_selected() creates NO ConfirmationDialog for 4 objects")
	_check(count_after_del == count_before_del - 4, "T3: delete_selected() immediately deleted 4 brushes (%d -> %d)" % [count_before_del, count_after_del])
	_check(mock_plugin.dock.toasts.size() == 1 and str(mock_plugin.dock.toasts[0]["msg"]).contains("4") and str(mock_plugin.dock.toasts[0]["msg"]).contains("Ctrl+Z"), "T3: delete_selected() emitted undo toast (%s)" % str(mock_plugin.dock.toasts))
	mock_plugin.free()

	# =====================================================================
	# Test 4: FaceSelector World Normal
	# =====================================================================
	var lr4 := LevelRootType.new()
	root.add_child(lr4)
	await process_frame
	var flat_box := lr4.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4.0, 4.0, 4.0),
		"center": Vector3.ZERO,
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	var hit_up: Dictionary = FaceSelectorType.intersect_brushes([flat_box], Vector3(0.0, 10.0, 0.0), Vector3.DOWN)
	_check(hit_up.has("normal") and (hit_up["normal"] as Vector3).dot(Vector3.UP) > 0.99, "T4: horizontal UP hit normal (%s)" % str(hit_up.get("normal", null)))

	var hit_right: Dictionary = FaceSelectorType.intersect_brushes([flat_box], Vector3(10.0, 0.0, 0.0), Vector3.LEFT)
	_check(hit_right.has("normal") and (hit_right["normal"] as Vector3).dot(Vector3.RIGHT) > 0.99, "T4: vertical RIGHT hit normal (%s)" % str(hit_right.get("normal", null)))

	var hit_left: Dictionary = FaceSelectorType.intersect_brushes([flat_box], Vector3(-10.0, 0.0, 0.0), Vector3.RIGHT)
	_check(hit_left.has("normal") and (hit_left["normal"] as Vector3).dot(Vector3.LEFT) > 0.99, "T4: vertical LEFT hit normal (%s)" % str(hit_left.get("normal", null)))

	var sloped_box := lr4.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4.0, 4.0, 4.0),
		"center": Vector3(12.0, 0.0, 0.0),
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	sloped_box.rotation_degrees = Vector3(0.0, 0.0, -45.0)
	var expected_slope_n := (sloped_box.global_transform.basis * Vector3.UP).normalized()
	var hit_slope: Dictionary = FaceSelectorType.intersect_brushes([sloped_box], Vector3(12.0 + 10.0 * expected_slope_n.x, 10.0 * expected_slope_n.y, 0.0), -expected_slope_n)
	_check(hit_slope.has("normal") and (hit_slope["normal"] as Vector3).dot(expected_slope_n) > 0.99, "T4: 45-degree sloped hit normal (%s vs %s)" % [str(hit_slope.get("normal", null)), str(expected_slope_n)])

	# Displaced/subdivided top face
	var disp_box := lr4.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(4.0, 4.0, 4.0),
		"center": Vector3(24.0, 0.0, 0.0),
		"operation": CSGShape3D.OPERATION_UNION,
	}) as DraftBrushType
	var top_idx := -1
	for i in range(disp_box.faces.size()):
		disp_box.faces[i].ensure_geometry()
		if disp_box.faces[i].normal.dot(Vector3.UP) > 0.9:
			top_idx = i
			break
	_check(top_idx >= 0, "T4: found top face for displacement test")
	if top_idx >= 0:
		var qd := HFDisplacementDataType.new()
		qd.init_flat(2)
		disp_box.faces[top_idx].displacement = qd
		var hit_disp: Dictionary = FaceSelectorType.intersect_brushes([disp_box], Vector3(24.0, 10.0, 0.0), Vector3.DOWN)
		_check(hit_disp.has("normal") and (hit_disp["normal"] as Vector3).dot(Vector3.UP) > 0.99, "T4: displaced/subdivided face hit normal (%s)" % str(hit_disp.get("normal", null)))

	# =====================================================================
	# Test 5: N-gon & Triangle Blend Paint + Winding + Round-trip
	# =====================================================================
	var pt := HFBlendPaintToolType.new()
	pt.radius = 2.0
	pt.strength = 1.0
	pt.set_channel(1)

	# 3-vert triangle face
	var pyr := _make_triangle_pyramid_brush(lr4, Vector3(0.0, 0.0, 15.0))
	var tri_face_idx := -1
	for i in range(pyr.faces.size()):
		if pyr.faces[i].local_verts.size() == 3:
			tri_face_idx = i
			break
	_check(tri_face_idx >= 0, "T5: found 3-vert triangle face")
	if tri_face_idx >= 0:
		var tf: FaceDataType = pyr.faces[tri_face_idx]
		var tc := (tf.local_verts[0] + tf.local_verts[1] + tf.local_verts[2]) / 3.0
		var ok3 := pt.paint_at_world(pyr, tri_face_idx, pyr.global_transform * tc, false)
		_check(ok3, "T5: paint_at_world on 3-vert triangle returns true")
		_check(tf.displacement != null and tf.displacement.polygon_sides == 3, "T5: 3-vert face polygon_sides == 3")
		_check_triangle_winding(tf, "T5-tri3")
		var d3: Dictionary = tf.displacement.to_dict()
		var r3 := HFDisplacementDataType.from_dict(d3)
		_check(r3 != null and r3.polygon_sides == 3 and r3.blend_colors == tf.displacement.blend_colors, "T5: 3-vert to_dict/from_dict preserves polygon_sides and blend_colors")

	# 5-vert pentagon face
	var prism5 := _make_custom_prism_brush(lr4, 5, 2.0, 2.0, Vector3(10.0, 1.0, 15.0))
	var f5: FaceDataType = prism5.faces[0]
	var ok5 := pt.paint_at_world(prism5, 0, Vector3(10.0, 2.0, 15.0), false)
	_check(ok5, "T5: paint_at_world on 5-vert pentagon returns true")
	_check(f5.displacement != null and f5.displacement.polygon_sides == 5, "T5: 5-vert face polygon_sides == 5")
	_check_triangle_winding(f5, "T5-pent5")
	var d5: Dictionary = f5.displacement.to_dict()
	var r5 := HFDisplacementDataType.from_dict(d5)
	_check(r5 != null and r5.polygon_sides == 5 and r5.blend_colors == f5.displacement.blend_colors, "T5: 5-vert to_dict/from_dict preserves polygon_sides and blend_colors")

	# 6-vert hexagon/beveled cap face
	var prism6_t5 := _make_custom_prism_brush(lr4, 6, 2.0, 2.0, Vector3(20.0, 1.0, 15.0))
	var f6: FaceDataType = prism6_t5.faces[0]
	var ok6 := pt.paint_at_world(prism6_t5, 0, Vector3(20.0, 2.0, 15.0), false)
	_check(ok6, "T5: paint_at_world on 6-vert face returns true")
	_check(f6.displacement != null and f6.displacement.polygon_sides == 6, "T5: 6-vert face polygon_sides == 6")
	_check_triangle_winding(f6, "T5-hex6")
	var d6: Dictionary = f6.displacement.to_dict()
	var r6 := HFDisplacementDataType.from_dict(d6)
	_check(r6 != null and r6.polygon_sides == 6 and r6.blend_colors == f6.displacement.blend_colors, "T5: 6-vert to_dict/from_dict preserves polygon_sides and blend_colors")

	# Legacy quad dict round-trip (without polygon_sides key)
	var quad_d := HFDisplacementDataType.new()
	quad_d.init_flat(2)
	quad_d.set_blend_color(1, 1, Color(0.5, 0.25, 0.0, 1.0))
	var qdict: Dictionary = quad_d.to_dict()
	_check(not qdict.has("polygon_sides"), "T5: legacy quad to_dict omits polygon_sides")
	var qrestored := HFDisplacementDataType.from_dict(qdict)
	_check(qrestored != null and qrestored.polygon_sides == 0 and qrestored.blend_colors == quad_d.blend_colors, "T5: legacy quad from_dict loads with polygon_sides == 0 and preserves blend_colors")

	# =====================================================================
	# Test 6: S2H Composite Blend Thumbnail + Recent Badge
	# =====================================================================
	var tex_r := _make_solid_tex(Color(1.0, 0.0, 0.0, 1.0))
	var tex_g := _make_solid_tex(Color(0.0, 1.0, 0.0, 1.0))
	var tex_b := _make_solid_tex(Color(0.0, 0.0, 1.0, 1.0))
	var tex_y := _make_solid_tex(Color(1.0, 1.0, 0.0, 1.0))
	var bmat := HFBlendMaterialHelperType.create_blend_material("", [], true)
	_check(bmat != null, "T6: created blend ShaderMaterial")
	# Set white tints to verify un-tinted quadrant colors first, then test tinting
	bmat.set_shader_parameter("tint_base", Color.WHITE)
	bmat.set_shader_parameter("tint_r", Color.WHITE)
	bmat.set_shader_parameter("tint_g", Color.WHITE)
	bmat.set_shader_parameter("tint_b", Color.WHITE)

	# 0 layers -> null
	var thumb0 := HFBlendMaterialHelperType.build_composite_thumbnail(bmat, 64)
	_check(thumb0 == null, "T6: 0-layer build_composite_thumbnail returns null")

	# 1 layer (red)
	bmat.set_shader_parameter("albedo_base", tex_r)
	var thumb1 := HFBlendMaterialHelperType.build_composite_thumbnail(bmat, 64)
	_check(thumb1 is ImageTexture and thumb1.get_width() == 64 and thumb1.get_height() == 64, "T6: 1-layer thumbnail is 64x64 ImageTexture")
	if thumb1 != null:
		var im1 := thumb1.get_image()
		var c1 := im1.get_pixel(32, 32)
		_check(c1.r > 0.9 and c1.g < 0.1 and c1.b < 0.1, "T6: 1-layer center pixel is red (%s)" % str(c1))

	# 2 layers (red, green)
	bmat.set_shader_parameter("albedo_r", tex_g)
	var thumb2 := HFBlendMaterialHelperType.build_composite_thumbnail(bmat, 64)
	_check(thumb2 is ImageTexture and thumb2.get_width() == 64 and thumb2.get_height() == 64, "T6: 2-layer thumbnail is 64x64 ImageTexture")
	if thumb2 != null:
		var im2 := thumb2.get_image()
		var tl2 := im2.get_pixel(4, 4)
		var br2 := im2.get_pixel(59, 59)
		var mid2 := im2.get_pixel(32, 32)
		_check(tl2.r > 0.9 and tl2.g < 0.1, "T6: 2-layer TL is red (%s)" % str(tl2))
		_check(br2.g > 0.9 and br2.r < 0.1, "T6: 2-layer BR is green (%s)" % str(br2))
		_check(mid2.r > 0.1 and mid2.g > 0.1, "T6: 2-layer center seam blends (%s)" % str(mid2))

	# 3 layers (red, green, blue)
	bmat.set_shader_parameter("albedo_g", tex_b)
	var thumb3 := HFBlendMaterialHelperType.build_composite_thumbnail(bmat, 64)
	_check(thumb3 is ImageTexture and thumb3.get_width() == 64 and thumb3.get_height() == 64, "T6: 3-layer thumbnail is 64x64 ImageTexture")
	if thumb3 != null:
		var im3 := thumb3.get_image()
		var top3 := im3.get_pixel(32, 4)
		var bl3 := im3.get_pixel(4, 59)
		var br3 := im3.get_pixel(59, 59)
		var mid3 := im3.get_pixel(32, 32)
		_check(top3.r > 0.9 and top3.g < 0.1 and top3.b < 0.1, "T6: 3-layer top is red (%s)" % str(top3))
		_check(bl3.g > 0.9 and bl3.r < 0.1 and bl3.b < 0.1, "T6: 3-layer BL is green (%s)" % str(bl3))
		_check(br3.b > 0.9 and br3.r < 0.1 and br3.g < 0.1, "T6: 3-layer BR is blue (%s)" % str(br3))
		_check(mid3.r < 0.95 and (mid3.g > 0.05 or mid3.b > 0.05), "T6: 3-layer center seam blends (%s)" % str(mid3))

	# 4 layers (red, green, blue, yellow)
	bmat.set_shader_parameter("albedo_b", tex_y)
	var thumb4 := HFBlendMaterialHelperType.build_composite_thumbnail(bmat, 64)
	_check(thumb4 is ImageTexture and thumb4.get_width() == 64 and thumb4.get_height() == 64, "T6: 4-layer thumbnail is 64x64 ImageTexture")
	if thumb4 != null:
		var im4 := thumb4.get_image()
		var tl4 := im4.get_pixel(4, 4)
		var tr4 := im4.get_pixel(59, 4)
		var bl4 := im4.get_pixel(4, 59)
		var br4 := im4.get_pixel(59, 59)
		var mid4 := im4.get_pixel(32, 32)
		_check(tl4.r > 0.9 and tl4.g < 0.1 and tl4.b < 0.1, "T6: 4-layer TL is red (%s)" % str(tl4))
		_check(tr4.g > 0.9 and tr4.r < 0.1 and tr4.b < 0.1, "T6: 4-layer TR is green (%s)" % str(tr4))
		_check(bl4.b > 0.9 and bl4.r < 0.1 and bl4.g < 0.1, "T6: 4-layer BL is blue (%s)" % str(bl4))
		_check(br4.r > 0.9 and br4.g > 0.9 and br4.b < 0.1, "T6: 4-layer BR is yellow (%s)" % str(br4))
		_check(mid4.r < 0.95 and mid4.g > 0.1 and mid4.b > 0.1, "T6: 4-layer center seam blends (%s)" % str(mid4))

	# Also verify non-white tint multiplication works on composite thumbnail
	bmat.set_shader_parameter("tint_r", Color(0.5, 0.5, 0.5, 1.0))
	var thumb4_tinted := HFBlendMaterialHelperType.build_composite_thumbnail(bmat, 64)
	if thumb4_tinted != null:
		var tr_tinted := thumb4_tinted.get_image().get_pixel(59, 4)
		_check(tr_tinted.g > 0.45 and tr_tinted.g < 0.55 and tr_tinted.r < 0.05, "T6: 4-layer tint multiplication applied (%s)" % str(tr_tinted))

	# Recent button badge & tooltip
	var mb := HFMaterialBrowserType.new()
	root.add_child(mb)
	var mm := MaterialManagerType.new()
	root.add_child(mm)
	HFTranslationType.apply_language("en")
	var recent_btn: Button = mb._make_recent_button("res://materials/blend/fake_test.tres", bmat, 0)
	_check(recent_btn != null, "T6: _make_recent_button returned Button")
	if recent_btn != null:
		_check(recent_btn.get_node_or_null("BlendBadge") != null, "T6: recent button has BlendBadge node")
		_check(recent_btn.get_node_or_null("BlendAccent") != null, "T6: recent button has BlendAccent node")
		_check(recent_btn.tooltip_text.contains("[Blend Material]"), "T6: recent button tooltip includes [Blend Material] (%s)" % recent_btn.tooltip_text)
		recent_btn.free()

	# =====================================================================
	# Test 7: Stable Imported Grid Order & Unified Delete Confirm
	# =====================================================================
	var p_alpha := "res://materials/legacy/world/clip.tres"
	var p_beta := "res://materials/legacy/world/ladder.tres"
	var p_gamma := "res://materials/legacy/world/skip.tres"
	var m_alpha := load(p_alpha) as Material
	var m_gamma := load(p_gamma) as Material
	_check(m_alpha != null and m_gamma != null, "T7: loaded read-only imported materials")
	var prefs := MockUserPrefs.new()
	mb.set_material_manager(mm)
	mb._user_prefs = prefs
	mb._view_mode = HFMaterialBrowserType.ViewMode.IMPORTED
	mb._selected_folders.clear()
	mb._project_paths = PackedStringArray([p_gamma, p_alpha, p_beta])
	mm.materials.clear()
	mm.materials.append(m_alpha)
	mb.rebuild()
	var order1 := _collect_ordered_cell_paths(mb)
	_check(order1 == [p_alpha, p_beta, p_gamma], "T7: initial imported grid order is sorted (%s)" % str(order1))
	mm.materials.append(m_gamma)
	mb.rebuild()
	var order2 := _collect_ordered_cell_paths(mb)
	_check(order2 == order1, "T7: binding gamma to palette does NOT jump imported grid order (%s vs %s)" % [str(order1), str(order2)])

	# Inspect plugin.gd source around _on_material_delete_requested
	var plugin_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin.gd")
	var md_idx := plugin_src.find("func _on_material_delete_requested(")
	var md_end := plugin_src.find("\nfunc ", md_idx + 10)
	var md_body := plugin_src.substr(md_idx, md_end - md_idx)
	_check(md_idx >= 0, "T7: found _on_material_delete_requested in plugin.gd")
	_check(not md_body.contains("if uses <= 0 and other_scenes.is_empty():"), "T7: immediate-delete bypass removed from _on_material_delete_requested")
	_check(md_body.contains("if not Engine.is_editor_hint() or not is_inside_tree():"), "T7: headless fallback preserved in _on_material_delete_requested")

	var fd_idx := plugin_src.find("func _format_delete_dialog_text(")
	var fd_end := plugin_src.find("\nfunc ", fd_idx + 10)
	var fd_body := plugin_src.substr(fd_idx, fd_end - fd_idx)
	_check(fd_idx >= 0, "T7: found _format_delete_dialog_text in plugin.gd")
	_check(fd_body.contains("elif other_scenes.is_empty():") and fd_body.contains("Delete material file '{name}'? This moves the .tres file to trash."), "T7: _format_delete_dialog_text returns delete confirm text for unused unreferenced file")

	# Verify zh_CN.po contains our new entries and no duplicate entries among them
	var po_src := FileAccess.get_file_as_string("res://addons/hammerforge/translations/zh_CN.po")
	_check(po_src.count("msgid \"Delete material file '{name}'? This moves the .tres file to trash.\"") == 1, "T7: zh_CN.po has exact 1 delete confirm msgid")
	_check(po_src.count("msgid \"[Blend Material]\"") == 1, "T7: zh_CN.po has exact 1 [Blend Material] msgid")
	_check(po_src.count("msgid \"Deleted {count} object (Ctrl+Z to undo)\"") == 1 and po_src.contains("msgid_plural \"Deleted {count} objects (Ctrl+Z to undo)\""), "T7: zh_CN.po has exact 1 pluralized delete toast msgid")

	# Restore locale & cleanup
	HFTranslationType.apply_language(prev_lang)
	mb.queue_free()
	mm.queue_free()
	lr1.queue_free()
	lr4.queue_free()
	await process_frame

	print("PROBE_PATCH54: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
