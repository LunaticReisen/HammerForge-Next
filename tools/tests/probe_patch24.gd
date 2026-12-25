@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFSnapSystemType = preload("res://addons/hammerforge/hf_snap_system.gd")
const HFVertexSystemType = preload("res://addons/hammerforge/systems/hf_vertex_system.gd")
const HFSubtractPreviewType = preload("res://addons/hammerforge/systems/hf_subtract_preview.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFDisplacementDataType = preload("res://addons/hammerforge/displacement_data.gd")
const HFConsoleLogViewType = preload("res://addons/hammerforge/ui/hf_console_log_view.gd")
const BakerType = preload("res://addons/hammerforge/baker.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const MaterialManagerType = preload("res://addons/hammerforge/material_manager.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


class MockRoot extends Node3D:
	var draft_brushes_node: Node3D = null
	var preview_brush: Node3D = null
	var material_manager = null
	var face_direction_view := false
	func get_material_manager():
		return material_manager
	func _iter_managed_brush_nodes() -> Array:
		return draft_brushes_node.get_children() if draft_brushes_node else []
	func _iter_pick_nodes() -> Array:
		return draft_brushes_node.get_children() if draft_brushes_node else []
	func _find_brush_by_id(bid: String):
		for c in _iter_managed_brush_nodes():
			if str(c.get("brush_id")) == bid:
				return c
		return null


func _make_box(bid: String, pos: Vector3, sz: Vector3) -> Node3D:
	var b := DraftBrushType.new()
	b.brush_id = bid
	b.shape = 0
	b.size = sz
	b.position = pos
	return b


func _run() -> void:
	# T1: Version helper stays consistent with plugin.cfg and DEV_BUILD
	var base_rel := HFVersionType.release()
	var expected_disp := base_rel + ("-" + HFVersionType.DEV_BUILD if HFVersionType.DEV_BUILD != "" else "")
	_check(HFVersionType.display() == expected_disp, "T1.1 HFVersion.display() == %s (got %s)" % [expected_disp, HFVersionType.display()])
	_check(base_rel != "", "T1.2 HFVersion.release() non-empty")

	var root_n := MockRoot.new()
	var db := Node3D.new()
	root_n.draft_brushes_node = db
	root_n.add_child(db)
	var mmgr := MaterialManagerType.new()
	root_n.material_manager = mmgr
	get_root().add_child(root_n)

	# T2: Vertical height smart guide + evaluate_smart_guides(..., true)
	var ref_box := _make_box("ref_roof", Vector3(6, 2, 0), Vector3(2, 4, 2)) # roof at y=4
	db.add_child(ref_box)
	ref_box.get_faces()
	var snap := HFSnapSystemType.new(root_n)
	snap.smart_guides_enabled = true
	snap.set_smart_guide_context(true, Transform3D.IDENTITY, null)
	var hsg := snap.evaluate_height_smart_guide(Vector3(0, 3.92, 0), Vector3.UP, [])
	var h_ok: bool = (
		not hsg.is_empty()
		and hsg.get("kind") == HFSnapSystemType.KIND_SMART_HEIGHT
		and absf((hsg["point"] as Vector3).y - 4.0) < 0.01
		and (hsg["guides"][0] as Dictionary).get("color_role") == "height"
	)
	_check(h_ok, "T2.1 evaluate_height_smart_guide snaps to nearby roof y=4.0 with color_role=height")

	var comb := snap.evaluate_smart_guides(Vector3(0, 3.94, 0), [], Transform3D.IDENTITY, null, true)
	_check(
		not comb.is_empty() and absf((comb["point"] as Vector3).y - 4.0) < 0.01,
		"T2.2 evaluate_smart_guides(..., include_height=true) snaps vertical height"
	)

	# T3: HFSubtractPreview blend color reprojection
	var blend_mat := ShaderMaterial.new()
	blend_mat.shader = load("res://addons/hammerforge/shaders/hf_vertex_blend.gdshader")
	blend_mat.set_meta(HFBlendMaterialHelperType.META_SLOT_PATHS, ["", "", "", ""])
	mmgr.materials.append(blend_mat)

	var painted := _make_box("b_painted", Vector3(0, 0, 0), Vector3(4, 2, 4))
	db.add_child(painted)
	painted.get_faces()
	var top_face = null
	for f in painted.faces:
		f.material_idx = 0
		f.ensure_geometry()
		if f.normal.y > 0.9:
			top_face = f
	var disp := HFDisplacementDataType.new()
	disp.init_flat(2)
	var dim := disp.get_dim()
	disp.blend_colors.resize(dim * dim)
	for i in range(dim * dim):
		disp.blend_colors[i] = Color(0.7, 0.3, 0.0, 1.0)
	top_face.displacement = disp

	var bsrcs := HFSubtractPreviewType._collect_brush_blend_sources(painted, Transform3D.IDENTITY)
	_check(bsrcs.size() == 1, "T3.1 HFSubtractPreview collects blend source for painted face")

	var m_arr := []
	m_arr.resize(Mesh.ARRAY_MAX)
	m_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-1, 1, -1), Vector3(1, 1, -1), Vector3(0, 1, 1)])
	m_arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	var raw_cut := ArrayMesh.new()
	raw_cut.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, m_arr)
	raw_cut.surface_set_material(0, blend_mat)
	# Also add a side face with NO painted displacement -> must get Color(0,0,0,1), NOT white!
	var s_arr := []
	s_arr.resize(Mesh.ARRAY_MAX)
	s_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-1, -1, 2), Vector3(1, -1, 2), Vector3(0, 1, 2)])
	s_arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	raw_cut.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, s_arr)
	raw_cut.surface_set_material(1, blend_mat)

	var fixed_cut := BakerType._apply_blend_colors_to_mesh(raw_cut, bsrcs)
	var c0: PackedColorArray = fixed_cut.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var c1: PackedColorArray = fixed_cut.surface_get_arrays(1)[Mesh.ARRAY_COLOR]
	_check(
		c0.size() == 3 and absf(c0[0].r - 0.7) < 0.02 and absf(c0[0].g - 0.3) < 0.02,
		"T3.2 Cut preview reprojection preserves painted top face weights"
	)
	_check(
		c1.size() == 3 and c1[0].r == 0.0 and c1[0].g == 0.0 and c1[0].b == 0.0,
		"T3.3 Cut preview unpainted blend face defaults to Color(0,0,0,1)"
	)

	# T4: Option 1 lock — blend-painted brush rejects all vertex edits
	var vs := HFVertexSystemType.new(root_n)
	vs._selection_brushes = [painted]
	_check(HFVertexSystemType.brush_has_blend_paint(painted) == true, "T4.1 Detects blend-painted brush")
	vs.select_vertex("b_painted", 0, false)
	vs.begin_drag(Vector3(0, 1, 0))
	_check(not vs.is_dragging(), "T4.2 begin_drag() refuses blend-painted brush")
	var off := vs.offset_corners({"b_painted": PackedVector3Array([top_face.local_verts[0]])}, Vector3(1, 0, 0))
	_check(off.is_empty(), "T4.3 offset_corners() refuses blend-painted brush")
	_check(not vs.clip_to_convex("b_painted"), "T4.4 clip_to_convex() refuses blend-painted brush")
	_check(top_face.displacement != null and top_face.displacement.has_blend_weights(), "T4.5 Blend weights untouched after blocked edits")

	# T5: HFConsoleLogView wraps cleanly & enables word wrap
	var log_view := HFConsoleLogViewType.new()
	get_root().add_child(log_view)
	var first_child: Node = log_view.get_child(0)
	_check(first_child is HFlowContainer, "T5.1 Log filter bar uses wrapping HFlowContainer")
	_check(log_view._output.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART, "T5.2 Log output enables AUTOWRAP_WORD_SMART")
	_check(log_view.get_combined_minimum_size().x < 320.0, "T5.3 Log view minimum width fits narrow split pane (got %.1f)" % log_view.get_combined_minimum_size().x)
	log_view.free()

	# T6: zh_CN.po entries present
	var po_text := FileAccess.get_file_as_string("res://addons/hammerforge/translations/zh_CN.po")
	_check(
		po_text.contains('msgid "Height align"')
		and po_text.contains('msgid "Blend-painted brush is locked for vertex edit — resize in Object mode or reset blend paint first"')
		and po_text.contains('msgid "Note: cutting a blend-material brush reduces blend precision — cut first, then blend paint."'),
		"T6.1 zh_CN.po contains all 3 new Patch 24 entries"
	)

	root_n.free()
	if _fails.is_empty():
		print("ALL PATCH 24 CHECKS PASSED")
		quit(0)
	else:
		print("FAILED: ", _fails)
		quit(1)
