@tool
class_name HFSubtractPreview
extends "hf_preview_system.gd"
## Live dirty-cached CSG subtract preview.
## Evaluates local CSGCombiner3D cuts per affected additive DraftBrush with no
## fixed brush-count cap, caching steady carved ArrayMeshes and hiding only the
## occluded draft MeshInstance3D while active.

@warning_ignore_start("shadowed_global_identifier")
const DraftBrush = preload("../brush_instance.gd")
const HFBakeSystemType = preload("hf_bake_system.gd")
@warning_ignore_restore("shadowed_global_identifier")
const HFOutlineUtil = preload("../hf_outline_util.gd")

var _active_count: int = 0
var _needs_rebuild: bool = false
var _debounce: float = 0.0
var _material: StandardMaterial3D
var _csg_material: StandardMaterial3D
var _csg_scratch: Array = []  # Array[Dictionary]: {"combiner", "brush", "sig"}
var _csg_wait_frames: int = 0
var _carved_cache: Dictionary = {}  # brush_instance_id -> {"brush": DraftBrush, "sig": String, "mesh_inst": MeshInstance3D}
var _pending_carve_queue: Array = []  # Array[Dictionary]: {"brush", "subs", "sig"}

const DEBOUNCE_SEC := 0.10
const MAX_CSG_BATCH := 12
const CSG_WAIT_FRAMES := 2
const MAX_CAPTURE_RETRIES := 3
const POLL_INTERVAL_SEC := 0.12
const HIDDEN_BY_PREVIEW_META := &"hf_hidden_by_subtract_preview"
const CSG_SCRATCH_META := &"_hf_subtract_preview_csg"

var _suspended_ids: Dictionary = {}
var _poll_accum: float = 0.0
var _last_poll_sig: String = ""


func _init(p_root: Node3D = null) -> void:
	super(p_root)
	_enabled = false
	_material = ghost_material(Color(1.0, 0.3, 0.3, 0.45))
	_csg_material = ghost_material(Color(1.0, 0.2, 0.15, 0.55), true)


func set_enabled(value: bool) -> void:
	if value == _enabled:
		return
	if value:
		super(value)
		_connect_signals()
		request_update()
	else:
		_disconnect_signals()
		_restore_all_carved_brushes()
		super(value)


func request_update() -> void:
	_needs_rebuild = true
	_debounce = DEBOUNCE_SEC


func process(delta: float) -> void:
	if _csg_wait_frames > 0:
		_csg_wait_frames -= 1
		if _csg_wait_frames == 0:
			_capture_csg_results()
			if not _pending_carve_queue.is_empty():
				_pump_next_carve_batch()
	if not _needs_rebuild:
		if _enabled and _csg_wait_frames == 0:
			_poll_accum += delta
			if _poll_accum >= POLL_INTERVAL_SEC:
				_poll_accum = 0.0
				var cur_sig := _compute_poll_signature()
				if cur_sig != _last_poll_sig:
					_last_poll_sig = cur_sig
					_rebuild()
		return
	_debounce -= delta
	if _debounce > 0.0:
		return
	_needs_rebuild = false
	_last_poll_sig = _compute_poll_signature()
	_rebuild()


func _iter_preview_brush_nodes() -> Array:
	var out: Array = []
	if not root:
		return out
	var seen: Dictionary = {}
	for container in [root.get("draft_brushes_node"), root.get("pending_node")]:
		if container is Node and is_instance_valid(container):
			for child in (container as Node).get_children():
				var id := child.get_instance_id()
				if not seen.has(id):
					seen[id] = true
					out.append(child)
	return out


func _compute_poll_signature() -> String:
	if not root:
		return ""
	var nodes := _iter_preview_brush_nodes()
	if nodes.is_empty():
		return ""
	var parts: Array[String] = []
	var sub_aabbs: Array[AABB] = []
	var seen_ids: Dictionary = {}
	for key in _carved_cache:
		var entry: Dictionary = _carved_cache[key]
		var b: Variant = entry.get("brush")
		if b is Node3D and is_instance_valid(b) and (b as Node3D).is_inside_tree():
			seen_ids[(b as Node3D).get_instance_id()] = true
			parts.append(_node_sig(b as Node3D))
		else:
			parts.append("gone:%s" % str(key))
	for child in nodes:
		if preview_operation(child) == CSGShape3D.OPERATION_SUBTRACTION and child is Node3D and HFBakeSystemType.is_structural_brush(child):
			var sub_n := child as Node3D
			sub_aabbs.append(world_aabb(sub_n))
			parts.append("sub:" + _node_sig(sub_n))
	if not sub_aabbs.is_empty():
		for child in nodes:
			if preview_operation(child) == CSGShape3D.OPERATION_UNION and child is Node3D and HFBakeSystemType.is_structural_brush(child):
				var add_n := child as Node3D
				if seen_ids.has(add_n.get_instance_id()):
					continue
				var add_aabb := world_aabb(add_n)
				for sa in sub_aabbs:
					if is_valid_aabb(get_intersection_aabb(add_aabb, sa)):
						parts.append("hit:" + _node_sig(add_n))
						break
	return ";".join(parts)


func clear() -> void:
	_free_csg_scratch()
	_purge_stale_csg_nodes()
	_pending_carve_queue.clear()
	_suspended_ids.clear()
	_restore_all_carved_brushes()
	_purge_orphan_preview_children()
	_active_count = 0
	super()


func destroy() -> void:
	_disconnect_signals()
	_free_csg_scratch()
	_purge_stale_csg_nodes()
	_pending_carve_queue.clear()
	_suspended_ids.clear()
	_restore_all_carved_brushes()
	_purge_orphan_preview_children()
	_active_count = 0
	super()


func suspend_brush(brush: Node) -> void:
	if brush == null or not is_instance_valid(brush):
		return
	var key := brush.get_instance_id()
	_suspended_ids[key] = true
	if _carved_cache.has(key):
		var entry: Dictionary = _carved_cache[key]
		var mi: Variant = entry.get("mesh_inst")
		if mi is MeshInstance3D and is_instance_valid(mi):
			(mi as MeshInstance3D).visible = false
	_show_brush_mesh(brush)


func resume_brush(brush: Node) -> void:
	if brush == null or not is_instance_valid(brush):
		return
	var key := brush.get_instance_id()
	_suspended_ids.erase(key)
	_evict_carved_entry(key)
	if _enabled:
		request_update()
		_debounce = 0.0


func invalidate_and_refresh_now() -> void:
	_free_csg_scratch()
	_pending_carve_queue.clear()
	_restore_all_carved_brushes()
	_active_count = 0
	if _enabled:
		_needs_rebuild = false
		_debounce = 0.0
		_rebuild()


func _hide_brush_mesh(brush: Node) -> void:
	if brush is DraftBrush and is_instance_valid(brush):
		var mi: MeshInstance3D = (brush as DraftBrush).mesh_instance
		if mi and is_instance_valid(mi):
			mi.set_meta(HIDDEN_BY_PREVIEW_META, true)
			mi.visible = false


func _show_brush_mesh(brush: Node) -> void:
	if brush is DraftBrush and is_instance_valid(brush):
		var mi: MeshInstance3D = (brush as DraftBrush).mesh_instance
		if mi and is_instance_valid(mi):
			if mi.has_meta(HIDDEN_BY_PREVIEW_META):
				mi.remove_meta(HIDDEN_BY_PREVIEW_META)
			mi.visible = true


func _preview_name() -> String:
	return "SubtractPreview"


func _connect_signals() -> void:
	if not root:
		return
	var signals := ["brush_added", "brush_removed", "brush_changed"]
	for sig in signals:
		if root.has_signal(sig) and not root.is_connected(sig, Callable(self, "_on_brush_event")):
			root.connect(sig, Callable(self, "_on_brush_event"))


func _disconnect_signals() -> void:
	if not root:
		return
	var signals := ["brush_added", "brush_removed", "brush_changed"]
	for sig in signals:
		if root.has_signal(sig) and root.is_connected(sig, Callable(self, "_on_brush_event")):
			root.disconnect(sig, Callable(self, "_on_brush_event"))


func _ensure_container() -> void:
	_build_container()
	_purge_stale_csg_nodes()
	_purge_orphan_preview_children()


func _purge_stale_csg_nodes() -> void:
	if root == null or not is_instance_valid(root):
		return
	var live_ids: Dictionary = {}
	for job in _csg_scratch:
		var comb: Variant = job.get("combiner") if job is Dictionary else job
		if comb is Node and is_instance_valid(comb):
			live_ids[(comb as Node).get_instance_id()] = true
	for child in root.get_children().duplicate():
		if child == null or not is_instance_valid(child):
			continue
		if live_ids.has(child.get_instance_id()):
			continue
		if bool(child.get_meta(CSG_SCRATCH_META, false)) or str(child.name).begins_with("CarvePreviewCSG"):
			root.remove_child(child)
			child.free()


func _purge_orphan_preview_children() -> void:
	if not is_instance_valid(_preview_container):
		return
	var live_mesh_ids: Dictionary = {}
	for entry in _carved_cache.values():
		var mi: Variant = entry.get("mesh_inst") if entry is Dictionary else null
		if mi is Node and is_instance_valid(mi):
			live_mesh_ids[(mi as Node).get_instance_id()] = true
	for child in _preview_container.get_children().duplicate():
		if child == null or not is_instance_valid(child):
			continue
		if not live_mesh_ids.has(child.get_instance_id()):
			_preview_container.remove_child(child)
			child.free()


func _evict_detached_entries() -> void:
	for key in _carved_cache.keys().duplicate():
		var entry: Dictionary = _carved_cache[key]
		var b: Variant = entry.get("brush")
		if not (b is Node3D and is_instance_valid(b) and (b as Node3D).is_inside_tree()):
			_evict_carved_entry(key)
	_purge_orphan_preview_children()


func _on_brush_event(_arg = null) -> void:
	_evict_detached_entries()
	request_update()


func _rebuild() -> void:
	if not root:
		clear()
		return
	var nodes := _iter_preview_brush_nodes()
	if nodes.is_empty():
		clear()
		return

	var subtractive: Array = []
	var additive: Array = []
	for child in nodes:
		var op := preview_operation(child)
		if op == CSGShape3D.OPERATION_SUBTRACTION:
			subtractive.append(child)
		elif op == CSGShape3D.OPERATION_UNION:
			additive.append(child)

	var targets := collect_carve_targets(subtractive, additive)
	_reconcile_carved_cache(targets)


static func collect_carve_targets(subtractive: Array, additive: Array) -> Dictionary:
	var subs: Array = []
	for sub in subtractive:
		if sub is Node3D and HFBakeSystemType.is_structural_brush(sub):
			subs.append({"node": sub, "aabb": world_aabb(sub)})

	var targets: Dictionary = {}
	for add in additive:
		if not (add is Node3D) or not HFBakeSystemType.is_structural_brush(add):
			continue
		var add_node := add as Node3D
		var add_aabb := world_aabb(add_node)
		var hitting: Array = []
		for s in subs:
			var isect := get_intersection_aabb(add_aabb, s["aabb"])
			if is_valid_aabb(isect):
				hitting.append(s["node"])
		if hitting.is_empty():
			continue
		var sig := _build_target_signature(add_node, hitting)
		targets[add_node.get_instance_id()] = {
			"brush": add_node,
			"subs": hitting,
			"sig": sig,
		}
	return targets


static func _build_target_signature(add_node: Node3D, hitting: Array) -> String:
	var parts: Array[String] = [_node_sig(add_node)]
	for s in hitting:
		parts.append(_node_sig(s as Node3D))
	return "|".join(parts)


static func _node_sig(n: Node3D) -> String:
	var xf := n.global_transform if n.is_inside_tree() else n.transform
	var sz := str(n.get("size")) if n is DraftBrush else str(n.scale)
	var fc := str((n as DraftBrush).faces.size()) if n is DraftBrush else "0"
	var mat_sig := "0"
	if n is DraftBrush:
		var db := n as DraftBrush
		var mo_id: int = db.material_override.get_instance_id() if db.material_override else 0
		var mesh_id: int = db.mesh_instance.mesh.get_instance_id() if (db.mesh_instance and db.mesh_instance.mesh) else 0
		var surf_mats: PackedStringArray = PackedStringArray()
		if db.mesh_instance and db.mesh_instance.mesh:
			var m: Mesh = db.mesh_instance.mesh
			for s_idx in range(m.get_surface_count()):
				var sm: Material = m.surface_get_material(s_idx)
				surf_mats.append(str(sm.get_instance_id()) if sm else "0")
		var face_mats: PackedStringArray = PackedStringArray()
		for f in db.faces:
			if f != null:
				face_mats.append(str(f.material_idx))
		mat_sig = "%d:%d:[%s]:%s" % [mo_id, mesh_id, ",".join(surf_mats), ",".join(face_mats)]
	return "%d:%s:%s:%s:%s" % [n.get_instance_id(), str(xf), sz, fc, mat_sig]


static func _brush_has_custom_material(brush: Node) -> bool:
	if not (brush is DraftBrush):
		return false
	var db := brush as DraftBrush
	if db.material_override != null and not bool(db.material_override.get_meta(DraftBrush.EDITOR_LOOK_META, false)):
		return true
	for f in db.faces:
		if f != null and f.material_idx >= 0:
			return true
	return false


static func _primary_material_of_brush(brush: Node) -> Material:
	if not (brush is DraftBrush):
		return null
	var db := brush as DraftBrush
	if db.material_override != null and not bool(db.material_override.get_meta(DraftBrush.EDITOR_LOOK_META, false)):
		return db.material_override
	if db.mesh_instance and db.mesh_instance.mesh and db.mesh_instance.mesh.get_surface_count() > 0:
		var surf_mat: Material = db.mesh_instance.mesh.surface_get_material(0)
		if surf_mat != null and not bool(surf_mat.get_meta(DraftBrush.EDITOR_LOOK_META, false)):
			return surf_mat
	return null


## Kept for backward compatibility with callers inspecting cut groups.
static func collect_cut_groups(subtractive: Array, additive: Array) -> Array:
	var solids: Array = []
	for add in additive:
		if add is Node3D and HFBakeSystemType.is_structural_brush(add):
			solids.append(add)
	var groups: Array = []
	for sub in subtractive:
		if not sub is Node3D or not HFBakeSystemType.is_structural_brush(sub):
			continue
		var sub_aabb: AABB = world_aabb(sub)
		var adds: Array = []
		var union_aabb := AABB()
		var have_union := false
		for add in solids:
			var add_aabb: AABB = world_aabb(add)
			var isect: AABB = get_intersection_aabb(sub_aabb, add_aabb)
			if not is_valid_aabb(isect):
				continue
			adds.append(add)
			union_aabb = union_aabb.merge(isect) if have_union else isect
			have_union = true
		if not adds.is_empty():
			groups.append({"sub": sub, "adds": adds, "aabb": union_aabb})
	return groups


func _reconcile_carved_cache(targets: Dictionary) -> void:
	_ensure_container()
	_pending_carve_queue.clear()

	# Keep in-flight CSG jobs whose brush & signature still match; free only stale ones.
	var kept_scratch: Array = []
	var inflight_sigs: Dictionary = {}
	for job in _csg_scratch:
		var jb: Variant = job.get("brush") if job is Dictionary else null
		var jsig: String = str(job.get("sig", "")) if job is Dictionary else ""
		var jid: int = (jb as Node).get_instance_id() if (jb is Node and is_instance_valid(jb)) else -1
		if jid != -1 and targets.has(jid) and str(targets[jid].get("sig", "")) == jsig:
			kept_scratch.append(job)
			inflight_sigs[jid] = jsig
		else:
			var comb: Variant = job.get("combiner") if job is Dictionary else job
			if comb is Node and is_instance_valid(comb):
				if (comb as Node).get_parent():
					(comb as Node).get_parent().remove_child(comb as Node)
				(comb as Node).free()
	_csg_scratch = kept_scratch
	if _csg_scratch.is_empty():
		_csg_wait_frames = 0

	for key in _carved_cache.keys().duplicate():
		if not targets.has(key):
			_evict_carved_entry(key)

	for key in targets.keys():
		var target: Dictionary = targets[key]
		if inflight_sigs.has(key):
			continue
		var cached: Dictionary = _carved_cache.get(key, {})
		if not cached.is_empty() and str(cached.get("sig", "")) == str(target["sig"]):
			var mi: MeshInstance3D = cached.get("mesh_inst") as MeshInstance3D
			var b: Node3D = target["brush"]
			if _suspended_ids.has(key):
				if mi and is_instance_valid(mi):
					mi.visible = false
				_show_brush_mesh(b)
			elif mi and is_instance_valid(mi) and b is DraftBrush and (b as DraftBrush).mesh_instance:
				var brush_vis: bool = b.is_visible_in_tree() if b.is_inside_tree() else b.visible
				mi.visible = brush_vis
				_sync_carved_fade(b, mi)
				_hide_brush_mesh(b)
			continue
		_pending_carve_queue.append(target)

	_active_count = targets.size()
	_purge_orphan_preview_children()
	_preview_container.visible = _active_count > 0 or not _carved_cache.is_empty()
	sync_visibility()
	if not _pending_carve_queue.is_empty() and _csg_scratch.is_empty():
		_pump_next_carve_batch()


func _pump_next_carve_batch() -> void:
	if not root or not root.is_inside_tree():
		_pending_carve_queue.clear()
		return
	var started := 0
	while not _pending_carve_queue.is_empty() and started < MAX_CSG_BATCH:
		var target: Dictionary = _pending_carve_queue.pop_front()
		if _start_brush_carve_combiner(target):
			started += 1
	if started > 0:
		_csg_wait_frames = CSG_WAIT_FRAMES


func _start_brush_carve_combiner(target: Dictionary) -> bool:
	var add_brush := target.get("brush") as Node3D
	var subs: Array = target.get("subs", [])
	if add_brush == null or not is_instance_valid(add_brush) or subs.is_empty():
		return false
	var combiner := CSGCombiner3D.new()
	combiner.name = "CarvePreviewCSG"
	combiner.set_meta(CSG_SCRATCH_META, true)
	# Keep visible=true so Godot evaluates CSG immediately, with layers=0 so it never draws to viewport.
	combiner.visible = true
	combiner.layers = 0
	combiner.use_collision = false
	root.add_child(combiner)
	combiner.owner = null

	var add_csg := mesh_to_csg(add_brush, CSGShape3D.OPERATION_UNION)
	if add_csg == null:
		combiner.get_parent().remove_child(combiner)
		combiner.free()
		return false
	add_csg.layers = 0
	_add_csg_child(combiner, add_csg)

	var host_mat: Material = _primary_material_of_brush(add_brush)
	for sub in subs:
		var sub_csg := mesh_to_csg(sub as Node3D, CSGShape3D.OPERATION_SUBTRACTION)
		if sub_csg:
			sub_csg.layers = 0
			if host_mat != null and not _brush_has_custom_material(sub as Node):
				sub_csg.material = host_mat
				if sub_csg.mesh is ArrayMesh:
					var dup_mesh := (sub_csg.mesh as ArrayMesh).duplicate() as ArrayMesh
					for s_idx in range(dup_mesh.get_surface_count()):
						dup_mesh.surface_set_material(s_idx, host_mat)
					sub_csg.mesh = dup_mesh
			_add_csg_child(combiner, sub_csg)

	_csg_scratch.append({"combiner": combiner, "brush": add_brush, "sig": target["sig"], "retries": 0})
	return true


func _add_csg_child(combiner: CSGCombiner3D, csg: CSGMesh3D) -> void:
	var world_xform: Transform3D = csg.get_meta("world_xform", csg.transform)
	combiner.add_child(csg)
	csg.global_transform = world_xform


func _capture_csg_results() -> void:
	_ensure_container()
	var retry_jobs: Array = []
	for job in _csg_scratch:
		var combiner: CSGCombiner3D = job.get("combiner") as CSGCombiner3D
		var brush: Node3D = job.get("brush") as Node3D
		var sig: String = str(job.get("sig", ""))
		if not is_instance_valid(combiner) or not is_instance_valid(brush) or not brush.is_inside_tree():
			if is_instance_valid(combiner):
				if combiner.get_parent():
					combiner.get_parent().remove_child(combiner)
				combiner.free()
			continue
		var extracted: Array = extract_csg_meshes(combiner)
		if extracted.is_empty():
			var retries := int(job.get("retries", 0))
			if retries < MAX_CAPTURE_RETRIES:
				job["retries"] = retries + 1
				retry_jobs.append(job)
				continue
			if combiner.get_parent():
				combiner.get_parent().remove_child(combiner)
			combiner.free()
			continue
		var item: Dictionary = extracted[0]
		var key := brush.get_instance_id()
		_evict_carved_entry(key)
		var mi := MeshInstance3D.new()
		mi.name = "Carved_%d" % key
		mi.mesh = item.get("mesh")
		mi.transform = item.get("transform", Transform3D.IDENTITY)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		_preview_container.add_child(mi)
		mi.owner = null
		if _suspended_ids.has(key):
			mi.visible = false
			_show_brush_mesh(brush)
		else:
			var brush_vis: bool = brush.is_visible_in_tree() if brush.is_inside_tree() else brush.visible
			mi.visible = brush_vis
			_sync_carved_fade(brush, mi)
			_hide_brush_mesh(brush)
		_carved_cache[key] = {"brush": brush, "sig": sig, "mesh_inst": mi}
		if combiner.get_parent():
			combiner.get_parent().remove_child(combiner)
		combiner.free()
	_csg_scratch = retry_jobs
	if not _csg_scratch.is_empty():
		_csg_wait_frames = CSG_WAIT_FRAMES
	else:
		_csg_wait_frames = 0
	_purge_orphan_preview_children()
	_preview_container.visible = not _carved_cache.is_empty()
	sync_visibility()


func sync_visibility() -> void:
	for key in _carved_cache.keys().duplicate():
		var entry: Dictionary = _carved_cache[key]
		var b: Variant = entry.get("brush")
		var mi: Variant = entry.get("mesh_inst")
		if not (b is Node3D and is_instance_valid(b) and (b as Node3D).is_inside_tree()) or not (mi is MeshInstance3D and is_instance_valid(mi)):
			_evict_carved_entry(key)
			continue
		var brush := b as Node3D
		var mesh_inst := mi as MeshInstance3D
		var brush_vis: bool = brush.is_visible_in_tree() if brush.is_inside_tree() else brush.visible
		mesh_inst.visible = (not _suspended_ids.has(key)) and brush_vis
		_sync_carved_fade(brush, mesh_inst)


func _sync_carved_fade(brush: Node, mi: MeshInstance3D) -> void:
	if not is_instance_valid(mi) or not is_instance_valid(brush):
		return
	var vg = root.get("visgroup_system") if root else null
	if vg != null:
		var faded: bool = vg.is_locked(brush) or not vg.inside_open_group(brush)
		mi.transparency = vg.LOCKED_FADE if faded else 0.0
	else:
		mi.transparency = 0.0


func _evict_carved_entry(key: int) -> void:
	if not _carved_cache.has(key):
		return
	var entry: Dictionary = _carved_cache[key]
	var b: Variant = entry.get("brush")
	if b is DraftBrush and is_instance_valid(b):
		_show_brush_mesh(b as Node)
	var mi: Variant = entry.get("mesh_inst")
	if mi is MeshInstance3D and is_instance_valid(mi):
		if (mi as Node).get_parent():
			(mi as Node).get_parent().remove_child(mi as Node)
		(mi as Node).free()
	_carved_cache.erase(key)


func _restore_all_carved_brushes() -> void:
	for key in _carved_cache.keys().duplicate():
		_evict_carved_entry(key)


func _free_csg_scratch() -> void:
	_csg_wait_frames = 0
	for job in _csg_scratch:
		var combiner: Variant = job.get("combiner") if job is Dictionary else job
		if combiner is Node and is_instance_valid(combiner):
			var node := combiner as Node
			if node.get_parent():
				node.get_parent().remove_child(node)
			node.free()
	_csg_scratch.clear()


static func extract_csg_meshes(csg: CSGShape3D) -> Array:
	var out: Array = []
	if csg == null:
		return out
	var entries: Array = csg.get_meshes()
	if entries.is_empty():
		return out
	if entries.size() >= 2 and entries[0] is Transform3D and entries[1] is Mesh:
		out.append({"transform": entries[0], "mesh": entries[1]})
		return out
	for entry in entries:
		var mesh: Mesh = null
		var mesh_xform := Transform3D.IDENTITY
		if entry is Mesh:
			mesh = entry
		elif entry is Array:
			if entry.size() > 0 and entry[0] is Transform3D:
				mesh_xform = entry[0]
			if entry.size() > 1 and entry[1] is Mesh:
				mesh = entry[1]
			elif entry.size() > 0 and entry[0] is Mesh:
				mesh = entry[0]
			if entry.size() > 1 and entry[1] is Transform3D:
				mesh_xform = entry[1]
		if mesh:
			out.append({"transform": mesh_xform, "mesh": mesh})
	return out


static func mesh_to_csg(node: Node3D, operation: int) -> CSGMesh3D:
	if node == null:
		return null
	var mi: MeshInstance3D = null
	if node is DraftBrush:
		mi = (node as DraftBrush).mesh_instance
	elif node is MeshInstance3D:
		mi = node as MeshInstance3D
	if mi == null or mi.mesh == null:
		return null
	var csg := CSGMesh3D.new()
	csg.mesh = mi.mesh
	csg.operation = operation as CSGShape3D.Operation
	csg.use_collision = false
	csg.set_meta("world_xform", mi.global_transform)
	return csg


static func get_intersection_aabb(a: AABB, b: AABB) -> AABB:
	var min_pt := Vector3(
		maxf(a.position.x, b.position.x),
		maxf(a.position.y, b.position.y),
		maxf(a.position.z, b.position.z),
	)
	var a_end := a.position + a.size
	var b_end := b.position + b.size
	var max_pt := Vector3(
		minf(a_end.x, b_end.x),
		minf(a_end.y, b_end.y),
		minf(a_end.z, b_end.z),
	)
	var size := max_pt - min_pt
	if size.x <= 0.0 or size.y <= 0.0 or size.z <= 0.0:
		return AABB()
	return AABB(min_pt, size)


static func is_valid_aabb(aabb: AABB) -> bool:
	return aabb.size.x > 0.001 and aabb.size.y > 0.001 and aabb.size.z > 0.001


static func preview_operation(node: Node) -> int:
	if node is DraftBrush:
		return int((node as DraftBrush).operation)
	if node is CSGShape3D:
		return int((node as CSGShape3D).operation)
	return -1


static func world_aabb(node: Node3D) -> AABB:
	var xform := node.transform
	if node.is_inside_tree():
		xform = node.global_transform
	if node is DraftBrush:
		return HFBakeSystemType.brush_world_aabb(node as DraftBrush, xform)
	if node is MeshInstance3D and (node as MeshInstance3D).mesh:
		var mi := node as MeshInstance3D
		var mi_xform := xform
		if mi.is_inside_tree():
			mi_xform = mi.global_transform
		return mi_xform * mi.mesh.get_aabb()
	if node.has_method("get_aabb"):
		var local_aabb: AABB = node.get_aabb()
		return xform * local_aabb
	var half_scale := node.scale * 0.5
	return AABB(xform.origin - half_scale, node.scale)
