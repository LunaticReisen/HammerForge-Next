extends SceneTree
## Probe: Patch 17 (AME-161) Adobe AI-style transient Smart Guides MVP.

const HFSnapSystemType = preload("res://addons/hammerforge/hf_snap_system.gd")
const HFPluginSnapFeedbackType = preload("res://addons/hammerforge/plugin_snap_feedback.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")

var _failed := 0


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("ok   ", label)
	else:
		_failed += 1
		print("FAIL ", label, "  ", detail)


class _DummyRoot extends Node3D:
	var preview_brush = null
	var draft_brushes_node: Node3D = null
	var grid_snap := 0.5
	var grid_system = null

	func _iter_pick_nodes() -> Array:
		return draft_brushes_node.get_children() if draft_brushes_node else []


func _make_box(parent: Node3D, bid: String, size: Vector3, xform: Transform3D) -> Node3D:
	var b := DraftBrushType.new()
	b.brush_id = bid
	b.shape = DraftBrushType.BrushShape.BOX
	b.size = size
	b.transform = xform
	parent.add_child(b)
	return b


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var lroot := _DummyRoot.new()
	lroot.draft_brushes_node = Node3D.new()
	lroot.add_child(lroot.draft_brushes_node)
	get_root().add_child(lroot)

	# Box A: axis-aligned at origin, size 4x2x2 (corners x in [-2,2], z in [-1,1], centre (0,0,0)).
	_make_box(lroot.draft_brushes_node, "box_a", Vector3(4.0, 2.0, 2.0), Transform3D.IDENTITY)
	# Box B: rotated 30 deg about Y, positioned at (12, 0, 0), size 4x2x2.
	var basis_30 := Basis(Vector3.UP, deg_to_rad(30.0))
	var box_b := _make_box(
		lroot.draft_brushes_node,
		"box_b",
		Vector3(4.0, 2.0, 2.0),
		Transform3D(basis_30, Vector3(12.0, 0.0, 0.0))
	)
	var snap := HFSnapSystemType.new(lroot)
	snap.snap_threshold = 0.25

	# T1: Object mode (context inactive) produces 0 smart guides.
	snap.set_smart_guide_context(false)
	var r1 := snap.evaluate_smart_guides(Vector3(0.05, 0.0, 5.0))
	_check("T1_object_mode_inactive", r1.is_empty())

	# T2: Ctrl (invert_held) bypasses smart guides.
	snap.set_smart_guide_context(true, Transform3D.IDENTITY, null)
	snap.invert_held = true
	var r2 := snap.evaluate_smart_guides(Vector3(0.05, 0.0, 5.0))
	snap.invert_held = false
	_check("T2_ctrl_bypass", r2.is_empty())

	# T3: Single-axis & dual-axis midpoint/centre/vertex alignment.
	var r3_single := snap.evaluate_smart_guides(Vector3(0.08, 0.0, 5.0))
	var ok_single := (
		not r3_single.is_empty()
		and is_equal_approx((r3_single["point"] as Vector3).x, 0.0)
		and (r3_single["guides"] as Array).size() == 1
		and str((r3_single["guides"] as Array)[0]["color_role"]) == "align"
	)
	var r3_dual := snap.evaluate_smart_guides(Vector3(0.08, 0.0, 1.05))
	var ok_dual := (
		not r3_dual.is_empty()
		and is_equal_approx((r3_dual["point"] as Vector3).x, 0.0)
		and is_equal_approx((r3_dual["point"] as Vector3).z, 1.0)
		and (r3_dual["guides"] as Array).size() == 2
	)
	_check("T3_single_and_dual_axis_align", ok_single and ok_dual, "single=%s dual=%s" % [str(r3_single), str(r3_dual)])

	# T4: Moving outside threshold clears active_smart_guides immediately.
	snap.begin_pointer_event()
	snap.snap_point(Vector3(0.08, 0.0, 5.0), 0.5)
	var had_guide := not snap.active_smart_guides.is_empty()
	snap.end_pointer_event(true)
	snap.begin_pointer_event()
	snap.snap_point(Vector3(6.25, 0.0, 5.25), 0.5)
	var cleared := snap.active_smart_guides.is_empty()
	snap.end_pointer_event(true)
	_check("T4_transient_clear_on_leave", had_guide and cleared, "had=%s cleared=%s" % [str(had_guide), str(cleared)])

	# T5: Sloped edge Extension outside rotated Box B.
	var edge_dir: Vector3 = (box_b.global_transform.basis.x).normalized()
	var corner_pos: Vector3 = box_b.global_transform * Vector3(2.0, 0.0, 1.0)
	var ext_target := corner_pos + edge_dir * 3.0 + Vector3(0.0, 0.0, 0.08)
	var r5 := snap.evaluate_smart_guides(ext_target, ["box_a"])
	var g5: Array = r5.get("guides", [])
	_check(
		"T5_sloped_edge_extension",
		not r5.is_empty() and g5.size() == 1 and str(g5[0]["kind"]) == "extension" and str(g5[0]["color_role"]) == "edge",
		"r5=%s" % str(r5)
	)

	# T6: Sloped edge Perpendicular 90 deg from Box B midpoint.
	var edge_mid: Vector3 = box_b.global_transform * Vector3(0.0, 0.0, 1.0)
	var edge_perp: Vector3 = (box_b.global_transform.basis.z).normalized()
	var perp_probe := edge_mid + edge_perp * 2.5 + edge_dir * 0.06
	var r6 := snap.evaluate_smart_guides(perp_probe, ["box_a"])
	var g6: Array = r6.get("guides", [])
	_check(
		"T6_sloped_edge_perpendicular",
		not r6.is_empty() and g6.size() == 1 and str(g6[0]["kind"]) == "perpendicular" and str(g6[0]["color_role"]) == "edge",
		"r6=%s" % str(r6)
	)

	# T7: Sloped edge Parallel with anchor point (kept off Box B's midpoint perp ray).
	var anchor := Vector3(10.8, 0.0, 6.0)
	var para_probe := anchor + edge_dir * 3.0 + edge_perp * 0.04
	var r7 := snap.evaluate_smart_guides(para_probe, ["box_a"], Transform3D.IDENTITY, anchor)
	var g7: Array = r7.get("guides", [])
	_check(
		"T7_sloped_edge_parallel",
		not r7.is_empty() and g7.size() == 1 and str(g7[0]["kind"]) == "parallel" and g7[0].has("ref_a") and g7[0].has("ref_b"),
		"r7=%s" % str(r7)
	)

	# T8: Side-face custom plane_frame aligns along local U/V axes.
	var wall_frame := Transform3D(Basis(Vector3.RIGHT, Vector3.BACK, Vector3.DOWN), Vector3(0.0, 0.0, 1.0))
	var wall_probe := wall_frame * Vector3(2.05, 0.0, -5.0)
	var r8 := snap.evaluate_smart_guides(wall_probe, ["box_b"], wall_frame, null)
	var ok_wall := not r8.is_empty() and (r8["guides"] as Array).size() >= 1
	_check("T8_side_face_local_frame_align", ok_wall, "r8=%s" % str(r8))

	# T9: draw_smart_guides safely handles empty/populated guides with no errors.
	var ctrl := Control.new()
	var cam := Camera3D.new()
	get_root().add_child(ctrl)
	get_root().add_child(cam)
	snap.active_smart_guides = g7
	HFPluginSnapFeedbackType.draw_smart_guides(ctrl, cam, snap, true)
	var clipped := HFPluginSnapFeedbackType._clip_segment_to_camera(cam, Vector3(0, 0, -5), Vector3(0, 0, 5))
	_check("T9_draw_and_clip_safe", clipped.size() == 2)

	cam.free()
	ctrl.free()
	lroot.free()
	quit(1 if _failed > 0 else 0)
