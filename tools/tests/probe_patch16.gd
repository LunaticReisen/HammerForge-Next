extends SceneTree
## Probe: Patch 16 (AME-160) BoxCutter local dot grid & flicker fix + preference defaults.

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
	var grid_mesh: MeshInstance3D = null
	var grid_material: ShaderMaterial = null


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# T1: Shader rewritten as local dot grid with dual sub-pixel fade, no legacy grid_line_px.
	var shader_path := "res://addons/hammerforge/editor_grid.gdshader"
	var shader_text := FileAccess.get_file_as_string(shader_path)
	var has_no_legacy := not shader_text.contains("grid_line_px")
	var has_dot_features := (
		shader_text.contains("grid_dot_px")
		and shader_text.contains("focus_radius")
		and shader_text.contains("minor_fade")
		and shader_text.contains("major_fade")
		and shader_text.contains("discard;")
		and shader_text.contains("CAMERA_POSITION_WORLD")
	)
	_check("T1_shader_dot_grid_and_dual_fade", has_no_legacy and has_dot_features, "len=%d" % shader_text.length())

	# T2: Shader compiles cleanly in Godot 4.8.
	var shader := load(shader_path) as Shader
	_check("T2_shader_loads", shader != null and shader.code.length() > 100)

	# T3: HFGridSystem local plane size & focus radius scaling.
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

	_check(
		"T3_local_plane_size_and_focus_radius",
		HFGridSystemType.LOCAL_PLANE_SIZE <= 128.0
		and is_equal_approx(HFGridSystemType.compute_focus_radius(0.5), 5.0)
		and is_equal_approx(HFGridSystemType.compute_focus_radius(0.1), 2.5)
		and is_equal_approx(HFGridSystemType.compute_focus_radius(4.0), 24.0),
		"plane=%.1f" % HFGridSystemType.LOCAL_PLANE_SIZE
	)

	# T4: Context visibility hides dot grid in Object mode and tints Cut mode.
	gs.set_context_visual(false, HFGridSystemType.DOT_COLOR_SOLID)
	var hidden_in_obj := not lroot.grid_mesh.visible
	gs.set_context_visual(true, HFGridSystemType.DOT_COLOR_CUT)
	var shown_in_cut := lroot.grid_mesh.visible
	var cut_col: Color = lroot.grid_material.get_shader_parameter("grid_color")
	var tint_ok := is_equal_approx(cut_col.r, HFGridSystemType.DOT_COLOR_CUT.r) and is_equal_approx(cut_col.g, HFGridSystemType.DOT_COLOR_CUT.g)
	_check("T4_context_visual_object_vs_cut", hidden_in_obj and shown_in_cut and tint_ok)

	# T5: Cursor recentering keeps grid_plane_origin intact when cursor moves far.
	lroot.grid_plane_origin = Vector3(0.0, 2.0, 0.0)
	lroot.grid_mesh.global_position = Vector3(0.0, 2.0, 0.0)
	gs.set_cursor(Vector3(30.0, 2.0, 12.0), true)
	var recentered := lroot.grid_mesh.global_position.x > 10.0 and is_equal_approx(lroot.grid_plane_origin.y, 2.0)
	_check("T5_local_plane_recenters_safely", recentered, "pos=%s" % str(lroot.grid_mesh.global_position))

	# T6: HFUserPrefs defaults & migration disable legacy snap_tracking.
	var defs: Dictionary = HFUserPrefsType._defaults()
	var defs_ok := (
		bool(defs.get("dot_grid_always_on", false)) == true
		and bool(defs.get("smart_guides", false)) == true
		and bool(defs.get("snap_tracking", true)) == false
		and int(defs.get("snap_guides_version", 0)) == 1
	)
	var migrated: Dictionary = HFUserPrefsType._validated({"snap_tracking": true})
	var mig_ok := (
		bool(migrated.get("snap_tracking", true)) == false
		and bool(migrated.get("smart_guides", false)) == true
		and bool(migrated.get("dot_grid_always_on", false)) == true
		and int(migrated.get("snap_guides_version", 0)) == 1
	)
	_check("T6_prefs_defaults_and_migration", defs_ok and mig_ok, "defs=%s mig=%s" % [str(defs_ok), str(mig_ok)])

	lroot.free()
	quit(1 if _failed > 0 else 0)
