@tool
class_name HFDevCommands
extends RefCounted
## External developer commands the Console can run without touching the bridge
## or undo history.
##
## Any @tool script or external EditorPlugin can register commands on startup
## and remove them on teardown:
##
##     HFDevCommands.register("heal", func(args: Array) -> String:
##         return "healed %d" % args.size()
##     , {"label": "Heal", "help": "Example dev command"})

# Preloaded under its global name so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const HFCommandRegistry = preload("hf_command_registry.gd")
@warning_ignore_restore("shadowed_global_identifier")

## Registered entries keyed by id: {id, callable, label, help, aliases}.
static var _entries: Dictionary = {}
## Registration order, so UI lists and suggestions stay deterministic.
static var _order: Array[String] = []
## Incremented whenever the registry changes so Console UI can refresh lazily.
static var _revision: int = 0


## Register a custom command `id` backed by `callable`.
## `meta` may carry optional keys: `label` (String), `help` (String),
## `aliases` (Array / PackedStringArray).
## Rejects empty ids, whitespace, duplicates, collisions with built-in
## `HFCommandRegistry` ids, and invalid Callables without overwriting.
static func register(id: String, callable: Callable, meta: Dictionary = {}) -> Dictionary:
	if id == "":
		return {"ok": false, "message": "Command id cannot be empty."}
	if _has_whitespace(id):
		return {"ok": false, "message": "Command id '%s' cannot contain spaces." % id}
	if HFCommandRegistry.has(id) or HFCommandRegistry.has(id.to_lower()):
		return {
			"ok": false,
			"message": "Command id '%s' conflicts with a built-in HammerForge command." % id,
		}
	if _entries.has(id):
		return {"ok": false, "message": "Dev command '%s' is already registered." % id}
	if not callable.is_valid():
		return {"ok": false, "message": "Dev command '%s' requires a valid Callable." % id}

	var display_label := str(meta.get("label", "")).strip_edges()
	if display_label == "":
		display_label = id
	var help_text := str(meta.get("help", "")).strip_edges()
	var alias_list := PackedStringArray()
	var raw_aliases = meta.get("aliases", [])
	if raw_aliases is Array or raw_aliases is PackedStringArray:
		for item in raw_aliases:
			var text := str(item).strip_edges()
			if text != "" and not alias_list.has(text):
				alias_list.append(text)

	_entries[id] = {
		"id": id,
		"callable": callable,
		"label": display_label,
		"help": help_text,
		"aliases": alias_list,
	}
	_order.append(id)
	_revision += 1
	return {"ok": true, "message": "Registered dev command '%s'." % id}


## Remove a previously registered command. Safe to call when unknown.
static func unregister(id: String) -> void:
	if not _entries.has(id):
		return
	_entries.erase(id)
	_order.erase(id)
	_revision += 1


## Remove every registered dev command. Intended for tests and clean teardown.
static func clear() -> void:
	if _entries.is_empty():
		return
	_entries.clear()
	_order.clear()
	_revision += 1


## Monotonic counter bumped on every register/unregister/clear.
static func revision() -> int:
	return _revision


## A shallow copy of the entry for `id`, or `{}` when unknown.
static func find(id: String) -> Dictionary:
	if not _entries.has(id):
		return {}
	var entry: Dictionary = _entries[id]
	return {
		"id": entry["id"],
		"callable": entry["callable"],
		"label": entry["label"],
		"help": entry["help"],
		"aliases": PackedStringArray(entry["aliases"]),
	}


## Registered dev command ids in registration order.
static func ids() -> PackedStringArray:
	return PackedStringArray(_order)


## Whether `id` is currently registered.
static func has(id: String) -> bool:
	return _entries.has(id)


## Display label for `id`, or `""` when unknown.
static func label(id: String) -> String:
	if not _entries.has(id):
		return ""
	return str(_entries[id]["label"])


## Help string for `id`, or `""` when unknown.
static func help(id: String) -> String:
	if not _entries.has(id):
		return ""
	return str(_entries[id]["help"])


## Aliases for `id`. A copy.
static func aliases(id: String) -> PackedStringArray:
	if not _entries.has(id):
		return PackedStringArray()
	return PackedStringArray(_entries[id]["aliases"])


## Run `id` with `args`. Never touches undo or selection.
## Returns `{ok: bool, message: String}`.
## Note: GDScript has no try/catch, so this guards against missing ids, freed
## target objects, invalid Callables, and mismatched argument counts before
## invoking the Callable.
static func run(id: String, args: Array = []) -> Dictionary:
	if not _entries.has(id):
		return {"ok": false, "message": "There is no dev command '%s'." % id}
	var callable: Callable = _entries[id]["callable"]
	if not callable.is_valid():
		return {"ok": false, "message": "%s: callable is no longer valid." % id}
	var object_id := callable.get_object_id()
	if object_id != 0 and not is_instance_id_valid(object_id):
		return {"ok": false, "message": "%s: target object was freed." % id}

	var arg_count := callable.get_argument_count()
	var result: Variant = null
	if arg_count == 0:
		result = callable.call()
	elif arg_count == 1:
		result = callable.call(args)
	else:
		return {
			"ok": false,
			"message": "%s: expected callable taking (args: Array) or (), got %d arguments." % [
				id, arg_count
			],
		}

	if result is Dictionary and result.has("ok"):
		var ok := bool(result["ok"])
		var fallback := "%s: ok" % id if ok else "%s: failed" % id
		var msg := str(result.get("message", fallback)).strip_edges()
		return {"ok": ok, "message": msg if msg != "" else fallback}
	if result == null:
		return {"ok": true, "message": "%s: ok" % id}
	var text := str(result).strip_edges()
	return {"ok": true, "message": text if text != "" else "%s: ok" % id}


static func _has_whitespace(text: String) -> bool:
	for ch in [" ", "\t", "\n", "\r"]:
		if text.contains(ch):
			return true
	return false
