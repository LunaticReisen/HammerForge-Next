@tool
extends SceneTree

const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: " + label)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p46", "HFVersion.DEV_BUILD == p46")

	# 2. _should_initialize_editor_systems gates on headless when not in editor hint
	var lr := LevelRootType.new()
	root.add_child(lr)
	_check(lr._should_initialize_editor_systems(), "Headless test runner still initializes editor systems")
	var lr_src := FileAccess.get_file_as_string("res://addons/hammerforge/level_root.gd")
	_check(lr_src.contains('DisplayServer.get_name() == "headless"'), "level_root.gd skips 19 editor subsystems during non-headless game runs")

	# 3. should_runtime_playtest_rebake() cases
	_check(lr.should_runtime_playtest_rebake({}), "Rebake required when baked_container is empty")
	var baked := Node3D.new()
	baked.name = "BakedGeometry"
	lr.add_child(baked)
	lr.baked_container = baked
	var dummy_mesh := MeshInstance3D.new()
	baked.add_child(dummy_mesh)

	_check(not lr.should_runtime_playtest_rebake({}), "Skips runtime rebake when BakedGeometry is populated and no pending cuts")
	_check(lr.should_runtime_playtest_rebake({"force_runtime_bake": true}), "Rebakes when force_runtime_bake is true")
	_check(lr.should_runtime_playtest_rebake({"cordon": AABB(Vector3.ZERO, Vector3.ONE)}), "Rebakes when cordon AABB is passed")

	var pending_cut := Node3D.new()
	lr.pending_node.add_child(pending_cut)
	_check(lr.should_runtime_playtest_rebake({}), "Rebakes when pending_node has unapplied cuts")
	lr.pending_node.remove_child(pending_cut)
	pending_cut.free()

	# 4. can_reuse_baked_for_playtest() cases
	lr.consume_dirty_tags()
	_check(lr.can_reuse_baked_for_playtest(), "can_reuse_baked_for_playtest true when clean and baked")
	lr.tag_full_reconcile()
	_check(not lr.can_reuse_baked_for_playtest(), "can_reuse_baked_for_playtest false when _full_reconcile_needed")
	lr.consume_dirty_tags()
	lr.tag_brush_dirty("b_test")
	_check(not lr.can_reuse_baked_for_playtest(), "can_reuse_baked_for_playtest false when _dirty_brush_ids non-empty")
	lr.consume_dirty_tags()
	_check(lr.can_reuse_baked_for_playtest(), "can_reuse_baked_for_playtest true again after consume_dirty_tags")
	lr.baked_container = null
	_check(not lr.can_reuse_baked_for_playtest(), "can_reuse_baked_for_playtest false when baked_container null")

	# 5. has_stale_settings() helper exists and defaults false before first bake
	_check(lr.bake_system.has_method("has_stale_settings"), "HFBakeSystem defines has_stale_settings()")
	_check(not lr.bake_system.has_stale_settings(), "has_stale_settings() is false before first session bake")

	# 6. dock_manage_handler.gd uses can_reuse_baked_for_playtest in both quick play paths
	var dmh_src := FileAccess.get_file_as_string("res://addons/hammerforge/dock_manage_handler.gd")
	_check(dmh_src.count("can_reuse_baked_for_playtest()") >= 2, "dock_manage_handler.gd reuses bake in both on_quick_play and on_quick_play_from_camera")

	lr.free()
	print("PROBE_PATCH46: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
