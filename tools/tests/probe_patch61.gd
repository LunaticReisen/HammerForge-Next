@tool
extends SceneTree

const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")
const HFBrushSystemType = preload("res://addons/hammerforge/systems/hf_brush_system.gd")
const FaceDataType = preload("res://addons/hammerforge/face_data.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
		print("PASS: " + label)
	else:
		_failed += 1
		printerr("FAIL: " + label)
		print("FAIL: " + label)


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var s := f.get_as_text()
	f.close()
	return s


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_check(HFVersionType.DEV_BUILD == "p61", "HFVersion.DEV_BUILD == p61")

	var tb_src := _read_text("res://addons/hammerforge/ui/hf_context_toolbar.gd")
	_check(not tb_src.contains("FaceMergeBtn"), "FaceMergeBtn removed from hf_context_toolbar.gd")

	var ctx_src := _read_text("res://addons/hammerforge/ui/hf_viewport_context_menu.gd")
	_check(not ctx_src.contains("_ID_MERGE_FACES"), "_ID_MERGE_FACES removed from hf_viewport_context_menu.gd")
	_check(not ctx_src.contains("\"Merge Faces\""), "Merge Faces item removed from hf_viewport_context_menu.gd")

	var cmd_src := _read_text("res://addons/hammerforge/hf_command_registry.gd")
	_check(not cmd_src.contains("\"id\": \"merge_faces\""), "merge_faces removed from hf_command_registry.gd")

	var ir_src := _read_text("res://addons/hammerforge/plugin_input_router.gd")
	_check(not ir_src.contains("\"merge_faces\""), "merge_faces shortcut dispatch removed from plugin_input_router.gd")

	# Ensure underlying merge_coplanar_face_group is preserved for Vertex/Edge Ctrl+X
	var vs_src := _read_text("res://addons/hammerforge/systems/hf_vertex_system.gd")
	_check(vs_src.contains("merge_coplanar_face_group"), "hf_vertex_system.gd still reuses merge_coplanar_face_group")

	var f1 := FaceDataType.new()
	f1.local_verts = PackedVector3Array([
		Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0)
	])
	f1.ensure_geometry()
	var f2 := FaceDataType.new()
	f2.local_verts = PackedVector3Array([
		Vector3(1, 0, 0), Vector3(2, 0, 0), Vector3(2, 1, 0), Vector3(1, 1, 0)
	])
	f2.ensure_geometry()
	var merged: FaceData = HFBrushSystemType.merge_coplanar_face_group([f1, f2])
	_check(merged != null and merged.local_verts.size() == 4, "Underlying HFBrushSystem.merge_coplanar_face_group still merges 2 adjacent coplanar quads")

	print("SUMMARY: passed=%d failed=%d" % [_passed, _failed])
	quit(1 if _failed > 0 else 0)
