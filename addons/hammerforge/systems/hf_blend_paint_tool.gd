@tool
class_name HFBlendPaintTool
extends RefCounted
## 3D viewport Source 2-style vertex-color Blend Paint tool.
##
## Works directly on quad DraftBrush faces:
## - First stroke auto-creates a flat zero-displacement subdivision (default 8x8, power=3)
##   so the brush silhouette and collision stay untouched.
## - Writes RGBA vertex weights into `HFDisplacementData.blend_colors` (Base = 1-(R+G+B),
##   R/G/B layers), immediately visible in Draft preview and baked identically to ARRAY_COLOR.
## - Supports Shift erase back to Base, 1-4 channel switching, Ctrl+Wheel / [ ] radius resize,
##   Weight Heatmap preview, Reset, and single-step Undo/Redo per stroke.

const HFBlendMaterialHelperType = preload("hf_blend_material_helper.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFPluginToolModesType = preload("../plugin_tool_modes.gd")
const FaceDataType = preload("../face_data.gd")

const MIN_RADIUS := 0.2
const MAX_RADIUS := 12.0
const CURSOR_NODE_NAME := "_HFBlendPaintCursor"
const CURSOR_SEGMENTS := 40

var active: bool = false
var active_channel: int = 1  # 0=Base, 1=R, 2=G, 3=B
var radius: float = 1.5
var strength: float = 0.65
var hardness: float = 0.5
var subdiv_power: int = 3  # 2=4x4, 3=8x8, 4=16x16
var weight_preview: bool = false
var lock_single_brush: bool = false
var _locked_brush: Node3D = null

var _stroking: bool = false
var _stroke_before: Dictionary = {}  # brush_id -> geometry_state()
var _stroke_brushes: Dictionary = {}  # brush_id -> DraftBrush
var _cursor_node: MeshInstance3D = null
var _cursor_mesh: ImmediateMesh = null
var _cursor_mat: StandardMaterial3D = null
var _last_hover_brush: Node3D = null
var _last_hover_face_idx: int = -1
var _last_hover_pos: Vector3 = Vector3.ZERO
var _last_hover_normal: Vector3 = Vector3.UP
var _shift_held: bool = false
var _active_blend_mat: ShaderMaterial = null
var _warned_carved_brush_ids: Dictionary = {}
var _suspended_carved_brushes: Array[Node3D] = []
var _stroke_plugin: Object = null
var _has_last_stroke_pos: bool = false
var _last_stroke_pos: Vector3 = Vector3.ZERO


func set_active(enabled: bool, root: Node = null, plugin: Object = null) -> void:
	if active == enabled:
		if not enabled:
			_hide_cursor()
		return
	active = enabled
	_warned_carved_brush_ids.clear()
	if not active:
		if root != null and is_instance_valid(root):
			root.set_meta(&"_hf_blend_paint_active", false)
		if _stroking:
			end_stroke(plugin, root)
		if weight_preview:
			set_weight_preview(false, root)
		_resume_suspended_brushes(root)
		_hide_cursor()
		_last_hover_brush = null
		_last_hover_face_idx = -1
		_locked_brush = null
		_has_last_stroke_pos = false
		var p_restore: Object = plugin if plugin != null else _stroke_plugin
		_stroke_plugin = null
		if (
			p_restore != null
			and p_restore.get("_vertex_mode") != true
			and p_restore.has_method("_sync_vertex_gizmo_visibility")
		):
			p_restore._sync_vertex_gizmo_visibility(false)
		_notify_live_bake_sync(root)
	else:
		_stroke_plugin = plugin
		if root != null and is_instance_valid(root):
			root.set_meta(&"_hf_blend_paint_active", true)
		var active_mat := get_active_blend_material(root)
		if active_mat != null:
			var info := HFBlendMaterialHelperType.get_slot_info(active_mat, active_channel)
			if active_channel == 0 or info.get("texture") == null:
				active_channel = pick_default_paint_channel(active_mat)
		elif active_channel == 0:
			active_channel = 1
		_sync_weight_preview_for_level(root)
		_notify_live_bake_sync(root)


func pick_default_paint_channel(mat: ShaderMaterial) -> int:
	if mat == null:
		return 1
	for ch in [1, 2, 3]:
		var info := HFBlendMaterialHelperType.get_slot_info(mat, ch)
		if info.get("texture") != null:
			return ch
	return 1


func _resume_suspended_brushes(root: Node) -> void:
	if root != null and root.get("subtract_preview") != null:
		var sp = root.subtract_preview
		if sp.has_method("resume_brush"):
			for b in _suspended_carved_brushes:
				if b != null and is_instance_valid(b):
					sp.resume_brush(b)
	_suspended_carved_brushes.clear()


func cleanup(root: Node = null) -> void:
	if _stroking:
		_stroking = false
		_has_last_stroke_pos = false
		_stroke_before.clear()
		_stroke_brushes.clear()
	if weight_preview and root != null:
		set_weight_preview(false, root)
	_resume_suspended_brushes(root)
	_warned_carved_brush_ids.clear()
	if _cursor_node and is_instance_valid(_cursor_node):
		if _cursor_node.get_parent():
			_cursor_node.get_parent().remove_child(_cursor_node)
		_cursor_node.queue_free()
	_cursor_node = null
	_cursor_mesh = null
	_cursor_mat = null
	var p_restore: Object = _stroke_plugin
	_stroke_plugin = null
	active = false
	if (
		p_restore != null
		and p_restore.get("_vertex_mode") != true
		and p_restore.has_method("_sync_vertex_gizmo_visibility")
	):
		p_restore._sync_vertex_gizmo_visibility(false)


func set_channel(ch: int) -> void:
	active_channel = clampi(ch, 0, 3)


func set_radius(r: float) -> void:
	radius = clampf(r, MIN_RADIUS, MAX_RADIUS)
	if active and _cursor_node and _cursor_node.visible:
		_draw_cursor(_last_hover_pos, _last_hover_normal, _shift_held)


func set_strength(s: float) -> void:
	strength = clampf(s, 0.05, 1.0)


func set_hardness(h: float) -> void:
	hardness = clampf(h, 0.0, 1.0)


func set_active_blend_material(mat: ShaderMaterial) -> void:
	_active_blend_mat = mat


func get_active_blend_material(root: Node = null) -> ShaderMaterial:
	if _active_blend_mat != null and is_instance_valid(_active_blend_mat):
		return _active_blend_mat
	if root != null and root.get("material_manager") != null:
		for m in root.material_manager.materials:
			if m is ShaderMaterial and HFBlendMaterialHelperType.is_blend_material(m as Material):
				return m as ShaderMaterial
	return null


func set_weight_preview(enabled: bool, root: Node = null) -> void:
	weight_preview = enabled
	_sync_weight_preview_for_level(root)


func set_lock_single_brush(enabled: bool, preferred_brush: Node3D = null) -> void:
	lock_single_brush = enabled
	if not lock_single_brush:
		_locked_brush = null
		return
	if (
		preferred_brush != null
		and is_instance_valid(preferred_brush)
		and preferred_brush.get("operation") != CSGShape3D.OPERATION_SUBTRACTION
	):
		_locked_brush = preferred_brush
	elif (
		_last_hover_brush != null
		and is_instance_valid(_last_hover_brush)
		and _last_hover_brush.get("operation") != CSGShape3D.OPERATION_SUBTRACTION
	):
		_locked_brush = _last_hover_brush
	else:
		_locked_brush = null


func _sync_weight_preview_for_level(root: Node) -> void:
	var mats: Array = []
	if _active_blend_mat != null and is_instance_valid(_active_blend_mat):
		mats.append(_active_blend_mat)
	if root != null and root.get("material_manager") != null:
		for m in root.material_manager.materials:
			if m != null and not mats.has(m):
				mats.append(m)
	HFBlendMaterialHelperType.set_weight_preview_on_materials(mats, weight_preview)


static func _is_face_front_facing(fn: Vector3, world_hit: Vector3, camera: Camera3D) -> bool:
	if camera == null or not is_instance_valid(camera):
		return true
	var to_cam: Vector3 = (
		camera.global_basis.z
		if camera.projection == Camera3D.PROJECTION_ORTHOGONAL
		else (camera.global_position - world_hit).normalized()
	)
	return fn.dot(to_cam) > -0.05


static func _brush_world_aabb(brush: Node3D) -> AABB:
	var faces: Array = brush.get("faces") if brush.get("faces") is Array else []
	var origin: Vector3 = brush.global_transform.origin
	var basis: Basis = brush.global_transform.basis
	var has_pt := false
	var aabb := AABB()
	for f in faces:
		if f == null:
			continue
		for lv in f.local_verts:
			var wp: Vector3 = origin + basis * lv
			if not has_pt:
				aabb = AABB(wp, Vector3.ZERO)
				has_pt = true
			else:
				aabb = aabb.expand(wp)
	return aabb


static func _face_has_blend_material(brush: Node3D, face, root: Node) -> bool:
	if brush == null or face == null:
		return false
	var mat_mgr = root.get("material_manager") if root != null else null
	if face.material_idx >= 0 and mat_mgr != null and face.material_idx < mat_mgr.materials.size():
		var cur_mat: Material = mat_mgr.get_material(face.material_idx)
		if cur_mat != null and HFBlendMaterialHelperType.is_blend_material(cur_mat):
			return true
	var b_override: Variant = brush.get("material_override")
	if b_override is Material and HFBlendMaterialHelperType.is_blend_material(b_override as Material):
		return true
	return false


## Core paint operation at a world-space point on a quad, triangle, or N-gon brush face.
## Extends radially across compatible adjacent faces (including 90° corners when
## front-facing to camera) and across touching sibling brushes wearing blend materials.
## Auto-creates a flat zero-displacement grid on first touch.
func paint_at_world(
	brush: Node3D,
	face_index: int,
	world_hit: Vector3,
	erase: bool = false,
	root: Node = null,
	plugin: Object = null,
	camera: Camera3D = null,
	rebuild_now: bool = true
) -> bool:
	if brush == null or not is_instance_valid(brush):
		return false
	if brush.get("operation") == CSGShape3D.OPERATION_SUBTRACTION:
		return false
	if lock_single_brush and is_instance_valid(_locked_brush) and brush != _locked_brush:
		return false
	if not world_hit.is_finite() or radius <= 0.0:
		return false
	var faces: Array = brush.get("faces") if brush.get("faces") is Array else []
	if face_index < 0 or face_index >= faces.size():
		return false
	var primary_face = faces[face_index]
	if primary_face == null or primary_face.local_verts.size() < 3:
		return false

	var basis: Basis = brush.global_transform.basis
	var origin: Vector3 = brush.global_transform.origin
	var n_basis: Basis = FaceDataType.normal_basis(basis)
	var ref_n: Vector3 = n_basis * primary_face.normal
	if ref_n.length_squared() > 0.0001:
		ref_n = ref_n.normalized()
	else:
		ref_n = Vector3.UP

	var eff_erase := erase or active_channel == 0
	var inner_ratio := clampf(hardness * 0.85, 0.0, 0.85)
	var modified := false
	var ensure_state := {}

	# Always paint the primary hit face first.
	if _paint_single_face(brush, primary_face, world_hit, eff_erase, inner_ratio):
		modified = true

	# Extend radially across compatible neighboring faces (including 90° corners).
	for fi in range(faces.size()):
		if fi == face_index:
			continue
		var f = faces[fi]
		if f == null or f.local_verts.size() < 3:
			continue
		var fn_raw: Vector3 = n_basis * f.normal
		if fn_raw.length_squared() <= 0.0001:
			continue
		var fn: Vector3 = fn_raw.normalized()
		if fn.dot(ref_n) < -0.05:
			continue
		if not _is_face_front_facing(fn, world_hit, camera):
			continue
		if not _face_within_radius(origin, basis, n_basis, f, world_hit, inner_ratio):
			continue
		if root != null:
			if not _ensure_face_has_blend_material(brush, fi, root, plugin, false, ensure_state):
				continue
		if _paint_single_face(brush, f, world_hit, eff_erase, inner_ratio):
			modified = true

	var palette_added: bool = bool(ensure_state.get("palette_added", false))
	var mat_changed: bool = bool(ensure_state.get("material_changed", false))
	if palette_added:
		_refresh_material_browser(plugin)
	if mat_changed:
		var used_mat: Variant = ensure_state.get("blend_mat", null)
		if (
			used_mat is ShaderMaterial
			and (used_mat as ShaderMaterial).resource_path != ""
			and root != null
			and root.has_signal("material_used")
		):
			root.material_used.emit(used_mat)

	if rebuild_now and (modified or mat_changed):
		if brush.has_method("rebuild_preview"):
			brush.rebuild_preview()
	if modified and "geometry_dirty" in brush:
		brush.geometry_dirty = true

	# Extend smoothly across touching sibling brushes already wearing blend materials.
	var any_sib_modified := false
	if not lock_single_brush and root != null and root.has_method("_iter_managed_brush_nodes"):
		var sphere_aabb := AABB(world_hit, Vector3.ZERO).grow(radius)
		var siblings: Array = root._iter_managed_brush_nodes()
		for sib_v in siblings:
			var sib := sib_v as Node3D
			if sib == null or not is_instance_valid(sib) or sib == brush or not sib.visible:
				continue
			if sib.get("operation") == CSGShape3D.OPERATION_SUBTRACTION:
				continue
			var sib_faces_v: Variant = sib.get("faces")
			if not (sib_faces_v is Array) or (sib_faces_v as Array).is_empty():
				continue
			var sib_aabb := _brush_world_aabb(sib)
			if not sphere_aabb.intersects(sib_aabb):
				continue
			var sib_basis: Basis = sib.global_transform.basis
			var sib_origin: Vector3 = sib.global_transform.origin
			var sib_nb: Basis = FaceDataType.normal_basis(sib_basis)
			var sib_faces := sib_faces_v as Array
			var sib_modified := false
			var sib_bid := _brush_key(sib)
			for sfi in range(sib_faces.size()):
				var sf = sib_faces[sfi]
				if sf == null or sf.local_verts.size() < 3:
					continue
				if not _face_has_blend_material(sib, sf, root):
					continue
				var sfn_raw: Vector3 = sib_nb * sf.normal
				if sfn_raw.length_squared() <= 0.0001:
					continue
				var sfn: Vector3 = sfn_raw.normalized()
				if sfn.dot(ref_n) < -0.05:
					continue
				if not _is_face_front_facing(sfn, world_hit, camera):
					continue
				if not _face_within_radius(sib_origin, sib_basis, sib_nb, sf, world_hit, inner_ratio):
					continue
				if _stroking and not _stroke_before.has(sib_bid) and sib.has_method("geometry_state"):
					_stroke_before[sib_bid] = sib.geometry_state()
					_stroke_brushes[sib_bid] = sib
				if _paint_single_face(sib, sf, world_hit, eff_erase, inner_ratio):
					sib_modified = true
			if sib_modified:
				any_sib_modified = true
				if "geometry_dirty" in sib:
					sib.geometry_dirty = true
				if rebuild_now and sib.has_method("rebuild_preview"):
					sib.rebuild_preview()
				if root.has_method("mark_dirty_for_bake"):
					root.mark_dirty_for_bake(sib)

	return modified or any_sib_modified


func _compute_paint_amount(dist: float, inner_ratio: float) -> float:
	var t := clampf(dist / radius, 0.0, 1.0)
	var falloff := 1.0
	if t > inner_ratio:
		var edge_t := (t - inner_ratio) / maxf(1.0 - inner_ratio, 0.001)
		falloff = 1.0 - smoothstep(0.0, 1.0, edge_t)
	return clampf(strength * falloff * 0.45, 0.0, 1.0)


func _face_within_radius(
	origin: Vector3,
	basis: Basis,
	n_basis: Basis,
	face,
	world_hit: Vector3,
	inner_ratio: float
) -> bool:
	var verts: PackedVector3Array = face.local_verts
	var side_count: int = verts.size()
	if side_count < 3:
		return false

	# Quick coarse reject using the face's world AABB grown by brush radius.
	var first_w: Vector3 = origin + basis * verts[0]
	var face_aabb := AABB(first_w, Vector3.ZERO)
	for vi in range(1, side_count):
		face_aabb = face_aabb.expand(origin + basis * verts[vi])
	face_aabb = face_aabb.grow(radius)
	if not face_aabb.has_point(world_hit):
		return false

	# Exact plane reject for flat faces without matching displacement data.
	var disp: HFDisplacementData = face.displacement as HFDisplacementData
	var has_matching_disp := false
	if disp != null:
		if side_count == 4:
			has_matching_disp = not disp.is_polygon_mode()
		else:
			has_matching_disp = disp.polygon_sides == side_count
	if not has_matching_disp:
		var fn_raw: Vector3 = n_basis * face.normal
		if fn_raw.length_squared() <= 0.0001:
			return false
		var fn: Vector3 = fn_raw.normalized()
		if absf((world_hit - first_w).dot(fn)) > radius:
			return false

	# Confirm at least one existing or prospective grid vertex is actually paintable.
	var p := clampi(subdiv_power, 2, 4)
	if side_count == 4:
		var corners: Array[Vector3] = [verts[0], verts[1], verts[3], verts[2]]
		if has_matching_disp:
			var d: int = disp.get_dim()
			for row in range(d):
				for col in range(d):
					var local_pos: Vector3 = disp.get_displaced_position(row, col, corners, face.normal)
					var dist: float = (origin + basis * local_pos).distance_to(world_hit)
					if dist <= radius and _compute_paint_amount(dist, inner_ratio) > 0.0005:
						return true
		else:
			var d := (1 << p) + 1
			var inv_max := 1.0 / float(d - 1)
			for row in range(d):
				var v_t := float(row) * inv_max
				var left := corners[0].lerp(corners[2], v_t)
				var right := corners[1].lerp(corners[3], v_t)
				for col in range(d):
					var local_pos := left.lerp(right, float(col) * inv_max)
					var dist: float = (origin + basis * local_pos).distance_to(world_hit)
					if dist <= radius and _compute_paint_amount(dist, inner_ratio) > 0.0005:
						return true
		return false
	else:
		if has_matching_disp:
			var grid: Dictionary = disp.build_polygon_grid(verts, PackedVector2Array())
			var positions: PackedVector3Array = grid.get("positions", PackedVector3Array())
			for i in range(positions.size()):
				var dist: float = (origin + basis * positions[i]).distance_to(world_hit)
				if dist <= radius and _compute_paint_amount(dist, inner_ratio) > 0.0005:
					return true
			return false
		var r_count := 4 if p <= 2 else (6 if p == 3 else 10)
		var center := Vector3.ZERO
		for i in range(side_count):
			center += verts[i]
		center /= float(side_count)
		var c_dist: float = (origin + basis * center).distance_to(world_hit)
		if c_dist <= radius and _compute_paint_amount(c_dist, inner_ratio) > 0.0005:
			return true
		for ring in range(1, r_count + 1):
			var t_ring := float(ring) / float(r_count)
			for s in range(side_count):
				var v_s := verts[s]
				var v_next := verts[(s + 1) % side_count]
				for k in range(ring):
					var local_pos := center.lerp(v_s.lerp(v_next, float(k) / float(ring)), t_ring)
					var dist: float = (origin + basis * local_pos).distance_to(world_hit)
					if dist <= radius and _compute_paint_amount(dist, inner_ratio) > 0.0005:
						return true
		return false


## Paints a single face without rebuilding the brush preview (caller batches rebuilds).
func _paint_single_face(
	brush: Node3D,
	face,
	world_hit: Vector3,
	eff_erase: bool,
	inner_ratio: float
) -> bool:
	var basis: Basis = brush.global_transform.basis
	var origin: Vector3 = brush.global_transform.origin
	var modified := false
	var side_count: int = face.local_verts.size()

	if side_count == 4:
		# Auto zero-displacement subdivision on first stroke (preserves silhouette & collision).
		if face.displacement == null or face.displacement.is_polygon_mode():
			var disp := HFDisplacementData.new()
			disp.init_flat(clampi(subdiv_power, 2, 4))
			face.displacement = disp
		var disp_data: HFDisplacementData = face.displacement
		disp_data.ensure_blend_colors()

		var d: int = disp_data.get_dim()
		var corners: Array[Vector3] = [
			face.local_verts[0], face.local_verts[1], face.local_verts[3], face.local_verts[2]
		]
		for row in range(d):
			for col in range(d):
				var local_pos: Vector3 = disp_data.get_displaced_position(row, col, corners, face.normal)
				var global_pos: Vector3 = origin + basis * local_pos
				var dist: float = global_pos.distance_to(world_hit)
				if dist > radius:
					continue
				var amount := _compute_paint_amount(dist, inner_ratio)
				if amount <= 0.0005:
					continue
				var cur := disp_data.get_blend_color(row, col)
				disp_data.set_blend_color(row, col, _compute_blended_color(cur, amount, eff_erase))
				modified = true
	else:
		# Triangle or convex N-gon concentric subdivision mode.
		if face.displacement == null or face.displacement.polygon_sides != side_count:
			var pdisp := HFDisplacementData.new()
			pdisp.init_flat_polygon(side_count, clampi(subdiv_power, 2, 4))
			face.displacement = pdisp
		var pdisp_data: HFDisplacementData = face.displacement
		pdisp_data.ensure_blend_colors()

		var grid: Dictionary = pdisp_data.build_polygon_grid(face.local_verts, PackedVector2Array())
		var positions: PackedVector3Array = grid.get("positions", PackedVector3Array())
		var pcount: int = positions.size()
		if pdisp_data.alphas.size() != pcount:
			var next_al := PackedFloat32Array()
			next_al.resize(pcount)
			for ai in range(mini(pdisp_data.alphas.size(), pcount)):
				next_al[ai] = pdisp_data.alphas[ai]
			pdisp_data.alphas = next_al
		for i in range(pcount):
			var global_pos: Vector3 = origin + basis * positions[i]
			var dist: float = global_pos.distance_to(world_hit)
			if dist > radius:
				continue
			var amount := _compute_paint_amount(dist, inner_ratio)
			if amount <= 0.0005:
				continue
			var cur: Color = pdisp_data.blend_colors[i] if i < pdisp_data.blend_colors.size() else Color(0.0, 0.0, 0.0, 1.0)
			var next_col := _compute_blended_color(cur, amount, eff_erase)
			pdisp_data.blend_colors[i] = next_col
			pdisp_data.alphas[i] = next_col.r
			modified = true

	return modified


func _compute_blended_color(cur: Color, amount: float, eff_erase: bool) -> Color:
	var r := cur.r
	var g := cur.g
	var b := cur.b
	if eff_erase:
		var keep := 1.0 - amount
		r *= keep
		g *= keep
		b *= keep
	else:
		match active_channel:
			1:
				r = lerpf(r, 1.0, amount)
				g *= 1.0 - amount * 0.5
				b *= 1.0 - amount * 0.5
			2:
				g = lerpf(g, 1.0, amount)
				r *= 1.0 - amount * 0.5
				b *= 1.0 - amount * 0.5
			3:
				b = lerpf(b, 1.0, amount)
				r *= 1.0 - amount * 0.5
				g *= 1.0 - amount * 0.5
		var total := r + g + b
		if total > 1.0:
			var inv := 1.0 / total
			r *= inv
			g *= inv
			b *= inv
	return Color(r, g, b, 1.0)


func reset_face_weights(brush: Node3D, face_index: int) -> bool:
	if brush == null or not is_instance_valid(brush):
		return false
	var faces: Array = brush.get("faces") if brush.get("faces") is Array else []
	if face_index < 0 or face_index >= faces.size():
		return false
	var face = faces[face_index]
	if face == null or face.displacement == null:
		return false
	var disp: HFDisplacementData = face.displacement
	var count: int = disp.get_vertex_count()
	disp.blend_colors = PackedColorArray()
	disp.blend_colors.resize(count)
	disp.blend_colors.fill(Color(0.0, 0.0, 0.0, 1.0))
	disp.alphas = PackedFloat32Array()
	disp.alphas.resize(count)
	disp.alphas.fill(0.0)
	if brush.has_method("rebuild_preview"):
		brush.rebuild_preview()
	if "geometry_dirty" in brush:
		brush.geometry_dirty = true
	return true


func reset_selected_or_hovered(plugin: Object, root: Node) -> bool:
	var targets: Array = []
	if plugin != null and plugin.get("hf_selection") is Array:
		for node in plugin.hf_selection:
			if node is Node3D and is_instance_valid(node) and node.get("faces") is Array:
				targets.append(node)
	if targets.is_empty() and _last_hover_brush != null and is_instance_valid(_last_hover_brush):
		targets.append(_last_hover_brush)
	if targets.is_empty():
		return false

	var before_states: Dictionary = {}
	var after_states: Dictionary = {}
	var target_map: Dictionary = {}
	var changed := false
	for brush in targets:
		var bid := _brush_key(brush)
		var snap: Dictionary = brush.geometry_state() if brush.has_method("geometry_state") else {}
		var faces: Array = brush.faces
		var brush_changed := false
		for fi in range(faces.size()):
			var f = faces[fi]
			if f != null and f.displacement != null and f.displacement.has_blend_weights():
				if brush == _last_hover_brush and targets.size() == 1 and _last_hover_face_idx >= 0:
					if fi != _last_hover_face_idx:
						continue
				if reset_face_weights(brush, fi):
					brush_changed = true
		if brush_changed:
			changed = true
			if not snap.is_empty():
				before_states[bid] = snap
				after_states[bid] = brush.geometry_state()
				target_map[bid] = brush
	if changed and root != null and root.has_method("mark_dirty_for_bake"):
		for brush in target_map.values():
			root.mark_dirty_for_bake(brush)
	if changed and plugin != null and plugin.get("undo_redo_manager") != null and not before_states.is_empty():
		_commit_undo(plugin.undo_redo_manager, "Reset Blend Weights", target_map, before_states, after_states, root)
	return changed


func handle_input(
	plugin: Object, event: InputEvent, root: Node, camera: Camera3D, pos: Vector2
) -> int:
	if not active or root == null:
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	# Hotkeys while Blend Paint is active
	if event is InputEventKey and not (event as InputEventKey).echo:
		var kev := event as InputEventKey
		if kev.keycode == KEY_SHIFT:
			_shift_held = kev.pressed
			if _cursor_node and _cursor_node.visible:
				_draw_cursor(_last_hover_pos, _last_hover_normal, _shift_held)
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		if kev.pressed:
			var no_mods := (
				not kev.ctrl_pressed
				and not kev.alt_pressed
				and not kev.shift_pressed
				and not kev.meta_pressed
			)
			match kev.keycode:
				KEY_ESCAPE:
					if _stroking:
						end_stroke(plugin, root)
					if plugin and plugin.has_method("set_edit_submode"):
						plugin.set_edit_submode("object", root)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_T:
					if no_mods:
						if _stroking:
							end_stroke(plugin, root)
						if plugin and plugin.has_method("set_edit_submode"):
							plugin.set_edit_submode("object", root)
						return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_B:
					if no_mods:
						if _stroking:
							end_stroke(plugin, root)
						if plugin and plugin.has_method("set_edit_submode"):
							plugin.set_edit_submode("object", root)
						if plugin:
							HFPluginToolModesType.switch_to_tool(plugin, 0)
						return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_V:
					if no_mods:
						if _stroking:
							end_stroke(plugin, root)
						if plugin and plugin.has_method("set_edit_submode"):
							plugin.set_edit_submode("object", root)
						return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_1:
					set_channel(0)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_2:
					set_channel(1)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_3:
					set_channel(2)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_4:
					set_channel(3)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_BRACKETLEFT:
					set_radius(radius - 0.25)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP
				KEY_BRACKETRIGHT:
					set_radius(radius + 0.25)
					_refresh_ui(plugin)
					return EditorPlugin.AFTER_GUI_INPUT_STOP

	# Ctrl+Wheel adjusts brush radius smoothly.
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.ctrl_pressed and mb.pressed and (mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var delta := 0.25 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -0.25
			set_radius(radius + delta)
			_refresh_ui(plugin)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			return EditorPlugin.AFTER_GUI_INPUT_PASS
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_shift_held = mb.shift_pressed
			if mb.pressed:
				if camera != null:
					begin_stroke(root, camera, pos, mb.shift_pressed, plugin)
				return EditorPlugin.AFTER_GUI_INPUT_STOP
			else:
				if _stroking:
					end_stroke(plugin, root)
					return EditorPlugin.AFTER_GUI_INPUT_STOP

	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		_shift_held = mm.shift_pressed
		if camera != null:
			_update_hover(root, camera, pos)
		if _stroking and camera != null:
			if (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
				end_stroke(plugin, root)
			else:
				continue_stroke(root, camera, pos, mm.shift_pressed, plugin)
			return EditorPlugin.AFTER_GUI_INPUT_STOP
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	return EditorPlugin.AFTER_GUI_INPUT_PASS


func _ensure_face_has_blend_material(
	brush: Node3D,
	face_index: int,
	root: Node,
	plugin: Object = null,
	allow_ui_feedback: bool = true,
	out_state: Dictionary = {}
) -> bool:
	if brush == null or not is_instance_valid(brush):
		return false
	var faces: Array = brush.get("faces") if brush.get("faces") is Array else []
	if face_index < 0 or face_index >= faces.size():
		return false
	var face = faces[face_index]
	if face == null:
		return false
	var mat_mgr = root.get("material_manager") if root != null else null
	if face.material_idx >= 0 and mat_mgr != null and face.material_idx < mat_mgr.materials.size():
		var cur_mat: Material = mat_mgr.get_material(face.material_idx)
		if cur_mat != null and HFBlendMaterialHelperType.is_blend_material(cur_mat):
			return true
	var b_override: Variant = brush.get("material_override")
	if b_override is Material and HFBlendMaterialHelperType.is_blend_material(b_override as Material):
		return true
	var blend_mat := get_active_blend_material(root)
	if blend_mat == null:
		if allow_ui_feedback:
			var eff_plugin := plugin if plugin != null else _stroke_plugin
			var dock = eff_plugin.get("dock") if eff_plugin != null else null
			if dock and dock.has_method("show_toast"):
				dock.show_toast(
					HFTranslationType.t("Select or create a Blend Material (+ Blend) first"), 1
				)
		return false
	if mat_mgr == null:
		return false
	var mat_idx := -1
	for i in range(mat_mgr.materials.size()):
		if mat_mgr.materials[i] == blend_mat:
			mat_idx = i
			break
	var palette_added := false
	if mat_idx < 0:
		if root != null and root.has_method("add_material_to_palette"):
			var added_idx: Variant = root.add_material_to_palette(blend_mat)
			if (
				typeof(added_idx) == TYPE_INT
				and int(added_idx) >= 0
				and int(added_idx) < mat_mgr.materials.size()
			):
				mat_idx = int(added_idx)
			else:
				for i in range(mat_mgr.materials.size()):
					if mat_mgr.materials[i] == blend_mat:
						mat_idx = i
						break
		else:
			mat_idx = mat_mgr.materials.size()
			mat_mgr.materials.append(blend_mat)
		if mat_idx >= 0 and mat_idx < mat_mgr.materials.size():
			palette_added = true
			out_state["palette_added"] = true
	if mat_idx < 0 or mat_idx >= mat_mgr.materials.size():
		return false
	var changed_mat: bool = (
		face.material_idx != mat_idx or face.face_type != FaceDataType.FaceType.NORMAL
	)
	face.material_idx = mat_idx
	face.face_type = FaceDataType.FaceType.NORMAL
	if changed_mat:
		out_state["material_changed"] = true
		out_state["blend_mat"] = blend_mat
	if allow_ui_feedback:
		if palette_added:
			_refresh_material_browser(plugin)
		if changed_mat and blend_mat.resource_path != "" and root != null and root.has_signal("material_used"):
			root.material_used.emit(blend_mat)
		if changed_mat and brush.has_method("rebuild_preview"):
			brush.rebuild_preview()
	return true


func _refresh_material_browser(plugin: Object) -> void:
	var eff_plugin := plugin if plugin != null else _stroke_plugin
	var dock = eff_plugin.get("dock") if eff_plugin != null else null
	if dock and dock.has_method("_refresh_material_browser"):
		dock._refresh_material_browser()


func _check_carved_guard(
	brush: Node3D, root: Node, plugin: Object, is_stroke_start: bool
) -> bool:
	if brush == null or root == null:
		return true
	var sp = root.get("subtract_preview")
	if sp == null or not sp.has_method("is_enabled") or not bool(sp.is_enabled()):
		return true
	if not sp.has_method("is_brush_carved") or not bool(sp.is_brush_carved(brush)):
		return true
	if _suspended_carved_brushes.has(brush):
		return true
	var bid := _brush_key(brush)
	if is_stroke_start and _warned_carved_brush_ids.has(bid):
		if sp.has_method("suspend_brush"):
			sp.suspend_brush(brush)
		_suspended_carved_brushes.append(brush)
		return true
	if is_stroke_start:
		_warned_carved_brush_ids[bid] = true
		var eff_plugin := plugin if plugin != null else _stroke_plugin
		var dock = eff_plugin.get("dock") if eff_plugin != null else null
		if dock and dock.has_method("show_toast"):
			dock.show_toast(
				HFTranslationType.t(
					"This brush has unapplied Cut(s). Paint again to temporarily hide live cut preview, or Apply cuts first."
				),
				2
			)
	return false


func begin_stroke(
	root: Node, camera: Camera3D, pos: Vector2, erase: bool, plugin: Object = null
) -> bool:
	_stroke_plugin = plugin if plugin != null else _stroke_plugin
	var hit := _update_hover(root, camera, pos)
	if hit.is_empty():
		_stroking = false
		return false
	var brush: Node3D = hit.get("brush") as Node3D
	var face_idx := int(hit.get("face_idx", -1))
	if brush == null or face_idx < 0:
		_stroking = false
		return false
	if brush.get("operation") == CSGShape3D.OPERATION_SUBTRACTION:
		_stroking = false
		return false
	if lock_single_brush and not is_instance_valid(_locked_brush):
		_locked_brush = brush
	if lock_single_brush and is_instance_valid(_locked_brush) and brush != _locked_brush:
		_stroking = false
		return false
	if not _check_carved_guard(brush, root, _stroke_plugin, true):
		_stroking = false
		return false
	if not _ensure_face_has_blend_material(brush, face_idx, root, _stroke_plugin):
		_stroking = false
		return false
	_stroking = true
	_has_last_stroke_pos = false
	_stroke_before.clear()
	_stroke_brushes.clear()
	return continue_stroke(root, camera, pos, erase, _stroke_plugin)


func continue_stroke(
	root: Node, camera: Camera3D, pos: Vector2, erase: bool, plugin: Object = null
) -> bool:
	var eff_plugin := plugin if plugin != null else _stroke_plugin
	var hit := _update_hover(root, camera, pos)
	if hit.is_empty():
		return false
	var brush: Node3D = hit.get("brush") as Node3D
	var face_idx := int(hit.get("face_idx", -1))
	var hit_pos: Vector3 = hit.get("position", Vector3.ZERO)
	if brush == null or face_idx < 0:
		return false
	if not _check_carved_guard(brush, root, eff_plugin, false):
		return false
	var bid := _brush_key(brush)
	if not _stroke_before.has(bid) and brush.has_method("geometry_state"):
		_stroke_before[bid] = brush.geometry_state()
		_stroke_brushes[bid] = brush
	if not _ensure_face_has_blend_material(brush, face_idx, root, eff_plugin):
		return false
	var painted := false
	if _has_last_stroke_pos:
		var spacing := maxf(radius * 0.22, 0.08)
		var dist := _last_stroke_pos.distance_to(hit_pos)
		if dist > spacing and dist < radius * 6.0:
			var steps := mini(int(ceil(dist / spacing)), 12)
			for s in range(1, steps):
				var t := float(s) / float(steps)
				var mid_pos := _last_stroke_pos.lerp(hit_pos, t)
				if paint_at_world(brush, face_idx, mid_pos, erase, root, eff_plugin, camera, false):
					painted = true
	if paint_at_world(brush, face_idx, hit_pos, erase, root, eff_plugin, camera, true):
		painted = true
	_last_stroke_pos = hit_pos
	_has_last_stroke_pos = true
	if painted and root != null and root.has_method("mark_dirty_for_bake"):
		root.mark_dirty_for_bake(brush)
	return painted


func end_stroke(plugin: Object, root: Node) -> void:
	if not _stroking:
		return
	_stroking = false
	_has_last_stroke_pos = false
	if _stroke_before.is_empty() or plugin == null or plugin.get("undo_redo_manager") == null:
		_stroke_before.clear()
		_stroke_brushes.clear()
		return
	var after_states: Dictionary = {}
	for bid in _stroke_brushes.keys():
		var brush: Node3D = _stroke_brushes[bid]
		if is_instance_valid(brush) and brush.has_method("geometry_state"):
			after_states[bid] = brush.geometry_state()
		if is_instance_valid(brush) and root != null and root.has_method("mark_dirty_for_bake"):
			root.mark_dirty_for_bake(brush)
	if not after_states.is_empty():
		_commit_undo(
			plugin.undo_redo_manager,
			"Blend Paint",
			_stroke_brushes.duplicate(),
			_stroke_before.duplicate(),
			after_states,
			root
		)
	_stroke_before.clear()
	_stroke_brushes.clear()


static func _notify_live_bake_sync(root: Node) -> void:
	if root != null and is_instance_valid(root) and root.has_meta(&"_hf_live_bake_sync_cb"):
		var cb: Variant = root.get_meta(&"_hf_live_bake_sync_cb")
		if cb is Callable and (cb as Callable).is_valid():
			(cb as Callable).call()


func _commit_undo(
	urm: Object,
	action_name: String,
	brushes: Dictionary,
	before_states: Dictionary,
	after_states: Dictionary,
	root: Node
) -> void:
	if urm == null:
		return
	urm.create_action(action_name)
	for bid in before_states.keys():
		var brush: Node3D = brushes.get(bid) as Node3D
		if brush == null or not is_instance_valid(brush):
			continue
		urm.add_do_method(brush, "apply_geometry_state", after_states[bid])
		urm.add_undo_method(brush, "apply_geometry_state", before_states[bid])
		if root != null and root.has_method("mark_dirty_for_bake"):
			urm.add_do_method(root, "mark_dirty_for_bake", brush)
			urm.add_undo_method(root, "mark_dirty_for_bake", brush)
	urm.commit_action(false)


func _update_hover(root: Node, camera: Camera3D, pos: Vector2) -> Dictionary:
	if root == null or not root.has_method("pick_face"):
		_hide_cursor()
		return {}
	var restrict: Node3D = _locked_brush if (lock_single_brush and is_instance_valid(_locked_brush)) else null
	var hit: Dictionary = root.pick_face(camera, pos, true, restrict)
	var brush := hit.get("brush", null) as Node3D
	var face_idx := int(hit.get("face_idx", -1))
	if brush == null or face_idx < 0:
		_hide_cursor()
		return {}
	var hit_pos: Vector3 = hit.get("position", Vector3.ZERO) as Vector3
	var hit_n: Vector3 = hit.get("normal", Vector3.UP) as Vector3
	if hit_n.length_squared() < 0.0001:
		hit_n = Vector3.UP
	_last_hover_brush = brush
	_last_hover_face_idx = face_idx
	_last_hover_pos = hit_pos
	_last_hover_normal = hit_n.normalized()
	_ensure_cursor_node(root)
	_draw_cursor(_last_hover_pos, _last_hover_normal, _shift_held)
	return hit


func _ensure_cursor_node(root: Node) -> void:
	if root == null:
		return
	if _cursor_node != null and is_instance_valid(_cursor_node):
		if _cursor_node.get_parent() != root:
			if _cursor_node.get_parent():
				_cursor_node.get_parent().remove_child(_cursor_node)
			root.add_child(_cursor_node)
		return
	_cursor_mesh = ImmediateMesh.new()
	_cursor_mat = StandardMaterial3D.new()
	_cursor_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_cursor_mat.vertex_color_use_as_albedo = true
	_cursor_mat.no_depth_test = true
	_cursor_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_cursor_mat.render_priority = 50
	_cursor_node = MeshInstance3D.new()
	_cursor_node.name = CURSOR_NODE_NAME
	_cursor_node.mesh = _cursor_mesh
	_cursor_node.material_override = _cursor_mat
	_cursor_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(_cursor_node)


func _draw_cursor(center: Vector3, normal: Vector3, is_erase: bool) -> void:
	if _cursor_node == null or _cursor_mesh == null:
		return
	var n := normal.normalized()
	var tangent := Vector3.RIGHT if absf(n.dot(Vector3.RIGHT)) < 0.9 else Vector3.FORWARD
	var u := tangent.cross(n).normalized()
	var v := n.cross(u).normalized()
	var lift := n * 0.015
	var outer_col := Color(1.0, 0.35, 0.32, 0.95) if is_erase else Color(0.98, 0.98, 1.0, 0.95)
	var inner_col := Color(1.0, 0.45, 0.40, 0.55) if is_erase else Color(0.35, 0.72, 1.0, 0.65)
	var inner_r := radius * clampf(hardness * 0.85, 0.15, 0.85)

	_cursor_mesh.clear_surfaces()
	_cursor_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for ring in [[radius, outer_col], [inner_r, inner_col]]:
		var rr: float = ring[0]
		var cc: Color = ring[1]
		for i in range(CURSOR_SEGMENTS):
			var a0 := TAU * float(i) / float(CURSOR_SEGMENTS)
			var a1 := TAU * float(i + 1) / float(CURSOR_SEGMENTS)
			var p0 := center + lift + (u * cos(a0) + v * sin(a0)) * rr
			var p1 := center + lift + (u * cos(a1) + v * sin(a1)) * rr
			_cursor_mesh.surface_set_color(cc)
			_cursor_mesh.surface_add_vertex(p0)
			_cursor_mesh.surface_set_color(cc)
			_cursor_mesh.surface_add_vertex(p1)
	_cursor_mesh.surface_end()
	_cursor_node.visible = true


func _hide_cursor() -> void:
	if _cursor_node and is_instance_valid(_cursor_node):
		_cursor_node.visible = false


func _refresh_ui(plugin: Object) -> void:
	if plugin != null and plugin.has_method("_update_hud_context"):
		plugin._update_hud_context()


static func _brush_key(brush: Node3D) -> String:
	var bid: Variant = brush.get("brush_id")
	if bid != null and str(bid) != "":
		return str(bid)
	return "node:%d" % brush.get_instance_id()
