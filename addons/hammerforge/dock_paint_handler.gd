@tool
class_name HFDockPaintHandler
extends RefCounted
## Deprecated 2D Floor Paint / Heightmap / Scatter / Sculpt handler stubs.
## Material Browser, 4-channel Blend Materials, Surface Paint, and UV tools
## remain active in dock.gd and ui/paint_tab_builder.gd.


static func on_paint_layer_selected(_dock: Object, _index: int) -> void:
	pass


static func on_paint_layer_add(_dock: Object) -> void:
	pass


static func on_paint_layer_rename(_dock: Object) -> void:
	pass


static func on_paint_layer_rename_confirmed(_dock: Object, _idx: int, _new_name: String) -> void:
	pass


static func on_paint_layer_remove(_dock: Object) -> void:
	pass


static func on_heightmap_import(_dock: Object) -> void:
	pass


static func on_heightmap_import_selected(_dock: Object, _path: String) -> void:
	pass


static func on_heightmap_generate(_dock: Object) -> void:
	pass


static func on_heightmap_convert(_dock: Object) -> void:
	pass


static func on_scatter_mesh_pick(_dock: Object) -> void:
	pass


static func build_scatter_settings(_dock: Object) -> Variant:
	return null


static func get_active_paint_layer(_dock: Object) -> Node:
	return null


static func on_scatter_preview(_dock: Object) -> void:
	pass


static func on_scatter_commit(_dock: Object) -> void:
	pass


static func on_scatter_clear(_dock: Object) -> void:
	pass


static func scatter_clear_preview(_dock: Object) -> void:
	pass


static func on_sculpt_tool_toggled(_dock: Object, _pressed: bool, _tool_id: int) -> void:
	pass


static func clear_terrain_brush_mode(_dock: Object) -> void:
	pass


static func on_sculpt_strength_changed(_dock: Object, _value: float) -> void:
	pass


static func on_sculpt_radius_changed(_dock: Object, _value: float) -> void:
	pass


static func on_sculpt_falloff_changed(_dock: Object, _value: float) -> void:
	pass


static func on_height_scale_changed(_dock: Object, _value: float) -> void:
	pass


static func on_layer_y_changed(_dock: Object, _value: float) -> void:
	pass


static func refresh_layer_spins(_dock: Object) -> void:
	pass


static func on_blend_strength_changed(_dock: Object, _value: float) -> void:
	pass


static func on_region_enable_toggled(_dock: Object, _enabled: bool) -> void:
	pass


static func on_region_size_changed(_dock: Object, _value: float) -> void:
	pass


static func on_region_radius_changed(_dock: Object, _value: float) -> void:
	pass


static func on_region_memory_changed(_dock: Object, _value: float) -> void:
	pass


static func on_region_grid_toggled(_dock: Object, _enabled: bool) -> void:
	pass


static func on_blend_slot_selected(_dock: Object, _index: int) -> void:
	pass


static func on_terrain_slot_pressed(_dock: Object, _slot: int) -> void:
	pass


static func on_terrain_slot_texture_selected(_dock: Object, _path: String) -> void:
	pass


static func on_terrain_slot_scale_changed(_dock: Object, _value: float, _slot: int) -> void:
	pass


static func refresh_terrain_slots(_dock: Object) -> void:
	pass


static func terrain_slot_label(path: String) -> String:
	if path == "":
		return "Texture..."
	return path.get_file()


static func set_terrain_slot_controls_enabled(dock: Object, enabled: bool) -> void:
	if dock == null:
		return
	for button in dock.terrain_slot_buttons:
		if button:
			button.disabled = not enabled
	for spin in dock.terrain_slot_scales:
		if spin:
			if spin is SpinBox:
				(spin as SpinBox).editable = enabled
			else:
				spin.set("read_only", not enabled)
