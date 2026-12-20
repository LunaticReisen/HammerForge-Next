@tool
class_name HFDevTabBuilder
extends RefCounted
## Builds and drives the Console's "Dev" tab for commands registered through
## `HFDevCommands`. Kept out of `hf_console_panel.gd` so the Console panel stays
## thin and delegates tab layout to a dedicated builder.

const HFCommandLine = preload("../hf_command_line.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
@warning_ignore_start("shadowed_global_identifier")
const HFDevCommands = preload("../hf_dev_commands.gd")
const HFConsoleLog = preload("../hf_console_log.gd")
@warning_ignore_restore("shadowed_global_identifier")

const LOG_CATEGORY := "dev"


## Create the "Dev" tab under `tabs` and return handles for refresh/input.
## `inset_fn` is `HFConsolePanel._inset` so margins match the sibling tabs.
static func build(tabs: TabContainer, inset_fn: Callable) -> Dictionary:
	var page := VBoxContainer.new()
	page.name = "Dev"
	page.add_theme_constant_override("separation", 4)
	tabs.add_child(page)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	page.add_child(inset_fn.call(bar))

	var line := LineEdit.new()
	line.name = "DevCommandLine"
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.placeholder_text = "Type a dev command, e.g. heal"
	line.clear_button_enabled = true
	line.keep_editing_on_text_submit = true
	bar.add_child(line)

	var run_button := Button.new()
	run_button.name = "RunDevCommand"
	run_button.text = "Run"
	run_button.tooltip_text = "Run the dev command typed in this box."
	bar.add_child(run_button)

	var output := Label.new()
	output.name = "DevCommandOutput"
	output.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	output.text = ""
	page.add_child(inset_fn.call(output))

	var tree := Tree.new()
	tree.name = "DevCommandList"
	tree.columns = 3
	tree.column_titles_visible = true
	tree.set_column_title(0, "Command")
	tree.set_column_title(1, "Label")
	tree.set_column_title(2, "Description")
	tree.set_column_expand(0, false)
	tree.set_column_custom_minimum_width(0, 140)
	tree.set_column_expand(1, false)
	tree.set_column_custom_minimum_width(1, 140)
	tree.set_column_expand(2, true)
	tree.hide_root = true
	tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tree.tooltip_text = "Click a command to fill the input box; double-click to run it."
	page.add_child(inset_fn.call(tree))

	var handles := {
		"page": page,
		"line": line,
		"run_button": run_button,
		"output": output,
		"tree": tree,
		"revision": -1,
	}

	line.text_submitted.connect(func(_text: String): submit(handles))
	run_button.pressed.connect(func(): submit(handles))
	tree.item_selected.connect(func(): _on_item_selected(handles))
	tree.item_activated.connect(func(): _on_item_activated(handles))

	return handles


## Sync tab visibility and the registered command list against `HFDevCommands`.
## Hidden whenever no dev commands are registered.
static func refresh(tabs: TabContainer, handles: Dictionary, force: bool = false) -> void:
	if tabs == null or handles.is_empty():
		return
	var rev := HFDevCommands.revision()
	if not force and int(handles.get("revision", -1)) == rev:
		return
	handles["revision"] = rev

	var page: Control = handles.get("page")
	var tree: Tree = handles.get("tree")
	if page == null or not is_instance_valid(page):
		return

	var ids := HFDevCommands.ids()
	var tab_idx := page.get_index()
	var hidden := ids.is_empty()
	if tab_idx >= 0 and tab_idx < tabs.get_tab_count():
		tabs.set_tab_hidden(tab_idx, hidden)
		if hidden and tabs.current_tab == tab_idx:
			tabs.current_tab = 0

	if tree == null or not is_instance_valid(tree):
		return
	tree.clear()
	var top := tree.create_item()
	for id in ids:
		var info := HFDevCommands.find(id)
		var item := tree.create_item(top)
		item.set_text(0, id)
		item.set_metadata(0, id)
		item.set_text(1, str(info.get("label", id)))
		item.set_text(2, str(info.get("help", "")))


## Read and execute whatever is typed in the Dev tab's LineEdit.
static func submit(handles: Dictionary) -> Dictionary:
	var line_edit: LineEdit = handles.get("line")
	var output: Label = handles.get("output")
	var raw := line_edit.text.strip_edges() if line_edit else ""
	if raw == "":
		return {"ok": false, "message": ""}
	var parsed := HFCommandLine.read(raw)
	if not parsed["ok"]:
		var err_msg := str(parsed["message"])
		if output:
			output.text = err_msg
		HFConsoleLog.shared().warn(err_msg, LOG_CATEGORY)
		return parsed
	var id := str(parsed["id"])
	if not bool(parsed.get("dev", false)):
		var note := HFTranslationType.t(
			"'{command}' is a built-in command, not a dev command."
		).format({"command": id})
		if output:
			output.text = note
		HFConsoleLog.shared().warn(note, LOG_CATEGORY)
		return {"ok": false, "message": note}
	if line_edit:
		line_edit.clear()
	HFConsoleLog.shared().info("> " + raw, LOG_CATEGORY)
	var raw_args = parsed.get("params", {}).get("args", [])
	var args: Array = raw_args if raw_args is Array else []
	var outcome := HFDevCommands.run(id, args)
	if output:
		output.text = str(outcome["message"])
	if outcome["ok"]:
		HFConsoleLog.shared().info(str(outcome["message"]), LOG_CATEGORY)
	else:
		HFConsoleLog.shared().warn(str(outcome["message"]), LOG_CATEGORY)
	return outcome


static func apply_theme(handles: Dictionary, base_control: Control) -> void:
	var output: Label = handles.get("output")
	if output and is_instance_valid(output):
		output.add_theme_color_override("font_color", HFThemeUtils.muted_text(base_control))


static func _on_item_selected(handles: Dictionary) -> void:
	var tree: Tree = handles.get("tree")
	var line_edit: LineEdit = handles.get("line")
	if tree == null or line_edit == null:
		return
	var item := tree.get_selected()
	if item == null:
		return
	var id := str(item.get_metadata(0))
	if id == "":
		return
	line_edit.text = id
	line_edit.caret_column = id.length()


static func _on_item_activated(handles: Dictionary) -> void:
	_on_item_selected(handles)
	submit(handles)
