extends SceneTree
## Probe: Patch 15 regression checks (AME-159 orphan ghost meshes & overlay hot-reload guard).

const HFSubtractPreviewType = preload("res://addons/hammerforge/systems/hf_subtract_preview.gd")
const HFPluginOverlaysType = preload("res://addons/hammerforge/plugin_overlays.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")

var _failed := 0


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("ok   ", label)
	else:
		_failed += 1
		print("FAIL ", label, "  ", detail)


class _DummyPlugin extends RefCounted:
	var _viewport_overlay_host: Control = null
	var _context_toolbar: Control = null
	var _viewport_corner_bar: Control = null
	var _build_left_rail = null
	var _viewport_toast = null
	var _quick_place_popup = null
	var _hotkey_palette = null
	var _quick_property = null
	var _coach_marks = null
	var _operation_replay = null
	var _radial_menu = null
	var _adjust_last_panel = null
	var _command_line_overlay = null


class _DummyLevelRoot extends Node3D:
	var draft_brushes_node: Node3D = null
	var pending_node: Node3D = null
	var visgroup_system = null


func _init() -> void:
	_run()
	quit(1 if _failed > 0 else 0)


func _run() -> void:
	# T1: stale SubtractPreview container & CarvePreviewCSG purged on enable
	var lroot := _DummyLevelRoot.new()
	lroot.draft_brushes_node = Node3D.new()
	lroot.add_child(lroot.draft_brushes_node)
	lroot.pending_node = Node3D.new()
	lroot.add_child(lroot.pending_node)
	get_root().add_child(lroot)

	var stale_cont := Node3D.new()
	stale_cont.name = "SubtractPreview"
	var stale_ghost := MeshInstance3D.new()
	stale_ghost.name = "Carved_999"
	stale_cont.add_child(stale_ghost)
	lroot.add_child(stale_cont)

	var stale_csg := CSGCombiner3D.new()
	stale_csg.name = "CarvePreviewCSG"
	lroot.add_child(stale_csg)

	var sp := HFSubtractPreviewType.new(lroot)
	sp.set_enabled(true)
	var sp_containers := 0
	var csg_left := 0
	for c in lroot.get_children():
		if str(c.name).begins_with("SubtractPreview"):
			sp_containers += 1
		if str(c.name).begins_with("CarvePreviewCSG"):
			csg_left += 1
	_check(
		"T1_stale_subtract_container_purged",
		sp_containers == 1
		and csg_left == 0
		and not is_instance_valid(stale_ghost)
		and not is_instance_valid(stale_csg)
		and sp._preview_container.owner == null,
		"containers=%d csg=%d" % [sp_containers, csg_left]
	)

	# T2: brush removed from tree mid-CSG (still valid before frame end) must NOT be captured
	var brush := DraftBrushType.new()
	brush.shape = DraftBrushType.BrushShape.CYLINDER
	brush.size = Vector3(2, 2, 2)
	lroot.draft_brushes_node.add_child(brush)
	var comb := CSGCombiner3D.new()
	comb.name = "CarvePreviewCSG"
	comb.set_meta(HFSubtractPreviewType.CSG_SCRATCH_META, true)
	lroot.add_child(comb)
	sp._csg_scratch.append({"combiner": comb, "brush": brush, "sig": "test", "retries": 0})
	lroot.draft_brushes_node.remove_child(brush)
	brush.queue_free()
	sp._capture_csg_results()
	_check(
		"T2_deleted_brush_mid_csg_not_captured",
		sp._carved_cache.is_empty()
		and sp._preview_container.get_child_count() == 0
		and not is_instance_valid(comb)
	)

	# T3: live cached entry evicted immediately on _on_brush_event when brush leaves tree
	var live_b := DraftBrushType.new()
	live_b.shape = DraftBrushType.BrushShape.BOX
	live_b.size = Vector3(2, 2, 2)
	lroot.draft_brushes_node.add_child(live_b)
	var live_mi := MeshInstance3D.new()
	live_mi.name = "Carved_live"
	sp._preview_container.add_child(live_mi)
	sp._carved_cache[live_b.get_instance_id()] = {"brush": live_b, "sig": "s", "mesh_inst": live_mi}
	lroot.draft_brushes_node.remove_child(live_b)
	sp._on_brush_event()
	_check(
		"T3_deleted_brush_evicted_immediately",
		sp._carved_cache.is_empty()
		and sp._preview_container.get_child_count() == 0
		and not is_instance_valid(live_mi)
	)
	live_b.free()
	sp.destroy()
	lroot.queue_free()

	# T4: plugin_overlays hot-reload guard with legacy Vector2 meta
	var host := Control.new()
	host.size = Vector2(1280, 720)
	get_root().add_child(host)
	var bar := Control.new()
	bar.custom_minimum_size = Vector2(200, 32)
	host.add_child(bar)
	var p := _DummyPlugin.new()
	p._viewport_overlay_host = host
	p._context_toolbar = bar
	bar.set_meta(HFPluginOverlaysType.OVERLAY_PLACED_SIZE_META, Vector2(100, 30))
	HFPluginOverlaysType.refresh_viewport_overlay_placement(p)
	var new_meta: Variant = bar.get_meta(HFPluginOverlaysType.OVERLAY_PLACED_SIZE_META)
	_check("T4_overlays_vector2_meta_hot_reload_safe", new_meta is Vector3, "got %s" % [new_meta])
	host.queue_free()
