extends SceneTree
## Probe: Patch 18 (AME-163 & AME-164)
## - Local dot grid surface depth tracking, major-step alignment, recenter preservation & shader cursor bias
## - Drag & post-input viewport dot grid sync contracts
## - In-place Console dock preservation & 3D overlay rebuild on language switch (translate_status stays false)
## - README preview image asset wiring

const HFGridSystemType = preload("res://addons/hammerforge/systems/hf_grid_system.gd")
const HFUserPrefsType = preload("res://addons/hammerforge/hf_user_prefs.gd")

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
	var grid_axis_preference := AxisLock.Y
	var manual_axis_lock := false
	var axis_lock := AxisLock.NONE
	var grid_follow_brush := false
	var grid_mesh: MeshInstance3D = null
	var grid_material: ShaderMaterial = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# T1: Shader computes uniform micro bias from cursor focus distance and compiles cleanly.
	var shader_path := "res://addons/hammerforge/editor_grid.gdshader"
	var shader_text := FileAccess.get_file_as_string(shader_path)
	var shader := load(shader_path) as Shader
	var t1_ok := (
		shader != null
		and shader_text.contains("vec3 ref_world = cursor_visible ? cursor_point : plane_center;")
		and shader_text.contains("clamp(cam_dist * 0.0006, 0.003, 0.02)")
		and shader_text.contains("CAMERA_POSITION_WORLD")
	)
	_check("T1_shader_cursor_distance_bias", t1_ok)

	# Setup dummy grid root.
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

	# T2: Horizontal surface plane follows hit depth despite old grid_plane_origin.y = 7.0,
	# and snaps XZ to major_step (0.5 * 4 = 2.0).
	lroot.grid_plane_origin = Vector3(0.0, 7.0, 0.0)
	gs.set_surface_plane(Vector3.UP, Vector3(1.5, 0.0, 2.5))
	var p0 := lroot.grid_mesh.global_position
	var h0_ok := (
		absf(p0.y - 0.002) < 0.01
		and is_equal_approx(p0.x, 2.0)
		and is_equal_approx(p0.z, 2.0)
	)
	gs.set_surface_plane(Vector3.UP, Vector3(1.5, 3.5, 2.5))
	var p1 := lroot.grid_mesh.global_position
	var h1_ok := absf(p1.y - 3.502) < 0.01 and is_equal_approx(lroot.grid_plane_origin.y, 7.0)
	_check(
		"T2_horizontal_surface_plane_follows_depth",
		h0_ok and h1_ok,
		"p0=%s p1=%s origin_y=%.2f" % [str(p0), str(p1), lroot.grid_plane_origin.y]
	)

	# T3: Side surface plane aligns mesh +Y normal to +X and sits at x ~= 4.002.
	gs.set_surface_plane(Vector3.RIGHT, Vector3(4.0, 2.0, 1.0))
	var side_n := lroot.grid_mesh.global_transform.basis.y.normalized()
	var side_p := lroot.grid_mesh.global_position
	var t3_ok := side_n.dot(Vector3.RIGHT) > 0.999 and absf(side_p.x - 4.002) < 0.01
	_check("T3_side_and_sloped_surface_plane", t3_ok, "n=%s p=%s" % [str(side_n), str(side_p)])

	# T4: update_editor_grid preserves recentered local plane when _last_focus_shown is true.
	gs.clear_temp_surface_frame()
	lroot.grid_plane_origin = Vector3(0.0, 2.0, 0.0)
	lroot.grid_mesh.global_position = Vector3(0.0, 2.0, 0.0)
	gs.set_cursor(Vector3(30.0, 2.0, 12.0), true)
	var before_x := lroot.grid_mesh.global_position.x
	gs.update_editor_grid(null, Vector2.ZERO)
	# Also verify the method source directly keeps _recenter_local_plane after update_grid_transform.
	var grid_src := FileAccess.get_file_as_string("res://addons/hammerforge/systems/hf_grid_system.gd")
	var ueg_at := grid_src.find("func update_editor_grid(")
	var ueg_body := grid_src.substr(ueg_at, grid_src.length() - ueg_at)
	var t4_src_ok := (
		ueg_body.find("update_grid_transform(axis, root.grid_plane_origin)") >= 0
		and ueg_body.find("_recenter_local_plane(_last_focus_point)") > ueg_body.find("update_grid_transform(axis, root.grid_plane_origin)")
	)
	_check(
		"T4_update_editor_grid_preserves_recenter",
		before_x > 10.0 and lroot.grid_mesh.global_position.x > 10.0 and t4_src_ok,
		"before=%.2f after=%.2f src=%s" % [before_x, lroot.grid_mesh.global_position.x, str(t4_src_ok)]
	)

	# T5: Drag & post-input viewport dot grid sync contracts.
	var drag_src := FileAccess.get_file_as_string("res://addons/hammerforge/systems/hf_drag_system.gd")
	var hover_src := FileAccess.get_file_as_string("res://addons/hammerforge/systems/hf_draw_hover.gd")
	var vp_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_viewport_input.gd")
	var t5_ok := (
		drag_src.count("func sync_drag_grid_visual()") == 1
		and drag_src.count("sync_drag_grid_visual()") >= 4
		and drag_src.contains("root.grid_system.set_surface_plane(start_normal, start[\"point\"] as Vector3)")
		and hover_src.contains("root.grid_system.set_surface_plane(normal, start[\"point\"] as Vector3)")
		and vp_src.contains("_post_input_sync_dot_grid(plugin, camera, event)")
		and vp_src.contains("sync_dot_grid_context(plugin, root, target_camera, target_pos, false)")
		and vp_src.contains("grid.set_surface_plane(hit_n, hit_pos)")
	)
	_check("T5_drag_and_viewport_sync_contract", t5_ok)

	# T6: Language rebuild keeps console_dock_holder, wires dual workspaces after setup,
	# rebuilds 3D overlays, and keeps translate_status default false.
	var console_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin_console.gd")
	var plugin_src := FileAccess.get_file_as_string("res://addons/hammerforge/plugin.gd")
	var rebuild_at := plugin_src.find("func rebuild_for_language(")
	var rebuild_end := plugin_src.find("\nfunc ", rebuild_at + 1)
	var rebuild_body := plugin_src.substr(rebuild_at, rebuild_end - rebuild_at)
	var setup_idx := rebuild_body.find("HFPluginConsoleType.setup(self)")
	var wire_idx := rebuild_body.find("_wire_dual_workspaces()")
	var overlays_idx := rebuild_body.find("_rebuild_viewport_overlays_for_language()")
	var defs: Dictionary = HFUserPrefsType._defaults()
	var t6_ok := (
		console_src.contains("func teardown(plugin: Object, keep_holder: bool = false)")
		and console_src.contains("existing_holder.add_child(bottom_ws)")
		and rebuild_body.contains("HFPluginConsoleType.teardown(self, true)")
		and rebuild_body.contains("_swap_sub_docks(dock, false)")
		and setup_idx >= 0
		and wire_idx > setup_idx
		and overlays_idx > setup_idx
		and plugin_src.contains("func _rebuild_viewport_overlays_for_language()")
		and bool(defs.get("translate_status", true)) == false
	)
	_check(
		"T6_language_rebuild_preserves_console_and_overlays",
		t6_ok,
		"setup=%d wire=%d overlays=%d" % [setup_idx, wire_idx, overlays_idx]
	)

	# T7: README preview image asset exists and is referenced in both README files.
	var script_dir := (get_script() as Script).resource_path.get_base_dir()
	var repo_root := script_dir.get_base_dir().get_base_dir()
	var hf_preview := repo_root.path_join("docs/assets/preview.jpg")
	var preview_ok := FileAccess.file_exists(hf_preview)
	var preview_size := 0
	if preview_ok:
		var f := FileAccess.open(hf_preview, FileAccess.READ)
		if f:
			preview_size = f.get_length()
			f.close()
	var r_en := FileAccess.get_file_as_string(repo_root.path_join("README.md"))
	var r_zh := FileAccess.get_file_as_string(repo_root.path_join("README.zh-CN.md"))
	var t7_ok := (
		preview_ok
		and preview_size > 10000
		and r_en.contains("docs/assets/preview.jpg")
		and r_zh.contains("docs/assets/preview.jpg")
	)
	_check("T7_readme_preview_asset", t7_ok, "size=%d root=%s" % [preview_size, repo_root])

	lroot.free()
	quit(1 if _failed > 0 else 0)
