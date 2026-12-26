@tool
class_name HFConsolePanel
extends VBoxContainer
## The HammerForge Console — the editor bottom panel behind the HammerForge
## button, and the addon's front door.
##
## Three tabs, in the order a question arrives:
##
##   Status    is anything wrong, and what is the one button that fixes it
##   Controls  every switch, grouped and captioned
##   Log       what HammerForge has actually been doing
##
## The panel never computes anything itself. HFStatusBoard decides severities,
## HFConsoleLog holds the messages, and the dock owns the settings; this draws
## them and routes the button presses back out through `action_requested`.

const HFStatusBoardType = preload("../hf_status_board.gd")
const HFNotesType = preload("../hf_notes.gd")
const HFConsoleLogType = preload("../hf_console_log.gd")
const HFStatusLampType = preload("hf_status_lamp.gd")
const HFAccessibilityType = preload("../hf_accessibility.gd")
const HFStatusRowType = preload("hf_status_row.gd")
const HFConsoleControlsType = preload("hf_console_controls.gd")
const HFConsoleLogViewType = preload("hf_console_log_view.gd")
const HFEntityCensusType = preload("../hf_entity_census.gd")
const HFCommandLineViewType = preload("hf_command_line_view.gd")
const HFDevTabBuilderType = preload("dev_tab_builder.gd")
const HFConsoleShortcutsType = preload("hf_console_shortcuts.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFUIFactoryType = preload("hf_ui_factory.gd")
const HFEditorTheme = preload("hf_editor_theme.gd")
const HFUpdateCheckType = preload("../hf_update_check.gd")

const HFVersionType = preload("../hf_version.gd")

## One strip, not a page: the header is the row that stays visible when the
## bottom panel is collapsed to its minimum, so it carries the summary and the
## actions and nothing that can wrap.
const HEADER_HEIGHT := 28
const HEADER_FONT_SIZE := 14
const HEADER_MUTED_FONT_SIZE := 13

## Counts and flags are cheap enough to read every second.
const POLL_SECONDS := 1.0

## The level walks behind the vertex estimate and the chunk recommendation are
## not, so they refresh on this slower beat, plus whenever the reader asks.
const DEEP_POLL_TICKS := 10

enum Tab { STATUS, LOG, ENTITIES, SHORTCUTS, NOTES, COMPARE, DEV, CONTROLS }

signal action_requested(action_id: String)
signal pref_changed(label: String, value: Variant)

var _dock = null
var _prefs = null
var _base_control: Control = null
var _log = null
## True while _restore_console_tab sets the tab, so that is not written back as a
## user change (and the saved name survives untouched).
var _restoring_tab: bool = false

var _summary_lamp: HFStatusLamp = null
var _summary_label: Label = null
var _scope_label: Label = null
var _checked_label: Label = null
var _version_btn: MenuButton = null
var _tabs: TabContainer = null
var _status_list: VBoxContainer = null
var _status_page: Control = null
var _recheck_btn: Button = null
var _attention_only: CheckButton = null
var _controls: HFConsoleControls = null
var _log_view: HFConsoleLogView = null
var _command_line = null  # The line under the tabs, where a command is typed (#1696)
var _poll: Timer = null
var _census_scope: OptionButton = null  # Entities tab: the whole level, the cordons, a visgroup
var _census_tree: Tree = null  # Entities tab: one row per class, with its count (#1709)
var _census_shown: Array = []  # What the Entities tab shows now: its scopes and its rows
var _notes_tree: Tree = null  # Notes tab: every note by kind (#1700)
var _notes_shown: Array = []  # What the Notes tab shows now
var _compare_label: Label = null  # Compare tab: what was compared, and the summary (#1701)
var _compare_tree: Tree = null  # Compare tab: each change, which selects what it names
var _compare_end: Button = null
var _dev_tab: Dictionary = {}
var _shortcuts_page: Control = null
var _shortcuts_view = null  # Dev tab handles built by HFDevTabBuilder

var _rows: Dictionary = {}  # check id -> HFStatusRow
var _row_order: Array = []
var _cached: Dictionary = {}
var _sanity_raw_issues: Array[Dictionary] = []
var _sanity_cycle_idx: int = 0
var _tick: int = 0
var _last_deep_context: Dictionary = {}
var _hide_when_fine: bool = false
## Severity of the session-log check, so "Open Log" can land on the lines that
## check counted rather than on the whole buffer.
var _log_severity: int = HFStatusBoardType.Severity.OK


func _init() -> void:
	name = "HammerForge"
	add_theme_constant_override("separation", 0)
	_build()


func _ready() -> void:
	visibility_changed.connect(_on_visibility_changed)
	_on_visibility_changed()
	HFAccessibilityType.attach(self)


func _exit_tree() -> void:
	if visibility_changed.is_connected(_on_visibility_changed):
		visibility_changed.disconnect(_on_visibility_changed)
	if _poll:
		_poll.stop()
	_log = null


## 命令输入行（HF 命令的参数化调用器）。2026-12-10 用户要求把这条 UI 撤掉，
## 代码保留以便以后恢复：把 ENABLE_COMMAND_LINE 改回 true 即可。
## 撤掉它不影响 agent：外部走的是 hf_mcp_dispatcher 的 hf_* 工具，
## 不经过这条输入行，也不经过 Console 面板。
const ENABLE_COMMAND_LINE := false


# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------


func _build() -> void:
	clip_contents = true
	custom_minimum_size.x = 0
	_build_header()
	add_child(HSeparator.new())

	_tabs = TabContainer.new()
	_tabs.custom_minimum_size.x = 0
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.tab_changed.connect(_on_tab_changed)
	add_child(_tabs)

	_build_status_tab()
	_build_log_tab()
	_build_entities_tab()
	_build_shortcuts_tab()
	_build_notes_tab()
	_build_compare_tab()
	_build_dev_tab()
	_build_controls_tab()

	var pref_page := _tabs.get_node_or_null("Controls")
	if pref_page:
		_tabs.current_tab = pref_page.get_index()

	if ENABLE_COMMAND_LINE:
		_command_line = HFCommandLineViewType.new()
		add_child(_inset(_command_line))

	_poll = Timer.new()
	_poll.wait_time = POLL_SECONDS
	_poll.autostart = false
	_poll.timeout.connect(_on_poll)
	add_child(_poll)

	# The lockup and the muted text colours are resolved here rather than
	# waiting for set_theme_source(), so the header is never briefly blank.
	_apply_theme()
	_sync_attention_toggle_visibility()


func _build_header() -> void:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 2)
	margin.add_theme_constant_override("margin_bottom", 2)
	add_child(margin)

	# One row: lamp, headline, scope, when it was checked, and the three
	# actions. The lockup used to sit here and the scope sat under the headline;
	# both cost height that a bottom panel does not have. The scope is clipped
	# and tooltipped instead, and the brand lives in the lamp's tooltip.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	# HEADER_HEIGHT is the whole strip, margins included (2 px above and below);
	# pin the row two pixels short of it so the outer strip measures 28, not 32.
	header.custom_minimum_size = Vector2(0, HEADER_HEIGHT - 4)
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(header)

	_summary_lamp = HFStatusLampType.new()
	_summary_lamp.custom_minimum_size = Vector2(16, 16)
	_summary_lamp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_summary_lamp.tooltip_text = (
		"HammerForge Next %s — brush-based level editing for Godot." % _read_version()
	)
	header.add_child(_summary_lamp)

	_summary_label = Label.new()
	_summary_label.text = "Checking..."
	_summary_label.add_theme_font_size_override("font_size", HEADER_FONT_SIZE)
	_summary_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(_summary_label)

	_scope_label = Label.new()
	_scope_label.add_theme_font_size_override("font_size", HEADER_MUTED_FONT_SIZE)
	_scope_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_scope_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scope_label.clip_text = true
	_scope_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.add_child(_scope_label)

	_checked_label = Label.new()
	_checked_label.add_theme_font_size_override("font_size", HEADER_MUTED_FONT_SIZE)
	_checked_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(_checked_label)

	_version_btn = MenuButton.new()
	_version_btn.name = "VersionUpdateBtn"
	_version_btn.flat = true
	_version_btn.focus_mode = Control.FOCUS_NONE
	_version_btn.add_theme_font_size_override("font_size", HEADER_MUTED_FONT_SIZE)
	_version_btn.custom_minimum_size.y = 22
	_version_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var vp := _version_btn.get_popup()
	vp.about_to_popup.connect(_rebuild_version_menu)
	vp.id_pressed.connect(_on_version_menu_id_pressed)
	header.add_child(_version_btn)
	_refresh_version_button()

	_attention_only = CheckButton.new()
	_attention_only.text = "Needs attention only"
	_attention_only.flat = true
	_attention_only.focus_mode = Control.FOCUS_NONE
	_attention_only.tooltip_text = "Hide the checks that are already fine."
	_attention_only.add_theme_font_size_override("font_size", HEADER_MUTED_FONT_SIZE)
	_attention_only.custom_minimum_size.y = 22
	_attention_only.toggled.connect(_on_attention_only_toggled)
	header.add_child(_attention_only)

	_recheck_btn = Button.new()
	_recheck_btn.text = "Re-check"
	_recheck_btn.tooltip_text = (
		"Re-run every check now, including the level scan, which is too slow to"
		+ "\nrun on the panel's own refresh."
	)
	_recheck_btn.add_theme_font_size_override("font_size", HEADER_MUTED_FONT_SIZE)
	_recheck_btn.add_theme_constant_override("icon_max_width", 14)
	_recheck_btn.custom_minimum_size.y = 22
	_recheck_btn.pressed.connect(_on_recheck_pressed)
	header.add_child(_recheck_btn)


func _build_status_tab() -> void:
	var page := VBoxContainer.new()
	page.name = "Status"
	page.add_theme_constant_override("separation", 4)
	_tabs.add_child(page)
	_status_page = page

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	page.add_child(_inset(scroll))

	_status_list = VBoxContainer.new()
	_status_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_list.add_theme_constant_override("separation", 0)
	scroll.add_child(_status_list)


## Every entity class in the level with its count, point entities and brush
## entities both, in the whole level, the active cordons or one visgroup (#1709).
## A click on a class selects every one of it. Export Entities writes the table.
func _build_entities_tab() -> void:
	var page := VBoxContainer.new()
	page.name = "Entities"
	page.add_theme_constant_override("separation", 4)
	_tabs.add_child(page)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	page.add_child(_inset(bar))
	var scope_label := Label.new()
	scope_label.text = "Count in"
	bar.add_child(scope_label)
	_census_scope = OptionButton.new()
	_census_scope.tooltip_text = "Count the whole level, what stands inside the active cordons, or one visgroup."
	_census_scope.item_selected.connect(func(_index: int): refresh_census())
	bar.add_child(_census_scope)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(spacer)
	var export := Button.new()
	export.text = "Export Entities..."
	export.tooltip_text = "Write every entity in this scope to a CSV, one row each, one column per property."
	export.pressed.connect(func(): action_requested.emit("export_entities"))
	bar.add_child(export)

	_census_tree = Tree.new()
	_census_tree.columns = 2
	_census_tree.column_titles_visible = true
	_census_tree.set_column_title(0, "Class")
	_census_tree.set_column_title(1, "Count")
	_census_tree.set_column_expand(1, false)
	_census_tree.set_column_custom_minimum_width(1, 64)
	_census_tree.hide_root = true
	_census_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_census_tree.tooltip_text = "Click a class to select every one of it."
	_census_tree.item_selected.connect(_on_census_picked)
	page.add_child(_inset(_census_tree))


## What the Entities tab counts in: "" for the whole level, or a scope
## `HFEntityCensus.entities()` takes.
func census_scope() -> String:
	if _census_scope == null or _census_scope.selected < 0:
		return ""
	return str(_census_scope.get_item_metadata(_census_scope.selected))


## Fill the Entities tab from the level as it is now.
func refresh_census() -> void:
	if _census_tree == null:
		return
	var root = _dock.get("level_root") if _dock != null and is_instance_valid(_dock) else null
	if root != null and not is_instance_valid(root):
		root = null
	var keep := census_scope()
	var scopes: Array = [["Whole level", ""], ["Inside cordons", HFEntityCensusType.SCOPE_CORDONS]]
	if root and root.visgroup_system:
		for vg_name in root.visgroup_system.get_visgroup_names():
			scopes.append(["Visgroup: %s" % vg_name, HFEntityCensusType.VISGROUP_SCOPE + vg_name])
	var rows: Array = HFEntityCensusType.table(root, keep) if root else []
	# Rebuilt only when it changed: the poll comes every second, and a rebuild
	# drops the row the mapper is pointing at.
	if [scopes, rows, keep] == _census_shown:
		return
	_census_shown = [scopes, rows, keep]
	_census_scope.clear()
	for i in scopes.size():
		_census_scope.add_item(scopes[i][0], i)
		_census_scope.set_item_metadata(i, scopes[i][1])
		if scopes[i][1] == keep:
			_census_scope.select(i)
	_census_tree.clear()
	var top := _census_tree.create_item()
	for row in rows:
		var item := _census_tree.create_item(top)
		item.set_text(0, str(row[0]))
		item.set_metadata(0, str(row[0]))
		item.set_text(1, str(row[1]))
		item.set_text_alignment(1, HORIZONTAL_ALIGNMENT_RIGHT)


func _build_shortcuts_tab() -> void:
	var page := MarginContainer.new()
	page.name = "Shortcuts"
	_inset_margins(page)
	_tabs.add_child(page)
	_shortcuts_page = page
	_shortcuts_view = HFConsoleShortcutsType.new()
	page.add_child(_shortcuts_view)


func apply_shortcuts_tab_visibility() -> void:
	if _tabs == null or not is_instance_valid(_tabs) or _shortcuts_page == null or not is_instance_valid(_shortcuts_page):
		return
	var idx := _tabs.get_tab_idx_from_control(_shortcuts_page)
	if idx < 0:
		return
	var show_tab := true
	if _prefs:
		show_tab = bool(_prefs.get_pref("show_shortcuts_tab", true))
	_tabs.set_tab_hidden(idx, not show_tab)
	if not show_tab and _tabs.current_tab == idx:
		var ctrl_page := _tabs.get_node_or_null("Controls")
		if ctrl_page:
			_tabs.current_tab = ctrl_page.get_index()


## Deferred: the action refreshes this panel, and the Tree must not change under
## its own selection signal.
## Every note in the level under its kind, open ones counted (#1700). A click
## selects the note, so Focus Selection frames it.
func _build_notes_tab() -> void:
	var page := VBoxContainer.new()
	page.name = "Notes"
	page.add_theme_constant_override("separation", 4)
	_tabs.add_child(page)
	_notes_tree = Tree.new()
	_notes_tree.columns = 3
	_notes_tree.column_titles_visible = true
	_notes_tree.set_column_title(0, "Note")
	_notes_tree.set_column_title(1, "Author")
	_notes_tree.set_column_title(2, "Done")
	_notes_tree.set_column_expand(2, false)
	_notes_tree.set_column_custom_minimum_width(2, 56)
	_notes_tree.hide_root = true
	_notes_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_notes_tree.tooltip_text = "Click a note to select it. F frames it in the viewport."
	_notes_tree.item_selected.connect(_on_note_picked)
	page.add_child(_inset(_notes_tree))


## Fill the Notes tab from the level as it is now.
func refresh_notes() -> void:
	if _notes_tree == null:
		return
	var root = _dock.get("level_root") if _dock != null and is_instance_valid(_dock) else null
	if root != null and not is_instance_valid(root):
		root = null
	var rows: Array = []
	for note in HFNotesType.notes(root) if root else []:
		rows.append(
			[note["kind"], note["title"], note["author"], note["done"], note["path"], note["body"]]
		)
	# Rebuilt only when it changed, so the row under the pointer stays.
	if rows == _notes_shown:
		return
	_notes_shown = rows
	_notes_tree.clear()
	var top := _notes_tree.create_item()
	for kind in HFNotesType.KINDS:
		var mine := rows.filter(func(row): return row[0] == kind)
		if mine.is_empty():
			continue
		var open := mine.filter(func(row): return not row[3]).size()
		var group := _notes_tree.create_item(top)
		var heading := {"kind": HFTranslationType.t(str(kind)), "count": open}
		group.set_text(0, HFTranslationType.t("{kind} ({count} open)").format(heading))
		group.set_selectable(0, false)
		group.set_selectable(1, false)
		group.set_selectable(2, false)
		for row in mine:
			var item := _notes_tree.create_item(group)
			item.set_text(0, str(row[1]))
			item.set_tooltip_text(0, str(row[5]) if str(row[5]) != "" else str(row[1]))
			item.set_text(1, str(row[2]))
			item.set_text(2, "yes" if row[3] else "")
			item.set_metadata(0, str(row[4]))
			if row[3]:
				for column in 3:
					item.set_custom_color(column, HFThemeUtils.muted_text(_base_control))
	_sync_optional_tabs()


func _on_note_picked() -> void:
	var item := _notes_tree.get_selected()
	if item != null and item.get_metadata(0) != null:
		action_requested.emit.call_deferred("select_note:" + str(item.get_metadata(0)))


func _on_census_picked() -> void:
	var item := _census_tree.get_selected()
	if item != null:
		action_requested.emit.call_deferred("select_entity_class:" + str(item.get_metadata(0)))


## What changed between the open level and a file (#1701), a row each.
func _build_compare_tab() -> void:
	var page := VBoxContainer.new()
	page.name = "Compare"
	page.add_theme_constant_override("separation", 4)
	_tabs.add_child(page)
	var head := HBoxContainer.new()
	page.add_child(_inset(head))
	_compare_label = Label.new()
	_compare_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_compare_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(_compare_label)
	_compare_end = Button.new()
	_compare_end.text = "End Compare"
	_compare_end.tooltip_text = "Take the compare's outlines off the viewport"
	_compare_end.pressed.connect(func(): action_requested.emit("compare_end"))
	head.add_child(_compare_end)
	_compare_tree = Tree.new()
	_compare_tree.hide_root = true
	_compare_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_compare_tree.tooltip_text = "Click a change to select what it names. F frames it in the viewport."
	_compare_tree.item_selected.connect(_on_compare_picked)
	page.add_child(_inset(_compare_tree))
	clear_compare()


## Show a compare with `file_name`: `result` is `HFLevelCompare.compare()`'s.
func show_compare(file_name: String, result: Dictionary) -> void:
	if _compare_tree == null:
		return
	var rows: Array = result.get("rows", [])
	var change: String = (
		rows[0]["text"] if not rows.is_empty() else HFTranslationType.t("No changes")
	)
	_compare_label.text = HFTranslationType.t("Against {file}: {change}").format(
		{"file": file_name, "change": change}
	)
	_compare_end.disabled = false
	_compare_tree.clear()
	var top := _compare_tree.create_item()
	for row in rows.slice(1):
		var item := _compare_tree.create_item(top)
		item.set_text(0, str(row["text"]))
		item.set_metadata(0, str(row["ref"]))
		item.set_selectable(0, str(row["ref"]) != "")
	var page := _compare_tree.get_parent().get_parent()
	var idx := page.get_index()
	_tabs.set_tab_hidden(idx, false)
	_tabs.current_tab = idx


func clear_compare() -> void:
	if _compare_tree == null:
		return
	_compare_tree.clear()
	_compare_label.text = "Nothing compared. File > Compare With... in the dock compares the open level with a .hflevel."
	_compare_end.disabled = true
	if _tabs:
		var idx := _tabs.get_tab_idx_from_control(_compare_tree.get_parent().get_parent())
		if idx >= 0:
			if _tabs.current_tab == idx and is_inside_tree():
				_tabs.current_tab = Tab.STATUS
			_tabs.set_tab_hidden(idx, true)


## The rows the Compare tab shows, as text.
func compare_rows() -> PackedStringArray:
	var out: PackedStringArray = []
	if _compare_tree == null or _compare_tree.get_root() == null:
		return out
	for item in _compare_tree.get_root().get_children():
		out.append(item.get_text(0))
	return out


func _on_compare_picked() -> void:
	var item := _compare_tree.get_selected()
	if item != null and str(item.get_metadata(0)) != "":
		action_requested.emit.call_deferred("compare_pick:" + str(item.get_metadata(0)))


func _build_controls_tab() -> void:
	var page := MarginContainer.new()
	page.name = "Controls"
	_inset_margins(page)
	_tabs.add_child(page)
	_tabs.set_tab_title(page.get_index(), "Preferences")
	_controls = HFConsoleControlsType.new()
	_controls.setting_changed.connect(_on_setting_changed)
	page.add_child(_controls)


## The command line under the tabs, which the plugin wires up.
func command_line():
	return _command_line


func open_preferences_tab() -> void:
	if not _tabs:
		return
	var ctrl_page := _tabs.get_node_or_null("Controls")
	if ctrl_page:
		_tabs.current_tab = ctrl_page.get_index()


func _build_log_tab() -> void:
	var page := MarginContainer.new()
	page.name = "Log"
	_inset_margins(page)
	_tabs.add_child(page)
	_log_view = HFConsoleLogViewType.new()
	page.add_child(_log_view)


func _build_dev_tab() -> void:
	_dev_tab = HFDevTabBuilderType.build(_tabs, _inset)
	HFDevTabBuilderType.refresh(_tabs, _dev_tab, true)


## Sync the Dev tab visibility and registered command table.
func refresh_dev_tab(force: bool = false) -> void:
	HFDevTabBuilderType.refresh(_tabs, _dev_tab, force)


## Tab bodies sit flush against the panel edges otherwise, which puts the last
## button of a row underneath the scrollbar.
static func _inset_margins(margin: MarginContainer) -> void:
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 4)


static func _inset(control: Control) -> MarginContainer:
	var margin := MarginContainer.new()
	_inset_margins(margin)
	margin.size_flags_vertical = control.size_flags_vertical
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(control)
	return margin


# ---------------------------------------------------------------------------
# Wiring
# ---------------------------------------------------------------------------


func set_dock(dock) -> void:
	_dock = dock
	if _controls:
		_controls.set_dock(dock)
	refresh(true)


func set_prefs(prefs) -> void:
	_prefs = prefs
	if _controls:
		_controls.set_prefs(prefs)
	apply_status_translation()
	apply_shortcuts_tab_visibility()
	_refresh_version_button()
	_restore_console_tab()


## Whether the Status board follows the dock's language too (#1702). The board is
## the diagnostic readout, so it opens in English; the role of gatekeeper is the
## reader's, through the settings switch. Gating the page's subtree keeps the
## rest of the Console and its tab titles translated while the rows stay English.
func apply_status_translation() -> void:
	if _status_page == null or not is_instance_valid(_status_page):
		return
	var on := false
	if _prefs:
		on = bool(_prefs.get_pref("translate_status", false))
	_status_page.auto_translate_mode = (
		Node.AUTO_TRANSLATE_MODE_INHERIT if on else Node.AUTO_TRANSLATE_MODE_DISABLED
	)
	_status_page.propagate_notification(NOTIFICATION_TRANSLATION_CHANGED)


## The panel is rebuilt from nothing on every editor start and on every
## language switch, so the tab the reader left open is reopened here (#1702).
func _restore_console_tab() -> void:
	if not _prefs or not _tabs:
		return
	var saved := str(_prefs.get_pref("console_tab", ""))
	if saved == "":
		return
	for tab_index in range(_tabs.get_tab_count()):
		var page := _tabs.get_tab_control(tab_index)
		if page and str(page.name) == saved:
			if _tabs.is_tab_hidden(tab_index):
				return
			if tab_index == _tabs.current_tab:
				return
			_restoring_tab = true
			_tabs.current_tab = tab_index
			_restoring_tab = false
			refresh(true)
			return


func set_log(buffer) -> void:
	_log = buffer
	if _log_view:
		_log_view.set_log(buffer)
	refresh(false)


func set_theme_source(base_control: Control) -> void:
	_base_control = base_control
	_apply_theme()


## Called by the plugin when something happened that the board should notice at
## once rather than on its next beat — a finished bake, a new scene, a level
## created. Always goes deep: these are exactly the moments the slow numbers
## have changed.
func note_event(message: String = "") -> void:
	if message != "" and _log:
		_log.info(message, "console")
	refresh(true)


## Cache a validation result so the Level check row can report it without the
## panel re-scanning the level on its own schedule.
func record_validation(issues: Array) -> void:
	_cached["validation_run"] = true
	_cached["validation_issues"] = issues.duplicate()
	_cached["validation_stamp"] = Time.get_time_string_from_system()
	refresh(false)


## Cache 8-point pre-bake sanity check results so the Status board can show them
## and let the user jump straight to flagged nodes.
func record_sanity(issues: Array) -> void:
	_sanity_raw_issues.clear()
	for it in issues:
		if it is Dictionary:
			_sanity_raw_issues.append(it as Dictionary)
	_sanity_cycle_idx = 0
	_cached["sanity_run"] = true
	_cached["sanity_issues"] = _sanity_raw_issues.duplicate()
	_cached["sanity_stamp"] = Time.get_time_string_from_system()
	refresh(false)


## Return the next valid flagged issue dictionary (`{"node", "message", ...}`),
## cycling across all flagged nodes in `_sanity_raw_issues`.
func get_next_sanity_issue() -> Dictionary:
	if _sanity_raw_issues.is_empty():
		return {}
	var count := _sanity_raw_issues.size()
	for offset in range(count):
		var idx := (_sanity_cycle_idx + offset) % count
		var it: Dictionary = _sanity_raw_issues[idx]
		var n: Variant = it.get("node", null)
		if n is Node and is_instance_valid(n):
			_sanity_cycle_idx = (idx + 1) % count
			return it
	return {}


## What a session that died left behind, or {} to take the row away (#1654).
func record_crash(report: Dictionary) -> void:
	if report.is_empty():
		_cached.erase("crash_report")
	else:
		_cached["crash_report"] = report.duplicate()
	refresh(false)


func crash_report() -> Dictionary:
	return _cached.get("crash_report", {})


## A newer HammerForge, `{"latest", "current"}`, or {} to take the row away
## (#1656).
func record_update(notice: Dictionary) -> void:
	if notice.is_empty():
		_cached.erase("update_notice")
	else:
		_cached["update_notice"] = notice.duplicate()
	_refresh_version_button()
	refresh(false)


func _make_update_arrow_icon(color: Color) -> Texture2D:
	if _base_control != null and is_instance_valid(_base_control):
		if _base_control.has_theme_icon("ArrowUp", "EditorIcons"):
			return _base_control.get_theme_icon("ArrowUp", "EditorIcons")
	var img := Image.create(14, 14, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for y in range(3, 12):
		img.set_pixel(6, y, color)
		img.set_pixel(7, y, color)
	for i in range(4):
		img.set_pixel(6 - i, 3 + i, color)
		img.set_pixel(7 + i, 3 + i, color)
	return ImageTexture.create_from_image(img)


func _refresh_version_button() -> void:
	if _version_btn == null or not is_instance_valid(_version_btn):
		return
	var cur := _read_version()
	var notice: Dictionary = update_notice()
	var latest := str(notice.get("latest", ""))
	var auto_on := true
	var snooze_days := 0
	if _prefs != null and _prefs.has_method("get_pref"):
		auto_on = _prefs.get_pref(HFUpdateCheckType.ENABLED, true) == true
		snooze_days = HFUpdateCheckType.snooze_remaining_days(
			_prefs, Time.get_unix_time_from_system()
		)
	var accent := HFEditorTheme.get_editor_color(_base_control, self, "accent_color", Color(0.28, 0.54, 0.92))
	_version_btn.remove_theme_stylebox_override("normal")
	_version_btn.remove_theme_stylebox_override("hover")
	_version_btn.remove_theme_stylebox_override("pressed")
	if latest != "":
		_version_btn.flat = false
		_version_btn.text = "v%s" % latest
		_version_btn.icon = _make_update_arrow_icon(accent)
		_version_btn.add_theme_constant_override("icon_max_width", 14)
		_version_btn.add_theme_constant_override("h_separation", 4)
		_version_btn.tooltip_text = (
			"HammerForge Next v%s is available (current: %s).\nClick to download, skip, snooze, or disable update checks."
			% [latest, cur]
		)
		_version_btn.remove_theme_color_override("font_color")
		_version_btn.remove_theme_color_override("font_hover_color")
		_version_btn.add_theme_color_override("icon_normal_color", accent)
		_version_btn.add_theme_color_override("icon_hover_color", accent)
		_version_btn.add_theme_color_override("icon_pressed_color", accent)
	else:
		_version_btn.flat = true
		_version_btn.text = cur
		_version_btn.icon = null
		var tip := "HammerForge Next %s (forked from HammerForge 0.4.1-dev)" % cur
		if not auto_on:
			tip += "\n(Auto-check off)"
		elif snooze_days > 0:
			tip += "\n(Snoozed: %dd left)" % snooze_days
		tip += "\nClick to check for updates or configure reminders."
		_version_btn.tooltip_text = tip
		var muted := HFThemeUtils.muted_text(_base_control)
		_version_btn.add_theme_color_override("font_color", muted)
		_version_btn.remove_theme_color_override("font_hover_color")
		_version_btn.remove_theme_color_override("icon_normal_color")
		_version_btn.remove_theme_color_override("icon_hover_color")
		_version_btn.remove_theme_color_override("icon_pressed_color")


func _rebuild_version_menu() -> void:
	if _version_btn == null or not is_instance_valid(_version_btn):
		return
	var popup := _version_btn.get_popup()
	if popup == null:
		return
	popup.clear()
	var notice: Dictionary = update_notice()
	var latest := str(notice.get("latest", ""))
	if latest != "":
		popup.add_item("%s (v%s)" % [HFTranslationType.t("Download & Install Update"), latest], 0)
		popup.add_item("%s (v%s)" % [HFTranslationType.t("Download / Release Notes"), latest], 1)
		popup.add_item("%s (v%s)" % [HFTranslationType.t("Skip This Version"), latest], 2)
		popup.add_separator()
	popup.add_item(HFTranslationType.t("Check for Updates Now"), 10)
	popup.add_item(HFTranslationType.t("Open GitHub Releases"), 11)
	popup.add_separator()
	var snooze_days := 0
	var auto_on := true
	if _prefs != null and _prefs.has_method("get_pref"):
		auto_on = _prefs.get_pref(HFUpdateCheckType.ENABLED, true) == true
		snooze_days = HFUpdateCheckType.snooze_remaining_days(
			_prefs, Time.get_unix_time_from_system()
		)
	if snooze_days > 0:
		popup.add_item(HFTranslationType.t("Resume Reminders (snoozed)"), 22)
	else:
		popup.add_item(HFTranslationType.t("Snooze 7 Days"), 20)
		popup.add_item(HFTranslationType.t("Snooze 30 Days"), 21)
	popup.add_check_item(HFTranslationType.t("Auto-check Updates"), 30)
	var idx := popup.get_item_index(30)
	if idx >= 0:
		popup.set_item_checked(idx, auto_on)


func _on_version_menu_id_pressed(id: int) -> void:
	match id:
		0:
			action_requested.emit("update_install")
		1:
			action_requested.emit("update_notes")
		2:
			action_requested.emit("update_skip")
		10:
			action_requested.emit("update_check_now")
		11:
			action_requested.emit("update_open_releases")
		20:
			action_requested.emit("update_snooze_7d")
		21:
			action_requested.emit("update_snooze_30d")
		22:
			action_requested.emit("update_unsnooze")
		30:
			action_requested.emit("update_toggle_auto")


func update_notice() -> Dictionary:
	return _cached.get("update_notice", {})


## The End Editor row, for trying the crash report by hand.
func record_crash_test(enabled: bool) -> void:
	_cached["crash_test"] = enabled
	refresh(false)


## The board's headline without drawing anything, for the viewport strip. Kept
## here rather than in the strip so both read the same evaluation.
func compute_summary() -> Dictionary:
	var root = _dock.get("level_root") if _dock != null and is_instance_valid(_dock) else null
	if root != null and not is_instance_valid(root):
		root = null
	var ctx := HFStatusBoardType.collect_context(root, _log, _cached, false)
	return HFStatusBoardType.summarise(HFStatusBoardType.evaluate(ctx))


func show_tab(tab: int) -> void:
	if _tabs and tab >= 0 and tab < _tabs.get_tab_count():
		_tabs.current_tab = tab


# ---------------------------------------------------------------------------
# Refresh
# ---------------------------------------------------------------------------


func refresh(deep: bool = false) -> void:
	# TabContainer emits tab_changed as its first page is added, which lands here
	# before the rest of the tab bodies exist.
	if _status_list == null or _summary_lamp == null:
		return
	var root = _dock.get("level_root") if _dock != null and is_instance_valid(_dock) else null
	if root != null and not is_instance_valid(root):
		root = null
	var ctx := HFStatusBoardType.collect_context(root, _log, _cached, deep)
	if deep:
		_last_deep_context = ctx
	else:
		# Carry the last deep reading forward so the slow numbers do not blink
		# back to zero between deep passes.
		for key in ["vertex_estimate", "recommended_chunk_size"]:
			if _last_deep_context.has(key):
				ctx[key] = _last_deep_context[key]
	var checks := HFStatusBoardType.evaluate(ctx)
	# The header summary is what the reader sees with the panel collapsed to a
	# strip, so it always updates. The two tab bodies are only redrawn when
	# their tab is the one on screen; a tab change refreshes on the way in.
	_render_summary(HFStatusBoardType.summarise(checks), ctx, deep)
	var tab := _tabs.current_tab if _tabs else Tab.STATUS
	if tab == Tab.STATUS or _rows.is_empty():
		_render_checks(checks)
	if _controls and tab == Tab.CONTROLS:
		_controls.refresh()
	if tab == Tab.ENTITIES:
		refresh_census()
	if tab == Tab.NOTES:
		refresh_notes()
	refresh_dev_tab(false)
	_sync_optional_tabs()


func _sync_optional_tabs() -> void:
	if _tabs == null or not is_instance_valid(_tabs):
		return
	# Hide Notes only once a dock is attached and no level notes exist, so
	# standalone tests checking tab restoration without a dock stay unaffected.
	if _notes_tree and _notes_tree.get_parent() and _notes_tree.get_parent().get_parent():
		var notes_page := _notes_tree.get_parent().get_parent() as Control
		var notes_idx := _tabs.get_tab_idx_from_control(notes_page)
		if notes_idx >= 0:
			var hide_notes := _dock != null and _notes_shown.is_empty() and _tabs.current_tab != notes_idx
			_tabs.set_tab_hidden(notes_idx, hide_notes)
	if _compare_tree and _compare_tree.get_parent() and _compare_tree.get_parent().get_parent():
		var cmp_page := _compare_tree.get_parent().get_parent() as Control
		var cmp_idx := _tabs.get_tab_idx_from_control(cmp_page)
		if cmp_idx >= 0:
			var hide_cmp := compare_rows().is_empty() and _tabs.current_tab != cmp_idx
			_tabs.set_tab_hidden(cmp_idx, hide_cmp)
	apply_shortcuts_tab_visibility()


func _render_checks(checks: Array) -> void:
	var seen := {}
	var vis_idx := 0
	for check in checks:
		var id := str(check["id"])
		seen[id] = true
		var row: HFStatusRow = _rows.get(id)
		if row == null:
			row = HFStatusRowType.new()
			row.action_requested.connect(_on_row_action)
			_status_list.add_child(row)
			_rows[id] = row
			_row_order.append(id)
		row.apply_check(check, _base_control)
		row.visible = not _hide_when_fine or _needs_attention(check)
		if row.visible:
			row.set_row_stripe((vis_idx % 2) == 1)
			vis_idx += 1
		if id == "log":
			_log_severity = int(check.get("severity", HFStatusBoardType.Severity.OK))
	# A check that stops being produced should not leave its row behind.
	for id in _row_order.duplicate():
		if not seen.has(id):
			var stale: HFStatusRow = _rows[id]
			_status_list.remove_child(stale)
			stale.queue_free()
			_rows.erase(id)
			_row_order.erase(id)


func _render_summary(summary: Dictionary, ctx: Dictionary, deep: bool) -> void:
	var severity := int(summary["severity"])
	_summary_lamp.theme_source = _base_control
	_summary_lamp.severity = severity
	var measured := int(summary.get("measured", 0))
	var prob := int(summary.get("problem", 0))
	var warn := int(summary.get("warn", 0))
	if measured == 0:
		_summary_label.text = HFTranslationType.t("Nothing to check yet")
	elif prob > 0 and warn > 0:
		_summary_label.text = HFTranslationType.t("{problem} problem(s), {warn} to review").format(
			{"problem": prob, "warn": warn}
		)
	elif prob > 0:
		_summary_label.text = HFTranslationType.tn("{count} problem", "{count} problems", prob).format(
			{"count": prob}
		)
	elif warn > 0:
		_summary_label.text = HFTranslationType.t("{count} to review").format({"count": warn})
	else:
		_summary_label.text = HFTranslationType.t("All clear")
	_summary_label.add_theme_color_override(
		"font_color", HFStatusLampType.color_for(severity, _base_control)
	)

	var scope := "No LevelRoot in the open scene"
	var scope_compact := scope
	if bool(ctx.get("has_root", false)):
		var bits := PackedStringArray()
		var compact_bits := PackedStringArray()
		var rname := str(ctx.get("root_name", "LevelRoot"))
		var b_cnt := int(ctx.get("brush_count", 0))
		var e_cnt := int(ctx.get("entity_count", 0))
		bits.append(rname)
		bits.append("%d brushes" % b_cnt)
		bits.append("%d entities" % e_cnt)
		compact_bits.append(rname)
		compact_bits.append("%dB" % b_cnt)
		compact_bits.append("%dE" % e_cnt)
		var vertices := int(ctx.get("vertex_estimate", 0))
		if vertices > 0:
			bits.append("~%d verts" % vertices)
			compact_bits.append("~%dv" % vertices)
		scope = " · ".join(bits)
		scope_compact = " · ".join(compact_bits)
	_scope_label.text = scope_compact
	_scope_label.tooltip_text = scope
	_scope_label.add_theme_color_override("font_color", HFThemeUtils.muted_text(_base_control))

	if deep:
		_checked_label.text = HFTranslationType.t("Checked {time}").format(
			{"time": Time.get_time_string_from_system()}
		)
		_checked_label.add_theme_color_override(
			"font_color", HFThemeUtils.muted_text(_base_control)
		)


func _apply_theme() -> void:
	HFUIFactoryType.apply_slim_inspector_button_theme(self, _base_control)
	if _recheck_btn and is_instance_valid(_recheck_btn):
		var ic := HFEditorTheme.find_editor_icon(_base_control, self, ["Reload"])
		if ic:
			_recheck_btn.icon = ic
	_refresh_version_button()
	if _summary_lamp:
		_summary_lamp.theme_source = _base_control
	for id in _rows.keys():
		_rows[id].refresh_theme(_base_control)
	if _tabs and is_instance_valid(_tabs):
		_tabs.add_theme_stylebox_override(
			"panel", HFEditorTheme.make_l2_inner_card_stylebox(_base_control, self, 4, 4, 4)
		)
	if _controls:
		_controls.set_theme_source(_base_control)
	if _shortcuts_view:
		_shortcuts_view.set_theme_source(_base_control)
	if _log_view:
		_log_view.set_theme_source(_base_control)
	if not _dev_tab.is_empty():
		HFDevTabBuilderType.apply_theme(_dev_tab, _base_control)


# ---------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------


func _on_visibility_changed() -> void:
	if not _poll:
		return
	# A collapsed bottom panel is hidden, and polling a panel nobody is looking
	# at is pure cost. Coming back into view is also the right moment to pay for
	# a deep pass, since anything could have changed while it was away.
	if is_visible_in_tree():
		_poll.start()
		refresh(true)
	else:
		_poll.stop()


func _on_poll() -> void:
	_tick += 1
	refresh(_tick % DEEP_POLL_TICKS == 0)


func _sync_attention_toggle_visibility() -> void:
	if _attention_only and is_instance_valid(_attention_only) and _tabs:
		_attention_only.visible = (_tabs.get_current_tab_control() == _status_page)


func _on_tab_changed(_tab: int) -> void:
	_sync_attention_toggle_visibility()
	# Keep the tab across a rebuild. Adding the first page fires this too, before
	# the prefs are handed over, which the guard covers.
	if not _restoring_tab and _prefs and _tabs:
		var opened := _tabs.get_current_tab_control()
		if opened:
			_prefs.set_pref("console_tab", str(opened.name))
			_prefs.save()
	# Whichever body just came forward has been going unrefreshed while it was
	# hidden, so it is redrawn on arrival — and a deep pass is affordable here
	# because a tab change is a deliberate act, not a timer.
	refresh(true)


func _on_attention_only_toggled(pressed: bool) -> void:
	_hide_when_fine = pressed
	refresh(false)


static func _needs_attention(check: Dictionary) -> bool:
	var severity := int(check.get("severity", HFStatusBoardType.Severity.UNKNOWN))
	return (
		severity == HFStatusBoardType.Severity.WARN
		or severity == HFStatusBoardType.Severity.PROBLEM
	)


func _on_recheck_pressed() -> void:
	action_requested.emit("validate")


func _on_row_action(action_id: String) -> void:
	if action_id == "show_notes":
		show_tab(Tab.NOTES)
		refresh_notes()
		return
	if action_id == "open_log":
		show_tab(Tab.LOG)
		if _log_view:
			# The row said "2 errors". Landing on a full buffer and asking the
			# reader to find them again would waste the click.
			if _log_severity == HFStatusBoardType.Severity.PROBLEM:
				_log_view.isolate_level(HFConsoleLogType.Level.ERROR)
			elif _log_severity == HFStatusBoardType.Severity.WARN:
				_log_view.isolate_level(HFConsoleLogType.Level.WARN)
			_log_view.focus_search()
		return
	action_requested.emit(action_id)


func _on_setting_changed(label: String, value: Variant) -> void:
	if _log:
		_log.info("%s set to %s" % [label, _describe(value)], "settings")
	apply_shortcuts_tab_visibility()
	if _dock != null and is_instance_valid(_dock):
		var mb = _dock.get("material_browser")
		if mb != null and is_instance_valid(mb) and mb.has_method("set_show_prototypes") and _prefs:
			mb.call("set_show_prototypes", bool(_prefs.get_pref("show_prototype_materials", false)))
	if label == "Viewport shortcuts" and _shortcuts_view and is_instance_valid(_shortcuts_view):
		_shortcuts_view.reload_keymap()
	pref_changed.emit(label, value)
	refresh(false)


static func _describe(value: Variant) -> String:
	if value is bool:
		return "on" if value else "off"
	if value is float and is_equal_approx(value, roundf(value)):
		return str(int(value))
	return str(value)


static func _read_version() -> String:
	var tag := HFVersionType.display_tag()
	return tag if tag != "" else "v?"
