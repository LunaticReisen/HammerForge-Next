@tool
class_name HFPluginConsole
extends RefCounted
## Installs the HammerForge Console into the editor, and routes the buttons on
## it back to the handlers that already exist on the dock.
##
## Four pieces of editor surface, all of them optional to the rest of the plugin
## — if any of this fails the editor keeps working, it just gets less
## HammerForge:
##
##   * a bottom panel tab, beside Output, Debugger and Audio, so the readout
##     sits where Godot puts a plugin's diagnostic surface instead of taking a
##     main screen and switching the editor away from the 3D view
##   * the mark on the left dock tab, through the EditorDock wrapper Godot 4.7
##     puts around a docked control
##   * a lamp in the 3D viewport toolbar, because the panel is usually closed
##     while you are building; it hides itself whenever the panel is open
##   * a warning sink, so anything HFLog raises reaches the Console Log tab
##     instead of only Godot shared Output panel

const HFConsolePanelType = preload("ui/hf_console_panel.gd")
const HFConsoleLogType = preload("hf_console_log.gd")
const HFStatusStripType = preload("ui/hf_status_strip.gd")
const HFEntityCensus = preload("hf_entity_census.gd")
const HFPluginCrashJournalType = preload("plugin_crash_journal.gd")
const HFPluginProblemReportType = preload("plugin_problem_report.gd")
const HFPluginUpdateCheckType = preload("plugin_update_check.gd")
const HFPluginCompareType = preload("plugin_compare.gd")
const HFTranslationType = preload("hf_translation.gd")

const PANEL_TITLE := "HammerForge Next"
## A floor, not a request. This control's minimum becomes the whole bottom
## panel row's minimum, and Output / Debugger share that row, so keep it low
## and let the user drag the split where they want it.
const PANEL_MIN_HEIGHT := 96.0
## The dock tab keeps the compact weight of the mark, drawn at about 16px.
const ICON_PATH := "res://addons/hammerforge/icon.svg"

# ---------------------------------------------------------------------------
# Install / teardown
# ---------------------------------------------------------------------------


static func setup(plugin: Object) -> void:
	if plugin == null:
		return
	var log_buffer = HFConsoleLogType.shared()
	HFLog.set_sink(log_buffer)

	var panel = HFConsolePanelType.new()
	plugin.set("console_panel", panel)
	panel.set_log(log_buffer)
	panel.set_theme_source(plugin.get("base_control"))
	panel.set_prefs(plugin.get("_user_prefs"))
	panel.set_dock(plugin.get("dock"))
	panel.action_requested.connect(Callable(plugin, "_on_console_action"))
	if panel.has_signal("pref_changed") and plugin.has_method("_on_console_pref_changed"):
		panel.pref_changed.connect(Callable(plugin, "_on_console_pref_changed"))

	# HammerForge is a readout you glance at while building, so it lives in the
	# bottom panel row Godot already owns (Output, Debugger, Audio...) instead of
	# taking a main screen of its own. That row is where a plugin's diagnostic
	# surface belongs, and it leaves the 3D view where the user is working.
	# No anchors here: a bottom-panel page is fitted into a TabContainer, which
	# ignores them and only reads custom_minimum_size.
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size.y = PANEL_MIN_HEIGHT
	HFTranslationType.adopt(panel)
	const HFSplitWorkspaceType = preload("ui/hf_split_workspace.gd")
	var bottom_ws = HFSplitWorkspaceType.new()
	bottom_ws.name = "HFBottomSplitWorkspace"
	bottom_ws.workspace_id = "bottom"
	bottom_ws.auto_hide_single_header = true
	bottom_ws.setup(plugin.get("base_control"))
	HFTranslationType.adopt(bottom_ws)
	bottom_ws.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom_ws.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bottom_ws.custom_minimum_size.y = PANEL_MIN_HEIGHT
	bottom_ws.register_module("console", "Console", panel)
	plugin.set("_bottom_workspace", bottom_ws)
	var existing_holder = plugin.get("console_dock_holder")
	if existing_holder != null and is_instance_valid(existing_holder):
		existing_holder.add_child(bottom_ws)
	elif ClassDB.class_exists("EditorDock"):
		var holder = ClassDB.instantiate("EditorDock")
		if holder != null:
			holder.name = "HammerForgeConsoleDock"
			holder.set("title", PANEL_TITLE)
			holder.set("layout_key", "hammerforge_console")
			var bottom_slot := EditorDock.DOCK_SLOT_BOTTOM if ClassDB.class_has_integer_constant("EditorDock", "DOCK_SLOT_BOTTOM") else 8
			holder.set("default_slot", bottom_slot)
			holder.set("available_layouts", 7)
			holder.set("closable", true)
			var ic := _icon()
			if ic:
				holder.set("dock_icon", ic)
			holder.add_child(bottom_ws)
			plugin.set("console_dock_holder", holder)
			plugin.add_dock(holder)
		else:
			plugin.add_control_to_bottom_panel(bottom_ws, PANEL_TITLE)
			_place_after_project_page(bottom_ws)
	else:
		plugin.add_control_to_bottom_panel(bottom_ws, PANEL_TITLE)
		_place_after_project_page(bottom_ws)

	plugin.set("console_strip", null)
	plugin.set("console_sync_timer", null)

	apply_icons(plugin)
	log_buffer.info(
		"HammerForge Next %s ready — Console lives in the bottom panel row." % _version(),
		"plugin"
	)


static func teardown(plugin: Object, keep_holder: bool = false) -> void:
	if plugin == null:
		return
	HFLog.set_sink(null)
	var sync_timer = plugin.get("console_sync_timer")
	if sync_timer and is_instance_valid(sync_timer):
		sync_timer.queue_free()
	plugin.set("console_sync_timer", null)
	var strip = plugin.get("console_strip")
	if strip and is_instance_valid(strip):
		if strip.console_requested.is_connected(Callable(plugin, "_on_console_requested")):
			strip.console_requested.disconnect(Callable(plugin, "_on_console_requested"))
		plugin.remove_control_from_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, strip)
		strip.queue_free()
	plugin.set("console_strip", null)

	var holder = plugin.get("console_dock_holder")
	var bottom_ws = plugin.get("_bottom_workspace")
	var panel = plugin.get("console_panel")
	if panel and is_instance_valid(panel):
		if panel.action_requested.is_connected(Callable(plugin, "_on_console_action")):
			panel.action_requested.disconnect(Callable(plugin, "_on_console_action"))
		if panel.has_signal("pref_changed") and plugin.has_method("_on_console_pref_changed"):
			if panel.pref_changed.is_connected(Callable(plugin, "_on_console_pref_changed")):
				panel.pref_changed.disconnect(Callable(plugin, "_on_console_pref_changed"))
		if panel.get_parent():
			panel.get_parent().remove_child(panel)
		panel.queue_free()
	if keep_holder and holder and is_instance_valid(holder):
		if bottom_ws and is_instance_valid(bottom_ws):
			if bottom_ws.get_parent():
				bottom_ws.get_parent().remove_child(bottom_ws)
			bottom_ws.queue_free()
		plugin.set("_bottom_workspace", null)
		plugin.set("console_panel", null)
		return
	if holder and is_instance_valid(holder):
		plugin.remove_dock(holder)
		holder.queue_free()
	elif bottom_ws and is_instance_valid(bottom_ws):
		plugin.remove_control_from_bottom_panel(bottom_ws)
	if bottom_ws and is_instance_valid(bottom_ws) and not (holder and is_instance_valid(holder)):
		bottom_ws.queue_free()
	plugin.set("_bottom_workspace", null)
	plugin.set("console_dock_holder", null)
	plugin.set("console_panel", null)


## The lamp and the Console header both state the review count. When the panel is
## on screen the header wins and the lamp steps aside, so the same status is
## never written twice in the same glance.
static func _sync_strip_visibility(strip: Control, panel: Control) -> void:
	if strip == null or not is_instance_valid(strip) or panel == null:
		return
	strip.visible = true


## Bottom-panel pages are appended at the end of the row. When the project's own
## Recoil page is present, move this page right behind it so the two project
## surfaces read as a pair no matter which plugin registered first.
static func _place_after_project_page(panel: Control) -> void:
	var row := panel.get_parent()
	if row == null:
		return
	for i in row.get_child_count():
		var child := row.get_child(i)
		if child == panel:
			continue
		var title := ""
		if row is TabContainer:
			title = row.get_tab_title(i)
		if child.name == &"RecoilLab" or child.name == &"Recoil" or title == "Recoil":
			if panel.get_index() != i + 1:
				row.move_child(panel, i + 1)
			return


## Stamp the HammerForge mark onto the dock tab. Re-run whenever the editor
## theme changes, because the editor rebuilds its tab bars around a theme change
## and drops icons set from outside it.
static func apply_icons(plugin: Object) -> void:
	if plugin == null:
		return
	var icon := _icon()
	if icon == null:
		return
	var dock = plugin.get("dock")
	if dock == null or not is_instance_valid(dock):
		return
	# Godot 4.7 wraps a docked control in an EditorDock, and that wrapper draws
	# its icon only when told to. Avoid calling set_dock_tab_icon() on an
	# EditorDock child, which fails !legacy_docks.has(p_control) in C++.
	var wrapper = dock.get_parent()
	if wrapper and wrapper is EditorDock:
		wrapper.dock_icon = icon
		wrapper.force_show_icon = true
	elif plugin.has_method("set_dock_tab_icon"):
		plugin.set_dock_tab_icon(dock, icon)


## Bring the dock tab forward. "Open Editor Dock" is often the first thing a new
## user presses, and a dock that is present but behind another tab looks like
## nothing happened at all. The Console is a bottom panel now, so raising the
## dock must not also switch the main screen away from whatever the user was
## doing.
static func focus_dock(plugin: Object) -> void:
	var dock = plugin.get("dock") if plugin else null
	if dock == null or not is_instance_valid(dock) or not dock.is_inside_tree():
		return
	var wrapper = dock.get_parent()
	if wrapper and wrapper is EditorDock:
		wrapper.make_visible()


## Raise the Console's bottom-panel tab. Sent by the viewport lamp and by the
## "Open Editor Dock" round trip.
static func open_console(plugin: Object) -> void:
	if plugin == null:
		return
	if plugin.has_method("focus_workspace_module"):
		plugin.call("focus_workspace_module", "console")
	var holder = plugin.get("console_dock_holder")
	if holder and is_instance_valid(holder) and holder.has_method("make_visible"):
		holder.make_visible()
		return
	var bottom_ws = plugin.get("_bottom_workspace")
	if bottom_ws and is_instance_valid(bottom_ws) and plugin.has_method("make_bottom_panel_item_visible"):
		plugin.call("make_bottom_panel_item_visible", bottom_ws)
		return
	var panel = plugin.get("console_panel")
	if panel == null or not is_instance_valid(panel):
		return
	if plugin.has_method("make_bottom_panel_item_visible"):
		plugin.call("make_bottom_panel_item_visible", panel)


static func open_preferences(plugin: Object) -> void:
	open_console(plugin)
	var panel = plugin.get("console_panel") if plugin else null
	if panel and is_instance_valid(panel) and panel.has_method("open_preferences_tab"):
		panel.open_preferences_tab()


## Whether the Status board is translated too (#1702). The page is a diagnostic
## readout, so it keeps its English rows unless the reader turned the switch on;
## the page itself owns that choice, so this only forwards it.
static func apply_status_translation(plugin: Object) -> void:
	if plugin == null:
		return
	var panel = plugin.get("console_panel")
	if panel and is_instance_valid(panel) and panel.has_method("apply_status_translation"):
		panel.apply_status_translation()


static func _icon(path: String = ICON_PATH) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	var resource = load(path)
	return resource if resource is Texture2D else null


static func _version() -> String:
	return preload("hf_version.gd").display()


# ---------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------


## Every action on the Status board resolves to a handler the dock already has.
## The console deliberately owns none of these behaviours — it is a place to
## see them from, not a second implementation of them.
static func handle_action(plugin: Object, action_id: String) -> void:
	if plugin == null:
		return
	var panel = plugin.get("console_panel")
	var dock = plugin.get("dock")
	if dock != null and not is_instance_valid(dock):
		dock = null

	match action_id:
		"focus_dock":
			focus_dock(plugin)
		"create_starter":
			# Prefer the dock so its banner and hints refresh with the scene.
			# Without one, the plugin still knows how to build a starter level.
			if dock and dock.has_method("_on_create_level_root"):
				dock._on_create_level_root(true)
				_note(panel, "Created a starter level.")
			elif plugin.has_method("create_starter_level"):
				if plugin.call("create_starter_level") != null:
					_note(panel, "Created a starter level.")
		"bake":
			if dock and dock.has_method("_on_bake"):
				dock._on_bake()
				_note(panel, "Bake started.")
		"validate", "validate_fix":
			_run_validation(plugin, action_id == "validate_fix")
		"run_sanity":
			_run_sanity(plugin)
		"select_sanity_issue":
			_select_sanity_issue(plugin)
		"apply_chunk_size":
			_apply_recommended_chunk_size(plugin)
		"load_palette":
			if dock and dock.has_method("_on_material_add"):
				dock._on_material_add()
		"add_spawn":
			if dock and dock.has_method("_on_spawn_auto_create"):
				dock._on_spawn_auto_create()
				_note(panel, "Added a player spawn.")
		"enable_autosave":
			_enable_autosave(plugin)
		"reveal_autosave":
			_reveal_autosave(plugin)
		"export_entities":
			if dock and dock.has_method("open_entity_export"):
				dock.open_entity_export(panel.census_scope() if panel else "")
		"crash_open", "crash_copy", "crash_dismiss", "crash_test_end":
			HFPluginCrashJournalType.handle_action(plugin, action_id)
		"report_problem":
			HFPluginProblemReportType.open_form(plugin)
		"update_install", "update_notes", "update_skip", "update_later", "update_check_now", "update_open_releases", "update_snooze_7d", "update_snooze_30d", "update_unsnooze", "update_disable", "update_toggle_auto":
			HFPluginUpdateCheckType.handle_action(plugin, action_id)
		"compare_end":
			HFPluginCompareType.end(plugin)
		_ when action_id.begins_with("compare_pick:"):
			HFPluginCompareType.pick(plugin, action_id.trim_prefix("compare_pick:"))
		_ when action_id.begins_with("select_note:"):
			_select_note(plugin, action_id.trim_prefix("select_note:"))
		_ when action_id.begins_with("select_entity_class:"):
			_select_entity_class(plugin, action_id.trim_prefix("select_entity_class:"))
		_:
			HFConsoleLogType.shared().warn(
				"Console action '%s' has no handler." % action_id, "console"
			)
	if panel and is_instance_valid(panel):
		panel.refresh(true)


## Select one note from the Notes tab (#1700).
static func _select_note(plugin: Object, path: String) -> void:
	var dock = plugin.get("dock")
	var root = dock.get("level_root") if dock and is_instance_valid(dock) else null
	if root == null or not is_instance_valid(root):
		return
	var note: Node = root.get_node_or_null(NodePath(path))
	var selection = plugin.get_editor_interface().get_selection()
	if note == null or selection == null:
		return
	selection.clear()
	selection.add_node(note)


## Select every entity of one class in the Entities tab's scope (#1709).
static func _select_entity_class(plugin: Object, entity_class: String) -> void:
	var panel = plugin.get("console_panel")
	var dock = plugin.get("dock")
	var root = dock.get("level_root") if dock and is_instance_valid(dock) else null
	if root == null or not is_instance_valid(root):
		return
	var scope: String = panel.census_scope() if panel and is_instance_valid(panel) else ""
	var nodes := HFEntityCensus.of_class(root, entity_class, scope)
	var selection = plugin.get_editor_interface().get_selection()
	if selection == null:
		return
	selection.clear()
	# The census gives a brush entity by one of its brushes (#1958), and a click
	# selects all of them.
	for node in nodes:
		for part in root.entity_property_nodes(node):
			selection.add_node(part)
	_note(panel, "Selected %d %s." % [nodes.size(), entity_class])


static func _run_sanity(plugin: Object) -> void:
	var panel = plugin.get("console_panel")
	var dock = plugin.get("dock")
	var root = dock.get("level_root") if dock and is_instance_valid(dock) else null
	if root == null or not is_instance_valid(root):
		if panel and is_instance_valid(panel):
			panel.record_sanity([])
		return
	const HFBakeSanityType = preload("hf_bake_sanity.gd")
	var issues: Array[Dictionary] = HFBakeSanityType.run_checks(root)
	HFBakeSanityType.log_report(issues)
	if panel and is_instance_valid(panel) and panel.has_method("record_sanity"):
		panel.record_sanity(issues)
	if dock and dock.has_method("show_toast"):
		dock.show_toast(HFBakeSanityType.format_summary(issues), 0 if issues.is_empty() else 1)


static func _select_sanity_issue(plugin: Object) -> void:
	var panel = plugin.get("console_panel")
	var dock = plugin.get("dock")
	if panel == null or not is_instance_valid(panel) or not panel.has_method("get_next_sanity_issue"):
		return
	var issue: Dictionary = panel.get_next_sanity_issue()
	if issue.is_empty():
		if dock and dock.has_method("show_toast"):
			dock.show_toast("No valid flagged nodes to select", 1)
		return
	var target: Node = issue.get("node", null) as Node
	var selection = plugin.get_editor_interface().get_selection()
	if target != null and is_instance_valid(target) and selection != null:
		selection.clear()
		selection.add_node(target)
	if dock and dock.has_method("show_toast"):
		dock.show_toast(str(issue.get("message", target.name if target else "")), 1)


static func _run_validation(plugin: Object, auto_fix: bool) -> void:
	var panel = plugin.get("console_panel")
	var dock = plugin.get("dock")
	var root = dock.get("level_root") if dock and is_instance_valid(dock) else null
	if root == null or not is_instance_valid(root) or not root.has_method("validate_level"):
		if panel and is_instance_valid(panel):
			panel.record_validation([])
		return
	if auto_fix and dock and dock.has_method("_on_validate_fix"):
		dock._on_validate_fix()
	var result: Dictionary = root.validate_level(false)
	var issues: Array = result.get("issues", [])
	if panel and is_instance_valid(panel):
		panel.record_validation(issues)
	var buffer = HFConsoleLogType.shared()
	if issues.is_empty():
		buffer.info("Level check found no issues.", "check")
	else:
		buffer.warn(
			(
				"Level check found %d issue%s: %s"
				% [issues.size(), "" if issues.size() == 1 else "s", str(issues[0])]
			),
			"check"
		)


static func _apply_recommended_chunk_size(plugin: Object) -> void:
	var dock = plugin.get("dock")
	var root = dock.get("level_root") if dock and is_instance_valid(dock) else null
	if root == null or not is_instance_valid(root):
		return
	if not root.has_method("get_recommended_chunk_size"):
		return
	var recommended: float = root.get_recommended_chunk_size()
	if recommended <= 0.0:
		return
	# Through the dock's spinbox where there is one, so the dock's own handler
	# runs and its Advanced Bake section shows the new value too.
	var spin = dock.get("bake_chunk_size_spin") if dock else null
	if spin != null and is_instance_valid(spin):
		spin.value = recommended
		# Read it back, the way the dock's own bake path does. The control clamps,
		# and the Log tab line exists precisely so this action is auditable - so
		# reporting the number that was asked for rather than the one that landed
		# left a reader checking why their bake was still chunked wrong with a log
		# that disagreed with the level.
		recommended = spin.value
	else:
		root.set("bake_chunk_size", recommended)
		recommended = float(root.get("bake_chunk_size"))
	HFConsoleLogType.shared().info("Chunk size set to %d." % int(recommended), "settings")


static func _enable_autosave(plugin: Object) -> void:
	var dock = plugin.get("dock")
	var check = dock.get("autosave_enabled") if dock and is_instance_valid(dock) else null
	if check != null and is_instance_valid(check):
		check.button_pressed = true
		return
	var root = dock.get("level_root") if dock and is_instance_valid(dock) else null
	if root != null and is_instance_valid(root):
		root.set("hflevel_autosave_enabled", true)


static func _reveal_autosave(plugin: Object) -> void:
	var dock = plugin.get("dock")
	var root = dock.get("level_root") if dock and is_instance_valid(dock) else null
	if root == null or not is_instance_valid(root):
		return
	var path := ""
	if root.has_method("resolved_hflevel_path"):
		path = str(root.call("resolved_hflevel_path"))
	else:
		var path_value = root.get("hflevel_autosave_path")
		path = "" if path_value == null else str(path_value)
	if path == "":
		return
	var folder := ProjectSettings.globalize_path(path.get_base_dir())
	if folder != "" and DirAccess.dir_exists_absolute(folder):
		OS.shell_open(folder)
	else:
		HFConsoleLogType.shared().warn(
			"Autosave folder %s does not exist yet." % path.get_base_dir(), "autosave"
		)


static func _note(panel, message: String) -> void:
	if panel and is_instance_valid(panel):
		panel.note_event(message)
