extends SceneTree
## Probe: Patch 21 / AME-167 (Source 2-style 4-layer Blend Material & 3D Blend Paint)

const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFBlendPaintToolType = preload("res://addons/hammerforge/systems/hf_blend_paint_tool.gd")
const HFDisplacementSystemType = preload("res://addons/hammerforge/systems/hf_displacement_system.gd")
const HFBuildLeftRailType = preload("res://addons/hammerforge/ui/hf_build_left_rail.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFSubtractPreviewType = preload("res://addons/hammerforge/systems/hf_subtract_preview.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")

var _failed := 0


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("ok   ", label)
	else:
		_failed += 1
		print("FAIL ", label, "  ", detail)


class _DummyRoot extends Node3D:
	var brushes: Array = []
	var face_direction_view := false
	func find_brush_by_id(id: String) -> Node3D:
		for b in brushes:
			if b != null and str(b.brush_id) == id:
				return b
		return null
	func _iter_managed_brush_nodes() -> Array:
		return brushes
	func tag_brush_dirty(_b) -> void:
		pass


func _make_test_texture(col: Color) -> ImageTexture:
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(col)
	return ImageTexture.create_from_image(img)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# T1: 4-layer vertex-color shader loads cleanly with all required uniforms.
	var shader_path := HFBlendMaterialHelperType.SHADER_PATH
	var shader_src := FileAccess.get_file_as_string(shader_path)
	var shader := load(shader_path) as Shader
	var t1_ok := (
		shader != null
		and shader_src.contains("uniform sampler2D albedo_base")
		and shader_src.contains("uniform sampler2D albedo_r")
		and shader_src.contains("uniform sampler2D albedo_g")
		and shader_src.contains("uniform sampler2D albedo_b")
		and shader_src.contains("uniform float height_contrast")
		and shader_src.contains("uniform float debug_weight_preview")
		and shader_src.contains("COLOR.r")
	)
	_check("T1_blend_shader_loads_and_declares_4_layers", t1_ok)

	# T2: HFBlendMaterialHelper populates slots from StandardMaterial3D & toggles preview without saving.
	var bmat := ShaderMaterial.new()
	bmat.shader = shader
	bmat.set_meta(HFBlendMaterialHelperType.META_SLOT_PATHS, ["", "", "", ""])
	var src_r := StandardMaterial3D.new()
	src_r.albedo_color = Color(0.7, 0.4, 0.2, 1.0)
	src_r.albedo_texture = _make_test_texture(Color(0.7, 0.4, 0.2, 1.0))
	src_r.roughness = 0.42
	var applied := HFBlendMaterialHelperType.apply_source_to_slot(bmat, 1, src_r, false)
	var slot_info := HFBlendMaterialHelperType.get_slot_info(bmat, 1)
	HFBlendMaterialHelperType.set_height_contrast(bmat, 0.85, false)
	HFBlendMaterialHelperType.set_weight_preview_on_materials([bmat], true)
	var prev_on: float = float(bmat.get_shader_parameter("debug_weight_preview"))
	HFBlendMaterialHelperType.set_weight_preview_on_materials([bmat], false)
	var prev_off: float = float(bmat.get_shader_parameter("debug_weight_preview"))
	var t2_ok := (
		applied
		and HFBlendMaterialHelperType.is_blend_material(bmat)
		and slot_info.get("texture") != null
		and is_equal_approx(float(bmat.get_shader_parameter("roughness_r")), 0.42)
		and is_equal_approx(HFBlendMaterialHelperType.get_height_contrast(bmat), 0.85)
		and is_equal_approx(prev_on, 1.0)
		and is_equal_approx(prev_off, 0.0)
	)
	_check("T2_blend_helper_slots_and_preview", t2_ok)

	# T3: HFDisplacementData 4-channel blend_colors round-trips triangulate, remapped, to_dict/from_dict.
	var disp := HFDisplacementData.new()
	disp.init_flat(2)
	disp.set_blend_color(2, 2, Color(0.2, 0.5, 0.3, 1.0))
	var serialized := disp.to_dict()
	var restored := HFDisplacementData.from_dict(serialized)
	var rc := restored.get_blend_color(2, 2)
	var legacy_alpha := restored.get_alpha(2, 2)
	var corners: Array[Vector3] = [
		Vector3(-2, 0, -2), Vector3(2, 0, -2), Vector3(-2, 0, 2), Vector3(2, 0, 2)
	]
	var uv_corners: Array[Vector2] = [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]
	var tri := restored.triangulate_displaced(corners, Vector3.UP, uv_corners)
	var tri_colors: PackedColorArray = tri.get("colors", PackedColorArray())
	var has_painted_vert := false
	for c in tri_colors:
		if c.g > 0.45 and c.b > 0.25:
			has_painted_vert = true
			break
	var remapped := restored.remapped(PackedInt32Array([1, 2, 3, 0]))
	var t3_ok := (
		is_equal_approx(rc.r, 0.2)
		and is_equal_approx(rc.g, 0.5)
		and is_equal_approx(rc.b, 0.3)
		and is_equal_approx(legacy_alpha, 0.2)
		and has_painted_vert
		and remapped != null
		and remapped.has_blend_weights()
	)
	_check("T3_displacement_blend_colors_roundtrip", t3_ok, "rc=%s alpha=%.2f has_v=%s" % [rc, legacy_alpha, has_painted_vert])

	# T4: HFBlendPaintTool auto-subdivides quad face at 8x8 (zero displacement), paints G/R/B, erases, resets.
	var lroot := _DummyRoot.new()
	get_root().add_child(lroot)
	var brush := DraftBrushType.new()
	brush.brush_id = "blend_test_box"
	brush.shape = DraftBrushType.BrushShape.BOX
	brush.size = Vector3(4.0, 2.0, 4.0)
	lroot.brushes.append(brush)
	lroot.add_child(brush)
	brush.set_size(Vector3(4.0, 2.0, 4.0))
	brush.rebuild_preview()
	var top_idx := -1
	for i in range(brush.faces.size()):
		if (brush.faces[i] as FaceDataType).normal.y > 0.9:
			top_idx = i
			break
	var tool := HFBlendPaintToolType.new()
	tool.set_channel(2) # G layer
	tool.set_radius(2.5)
	tool.set_strength(0.9)
	var top_world := Vector3(0.0, 1.0, 0.0)
	var did_paint := tool.paint_at_world(brush, top_idx, top_world, false)
	var top_face: FaceDataType = brush.faces[top_idx]
	var disp_auto: HFDisplacementData = top_face.displacement
	var zero_disp := true
	if disp_auto:
		for dval in disp_auto.distances:
			if absf(dval) > 0.0001:
				zero_disp = false
				break
	var center_g := disp_auto.get_blend_color(4, 4).g if disp_auto else 0.0
	var mesh_has_color := false
	if brush.mesh_instance and brush.mesh_instance.mesh is ArrayMesh:
		var am := brush.mesh_instance.mesh as ArrayMesh
		for si in range(am.get_surface_count()):
			var arrs := am.surface_get_arrays(si)
			if arrs.size() > Mesh.ARRAY_COLOR and arrs[Mesh.ARRAY_COLOR] != null:
				mesh_has_color = true
				break
	var did_reset := tool.reset_face_weights(brush, top_idx)
	var after_reset := disp_auto.has_blend_weights() if disp_auto else true
	var t4_ok := (
		top_idx >= 0
		and did_paint
		and disp_auto != null
		and disp_auto.power == 3
		and zero_disp
		and center_g > 0.2
		and mesh_has_color
		and did_reset
		and not after_reset
	)
	_check(
		"T4_blend_paint_autosubdiv_preview_reset",
		t4_ok,
		"top=%d painted=%s g=%.2f color_arr=%s reset=%s" % [top_idx, did_paint, center_g, mesh_has_color, did_reset]
	)

	# T5: DisplacementSystem.set_power resamples blend_colors cleanly.
	tool.paint_at_world(brush, top_idx, top_world, false)
	var dsys := HFDisplacementSystemType.new(lroot)
	var resized_ok := dsys.set_power("blend_test_box", top_idx, 2)
	var resampled_disp: HFDisplacementData = top_face.displacement
	var t5_ok := (
		resized_ok
		and resampled_disp.power == 2
		and resampled_disp.blend_colors.size() == 25
		and resampled_disp.has_blend_weights()
	)
	_check("T5_set_power_resamples_blend_colors", t5_ok)

	# T6: Left rail exposes Blend Paint (T) in top main mode bar & hides submodes; ContextToolbar switches to BLEND_PAINT.
	var rail := HFBuildLeftRailType.new()
	get_root().add_child(rail)
	rail.sync_state({"blend_paint_mode": true, "tool": 1})
	var rail_ok: bool = (
		rail._mode_buttons.has("blend_paint")
		and not rail._submode_buttons.has("blend_paint")
		and not rail._submodes_box.visible
		and not rail._shapes_box.visible
	)

	var ctx := HFContextToolbarType.new()
	get_root().add_child(ctx)
	ctx.update_state({
		"has_root": true,
		"blend_paint_mode": true,
		"blend_paint_channel": 2,
		"blend_paint_radius": 3.0,
		"blend_paint_strength": 0.7,
		"blend_paint_weight_preview": true,
	})
	var ctx_ok := (
		ctx._context == HFContextToolbarType.Context.BLEND_PAINT
		and ctx.visible
		and ctx._sections.has(HFContextToolbarType.Context.BLEND_PAINT)
	)
	_check("T6_left_rail_top_mode_and_context_toolbar_wired", rail_ok and ctx_ok, "rail=%s ctx=%s" % [rail_ok, ctx_ok])

	# T7: No blend material blocks subdivision; pick_default_paint_channel chooses non-Base slot with texture.
	var no_blend_brush := DraftBrushType.new()
	no_blend_brush.brush_id = "no_blend_box"
	no_blend_brush.shape = DraftBrushType.BrushShape.BOX
	no_blend_brush.size = Vector3(2, 2, 2)
	lroot.brushes.append(no_blend_brush)
	lroot.add_child(no_blend_brush)
	no_blend_brush.set_size(Vector3(2, 2, 2))
	no_blend_brush.rebuild_preview()
	var tool_guard := HFBlendPaintToolType.new()
	var blocked_ok := not tool_guard._ensure_face_has_blend_material(no_blend_brush, 0, lroot, null)
	var default_ch_r := tool_guard.pick_default_paint_channel(bmat)
	var t7_ok := blocked_ok and no_blend_brush.faces[0].displacement == null and default_ch_r == 1
	_check("T7_blend_guard_and_default_channel", t7_ok, "blocked=%s disp=%s ch=%d" % [blocked_ok, no_blend_brush.faces[0].displacement != null, default_ch_r])

	# T8: Two-stage CSG carved guard + flat displacement manifold CSG mesh fallback.
	var sp := HFSubtractPreviewType.new(lroot)
	var csg_flat := HFSubtractPreviewType.mesh_to_csg(brush, CSGShape3D.OPERATION_UNION)
	var flat_ok := csg_flat != null and csg_flat.mesh != null and csg_flat.mesh.get_surface_count() > 0
	if csg_flat:
		csg_flat.free()
	sp._carved_cache[brush.get_instance_id()] = {"brush": brush, "sig": "test", "mesh_inst": null}
	sp.set_enabled(true)
	var gd_sp := GDScript.new()
	gd_sp.source_code = "extends Node3D\nvar subtract_preview = null\n"
	gd_sp.reload()
	var sp_root: Node3D = gd_sp.new()
	sp_root.subtract_preview = sp
	var g1 := tool_guard._check_carved_guard(brush, sp_root, null, true)
	var g2 := tool_guard._check_carved_guard(brush, sp_root, null, true)
	var was_suspended := sp._suspended_ids.has(brush.get_instance_id())
	tool_guard._resume_suspended_brushes(sp_root)
	var resumed := not sp._suspended_ids.has(brush.get_instance_id())
	_check("T8_two_stage_csg_guard_and_flat_csg_mesh", flat_ok and (not g1) and g2 and was_suspended and resumed, "flat=%s g1=%s g2=%s susp=%s res=%s" % [flat_ok, g1, g2, was_suspended, resumed])
	sp_root.free()
	sp.destroy()

	# T9: HFContextToolbar._apply_context keeps BLEND_PAINT visible without toggling off (prevents HSlider drag cancel).
	var bsec: Control = ctx._sections[HFContextToolbarType.Context.BLEND_PAINT]
	var vis_before := bsec.visible
	ctx._blend_slider_dragging = true
	ctx._apply_context({"has_root": true, "blend_paint_mode": true, "blend_paint_radius": 9.0})
	ctx._update_dynamic_content({"has_root": true, "blend_paint_mode": true, "blend_paint_radius": 9.0, "blend_paint_strength": 0.2})
	var r_sl := bsec.get_node_or_null("BlendRadiusSlider") as HSlider
	var t9_ok := vis_before and bsec.visible and r_sl != null and is_equal_approx(r_sl.value, 3.0)
	_check("T9_context_toolbar_no_flicker_and_slider_drag_lock", t9_ok, "vis=%s r=%s" % [bsec.visible, r_sl.value if r_sl else -1.0])

	ctx.free()
	rail.free()
	lroot.free()
	quit(1 if _failed > 0 else 0)
