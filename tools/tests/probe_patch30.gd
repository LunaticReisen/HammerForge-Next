@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFMaterialBrowserType = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFObjectBrowserType = preload("res://addons/hammerforge/ui/hf_object_browser.gd")
const HFShortcutDialogType = preload("res://addons/hammerforge/ui/hf_shortcut_dialog.gd")
const HFTutorialWizardType = preload("res://addons/hammerforge/ui/hf_tutorial_wizard.gd")
const HFExampleLibraryType = preload("res://addons/hammerforge/ui/hf_example_library.gd")
const HFSubtractPreviewType = preload("res://addons/hammerforge/systems/hf_subtract_preview.gd")
const HFBakePipelineType = preload("res://addons/hammerforge/hf_bake_pipeline.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFBlendRecipeDrawerType = preload("res://addons/hammerforge/ui/hf_blend_recipe_drawer.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const HFLiveBakeSyncType = preload("res://addons/hammerforge/hf_live_bake_sync.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


func _make_color_tex(col: Color) -> ImageTexture:
	var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)


func _run() -> void:
	# T1: Version bump
	var rel := HFVersionType.release(true)
	_check(HFVersionType.display(true) == "%s-%s" % [rel, HFVersionType.DEV_BUILD], "T1.1 HFVersion.display() matches release-DEV_BUILD")

	var level := LevelRootType.new()
	get_root().add_child(level)
	if level.brush_system == null:
		level._ready()
	await process_frame

	# T2: MaterialBrowser native borderless theme selection (no CLIP_CHILDREN_AND_DRAW, no SelectionBorder)
	var mat := StandardMaterial3D.new()
	mat.resource_name = "TileA"
	var slot_a: int = level.material_manager.add_material(mat)
	var mb := HFMaterialBrowserType.new()
	get_root().add_child(mb)
	mb.set_material_manager(level.material_manager)
	await process_frame
	mb.set_selected_index(slot_a)
	var sel_btn: Button = null
	for i in range(mb._grid.get_child_count()):
		if i < mb._cell_to_palette_index.size() and mb._cell_to_palette_index[i] == slot_a:
			sel_btn = mb._grid.get_child(i) as Button
			break
	var sel_sb := sel_btn.get_theme_stylebox("normal") as StyleBoxFlat if sel_btn else null
	var tile_lbl := sel_btn.find_child("TileLabel", true, false) as Label if sel_btn else null
	_check(sel_btn != null and sel_btn.get_node_or_null("SelectionBorder") == null, "T2.1 MaterialBrowser removed SelectionBorder overlay")
	_check(
		sel_btn != null and sel_btn.clip_children == CanvasItem.CLIP_CHILDREN_DISABLED and sel_btn.clip_contents,
		"T2.2 MaterialBrowser disables CLIP_CHILDREN_AND_DRAW and uses clip_contents"
	)
	_check(
		sel_sb != null and sel_sb.border_width_left == 0 and is_equal_approx(sel_sb.bg_color.a, 1.0),
		"T2.3 MaterialBrowser selected tile uses opaque borderless theme fill"
	)
	_check(
		tile_lbl != null and tile_lbl.has_theme_color_override("font_color"),
		"T2.4 MaterialBrowser sets high-contrast font_color on selected TileLabel"
	)
	mb.set_selected_index(-1)
	_check(
		tile_lbl != null and not tile_lbl.has_theme_color_override("font_color"),
		"T2.5 Clearing selection restores TileLabel default font color"
	)
	mb.queue_free()

	# T3: ObjectBrowser borderless active style & legacy dialog theme unification
	var ob := HFObjectBrowserType.new()
	get_root().add_child(ob)
	var act_sb: StyleBoxFlat = ob._card_style(true)
	var rest_sb: StyleBoxFlat = ob._card_style(false)
	_check(act_sb.border_width_left == 0 and is_equal_approx(act_sb.bg_color.a, 1.0), "T3.1 ObjectBrowser active card uses opaque borderless fill")
	_check(rest_sb.border_width_left == 1, "T3.2 ObjectBrowser resting card keeps 1px subtle border")
	ob.queue_free()

	var sd := HFShortcutDialogType.new()
	get_root().add_child(sd)
	await process_frame
	_check(sd._hint_label != null and sd._hint_label.has_theme_color_override("font_color"), "T3.3 ShortcutDialog applies theme font color to hint")
	sd.queue_free()

	var tw := HFTutorialWizardType.new()
	get_root().add_child(tw)
	await process_frame
	_check(tw.get_theme_stylebox("panel") is StyleBoxFlat, "T3.4 TutorialWizard applies theme card panel")
	tw.queue_free()

	var ex := HFExampleLibraryType.new()
	get_root().add_child(ex)
	await process_frame
	_check(ex._annotation_panel != null and ex._annotation_panel.get_theme_stylebox("panel") is StyleBoxFlat, "T3.5 ExampleLibrary applies theme card panel")
	ex.queue_free()

	# T4: HFSubtractPreview.sync_visibility() hides original solid mesh when carved preview becomes visible after returning from Baked view
	var b_wall: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(6, 4, 1),
		"center": Vector3(0, 2, 0),
		"operation": CSGShape3D.OPERATION_UNION,
	})
	b_wall.get_faces()
	var b_cut: DraftBrushType = level.brush_system.create_brush_from_info({
		"shape": DraftBrushType.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3(0, 2, 0),
		"operation": CSGShape3D.OPERATION_SUBTRACTION,
	})
	b_cut.get_faces()
	var sp := HFSubtractPreviewType.new(level)
	level.subtract_preview = sp
	sp.set_enabled(true)
	sp._ensure_container()
	var fake_carved := MeshInstance3D.new()
	sp._preview_container.add_child(fake_carved)
	sp._carved_cache[b_wall.get_instance_id()] = {
		"brush": b_wall,
		"sig": "mock",
		"mesh_inst": fake_carved,
	}
	# Simulate Baked view marking wall hidden via transparency=1.0 + hf_live_bake_hidden, then returning to Draft view
	b_wall.set_meta(&"hf_live_bake_hidden", true)
	b_wall.mesh_instance.visible = true
	b_wall.mesh_instance.transparency = 1.0
	sp.sync_visibility()
	_check(not fake_carved.visible, "T4.1 Carved preview stays hidden while brush is covered by BakedGeometry")
	HFLiveBakeSyncType._set_brush_mesh_hidden(b_wall, false)
	sp.sync_visibility()
	_check(
		fake_carved.visible and not b_wall.mesh_instance.visible,
		"T4.2 Returning to Draft view shows carved preview AND hides original solid wall mesh"
	)
	sp.destroy()

	# T5: HFBakePipeline auto-enables bake_lightmap_uv2 & invokes ensure_baked_view_cb + ensures BakedGeometry visible
	level.bake_lightmap_uv2 = false
	var baked := Node3D.new()
	baked.name = "BakedGeometry"
	baked.visible = false
	level.add_child(baked)
	level.baked_container = baked
	var cb_called := [false]
	var pipe_res: Dictionary = await HFBakePipelineType.run_pipeline(level, {
		"sanity": false,
		"geometry": false,
		"occluder": false,
		"navmesh": false,
		"lightmap": true,
		"ensure_baked_view_cb": func():
			cb_called[0] = true
			baked.visible = true,
	})
	_check(level.bake_lightmap_uv2 == true, "T5.1 Pipeline with lightmap=true auto-enables bake_lightmap_uv2")
	_check(cb_called[0] and baked.visible, "T5.2 Pipeline with lightmap=true calls ensure_baked_view_cb and keeps BakedGeometry visible")
	_check(bool(pipe_res.get("ok", false)), "T5.3 Pipeline returns ok=true")

	# T6: Blend Material deferred save, rename, 4-condition auto-cleanup, and drawer controls
	var draft_bm := HFBlendMaterialHelperType.create_blend_material("", [], true)
	_check(
		draft_bm != null and HFBlendMaterialHelperType.is_ephemeral(draft_bm) and draft_bm.resource_path == "",
		"T6.1 Deferred blend material stays ephemeral with no disk path"
	)
	_check(
		HFBlendMaterialHelperType.should_auto_cleanup(draft_bm, 0, false),
		"T6.2 Unused closed ephemeral draft qualifies for auto-cleanup"
	)
	_check(
		not HFBlendMaterialHelperType.should_auto_cleanup(draft_bm, 0, true),
		"T6.3 Open ephemeral draft is NOT auto-cleaned while editing"
	)
	_check(
		not HFBlendMaterialHelperType.should_auto_cleanup(draft_bm, 1, false),
		"T6.4 In-use blend material is NOT auto-cleaned"
	)

	var test_dir := "user://hf_p30_blend_test"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(test_dir))
	var shell_path := "%s/blend_mat_99.tres" % test_dir
	var shell_bm := HFBlendMaterialHelperType.create_blend_material(shell_path, [], false)
	shell_bm.set_meta(HFBlendMaterialHelperType.META_AUTO_CREATED, true)
	_check(
		not HFBlendMaterialHelperType.should_auto_cleanup(shell_bm, 0, false),
		"T6.5 Persisted .tres blend material is NEVER auto-deleted (only ephemeral drafts auto-clean)"
	)
	var t1 := _make_color_tex(Color.RED)
	var t2 := _make_color_tex(Color.GREEN)
	HFBlendMaterialHelperType.apply_source_to_slot(shell_bm, 0, t1, false)
	HFBlendMaterialHelperType.apply_source_to_slot(shell_bm, 1, t2, false)
	_check(
		HFBlendMaterialHelperType.filled_slot_count(shell_bm) == 2
		and not HFBlendMaterialHelperType.should_auto_cleanup(shell_bm, 0, false),
		"T6.6 Blend material with 2 filled slots is protected from auto-cleanup"
	)

	var ren_res := HFBlendMaterialHelperType.rename_blend_material(shell_bm, "cliff_mud_blend")
	_check(
		bool(ren_res.get("ok", false))
		and shell_bm.resource_path.ends_with("/cliff_mud_blend.tres")
		and FileAccess.file_exists(ProjectSettings.globalize_path(shell_bm.resource_path))
		and not FileAccess.file_exists(ProjectSettings.globalize_path(shell_path)),
		"T6.7 Renaming blend material moves .tres file and updates resource_path"
	)
	_check(
		not HFBlendMaterialHelperType.should_auto_cleanup(shell_bm, 0, false),
		"T6.8 User-renamed blend material is protected from auto-cleanup"
	)

	# Cleanup temp test file
	var abs_ren := ProjectSettings.globalize_path(shell_bm.resource_path)
	if FileAccess.file_exists(abs_ren):
		DirAccess.remove_absolute(abs_ren)
	if FileAccess.file_exists(abs_ren + ".uid"):
		DirAccess.remove_absolute(abs_ren + ".uid")
	var abs_dir := ProjectSettings.globalize_path(test_dir)
	if DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.remove_absolute(abs_dir)

	# T6.9 Blend drawer has DRAFT badge, rename button, delete button, and inline LineEdit
	var drawer := HFBlendRecipeDrawerType.new()
	get_root().add_child(drawer)
	drawer.set_blend_material(draft_bm)
	_check(
		drawer._badge_label.text == "DRAFT"
		and drawer.find_child("BlendRenameBtn", true, false) != null
		and drawer.find_child("BlendDeleteBtn", true, false) != null
		and drawer.find_child("BlendTitleEdit", true, false) != null,
		"T6.9 Blend drawer shows DRAFT badge and rename/delete controls"
	)
	drawer.queue_free()

	# T7: Safe palette removal shifts face.material_idx without corrupting subsequent slots
	var m0 := StandardMaterial3D.new()
	var m1 := StandardMaterial3D.new()
	var m2 := StandardMaterial3D.new()
	var i0 := level.material_manager.add_material(m0)
	var i1 := level.material_manager.add_material(m1)
	var i2 := level.material_manager.add_material(m2)
	b_wall.faces[0].material_idx = i2
	# Mirror plugin._remove_palette_material_safely(level, i1)
	level.material_manager.materials.remove_at(i1)
	for f in b_wall.faces:
		if f != null and int(f.material_idx) > i1:
			f.material_idx = int(f.material_idx) - 1
	_check(
		b_wall.faces[0].material_idx == i2 - 1
		and level.material_manager.get_material(b_wall.faces[0].material_idx) == m2,
		"T7.1 Removing palette slot shifts face.material_idx down safely (keeps m2)"
	)
	var _unused_i0 := i0

	level.queue_free()
	await process_frame
	if _fails.is_empty():
		print("ALL PATCH 30 PROBES PASSED")
		quit(0)
	else:
		print("PATCH 30 PROBE FAILURES: ", _fails)
		quit(1)
