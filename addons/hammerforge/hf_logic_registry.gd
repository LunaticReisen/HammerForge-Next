@tool
class_name HFLogicRegistry
extends RefCounted
## Open, project-agnostic logic script registry for HammerForge Next.
##
## Supports two non-intrusive registration paths so updating the plugin never
## overwrites a game project's own puzzle/gameplay scripts:
##   A) Project JSON config at `res://hammerforge_logic.json`:
##        {
##          "logic_scripts": [
##            {
##              "label": "Button",
##              "script": "res://scripts/my_button.gd",
##              "prop_labels": { "toggle_mode": "Toggle Mode" },
##              "preview_method": "hf_preview_toggle"
##            }
##          ]
##        }
##   B) External @tool plugin / script API:
##        HFLogicRegistry.register_script("my_button", {
##            "label": "Button",
##            "script": "res://scripts/my_button.gd",
##            "prop_labels": { "toggle_mode": "Toggle Mode" },
##            "preview_method": "hf_preview_toggle",
##        })

const PROJECT_CONFIG_PATH := "res://hammerforge_logic.json"

static var _entries: Dictionary = {}
static var _order: Array[String] = []


static func register_script(id: String, spec: Dictionary) -> Dictionary:
	var clean_id := id.strip_edges()
	if clean_id == "":
		return {"ok": false, "message": "Logic script id cannot be empty."}
	var script_path := str(spec.get("script", spec.get("path", ""))).strip_edges()
	if script_path == "":
		return {"ok": false, "message": "Logic script '%s' requires a script path." % clean_id}
	var label := str(spec.get("label", "")).strip_edges()
	if label == "":
		label = script_path.get_file().get_basename()
	var prop_labels: Dictionary = {}
	var raw_labels: Variant = spec.get("prop_labels", {})
	if raw_labels is Dictionary:
		for k in (raw_labels as Dictionary):
			prop_labels[str(k)] = str((raw_labels as Dictionary)[k])
	var entry := {
		"id": clean_id,
		"label": label,
		"path": script_path,
		"prop_labels": prop_labels,
		"preview_method": str(spec.get("preview_method", "")).strip_edges(),
	}
	if not _entries.has(clean_id):
		_order.append(clean_id)
	_entries[clean_id] = entry
	return {"ok": true, "entry": entry}


static func unregister_script(id: String) -> void:
	var clean_id := id.strip_edges()
	if not _entries.has(clean_id):
		return
	_entries.erase(clean_id)
	_order.erase(clean_id)


static func clear() -> void:
	_entries.clear()
	_order.clear()


static func load_project_config(config_path: String = PROJECT_CONFIG_PATH) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if config_path == "" or not FileAccess.file_exists(config_path):
		return out
	var txt := FileAccess.get_file_as_string(config_path)
	if txt.strip_edges() == "":
		return out
	var json := JSON.new()
	if json.parse(txt) != OK or not (json.data is Dictionary):
		return out
	var list: Variant = (json.data as Dictionary).get("logic_scripts", [])
	if not (list is Array):
		return out
	for item in (list as Array):
		if not (item is Dictionary):
			continue
		var d := item as Dictionary
		var spath := str(d.get("script", d.get("path", ""))).strip_edges()
		if spath == "" or not ResourceLoader.exists(spath):
			continue
		var label := str(d.get("label", "")).strip_edges()
		if label == "":
			label = spath.get_file().get_basename()
		var prop_labels: Dictionary = {}
		var raw_labels: Variant = d.get("prop_labels", {})
		if raw_labels is Dictionary:
			for k in (raw_labels as Dictionary):
				prop_labels[str(k)] = str((raw_labels as Dictionary)[k])
		out.append({
			"id": str(d.get("id", spath)).strip_edges(),
			"label": label,
			"path": spath,
			"prop_labels": prop_labels,
			"preview_method": str(d.get("preview_method", "")).strip_edges(),
		})
	return out


## Merge registered scripts and project JSON scripts (deduplicated by script path).
static func get_available_scripts(config_path: String = PROJECT_CONFIG_PATH) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen_paths: Dictionary = {}
	for id in _order:
		var entry: Dictionary = _entries[id]
		var spath := str(entry.get("path", ""))
		if spath == "" or seen_paths.has(spath):
			continue
		if not ResourceLoader.exists(spath):
			continue
		seen_paths[spath] = true
		out.append(entry)
	for entry in load_project_config(config_path):
		var spath := str(entry.get("path", ""))
		if spath == "" or seen_paths.has(spath):
			continue
		seen_paths[spath] = true
		out.append(entry)
	return out


static func get_prop_label(
	prop_name: String, script_path: String = "", config_path: String = PROJECT_CONFIG_PATH
) -> String:
	var all_entries := get_available_scripts(config_path)
	if script_path != "":
		for entry in all_entries:
			if str(entry.get("path", "")) == script_path:
				var labels: Dictionary = entry.get("prop_labels", {})
				if labels.has(prop_name):
					return str(labels[prop_name])
	for entry in all_entries:
		var labels: Dictionary = entry.get("prop_labels", {})
		if labels.has(prop_name):
			return str(labels[prop_name])
	return ""


static func get_preview_method(node: Node, config_path: String = PROJECT_CONFIG_PATH) -> String:
	if node == null:
		return ""
	if node.has_method("hf_preview_toggle"):
		return "hf_preview_toggle"
	var scr: Script = node.get_script() as Script
	var spath := scr.resource_path if scr != null else ""
	if spath != "":
		for entry in get_available_scripts(config_path):
			if str(entry.get("path", "")) == spath:
				var pm := str(entry.get("preview_method", ""))
				if pm != "" and node.has_method(pm):
					return pm
	if node.has_method("set_open"):
		return "set_open"
	return ""


## Duck-typed check with zero hard coupling to host-project class names.
static func is_logic_node(node: Node, config_path: String = PROJECT_CONFIG_PATH) -> bool:
	if node == null:
		return false
	var scr: Script = node.get_script() as Script
	if scr != null:
		var registered_paths: Dictionary = {}
		for entry in get_available_scripts(config_path):
			registered_paths[str(entry.get("path", ""))] = true
		var cur: Script = scr
		while cur != null:
			if cur.get_global_name() == &"LogicNode":
				return true
			if cur.resource_path.ends_with("/logic_node.gd"):
				return true
			if registered_paths.has(cur.resource_path):
				return true
			cur = cur.get_base_script()
	return node.has_method("trigger") and node.get("targets") is Array
