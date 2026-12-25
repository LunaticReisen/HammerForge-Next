@tool
extends RefCounted
## Eliminates Z-fighting between DraftBrushes and BakedGeometry in the editor by
## hiding covered draft meshes via `transparency = 1.0` (preserving ray picking,
## selection outlines, and gizmos), while revealing edited/dirty brushes live.

const HFBakeSystemType = preload("systems/hf_bake_system.gd")
const HFBrushEntityType = preload("hf_brush_entity.gd")
@warning_ignore_start("shadowed_global_identifier")
const DraftBrush = preload("brush_instance.gd")
@warning_ignore_restore("shadowed_global_identifier")
const ORIG_SHADOW_META := &"_hf_orig_cast_shadow"

## View filter keys that hide brush geometry (requiring DraftBrushes view while active).
const BRUSH_FILTER_KEYS := [
	"world",
	"cut",
	"clip",
	"trigger",
	"playerclip",
	"monsterclip",
	"sky",
	"water",
	"ladder",
	"breakable",
	"zone",
	"reverb",
	"brush_entity",
	"structure",
	"prefab",
	"hidden_faces",
]


static func _baked_structural_brushes(root: Node) -> Array:
	var out: Array = []
	if root == null or not is_instance_valid(root):
		return out
	var brushes: Array = root.get_all_draft_brushes() if root.has_method("get_all_draft_brushes") else []
	var baked: Node3D = root.get("baked_container") as Node3D
	var baked_ids := {}
	if baked != null and is_instance_valid(baked) and baked.has_meta(HFBakeSystemType.BAKED_BRUSH_IDS_META):
		var raw = baked.get_meta(HFBakeSystemType.BAKED_BRUSH_IDS_META)
		if raw is Array or raw is PackedStringArray:
			for item in raw:
				baked_ids[str(item)] = true
	for b in brushes:
		if b == null or not is_instance_valid(b):
			continue
		if HFBrushEntityType.is_volume(b):
			continue
		var bid := str(b.get("brush_id"))
		if not baked_ids.is_empty() and not baked_ids.has(bid):
			continue
		out.append(b)
	return out


static func override_reason(root: Node) -> String:
	if root == null or not is_instance_valid(root):
		return ""
	if bool(root.get_meta(&"_hf_blend_paint_active", false)):
		return "blend"
	var vs = root.get("visgroup_system")
	if vs != null and is_instance_valid(vs):
		var structural := _baked_structural_brushes(root)
		if vs.has_method("view_hidden_nodes"):
			var hidden_nodes: Array = vs.view_hidden_nodes()
			if not hidden_nodes.is_empty():
				for b in structural:
					if hidden_nodes.has(b):
						return "hide"
		if vs.has_method("is_isolating") and bool(vs.is_isolating()):
			for b in structural:
				if vs.has_method("shown_ignoring_view_filters"):
					if not bool(vs.shown_ignoring_view_filters(b)):
						return "isolate"
				elif not bool(b.visible):
					return "isolate"
		if vs.has_method("get_visgroup_names") and vs.has_method("is_visgroup_visible"):
			var any_vg_hidden := false
			for vg_name in vs.get_visgroup_names():
				if not bool(vs.is_visgroup_visible(vg_name)):
					any_vg_hidden = true
					break
			if any_vg_hidden and vs.has_method("is_hidden_by_visgroups"):
				for b in structural:
					if bool(vs.is_hidden_by_visgroups(b)):
						return "visgroup"
	var filters: Variant = root.get("view_filters")
	if filters is Dictionary and not (filters as Dictionary).is_empty():
		var fd := filters as Dictionary
		for key in fd.keys():
			var ks := str(key)
			if BRUSH_FILTER_KEYS.has(ks) or ks.begins_with("brush_entity:"):
				return "filter"
	return ""


static func has_visibility_override(root: Node) -> bool:
	return override_reason(root) != ""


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
		_sync_aux_systems(root)
		return

	if not live_sync_enabled:
		baked.visible = false
		for brush in brushes:
			_set_brush_mesh_hidden(brush, false)
		_sync_aux_systems(root)
		return

	if has_visibility_override(root):
		baked.visible = false
		for brush in brushes:
			_set_brush_mesh_hidden(brush, false)
		_sync_aux_systems(root)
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

	var pending_aabbs: Array[AABB] = []
	for brush in brushes:
		if brush == null or not is_instance_valid(brush) or not (brush is DraftBrush):
			continue
		if brush.has_method("is_pending_cut") and bool(brush.is_pending_cut()):
			var db := brush as DraftBrush
			var xf: Transform3D = db.global_transform if db.is_inside_tree() else db.transform
			pending_aabbs.append(HFBakeSystemType.brush_world_aabb(db, xf).grow(0.001))

	for brush in brushes:
		if brush == null or not is_instance_valid(brush):
			continue
		var bid := str(brush.get("brush_id"))
		var is_dirty: bool = dirty_ids.has(bid)
		var is_pending: bool = bool(brush.is_pending_cut()) if brush.has_method("is_pending_cut") else false
		var hits_pending := false
		if not is_pending and not pending_aabbs.is_empty() and brush is DraftBrush and not HFBrushEntityType.is_volume(brush):
			var db := brush as DraftBrush
			var xf: Transform3D = db.global_transform if db.is_inside_tree() else db.transform
			var b_aabb := HFBakeSystemType.brush_world_aabb(db, xf)
			for p_aabb in pending_aabbs:
				if b_aabb.intersects(p_aabb):
					hits_pending = true
					break
		var is_live_edit: bool = (
			(brush == preview_brush)
			or (brush == active_preview_brush)
			or is_pending
			or hits_pending
		)
		var covered: bool = (
			not is_dirty
			and not is_live_edit
			and (baked_ids.is_empty() or baked_ids.has(bid))
		)
		_set_brush_mesh_hidden(brush, covered)

	_sync_aux_systems(root)


static func _sync_aux_systems(root: Node) -> void:
	if root == null or not is_instance_valid(root):
		return
	var sp = root.get("subtract_preview")
	if sp != null and is_instance_valid(sp) and sp.has_method("sync_visibility"):
		sp.sync_visibility()
	if root.has_meta(&"_hf_viewport_shading"):
		var sh: Variant = root.get_meta(&"_hf_viewport_shading")
		if sh != null and bool(sh.get("xray_enabled")) and sh.has_method("sync_root"):
			sh.sync_root(root)
		if sh != null and sh.has_method("sync_wireframe_overlay"):
			sh.sync_wireframe_overlay(root)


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
		for ch in brush.get_children(true):
			if ch is MeshInstance3D and str(ch.name).begins_with("_AdditiveWireOverlay"):
				(ch as MeshInstance3D).visible = false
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
		var found_wire := false
		for ch in brush.get_children(true):
			if ch is MeshInstance3D and str(ch.name).begins_with("_AdditiveWireOverlay"):
				(ch as MeshInstance3D).visible = true
				found_wire = true
		if not found_wire and brush.has_method("_sync_visual_overlays"):
			brush.call("_sync_visual_overlays")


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
			for tool_prop in ["_knife_tool", "_loop_cut_tool", "_bevel_tool"]:
				var t: Variant = plugin.get(tool_prop)
				if t != null and bool(t.get("active")):
					return true
			var bt: Variant = plugin.get("_blend_paint_tool")
			if bt != null and (bool(bt.get("active")) or bool(bt.get("_stroking"))):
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
