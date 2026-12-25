@tool
extends SceneTree

const FaceSelectorType = preload("res://addons/hammerforge/face_selector.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")
const HFKnifeToolType = preload("res://addons/hammerforge/plugin_knife_tool.gd")
const HFModeBannerType = preload("res://addons/hammerforge/ui/hf_mode_banner.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFEditModeOverlayType = preload("res://addons/hammerforge/ui/hf_edit_mode_overlay.gd")
const HFViewportShadingType = preload("res://addons/hammerforge/systems/hf_viewport_shading.gd")
const HFKeymapType = preload("res://addons/hammerforge/hf_keymap.gd")
const HFCommandRegistryType = preload("res://addons/hammerforge/hf_command_registry.gd")
const HFSolidMeasureType = preload("res://addons/hammerforge/hf_solid_measure.gd")
const HFStateSystemType = preload("res://addons/hammerforge/systems/hf_state_system.gd")
const HFBrushSystemType = preload("res://addons/hammerforge/systems/hf_brush_system.gd")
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


func _make_box_brush(sz: Vector3, bid: String = "b1") -> DraftBrushType:
	var b := DraftBrushType.new()
	b.brush_id = bid
	b.shape = DraftBrushType.BrushShape.BOX
	b.size = sz
	root.add_child(b)
	b._update_visuals()
	return b


class _MockToolbar extends HFContextToolbarType:
	var angle_updates := 0
	var last_angle := -999.0

	func update_knife_live_angle(angle_deg: float) -> void:
		angle_updates += 1
		last_angle = angle_deg
		super.update_knife_live_angle(angle_deg)


class _MockPlugin extends RefCounted:
	var hud_calls := 0
	var _context_toolbar: Object = null
	var last_3d_camera: Camera3D = null
	var _viewport_overlay_host: Control = null
	var selected_nodes: Array = []

	func _update_hud_context() -> void:
		hud_calls += 1

	func _hammerforge_selection_nodes(_root: Node, _brushes_only: bool = false) -> Array:
		return selected_nodes


class _MockRoot extends Node3D:
	var grid_snap := 0.5
	var brushes: Array = []
	var face_selection: Dictionary = {}
	var baked_container: Node3D = null
	var subtract_preview = null

	func find_brush_by_id(bid: String) -> Node:
		for b in brushes:
			if b != null and str(b.brush_id) == bid:
				return b
		return null

	func get_all_draft_brushes() -> Array:
		return brushes

	func tag_brush_dirty(_bid: String) -> void:
		pass

	func pick_face(camera: Camera3D, mouse_pos: Vector2) -> Dictionary:
		return FaceSelectorType.intersect_brushes(
			brushes, camera.project_ray_origin(mouse_pos), camera.project_ray_normal(mouse_pos)
		)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p40", "HFVersion.DEV_BUILD == p40")

	# 2. FaceSelector backface culling (no pierce-through to back inner wall)
	var b_box := _make_box_brush(Vector3(4.0, 2.0, 4.0), "box_fs")
	b_box.global_position = Vector3.ZERO
	# Ray inside the box shooting toward +Z back wall should NOT hit the inner face.
	var hit_inside := FaceSelectorType.intersect_brushes([b_box], Vector3(0, 0, 0), Vector3(0, 0, 1))
	_check(hit_inside.is_empty(), "FaceSelector culls back-facing inner wall")
	# Ray from above hitting top face SHOULD hit with valid UV.
	var hit_top := FaceSelectorType.intersect_brushes([b_box], Vector3(0, 5, 0), Vector3(0, -1, 0))
	_check(not hit_top.is_empty(), "FaceSelector hits front top face")
	_check(hit_top.get("uv") is Vector2, "FaceSelector computes UV for winning hit")

	# 3. Knife MouseMotion uses lightweight angle update (no _update_hud_context spam) + surface clamp
	var cam := Camera3D.new()
	cam.look_at_from_position(Vector3(0, 6, 6), Vector3.ZERO, Vector3.UP)
	root.add_child(cam)
	var mock_root := _MockRoot.new()
	mock_root.brushes = [b_box]
	root.add_child(mock_root)
	var mock_tb := _MockToolbar.new()
	var mock_plugin := _MockPlugin.new()
	mock_plugin._context_toolbar = mock_tb
	mock_plugin.last_3d_camera = cam
	var kt := HFKnifeToolType.new()
	kt.start(mock_plugin, mock_root, cam, Vector2(400, 300), false)
	var calls_before := mock_plugin.hud_calls
	var mm := InputEventMouseMotion.new()
	mm.position = Vector2(420, 310)
	kt.handle_input(mock_plugin, mm, mock_root, cam, mm.position)
	_check(mock_plugin.hud_calls == calls_before, "Knife MouseMotion skips full _update_hud_context")
	_check(mock_tb.angle_updates >= 1, "Knife MouseMotion calls update_knife_live_angle")
	# Clamp outside point onto top face polygon
	var top_f: FaceDataType = b_box.faces[0]
	for f in b_box.faces:
		f.ensure_geometry()
		if f.normal.y > 0.9:
			top_f = f
			break
	var clamped_w := HFKnifeToolType._clamp_world_point_to_face(
		Vector3(10.0, 1.0, 10.0), top_f, b_box.global_transform
	)
	_check(absf(clamped_w.x) <= 2.01 and absf(clamped_w.z) <= 2.01, "Surface clamp keeps point on locked face")
	kt.cancel(mock_plugin)

	# 4. HFModeBanner: borderless, shadowed plain text, no dot
	var banner := HFModeBannerType.new()
	_check(banner.get_theme_stylebox("panel") is StyleBoxEmpty, "HFModeBanner panel is StyleBoxEmpty")
	_check(banner.find_child("BannerDot", true, false) == null, "HFModeBanner has no BannerDot")
	var title_lbl := banner.find_child("BannerTitle", true, false) as Label
	_check(title_lbl != null, "HFModeBanner has BannerTitle")
	if title_lbl != null:
		_check(title_lbl.get_theme_constant("shadow_outline_size") > 0, "HFModeBanner label has shadow_outline_size")
		_check(title_lbl.get_theme_constant("shadow_offset_y") > 0, "HFModeBanner label has shadow_offset_y")
		_check(title_lbl.get_theme_color("font_shadow_color").a > 0.5, "HFModeBanner label has visible shadow")
	banner.free()

	# 5. Scheme A: DraftBrush.mesh_instance is INTERNAL_MODE_BACK + legacy migration + local AABB
	_check(b_box.get_child_count(false) == 0, "DraftBrush has 0 public children (hides yellow AABB)")
	_check(b_box.get_child_count(true) >= 1, "DraftBrush keeps internal mesh_instance child")
	var geo_aabb := b_box.get_local_geometry_aabb()
	_check(geo_aabb.size.is_equal_approx(Vector3(4.0, 2.0, 4.0)), "DraftBrush.get_local_geometry_aabb matches size")
	# Simulate legacy non-internal mesh child
	var b_legacy := DraftBrushType.new()
	b_legacy.brush_id = "legacy"
	b_legacy.shape = DraftBrushType.BrushShape.BOX
	b_legacy.size = Vector3(2, 2, 2)
	var old_mi := MeshInstance3D.new()
	old_mi.name = "Mesh"
	old_mi.mesh = BoxMesh.new()
	b_legacy.add_child(old_mi)
	root.add_child(b_legacy)
	b_legacy._ensure_mesh_instance()
	_check(b_legacy.get_child_count(false) == 0, "Legacy regular Mesh migrated to INTERNAL_MODE_BACK")
	_check(b_legacy.mesh_instance == old_mi, "Legacy Mesh reference preserved")

	# 6. HFKeymap + HFCommandRegistry + HFViewportShading Wireframe Overlay (Shift+W)
	var km := HFKeymapType.load_or_default("")
	_check(HFKeymapType.EVERY_MODE.has("toggle_viewport_wireframe_overlay"), "wireframe_overlay in EVERY_MODE")
	var shift_w := InputEventKey.new()
	shift_w.keycode = KEY_W
	shift_w.shift_pressed = true
	shift_w.pressed = true
	_check(km.matches("toggle_viewport_wireframe_overlay", shift_w), "Shift+W matches toggle_viewport_wireframe_overlay")
	_check(HFCommandRegistryType.dispatches("toggle_viewport_wireframe_overlay"), "Command registry has wireframe overlay")
	_check(km.conflicts_for("toggle_viewport_wireframe_overlay").is_empty(), "Shift+W has zero conflicts")

	var baked := Node3D.new()
	var baked_mi := MeshInstance3D.new()
	baked_mi.mesh = BoxMesh.new()
	baked.add_child(baked_mi)
	mock_root.baked_container = baked
	mock_root.add_child(baked)
	var sh := HFViewportShadingType.new()
	_check(sh.toggle_wireframe_overlay(mock_root) == true, "Wireframe overlay toggles ON")
	_check(bool(mock_root.get_meta(&"_hf_wireframe_overlay", false)), "Root meta tracks wireframe overlay ON")
	_check(baked_mi.material_overlay is ShaderMaterial, "Baked mesh receives wireframe ShaderMaterial overlay")
	_check(sh.toggle_wireframe_overlay(mock_root) == false, "Wireframe overlay toggles OFF")
	_check(baked_mi.material_overlay == null, "Baked mesh material_overlay restored cleanly")
	sh.shutdown()

	# 7. HFSolidMeasure.open_edge_count + HFStateSystem._faces_close with T-junction
	var tj_faces: Array = [
		# Bottom (y=0)
		_make_face([Vector3(0, 0, 0), Vector3(2, 0, 0), Vector3(2, 0, 2), Vector3(0, 0, 2)]),
		# Top split into 2 halves along x=1 (introducing T-junctions at (1,2,0) and (1,2,2))
		_make_face([Vector3(0, 2, 0), Vector3(0, 2, 2), Vector3(1, 2, 2), Vector3(1, 2, 0)]),
		_make_face([Vector3(1, 2, 0), Vector3(1, 2, 2), Vector3(2, 2, 2), Vector3(2, 2, 0)]),
		# Front (z=2), Back (z=0), Left (x=0), Right (x=2) — NO midpoint vertices!
		_make_face([Vector3(0, 0, 2), Vector3(2, 0, 2), Vector3(2, 2, 2), Vector3(0, 2, 2)]),
		_make_face([Vector3(2, 0, 0), Vector3(0, 0, 0), Vector3(0, 2, 0), Vector3(2, 2, 0)]),
		_make_face([Vector3(0, 0, 0), Vector3(0, 0, 2), Vector3(0, 2, 2), Vector3(0, 2, 0)]),
		_make_face([Vector3(2, 0, 2), Vector3(2, 0, 0), Vector3(2, 2, 0), Vector3(2, 2, 2)]),
	]
	_check(HFSolidMeasureType.open_edge_count(tj_faces) == 0, "open_edge_count == 0 on closed solid with T-junctions")
	var tj_dicts: Array = []
	for f in tj_faces:
		tj_dicts.append(f.to_dict())
	_check(HFStateSystemType._faces_close(tj_dicts), "HFStateSystem._faces_close accepts T-junction CUSTOM solid")
	var open_faces := tj_faces.duplicate()
	open_faces.pop_back()
	_check(HFSolidMeasureType.open_edge_count(open_faces) > 0, "open_edge_count > 0 on genuinely open solid")

	# 8. Coplanar face merge: T-junction rectangle, concave rejection, cross-brush message
	var f_big := _make_face([Vector3(0, 0, 0), Vector3(0, 0, 2), Vector3(1, 0, 2), Vector3(1, 0, 0)])
	var f_sub1 := _make_face([Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(2, 0, 1), Vector3(2, 0, 0)])
	var f_sub2 := _make_face([Vector3(1, 0, 1), Vector3(1, 0, 2), Vector3(2, 0, 2), Vector3(2, 0, 1)])
	_check(HFBrushSystemType._faces_coplanar_and_adjacent(f_big, f_sub1), "Coplanar T-junction adjacency detected")
	var merged_tj := HFBrushSystemType.merge_coplanar_face_group([f_big, f_sub1, f_sub2])
	_check(merged_tj != null and merged_tj.local_verts.size() == 4, "T-junction faces merge into 4-vert rectangle")

	# Concave L-shape must be rejected cleanly
	var f_l1 := _make_face([Vector3(0, 0, 0), Vector3(0, 0, 2), Vector3(1, 0, 2), Vector3(1, 0, 0)])
	var f_l2 := _make_face([Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(2, 0, 1), Vector3(2, 0, 0)])
	var reason_l := {}
	var merged_l := HFBrushSystemType.merge_coplanar_face_group([f_l1, f_l2], reason_l)
	_check(merged_l == null and bool(reason_l.get("concave", false)), "Concave L-shape merge rejected cleanly")

	# Cross-brush clear error message
	var bs := HFBrushSystemType.new(mock_root)
	mock_root.brushes = [b_box, b_legacy]
	mock_root.face_selection = {b_box.brush_id: [0], b_legacy.brush_id: [0]}
	var cb_res := bs.merge_selected_coplanar_faces()
	_check(
		not bool(cb_res.get("ok", true)) and str(cb_res.get("message", "")).contains("different brushes"),
		"Cross-brush coplanar merge returns clear message"
	)

	# 9. Quick smoke test on HFEditModeOverlay quant key
	_check(HFEditModeOverlayType._quant_key(Vector3(1.0001, -2.0, 3.5)) == "1000,-2000,3500", "Overlay quant key works")

	mock_tb.free()
	mock_root.free()
	b_box.free()
	b_legacy.free()
	cam.free()

	print("PROBE_PATCH40: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
