extends SceneTree
## Probe: Patch 19 (AME-160 improvements)
## - Dark-halo high-contrast dots & discard when cursor hidden
## - record_last_brush keeps default construction plane height anchored (no mid-air empty-space drift)
## - Signed display dimensions along face normal (negative "-" only, no "+")
## - Dual-layer X-ray drag preview wireframe bbox
## - Horizontal top-face Shift+Z Cut-Through support
## - Step 2 drag grid follows top face at corner projection
## - Higher-saturation dot tint constants

const HFGridSystemType = preload("res://addons/hammerforge/systems/hf_grid_system.gd")
const HFInputStateType = preload("res://addons/hammerforge/input_state.gd")

var _failed := 0


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("ok   ", label)
	else:
		_failed += 1
		print("FAIL ", label, "  ", detail)


class _DummyRoot extends Node3D:
	enum AxisLock { NONE = 0, X = 1, Y = 2, Z = 3 }
	var _grid_visible := true
	var _grid_snap := 0.5
	var grid_snap := 0.5
	var grid_major_line_frequency := 4
	var grid_plane_origin := Vector3.ZERO
	var last_brush_center := Vector3.ZERO
	var grid_axis_preference := AxisLock.Y
	var manual_axis_lock := false
	var axis_lock := AxisLock.NONE
	var grid_follow_brush := false
	var grid_mesh: MeshInstance3D = null
	var grid_material: ShaderMaterial = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# T1: Shader discards when !cursor_visible and draws dark halo around dots & cursor anchor.
	var shader_path := "res://addons/hammerforge/editor_grid.gdshader"
	var shader_text := FileAccess.get_file_as_string(shader_path)
	var shader := load(shader_path) as Shader
	var t1_ok := (
		shader != null
		and shader_text.contains("if (!cursor_visible)")
		and shader_text.contains("discard;")
		and shader_text.contains("halo_col")
		and shader_text.contains("major_halo")
		and shader_text.contains("anchor_halo")
	)
	_check("T1_shader_dark_halo_and_hide_when_no_cursor", t1_ok)

	# T2: record_last_brush keeps default grid_plane_origin anchored at y=0 (no empty-space jump to y=7).
	var lroot := _DummyRoot.new()
	get_root().add_child(lroot)
	var gs := HFGridSystemType.new(lroot)
	lroot.grid_mesh = MeshInstance3D.new()
	lroot.grid_mesh.name = "EditorGrid"
	var plane := PlaneMesh.new()
	plane.size = Vector2(HFGridSystemType.LOCAL_PLANE_SIZE, HFGridSystemType.LOCAL_PLANE_SIZE)
	lroot.grid_mesh.mesh = plane
	lroot.grid_material = ShaderMaterial.new()
	lroot.grid_material.shader = shader
	lroot.grid_mesh.material_override = lroot.grid_material
	lroot.add_child(lroot.grid_mesh)

	lroot.grid_plane_origin = Vector3.ZERO
	gs.record_last_brush(Vector3(3.0, 7.0, 2.0))
	gs.set_surface_plane(Vector3.UP, Vector3(3.0, 7.0, 2.0))
	gs.clear_temp_surface_frame()
	var t2_ok := (
		is_equal_approx(lroot.last_brush_center.y, 7.0)
		and is_equal_approx(lroot.grid_plane_origin.y, 0.0)
		and absf(lroot.grid_mesh.global_position.y - 0.002) < 0.01
	)
	_check(
		"T2_record_last_brush_keeps_origin",
		t2_ok,
		"last=%s origin=%s mesh=%s" % [str(lroot.last_brush_center), str(lroot.grid_plane_origin), str(lroot.grid_mesh.global_position)]
	)

	# T3: Display dimensions preserve "-" sign for negative normal height, omit "+" for positive,
	# while get_drag_dimensions() remains non-negative.
	var st := HFInputStateType.new()
	st.begin_drag(Vector3.ZERO, CSGShape3D.OPERATION_UNION, 0, 4, 7.5, Vector3(1.0, 1.0, 1.0), Vector2.ZERO, null)
	st.drag_end = Vector3(4.5, 0.0, 5.5)
	st.advance_to_height(Vector2.ZERO, false)
	var pos_disp := st.get_drag_display_dimensions()
	var pos_fmt := HFInputStateType.format_dimensions(pos_disp, 0.5)
	st.drag_height = -7.5
	var neg_disp := st.get_drag_display_dimensions()
	var neg_fmt := HFInputStateType.format_dimensions(neg_disp, 0.5)
	var abs_dims := st.get_drag_dimensions()
	var t3_ok := (
		pos_fmt == "4.5 x 7.5 x 5.5"
		and neg_fmt == "4.5 x -7.5 x 5.5"
		and is_equal_approx(abs_dims.y, 7.5)
	)
	_check(
		"T3_display_dimensions_negative_height",
		t3_ok,
		"pos='%s' neg='%s' abs_y=%.2f" % [pos_fmt, neg_fmt, abs_dims.y]
	)

	# T4: Dual-layer X-ray drag preview wireframe bbox contract.
	var drag_src := FileAccess.get_file_as_string("res://addons/hammerforge/systems/hf_drag_system.gd")
	var t4_ok := (
		drag_src.contains("var _preview_bbox_xray: MeshInstance3D = null")
		and drag_src.contains("xmat.no_depth_test = true")
		and drag_src.contains("_preview_bbox_xray.queue_free()")
		and drag_src.contains("outer_col = Color(1.0, 0.55, 0.15, 0.98)")
	)
	_check("T4_preview_bbox_xray_contract", t4_ok)

	# T5: Horizontal top-face Shift+Z Cut-Through supported without requiring drag_on_face.
	var t5_ok := (
		drag_src.contains("func _compute_cut_through_depth(brush: Node, frame: Variant, world_origin: Vector3 = Vector3.ZERO)")
		and drag_src.contains("return maxf(0.1, world_origin.y - min_world_y)")
		and drag_src.contains("if (apply_cut_offset or is_cut_through) and signed_h < 0.0:")
		and not drag_src.contains("var is_cut_through := apply_cut_offset and input_state.drag_cut_through")
	)
	_check("T5_horizontal_cut_through_supported", t5_ok)

	# T6: Step 2 drag grid follows top face at corner projection & viewport delegates to it.
	var vp_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_viewport_input.gd")
	var t6_ok := (
		drag_src.contains("func sync_drag_grid_visual() -> void:")
		and drag_src.contains("input_state.drag_origin.y + signed_h")
		and drag_src.contains("input_state.drag_frame * Vector3(0.0, signed_h, 0.0)")
		and vp_src.contains("root.drag_system.sync_drag_grid_visual()")
	)
	_check("T6_step2_grid_follows_top_face", t6_ok)

	# T7: Saturated, high-opacity dot grid colors.
	var t7_ok := (
		HFGridSystemType.DOT_COLOR_SOLID.a >= 0.95
		and HFGridSystemType.DOT_COLOR_SOLID.s >= 0.70
		and HFGridSystemType.DOT_COLOR_CUT.a >= 0.95
		and HFGridSystemType.DOT_COLOR_CUT.s >= 0.70
		and HFGridSystemType.DOT_COLOR_EDIT.a >= 0.80
	)
	_check(
		"T7_saturated_dot_colors",
		t7_ok,
		"solid=%s cut=%s edit=%s" % [str(HFGridSystemType.DOT_COLOR_SOLID), str(HFGridSystemType.DOT_COLOR_CUT), str(HFGridSystemType.DOT_COLOR_EDIT)]
	)

	lroot.free()
	quit(1 if _failed > 0 else 0)
