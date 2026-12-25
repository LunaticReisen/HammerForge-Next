extends SceneTree

const LevelRootScript = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushScript = preload("res://addons/hammerforge/brush_instance.gd")
const HFUserPrefsScript = preload("res://addons/hammerforge/hf_user_prefs.gd")
const HFPrototypeTexturesScript = preload("res://addons/hammerforge/hf_prototype_textures.gd")
const HFVersionScript = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_passed += 1
		print("PASS: ", msg)
	else:
		_failed += 1
		push_error("FAIL: " + msg)
		print("FAIL: ", msg)


func _make_root() -> Node3D:
	var r: Node3D = LevelRootScript.new()
	get_root().add_child(r)
	if r.has_method("_ensure_systems"):
		r._ensure_systems()
	if r.get("material_manager") == null:
		r.material_manager = MaterialManager.new()
	if r.get("draft_brushes_node") == null:
		var d := Node3D.new()
		d.name = "DraftBrushes"
		r.add_child(d)
		r.draft_brushes_node = d
	return r


func _init() -> void:
	call_deferred("_run_all")


func _run_all() -> void:
	_check(HFVersionScript.DEV_BUILD == "p55", "HFVersion.DEV_BUILD == p55")

	var expected_path := HFPrototypeTexturesScript.get_material_path("checker", "grey")

	# T1: default enabled fallback grey grid when active_material == null
	var r1 := _make_root()
	r1.active_material = null
	r1.new_brush_fallback_grid = true
	r1.new_brush_default_nodraw = false
	var info1 := {
		"shape": DraftBrushScript.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3.ZERO,
		"operation": CSGShape3D.OPERATION_UNION,
	}
	r1.brush_system.give_active_material(info1)
	_check(info1.has("material") and info1["material"] is Material, "T1: info has fallback material")
	var mat1: Material = info1.get("material", null) as Material
	_check(mat1 != null and mat1.resource_path == expected_path, "T1: fallback is proto_checker_grey.tres")
	_check(int(info1.get("material_idx", -1)) >= 0, "T1: material_idx registered in material_manager")
	var b1 = r1.create_brush_from_info(info1)
	_check(b1 != null, "T1: brush created")
	if b1 != null:
		var all_match := true
		if b1.faces.is_empty():
			b1.get_faces()
		for f in b1.faces:
			if f == null or int(f.material_idx) != int(info1["material_idx"]):
				all_match = false
				break
		_check(b1.faces.size() >= 6 and all_match, "T1: all brush faces carry fallback material_idx")
	r1.queue_free()

	# T2: disabled switch leaves info without material
	var r2 := _make_root()
	r2.active_material = null
	r2.new_brush_fallback_grid = false
	r2.new_brush_default_nodraw = false
	var info2 := {
		"shape": DraftBrushScript.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3.ZERO,
		"operation": CSGShape3D.OPERATION_UNION,
	}
	r2.brush_system.give_active_material(info2)
	_check(not info2.has("material"), "T2: disabled switch does not set info.material")
	_check(not info2.has("material_idx"), "T2: disabled switch does not set info.material_idx")
	r2.queue_free()

	# T3: active_material always takes priority over fallback
	var r3 := _make_root()
	var active_mat := StandardMaterial3D.new()
	active_mat.albedo_color = Color(0.9, 0.2, 0.2, 1.0)
	active_mat.resource_name = "test_active"
	r3.active_material = active_mat
	r3.new_brush_fallback_grid = true
	r3.new_brush_default_nodraw = false
	var info3 := {
		"shape": DraftBrushScript.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3.ZERO,
		"operation": CSGShape3D.OPERATION_UNION,
	}
	r3.brush_system.give_active_material(info3)
	_check(info3.get("material", null) == active_mat, "T3: active_material wins over fallback")
	_check(int(info3.get("material_idx", -1)) >= 0, "T3: active_material slot registered")
	r3.queue_free()

	# T4: new_brush_default_nodraw takes priority over fallback
	var r4 := _make_root()
	r4.active_material = null
	r4.new_brush_fallback_grid = true
	r4.new_brush_default_nodraw = true
	var info4 := {
		"shape": DraftBrushScript.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3.ZERO,
		"operation": CSGShape3D.OPERATION_UNION,
	}
	r4.brush_system.give_active_material(info4)
	_check(not info4.has("material"), "T4: default_nodraw skips fallback grid")
	var info4b := {
		"shape": DraftBrushScript.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3.ZERO,
		"operation": CSGShape3D.OPERATION_UNION,
		"default_nodraw": true,
	}
	r4.new_brush_default_nodraw = false
	r4.brush_system.give_active_material(info4b)
	_check(not info4b.has("material"), "T4b: info.default_nodraw skips fallback grid")
	r4.queue_free()

	# T5: subtraction cutter ignores fallback
	var r5 := _make_root()
	r5.active_material = null
	r5.new_brush_fallback_grid = true
	r5.new_brush_default_nodraw = false
	var info5 := {
		"shape": DraftBrushScript.BrushShape.BOX,
		"size": Vector3(2, 2, 2),
		"center": Vector3.ZERO,
		"operation": CSGShape3D.OPERATION_SUBTRACTION,
	}
	r5.brush_system.give_active_material(info5)
	_check(not info5.has("material"), "T5: subtraction brush ignores fallback grid")
	r5.queue_free()

	# T6: prefs default/schema, console controls entry, zh_CN translation
	var prefs = HFUserPrefsScript.new()
	_check(HFUserPrefsScript.SCHEMA.has("new_brush_fallback_grid"), "T6: SCHEMA has new_brush_fallback_grid")
	_check(bool(prefs.get_pref("new_brush_fallback_grid", false)) == true, "T6: default pref is true")
	var cc_text := FileAccess.get_file_as_string("res://addons/hammerforge/ui/hf_console_controls.gd")
	_check(cc_text.contains('"pref": "new_brush_fallback_grid"'), "T6: console controls exposes toggle")
	_check(cc_text.contains('pref_key == "new_brush_fallback_grid"'), "T6: console controls syncs to root")
	var po_text := FileAccess.get_file_as_string("res://addons/hammerforge/translations/zh_CN.po")
	_check(po_text.count('msgid "Fallback grey grid on new brushes"') == 1, "T6: zh_CN has single label msgid")
	_check(po_text.count('msgid "When no Active Material is selected, newly created solid brushes automatically use the built-in grey checker prototype material instead of untextured white."') == 1, "T6: zh_CN has single help msgid")

	print("RESULT probe_patch55: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
