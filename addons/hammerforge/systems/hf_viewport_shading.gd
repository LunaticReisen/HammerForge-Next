@tool
class_name HFViewportShading
extends RefCounted
## Non-destructive 3D viewport shading modes for HammerForge Next.
##
## Supports:
## - X-Ray (Alt+Z): semi-transparent rendering that preserves face textures and
##   shows inner/back faces without modifying source material resources.
##   Two rendering styles are offered:
##     * SMOOTH_DUAL_PASS (0): cull_front back pass + next_pass cull_back front
##       pass, both depth-write disabled. Smooth with no dither grain and no
##       single-brush inside/outside flipping.
##     * ALPHA_HASH (1): single-pass CULL_DISABLED with TRANSPARENCY_ALPHA_HASH.
##       Pixel-accurate depth ordering (zero Z-flipping on overlapping brushes).
## - Wireframe (Shift+Z): toggles Godot's native Viewport.DEBUG_DRAW_WIREFRAME.

@warning_ignore_start("shadowed_global_identifier")
const HFBrushEntity = preload("../hf_brush_entity.gd")
const DraftBrush = preload("../brush_instance.gd")
@warning_ignore_restore("shadowed_global_identifier")

enum XRayStyle { SMOOTH_DUAL_PASS = 0, ALPHA_HASH = 1 }

const MIN_OPACITY := 0.15
const MAX_OPACITY := 0.85

var xray_enabled: bool = false
var wireframe_enabled: bool = false
var wireframe_overlay_enabled: bool = false
var xray_style: int = XRayStyle.SMOOTH_DUAL_PASS
var xray_opacity: float = 0.40

var _mat_cache: Dictionary = {}  # String -> Material
## instance_id -> {
##   "mesh": MeshInstance3D,
##   "used_override": bool,
##   "orig_override": Material,
##   "orig_surfaces": Array,
## }
var _applied: Dictionary = {}
var _wire_overlay_applied: Dictionary = {}  # instance_id -> {"mesh": MeshInstance3D, "orig_overlay": Material}
var _wire_overlay_mat: ShaderMaterial = null


func configure(style: int, opacity: float, root: Node = null) -> void:
	var new_style := clampi(style, XRayStyle.SMOOTH_DUAL_PASS, XRayStyle.ALPHA_HASH)
	var new_opacity := clampf(opacity, MIN_OPACITY, MAX_OPACITY)
	if new_style == xray_style and is_equal_approx(new_opacity, xray_opacity):
		return
	xray_style = new_style
	xray_opacity = new_opacity
	_mat_cache.clear()
	if xray_enabled:
		# Re-apply fresh cached materials on every tracked mesh.
		restore_all()
		sync_root(root)


func set_xray(enabled: bool, root: Node) -> bool:
	if root != null and is_instance_valid(root):
		root.set_meta(&"_hf_viewport_xray", enabled)
	if xray_enabled == enabled:
		if enabled:
			sync_root(root)
		return xray_enabled
	xray_enabled = enabled
	if xray_enabled:
		sync_root(root)
	else:
		restore_all()
	return xray_enabled


func toggle_xray(root: Node) -> bool:
	return set_xray(not xray_enabled, root)


func set_wireframe(enabled: bool, root: Node = null) -> bool:
	wireframe_enabled = enabled
	if root != null and is_instance_valid(root):
		root.set_meta(&"_hf_viewport_wireframe", enabled)
	if Engine.is_editor_hint() and DisplayServer.get_name() != "headless":
		var mode := (
			Viewport.DEBUG_DRAW_WIREFRAME if enabled else Viewport.DEBUG_DRAW_DISABLED
		)
		for i in range(4):
			var vp: SubViewport = EditorInterface.get_editor_viewport_3d(i)
			if vp != null and is_instance_valid(vp):
				vp.debug_draw = mode
	return wireframe_enabled


func toggle_wireframe(root: Node = null) -> bool:
	return set_wireframe(not wireframe_enabled, root)


func set_wireframe_overlay(enabled: bool, root: Node) -> bool:
	wireframe_overlay_enabled = enabled
	if root != null and is_instance_valid(root):
		root.set_meta(&"_hf_wireframe_overlay", enabled)
	if enabled:
		sync_wireframe_overlay(root)
	else:
		restore_wireframe_overlay(root)
	return wireframe_overlay_enabled


func toggle_wireframe_overlay(root: Node) -> bool:
	return set_wireframe_overlay(not wireframe_overlay_enabled, root)


func sync_wireframe_overlay(root: Node) -> void:
	if root != null and is_instance_valid(root):
		root.set_meta(&"_hf_wireframe_overlay", wireframe_overlay_enabled)
		if root.has_method("get_all_draft_brushes"):
			for b in root.get_all_draft_brushes():
				if b == null or not is_instance_valid(b):
					continue
				if b is DraftBrush and (b as DraftBrush).has_method("_sync_visual_overlays"):
					(b as DraftBrush)._sync_visual_overlays()
	if not wireframe_overlay_enabled or root == null or not is_instance_valid(root):
		if not _wire_overlay_applied.is_empty():
			_restore_overlay_entries()
		return
	var mat := _get_or_create_wire_overlay_material()
	var targets: Array[MeshInstance3D] = []
	var seen: Dictionary = {}
	var sp = root.get("subtract_preview")
	if sp != null and is_instance_valid(sp):
		var pcont = sp.get("_preview_container")
		if pcont is Node3D and is_instance_valid(pcont) and (pcont as Node3D).visible:
			_collect_meshes_recursive(pcont as Node, targets, seen, true)
	var baked = root.get("baked_container")
	if baked is Node3D and is_instance_valid(baked) and (baked as Node3D).visible:
		_collect_meshes_recursive(baked as Node, targets, seen, true)

	var keep_ids: Dictionary = {}
	for mi in targets:
		var iid := mi.get_instance_id()
		keep_ids[iid] = true
		if not _wire_overlay_applied.has(iid):
			_wire_overlay_applied[iid] = {"mesh": mi, "orig_overlay": mi.material_overlay}
		if mi.material_overlay != mat:
			mi.material_overlay = mat

	var stale: Array = []
	for iid in _wire_overlay_applied.keys():
		if not keep_ids.has(iid):
			stale.append(iid)
	for iid in stale:
		_restore_overlay_entry(_wire_overlay_applied[iid])
		_wire_overlay_applied.erase(iid)


func restore_wireframe_overlay(root: Node = null) -> void:
	_restore_overlay_entries()
	if root != null and is_instance_valid(root):
		root.set_meta(&"_hf_wireframe_overlay", false)
		if root.has_method("get_all_draft_brushes"):
			for b in root.get_all_draft_brushes():
				if b == null or not is_instance_valid(b):
					continue
				if b is DraftBrush and (b as DraftBrush).has_method("_sync_visual_overlays"):
					(b as DraftBrush)._sync_visual_overlays()


func _restore_overlay_entries() -> void:
	for entry in _wire_overlay_applied.values():
		_restore_overlay_entry(entry)
	_wire_overlay_applied.clear()


func _restore_overlay_entry(entry: Dictionary) -> void:
	var mi = entry.get("mesh", null)
	if mi == null or not is_instance_valid(mi):
		return
	(mi as MeshInstance3D).material_overlay = entry.get("orig_overlay", null)


func _get_or_create_wire_overlay_material() -> ShaderMaterial:
	if _wire_overlay_mat != null:
		return _wire_overlay_mat
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode wireframe, unshaded, cull_disabled, depth_draw_never;
void fragment() {
	ALBEDO = vec3(0.88, 0.95, 1.0);
	ALPHA = 0.55;
}
"""
	_wire_overlay_mat = ShaderMaterial.new()
	_wire_overlay_mat.shader = sh
	_wire_overlay_mat.render_priority = 4
	return _wire_overlay_mat


func sync_root(root: Node) -> void:
	if not xray_enabled or root == null or not is_instance_valid(root):
		if not _applied.is_empty():
			restore_all()
		return

	var targets := _collect_targets(root)
	var keep_ids: Dictionary = {}
	for mi in targets:
		var iid := mi.get_instance_id()
		keep_ids[iid] = true
		_apply_to_mesh(mi)

	# Restore any mesh that left eligibility (deleted, hidden, switched out, etc.)
	var stale_ids: Array = []
	for iid in _applied.keys():
		if not keep_ids.has(iid):
			stale_ids.append(iid)
	for iid in stale_ids:
		_restore_entry(_applied[iid])
		_applied.erase(iid)


func restore_all() -> void:
	for entry in _applied.values():
		_restore_entry(entry)
	_applied.clear()


func shutdown() -> void:
	restore_all()
	restore_wireframe_overlay()
	set_wireframe(false)
	_mat_cache.clear()
	_wire_overlay_mat = null


func _collect_targets(root: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var seen: Dictionary = {}

	# 1. Visible solid DraftBrushes (skip subtractive cutters and live-bake-hidden drafts)
	if root.has_method("get_all_draft_brushes"):
		var brushes: Array = root.get_all_draft_brushes()
		for b in brushes:
			if b == null or not is_instance_valid(b):
				continue
			if b is Node3D and not (b as Node3D).visible:
				continue
			if bool(b.get_meta(&"hf_live_bake_hidden", false)):
				continue
			if b is DraftBrush:
				var db := b as DraftBrush
				if db.operation == CSGShape3D.OPERATION_SUBTRACTION:
					continue
			var mi := b.get("mesh_instance") as MeshInstance3D
			if mi != null and is_instance_valid(mi) and mi.mesh != null and not seen.has(mi.get_instance_id()):
				seen[mi.get_instance_id()] = true
				out.append(mi)

	# 2. Visible Carved_* preview meshes from SubtractPreview
	var sp = root.get("subtract_preview")
	if sp != null and is_instance_valid(sp):
		var pcont = sp.get("_preview_container")
		if pcont is Node3D and is_instance_valid(pcont) and (pcont as Node3D).visible:
			_collect_meshes_recursive(pcont as Node, out, seen, true)

	# 3. Visible BakedGeometry meshes
	var baked = root.get("baked_container")
	if baked is Node3D and is_instance_valid(baked) and (baked as Node3D).visible:
		_collect_meshes_recursive(baked as Node, out, seen, true)

	return out


func _collect_meshes_recursive(
	node: Node, out: Array[MeshInstance3D], seen: Dictionary, require_visible: bool
) -> void:
	if node == null or not is_instance_valid(node):
		return
	if require_visible and node is Node3D and not (node as Node3D).visible:
		return
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null and not seen.has(mi.get_instance_id()):
			seen[mi.get_instance_id()] = true
			out.append(mi)
	for ch in node.get_children():
		_collect_meshes_recursive(ch, out, seen, require_visible)


func _apply_to_mesh(mi: MeshInstance3D) -> void:
	if mi == null or not is_instance_valid(mi) or mi.mesh == null:
		return
	var iid := mi.get_instance_id()
	var scount := mi.mesh.get_surface_count()
	if not _applied.has(iid):
		var orig_surfaces: Array = []
		for s in range(scount):
			orig_surfaces.append(mi.get_surface_override_material(s))
		_applied[iid] = {
			"mesh": mi,
			"used_override": mi.material_override != null,
			"orig_override": mi.material_override,
			"orig_surfaces": orig_surfaces,
		}
	var entry: Dictionary = _applied[iid]
	var used_override: bool = bool(entry.get("used_override", false))
	if used_override:
		var src_mat: Material = entry.get("orig_override", null)
		var xray_mat := _get_or_create_xray_material(src_mat)
		if mi.material_override != xray_mat:
			mi.material_override = xray_mat
		return

	var orig_surfaces: Array = entry.get("orig_surfaces", [])
	# If mesh rebuilt with more surfaces, pad orig_surfaces safely.
	while orig_surfaces.size() < scount:
		orig_surfaces.append(null)
	entry["orig_surfaces"] = orig_surfaces
	for s in range(scount):
		var orig_ov: Material = orig_surfaces[s]
		var src_mat: Material = orig_ov if orig_ov != null else mi.mesh.surface_get_material(s)
		var xray_mat := _get_or_create_xray_material(src_mat)
		if mi.get_surface_override_material(s) != xray_mat:
			mi.set_surface_override_material(s, xray_mat)


func _restore_entry(entry: Dictionary) -> void:
	var mi = entry.get("mesh", null)
	if mi == null or not is_instance_valid(mi):
		return
	var mesh_inst := mi as MeshInstance3D
	if bool(entry.get("used_override", false)):
		mesh_inst.material_override = entry.get("orig_override", null)
	else:
		var orig_surfaces: Array = entry.get("orig_surfaces", [])
		var scount := mesh_inst.mesh.get_surface_count() if mesh_inst.mesh != null else 0
		for s in range(mini(orig_surfaces.size(), scount)):
			mesh_inst.set_surface_override_material(s, orig_surfaces[s])


func _get_or_create_xray_material(src: Material) -> Material:
	var info := _extract_albedo(src)
	var tex: Texture2D = info["texture"]
	var col: Color = info["color"]
	var tex_key := str(tex.get_instance_id()) if tex != null else "none"
	var cache_key := "%d|%.3f|%s|%.3f_%.3f_%.3f" % [
		xray_style, xray_opacity, tex_key, col.r, col.g, col.b
	]
	if _mat_cache.has(cache_key):
		return _mat_cache[cache_key]

	var mat: Material
	if xray_style == XRayStyle.ALPHA_HASH:
		var hm := StandardMaterial3D.new()
		hm.cull_mode = BaseMaterial3D.CULL_DISABLED
		hm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
		hm.alpha_hash_scale = 1.0
		hm.albedo_texture = tex
		hm.albedo_color = Color(col.r, col.g, col.b, xray_opacity)
		hm.roughness = 0.85
		hm.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		mat = hm
	else:
		var back := StandardMaterial3D.new()
		back.cull_mode = BaseMaterial3D.CULL_FRONT
		back.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		back.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		back.albedo_texture = tex
		back.albedo_color = Color(col.r * 0.82, col.g * 0.82, col.b * 0.82, xray_opacity * 0.85)
		back.roughness = 0.85
		back.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL

		var front := StandardMaterial3D.new()
		front.cull_mode = BaseMaterial3D.CULL_BACK
		front.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		front.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		front.albedo_texture = tex
		front.albedo_color = Color(col.r, col.g, col.b, xray_opacity)
		front.roughness = 0.85
		front.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		back.next_pass = front
		mat = back

	_mat_cache[cache_key] = mat
	return mat


static func _extract_albedo(mat: Material) -> Dictionary:
	var tex: Texture2D = null
	var col := Color(0.78, 0.80, 0.84, 1.0)
	if mat is BaseMaterial3D:
		var bm := mat as BaseMaterial3D
		tex = bm.albedo_texture
		col = bm.albedo_color
	elif mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		for tex_param in ["albedo_base", "albedo_texture", "albedo_tex", "main_tex"]:
			var v: Variant = sm.get_shader_parameter(tex_param)
			if v is Texture2D:
				tex = v as Texture2D
				break
		for col_param in ["tint_base", "albedo_color", "base_color"]:
			var cv: Variant = sm.get_shader_parameter(col_param)
			if cv is Color:
				col = cv as Color
				break
	return {"texture": tex, "color": col}
