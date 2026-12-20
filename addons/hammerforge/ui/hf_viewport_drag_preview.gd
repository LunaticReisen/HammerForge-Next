@tool
class_name HFViewportDragPreview
extends RefCounted
## Live 3D viewport previews while dragging materials onto brush faces
## or dragging/stamping 3D objects over surfaces.

const DraftBrushType = preload("../brush_instance.gd")

var _mat_mesh_inst: MeshInstance3D = null
var _mat_mesh: ImmediateMesh = null
var _last_mat_key := ""

var _ghost_root: Node3D = null
var _ghost_key := ""
var _ghost_mat: StandardMaterial3D = null


func update_material_hover(plugin: Object, root: Node, screen_pos: Vector2, data: Variant) -> void:
	if plugin == null or root == null or not is_instance_valid(root):
		clear_material()
		return
	var camera: Camera3D = plugin.get("last_3d_camera") as Camera3D
	if camera == null or not is_instance_valid(camera):
		clear_material()
		return
	var mat := _resolve_drag_material(root, data)
	if mat == null:
		clear_material()
		return
	var hit: Dictionary = root.pick_face(camera, screen_pos)
	if hit.is_empty():
		if _mat_mesh_inst and is_instance_valid(_mat_mesh_inst):
			_mat_mesh_inst.visible = false
		return
	var brush := hit.get("brush") as DraftBrushType
	var face_idx := int(hit.get("face_idx", -1))
	if brush == null or face_idx < 0 or face_idx >= brush.faces.size():
		if _mat_mesh_inst and is_instance_valid(_mat_mesh_inst):
			_mat_mesh_inst.visible = false
		return

	_ensure_mat_mesh(root)
	_mat_mesh_inst.visible = true
	_mat_mesh_inst.material_override = mat

	var key := "%d:%d:%d" % [brush.get_instance_id(), face_idx, mat.get_instance_id()]
	if key == _last_mat_key:
		return
	_last_mat_key = key

	var face = brush.faces[face_idx]
	var verts: PackedVector3Array = face.local_verts
	var uvs: PackedVector2Array = face.shown_uvs()
	if verts.size() < 3 or uvs.size() != verts.size():
		_mat_mesh.clear_surfaces()
		return
	var bx: Transform3D = brush.global_transform
	var world_n: Vector3 = (bx.basis * face.normal).normalized() * 0.004
	_mat_mesh.clear_surfaces()
	_mat_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var v0 := bx * verts[0] + world_n
	var uv0 := uvs[0]
	for i in range(1, verts.size() - 1):
		var v1 := bx * verts[i] + world_n
		var v2 := bx * verts[i + 1] + world_n
		_mat_mesh.surface_set_normal(world_n.normalized())
		_mat_mesh.surface_set_uv(uv0)
		_mat_mesh.surface_add_vertex(v0)
		_mat_mesh.surface_set_normal(world_n.normalized())
		_mat_mesh.surface_set_uv(uvs[i])
		_mat_mesh.surface_add_vertex(v1)
		_mat_mesh.surface_set_normal(world_n.normalized())
		_mat_mesh.surface_set_uv(uvs[i + 1])
		_mat_mesh.surface_add_vertex(v2)
	_mat_mesh.surface_end()


func update_object_ghost(
	plugin: Object,
	root: Node,
	screen_pos: Vector2,
	data: Dictionary,
	options: Dictionary = {}
) -> void:
	if plugin == null or root == null or not is_instance_valid(root):
		clear_ghost()
		return
	var camera: Camera3D = plugin.get("last_3d_camera") as Camera3D
	if camera == null or not is_instance_valid(camera):
		clear_ghost()
		return

	var hit: Dictionary = root._raycast(camera, screen_pos)
	var pos := Vector3.ZERO
	var normal := Vector3.UP
	if not hit.is_empty():
		pos = root._snap_point(hit.get("position", Vector3.ZERO))
		normal = hit.get("normal", Vector3.UP)
	else:
		var origin := camera.project_ray_origin(screen_pos)
		var dir := camera.project_ray_normal(screen_pos)
		pos = root._snap_point(origin + dir * 8.0)

	var scene_path := str(data.get("scene", ""))
	var entity_id := str(data.get("entity_id", ""))
	var node_class := str(data.get("node_class", ""))
	var gkey := "%s|%s|%s" % [scene_path, entity_id, node_class]
	if gkey != _ghost_key or _ghost_root == null or not is_instance_valid(_ghost_root):
		_rebuild_ghost(root, gkey, scene_path, node_class)
	if _ghost_root and is_instance_valid(_ghost_root):
		_ghost_root.visible = true
		_ghost_root.global_transform = _compute_transform(pos, normal, options)


func clear() -> void:
	clear_material()
	clear_ghost()


func clear_material() -> void:
	_last_mat_key = ""
	if _mat_mesh_inst and is_instance_valid(_mat_mesh_inst):
		if _mat_mesh_inst.get_parent():
			_mat_mesh_inst.get_parent().remove_child(_mat_mesh_inst)
		_mat_mesh_inst.queue_free()
	_mat_mesh_inst = null
	_mat_mesh = null


func clear_ghost() -> void:
	_ghost_key = ""
	if _ghost_root and is_instance_valid(_ghost_root):
		if _ghost_root.get_parent():
			_ghost_root.get_parent().remove_child(_ghost_root)
		_ghost_root.queue_free()
	_ghost_root = null


func _ensure_mat_mesh(root: Node) -> void:
	if _mat_mesh_inst and is_instance_valid(_mat_mesh_inst):
		return
	_mat_mesh = ImmediateMesh.new()
	_mat_mesh_inst = MeshInstance3D.new()
	_mat_mesh_inst.name = "_HFDragMaterialPreview"
	_mat_mesh_inst.mesh = _mat_mesh
	_mat_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(_mat_mesh_inst)


func _rebuild_ghost(root: Node, key: String, scene_path: String, node_class: String) -> void:
	clear_ghost()
	_ghost_key = key
	if _ghost_mat == null:
		_ghost_mat = StandardMaterial3D.new()
		_ghost_mat.albedo_color = Color(0.32, 0.72, 1.0, 0.45)
		_ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_ghost_mat.no_depth_test = false
	_ghost_root = Node3D.new()
	_ghost_root.name = "_HFDragObjectGhost"
	root.add_child(_ghost_root)

	var added_mesh := false
	if scene_path != "" and ResourceLoader.exists(scene_path):
		var packed := ResourceLoader.load(scene_path)
		if packed is PackedScene:
			var inst := (packed as PackedScene).instantiate()
			if inst:
				added_mesh = _copy_visual_meshes(inst, Transform3D.IDENTITY, _ghost_root)
				inst.free()
	if not added_mesh:
		var proxy := MeshInstance3D.new()
		if node_class.to_lower().contains("spot"):
			var cone := CylinderMesh.new()
			cone.top_radius = 0.05
			cone.bottom_radius = 0.35
			cone.height = 0.7
			proxy.mesh = cone
		else:
			var sph := SphereMesh.new()
			sph.radius = 0.28
			sph.height = 0.56
			proxy.mesh = sph
		proxy.material_override = _ghost_mat
		proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_ghost_root.add_child(proxy)


func _copy_visual_meshes(node: Node, parent_xform: Transform3D, target_root: Node3D) -> bool:
	var xform := parent_xform
	if node is Node3D:
		xform = parent_xform * (node as Node3D).transform
	var any := false
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var m := MeshInstance3D.new()
		m.mesh = (node as MeshInstance3D).mesh
		m.transform = xform
		m.material_override = _ghost_mat
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		target_root.add_child(m)
		any = true
	for ch in node.get_children():
		if _copy_visual_meshes(ch, xform, target_root):
			any = true
	return any


static func _resolve_drag_material(root: Node, data: Variant) -> Material:
	if not (data is Dictionary):
		return null
	var d := data as Dictionary
	if str(d.get("type", "")) == "hammerforge_material":
		if bool(d.get("hidden", false)):
			return null
		var slot := int(d.get("material_index", -1))
		if slot >= 0 and root.get("material_manager"):
			return root.material_manager.get_material(slot)
		var mpath := str(d.get("material_path", ""))
		if mpath != "" and ResourceLoader.exists(mpath):
			var res := ResourceLoader.load(mpath)
			return res as Material
	elif str(d.get("type", "")) == "files":
		var files = d.get("files", [])
		if files is PackedStringArray or files is Array:
			for f in files:
				var p := str(f)
				if ResourceLoader.exists(p):
					var res := ResourceLoader.load(p)
					if res is Material:
						return res as Material
	return null


static func _compute_transform(pos: Vector3, normal: Vector3, options: Dictionary) -> Transform3D:
	var basis := Basis.IDENTITY
	if bool(options.get("align_normal", false)):
		var up := normal.normalized()
		var ref := Vector3.FORWARD if absf(up.dot(Vector3.UP)) > 0.999 else Vector3.UP
		var right := up.cross(ref).normalized()
		var fwd := right.cross(up).normalized()
		basis = Basis(right, up, fwd).orthonormalized()
	var yaw := deg_to_rad(float(options.get("yaw_deg", 0.0)))
	if not is_zero_approx(yaw):
		basis = basis * Basis(Vector3.UP, yaw)
	return Transform3D(basis, pos)
