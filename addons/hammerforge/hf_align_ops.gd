@tool
class_name HFAlignOps
extends RefCounted
## Lightweight multi-object Align & Distribute, vertex/edge Flatten, and pure
## rotation preview computation for HammerForge Next's 2D hover preview overlay.

const DraftBrushType = preload("brush_instance.gd")
const HFUndoHelperType = preload("undo_helper.gd")
const HFTransformSystemType = preload("systems/hf_transform_system.gd")
const HFLiveBakeSyncType = preload("hf_live_bake_sync.gd")


static func _node_world_aabb(node: Node3D) -> AABB:
	if node == null or not is_instance_valid(node):
		return AABB()
	if node is DraftBrushType:
		var b := node as DraftBrushType
		if b.faces is Array and not b.faces.is_empty():
			var xf := b.global_transform
			var has_pt := false
			var lo := Vector3.ZERO
			var hi := Vector3.ZERO
			for f in b.faces:
				if f == null:
					continue
				for lv in f.local_verts:
					var wv := xf * lv
					if not has_pt:
						lo = wv
						hi = wv
						has_pt = true
					else:
						lo = lo.min(wv)
						hi = hi.max(wv)
			if has_pt:
				return AABB(lo, hi - lo)
		var half: Vector3 = (b.size * 0.5).abs()
		return AABB(b.global_position - half, half * 2.0)
	return AABB(node.global_position - Vector3(0.25, 0.25, 0.25), Vector3(0.5, 0.5, 0.5))


static func _node_id_info(root: Node, node: Node3D) -> Dictionary:
	if node is DraftBrushType:
		var b := node as DraftBrushType
		var bid := str(b.brush_id)
		if bid == "" and root != null and root.get("brush_system") != null:
			bid = str(root.brush_system.ensure_brush_id(b))
		return {"is_brush": true, "id": bid}
	var path_str := ""
	if root != null and root.is_inside_tree() and node.is_inside_tree():
		path_str = str(root.get_path_to(node))
	return {"is_brush": false, "id": path_str}


## Compute pure align/distribute deltas for `nodes` along `axis` (0=X,1=Y,2=Z).
## `op` in ["min", "center", "max", "distribute"].
## `basis_mode` in ["bounds", "active"] ("active" uses last node in `nodes`).
static func compute_object_align_preview(
	nodes: Array, axis: int, op: String, basis_mode: String = "bounds"
) -> Dictionary:
	if axis < 0 or axis > 2:
		return {"kind": "object_align", "ok": false, "axis": axis, "op": op, "items": []}
	var entries: Array = []
	for n in nodes:
		if n is Node3D and is_instance_valid(n):
			var n3 := n as Node3D
			var bb := _node_world_aabb(n3)
			entries.append({
				"node": n3,
				"is_brush": n3 is DraftBrushType,
				"id": str(n3.brush_id) if n3 is DraftBrushType else str(n3.name),
				"aabb_before": bb,
				"center_before": bb.get_center(),
			})
	var min_required := 3 if op == "distribute" else 2
	if entries.size() < min_required:
		return {"kind": "object_align", "ok": false, "axis": axis, "op": op, "items": []}

	var total_bb: AABB = entries[0]["aabb_before"]
	for e in entries:
		total_bb = total_bb.merge(e["aabb_before"])

	var items: Array = []
	var guide_val := 0.0

	if op == "distribute":
		entries.sort_custom(func(a, b):
			return (a["aabb_before"] as AABB).position[axis] < (b["aabb_before"] as AABB).position[axis]
		)
		var first_bb: AABB = entries[0]["aabb_before"]
		var last_bb: AABB = entries[entries.size() - 1]["aabb_before"]
		var span_start: float = first_bb.position[axis]
		var span_end: float = last_bb.position[axis] + last_bb.size[axis]
		var sum_size := 0.0
		for e in entries:
			sum_size += (e["aabb_before"] as AABB).size[axis]
		var free_space := span_end - span_start - sum_size
		guide_val = (span_start + span_end) * 0.5
		if free_space >= 0.0:
			var gap := free_space / float(entries.size() - 1)
			var cursor := span_start
			for e in entries:
				var bb: AABB = e["aabb_before"]
				var delta := Vector3.ZERO
				delta[axis] = cursor - bb.position[axis]
				var after := AABB(bb.position + delta, bb.size)
				items.append({
					"node": e["node"],
					"is_brush": e["is_brush"],
					"id": e["id"],
					"delta": delta,
					"aabb_before": bb,
					"aabb_after": after,
					"center_before": bb.get_center(),
					"center_after": after.get_center(),
				})
				cursor += bb.size[axis] + gap
		else:
			var c_start: float = first_bb.get_center()[axis]
			var c_end: float = last_bb.get_center()[axis]
			var c_step := (c_end - c_start) / float(entries.size() - 1)
			for i in range(entries.size()):
				var e = entries[i]
				var bb: AABB = e["aabb_before"]
				var target_c := c_start + c_step * float(i)
				var delta := Vector3.ZERO
				delta[axis] = target_c - bb.get_center()[axis]
				var after := AABB(bb.position + delta, bb.size)
				items.append({
					"node": e["node"],
					"is_brush": e["is_brush"],
					"id": e["id"],
					"delta": delta,
					"aabb_before": bb,
					"aabb_after": after,
					"center_before": bb.get_center(),
					"center_after": after.get_center(),
				})
	else:
		var ref_bb: AABB = (entries[entries.size() - 1]["aabb_before"] as AABB) if basis_mode == "active" else total_bb
		var ref_min: float = ref_bb.position[axis]
		var ref_max: float = ref_bb.position[axis] + ref_bb.size[axis]
		var ref_center: float = (ref_min + ref_max) * 0.5
		guide_val = ref_min if op == "min" else (ref_max if op == "max" else ref_center)
		for e in entries:
			var bb: AABB = e["aabb_before"]
			var delta := Vector3.ZERO
			if op == "min":
				delta[axis] = ref_min - bb.position[axis]
			elif op == "max":
				delta[axis] = ref_max - (bb.position[axis] + bb.size[axis])
			else:
				delta[axis] = ref_center - bb.get_center()[axis]
			var after := AABB(bb.position + delta, bb.size)
			items.append({
				"node": e["node"],
				"is_brush": e["is_brush"],
				"id": e["id"],
				"delta": delta,
				"aabb_before": bb,
				"aabb_after": after,
				"center_before": bb.get_center(),
				"center_after": after.get_center(),
			})

	var merged_after: AABB = items[0]["aabb_after"]
	for it in items:
		merged_after = merged_after.merge(it["aabb_after"])
	return {
		"kind": "object_align",
		"ok": true,
		"axis": axis,
		"op": op,
		"guide_val": guide_val,
		"bounds": total_bb.merge(merged_after),
		"items": items,
	}


static func apply_object_align(
	plugin: Object, root: Node, nodes: Array, axis: int, op: String, basis_mode: String = "bounds"
) -> bool:
	if plugin == null or root == null or not is_instance_valid(root):
		return false
	var preview := compute_object_align_preview(nodes, axis, op, basis_mode)
	if not bool(preview.get("ok", false)):
		if plugin.get("dock") and plugin.dock.has_method("show_toast"):
			var need := 3 if op == "distribute" else 2
			plugin.dock.show_toast("Select at least %d objects to %s" % [need, op], 1)
		return false
	var items: Array = preview.get("items", [])
	var any_move := false
	var brush_ids: Array = []
	var moves: Array = []
	for it in items:
		var delta: Vector3 = it["delta"]
		if delta.length_squared() < 1e-8:
			continue
		any_move = true
		var n3: Node3D = it["node"]
		var info := _node_id_info(root, n3)
		if bool(info["is_brush"]):
			brush_ids.append(str(info["id"]))
		moves.append({"is_brush": bool(info["is_brush"]), "id": str(info["id"]), "delta": delta})
	if not any_move:
		return false
	var before: Dictionary = HFUndoHelperType.capture_scope_or_state(root, brush_ids)
	for m in moves:
		if bool(m["is_brush"]):
			root.nudge_brushes_by_id([str(m["id"])], m["delta"])
		elif str(m["id"]) != "":
			root.nudge_entities_by_paths([str(m["id"])], m["delta"])
	var label := "Distribute Objects" if op == "distribute" else "Align Objects"
	var ur = plugin._get_undo_redo() if plugin.has_method("_get_undo_redo") else plugin.get("undo_redo_manager")
	if ur:
		HFUndoHelperType.commit_completed(
			ur,
			root,
			label,
			before.get("state", {}),
			Callable(plugin, "_record_history"),
			before.get("scope_ids", [])
		)
	var live_sync_on := false
	if plugin.get("dock") != null and "_live_sync_enabled" in plugin.dock:
		live_sync_on = bool(plugin.dock.get("_live_sync_enabled"))
	HFLiveBakeSyncType.sync_display(root, live_sync_on)
	if plugin.has_method("update_overlays"):
		plugin.update_overlays()
	return true


static func compute_vertex_flatten_preview(
	vs, axis: int, target_mode: String = "avg"
) -> Dictionary:
	if vs == null or axis < 0 or axis > 2 or not vs.has_selection():
		return {"kind": "vertex_flatten", "ok": false, "axis": axis, "points": []}
	var pts: PackedVector3Array = vs.get_selected_world_positions()
	if pts.size() < 2:
		return {"kind": "vertex_flatten", "ok": false, "axis": axis, "points": []}
	var target_val: float = pts[0][axis]
	if target_mode == "min":
		for p in pts:
			target_val = minf(target_val, p[axis])
	elif target_mode == "max":
		for p in pts:
			target_val = maxf(target_val, p[axis])
	else:
		var s := 0.0
		for p in pts:
			s += p[axis]
		target_val = s / float(pts.size())
	var out_pts: Array = []
	for p in pts:
		var to := p
		to[axis] = target_val
		out_pts.append({"from": p, "to": to})
	return {
		"kind": "vertex_flatten",
		"ok": true,
		"axis": axis,
		"target_val": target_val,
		"points": out_pts,
	}


static func compute_rotate_preview(root: Node, nodes: Array, direction: int) -> Dictionary:
	if root == null or nodes.is_empty():
		return {"kind": "object_rotate", "ok": false, "axis": 1, "degrees": 0.0, "pivot": Vector3.ZERO, "segments": []}
	var step := absf(float(root.rotate_snap_degrees)) if "rotate_snap_degrees" in root else 15.0
	if is_zero_approx(step):
		step = 15.0
	var axis_idx := int(root.transform_axis_index(1)) if root.has_method("transform_axis_index") else 1
	var angle_deg := step if direction >= 0 else -step
	var rot_basis := HFTransformSystemType.rotation_basis(axis_idx, deg_to_rad(angle_deg))

	var center_sum := Vector3.ZERO
	var valid_nodes: Array[Node3D] = []
	for n in nodes:
		if n is Node3D and is_instance_valid(n):
			var n3 := n as Node3D
			valid_nodes.append(n3)
			center_sum += _node_world_aabb(n3).get_center()
	if valid_nodes.is_empty():
		return {"kind": "object_rotate", "ok": false, "axis": axis_idx, "degrees": angle_deg, "pivot": Vector3.ZERO, "segments": []}
	var pivot: Vector3 = center_sum / float(valid_nodes.size())
	if "transform_pivot_mode" in root and int(root.transform_pivot_mode) == int(HFTransformSystemType.PivotMode.CUSTOM):
		pivot = root.transform_pivot_point
	elif "transform_pivot_mode" in root and int(root.transform_pivot_mode) == int(HFTransformSystemType.PivotMode.WORLD_ORIGIN):
		pivot = Vector3.ZERO

	var segs: Array = []
	for n3 in valid_nodes:
		var new_xf := HFTransformSystemType.rotated_transform(n3.global_transform, rot_basis, pivot)
		if n3 is DraftBrushType and (n3 as DraftBrushType).faces is Array and not (n3 as DraftBrushType).faces.is_empty():
			var b := n3 as DraftBrushType
			var seen: Dictionary = {}
			for f in b.faces:
				if f == null:
					continue
				var lv: PackedVector3Array = f.local_verts
				var cnt := lv.size()
				for i in range(cnt):
					var wa := new_xf * lv[i]
					var wb := new_xf * lv[(i + 1) % cnt]
					var ka := "%d,%d,%d" % [roundi(wa.x * 100.0), roundi(wa.y * 100.0), roundi(wa.z * 100.0)]
					var kb := "%d,%d,%d" % [roundi(wb.x * 100.0), roundi(wb.y * 100.0), roundi(wb.z * 100.0)]
					var ek := (ka + "|" + kb) if ka < kb else (kb + "|" + ka)
					if not seen.has(ek):
						seen[ek] = true
						segs.append([wa, wb])
		else:
			var bb := _node_world_aabb(n3)
			var c := bb.get_center()
			var h := bb.size * 0.5
			var corners: Array[Vector3] = [
				c + Vector3(-h.x, -h.y, -h.z), c + Vector3(h.x, -h.y, -h.z),
				c + Vector3(h.x, -h.y, h.z),   c + Vector3(-h.x, -h.y, h.z),
				c + Vector3(-h.x, h.y, -h.z),  c + Vector3(h.x, h.y, -h.z),
				c + Vector3(h.x, h.y, h.z),    c + Vector3(-h.x, h.y, h.z),
			]
			for i in range(8):
				corners[i] = pivot + rot_basis * (corners[i] - pivot)
			for e in [[0,1],[1,2],[2,3],[3,0],[4,5],[5,6],[6,7],[7,4],[0,4],[1,5],[2,6],[3,7]]:
				segs.append([corners[e[0]], corners[e[1]]])

	return {
		"kind": "object_rotate",
		"ok": true,
		"axis": axis_idx,
		"degrees": angle_deg,
		"pivot": pivot,
		"segments": segs,
	}
