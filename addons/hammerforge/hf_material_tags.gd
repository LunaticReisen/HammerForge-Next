@tool
class_name HFMaterialTags
extends RefCounted
## Non-destructive material type classification and custom tag persistence.
## Stores path -> tag IDs and filter visibility in a standalone JSON file so
## `.tres` / `.png` / read-only built-in materials are never mutated.

const HFBlendMaterialHelperType = preload("systems/hf_blend_material_helper.gd")

const DEFAULT_TAGS_PATH := "user://hammerforge_material_tags.json"
static var tags_path: String = DEFAULT_TAGS_PATH

const BUILTIN_KEYS := ["standard", "blend", "tool", "shd"]
const BUILTIN_LABELS := {
	"standard": "Standard",
	"blend": "Blend",
	"tool": "Tool / Volume",
	"shd": "Shader (SHD)",
}
const TOOL_KEYWORDS := [
	"clip",
	"skip",
	"trigger",
	"ladder",
	"nodraw",
	"caulk",
	"playerclip",
	"monsterclip",
	"origin",
	"hint",
]
const TAG_PALETTE := [
	"#3B82F6",
	"#10B981",
	"#F59E0B",
	"#EC4899",
	"#8B5CF6",
	"#14B8A6",
	"#F97316",
	"#94A3B8",
]

var builtin_visible: Dictionary = {
	"standard": true,
	"blend": true,
	"tool": true,
	"shd": false,
}
var custom_tags: Array = []  # Array[Dictionary]: {id, name, color, visible}
var assignments: Dictionary = {}  # mat_path -> Array[String]
var custom_solo_only: bool = false
var solo_key: String = ""
var solo_backup: Dictionary = {}
var _next_palette_idx: int = 0
var persistence_enabled: bool = true


static func load_tags() -> HFMaterialTags:
	var store := HFMaterialTags.new()
	if FileAccess.file_exists(tags_path):
		var f := FileAccess.open(tags_path, FileAccess.READ)
		if f:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			f.close()
			if parsed is Dictionary:
				store._from_dict(parsed as Dictionary)
	return store


func save() -> void:
	if not persistence_enabled:
		return
	var f := FileAccess.open(tags_path, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(to_dict(), "\t"))
		f.close()


func to_dict() -> Dictionary:
	return {
		"builtin_visible": builtin_visible.duplicate(),
		"custom_tags": custom_tags.duplicate(true),
		"assignments": assignments.duplicate(true),
		"custom_solo_only": custom_solo_only,
		"next_palette_idx": _next_palette_idx,
	}


func _from_dict(d: Dictionary) -> void:
	var bv: Variant = d.get("builtin_visible", null)
	if bv is Dictionary:
		for k in BUILTIN_KEYS:
			if (bv as Dictionary).has(k):
				builtin_visible[k] = bool((bv as Dictionary)[k])
	var ct: Variant = d.get("custom_tags", null)
	if ct is Array:
		custom_tags.clear()
		for item in ct:
			if item is Dictionary:
				var tid := str((item as Dictionary).get("id", ""))
				var tname := str((item as Dictionary).get("name", "")).strip_edges()
				if tid != "" and tname != "":
					custom_tags.append({
						"id": tid,
						"name": tname,
						"color": str((item as Dictionary).get("color", TAG_PALETTE[0])),
						"visible": bool((item as Dictionary).get("visible", true)),
					})
	var asgn: Variant = d.get("assignments", null)
	if asgn is Dictionary:
		assignments.clear()
		for p in (asgn as Dictionary):
			var arr: Variant = (asgn as Dictionary)[p]
			if arr is Array:
				var clean: Array = []
				for tid_raw in arr:
					var s := str(tid_raw)
					if s != "" and not clean.has(s):
						clean.append(s)
				if not clean.is_empty():
					assignments[str(p)] = clean
	custom_solo_only = bool(d.get("custom_solo_only", false))
	_next_palette_idx = int(d.get("next_palette_idx", custom_tags.size()))


static func classify_builtin(mat_path: String, mat: Material) -> String:
	if mat is ShaderMaterial:
		if HFBlendMaterialHelperType.is_blend_material(mat):
			return "blend"
		return "shd"
	var base := mat_path.get_file().get_basename().to_lower()
	if base == "" and mat != null:
		base = mat.resource_name.to_lower()
	if base != "":
		for kw in TOOL_KEYWORDS:
			if base == kw or base.begins_with(kw + "_") or base.ends_with("_" + kw) or base.contains("_" + kw + "_"):
				return "tool"
	return "standard"


func get_custom_tag(tag_id: String) -> Dictionary:
	for item in custom_tags:
		if str(item.get("id", "")) == tag_id:
			return item
	return {}


func is_tag_visible(tag_id: String) -> bool:
	var t := get_custom_tag(tag_id)
	return bool(t.get("visible", false)) if not t.is_empty() else false


func create_tag(raw_name: String) -> Dictionary:
	var cleaned := raw_name.strip_edges()
	if cleaned == "":
		return {}
	for existing in custom_tags:
		if str(existing.get("name", "")).to_lower() == cleaned.to_lower():
			return existing
	var tid := "tag_%d_%d" % [Time.get_ticks_msec(), custom_tags.size() + 1]
	var color: String = TAG_PALETTE[_next_palette_idx % TAG_PALETTE.size()]
	_next_palette_idx += 1
	var entry := {
		"id": tid,
		"name": cleaned,
		"color": color,
		"visible": true,
	}
	custom_tags.append(entry)
	save()
	return entry


func delete_tag(tag_id: String) -> void:
	for i in range(custom_tags.size() - 1, -1, -1):
		if str(custom_tags[i].get("id", "")) == tag_id:
			custom_tags.remove_at(i)
	for p in assignments.keys():
		var arr: Array = assignments[p]
		arr.erase(tag_id)
		if arr.is_empty():
			assignments.erase(p)
	if solo_key == "tag:" + tag_id:
		solo_key = ""
		solo_backup = {}
		custom_solo_only = false
	elif custom_solo_only:
		var any_on := false
		for t in custom_tags:
			if bool(t.get("visible", false)):
				any_on = true
				break
		if not any_on:
			custom_solo_only = false
	save()


func get_tags_for(mat_path: String) -> Array:
	if mat_path == "" or not assignments.has(mat_path):
		return []
	var out: Array = []
	for tid in assignments[mat_path]:
		if not get_custom_tag(str(tid)).is_empty():
			out.append(str(tid))
	return out


func get_tag_names_for(mat_path: String) -> PackedStringArray:
	var out := PackedStringArray()
	for tid in get_tags_for(mat_path):
		var t := get_custom_tag(tid)
		if not t.is_empty():
			out.append(str(t["name"]))
	return out


func set_tag_on_paths(paths: Array, tag_id: String, enabled: bool) -> void:
	if get_custom_tag(tag_id).is_empty():
		return
	for p_raw in paths:
		var p := str(p_raw)
		if p == "":
			continue
		var arr: Array = assignments.get(p, []).duplicate()
		if enabled:
			if not arr.has(tag_id):
				arr.append(tag_id)
			assignments[p] = arr
		else:
			arr.erase(tag_id)
			if arr.is_empty():
				assignments.erase(p)
			else:
				assignments[p] = arr
	save()


func rename_path(old_path: String, new_path: String) -> void:
	if old_path == "" or new_path == "" or old_path == new_path:
		return
	if assignments.has(old_path):
		assignments[new_path] = assignments[old_path]
		assignments.erase(old_path)
		save()


func remove_path(target_path: String) -> bool:
	if target_path == "":
		return false
	if assignments.has(target_path):
		assignments.erase(target_path)
		save()
		return true
	return false


func _snapshot() -> Dictionary:
	var cv := {}
	for t in custom_tags:
		cv[str(t["id"])] = bool(t.get("visible", true))
	return {
		"builtin_visible": builtin_visible.duplicate(),
		"custom_visible": cv,
		"custom_solo_only": custom_solo_only,
	}


func _restore(snap: Dictionary) -> void:
	if snap.is_empty():
		return
	var bv: Dictionary = snap.get("builtin_visible", {})
	for k in BUILTIN_KEYS:
		if bv.has(k):
			builtin_visible[k] = bool(bv[k])
	var cv: Dictionary = snap.get("custom_visible", {})
	for t in custom_tags:
		var tid := str(t["id"])
		if cv.has(tid):
			t["visible"] = bool(cv[tid])
	custom_solo_only = bool(snap.get("custom_solo_only", false))
	solo_key = ""
	solo_backup = {}


func set_builtin_visible(key: String, vis: bool) -> void:
	if not builtin_visible.has(key):
		return
	builtin_visible[key] = vis
	solo_key = ""
	solo_backup = {}
	save()


func set_custom_visible(tag_id: String, vis: bool) -> void:
	for t in custom_tags:
		if str(t["id"]) == tag_id:
			t["visible"] = vis
			break
	solo_key = ""
	solo_backup = {}
	save()


func set_all_visible() -> void:
	for k in BUILTIN_KEYS:
		builtin_visible[k] = true
	for t in custom_tags:
		t["visible"] = true
	custom_solo_only = false
	solo_key = ""
	solo_backup = {}
	save()


func reset_default_filters() -> void:
	builtin_visible = {
		"standard": true,
		"blend": true,
		"tool": true,
		"shd": false,
	}
	for t in custom_tags:
		t["visible"] = true
	custom_solo_only = false
	solo_key = ""
	solo_backup = {}
	save()


func toggle_solo_builtin(key: String) -> void:
	var sk := "builtin:" + key
	if solo_key == sk and not solo_backup.is_empty():
		_restore(solo_backup)
	else:
		if solo_backup.is_empty():
			solo_backup = _snapshot()
		for k in BUILTIN_KEYS:
			builtin_visible[k] = (k == key)
		for t in custom_tags:
			t["visible"] = true
		custom_solo_only = false
		solo_key = sk
	save()


func toggle_solo_custom(tag_id: String) -> void:
	var sk := "tag:" + tag_id
	if solo_key == sk and not solo_backup.is_empty():
		_restore(solo_backup)
	else:
		if solo_backup.is_empty():
			solo_backup = _snapshot()
		for k in BUILTIN_KEYS:
			builtin_visible[k] = true
		for t in custom_tags:
			t["visible"] = (str(t["id"]) == tag_id)
		custom_solo_only = true
		solo_key = sk
	save()


func is_default_filter() -> bool:
	if custom_solo_only:
		return false
	var ok_b := (
		bool(builtin_visible.get("standard", true))
		and bool(builtin_visible.get("blend", true))
		and bool(builtin_visible.get("tool", true))
		and not bool(builtin_visible.get("shd", false))
	)
	if not ok_b:
		return false
	for t in custom_tags:
		if not bool(t.get("visible", true)):
			return false
	return true


func is_all_visible() -> bool:
	if custom_solo_only:
		return false
	for k in BUILTIN_KEYS:
		if not bool(builtin_visible.get(k, true)):
			return false
	for t in custom_tags:
		if not bool(t.get("visible", true)):
			return false
	return true


func passes_filter(mat_path: String, mat: Material) -> bool:
	var b := classify_builtin(mat_path, mat)
	if not bool(builtin_visible.get(b, true)):
		return false
	var tags := get_tags_for(mat_path)
	if custom_solo_only:
		for tid in tags:
			if is_tag_visible(tid):
				return true
		return false
	if not tags.is_empty():
		for tid in tags:
			if is_tag_visible(tid):
				return true
		return false
	return true


func button_label(translate_fn: Callable = Callable()) -> String:
	var tr := func(s: String) -> String:
		return str(translate_fn.call(s)) if translate_fn.is_valid() else s
	var base := tr.call("Types")
	if solo_key.begins_with("builtin:"):
		var k := solo_key.substr(8)
		return "%s · %s" % [base, tr.call(str(BUILTIN_LABELS.get(k, k)))]
	if solo_key.begins_with("tag:"):
		var t := get_custom_tag(solo_key.substr(4))
		if not t.is_empty():
			return "%s · %s" % [base, str(t["name"])]
	if is_default_filter():
		return base
	if is_all_visible():
		return "%s · %s" % [base, tr.call("All")]
	if custom_solo_only:
		var on_tags: Array = []
		for t in custom_tags:
			if bool(t.get("visible", false)):
				on_tags.append(t)
		if on_tags.size() == 1:
			return "%s · %s" % [base, str(on_tags[0]["name"])]
		return "%s (%d/%d)" % [base, on_tags.size(), custom_tags.size()]
	var total := BUILTIN_KEYS.size() + custom_tags.size()
	var on_cnt := 0
	for k in BUILTIN_KEYS:
		if bool(builtin_visible.get(k, true)):
			on_cnt += 1
	for t in custom_tags:
		if bool(t.get("visible", true)):
			on_cnt += 1
	return "%s (%d/%d)" % [base, on_cnt, total]
