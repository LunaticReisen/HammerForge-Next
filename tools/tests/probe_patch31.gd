@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const MaterialManagerType = preload("res://addons/hammerforge/material_manager.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushType = preload("res://addons/hammerforge/brush_instance.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
const HFCommandRegistryType = preload("res://addons/hammerforge/hf_command_registry.gd")
const HFPluginCommandsType = preload("res://addons/hammerforge/plugin_commands.gd")

var _fails: Array[String] = []


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[PASS] ", label)
	else:
		print("[FAIL] ", label)
		_fails.append(label)


func _init() -> void:
	call_deferred("_run")


class MockBevelDock extends RefCounted:
	var called := false
	func _on_bevel_edge() -> void:
		called = true


class MockBevelPlugin extends RefCounted:
	var active_root: Node = null
	var dock := MockBevelDock.new()
	var hf_selection: Array = []
	var bevel_started := false
	func _get_level_root() -> Node:
		return active_root
	func _show_coach_mark_for_action(_a: String) -> void:
		pass
	func _prepare_tool_transition(_r: Node) -> void:
		pass
	func start_bevel_tool(_r: Node) -> void:
		bevel_started = true


func _run() -> void:
	var rel := HFVersionType.release(true)
	var exp_disp := "%s-%s" % [rel, HFVersionType.DEV_BUILD] if HFVersionType.DEV_BUILD != "" else rel
	_check(HFVersionType.display(true) == exp_disp, "T1.1 HFVersion.display() is %s" % exp_disp)

	# Prepare temp resources inside user://
	var tmp_dir := "user://hf_p31_mat_test"
	var abs_dir := ProjectSettings.globalize_path(tmp_dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var p0 := "%s/mat_a.tres" % tmp_dir
	var p1_missing := "%s/mat_deleted.tres" % tmp_dir
	var p2 := "%s/mat_c.tres" % tmp_dir
	var m0 := StandardMaterial3D.new()
	m0.resource_name = "MatA"
	ResourceSaver.save(m0, p0)
	var m2 := StandardMaterial3D.new()
	m2.resource_name = "MatC"
	ResourceSaver.save(m2, p2)

	# T2.1: Recover via material_paths mirror when Godot clears typed Array[Material]
	var mm := MaterialManagerType.new()
	mm.material_paths = PackedStringArray([p0, p1_missing, p2])
	mm.materials = []
	var rec_a := mm.recover_missing_materials("")
	_check(
		int(rec_a.get("recovered", 0)) == 2
		and mm.materials.size() == 3
		and mm.materials[0] != null
		and mm.materials[1] == null
		and mm.materials[2] != null
		and (rec_a.get("missing", PackedStringArray()) as PackedStringArray).size() == 1,
		"T2.1 material_paths recovery restores slots 0 & 2 and leaves deleted slot 1 null without shifting"
	)
	mm.free()

	# T2.2: Legacy .tscn fallback parsing when both materials and material_paths are empty
	var tscn_path := "%s/legacy_scene.tscn" % tmp_dir
	var tscn_text := (
		'[gd_scene format=3]\n'
		+ '[ext_resource type="Material" path="%s" id="m0"]\n' % p0
		+ '[ext_resource type="Material" path="%s" id="m1"]\n' % p1_missing
		+ '[ext_resource type="Material" path="%s" id="m2"]\n' % p2
		+ '[node name="MaterialManager" type="Node" parent="LevelRoot"]\n'
		+ 'materials = Array[Material]([ExtResource("m0"), ExtResource("m1"), ExtResource("m2")])\n'
		+ '[node name="Next" type="Node"]\n'
	)
	var fa := FileAccess.open(tscn_path, FileAccess.WRITE)
	fa.store_string(tscn_text)
	fa.close()

	var mm2 := MaterialManagerType.new()
	var rec_b := mm2.recover_missing_materials(tscn_path)
	_check(
		str(rec_b.get("source", "")) == "tscn_fallback"
		and int(rec_b.get("recovered", 0)) == 2
		and mm2.materials.size() == 3
		and mm2.materials[0] != null
		and mm2.materials[1] == null
		and mm2.materials[2] != null
		and mm2.material_paths.size() == 3
		and mm2.material_paths[2] == p2,
		"T2.2 Legacy .tscn text fallback recovers surviving slots, leaves missing null, and populates material_paths"
	)
	mm2.free()

	# T2.3: Safety lock — existing brushes must never get overwritten with 150 arrow prototypes
	var lr := LevelRootType.new()
	get_root().add_child(lr)
	if lr.draft_brushes_node == null:
		lr._ready()
	var dummy_brush := DraftBrushType.new()
	lr.draft_brushes_node.add_child(dummy_brush)
	lr.material_manager.materials.clear()
	lr.material_manager.material_paths = PackedStringArray()
	lr._setup_material_manager()
	_check(
		lr.material_manager.materials.is_empty(),
		"T2.3 Safety lock prevents prototype auto-load on a level that already has brushes"
	)
	lr.queue_free()

	# T2.4: Auto-cleanup never deletes persisted .tres files
	var draft_bm := HFBlendMaterialHelperType.create_blend_material("", [], true)
	var saved_path := "%s/blend_mat_88.tres" % tmp_dir
	var saved_bm := HFBlendMaterialHelperType.create_blend_material(saved_path, [], false)
	_check(
		HFBlendMaterialHelperType.should_auto_cleanup(draft_bm, 0, false)
		and not HFBlendMaterialHelperType.should_auto_cleanup(saved_bm, 0, false),
		"T2.4 Auto-cleanup removes unsaved drafts only and NEVER auto-deletes persisted .tres files"
	)

	# T3.1: bevel_edge command is registered in HFCommandRegistry and dispatches cleanly
	_check(HFCommandRegistryType.dispatches("bevel_edge"), "T3.1 HFCommandRegistry dispatches 'bevel_edge'")
	var mp := MockBevelPlugin.new()
	HFPluginCommandsType.execute(mp, "bevel_edge")
	_check(
		mp.bevel_started or mp.dock.called,
		"T3.2 HFPluginCommands.execute('bevel_edge') dispatches to bevel handler"
	)

	# Cleanup temp files
	for fp in [p0, p2, tscn_path, saved_path]:
		var afp := ProjectSettings.globalize_path(fp)
		if FileAccess.file_exists(afp):
			DirAccess.remove_absolute(afp)
		if FileAccess.file_exists(afp + ".uid"):
			DirAccess.remove_absolute(afp + ".uid")
	if DirAccess.dir_exists_absolute(abs_dir):
		DirAccess.remove_absolute(abs_dir)

	await process_frame
	if _fails.is_empty():
		print("ALL PATCH 31 PROBES PASSED")
		quit(0)
	else:
		print("PATCH 31 PROBE FAILURES: ", _fails)
		quit(1)
