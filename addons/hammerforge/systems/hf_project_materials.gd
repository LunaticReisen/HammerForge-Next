@tool
class_name HFProjectMaterials
extends RefCounted
## Project-wide material scanner for HammerForge Material Browser.
##
## Scans configurable project folders (default: `res://materials`, `res://textures`)
## for `.tres` and `.material` Material resources while excluding `res://addons/`
## and built-in HammerForge prototype textures.

const HFPrototypeTextures = preload("../hf_prototype_textures.gd")

const DEFAULT_SCAN_DIRS := ["res://materials", "res://textures"]
const SKIP_DIRS := ["addons", ".godot", "artifacts", "traces", ".git"]
const MATERIAL_TYPES := [
	"StandardMaterial3D",
	"ShaderMaterial",
	"ORMMaterial3D",
	"CanvasItemMaterial",
	"ProceduralSkyMaterial",
]


static func scan_material_paths(scan_dirs: Array = []) -> PackedStringArray:
	var dirs: Array = scan_dirs if not scan_dirs.is_empty() else DEFAULT_SCAN_DIRS
	var found: Dictionary = {}
	for raw_dir in dirs:
		var dir_path := str(raw_dir).strip_edges()
		if dir_path == "" or dir_path.begins_with("res://addons"):
			continue
		if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir_path)) and not DirAccess.dir_exists_absolute(dir_path):
			continue
		_scan_dir_recursive(dir_path, found)
	var out: Array[String] = []
	for p in found.keys():
		out.append(str(p))
	out.sort()
	return PackedStringArray(out)


static func _scan_dir_recursive(dir_path: String, found: Dictionary) -> void:
	var da := DirAccess.open(dir_path)
	if da == null:
		return
	da.list_dir_begin()
	var entry := da.get_next()
	while entry != "":
		if entry.begins_with("."):
			entry = da.get_next()
			continue
		var full := dir_path.path_join(entry)
		if da.current_is_dir():
			if not (entry in SKIP_DIRS):
				_scan_dir_recursive(full, found)
		else:
			var ext := entry.get_extension().to_lower()
			if ext == "tres" or ext == "material":
				if not full.begins_with(HFPrototypeTextures.MATERIALS_DIR) and not full.begins_with("res://addons/"):
					if _looks_like_material_resource(full) and ResourceLoader.exists(full):
						found[full] = true
		entry = da.get_next()
	da.list_dir_end()


static func _looks_like_material_resource(res_path: String) -> bool:
	if res_path.to_lower().ends_with(".material"):
		return true
	var f := FileAccess.open(res_path, FileAccess.READ)
	if f == null:
		return false
	var head := f.get_buffer(512).get_string_from_utf8()
	f.close()
	for t in MATERIAL_TYPES:
		if head.contains('type="%s"' % t) or head.contains("type='%s'" % t):
			return true
	return false
