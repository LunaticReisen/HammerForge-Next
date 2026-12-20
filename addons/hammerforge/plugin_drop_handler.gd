@tool
class_name HFPluginDropHandler
extends RefCounted
## Viewport drag-data classification and entity, brush, prefab, and material drop handling.

const BrushPresetType = preload("brush_preset.gd")
const DraftBrushType = preload("brush_instance.gd")
const HFPrefabType = preload("hf_prefab.gd")
const HFBrushSystemType = preload("systems/hf_brush_system.gd")
const HFTranslationType = preload("hf_translation.gd")
# Preloaded under its global name so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const HFUndoHelper = preload("undo_helper.gd")
const HFTextureFolder = preload("hf_texture_folder.gd")
@warning_ignore_restore("shadowed_global_identifier")


## Whether a drag is one of HammerForge's own: an entity, a brush preset, a prefab
## or a material from the browser. These are taken anywhere over the viewport.
static func can_drop_data(data: Variant) -> bool:
	return (
		is_entity_drag_data(data)
		or is_scene_drag_data(data)
		or is_brush_preset_drag_data(data)
		or is_prefab_drag_data(data)
		or is_material_drag_data(data)
	)


## Whether the plugin takes this drag at `position`: one of its own anywhere, and
## files from the FileSystem dock over a brush face (#1417).
##
## Files are taken only over a face, and only when one of them is a material or
## none of them is something Godot's own viewport drop places. A scene, a mesh or
## a sound still goes where Godot puts it, and a material dropped on a plain mesh
## still goes in that mesh's override slot. An image or any other file over a
## face is taken too, so the drop can say why it paints nothing, rather than
## Godot laying it on the brush's preview mesh, which the next rebuild throws away.
static func can_drop(plugin: Object, position: Vector2, data: Variant) -> bool:
	if can_drop_data(data):
		if is_material_drag_data(data) and plugin.has_method("_update_material_drag_preview"):
			plugin._update_material_drag_preview(position, data)
		elif (is_entity_drag_data(data) or is_scene_drag_data(data)) and plugin.has_method("_update_object_drag_preview") and data is Dictionary:
			plugin._update_object_drag_preview(position, data as Dictionary)
		return true
	if not is_files_drag_data(data):
		return false
	var files := files_of(data)
	if material_path_in(files) == "" and _godot_places_any(files):
		return false
	var root = plugin.active_root if plugin.active_root else plugin._get_level_root()
	if not root or not plugin.last_3d_camera:
		return false
	var hit_ok: bool = not root.pick_face(plugin.last_3d_camera, position).is_empty()
	if hit_ok and material_path_in(files) != "" and plugin.has_method("_update_material_drag_preview"):
		plugin._update_material_drag_preview(position, data)
	return hit_ok


static func drop_data(plugin: Object, position: Vector2, data: Variant) -> void:
	if plugin and plugin.has_method("_clear_drag_preview"):
		plugin._clear_drag_preview()
	if is_material_drag_data(data):
		handle_material_drop(plugin, position, data)
	elif is_files_drag_data(data):
		handle_files_drop(plugin, position, data)
	elif is_brush_preset_drag_data(data):
		handle_brush_preset_drop(plugin, position, data)
	elif is_prefab_drag_data(data):
		handle_prefab_drop(plugin, position, data)
	elif is_scene_drag_data(data):
		handle_scene_drop(plugin, position, data)
	else:
		handle_entity_drop(plugin, position, data)


static func is_entity_drag_data(data: Variant) -> bool:
	return data is Dictionary and str(data.get("type", "")) == "hammerforge_entity"


static func is_scene_drag_data(data: Variant) -> bool:
	return data is Dictionary and str(data.get("type", "")) == "hammerforge_scene"


static func handle_scene_drop(plugin: Object, position: Vector2, data: Variant) -> void:
	if not is_scene_drag_data(data):
		return
	var root = plugin.active_root if plugin.active_root else plugin._get_level_root()
	if not root:
		root = plugin._create_level_root()
	if not root:
		return
	var camera = plugin.last_3d_camera
	var mouse_pos = position if position != null else plugin.last_3d_mouse_pos
	if camera and root:
		spawn_object_at(plugin, root, camera, mouse_pos, data)


static func handle_entity_drop(plugin: Object, position: Vector2, data: Variant) -> void:
	if not is_entity_drag_data(data):
		return
	var entity_id = str(data.get("entity_id", ""))
	if entity_id == "":
		return
	var root = plugin.active_root if plugin.active_root else plugin._get_level_root()
	if not root:
		root = plugin._create_level_root()
	if not root:
		return
	var camera = plugin.last_3d_camera
	var mouse_pos = position if position != null else plugin.last_3d_mouse_pos
	if camera and root:
		spawn_object_at(plugin, root, camera, mouse_pos, data)


## Spawn either a native Godot Node3D / PackedScene ("native") or a legacy DraftEntity ("draft")
## at the raycast hit under `mouse_pos`, committing a full UndoRedo action in both modes.
static func spawn_object_at(
	plugin: Object,
	root: Node,
	camera: Camera3D,
	mouse_pos: Vector2,
	data: Dictionary,
	options: Dictionary = {}
) -> Node3D:
	if plugin == null or root == null or camera == null:
		return null
	var hit: Dictionary = root._raycast(camera, mouse_pos)
	if hit.is_empty():
		return null
	var pos: Vector3 = root._snap_point(hit.get("position", Vector3.ZERO))
	var normal: Vector3 = (hit.get("normal", Vector3.UP) as Vector3).normalized()
	if normal.length_squared() < 0.001:
		normal = Vector3.UP

	var entity_id := str(data.get("entity_id", ""))
	var def: Dictionary = {}
	if entity_id != "" and root.has_method("get_entity_definition"):
		def = root.get_entity_definition(entity_id)
	var spawn_mode := str(data.get("spawn_mode", def.get("spawn_mode", "draft"))).to_lower()
	if is_scene_drag_data(data):
		spawn_mode = "native"

	var undo_mgr = plugin._get_undo_redo() if plugin.has_method("_get_undo_redo") else plugin.get("undo_redo_manager")
	var history := Callable(plugin, "_record_history") if plugin.has_method("_record_history") else Callable()

	if spawn_mode != "native":
		var before_state: Dictionary = root.state_system.capture_state(true) if root.get("state_system") else root.capture_full_state()
		var entity = root.place_entity_at_screen(camera, mouse_pos, entity_id)
		var preset: Variant = data.get("properties", {})
		if entity and preset is Dictionary and not (preset as Dictionary).is_empty():
			root.set_entity_properties(entity, preset)
		if entity:
			entity.global_transform = _compute_spawn_transform(entity.global_position, normal, options)
			HFUndoHelper.commit_completed(
				undo_mgr, root, "Place Entity: %s" % entity_id, before_state, history
			)
			_select_single_node(plugin, entity)
		return entity

	var scene_path := str(data.get("scene", def.get("scene", "")))
	var node_class := str(data.get("node_class", def.get("class", "")))
	var node: Node3D = null
	if scene_path != "" and ResourceLoader.exists(scene_path):
		var loaded := ResourceLoader.load(scene_path)
		if loaded is PackedScene:
			var inst := (loaded as PackedScene).instantiate()
			if inst is Node3D:
				node = inst as Node3D
			elif inst != null:
				inst.free()
		elif loaded is Mesh:
			var mi := MeshInstance3D.new()
			mi.mesh = loaded as Mesh
			node = mi
	elif node_class != "" and ClassDB.can_instantiate(node_class):
		var inst = ClassDB.instantiate(node_class)
		if inst is Node3D:
			node = inst as Node3D
		elif inst != null:
			inst.free()
	if node == null:
		return null

	var display_base := str(
		data.get("display_name", def.get("display_name", entity_id if entity_id != "" else scene_path.get_file().get_basename()))
	)
	if display_base != "":
		node.name = display_base.validate_node_name()
	_apply_native_properties(node, def.get("properties", []), data.get("properties", {}))

	var cat_raw := str(data.get("category", def.get("category", "")))
	var cat_folder := cat_raw.get_slice("/", cat_raw.get_slice_count("/") - 1) if cat_raw != "" else "Objects"
	if cat_folder == "":
		cat_folder = "Objects"
	var scene_root := _edited_scene_root(plugin, root)
	var parent_node := _ensure_placed_folder(root, cat_folder, scene_root)

	var xform := _compute_spawn_transform(pos, normal, options)
	if undo_mgr != null:
		undo_mgr.create_action("Place %s" % node.name, UndoRedo.MERGE_DISABLE, root)
		undo_mgr.add_do_method(parent_node, "add_child", node, true)
		if scene_root != null:
			undo_mgr.add_do_property(node, "owner", scene_root)
		undo_mgr.add_do_property(node, "global_transform", xform)
		undo_mgr.add_do_reference(node)
		undo_mgr.add_undo_method(parent_node, "remove_child", node)
		undo_mgr.commit_action()
	else:
		parent_node.add_child(node, true)
		if scene_root != null:
			node.owner = scene_root
		node.global_transform = xform

	_select_single_node(plugin, node)
	return node


static func _compute_spawn_transform(pos: Vector3, normal: Vector3, options: Dictionary) -> Transform3D:
	var basis := Basis.IDENTITY
	if bool(options.get("align_normal", false)):
		var up := normal.normalized()
		var ref := Vector3.FORWARD if absf(up.dot(Vector3.UP)) > 0.999 else Vector3.UP
		var right := up.cross(ref).normalized()
		var fwd := right.cross(up).normalized()
		basis = Basis(right, up, fwd).orthonormalized()
	var yaw := deg_to_rad(float(options.get("yaw_deg", 0.0)))
	if bool(options.get("random_yaw", false)):
		yaw += randf() * TAU
	if not is_zero_approx(yaw):
		basis = basis * Basis(Vector3.UP, yaw)
	return Transform3D(basis, pos)


static func _apply_native_properties(node: Node, prop_defs: Variant, overrides: Variant) -> void:
	if prop_defs is Array:
		for p in prop_defs:
			if not (p is Dictionary):
				continue
			var pname := str(p.get("name", ""))
			if pname != "" and p.has("default"):
				_set_native_prop(node, pname, p.get("default"), str(p.get("type", "")))
	if overrides is Dictionary:
		for key in overrides:
			_set_native_prop(node, str(key), overrides[key], "")


static func _set_native_prop(node: Node, prop_name: String, val: Variant, ptype: String) -> void:
	if not (prop_name in node):
		return
	if val is String and (ptype == "color" or str(val).begins_with("#")):
		if Color.html_is_valid(str(val)):
			node.set(prop_name, Color.from_string(str(val), Color.WHITE))
			return
	node.set(prop_name, val)


static func _edited_scene_root(plugin: Object, fallback: Node) -> Node:
	if plugin != null and plugin.has_method("get_editor_interface"):
		var ei = plugin.get_editor_interface()
		if ei and ei.get_edited_scene_root():
			return ei.get_edited_scene_root()
	return fallback.get_tree().edited_scene_root if fallback and fallback.get_tree() else fallback


static func _ensure_placed_folder(root: Node, category_name: String, scene_root: Node) -> Node:
	var placed := root.get_node_or_null("Placed")
	if placed == null:
		placed = Node3D.new()
		placed.name = "Placed"
		root.add_child(placed, true)
		if scene_root != null:
			placed.owner = scene_root
	var cat_safe := category_name.validate_node_name()
	if cat_safe == "":
		cat_safe = "Objects"
	var folder := placed.get_node_or_null(NodePath(cat_safe))
	if folder == null:
		folder = Node3D.new()
		folder.name = cat_safe
		placed.add_child(folder, true)
		if scene_root != null:
			folder.owner = scene_root
	return folder


static func _select_single_node(plugin: Object, node: Node) -> void:
	if plugin == null or node == null:
		return
	var ei = plugin.get_editor_interface() if plugin.has_method("get_editor_interface") else null
	var selection = ei.get_selection() if ei else null
	if selection:
		selection.clear()
		selection.add_node(node)
	plugin.hf_selection.clear()
	plugin.hf_selection.append(node)


static func is_brush_preset_drag_data(data: Variant) -> bool:
	return data is Dictionary and str(data.get("type", "")) == "hammerforge_brush_preset"


static func handle_brush_preset_drop(plugin: Object, position: Vector2, data: Variant) -> void:
	if not is_brush_preset_drag_data(data):
		return
	var preset_path = str(data.get("preset_path", ""))
	if preset_path == "":
		return
	var preset = load(preset_path)
	if not preset or not (preset is BrushPresetType):
		return
	var root = plugin.active_root if plugin.active_root else plugin._get_level_root()
	if not root:
		root = plugin._create_level_root()
	if not root:
		return
	var camera = plugin.last_3d_camera
	var mouse_pos = position if position != null else plugin.last_3d_mouse_pos
	if not camera:
		return
	var hit = root._raycast(camera, mouse_pos)
	if hit.is_empty():
		return
	var point = root._snap_point(hit.get("position", Vector3.ZERO))
	var size = preset.size
	var center = point + Vector3(0, size.y * 0.5, 0)
	var operation = preset.operation
	var info = {
		"shape": preset.shape,
		"size": size,
		"center": center,
		"operation": operation,
		"pending": operation == CSGShape3D.OPERATION_SUBTRACTION and root.pending_node != null,
		"brush_id": root._next_brush_id()
	}
	if root._shape_uses_sides(preset.shape):
		info["sides"] = preset.sides
	root.brush_system.give_active_material(info)
	plugin._commit_brush_placement(root, info)


static func is_prefab_drag_data(data: Variant) -> bool:
	return data is Dictionary and str(data.get("type", "")) == "hammerforge_prefab"


static func handle_prefab_drop(plugin: Object, position: Vector2, data: Variant) -> void:
	if not is_prefab_drag_data(data):
		return
	var prefab_path = str(data.get("path", ""))
	if prefab_path == "":
		return
	var prefab = HFPrefabType.load_from_file(prefab_path)
	if not prefab:
		return
	var root = plugin.active_root if plugin.active_root else plugin._get_level_root()
	if not root:
		root = plugin._create_level_root()
	if not root:
		return
	var mouse_pos = position if position != null else plugin.last_3d_mouse_pos
	var point = _point_under(plugin, root, mouse_pos)
	if point == null:
		return
	place_prefab(plugin, root, prefab, prefab_path, point)


## Place the prefab selected in the Prefab Library at the point under the cursor,
## as a drop of it there would. The viewport menu's Place Selected Prefab, and the
## arm of `place_prefab`, whose parameter form the agent bridge runs (#1301).
static func place_selected_prefab(plugin: Object, root: Node) -> void:
	var library = plugin.dock.get("_prefab_library") if plugin.dock else null
	var prefab_path: String = library.get_selected_path() if library else ""
	if prefab_path == "":
		_toast(plugin, "Select a prefab in the Prefab Library first")
		return
	var prefab = HFPrefabType.load_from_file(prefab_path)
	if prefab == null:
		var unread := HFTranslationType.t("{file} is not a prefab this build can read")
		_toast(plugin, unread.format({"file": prefab_path.get_file()}))
		return
	var point = _point_under(plugin, root, plugin.last_3d_mouse_pos)
	if point == null:
		_toast(plugin, "Point at a surface in the viewport to place the prefab there")
		return
	place_prefab(plugin, root, prefab, prefab_path, point)


## Where a prefab dropped at `mouse_pos` lands: the surface under it, snapped. Null
## when there is no camera or nothing under the cursor.
static func _point_under(plugin: Object, root: Node, mouse_pos) -> Variant:
	var camera = plugin.last_3d_camera
	if not camera or mouse_pos == null:
		return null
	var hit = root._raycast(camera, mouse_pos)
	if hit.is_empty():
		return null
	return root._snap_point(hit.get("position", Vector3.ZERO))


## Place a library prefab at `point`, unturned and unlinked, as one undo step.
static func place_prefab(
	plugin: Object, root: Node, prefab: HFPrefabType, prefab_path: String, point: Vector3
) -> void:
	if root.prefab_system == null:
		return
	var full_state = root.state_system.capture_state(true)
	var placed: Dictionary = root.prefab_system.place(
		prefab, prefab_path, Transform3D(Basis.IDENTITY, point)
	)
	if placed.is_empty():
		return
	# Through the helper, so the drop is in History and ends a run of nudges (#1677).
	var history := (
		Callable(plugin, "_record_history") if plugin.has_method("_record_history") else Callable()
	)
	HFUndoHelper.commit_completed(
		plugin.undo_redo_manager, root, "Place Prefab: %s" % prefab.prefab_name, full_state, history
	)


static func _toast(plugin: Object, text: String) -> void:
	if plugin.dock:
		plugin.dock.show_toast(text, 1)


static func is_material_drag_data(data: Variant) -> bool:
	return data is Dictionary and str(data.get("type", "")) == "hammerforge_material"


## A drag from Godot's FileSystem dock: `{"type": "files", "files": [paths]}`.
static func is_files_drag_data(data: Variant) -> bool:
	return (
		data is Dictionary
		and str(data.get("type", "")) == "files"
		and not files_of(data).is_empty()
	)


static func files_of(data: Variant) -> Array:
	if not (data is Dictionary):
		return []
	var files: Variant = (data as Dictionary).get("files", [])
	if files is PackedStringArray or files is Array:
		return Array(files)
	return []


## The first path that holds a material a face can wear, or "". These are the two
## kinds Godot's own drop puts on a mesh.
static func material_path_in(files: Array) -> String:
	for path in files:
		var kind := resource_kind(str(path))
		if (
			ClassDB.is_parent_class(kind, "BaseMaterial3D")
			or ClassDB.is_parent_class(kind, "ShaderMaterial")
		):
			return str(path)
	return ""


## The class of the resource saved at `path`, or "" when there is none.
##
## The editor's file system scan already knows it, so asking on every move of a
## drag is a lookup. Outside the editor, as in a test, the file is loaded instead,
## which the resource cache keeps cheap while anything holds it.
static func resource_kind(path: String) -> String:
	if Engine.is_editor_hint():
		var file_system := EditorInterface.get_resource_filesystem()
		if file_system:
			return file_system.get_file_type(path)
	if path == "" or not ResourceLoader.exists(path):
		return ""
	var resource := ResourceLoader.load(path)
	return resource.get_class() if resource else ""


static func _godot_places_any(files: Array) -> bool:
	for path in files:
		var kind := resource_kind(str(path))
		for placed in ["PackedScene", "Mesh", "AudioStream"]:
			if ClassDB.is_parent_class(kind, placed):
				return true
	return false


## A material file from the FileSystem dock, onto the face under the cursor or the
## face selection that face is in. The palette slot already holding the file is
## reused, and the material is added when there is none, in the same undo step as
## the paint (#1417).
##
## An image goes on as the material of its set, as Add Texture Folder makes it:
## its normal and roughness maps found by name beside it, written once and used
## again after (#1884).
static func handle_files_drop(plugin: Object, position: Vector2, data: Variant) -> void:
	var root = plugin.active_root if plugin.active_root else plugin._get_level_root()
	if not root:
		return
	var files := files_of(data)
	var path := material_path_in(files)
	var material: Material = null
	if path == "":
		var image := image_path_in(files)
		if image == "":
			_toast(plugin, _refusal_text(files))
			return
		var built := HFTextureFolder.build_for_image(image)
		if (built["materials"] as Array).is_empty():
			var refused := HFTranslationType.t("{file}: {problem}")
			_toast(
				plugin,
				refused.format({"file": image.get_file(), "problem": HFTextureFolder.report(built)})
			)
			return
		material = built["materials"][0]
		path = material.resource_path
		if Engine.is_editor_hint() and int(built["made"]) > 0:
			var file_system := EditorInterface.get_resource_filesystem()
			if file_system:
				file_system.scan()
	else:
		material = ResourceLoader.load(path) as Material
	if material == null:
		var unloaded := HFTranslationType.t("{file} could not be loaded as a material")
		_toast(plugin, unloaded.format({"file": path.get_file()}))
		return
	var slot := -1
	if root.material_manager:
		slot = root.material_manager.slot_of_path(path)
	_paint_dropped(plugin, root, position, slot, material)


## The first image among `files`, or "".
static func image_path_in(files: Array) -> String:
	for path in files:
		var kind := resource_kind(str(path))
		if ClassDB.is_parent_class(kind, "Texture") or ClassDB.is_parent_class(kind, "Image"):
			return str(path)
	return ""


## Why a drop of `files` paints nothing.
static func _refusal_text(files: Array) -> String:
	var first := str(files[0]) if not files.is_empty() else ""
	return "%s is not a material a face can wear" % first.get_file()


static func handle_material_drop(plugin: Object, position: Vector2, data: Variant) -> void:
	if not is_material_drag_data(data):
		return
	var root = plugin.active_root if plugin.active_root else plugin._get_level_root()
	if not root:
		return
	if bool(data.get("hidden", false)):
		_hide_dropped(plugin, root, position)
		return
	var mat_idx: int = int(data.get("index", -1))
	if mat_idx < 0:
		return
	if mat_idx >= root.get_materials().size():
		var gone := HFTranslationType.t("Material #{slot} is no longer in the palette")
		_toast(plugin, gone.format({"slot": mat_idx}))
		return
	_paint_dropped(plugin, root, position, mat_idx, root.material_manager.get_material(mat_idx))


## Paint the face under `position` with the material in palette slot `slot`, or
## every selected face when that face is one of them, as one undo step. A `slot`
## of -1 adds `material` to the palette first, in the same step.
static func _paint_dropped(
	plugin: Object, root: Node, position: Vector2, slot: int, material: Material
) -> void:
	var camera = plugin.last_3d_camera
	if not camera:
		return
	var hit: Dictionary = root.pick_face(camera, position)
	if hit.is_empty():
		_toast(plugin, "No face under drop position")
		return
	var brush: DraftBrushType = hit.get("brush") as DraftBrushType
	var face_idx: int = int(hit.get("face_idx", -1))
	if brush == null or face_idx < 0:
		return
	var targets := _drop_targets(root, brush, face_idx)
	if targets.is_empty():
		return
	var adds_slot := slot < 0
	# A brush scope claims that nothing but those brushes changes, so a drop that
	# adds a palette slot records the whole level instead, and one Ctrl+Z takes
	# the slot back with the paint.
	var before := HFUndoHelper.capture_scope_or_state(root, [] if adds_slot else targets.keys())
	if adds_slot:
		slot = root.add_material_to_palette(material)
	var count := 0
	for brush_id in targets:
		# Writes face.material_idx and rebuilds that brush's preview; the palette
		# is read to check the slot is usable and never written (#761).
		root.assign_material_to_faces_by_id(brush_id, targets[brush_id], slot)
		count += (targets[brush_id] as Array).size()
	HFUndoHelper.commit_completed_if_changed(
		plugin._get_undo_redo(),
		root,
		"Drop Material on Face" if count == 1 else "Drop Material on Faces",
		before["state"],
		Callable(plugin, "_record_history"),
		before["scope_ids"]
	)
	HFPluginMaterialCommands.note_material_used(root, root.material_manager.get_material(slot))
	if plugin.dock:
		plugin.dock._selected_material_index = slot
		if plugin.dock.material_browser:
			plugin.dock.material_browser.set_selected_index(slot)
		plugin.dock._refresh_uv_canvas()
		var applied: String = (
			HFTranslationType.t("Applied material #{slot} to face")
			if count == 1
			else HFTranslationType.t("Applied material #{slot} to {count} faces")
		)
		plugin.dock.show_toast(applied.format({"slot": slot, "count": count}), 0)


## The Hidden swatch dropped on a face (#1719): that face, or every selected face
## when it is one of them, made Hidden as one undo step, as a material applies.
static func _hide_dropped(plugin: Object, root: Node, position: Vector2) -> void:
	var camera = plugin.last_3d_camera
	if not camera:
		return
	var hit: Dictionary = root.pick_face(camera, position)
	if hit.is_empty():
		_toast(plugin, "No face under drop position")
		return
	var brush: DraftBrushType = hit.get("brush") as DraftBrushType
	var face_idx: int = int(hit.get("face_idx", -1))
	if brush == null or face_idx < 0:
		return
	var targets := _drop_targets(root, brush, face_idx)
	if targets.is_empty():
		return
	var before := HFUndoHelper.capture_scope_or_state(root, targets.keys())
	var count: int = root.set_faces_hidden(targets, true)
	HFUndoHelper.commit_completed_if_changed(
		plugin._get_undo_redo(),
		root,
		"Make Face Hidden" if count == 1 else "Make Faces Hidden",
		before["state"],
		Callable(plugin, "_record_history"),
		before["scope_ids"]
	)
	if plugin.dock:
		var hidden := HFTranslationType.tn(
			"{count} face made Hidden", "{count} faces made Hidden", count
		)
		plugin.dock.show_toast(hidden.format({"count": count}), 0)


## `{brush_id: [face indices]}` for a drop on face `face_idx` of `brush`: that
## face, or the whole face selection when the face is in it, as Assign does.
##
## Each brush is keyed by the id the dock and the gizmo plugin mint when it is
## still empty. This path used to fall back to the node's instance id, and
## nothing resolves one: assign_material_to_faces_by_id() looks brushes up by id
## only, so the drop found no brush and returned. An instance id would not have
## survived the undo record either, because a rebuilt brush gets a new one. An
## empty key would match the first brush that has no id, so it is left out.
static func _drop_targets(root: Node, brush: DraftBrushType, face_idx: int) -> Dictionary:
	var selection: Dictionary = root.face_selection
	# Read before an id is minted: the selection files a brush with no id under
	# its instance id.
	var picked: Array = selection.get(HFBrushSystemType.face_key(brush), [])
	var in_selection := false
	for index in picked:
		if int(index) == face_idx:
			in_selection = true
	var targets := {}
	if not in_selection:
		var brush_id := _minted_id(root, brush)
		if brush_id != "":
			targets[brush_id] = [face_idx]
		return targets
	for key in selection:
		var selected: DraftBrushType = root._find_brush_by_key(str(key))
		if selected == null:
			continue
		var brush_id := _minted_id(root, selected)
		if brush_id == "":
			continue
		var indices: Array = targets.get(brush_id, [])
		for index in selection[key]:
			var face := int(index)
			if face >= 0 and face < selected.faces.size() and not indices.has(face):
				indices.append(face)
		if not indices.is_empty():
			targets[brush_id] = indices
	return targets


static func _minted_id(root: Node, brush: DraftBrushType) -> String:
	return str(root.get_brush_info_from_node(brush).get("brush_id", ""))
