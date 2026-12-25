@tool
class_name HFBakeSanity
extends RefCounted
## Pre-bake 8-point level sanity checks:
## Original 4 Lightmap/Performance checks:
##   1. uv2_missing: GI_MODE_STATIC meshes missing ARRAY_TEX_UV2
##   2. small_static_prop: small non-brush meshes (<0.3m min side) with GI_MODE_STATIC
##   3. realtime_shadow_light: OmniLight3D/SpotLight3D with shadow_enabled and != BAKE_STATIC
##   4. thin_wall_brush: solid non-degenerate brushes thinner than 0.2m (light leak risk)
## Structural & Logic checks:
##   5. missing_material: visible solid brush faces without material
##   6. degenerate_brush: zero-thickness / under-4-face brushes
##   7. unwired_logic: trigger_* / func_button / logic_relay with no I/O wires
##   8. spawn_and_bounds: missing player spawn or >1000m out-of-bounds

@warning_ignore_start("shadowed_global_identifier")
const DraftBrush = preload("brush_instance.gd")
const DraftEntity = preload("draft_entity.gd")
const HFBrushEntity = preload("hf_brush_entity.gd")
const HFLog = preload("hf_log.gd")
const HFConsoleLogType = preload("hf_console_log.gd")
@warning_ignore_restore("shadowed_global_identifier")

const EDITOR_HELPER_NAMES := [
	"EditorGrid",
	"SubtractPreview",
	"HoverOutline",
	"CordonWireframe",
	"DraftBrushes",
	"PendingCuts",
	"CommittedCuts",
]

const MAX_WORLD_EXTENT := 1000.0
const MIN_WALL_THICKNESS := 0.2
const MIN_STATIC_PROP_EXTENT := 0.3
const LOGIC_CLASSES := ["func_button", "logic_relay"]


static func run_checks(root: Node3D) -> Array[Dictionary]:
	var issues: Array[Dictionary] = []
	if root == null or not is_instance_valid(root):
		return issues

	var brushes: Array = _collect_brushes(root)
	var entities: Array = _collect_entities(root)

	for b in brushes:
		var draft := b as DraftBrush
		var cls := HFBrushEntity.entity_class(draft)
		var min_side := minf(draft.size.x, minf(draft.size.y, draft.size.z))
		if min_side < 0.01 or draft.faces.size() < 4:
			issues.append({
				"code": "degenerate_brush",
				"severity": "error",
				"message": "Degenerate brush '%s' (size=%s, faces=%d)" % [draft.name, draft.size, draft.faces.size()],
				"node": draft,
			})
		elif (
			draft.operation == CSGShape3D.OPERATION_UNION
			and not HFBrushEntity.is_volume(draft)
			and min_side < MIN_WALL_THICKNESS
		):
			issues.append({
				"code": "thin_wall_brush",
				"severity": "warn",
				"message": "Thin wall brush '%s' (min side %.3fm < %.1fm) may leak light" % [draft.name, min_side, MIN_WALL_THICKNESS],
				"node": draft,
			})

		if (
			draft.operation == CSGShape3D.OPERATION_UNION
			and not HFBrushEntity.is_volume(draft)
			and draft.material_override == null
		):
			var missing_count := 0
			for f in draft.faces:
				if f != null and not f.is_hidden() and int(f.material_idx) < 0:
					missing_count += 1
			if missing_count > 0:
				issues.append({
					"code": "missing_material",
					"severity": "warn",
					"message": "Brush '%s' has %d visible face(s) without material" % [draft.name, missing_count],
					"node": draft,
				})

		if cls.begins_with("trigger_") or LOGIC_CLASSES.has(cls):
			var wires = draft.get_meta(HFBrushEntity.OUTPUTS_META, [])
			if not (wires is Array) or (wires as Array).is_empty():
				issues.append({
					"code": "unwired_logic",
					"severity": "warn",
					"message": "Logic brush '%s' (%s) has no output wires" % [draft.name, cls],
					"node": draft,
				})

		if draft.position.length() > MAX_WORLD_EXTENT:
			issues.append({
				"code": "spawn_and_bounds",
				"severity": "warn",
				"message": "Brush '%s' is outside %.0fm bounds (%s)" % [draft.name, MAX_WORLD_EXTENT, draft.position],
				"node": draft,
			})

	var has_spawn := false
	for ent in entities:
		var ecls := str(ent.entity_class) if "entity_class" in ent else ""
		if ecls.begins_with("info_player") or ecls.contains("player_start") or ent.name.to_lower().contains("playerspawn"):
			has_spawn = true
		if LOGIC_CLASSES.has(ecls) or ecls.begins_with("trigger_"):
			var ewires = ent.get_meta(HFBrushEntity.OUTPUTS_META, [])
			if not (ewires is Array) or (ewires as Array).is_empty():
				issues.append({
					"code": "unwired_logic",
					"severity": "warn",
					"message": "Logic entity '%s' (%s) has no output wires" % [ent.name, ecls],
					"node": ent,
				})
		if ent is Node3D and (ent as Node3D).position.length() > MAX_WORLD_EXTENT:
			issues.append({
				"code": "spawn_and_bounds",
				"severity": "warn",
				"message": "Entity '%s' is outside %.0fm bounds" % [ent.name, MAX_WORLD_EXTENT],
				"node": ent,
			})

	var scan_root: Node = root.get_parent() if root.get_parent() else root
	_scan_scene_bake_checks(scan_root, issues)

	if not has_spawn:
		has_spawn = _tree_has_spawn(scan_root)
	if not has_spawn:
		issues.append({
			"code": "spawn_and_bounds",
			"severity": "warn",
			"message": "No player spawn (info_player_start / PlayerSpawn) found in scene",
			"node": root,
		})

	return issues


static func _is_editor_helper(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return true
	if bool(node.get_meta(&"_hf_editor_only", false)):
		return true
	if node is DraftBrush:
		return true
	var n := String(node.name)
	if EDITOR_HELPER_NAMES.has(n):
		return true
	if n.begins_with("Carved_") or n.begins_with("_HF"):
		return true
	return false


static func _scan_scene_bake_checks(node: Node, issues: Array[Dictionary]) -> void:
	if _is_editor_helper(node):
		return
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.gi_mode == GeometryInstance3D.GI_MODE_STATIC and mi.mesh != null:
			var has_uv2 := true
			for s in mi.mesh.get_surface_count():
				var arrays := mi.mesh.surface_get_arrays(s)
				var uv2: Variant = arrays[Mesh.ARRAY_TEX_UV2] if arrays.size() > Mesh.ARRAY_TEX_UV2 else null
				if not (uv2 is PackedVector2Array) or (uv2 as PackedVector2Array).is_empty():
					has_uv2 = false
					break
			if not has_uv2:
				issues.append({
					"code": "uv2_missing",
					"severity": "error",
					"message": "Static mesh '%s' has GI_MODE_STATIC but is missing UV2" % mi.name,
					"node": mi,
				})
			var aabb := mi.mesh.get_aabb()
			var sz := aabb.size * mi.scale.abs()
			var min_dim := minf(sz.x, minf(sz.y, sz.z))
			if min_dim > 0.0 and min_dim < MIN_STATIC_PROP_EXTENT:
				issues.append({
					"code": "small_static_prop",
					"severity": "warn",
					"message": "Small prop '%s' (min %.2fm < %.1fm) uses GI_MODE_STATIC — switch to GI_MODE_DYNAMIC" % [mi.name, min_dim, MIN_STATIC_PROP_EXTENT],
					"node": mi,
				})
	elif node is OmniLight3D or node is SpotLight3D:
		var light := node as Light3D
		if light.shadow_enabled and light.light_bake_mode != Light3D.BAKE_STATIC:
			issues.append({
				"code": "realtime_shadow_light",
				"severity": "warn",
				"message": "Light '%s' has realtime shadow_enabled (bake_mode != BAKE_STATIC)" % light.name,
				"node": light,
			})
	for ch in node.get_children():
		_scan_scene_bake_checks(ch, issues)


static func format_summary(issues: Array[Dictionary]) -> String:
	if issues.is_empty():
		return "Sanity Check: 0 issues"
	var errs := 0
	var warns := 0
	for it in issues:
		if str(it.get("severity", "warn")) == "error":
			errs += 1
		else:
			warns += 1
	return "Sanity Check: %d error(s), %d warning(s)" % [errs, warns]


static func log_report(issues: Array[Dictionary]) -> void:
	if issues.is_empty():
		print("[HammerForge] Sanity Check passed: 0 issues.")
		return
	var console_log = HFConsoleLogType.shared()
	for it in issues:
		var msg := "[%s] %s" % [str(it.get("code", "")), str(it.get("message", ""))]
		var lvl := (
			HFConsoleLogType.Level.ERROR
			if str(it.get("severity", "warn")) == "error"
			else HFConsoleLogType.Level.WARN
		)
		if console_log != null:
			console_log.append(lvl, msg, "sanity")
		else:
			HFLog.warn(msg)


static func _collect_brushes(root: Node3D) -> Array:
	var out: Array = []
	var containers: Array = []
	if "draft_brushes_node" in root and root.draft_brushes_node:
		containers.append(root.draft_brushes_node)
	else:
		containers.append(root)
	for c in containers:
		for ch in c.get_children():
			if ch is DraftBrush and is_instance_valid(ch) and not ch.is_queued_for_deletion():
				out.append(ch)
	return out


static func _collect_entities(root: Node3D) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	var containers: Array = []
	if "entities_node" in root and root.entities_node != null and is_instance_valid(root.entities_node):
		containers.append(root.entities_node)
	var named_entities := root.get_node_or_null("Entities")
	if named_entities != null and not containers.has(named_entities):
		containers.append(named_entities)
	var parent: Node = root.get_parent() if root.get_parent() else root
	if not containers.has(parent):
		containers.append(parent)
	if root != parent and not containers.has(root):
		containers.append(root)
	for c in containers:
		for ch in c.get_children():
			if ch is DraftEntity and is_instance_valid(ch) and not seen.has(ch.get_instance_id()):
				seen[ch.get_instance_id()] = true
				out.append(ch)
	return out


static func _tree_has_spawn(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	var nl := node.name.to_lower()
	if node.is_in_group("player_spawn") or nl.contains("playerspawn") or nl.contains("player_start"):
		return true
	if node is DraftEntity:
		var ecls := str((node as DraftEntity).entity_class).to_lower()
		if ecls.begins_with("info_player") or ecls.contains("player_start"):
			return true
	for ch in node.get_children():
		if _tree_has_spawn(ch):
			return true
	return false
