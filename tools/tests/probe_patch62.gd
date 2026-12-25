@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFBlendRecipeDrawerType = preload("res://addons/hammerforge/ui/hf_blend_recipe_drawer.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFBlendPaintToolType = preload("res://addons/hammerforge/systems/hf_blend_paint_tool.gd")
const HFSplitWorkspaceType = preload("res://addons/hammerforge/ui/hf_split_workspace.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("PASS: " + label)
	else:
		_failed += 1
		printerr("FAIL: " + label)
		print("FAIL: " + label)


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var s := f.get_as_text()
	f.close()
	return s


func _face_has_weights(face) -> bool:
	if face == null or face.displacement == null:
		return false
	return face.displacement.has_blend_weights()


const MaterialManagerType = preload("res://addons/hammerforge/material_manager.gd")


func _make_box_brush(name_str: String, size: Vector3, pos: Vector3, mat_idx: int) -> Node3D:
	var b: Node3D = DraftBrushType.new()
	b.name = name_str
	b.shape = DraftBrushType.BrushShape.BOX
	b.operation = CSGShape3D.OPERATION_UNION
	b.size = size
	b.global_position = pos
	var hx := size.x * 0.5
	var hy := size.y * 0.5
	var hz := size.z * 0.5
	var quads := [
		[Vector3(-hx, hy, -hz), Vector3(hx, hy, -hz), Vector3(hx, hy, hz), Vector3(-hx, hy, hz)],      # +Y top
		[Vector3(-hx, -hy, hz), Vector3(hx, -hy, hz), Vector3(hx, -hy, -hz), Vector3(-hx, -hy, -hz)],  # -Y bottom
		[Vector3(-hx, hy, hz), Vector3(hx, hy, hz), Vector3(hx, -hy, hz), Vector3(-hx, -hy, hz)],      # +Z front
		[Vector3(hx, hy, -hz), Vector3(-hx, hy, -hz), Vector3(-hx, -hy, -hz), Vector3(hx, -hy, -hz)],  # -Z back
		[Vector3(hx, hy, hz), Vector3(hx, hy, -hz), Vector3(hx, -hy, -hz), Vector3(hx, -hy, hz)],      # +X right
		[Vector3(-hx, hy, -hz), Vector3(-hx, hy, hz), Vector3(-hx, -hy, hz), Vector3(-hx, -hy, -hz)],  # -X left
	]
	var face_arr: Array[FaceData] = []
	for q in quads:
		var f := FaceDataType.new()
		f.local_verts = PackedVector3Array(q)
		f.ensure_geometry()
		f.material_idx = mat_idx
		face_arr.append(f)
	b.faces = face_arr
	return b


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_check(HFVersionType.DEV_BUILD == "p62", "HFVersion.DEV_BUILD == p62")

	# ------------------------------------------------------------------
	# 1. AME-269: HFBlendRecipeDrawer.get_blend_material() avoids CanvasItem shadowing
	# ------------------------------------------------------------------
	var draft := HFBlendMaterialHelperType.create_blend_material("", [], true)
	var drawer := HFBlendRecipeDrawerType.new()
	get_root().add_child(drawer)
	drawer.set_blend_material(draft)
	var base_ref: Control = drawer
	_check(base_ref.call("get_blend_material") == draft, "AME-269: get_blend_material() returns actual ShaderMaterial via base Control ref")
	drawer.queue_free()

	var browser := HFMaterialBrowserType.new()
	get_root().add_child(browser)
	await process_frame
	var closed_holder := {"mat": null}
	browser.blend_drawer_closed.connect(func(pm: Material): closed_holder["mat"] = pm)
	browser.show_blend_drawer_for(draft)
	browser.hide_blend_drawer()
	_check(closed_holder["mat"] == draft, "AME-269: hide_blend_drawer() emits blend_drawer_closed with non-null draft material")
	browser.queue_free()

	var mb_src := _read_text("res://addons/hammerforge/ui/hf_material_browser.gd")
	var pl_src := _read_text("res://addons/hammerforge/plugin.gd")
	_check(not mb_src.contains("_blend_drawer.get_material()"), "AME-269: hf_material_browser.gd has no _blend_drawer.get_material()")
	_check(not pl_src.contains("_blend_drawer.get_material()"), "AME-269: plugin.gd has no _blend_drawer.get_material()")

	# ------------------------------------------------------------------
	# 2. AME-271: HFSplitWorkspace narrow guard, no fake fractal, honest drag hint
	# ------------------------------------------------------------------
	var main_ws := HFSplitWorkspaceType.new()
	main_ws.workspace_id = "main"
	main_ws.size = Vector2(360, 720)
	get_root().add_child(main_ws)
	var m1 := Control.new()
	var m2 := Control.new()
	main_ws.register_module("objects", "Objects", m1)
	main_ws.register_module("uv", "UV", m2)
	main_ws._pane_a.size = Vector2(360, 700)
	main_ws._pane_a.header_bg.size = Vector2(360, 30)
	_check(not main_ws._allows_horizontal_split(), "AME-271: narrow main dock (360px) disallows horizontal split")
	_check(main_ws._pane_a._zone_for_pos(Vector2(20, 350)) == "merge", "AME-271: narrow main dock left edge returns merge")
	_check(main_ws._pane_a._zone_for_pos(Vector2(340, 350)) == "merge", "AME-271: narrow main dock right edge returns merge")
	_check(main_ws._pane_a._zone_for_pos(Vector2(180, 120)) == "top", "AME-271: narrow main dock top area still allows top split")
	_check(main_ws._pane_a._zone_for_pos(Vector2(180, 620)) == "bottom", "AME-271: narrow main dock bottom area still allows bottom split")
	var entered_h := false
	for _i in range(5):
		main_ws.cycle_split_mode()
		if main_ws._split_mode == HFSplitWorkspaceType.SplitMode.HORIZONTAL:
			entered_h = true
	_check(not entered_h, "AME-271: cycle_split_mode never enters HORIZONTAL on narrow main dock")

	# Already-split main workspace returns merge on ALL edges (no fake fractal)
	main_ws.size = Vector2(720, 720)
	_check(main_ws._allows_horizontal_split(), "AME-271: wide main dock (720px) allows horizontal split when unsplit")
	main_ws.apply_state({
		"split_mode": HFSplitWorkspaceType.SplitMode.VERTICAL,
		"pane_a": ["objects"],
		"pane_b": ["uv"],
		"active_a": "objects",
		"active_b": "uv",
	})
	_check(main_ws.is_split_active(), "AME-271: main_ws.is_split_active() == true when split")
	main_ws._pane_a.size = Vector2(700, 350)
	main_ws._pane_b.size = Vector2(700, 350)
	_check(main_ws._pane_a._zone_for_pos(Vector2(20, 175)) == "merge", "AME-271: split main pane_a left edge returns merge")
	_check(main_ws._pane_a._zone_for_pos(Vector2(350, 330)) == "merge", "AME-271: split main pane_a bottom edge returns merge")
	_check(main_ws._pane_b._zone_for_pos(Vector2(680, 175)) == "merge", "AME-271: split main pane_b right edge returns merge")

	# Already-split bottom workspace returns merge on ALL edges (no fake fractal)
	var bot_ws := HFSplitWorkspaceType.new()
	bot_ws.workspace_id = "bottom"
	bot_ws.size = Vector2(960, 240)
	get_root().add_child(bot_ws)
	bot_ws.register_module("console", "Console", Control.new())
	bot_ws.register_module("materials", "Materials", Control.new())
	bot_ws.apply_state({
		"split_mode": HFSplitWorkspaceType.SplitMode.HORIZONTAL,
		"pane_a": ["console"],
		"pane_b": ["materials"],
		"active_a": "console",
		"active_b": "materials",
	})
	bot_ws._pane_a.size = Vector2(460, 220)
	_check(bot_ws._pane_a._zone_for_pos(Vector2(20, 110)) == "merge", "AME-271: split bottom pane_a left edge returns merge")
	_check(bot_ws._pane_a._zone_for_pos(Vector2(440, 110)) == "merge", "AME-271: split bottom pane_a right edge returns merge")

	# Drag preview hint driven by _active_hover_pane
	var badge := HFSplitWorkspaceType.build_drag_preview(null, "objects", "Objects", "main")
	get_root().add_child(badge)
	HFSplitWorkspaceType._set_active_hover_pane(main_ws._pane_b)
	badge.call("_update_hint")
	_check(not badge.get("_hint_label").visible, "AME-271: hovering main pane_b while dragging from main hides bottom-dock hint")
	HFSplitWorkspaceType._set_active_hover_pane(bot_ws._pane_a)
	badge.call("_update_hint")
	_check(badge.get("_hint_label").visible, "AME-271: hovering bottom pane_a while dragging from main shows dock hint")
	HFSplitWorkspaceType.clear_all_hover_overlays()
	badge.queue_free()
	main_ws.queue_free()
	bot_ws.queue_free()

	# ------------------------------------------------------------------
	# 3. AME-266: 90° corner painting, backface camera guard, cross-brush seam
	# ------------------------------------------------------------------
	var lr: Node3D = LevelRootType.new()
	get_root().add_child(lr)
	lr._ensure_runtime_systems()
	if lr.material_manager == null:
		lr.material_manager = MaterialManagerType.new()
	var bmat := HFBlendMaterialHelperType.create_blend_material("", [], true)
	var ord_mat := StandardMaterial3D.new()
	var bmat_idx: int = lr.material_manager.materials.size()
	lr.material_manager.materials.append(bmat)
	var ord_idx: int = lr.material_manager.materials.size()
	lr.material_manager.materials.append(ord_mat)

	var db := lr.find_child("DraftBrushes", true, false)
	if db == null:
		db = lr.get("draft_brushes_node")
	var brush_a := _make_box_brush("BrushA", Vector3(2.0, 2.0, 2.0), Vector3(0.0, 1.0, 0.0), bmat_idx)
	var brush_b := _make_box_brush("BrushB", Vector3(2.0, 2.0, 2.0), Vector3(2.0, 1.0, 0.0), bmat_idx)
	var brush_ord := _make_box_brush("BrushOrd", Vector3(2.0, 2.0, 2.0), Vector3(-2.0, 1.0, 0.0), ord_idx)
	db.add_child(brush_a)
	db.add_child(brush_b)
	db.add_child(brush_ord)
	brush_a.global_position = Vector3(0.0, 1.0, 0.0)
	brush_b.global_position = Vector3(2.0, 1.0, 0.0)
	brush_ord.global_position = Vector3(-2.0, 1.0, 0.0)
	brush_a.rebuild_preview()
	brush_b.rebuild_preview()
	brush_ord.rebuild_preview()
	await process_frame

	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 3.5, 4.0)
	cam.look_at(Vector3(0.0, 1.5, 0.0), Vector3.UP)
	get_root().add_child(cam)
	await process_frame

	# 3a. Backface camera guard
	_check(HFBlendPaintToolType._is_face_front_facing(Vector3(0, 0, 1), Vector3(0, 1, 1), cam), "AME-266: front-facing +Z face passes camera guard")
	_check(not HFBlendPaintToolType._is_face_front_facing(Vector3(0, 0, -1), Vector3(0, 1, -1), cam), "AME-266: backface -Z face rejected by camera guard")

	# 3b. 90° orthogonal corner continuity (top + front painted, bottom + back untouched)
	var top_idx := -1
	var front_idx := -1
	var bottom_idx := -1
	var back_idx := -1
	for fi in range(brush_a.faces.size()):
		var n: Vector3 = brush_a.faces[fi].normal
		if n.y > 0.9: top_idx = fi
		elif n.z > 0.9: front_idx = fi
		elif n.y < -0.9: bottom_idx = fi
		elif n.z < -0.9: back_idx = fi

	var tool := HFBlendPaintToolType.new()
	tool.set_active_blend_material(bmat)
	tool.set_channel(1)
	tool.set_radius(1.2)
	tool.set_strength(0.8)
	var corner_hit := Vector3(0.9, 2.0, 0.9)  # near top/front edge AND near BrushB seam (x=1.0)
	var ok := tool.paint_at_world(brush_a, top_idx, corner_hit, false, lr, null, cam)
	_check(ok, "AME-266: paint_at_world near 90° corner + seam returns true")
	_check(_face_has_weights(brush_a.faces[top_idx]), "AME-266: primary top face painted")
	_check(_face_has_weights(brush_a.faces[front_idx]), "AME-266: orthogonal 90° front face painted")
	_check(not _face_has_weights(brush_a.faces[bottom_idx]), "AME-266: opposite bottom face stays untouched")
	_check(not _face_has_weights(brush_a.faces[back_idx]), "AME-266: backface stays untouched")

	# 3c. Cross-brush seam painted sibling BrushB, ordinary BrushOrd stayed untouched
	var b_painted := false
	for sf in brush_b.faces:
		if _face_has_weights(sf):
			b_painted = true
			break
	var ord_painted := false
	for of in brush_ord.faces:
		if _face_has_weights(of) or of.material_idx != ord_idx:
			ord_painted = true
			break
	_check(b_painted, "AME-266: touching sibling blend BrushB painted across seam")
	_check(not ord_painted, "AME-266: touching non-blend BrushOrd left untouched")

	# 3d. Stroke interpolation fields exist in HFBlendPaintTool
	var tool_src := _read_text("res://addons/hammerforge/systems/hf_blend_paint_tool.gd")
	_check(tool_src.contains("_last_stroke_pos.lerp(hit_pos"), "AME-266: continue_stroke interpolates dabs along drag segment")

	cam.queue_free()
	lr.queue_free()
	print("SUMMARY: passed=%d failed=%d" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
