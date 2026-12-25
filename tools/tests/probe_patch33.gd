@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const HFBakePipelineType = preload("res://addons/hammerforge/hf_bake_pipeline.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFConsolePanelType = preload("res://addons/hammerforge/ui/hf_console_panel.gd")
const HFBevelSystemType = preload("res://addons/hammerforge/systems/hf_bevel_system.gd")
const HFConvexClipType = preload("res://addons/hammerforge/hf_convex_clip.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


func _vkey(v: Vector3) -> String:
	return "%.3f,%.3f,%.3f" % [
		0.0 if absf(v.x) < 0.0005 else v.x,
		0.0 if absf(v.y) < 0.0005 else v.y,
		0.0 if absf(v.z) < 0.0005 else v.z,
	]


func _edge_key(a: Vector3, b: Vector3) -> String:
	var ka := _vkey(a)
	var kb := _vkey(b)
	return (ka + "|" + kb) if ka < kb else (kb + "|" + ka)


func _check_watertight_manifold(faces: Array) -> Dictionary:
	var edge_counts: Dictionary = {}
	for f in faces:
		if f == null or f.local_verts.size() < 3:
			continue
		var n: int = f.local_verts.size()
		for i in range(n):
			var ek := _edge_key(f.local_verts[i], f.local_verts[(i + 1) % n])
			edge_counts[ek] = int(edge_counts.get(ek, 0)) + 1
	var open_edges := 0
	var non_manifold := 0
	for k in edge_counts:
		var c := int(edge_counts[k])
		if c == 1:
			open_edges += 1
		elif c > 2:
			non_manifold += 1
	return {
		"ok": open_edges == 0 and non_manifold == 0,
		"open": open_edges,
		"non_manifold": non_manifold,
	}


func _make_box_brush(lr: LevelRootType, pos: Vector3, sz: Vector3) -> DraftBrushType:
	var b := DraftBrushType.new()
	b.size = sz
	b.shape = DraftBrushType.BrushShape.BOX
	b.operation = CSGShape3D.OPERATION_UNION
	lr.draft_brushes_node.add_child(b)
	b.global_position = pos
	b.rebuild_preview()
	if b.brush_id == "":
		lr.brush_system.ensure_brush_id(b)
	return b


func _run() -> void:
	var rel := HFVersionType.release(true)
	var exp_disp := "%s-%s" % [rel, HFVersionType.DEV_BUILD] if HFVersionType.DEV_BUILD != "" else rel
	_check(HFVersionType.display(true) == exp_disp, "T1.1 HFVersion.display() is %s" % exp_disp)

	var lr := LevelRootType.new()
	get_root().add_child(lr)
	if lr.draft_brushes_node == null:
		lr._ready()

	# T2.1: BakedOccluder locked & hidden in editor, enabled at runtime
	var occ := OccluderInstance3D.new()
	occ.name = "BakedOccluder"
	lr.add_child(occ)
	HFBakePipelineType.configure_occluder_node(occ)
	var exp_visible := not Engine.is_editor_hint()
	_check(
		bool(occ.get_meta("_edit_lock_", false)) and occ.visible == exp_visible,
		"T2.1 configure_occluder_node sets _edit_lock_=true and visible=%s" % str(exp_visible)
	)
	occ.visible = not exp_visible
	lr._sync_baked_occluder_visibility()
	_check(
		occ.visible == exp_visible,
		"T2.2 LevelRoot._sync_baked_occluder_visibility enforces visible=%s" % str(exp_visible)
	)
	# Clear baked containers removes BakedOccluder too
	lr.bake_system.clear_baked_containers()
	await process_frame
	_check(
		lr.get_node_or_null("BakedOccluder") == null,
		"T2.3 clear_baked_containers removes BakedOccluder"
	)

	# T3.1: Solid-color StandardMaterial3D & custom ShaderMaterial swatch thumbnails
	var browser := HFMaterialBrowserType.new()
	get_root().add_child(browser)
	var std_mat := StandardMaterial3D.new()
	std_mat.resource_name = "orange_solid"
	std_mat.albedo_color = Color(1.0, 0.5, 0.1, 1.0)
	var std_tex := browser.thumbnail_of(std_mat)
	var shd := Shader.new()
	shd.code = "shader_type spatial;\nuniform vec4 albedo : source_color = vec4(0.7, 0.72, 0.75, 1.0);\nvoid fragment() { ALBEDO = albedo.rgb; }\n"
	var shd_mat := ShaderMaterial.new()
	shd_mat.shader = shd
	shd_mat.resource_name = "world_tint_gray"
	shd_mat.set_shader_parameter("albedo", Color(0.72, 0.74, 0.76, 1.0))
	var shd_tex := browser.thumbnail_of(shd_mat)
	_check(
		std_tex != null and shd_tex != null,
		"T3.1 Solid-color StandardMaterial3D and ShaderMaterial both get non-null swatch thumbnails"
	)

	# T3.2: Duplicate basename materials disambiguated with folder hint
	var m_a := StandardMaterial3D.new()
	m_a.resource_path = "res://materials/legacy/world/water_texture.tres"
	var m_b := StandardMaterial3D.new()
	m_b.resource_path = "res://materials/special/water_texture.tres"
	lr.material_manager.materials = [m_a, m_b]
	browser.set_material_manager(lr.material_manager)
	browser._view_mode = HFMaterialBrowserType.ViewMode.PALETTE
	browser.rebuild()
	var labels_seen: Array[String] = []
	for ch in browser._grid.get_children():
		var tl := ch.find_child("TileLabel", true, false) as Label
		if tl != null:
			labels_seen.append(tl.text)
	_check(
		labels_seen.size() == 2
		and labels_seen[0] != labels_seen[1]
		and labels_seen[0].contains("(")
		and labels_seen[1].contains("("),
		"T3.2 Duplicate-name materials disambiguated with folder hints: %s" % str(labels_seen)
	)
	browser.queue_free()

	# T4.1: Console Preferences (Controls) tab is LAST
	var console := HFConsolePanelType.new()
	get_root().add_child(console)
	var ctrl_node := console._tabs.get_node_or_null("Controls")
	var last_idx := console._tabs.get_tab_count() - 1
	_check(
		ctrl_node != null
		and ctrl_node.get_index() == last_idx
		and HFConsolePanelType.Tab.CONTROLS == last_idx,
		"T4.1 Console Preferences (Controls) tab is last (idx=%d, last=%d, enum=%d)"
		% [ctrl_node.get_index() if ctrl_node else -1, last_idx, HFConsolePanelType.Tab.CONTROLS]
	)
	console.queue_free()

	# T5.1: Single-vertex bevel (segs=1 flat 7-face chamfer & segs=3 rounded corner)
	var bevel_sys := HFBevelSystemType.new(lr)
	var b1 := _make_box_brush(lr, Vector3(0, 0, 0), Vector3(4, 4, 4))
	var r1 := bevel_sys.compute_beveled_vertices_faces(b1.faces, [Vector3(2, 2, 2)], 1, 0.8)
	var f1: Array = r1.get("faces", [])
	var mf1 := _check_watertight_manifold(f1)
	var cvx1 := bool(r1.get("ok", false)) and HFConvexClipType.is_convex_solid(f1, HFConvexClipType.interior_point(f1))
	_check(
		bool(r1.get("ok", false)) and cvx1 and bool(mf1["ok"]) and f1.size() == 7,
		"T5.1 Single-vertex flat chamfer (segs=1): faces=%d (exp 7) convex=%s watertight=%s (open=%d)"
		% [f1.size(), str(cvx1), str(mf1["ok"]), int(mf1["open"])]
	)

	var r3 := bevel_sys.compute_beveled_vertices_faces(b1.faces, [Vector3(2, 2, 2)], 3, 0.8)
	var f3: Array = r3.get("faces", [])
	var mf3 := _check_watertight_manifold(f3)
	var cvx3 := bool(r3.get("ok", false)) and HFConvexClipType.is_convex_solid(f3, HFConvexClipType.interior_point(f3))
	_check(
		bool(r3.get("ok", false)) and cvx3 and bool(mf3["ok"]) and f3.size() > 7,
		"T5.2 Single-vertex rounded bevel (segs=3): faces=%d (>7) convex=%s watertight=%s (open=%d)"
		% [f3.size(), str(cvx3), str(mf3["ok"]), int(mf3["open"])]
	)

	# T5.3: All-8-corner multi-vertex bevel atomically
	var b8 := _make_box_brush(lr, Vector3(8, 0, 0), Vector3(4, 4, 4))
	var corners := [
		Vector3(-2, -2, -2), Vector3(2, -2, -2), Vector3(2, 2, -2), Vector3(-2, 2, -2),
		Vector3(-2, -2, 2), Vector3(2, -2, 2), Vector3(2, 2, 2), Vector3(-2, 2, 2),
	]
	var cnt8 := lr.bevel_vertices_by_positions(str(b8.brush_id), corners, 1, 0.6)
	var mf8 := _check_watertight_manifold(b8.faces)
	var cvx8 := HFConvexClipType.is_convex_solid(b8.faces, HFConvexClipType.interior_point(b8.faces))
	_check(
		cnt8 == 8 and cvx8 and bool(mf8["ok"]) and b8.faces.size() == 14,
		"T5.3 All-8-corner vertex bevel (segs=1): count=%d faces=%d (exp 14) convex=%s watertight=%s (open=%d)"
		% [cnt8, b8.faces.size(), str(cvx8), str(mf8["ok"]), int(mf8["open"])]
	)

	lr.queue_free()
	await process_frame
	if _fails.is_empty():
		print("ALL PATCH 33 PROBES PASSED")
		quit(0)
	else:
		print("PATCH 33 PROBE FAILURES: ", _fails)
		quit(1)
