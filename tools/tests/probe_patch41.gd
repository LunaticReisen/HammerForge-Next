@tool
extends SceneTree

const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const HFKnifeToolType = preload("res://addons/hammerforge/plugin_knife_tool.gd")
const HFModeBannerType = preload("res://addons/hammerforge/ui/hf_mode_banner.gd")
const HFViewportShadingType = preload("res://addons/hammerforge/systems/hf_viewport_shading.gd")
const HFSubtractPreviewType = preload("res://addons/hammerforge/systems/hf_subtract_preview.gd")
const HFSnapSystemType = preload("res://addons/hammerforge/hf_snap_system.gd")
const HFBrushSystemType = preload("res://addons/hammerforge/systems/hf_brush_system.gd")
const HFPluginViewportInputType = preload("res://addons/hammerforge/plugin_viewport_input.gd")
const HFSolidMeasureType = preload("res://addons/hammerforge/hf_solid_measure.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: " + label)


func _make_face(verts: Array) -> FaceDataType:
	var f := FaceDataType.new()
	var pv := PackedVector3Array()
	for v in verts:
		pv.append(v)
	f.local_verts = pv
	f.ensure_geometry()
	return f


func _make_box_brush(sz: Vector3, bid: String, pos: Vector3 = Vector3.ZERO) -> DraftBrushType:
	var b := DraftBrushType.new()
	b.brush_id = bid
	b.shape = DraftBrushType.BrushShape.BOX
	b.size = sz
	root.add_child(b)
	b.global_position = pos
	b._update_visuals()
	return b


class _MockRoot extends Node3D:
	var grid_snap := 0.5
	var brushes: Array = []
	var face_selection: Dictionary = {}
	var draft_brushes_node: Node3D = null
	var baked_container: Node3D = null
	var subtract_preview = null
	var grid_system = null
	var preview_brush = null

	func find_brush_by_id(bid: String) -> Node:
		for b in brushes:
			if b != null and str(b.brush_id) == bid:
				return b
		return null

	func get_all_draft_brushes() -> Array:
		return brushes

	func _iter_pick_nodes() -> Array:
		return brushes

	func tag_brush_dirty(_bid: String) -> void:
		pass

	func pick_face(camera: Camera3D, mouse_pos: Vector2) -> Dictionary:
		var ro := camera.project_ray_origin(mouse_pos)
		var rd := camera.project_ray_normal(mouse_pos)
		for b in brushes:
			if b == null:
				continue
			for fi in range(b.faces.size()):
				var f: FaceDataType = b.faces[fi]
				f.ensure_geometry()
				if f.normal.y > 0.9:
					var pl := Plane((b.global_transform.basis * f.normal).normalized(), b.global_transform * f.local_verts[0])
					var ip = pl.intersects_ray(ro, rd)
					if ip is Vector3:
						return {"brush": b, "face_idx": fi, "position": ip}
		return {}


class _MockGrid extends RefCounted:
	var cleared := false

	func set_cursor(_pt: Vector3, vis: bool) -> void:
		if not vis:
			cleared = true


class _MockPlugin extends RefCounted:
	var active_root: Node = null
	var dock = null
	var knife_active := true
	var last_3d_camera: Camera3D = null
	var _viewport_overlay_host: Control = null

	func _get_level_root() -> Node:
		return active_root

	func is_knife_tool_active() -> bool:
		return knife_active


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p41", "HFVersion.DEV_BUILD == p41")

	# 2. HFModeBanner soft shadow, no outline, no dot, no panel background
	var banner := HFModeBannerType.new()
	_check(banner.get_theme_stylebox("panel") is StyleBoxEmpty, "Banner panel empty")
	_check(banner.find_child("BannerDot", true, false) == null, "Banner has no dot")
	var title_lbl := banner.find_child("BannerTitle", true, false) as Label
	_check(title_lbl != null, "Banner has title label")
	if title_lbl != null:
		_check(title_lbl.get_theme_constant("outline_size") == 0, "Banner outline_size == 0")
		_check(title_lbl.get_theme_constant("shadow_offset_y") == 1, "Banner shadow_offset_y == 1")
		_check(title_lbl.get_theme_constant("shadow_outline_size") == 2, "Banner shadow_outline_size == 2")
		_check(title_lbl.get_theme_color("font_shadow_color").a <= 0.5, "Banner shadow is soft")
	banner.free()

	# 3. HFSubtractPreview.sync_visibility auto-syncs wireframe overlay to new Carved_* mesh
	var mr := _MockRoot.new()
	var db_node := Node3D.new()
	db_node.visible = true
	mr.draft_brushes_node = db_node
	mr.add_child(db_node)
	root.add_child(mr)

	var b_src := _make_box_brush(Vector3(4, 2, 4), "src_box", Vector3.ZERO)
	var b_far := _make_box_brush(Vector3(4, 2, 4), "far_box", Vector3(8, 0, 8))
	mr.brushes = [b_src, b_far]

	var sh := HFViewportShadingType.new()
	mr.set_meta(&"_hf_viewport_shading", sh)
	sh.set_wireframe_overlay(true, mr)

	var sp := HFSubtractPreviewType.new(mr)
	mr.subtract_preview = sp
	var pcont := Node3D.new()
	pcont.visible = true
	mr.add_child(pcont)
	sp._preview_container = pcont
	var carved_mi := MeshInstance3D.new()
	carved_mi.name = "Carved_123"
	carved_mi.mesh = BoxMesh.new()
	pcont.add_child(carved_mi)
	sp._carved_cache[b_src.get_instance_id()] = {"brush": b_src, "sig": "s", "mesh_inst": carved_mi}
	sp.sync_visibility()
	_check(carved_mi.material_overlay is ShaderMaterial, "SubtractPreview sync re-applies wireframe overlay to Carved_*")
	sh.shutdown()

	# 4. Smart Guides restriction & tightened threshold
	var snap := HFSnapSystemType.new(mr)
	snap.set_smart_guide_context(true, Transform3D.IDENTITY, Vector3.ZERO, ["src_box"])
	_check(snap.smart_guide_restrict_brush_ids == ["src_box"], "Smart guide allowlist recorded")
	_check(snap._smart_guide_threshold(Vector3.ZERO) <= 0.35, "Smart guide threshold tightened")
	# Point right on far_box's corner (6, 1, 6) should NOT match when restricted to src_box
	var sg_far := snap.evaluate_smart_guides(Vector3(6.02, 1.0, 6.02))
	_check(sg_far.is_empty(), "Smart guide ignores distant unrelated brush when restricted")
	snap.set_smart_guide_context(false)
	_check(snap.smart_guide_restrict_brush_ids.is_empty(), "Smart guide allowlist cleared when inactive")

	# 5. Greedy coplanar quad merge on 8-triangle ring around a rectangular hole
	var o0 := Vector3(-2, 0, -2)
	var o1 := Vector3(2, 0, -2)
	var o2 := Vector3(2, 0, 2)
	var o3 := Vector3(-2, 0, 2)
	var i0 := Vector3(-1, 0, -1)
	var i1 := Vector3(1, 0, -1)
	var i2 := Vector3(1, 0, 1)
	var i3 := Vector3(-1, 0, 1)
	var ring_tris: Array = [
		_make_face([o0, o1, i1]), _make_face([o0, i1, i0]),
		_make_face([o1, o2, i2]), _make_face([o1, i2, i1]),
		_make_face([o2, o3, i3]), _make_face([o2, i3, i2]),
		_make_face([o3, o0, i0]), _make_face([o3, i0, i3]),
	]
	var reduced := HFBrushSystemType.merge_coplanar_faces_greedy_convex(ring_tris)
	_check(reduced.size() == 4, "8-triangle hole ring merges into 4 quads (got %d)" % reduced.size())
	var all_quads := true
	for f in reduced:
		if f.local_verts.size() != 4:
			all_quads = false
	_check(all_quads, "All 4 merged outer ring faces are quads")

	# Closed-loop cut on box top face auto-merges outer ring into 4 clean quads + 1 inner quad
	var b_cut := _make_box_brush(Vector3(4, 2, 4), "cut_box", Vector3(20, 0, 0))
	var top_fi := -1
	for fi in range(b_cut.faces.size()):
		b_cut.faces[fi].ensure_geometry()
		if b_cut.faces[fi].normal.y > 0.9:
			top_fi = fi
			break
	_check(top_fi >= 0, "Found box top face")
	var loop := PackedVector3Array([
		Vector3(-1, 1, -1), Vector3(1, 1, -1), Vector3(1, 1, 1), Vector3(-1, 1, 1)
	])
	var inner_ids := HFKnifeToolType.split_face_with_closed_loop_indices(b_cut, top_fi, loop)
	_check(inner_ids.size() == 1, "Closed-loop cut returns 1 inner quad")
	_check(b_cut.faces.size() == 10, "Box with top quad cutout has 10 faces (5 sides + 1 inner + 4 outer quads), got %d" % b_cut.faces.size())
	_check(HFSolidMeasureType.open_edge_count(b_cut.faces) == 0, "Auto-quad cutout box remains closed solid")

	# 6. Knife TB/S2H translucent target tint wash + cache key
	var cam := Camera3D.new()
	cam.look_at_from_position(Vector3(0, 8, 8), Vector3.ZERO, Vector3.UP)
	root.add_child(cam)
	var mp := _MockPlugin.new()
	mp.active_root = mr
	mp.last_3d_camera = cam
	var kt := HFKnifeToolType.new()
	kt.start(mp, mr, cam, Vector2.ZERO, true)
	_check(kt._target_tint_mi != null and is_instance_valid(kt._target_tint_mi), "Knife creates _target_tint_mi")
	kt._hover_snap = {"brush_id": "src_box", "face_idx": 0, "world": Vector3.ZERO, "local": Vector3.ZERO, "snap_kind": "face"}
	kt._redraw_preview(cam)
	_check(kt._last_target_tint_key == "T|src_box", "Through-mode target tint caches hovered brush")
	_check(kt._target_tint_mesh.get_surface_count() == 1, "Target tint renders translucent surface")
	kt.set_through_mode(false, mp, mr, cam)
	kt._hover_snap = {"brush_id": "src_box", "face_idx": 0, "world": Vector3.ZERO, "local": Vector3.ZERO, "snap_kind": "face"}
	kt._redraw_preview(cam)
	_check(kt._last_target_tint_key == "S|src_box|0", "Surface-mode target tint caches hovered face")
	kt.cancel(mp)
	_check(kt._target_tint_mi == null, "Knife cancel frees _target_tint_mi")

	# 7. _post_input_sync_dot_grid skips raycast while Knife is active
	var mg := _MockGrid.new()
	mr.grid_system = mg
	mp.dock = RefCounted.new()
	mp.knife_active = true
	HFPluginViewportInputType._post_input_sync_dot_grid(mp, cam, InputEventMouseMotion.new())
	_check(mg.cleared, "Dot grid cursor cleared & skipped while Knife active")

	cam.free()
	b_cut.free()
	b_far.free()
	b_src.free()
	mr.free()

	print("PROBE_PATCH41: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
