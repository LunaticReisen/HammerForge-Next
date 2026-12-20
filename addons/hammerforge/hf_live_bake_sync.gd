@tool
extends RefCounted
## Eliminates Z-fighting between DraftBrushes and BakedGeometry in the editor by
## hiding covered draft meshes via `transparency = 1.0` (preserving ray picking,
## selection outlines, and gizmos), while revealing edited/dirty brushes live.

const HFBakeSystemType = preload("systems/hf_bake_system.gd")
const ORIG_SHADOW_META := &"_hf_orig_cast_shadow"


static func sync_display(
	root: Node, live_sync_enabled: bool, active_preview_brush: Node = null
) -> void:
	if root == null or not is_instance_valid(root):
		return
	var baked: Node3D = root.get("baked_container") as Node3D
	var has_baked := baked != null and is_instance_valid(baked) and baked.is_inside_tree()
	var brushes: Array = root.get_all_draft_brushes() if root.has_method("get_all_draft_brushes") else []

	if not has_baked:
		for brush in brushes:
			_set_brush_mesh_hidden(brush, false)
		return

	if not live_sync_enabled:
		baked.visible = false
		for brush in brushes:
			_set_brush_mesh_hidden(brush, false)
		return

	baked.visible = true
	var baked_ids: Dictionary = {}
	if baked.has_meta(HFBakeSystemType.BAKED_BRUSH_IDS_META):
		var raw_ids = baked.get_meta(HFBakeSystemType.BAKED_BRUSH_IDS_META)
		if raw_ids is Array or raw_ids is PackedStringArray:
			for item in raw_ids:
				baked_ids[str(item)] = true

	var dirty_raw = root.get("_dirty_brush_ids")
	var dirty_ids: Dictionary = dirty_raw if dirty_raw is Dictionary else {}
	var preview_brush = root.get("preview_brush")

	for brush in brushes:
		if brush == null or not is_instance_valid(brush):
			continue
		var bid := str(brush.get("brush_id"))
		var is_dirty: bool = dirty_ids.has(bid)
		var is_pending: bool = bool(brush.is_pending_cut()) if brush.has_method("is_pending_cut") else false
		var is_live_edit: bool = (
			(brush == preview_brush)
			or (brush == active_preview_brush)
			or is_pending
		)
		var covered: bool = (
			not is_dirty
			and not is_live_edit
			and (baked_ids.is_empty() or baked_ids.has(bid))
		)
		_set_brush_mesh_hidden(brush, covered)


static func _set_brush_mesh_hidden(brush: Node, hidden: bool) -> void:
	if brush == null or not is_instance_valid(brush):
		return
	var mesh_inst := brush.get("mesh_instance") as GeometryInstance3D
	if mesh_inst == null or not is_instance_valid(mesh_inst):
		return
	if hidden:
		brush.set_meta(&"hf_live_bake_hidden", true)
		if not mesh_inst.has_meta(ORIG_SHADOW_META):
			mesh_inst.set_meta(ORIG_SHADOW_META, int(mesh_inst.cast_shadow))
		if not is_equal_approx(mesh_inst.transparency, 1.0):
			mesh_inst.transparency = 1.0
		if mesh_inst.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	else:
		if brush.has_meta(&"hf_live_bake_hidden"):
			brush.remove_meta(&"hf_live_bake_hidden")
		var base_t := 0.0
		if brush.has_method("get_base_draft_transparency"):
			base_t = float(brush.call("get_base_draft_transparency"))
		if not is_equal_approx(mesh_inst.transparency, base_t):
			mesh_inst.transparency = base_t
		if mesh_inst.has_meta(ORIG_SHADOW_META):
			var orig := int(mesh_inst.get_meta(ORIG_SHADOW_META))
			if int(mesh_inst.cast_shadow) != orig:
				mesh_inst.cast_shadow = orig as GeometryInstance3D.ShadowCastingSetting


static func is_editor_interacting(dock: Object, root: Node) -> bool:
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return true
	if root != null and is_instance_valid(root):
		var inp = root.get("input_state")
		if inp != null:
			if inp.has_method("is_dragging") and inp.is_dragging():
				return true
			if inp.has_method("is_extruding") and inp.is_extruding():
				return true
	if dock != null and is_instance_valid(dock):
		var plugin = dock.get("_plugin")
		if plugin != null and is_instance_valid(plugin):
			if bool(plugin.get("_vertex_drag_active")):
				return true
			if plugin.has_method("_brush_gizmo_action_active") and plugin._brush_gizmo_action_active():
				return true
	return false


static func sync_baked_lock(root: Node, locked: bool) -> void:
	if root == null or not is_instance_valid(root):
		return
	var baked: Node3D = root.get("baked_container") as Node3D
	if baked == null or not is_instance_valid(baked):
		baked = root.get_node_or_null(NodePath(HFBakeSystemType.BAKED_CONTAINER_NAME)) as Node3D
	if baked == null or not is_instance_valid(baked):
		return
	if locked:
		baked.set_meta("_edit_group_", true)
	elif baked.has_meta("_edit_group_"):
		baked.remove_meta("_edit_group_")
	_apply_lock_recursive(baked, locked)


static func _apply_lock_recursive(node: Node, locked: bool) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node is Node3D:
		if locked:
			node.set_meta("_edit_lock_", true)
		elif node.has_meta("_edit_lock_"):
			node.remove_meta("_edit_lock_")
	for child in node.get_children():
		_apply_lock_recursive(child, locked)
