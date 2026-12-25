@tool
class_name HFBakePipeline
extends RefCounted
## Unified multi-stage bake pipeline for HammerForge Next:
## Sanity Checks -> Geometry -> Occluder3D -> NavMesh -> (Optional LightmapGI).

const HFBakeSanity = preload("hf_bake_sanity.gd")
const HFLog = preload("hf_log.gd")
const HFLightmapBake = preload("hf_lightmap_bake.gd")

const OCCLUDER_NODE_NAME := &"BakedOccluder"


static func configure_occluder_node(occ_node: Node3D) -> void:
	if occ_node == null or not is_instance_valid(occ_node):
		return
	occ_node.set_meta("_edit_lock_", true)
	occ_node.visible = not Engine.is_editor_hint()


static func build_occluder_from_baked(root: Node3D, baked: Node3D) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	if root == null or baked == null or not is_instance_valid(baked):
		return {"ok": false, "vertices": 0, "triangles": 0, "ms": 0}

	var existing := root.get_node_or_null(NodePath(OCCLUDER_NODE_NAME))
	if existing and is_instance_valid(existing):
		existing.get_parent().remove_child(existing)
		existing.queue_free()

	var verts := PackedVector3Array()
	var indices := PackedInt32Array()
	var inv_root := root.global_transform.affine_inverse() if root.is_inside_tree() else Transform3D.IDENTITY
	_collect_occluder_meshes(baked, inv_root, verts, indices)

	if verts.is_empty() or indices.is_empty():
		return {"ok": false, "vertices": 0, "triangles": 0, "ms": Time.get_ticks_msec() - t0}

	var occ := ArrayOccluder3D.new()
	occ.set_arrays(verts, indices)

	var occ_node := OccluderInstance3D.new()
	occ_node.name = OCCLUDER_NODE_NAME
	occ_node.occluder = occ
	root.add_child(occ_node)
	if root.owner:
		occ_node.owner = root.owner
	configure_occluder_node(occ_node)

	return {
		"ok": true,
		"vertices": verts.size(),
		"triangles": indices.size() / 3,
		"ms": Time.get_ticks_msec() - t0,
	}


static func _collect_occluder_meshes(
	node: Node, inv_root: Transform3D, verts: PackedVector3Array, indices: PackedInt32Array
) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null and mi.visible:
			var xform := (inv_root * mi.global_transform) if mi.is_inside_tree() else mi.transform
			for s in mi.mesh.get_surface_count():
				var arrays := mi.mesh.surface_get_arrays(s)
				if arrays.size() <= Mesh.ARRAY_VERTEX:
					continue
				var s_verts: Variant = arrays[Mesh.ARRAY_VERTEX]
				if not (s_verts is PackedVector3Array) or (s_verts as PackedVector3Array).is_empty():
					continue
				var v_arr := s_verts as PackedVector3Array
				var base_idx := verts.size()
				for v in v_arr:
					verts.append(xform * v)
				var s_idx: Variant = arrays[Mesh.ARRAY_INDEX] if arrays.size() > Mesh.ARRAY_INDEX else null
				if s_idx is PackedInt32Array and not (s_idx as PackedInt32Array).is_empty():
					for idx in (s_idx as PackedInt32Array):
						indices.append(base_idx + idx)
				else:
					for i in range(0, v_arr.size() - 2, 3):
						indices.append(base_idx + i)
						indices.append(base_idx + i + 1)
						indices.append(base_idx + i + 2)
	for ch in node.get_children():
		_collect_occluder_meshes(ch, inv_root, verts, indices)


static func validate_baked_uv2(baked: Node3D) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var total_surfaces := 0
	var missing_surfaces := 0
	if baked and is_instance_valid(baked):
		var stack: Array[Node] = [baked]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			if n is MeshInstance3D:
				var mi := n as MeshInstance3D
				if mi.mesh != null and mi.gi_mode == GeometryInstance3D.GI_MODE_STATIC:
					for s in mi.mesh.get_surface_count():
						total_surfaces += 1
						var arrays := mi.mesh.surface_get_arrays(s)
						var uv2: Variant = arrays[Mesh.ARRAY_TEX_UV2] if arrays.size() > Mesh.ARRAY_TEX_UV2 else null
						if not (uv2 is PackedVector2Array) or (uv2 as PackedVector2Array).is_empty():
							missing_surfaces += 1
			for ch in n.get_children():
				stack.append(ch)
	return {
		"ok": missing_surfaces == 0,
		"total_surfaces": total_surfaces,
		"missing_surfaces": missing_surfaces,
		"ms": Time.get_ticks_msec() - t0,
	}


static func refresh_reflection_probes(root: Node3D) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var refreshed := 0
	var scan_root: Node = (root.get_parent() if root and root.get_parent() else root)
	if scan_root and is_instance_valid(scan_root):
		var stack: Array[Node] = [scan_root]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			if n is ReflectionProbe:
				var probe := n as ReflectionProbe
				var prev := probe.update_mode
				probe.update_mode = ReflectionProbe.UPDATE_ONCE
				if prev == ReflectionProbe.UPDATE_ALWAYS:
					probe.update_mode = ReflectionProbe.UPDATE_ALWAYS
				refreshed += 1
			for ch in n.get_children():
				stack.append(ch)
	return {"ok": true, "refreshed": refreshed, "ms": Time.get_ticks_msec() - t0}


static func run_pipeline(root: Node3D, options: Dictionary = {}) -> Dictionary:
	var t_all := Time.get_ticks_msec()
	var stages: Array[Dictionary] = []
	var issues: Array[Dictionary] = []
	if root == null or not is_instance_valid(root):
		return {"ok": false, "issues": issues, "stages": stages, "total_ms": 0}

	var do_sanity := bool(options.get("sanity", true))
	var do_geom := bool(options.get("geometry", true))
	var do_occ := bool(options.get("occluder", true))
	var do_nav := bool(options.get("navmesh", true))
	var do_lm := bool(options.get("lightmap", false))

	if do_sanity:
		var t0 := Time.get_ticks_msec()
		issues = HFBakeSanity.run_checks(root)
		HFBakeSanity.log_report(issues)
		stages.append({
			"name": "sanity",
			"ok": true,
			"ms": Time.get_ticks_msec() - t0,
			"detail": HFBakeSanity.format_summary(issues),
		})

	if do_lm and "bake_lightmap_uv2" in root and not bool(root.get("bake_lightmap_uv2")):
		root.set("bake_lightmap_uv2", true)

	if do_geom:
		var t1 := Time.get_ticks_msec()
		var raw_bake: Variant = root.bake()
		var bake_res: Variant = await raw_bake if raw_bake is Signal else raw_bake
		var ok_geom: bool = (bake_res == true) if (bake_res is bool) else true
		if not (bake_res is bool) and root.has_method("get_last_bake_status"):
			var st: Variant = root.call("get_last_bake_status")
			if st is int:
				# BakeStatus.SUCCESS == 1, NOTHING_TO_DO == 4
				ok_geom = (int(st) == 1 or int(st) == 4)
		stages.append({
			"name": "geometry",
			"ok": ok_geom,
			"ms": Time.get_ticks_msec() - t1,
			"detail": "Geometry baked" if ok_geom else "Geometry bake failed",
		})

	var baked := root.get_node_or_null("BakedGeometry") as Node3D
	if baked == null and "baked_container" in root:
		baked = root.baked_container as Node3D

	if baked != null:
		var uv2_res := validate_baked_uv2(baked)
		stages.append({
			"name": "uv2_check",
			"ok": bool(uv2_res.get("ok", true)),
			"ms": int(uv2_res.get("ms", 0)),
			"detail": "UV2 missing: %d/%d" % [int(uv2_res.get("missing_surfaces", 0)), int(uv2_res.get("total_surfaces", 0))],
		})

	if do_occ and baked != null:
		var occ_res := build_occluder_from_baked(root, baked)
		stages.append({
			"name": "occluder",
			"ok": bool(occ_res.get("ok", false)),
			"ms": int(occ_res.get("ms", 0)),
			"detail": "Occluder: %d tris" % int(occ_res.get("triangles", 0)),
		})

	if do_nav and baked != null and "bake_system" in root and root.bake_system != null:
		var t2 := Time.get_ticks_msec()
		root.bake_system.bake_navmesh(baked)
		stages.append({
			"name": "navmesh",
			"ok": true,
			"ms": Time.get_ticks_msec() - t2,
			"detail": "NavMesh baked",
		})

	var probe_res := refresh_reflection_probes(root)
	stages.append({
		"name": "reflection_probes",
		"ok": true,
		"ms": int(probe_res.get("ms", 0)),
		"detail": "Probes refreshed: %d" % int(probe_res.get("refreshed", 0)),
	})

	if do_lm:
		var t3 := Time.get_ticks_msec()
		var ensure_cb: Variant = options.get("ensure_baked_view_cb", Callable())
		if ensure_cb is Callable and (ensure_cb as Callable).is_valid():
			(ensure_cb as Callable).call()
		if baked != null and is_instance_valid(baked):
			baked.visible = true
		if DisplayServer.get_name() != "headless":
			var scene_root := root.get_tree().edited_scene_root if root.get_tree() else null
			var lgis: Array = HFLightmapBake.find_all(scene_root) if scene_root else []
			var lgi: LightmapGI = lgis[0] as LightmapGI if not lgis.is_empty() else null
			if lgi != null:
				var lm_ok: bool = await HFLightmapBake.trigger_editor_bake(root.get_tree(), lgi)
				stages.append({
					"name": "lightmap",
					"ok": lm_ok,
					"ms": Time.get_ticks_msec() - t3,
					"detail": "LightmapGI triggered" if lm_ok else "LightmapGI bake button not found",
				})
			else:
				stages.append({
					"name": "lightmap",
					"ok": false,
					"ms": Time.get_ticks_msec() - t3,
					"detail": "No LightmapGI found in scene",
				})

	var total_ms := Time.get_ticks_msec() - t_all
	var parts: PackedStringArray = PackedStringArray()
	for st in stages:
		parts.append("%s=%dms" % [str(st["name"]), int(st["ms"])])
	if root.has_method("_log"):
		root._log("Bake Pipeline (%dms): %s" % [total_ms, ", ".join(parts)])
	return {
		"ok": true,
		"issues": issues,
		"stages": stages,
		"total_ms": total_ms,
	}
