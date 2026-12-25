@tool
extends SceneTree
## Patch 65 regression probe (v0.3.2-p65):
## - Blend recipe slot edit / undo no longer rebuilds all scene brushes (no Cut Box flicker)
## - HFFaceSelectionOverlay.set_fill_suppressed() hides 3D fill while preserving 2D outline entries
## - Default un-customized face fill alpha softened (<= 0.25)
## - HFContextToolbar Face section has FaceOutlineOnlyBtn toggle

const LevelRootScript = preload("res://addons/hammerforge/level_root.gd")
const DraftBrushScript = preload("res://addons/hammerforge/brush_instance.gd")
const HFFaceSelectionOverlayScript = preload("res://addons/hammerforge/hf_face_selection_overlay.gd")
const HFContextToolbarScript = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFVersionScript = preload("res://addons/hammerforge/hf_version.gd")

var _pass := 0
var _fail := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("[PASS] ", msg)
	else:
		_fail += 1
		print("[FAIL] ", msg)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_check(HFVersionScript.DEV_BUILD == "p65", "HFVersion.DEV_BUILD == p65")

	# 1. Verify plugin.gd removed full-level rebuild_preview() loops from blend recipe handlers
	var plugin_txt := FileAccess.get_file_as_string("res://addons/hammerforge/plugin.gd")
	var slot_idx := plugin_txt.find("func _on_blend_slot_changed(")
	var undo_idx := plugin_txt.find("func _on_context_toggle_operation(")
	var blend_block := plugin_txt.substr(slot_idx, undo_idx - slot_idx) if (slot_idx >= 0 and undo_idx > slot_idx) else ""
	_check(blend_block != "" and not blend_block.contains("rebuild_preview()"), "Blend slot change & undo handlers do not rebuild brush meshes")
	_check(plugin_txt.contains("func _is_mouse_over_uv_panel()"), "plugin.gd implements _is_mouse_over_uv_panel()")
	_check(plugin_txt.contains("func _sync_face_highlight_suppression()"), "plugin.gd implements _sync_face_highlight_suppression()")

	# 2. HFFaceSelectionOverlay fill suppression keeps _entries intact
	var host := Node3D.new()
	get_root().add_child(host)
	var level_root: Node3D = LevelRootScript.new()
	host.add_child(level_root)
	await process_frame

	var b: Node3D = DraftBrushScript.new()
	b.shape = DraftBrushScript.BrushShape.BOX
	b.size = Vector3(2.0, 2.0, 2.0)
	b.brush_id = level_root._next_brush_id()
	level_root.draft_brushes_node.add_child(b)
	b.rebuild_preview()
	await process_frame

	level_root.face_selection = {b.brush_id: [0]}
	var ov = HFFaceSelectionOverlayScript.new()
	ov.watch(level_root)
	await process_frame
	var mi: MeshInstance3D = ov.get_mesh_instance()
	_check(mi != null and mi.visible and ov.get_entries().size() == 1, "Overlay shows 3D fill with 1 entry by default")
	ov.set_fill_suppressed(true)
	_check(mi != null and not mi.visible and ov.get_entries().size() == 1, "set_fill_suppressed(true) hides 3D fill while keeping 2D outline entries")
	ov.set_fill_suppressed(false)
	_check(mi != null and mi.visible, "set_fill_suppressed(false) restores 3D fill visibility")
	ov.reset()

	# 3. Default fill alpha softened
	var ov_txt := FileAccess.get_file_as_string("res://addons/hammerforge/hf_face_selection_overlay.gd")
	_check(ov_txt.contains("Color(1.0, 0.78, 0.20, 0.24)"), "Default face fill alpha softened to 0.24")

	# 4. FaceOutlineOnlyBtn exists in Face HUD
	var tb: Control = HFContextToolbarScript.new()
	host.add_child(tb)
	await process_frame
	var obtn := tb.find_child("FaceOutlineOnlyBtn", true, false) as Button
	_check(obtn != null and obtn.toggle_mode, "FaceOutlineOnlyBtn toggle exists in Face context HUD")

	host.queue_free()
	await process_frame
	print("=== probe_patch65: %d/%d PASS ===" % [_pass, _pass + _fail])
	quit(0 if _fail == 0 else 1)
