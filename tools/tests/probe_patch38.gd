@tool
extends SceneTree

const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const HFShortcutOverlayType = preload("res://addons/hammerforge/ui/hf_shortcut_overlay.gd")
const HFModeBannerType = preload("res://addons/hammerforge/ui/hf_mode_banner.gd")
const HFExtrudeToolType = preload("res://addons/hammerforge/hf_extrude_tool.gd")
const HFMaterialTagsType = preload("res://addons/hammerforge/hf_material_tags.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFLiveBakeSyncType = preload("res://addons/hammerforge/hf_live_bake_sync.gd")
const HFHiddenFacesType = preload("res://addons/hammerforge/hf_hidden_faces.gd")
const HFBevelSystemType = preload("res://addons/hammerforge/systems/hf_bevel_system.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")

var _pass := 0
var _fail := 0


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

	# 1. AME-210: Draft actual face wireframe on cut box
	var b := DraftBrushType.new()
	b.shape = DraftBrushType.BrushShape.BOX
	b.size = Vector3(2.0, 1.0, 2.0)
	var lr := LevelRootType.new()
	root.add_child(lr)
	lr.draft_brushes_node.add_child(b)
	b.rebuild_preview()
	var base_lines := b.get_editor_outline_lines()
	_check(base_lines.size() == 24, "Unmodified box outline has 12 edges (24 verts), got %d" % base_lines.size())
	var bevel_sys := HFBevelSystemType.new(lr)
	var top_va := Vector3(-1.0, 0.5, 1.0)
	var top_vb := Vector3(1.0, 0.5, 1.0)
	var beveled := bevel_sys.bevel_edges_by_positions(str(b.brush_id), [[top_va, top_vb]], 1, 0.3)
	_check(beveled == 1, "Single edge bevel applied on box")
	var cut_lines := b.get_editor_outline_lines()
	_check(cut_lines.size() > 24, "Beveled/cut BOX outline draws actual face edges (>24 verts), got %d" % cut_lines.size())

	# 2. AME-211: Right-side Shortcut HUD + Ultra-minimal Mode Banner
	var hud := HFShortcutOverlayType.new()
	root.add_child(hud)
	_check(hud.mouse_filter == Control.MOUSE_FILTER_IGNORE, "ShortcutOverlay ignores mouse")
	hud.update_context({"knife_active": true, "knife_through": true})
	_check(hud._rows_box.get_child_count() >= 5, "ShortcutOverlay populated rows for cut_through")
	hud.update_context({"knife_active": true, "knife_through": false})
	_check(hud._title_label.text.contains("Surface") or hud._title_label.text.contains("表面"), "ShortcutOverlay switched to cut_surface")
	var banner := HFModeBannerType.new()
	root.add_child(banner)
	banner.set_initial_mode("object")
	_check(not banner.visible, "ModeBanner hidden on initial mode")
	banner.flash_mode("cut_through", "Knife · Through", Color.CYAN)
	_check(banner.visible and banner.get_banner_text() == "Knife · Through", "ModeBanner flashes new mode title")
	_check(banner.mouse_filter == Control.MOUSE_FILTER_IGNORE, "ModeBanner ignores mouse")

	# 3. AME-212: Bidirectional smart extrude
	var ext_box := DraftBrushType.new()
	ext_box.shape = DraftBrushType.BrushShape.BOX
	ext_box.size = Vector3(2.0, 1.0, 2.0)
	lr.draft_brushes_node.add_child(ext_box)
	ext_box.rebuild_preview()
	var ext := HFExtrudeToolType.new(lr)
	var top_idx := -1
	for i in range(ext_box.faces.size()):
		ext_box.faces[i].ensure_geometry()
		if ext_box.faces[i].normal.dot(Vector3.UP) > 0.9:
			top_idx = i
			break
	_check(top_idx >= 0, "Found top face for extrude")
	if top_idx >= 0:
		_check(ext.begin_on_face(ext_box, top_idx, HFExtrudeToolType.Direction.UP), "Begin extrude succeeded")
		ext.set_height(0.03)
		_check(is_equal_approx(ext.get_height(), 0.0), "Extrude +0.03 snapped to 0 deadzone")
		ext.set_height(-0.04)
		_check(is_equal_approx(ext.get_height(), 0.0), "Extrude -0.04 snapped to 0 deadzone")
		ext.set_height(0.5)
		var out_info := ext.end_extrude_info()
		_check(int(out_info.get("operation", -1)) == CSGShape3D.OPERATION_UNION, "Positive extrude produces UNION")
		ext.begin_on_face(ext_box, top_idx, HFExtrudeToolType.Direction.UP)
		ext.set_height(-0.4)
		var in_info := ext.end_extrude_info()
		_check(int(in_info.get("operation", -1)) == CSGShape3D.OPERATION_SUBTRACTION and bool(in_info.get("destructive_recess", false)), "Negative extrude produces destructive recess info")
		ext.begin_on_face(ext_box, top_idx, HFExtrudeToolType.Direction.UP)
		ext.set_height(-1.2)
		var thr_info := ext.end_extrude_info()
		_check(int(thr_info.get("operation", -1)) == CSGShape3D.OPERATION_SUBTRACTION and bool(thr_info.get("destructive_recess", false)), "Through-wall negative extrude produces destructive recess info")

	# 4. AME-213: HFMaterialTags + HFMaterialBrowser layout
	var old_tp := HFMaterialTagsType.tags_path
	HFMaterialTagsType.tags_path = "user://_probe_p38_tags.json"
	if FileAccess.file_exists(HFMaterialTagsType.tags_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(HFMaterialTagsType.tags_path))
	var tags := HFMaterialTagsType.load_tags()
	var std_mat := StandardMaterial3D.new()
	std_mat.resource_path = "res://materials/brick_wall.tres"
	var shd_mat := ShaderMaterial.new()
	shd_mat.resource_path = "res://materials/water_shd.tres"
	var tool_mat := StandardMaterial3D.new()
	tool_mat.resource_path = "res://materials/clip.tres"
	var blend_mat := HFBlendMaterialHelperType.create_blend_material()
	_check(HFMaterialTagsType.classify_builtin(std_mat.resource_path, std_mat) == "standard", "Classify standard")
	_check(HFMaterialTagsType.classify_builtin(shd_mat.resource_path, shd_mat) == "shd", "Classify shd")
	_check(HFMaterialTagsType.classify_builtin(tool_mat.resource_path, tool_mat) == "tool", "Classify tool")
	_check(HFMaterialTagsType.classify_builtin("res://materials/blend_01.tres", blend_mat) == "blend", "Classify blend")
	_check(tags.passes_filter(std_mat.resource_path, std_mat), "Standard visible by default")
	_check(tags.passes_filter("res://materials/blend_01.tres", blend_mat), "Blend visible by default")
	_check(not tags.passes_filter(shd_mat.resource_path, shd_mat), "SHD hidden by default")
	var t_arch := tags.create_tag("Arch")
	var t_old := tags.create_tag("Old")
	tags.set_tag_on_paths([std_mat.resource_path], str(t_arch["id"]), true)
	tags.set_custom_visible(str(t_arch["id"]), false)
	_check(not tags.passes_filter(std_mat.resource_path, std_mat), "Unchecking custom tag hides tagged material")
	tags.toggle_solo_custom(str(t_arch["id"]))
	_check(tags.passes_filter(std_mat.resource_path, std_mat), "Solo custom tag shows tagged material")
	_check(not tags.passes_filter(tool_mat.resource_path, tool_mat), "Solo custom tag hides untagged material")
	tags.toggle_solo_custom(str(t_arch["id"]))
	_check(not tags.passes_filter(std_mat.resource_path, std_mat), "Second solo click restores previous filter")
	tags.set_all_visible()
	_check(tags.passes_filter(shd_mat.resource_path, shd_mat), "Select All shows SHD too")
	tags.rename_path(std_mat.resource_path, "res://materials/brick_v2.tres")
	_check(tags.get_tags_for("res://materials/brick_v2.tres").has(str(t_arch["id"])), "rename_path preserves tags")
	if FileAccess.file_exists(HFMaterialTagsType.tags_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(HFMaterialTagsType.tags_path))
	HFMaterialTagsType.tags_path = old_tp

	var mb := HFMaterialBrowserType.new()
	root.add_child(mb)
	var foot := HBoxContainer.new()
	root.add_child(foot)
	mb.attach_footer_controls(foot)
	_check(mb._type_filter_btn.get_parent() == foot, "TypeFilterBtn attached to footer bar")
	_check(mb._new_blend_btn.get_parent() != foot, "NewBlendBtn moved OUT of footer bar")
	_check(mb.hidden_swatch.get_parent() != foot, "NoDraw moved OUT of footer bar")

	# 5. AME-214: HFLiveBakeSync structural-only hide/isolate
	var lr2 := LevelRootType.new()
	root.add_child(lr2)
	var sb := DraftBrushType.new()
	sb.brush_id = "struct_1"
	sb.shape = DraftBrushType.BrushShape.BOX
	sb.size = Vector3(2, 2, 2)
	lr2.draft_brushes_node.add_child(sb)
	var clip_b := DraftBrushType.new()
	clip_b.brush_id = "clip_1"
	clip_b.set_meta("brush_entity_class", "func_clip")
	lr2.draft_brushes_node.add_child(clip_b)
	var baked_c := Node3D.new()
	baked_c.name = "BakedGeometry"
	baked_c.set_meta("_hammerforge_baked_brush_ids", PackedStringArray(["struct_1"]))
	lr2.add_child(baked_c)
	lr2.baked_container = baked_c
	var dummy_light := OmniLight3D.new()
	lr2.add_child(dummy_light)
	lr2.visgroup_system.hide_from_view([dummy_light])
	_check(not HFLiveBakeSyncType.has_visibility_override(lr2), "Hiding OmniLight3D does NOT override Baked view")
	lr2.visgroup_system.show_hidden()
	lr2.visgroup_system.hide_from_view([clip_b])
	_check(not HFLiveBakeSyncType.has_visibility_override(lr2), "Hiding func_clip volume does NOT override Baked view")
	lr2.visgroup_system.show_hidden()
	lr2.visgroup_system.hide_from_view([sb])
	_check(HFLiveBakeSyncType.has_visibility_override(lr2), "Hiding baked structural brush DOES override Baked view")
	_check(HFLiveBakeSyncType.override_reason(lr2) == "hide", "override_reason == hide")

	# 6. AME-215: Narrow HFHiddenFaces.is_hidden_material()
	var skip_mat := StandardMaterial3D.new()
	skip_mat.resource_name = "skip"
	skip_mat.resource_path = "res://materials/legacy/world/skip.tres"
	_check(not HFHiddenFacesType.is_hidden_material(skip_mat), "Ordinary skip.tres NOT silently stripped")
	_check(HFHiddenFacesType.is_hidden_material(HFHiddenFacesType.make_material()), "Explicit HIDDEN_META material IS hidden")
	_check(HFHiddenFacesType.is_map_name("skip"), ".map import is_map_name('skip') still true")

	# 7. AME-216: Bevel adaptive selection-aware max radius
	var bv_box := DraftBrushType.new()
	bv_box.shape = DraftBrushType.BrushShape.BOX
	bv_box.size = Vector3(2.0, 1.0, 2.0)
	lr2.draft_brushes_node.add_child(bv_box)
	bv_box.rebuild_preview()
	var e_front := [Vector3(-1.0, 0.5, 1.0), Vector3(1.0, 0.5, 1.0)]
	var e_front_bottom := [Vector3(-1.0, -0.5, 1.0), Vector3(1.0, -0.5, 1.0)]
	var bsys := HFBevelSystemType.new(lr2)
	var adj_f: Array = bsys._find_faces_sharing_edge(bv_box.faces, e_front[0], e_front[1])
	_check(adj_f.size() == 2, "Found 2 faces sharing front top edge")
	if adj_f.size() == 2:
		var f0 = bv_box.faces[adj_f[0]]
		var f1 = bv_box.faces[adj_f[1]]
		var c := HFConvexClip.interior_point(bv_box.faces)
		var e0: Vector3 = e_front[0]
		var e1: Vector3 = e_front[1]
		var ed: Vector3 = (e1 - e0).normalized()
		var p0: Vector3 = f0.normal.cross(ed).normalized()
		var p1: Vector3 = ed.cross(f1.normal).normalized()
		if p0.dot(c - e0) < 0.0: p0 = -p0
		if p1.dot(c - e0) < 0.0: p1 = -p1
		var cap_single := bsys.compute_edge_max_radius_in_selection(bv_box.faces, [e_front], 0, f0, f1, e0, e1, p0, p1)
		var cap_pair := bsys.compute_edge_max_radius_in_selection(bv_box.faces, [e_front, e_front_bottom], 0, f0, f1, e0, e1, p0, p1)
		_check(cap_single > 0.90, "Single edge max radius relaxed to ~0.95 (got %.3f)" % cap_single)
		_check(cap_pair > 0.45 and cap_pair <= 0.50, "Opposing 2-edge on short face clamped to ~0.48 (got %.3f)" % cap_pair)
	var v0 := Vector3(-1.0, 0.5, 1.0)
	var v_bottom := Vector3(-1.0, -0.5, 1.0)
	var vcap_single := bsys.compute_vertex_max_radius_in_selection(bv_box.faces, [v0], v0)
	var vcap_pair := bsys.compute_vertex_max_radius_in_selection(bv_box.faces, [v0, v_bottom], v0)
	_check(vcap_single > 0.90, "Single vertex max radius relaxed to ~0.95 (got %.3f)" % vcap_single)
	_check(vcap_pair > 0.45 and vcap_pair <= 0.50, "Adjacent 2-vertex on short edge clamped to ~0.48 (got %.3f)" % vcap_pair)

	print("PATCH38_PROBE: %d passed, %d failed" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)
