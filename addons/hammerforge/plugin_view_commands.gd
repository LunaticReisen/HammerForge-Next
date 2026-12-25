@tool
class_name HFPluginViewCommands
extends RefCounted
## What is shown in a busy level (#1697): Hide Selection and Show Hidden, Isolate
## Selection and Isolate Visgroups with End Isolate, and Previous Visibility.
##
## The state is `HFVisgroupSystem`'s: a set of brushes and entities hidden apart
## from any visgroup, never saved with the level, and a history of the last
## visibilities kept apart from the undo history, so stepping back through it
## never undoes an edit.

const HFTranslationType = preload("hf_translation.gd")


## Hide the selected brushes and entities, and take them out of the selection.
static func hide_selection(plugin: Object, root: Node) -> void:
	var system = _system(root)
	var nodes: Array = plugin._current_selection_nodes()
	if system == null or nodes.is_empty():
		return
	var already_hidden := {}
	for hn in system.view_hidden_nodes():
		already_hidden[hn] = true
	var affected: Array = []
	for node in nodes:
		if node is Node3D and is_instance_valid(node) and not already_hidden.has(node):
			affected.append(node)
	if affected.is_empty():
		return
	var hidden: int = system.hide_from_view(affected)
	if hidden <= 0:
		return
	_commit_incremental_hide_undo(plugin, root, system, "Hide Selection", affected, true)
	_deselect(plugin, affected)
	if _live_baked_active(plugin, root):
		_said(
			plugin,
			HFTranslationType.t("Hid %d (temporarily switched to Draft view; Alt+H restores Baked view)") % hidden
		)
	else:
		_said(plugin, "Hid %d. Show Hidden (Alt+H) brings them back" % hidden)


static func show_hidden(plugin: Object, root: Node) -> void:
	var system = _system(root)
	if system == null:
		return
	if system.has_method("is_isolating") and system.is_isolating():
		end_isolate(plugin, root)
		return
	var affected: Array = system.view_hidden_nodes()
	var shown: int = system.show_hidden()
	if shown > 0 and not affected.is_empty():
		_commit_incremental_hide_undo(plugin, root, system, "Show Hidden", affected, false)
	_said(plugin, "Showed %d hidden" % shown if shown > 0 else "Nothing was hidden")


static func _commit_incremental_hide_undo(
	plugin: Object,
	root: Node,
	system: Object,
	action_name: String,
	affected_nodes: Array,
	do_hidden: bool
) -> void:
	if plugin == null or system == null or affected_nodes.is_empty():
		return
	var ur = plugin.call("_get_undo_redo") if plugin.has_method("_get_undo_redo") else plugin.get("undo_redo_manager")
	if ur == null:
		return
	var dock = plugin.get("dock")
	if ur is EditorUndoRedoManager:
		ur.create_action(action_name, UndoRedo.MERGE_DISABLE, root)
	else:
		ur.create_action(action_name)
	ur.add_do_method(system, "set_nodes_hidden_from_view", affected_nodes, do_hidden)
	ur.add_undo_method(system, "set_nodes_hidden_from_view", affected_nodes, not do_hidden)
	if dock and dock.has_method("refresh_visgroup_ui"):
		ur.add_do_method(dock, "refresh_visgroup_ui")
		ur.add_undo_method(dock, "refresh_visgroup_ui")
	ur.commit_action(false)


## Show only the selection, whatever visgroups it is in.
static func isolate_selection(plugin: Object, root: Node) -> void:
	var system = _system(root)
	if system == null or not system.isolate_nodes(plugin._current_selection_nodes()):
		return
	if _live_baked_active(plugin, root):
		_said(
			plugin,
			HFTranslationType.t("Isolated selection (temporarily switched to Draft view; End Isolate restores Baked view)")
		)
	else:
		_said(plugin, "Isolated the selection. End Isolate puts the rest back")


## Show only the visgroups the selection is in, and hide everything else.
static func isolate_visgroups(plugin: Object, root: Node) -> void:
	var system = _system(root)
	if system == null:
		return
	var names: Array = []
	for node in plugin._current_selection_nodes():
		for vg_name in system.get_visgroups_of(node):
			if not names.has(vg_name):
				names.append(vg_name)
	if not system.isolate_visgroups(names):
		_said(plugin, "Isolate Visgroups: the selection is in no visgroup", 1)
		return
	if _live_baked_active(plugin, root):
		_said(
			plugin,
			HFTranslationType.t("Isolated %s (temporarily switched to Draft view; End Isolate restores Baked view)") % ", ".join(names)
		)
	else:
		_said(plugin, "Isolated %s. End Isolate puts the rest back" % ", ".join(names))


static func end_isolate(plugin: Object, root: Node) -> void:
	var system = _system(root)
	if system == null:
		return
	if not system.end_isolate():
		_said(plugin, "No isolate to end", 1)
		return
	_said(plugin, "Ended the isolate")


static func previous_visibility(plugin: Object, root: Node) -> void:
	var system = _system(root)
	if system == null:
		return
	if not system.previous_view():
		_said(plugin, "No earlier visibility to go back to", 1)
		return
	_said(plugin, "Back to the visibility before (%d more)" % system.view_history_size())


static func _live_baked_active(plugin: Object, root: Node) -> bool:
	if plugin == null or root == null:
		return false
	var dock = plugin.get("dock")
	if dock == null or not bool(dock.get("_live_sync_enabled")):
		return false
	var baked: Node = root.get("baked_container") as Node
	return baked != null and is_instance_valid(baked) and baked.is_inside_tree()


static func _system(root: Node):
	return root.get("visgroup_system") if root else null


## Hidden nodes stay out of the selection, so nothing acts on what is not shown.
static func _deselect(plugin: Object, nodes: Array) -> void:
	var selection = plugin.get_editor_interface().get_selection()
	if selection:
		for node in nodes:
			if node is Node and is_instance_valid(node):
				selection.remove_node(node)
	if "hf_selection" in plugin:
		for node in nodes:
			plugin.hf_selection.erase(node)


static func _said(plugin: Object, message: String, severity: int = 0) -> void:
	var dock = plugin.get("dock")
	if dock == null:
		return
	if dock.has_method("refresh_visgroup_ui"):
		dock.refresh_visgroup_ui()
	dock.show_toast(message, severity)
