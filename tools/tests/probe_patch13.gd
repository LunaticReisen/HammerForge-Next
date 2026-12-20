extends SceneTree
## Probe: Patch 13 regression checks (AME-152, AME-153).

const HFInputStateType = preload("res://addons/hammerforge/input_state.gd")
const HFDragSystemType = preload("res://addons/hammerforge/systems/hf_drag_system.gd")
const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFOutlineUtilType = preload("res://addons/hammerforge/hf_outline_util.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")

var _failed := 0


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("ok   ", label)
	else:
		_failed += 1
		print("FAIL ", label, "  ", detail)


class _DummyRoot extends Node3D:
	enum AxisLock { NONE, X, Y, Z }
	const CONSTRUCTION_PLANE_HIT := "construction_plane_hit"
	var input_state: HFInputState = null
	var grid_snap := 0.5
	var grid_system = null
	var preview_brush = null
	var draft_brushes_node: Node3D = null
	var pending_node: Node3D = null
	var _id_seq := 0

	func _next_brush_id() -> String:
		_id_seq += 1
		return "p13_%d" % _id_seq

	func _shape_uses_sides(_s: int) -> bool:
		return true

	func _create_brush(shape: int, size_val: Vector3, op: int, sides: int) -> DraftBrush:
		var b := DraftBrushType.new()
		b.shape = shape
		b.size = size_val
		b.operation = op
		b.sides = sides
		return b

	func _apply_brush_material(_b, _m) -> void:
		pass

	func _make_brush_material(_op: int) -> StandardMaterial3D:
		return StandardMaterial3D.new()

	func _make_pending_cut_material() -> StandardMaterial3D:
		return StandardMaterial3D.new()

	var brush_system = _DummyBrushSys.new()

	class _DummyBrushSys:
		func give_active_material(_info: Dictionary) -> void:
			pass


func _init() -> void:
	_run()
	quit(1 if _failed > 0 else 0)


func _run() -> void:
	# T1 (AME-152): _island shrinks to center and does not stretch when UV subbar opens
	var tb := HFContextToolbarType.new()
	get_root().add_child(tb)
	tb.update_state({"input_mode": 1, "face_count": 1, "brush_count": 0, "entity_count": 0, "tool": 1})
	_check("T1_island_shrink_center", tb._island.size_flags_horizontal == Control.SIZE_SHRINK_CENTER)
	var face_sec = tb._sections.get(HFContextToolbarType.Context.FACE_SELECTED)
	var uv_btn := face_sec.get_node_or_null("FaceUVToggleBtn") as Button if face_sec else null
	if uv_btn:
		uv_btn.toggled.emit(true)
	_check("T1_natural_width_covers_subbar", tb.natural_row_width() >= tb._uv_subbar.get_combined_minimum_size().x)
	tb.queue_free()

	# T2 (AME-153): Elliptical cylinder & cone support
	var norm_cyl: Vector3 = DraftBrushType.normalized_size_for_shape(DraftBrushType.BrushShape.CYLINDER, Vector3(6, 4, 2))
	var norm_cone: Vector3 = DraftBrushType.normalized_size_for_shape(DraftBrushType.BrushShape.CONE, Vector3(6, 4, 2))
	_check("T2_cyl_cone_preserve_xz", norm_cyl == Vector3(6, 4, 2) and norm_cone == Vector3(6, 4, 2), "got %s / %s" % [norm_cyl, norm_cone])
	var cyl_lines: PackedVector3Array = HFOutlineUtilType.cylinder_lines(Vector3(6, 4, 2))
	var cone_lines: PackedVector3Array = HFOutlineUtilType.cone_lines(Vector3(6, 4, 2))
	var max_x := 0.0
	var max_z := 0.0
	for v in cyl_lines:
		max_x = maxf(max_x, absf(v.x))
		max_z = maxf(max_z, absf(v.z))
	_check("T2_cyl_outline_elliptical", is_equal_approx(max_x, 3.0) and is_equal_approx(max_z, 1.0), "got %.2f, %.2f" % [max_x, max_z])
	max_x = 0.0
	max_z = 0.0
	for v in cone_lines:
		max_x = maxf(max_x, absf(v.x))
		max_z = maxf(max_z, absf(v.z))
	_check("T2_cone_outline_elliptical", is_equal_approx(max_x, 3.0) and is_equal_approx(max_z, 1.0), "got %.2f, %.2f" % [max_x, max_z])

	# T3 (AME-153): Blender modifiers (Shift = uniform/square corner-pinned, Alt = from center edge-on-cursor)
	var d_root := _DummyRoot.new()
	d_root.draft_brushes_node = Node3D.new()
	d_root.add_child(d_root.draft_brushes_node)
	get_root().add_child(d_root)
	d_root.input_state = HFInputStateType.new()
	var ds := HFDragSystemType.new(d_root)
	ds.input_state = d_root.input_state
	d_root.input_state.begin_drag(Vector3.ZERO, 0, DraftBrushType.BrushShape.BOX, 4, 4.0, Vector3(2, 2, 2), Vector2.ZERO, null)

	var m_diag: Dictionary = ds._compute_brush_info(Vector3.ZERO, Vector3(6, 0, 2), 4.0, DraftBrushType.BrushShape.BOX, Vector3(2, 2, 2), 0, false, false)
	_check("T3_default_diagonal", m_diag.size == Vector3(6, 4, 2) and m_diag.center == Vector3(3, 2, 1), "got %s" % [m_diag])

	var m_shift: Dictionary = ds._compute_brush_info(Vector3.ZERO, Vector3(6, 0, 2), 4.0, DraftBrushType.BrushShape.BOX, Vector3(2, 2, 2), 0, true, false)
	_check("T3_shift_square_corner_pinned", m_shift.size == Vector3(6, 4, 6) and m_shift.center == Vector3(3, 2, 3), "got %s" % [m_shift])

	var m_alt: Dictionary = ds._compute_brush_info(Vector3.ZERO, Vector3(6, 0, 2), 4.0, DraftBrushType.BrushShape.BOX, Vector3(2, 2, 2), 0, false, true)
	_check("T3_alt_center_out_edge_on_cursor", m_alt.size == Vector3(12, 4, 4) and m_alt.center == Vector3(0, 2, 0), "got %s" % [m_alt])

	var m_both: Dictionary = ds._compute_brush_info(Vector3.ZERO, Vector3(6, 0, 2), 4.0, DraftBrushType.BrushShape.BOX, Vector3(2, 2, 2), 0, true, true)
	_check("T3_shift_alt_center_square", m_both.size == Vector3(12, 4, 12) and m_both.center == Vector3(0, 2, 0), "got %s" % [m_both])

	# T4 (AME-153): Sphere 2-stage ellipsoid + Shift locks true sphere + wireframe bbox preview
	d_root.input_state.end_drag()
	d_root.input_state.begin_drag(Vector3.ZERO, 0, DraftBrushType.BrushShape.SPHERE, 16, 4.0, Vector3(2, 2, 2), Vector2.ZERO, null)
	d_root.input_state.drag_end = Vector3(6, 0, 2)
	ds._ensure_preview(DraftBrushType.BrushShape.SPHERE, 0, Vector3(2, 2, 2), 16)
	ds._update_preview(Vector3.ZERO, Vector3(6, 0, 2), 4.0, DraftBrushType.BrushShape.SPHERE, Vector3(2, 2, 2), 0, false, false)
	_check("T4_bbox_preview_visible_for_sphere", ds._preview_bbox != null and ds._preview_bbox.visible)
	_check("T4_sphere_preview_uses_ellipsoid", d_root.preview_brush != null and d_root.preview_brush.shape == DraftBrushType.BrushShape.ELLIPSOID)

	ds._lock_current_base(Vector3(2, 2, 2))
	d_root.input_state.advance_to_height(Vector2.ZERO, false)
	var placed_ellip: Dictionary = ds._build_brush_info(Vector3.ZERO, Vector3(6, 0, 2), 3.0, DraftBrushType.BrushShape.SPHERE, Vector3(2, 2, 2), 0, false, false)
	_check(
		"T4_sphere_stage2_free_ellipsoid",
		placed_ellip["shape"] == DraftBrushType.BrushShape.ELLIPSOID and placed_ellip["size"] == Vector3(6, 3, 2),
		"got %s" % [placed_ellip]
	)
	var placed_sphere: Dictionary = ds._build_brush_info(Vector3.ZERO, Vector3(6, 0, 2), 3.0, DraftBrushType.BrushShape.SPHERE, Vector3(2, 2, 2), 0, true, false)
	_check(
		"T4_sphere_stage2_shift_locks_sphere",
		placed_sphere["shape"] == DraftBrushType.BrushShape.SPHERE and placed_sphere["size"] == Vector3(6, 6, 6),
		"got %s" % [placed_sphere]
	)
	ds._clear_preview()
	_check("T4_bbox_preview_cleared", ds._preview_bbox == null)

	d_root.queue_free()
