@tool
class_name HFConsoleControls
extends VBoxContainer
## The Console's Controls tab: every HammerForge switch on one screen, grouped
## by what it affects and captioned with what it actually does.
##
## The dock owns these settings already, scattered across a collapsed Settings
## section and an Advanced Bake section. This does not become a second owner of
## them. Where the dock has a control for a setting, the console writes *through
## that control*, so the dock's existing handler runs and both surfaces agree.
## Only settings the dock never exposed are written to LevelRoot directly.

signal setting_changed(label: String, value: Variant)

const HFUIFactoryType = preload("hf_ui_factory.gd")
const HFEditorTheme = preload("hf_editor_theme.gd")

## Toggles, grouped the way a level designer thinks about them rather than the
## way LevelRoot stores them.
##
##   key    LevelRoot property, authoritative when present
##   dock   the dock's own control for this setting; writing through it keeps
##          the dock's handler in charge of side effects
##   pref   HFUserPrefs key, for settings that outlive a level
const GROUPS := [
	{
		"title": "Viewport & Grid",
		"blurb": "Grid, baked mesh lock, draft/baked view and viewport wiring.",
		"rows":
		[
			{
				"key": "grid_visible",
				"dock": "show_grid",
				"label": "Show grid",
				"help": "A local dot grid around the cursor in Draw mode and while dragging in Edit modes (auto-hidden in Object mode)."
			},
			{
				"pref": "dot_grid_always_on",
				"label": "Dot grid always follows cursor",
				"help": "In Draw and Edit modes, keep the local dot grid lit around the cursor. Turn off to show it only while dragging. Always hidden in Object mode."
			},
			{
				"key": "grid_follow_brush",
				"dock": "follow_grid",
				"label": "Grid follows cursor",
				"help":
				"Slides the grid under the cursor along its current plane without changing its height."
			},
			{
				"pref": "lock_baked_geometry",
				"dock": "lock_baked_check",
				"label": "Lock baked geometry",
				"help": "Prevents accidentally grabbing or moving BakedGeometry in the 3D viewport."
			},
			{
				"pref": "live_sync_bake",
				"dock": "live_sync_bake_check",
				"label": "Baked lightmap view (auto-sync)",
				"help": "Off = 0ms live DraftBrush editing. On = display and auto-sync BakedGeometry."
			},
			{
				"kind": "option",
				"pref": "xray_style",
				"choices": ["Smooth (Dual-Pass)", "Anti-Flip (Alpha Hash)"],
				"label": "X-Ray rendering mode",
				"help": "Smooth: clean dual-pass back+front blend. Anti-Flip: pixel-accurate Alpha Hash (zero overlap popping, subtle dither)."
			},
			{
				"kind": "number",
				"pref": "xray_opacity",
				"min": 0.15,
				"max": 0.85,
				"step": 0.05,
				"label": "X-Ray opacity",
				"help": "Surface opacity when Viewport X-Ray (Alt+Z) is enabled."
			},
			{
				"pref": "new_brush_default_nodraw",
				"label": "New brushes default to NoDraw",
				"help": "Newly created solid brushes start with all 6 faces Hidden (NoDraw) so only painted faces bake."
			},
			{
				"pref": "new_brush_fallback_grid",
				"label": "Fallback grey grid on new brushes",
				"help": "When no Active Material is selected, newly created solid brushes automatically use the built-in grey checker prototype material instead of untextured white."
			},
			{
				"pref": "show_selection_size",
				"dock": "show_selection_size",
				"label": "Show selection size",
				"help":
				"Labels the width, depth and height of the selection's bounds in the viewport, and follows every move and resize."
			},
			{
				"pref": "show_dimensions",
				"label": "Show dimensions",
				"help":
				"Draws the dimensions kept in the level, with their lengths: amber with an end come loose, red when a check fails."
			},
			{
				"dock": "_show_io_lines",
				"label": "I/O connection lines",
				"help": "Draws the wiring between entities that trigger each other."
			},
			{
				"kind": "option",
				"dock": "io_wire_mode_opt",
				"label": "Wires",
				"help": "All wires, chain from selection, or selection only."
			},
			{
				"key": "show_subtract_preview",
				"label": "Cut preview",
				"help": "Shows what a cut brush will remove before you commit the cut."
			},
		]
	},
	{
		"title": "Snapping & UV",
		"blurb": "Snap guides, texture lock and arrow-key nudging.",
		"rows":
		[
			{
				"pref": "snap_labels",
				"label": "Name the snap",
				"help":
				"A word beside the snap marker says what the point is on: Vertex, Midpoint, Centre, Perpendicular or Grid. The marker's shape says it too."
			},
			{
				"pref": "smart_guides",
				"label": "Smart Guides",
				"help": "Transient alignment guides in Draw and Edit modes for nearby vertices, midpoints, centres, and sloped edge extensions, perpendiculars and parallels."
			},
			{
				"pref": "snap_tracking",
				"label": "Guides from points (legacy)",
				"help": "Legacy CAD hover-pinning: rest the pointer 0.5s on a point to pin persistent world-axis guides (off by default)."
			},
			{
				"pref": "snap_tracking_shift",
				"label": "Shift takes a guide point",
				"help":
				"Shift over a snap point starts or ends guides from it, in place of resting the pointer there."
			},
			{
				"key": "texture_lock",
				"dock": "texture_lock_check",
				"label": "Texture lock",
				"help":
				"Keeps face textures pinned to world space when a brush moves, so alignment survives a nudge."
			},
			{
				"pref": "nudge_follows_view",
				"label": "Arrows follow the view",
				"help":
				"The arrow keys move the selection along the world axis nearest their direction on screen. Off, Up is always -Z and Right +X."
			},
			{
				"pref": "vertex_drag_ground_plane",
				"label": "TrenchBroom-style vertex drag (XZ / Shift=Y)",
				"help":
				"Free-dragging vertices or edges slides on the horizontal XZ plane by default; hold Shift while dragging to move vertically along Y. Explicit X/Y/Z axis locks always override this."
			},
			{
				"pref": "height_drag_legacy_pixel_mode",
				"label": "Classic pixel-based height drag",
				"help": "Use vertical mouse pixel movement (32 px/m) instead of 3D ray height projection during Draw Step 2."
			},
			{
				"kind": "number",
				"pref": "grid_snap_slider_step",
				"min": 0.01,
				"max": 1.0,
				"step": 0.01,
				"label": "Grid snap slider step",
				"help": "Increment step (in metres) for the grid snap popover slider and +/- buttons (default 0.05)."
			},
			{
				"kind": "text",
				"pref": "grid_snap_presets",
				"label": "Grid snap presets",
				"help": "Comma-separated quick snap sizes (metres) used by popover buttons and mouse-wheel cycling on the # snap button."
			},
		]
	},
	{
		"title": "Shortcuts & Interface",
		"blurb": "Hotkeys, language, motion and HUD feedback.",
		"rows":
		[
			{
				"pref": "enable_viewport_shortcuts",
				"label": "Viewport shortcuts",
				"help": "Enable HammerForge Next 3D viewport hotkeys (17-key non-conflicting preset enabled by default)."
			},
			{
				"pref": "show_shortcuts_tab",
				"label": "Show Shortcuts tab in Console",
				"help": "Shows a searchable shortcut reference tab in the bottom Console."
			},
			{
				"pref": "show_prototype_materials",
				"label": "Show built-in prototype materials",
				"help": "Includes HammerForge's 150 built-in prototype textures and pattern/color filters in the Material browser."
			},
			{
				"kind": "option",
				"dock": "ui_language",
				"label": "Language",
				"help": "Follow editor language, English, or Simplified Chinese."
			},
			{
				"kind": "option",
				"dock": "ui_motion",
				"label": "Motion",
				"help": "Whether toasts, the HUD and the context toolbar slide and fade."
			},
			{
				"pref": "translate_status",
				"dock": "translate_status",
				"label": "Translate the Status board",
				"help": "Switch the Console Status tab to the selected UI language."
			},
			{
				"pref": "show_hud",
				"dock": "show_hud",
				"label": "Shortcut HUD",
				"help": "The key reminders overlaid on the 3D viewport."
			},
			{
				"kind": "scale_slider",
				"pref": "viewport_hud_scale",
				"min": 0.75,
				"max": 1.5,
				"step": 0.05,
				"label": "3D Viewport HUD Scale",
				"help": "Scale floating 3D viewport HUD bars (75%–150%). Respects Godot's editor scale automatically; click Auto to reset to 100%."
			},
			{
				"pref": "viewport_hud_auto_scale",
				"label": "Auto-fit HUD to 3D viewport size",
				"help": "Subtly adjusts floating HUD size when the 3D viewport shrinks or expands (e.g. split viewports) without changing your saved scale slider."
			},
			{
				"pref": "size_at_cursor",
				"dock": "size_at_cursor",
				"label": "Size at cursor",
				"help":
				"The brush's size beside the cursor while you draw, and the depth while you extrude. A typed number shows in brackets."
			},
			{
				"pref": "draw_hover_preview",
				"dock": "draw_hover_preview",
				"label": "Draw hover preview",
				"help":
				"Before you click, tints the face a draw would start on and marks the snapped start point, with the two grid lines through it."
			},
			{
				"pref": "duplicate_keeps_prefab_link",
				"label": "Duplicate keeps prefab link",
				"help":
				"Ctrl+D of a whole linked prefab copy places another linked copy, with what the copy keeps, instead of ordinary geometry."
			},
		]
	},
	{
		"title": "Autosave & Debug",
		"blurb": "What survives a crash, and what tells you why one happened.",
		"rows":
		[
			{
				"key": "hflevel_autosave_enabled",
				"dock": "autosave_enabled",
				"label": "Autosave",
				"help": "Writes a .hflevel snapshot on a timer, separate from Godot's scene saving."
			},
			{
				"key": "hflevel_compress",
				"label": "Compress saves",
				"help": "Smaller .hflevel files. Turn off to read or diff a save as plain text."
			},
			{
				"key": "auto_spawn_player",
				"label": "Auto-spawn player",
				"help":
				"Adds a debug player when this level's own scene is run on its own. Test Level builds its own player and does not read this. Never applies to a release build."
			},
			{
				"key": "validate_warns_open_todos",
				"label": "Validate warns about open To Do notes",
				"help":
				"Validate lists each To Do note not marked Done. Kept in the level, so everyone's check of it agrees."
			},
			{
				"pref": "check_for_updates",
				"label": "Check for updates on startup",
				"help": "Check LunaticReisen/HammerForge-Next GitHub Releases once a day when online."
			},
			{
				"key": "debug_logging",
				"dock": "debug_logs",
				"label": "Debug logging",
				"help":
				"Adds per-operation detail to the Log tab. Noisy by design — turn it on when reproducing a fault."
			},
			{
				"kind": "action",
				"dock": "autosave_path_btn",
				"label": "Set Autosave Path",
				"help": "Choose the folder where .hflevel autosaves are written."
			},
		]
	},
]

## Numeric settings that belong beside the switches they qualify.
const NUMBERS := [
	{
		"key": "hflevel_autosave_minutes",
		"dock": "autosave_minutes",
		"group": "Autosave & Debug",
		"label": "Autosave every (min)",
		"help": "How long an editor crash can cost you.",
		"min": 1.0,
		"max": 60.0,
		"step": 1.0,
	},
	{
		"key": "hflevel_autosave_keep",
		"dock": "autosave_keep",
		"group": "Autosave & Debug",
		"label": "Backups kept",
		"help": "How far back you can roll an autosave.",
		"min": 1.0,
		"max": 50.0,
		"step": 1.0,
	},
]

var _dock = null
var _prefs = null
var _base_control: Control = null

var _search: LineEdit = null
var _descriptions: CheckButton = null
var _scroll: ScrollContainer = null
var _columns: GridContainer = null
var _status: Label = null
var _rows: Array = []  # {spec, control, container, haystack, kind}
var _group_boxes: Array = []  # {title, node, rows}
var _syncing := false


func _init() -> void:
	add_theme_constant_override("separation", 6)
	_build()


func _build() -> void:
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 8)
	add_child(header)

	var hint := Label.new()
	hint.text = "Every HammerForge Next switch, grouped by what it affects."
	hint.add_theme_font_size_override("font_size", 11)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(hint)
	_status = hint

	# 27 switches is more than a bottom panel can show at once. Descriptions off
	# turns three visible rows into eight; the text stays available as tooltips,
	# so nothing is lost, only folded away.
	_descriptions = CheckButton.new()
	_descriptions.text = "Descriptions"
	_descriptions.button_pressed = false
	_descriptions.focus_mode = Control.FOCUS_NONE
	_descriptions.tooltip_text = (
		"Show what each switch does under its name. Turn off to fit more on"
		+ "\nscreen — the same text stays on the tooltips."
	)
	_descriptions.toggled.connect(_on_descriptions_toggled)
	header.add_child(_descriptions)

	_search = LineEdit.new()
	_search.placeholder_text = "Find a setting..."
	_search.clear_button_enabled = true
	_search.custom_minimum_size.x = 180
	_search.size_flags_horizontal = Control.SIZE_SHRINK_END
	if Engine.is_editor_hint():
		_search.right_icon = HFEditorTheme.find_editor_icon(
			EditorInterface.get_base_control(), self, ["Search"]
		)
	_search.tooltip_text = 'Filters by name and by description, so "navmesh" and "pathfinding" both find the same switch.'
	_search.text_changed.connect(_on_search_changed)
	header.add_child(_search)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_scroll = scroll
	_scroll.resized.connect(_update_column_count)

	# A bottom panel is wide and short, so the groups flow into responsive
	# columns that expand to fill the available width without clipping labels.
	_columns = GridContainer.new()
	_columns.columns = 2
	_columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_columns.add_theme_constant_override("h_separation", 12)
	_columns.add_theme_constant_override("v_separation", 12)
	scroll.add_child(_columns)

	for group in GROUPS:
		_build_group(group)
	_on_descriptions_toggled(false)
	call_deferred("_update_column_count")


func _update_column_count() -> void:
	if _scroll == null or _columns == null:
		return
	var ed := HFEditorTheme.get_editor_scale()
	var min_col_w := roundi(320.0 * ed)
	var avail := _scroll.size.x
	var cols := 2 if avail <= 10.0 else clampi(int(floor((avail + 12.0) / float(min_col_w + 12))), 1, 4)
	if _columns.columns != cols:
		_columns.columns = cols


func _build_group(group: Dictionary) -> void:
	var box := PanelContainer.new()
	var ed := HFEditorTheme.get_editor_scale()
	box.custom_minimum_size.x = roundi(300.0 * ed)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	box.clip_contents = true
	_columns.add_child(box)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_%s" % side, 8)
	box.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 2)
	margin.add_child(column)

	var title := Label.new()
	title.text = str(group["title"])
	title.add_theme_font_size_override("font_size", 13)
	column.add_child(title)

	var blurb := Label.new()
	blurb.text = str(group["blurb"])
	blurb.add_theme_font_size_override("font_size", 10)
	blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(blurb)

	var separator := HSeparator.new()
	column.add_child(separator)

	var group_rows: Array = []
	for spec in group["rows"]:
		var rkind := str(spec.get("kind", "toggle"))
		if rkind == "option":
			group_rows.append(_build_option(column, spec))
		elif rkind == "action":
			group_rows.append(_build_action(column, spec))
		elif rkind == "number":
			group_rows.append(_build_number(column, spec))
		elif rkind == "scale_slider":
			group_rows.append(_build_scale_slider(column, spec))
		elif rkind == "text":
			group_rows.append(_build_text(column, spec))
		else:
			group_rows.append(_build_toggle(column, spec))
	for spec in NUMBERS:
		if str(spec["group"]) == str(group["title"]):
			group_rows.append(_build_number(column, spec))

	_group_boxes.append({"node": box, "rows": group_rows, "blurb": blurb, "title": title})


func _build_option(parent: VBoxContainer, spec: Dictionary) -> Dictionary:
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 0)
	parent.add_child(holder)

	var row := HBoxContainer.new()
	holder.add_child(row)

	var label := Label.new()
	label.text = str(spec["label"])
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(label)

	var opt := HFUIFactoryType.fit_option(OptionButton.new())
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.custom_minimum_size.x = 96
	opt.clip_text = true
	opt.tooltip_text = str(spec["help"])
	var choices_raw: Variant = spec.get("choices", [])
	if choices_raw is Array and not (choices_raw as Array).is_empty():
		for i in range((choices_raw as Array).size()):
			opt.add_item(str((choices_raw as Array)[i]), i)
	opt.item_selected.connect(func(idx: int):
		if _syncing:
			return
		var src = _dock_control(spec) as OptionButton
		if src != null:
			src.select(idx)
			src.item_selected.emit(idx)
			return
		var pref_key := str(spec.get("pref", ""))
		if pref_key != "" and _prefs != null:
			_prefs.set_pref(pref_key, idx)
			_prefs.save()
			setting_changed.emit(str(spec["label"]), idx)
	)
	row.add_child(opt)

	var caption := Label.new()
	caption.text = str(spec["help"])
	caption.add_theme_font_size_override("font_size", 10)
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	holder.add_child(caption)

	var entry := {
		"spec": spec,
		"control": opt,
		"container": holder,
		"caption": caption,
		"kind": "option",
		"haystack": ("%s %s" % [spec["label"], spec["help"]]).to_lower(),
	}
	_rows.append(entry)
	return entry


func _build_action(parent: VBoxContainer, spec: Dictionary) -> Dictionary:
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 0)
	parent.add_child(holder)

	var btn := Button.new()
	btn.text = str(spec["label"])
	btn.focus_mode = Control.FOCUS_NONE
	btn.tooltip_text = str(spec["help"])
	btn.pressed.connect(func():
		var src = _dock_control(spec) as BaseButton
		if src != null:
			src.pressed.emit()
	)
	holder.add_child(btn)

	var caption := Label.new()
	caption.text = str(spec["help"])
	caption.add_theme_font_size_override("font_size", 10)
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	holder.add_child(caption)

	var entry := {
		"spec": spec,
		"control": btn,
		"container": holder,
		"caption": caption,
		"kind": "action",
		"haystack": ("%s %s" % [spec["label"], spec["help"]]).to_lower(),
	}
	_rows.append(entry)
	return entry


func _build_toggle(parent: VBoxContainer, spec: Dictionary) -> Dictionary:
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 0)
	parent.add_child(holder)

	var toggle := CheckButton.new()
	toggle.text = str(spec["label"])
	toggle.tooltip_text = str(spec["help"])
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.clip_text = false
	toggle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toggle.toggled.connect(_on_toggled.bind(spec))
	holder.add_child(toggle)

	var caption := Label.new()
	caption.text = str(spec["help"])
	caption.add_theme_font_size_override("font_size", 10)
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	holder.add_child(caption)

	var entry := {
		"spec": spec,
		"control": toggle,
		"container": holder,
		"caption": caption,
		"kind": "toggle",
		"haystack": ("%s %s" % [spec["label"], spec["help"]]).to_lower(),
	}
	_rows.append(entry)
	return entry


func _build_number(parent: VBoxContainer, spec: Dictionary) -> Dictionary:
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 0)
	parent.add_child(holder)

	var row := HBoxContainer.new()
	holder.add_child(row)

	var label := Label.new()
	label.text = str(spec["label"])
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(label)

	var spin := HFUIFactoryType.make_editor_spin(
		float(spec["min"]), float(spec["max"]), float(spec["step"]), float(spec["min"])
	)
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spin.custom_minimum_size.x = 80
	spin.tooltip_text = str(spec["help"])
	spin.value_changed.connect(_on_number_changed.bind(spec))
	row.add_child(spin)

	var caption := Label.new()
	caption.text = str(spec["help"])
	caption.add_theme_font_size_override("font_size", 10)
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	holder.add_child(caption)

	var entry := {
		"spec": spec,
		"control": spin,
		"container": holder,
		"caption": caption,
		"kind": "number",
		"haystack": ("%s %s" % [spec["label"], spec["help"]]).to_lower(),
	}
	_rows.append(entry)
	return entry


func _build_scale_slider(parent: VBoxContainer, spec: Dictionary) -> Dictionary:
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 2)
	parent.add_child(holder)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	holder.add_child(row)

	var label := Label.new()
	label.text = str(spec["label"])
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(label)

	var value_lbl := Label.new()
	value_lbl.custom_minimum_size.x = 38
	value_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_lbl.text = "100%"
	row.add_child(value_lbl)

	var reset_btn := Button.new()
	reset_btn.text = "Auto"
	reset_btn.tooltip_text = "Scale floating 3D viewport HUD bars (75%–150%). Respects Godot's editor scale automatically; click Auto to reset to 100%."
	reset_btn.focus_mode = Control.FOCUS_NONE
	row.add_child(reset_btn)

	var slider := HSlider.new()
	slider.min_value = float(spec["min"])
	slider.max_value = float(spec["max"])
	slider.step = float(spec["step"])
	slider.value = 1.0
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.tooltip_text = str(spec["help"])
	slider.value_changed.connect(func(v: float):
		value_lbl.text = "%d%%" % roundi(v * 100.0)
		_on_number_changed(v, spec)
	)
	holder.add_child(slider)

	reset_btn.pressed.connect(func():
		slider.value = 1.0
	)

	var caption := Label.new()
	caption.text = str(spec["help"])
	caption.add_theme_font_size_override("font_size", 10)
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	holder.add_child(caption)

	var entry := {
		"spec": spec,
		"control": slider,
		"value_label": value_lbl,
		"reset_btn": reset_btn,
		"container": holder,
		"caption": caption,
		"kind": "scale_slider",
		"haystack": ("%s %s" % [spec["label"], spec["help"]]).to_lower(),
	}
	_rows.append(entry)
	return entry


func _build_text(parent: VBoxContainer, spec: Dictionary) -> Dictionary:
	var holder := VBoxContainer.new()
	holder.add_theme_constant_override("separation", 0)
	parent.add_child(holder)

	var row := HBoxContainer.new()
	holder.add_child(row)

	var label := Label.new()
	label.text = str(spec["label"])
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.clip_text = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(label)

	var edit := LineEdit.new()
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.custom_minimum_size.x = 108
	edit.tooltip_text = str(spec["help"])
	edit.text_submitted.connect(func(txt: String): _on_text_committed(txt, edit, spec))
	edit.focus_exited.connect(func(): _on_text_committed(edit.text, edit, spec))
	row.add_child(edit)

	var caption := Label.new()
	caption.text = str(spec["help"])
	caption.add_theme_font_size_override("font_size", 10)
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	holder.add_child(caption)

	var entry := {
		"spec": spec,
		"control": edit,
		"container": holder,
		"caption": caption,
		"kind": "text",
		"haystack": ("%s %s" % [spec["label"], spec["help"]]).to_lower(),
	}
	_rows.append(entry)
	return entry


func _on_text_committed(txt: String, edit: LineEdit, spec: Dictionary) -> void:
	if _syncing:
		return
	var cleaned := txt.strip_edges()
	var pref_key := str(spec.get("pref", ""))
	if pref_key == "grid_snap_presets" and _prefs != null and _prefs.has_method("parse_grid_snap_presets"):
		var parsed: Array[float] = _prefs.parse_grid_snap_presets(cleaned)
		var parts: PackedStringArray = []
		for v in parsed:
			parts.append(String.num(v, 3))
		cleaned = ", ".join(parts)
		if edit and is_instance_valid(edit) and edit.text != cleaned:
			_syncing = true
			edit.text = cleaned
			_syncing = false
	_write(spec, cleaned)
	setting_changed.emit(str(spec["label"]), cleaned)


func set_dock(dock) -> void:
	_dock = dock
	refresh()


func set_prefs(prefs) -> void:
	_prefs = prefs
	refresh()


func set_theme_source(base_control: Control) -> void:
	_base_control = base_control
	_apply_caption_colors()


## Pull every control back into line with the level and the preferences.
## Cheap — property reads only, no tree walks — so the console can call it on
## its poll and the panel never shows a stale switch.
func refresh() -> void:
	_syncing = true
	var root = _level_root()
	var available := 0
	for entry in _rows:
		var spec: Dictionary = entry["spec"]
		var value = _read(spec, root)
		var control = entry["control"]
		# A setting with nowhere to live is disabled rather than shown at a
		# made-up default, so an empty scene reads as "not applicable" instead
		# of "everything is off".
		var usable := value != null
		if usable:
			available += 1
		# Never overwrite a control the reader is in the middle of using. A spin
		# box being typed into would otherwise be reset to the stored value on
		# the next beat, mid-keystroke.
		if _has_focus_within(control):
			continue
		if entry["kind"] == "option":
			var opt := control as OptionButton
			var src_opt := _dock_control(spec) as OptionButton
			if src_opt != null:
				opt.disabled = false
				if opt.item_count != src_opt.item_count:
					opt.clear()
					for idx in src_opt.item_count:
						opt.add_item(src_opt.get_item_text(idx), src_opt.get_item_id(idx))
				if src_opt.selected >= 0 and src_opt.selected < opt.item_count:
					opt.select(src_opt.selected)
				available += 1
			elif str(spec.get("pref", "")) != "" and _prefs != null and opt.item_count > 0:
				opt.disabled = false
				var pref_idx := clampi(int(_prefs.get_pref(str(spec["pref"]), 0)), 0, opt.item_count - 1)
				opt.select(pref_idx)
				available += 1
			else:
				opt.disabled = true
			continue
		if entry["kind"] == "action":
			var act_btn := control as Button
			var src_btn := _dock_control(spec) as BaseButton
			act_btn.disabled = src_btn == null
			if src_btn != null:
				available += 1
			continue
		if entry["kind"] == "toggle":
			control.disabled = not usable
			control.set_pressed_no_signal(bool(value) if usable else false)
		elif entry["kind"] == "scale_slider":
			var sl := control as HSlider
			if sl:
				sl.editable = usable
				var sv := float(value) if usable else 1.0
				sl.set_value_no_signal(sv)
				var vlbl: Label = entry.get("value_label") as Label
				if vlbl:
					vlbl.text = "%d%%" % roundi(sv * 100.0)
			var rbtn: Button = entry.get("reset_btn") as Button
			if rbtn:
				rbtn.disabled = not usable
		elif entry["kind"] == "text":
			var le := control as LineEdit
			if le:
				le.editable = usable
				le.text = str(value) if usable else ""
		else:
			if control is SpinBox:
				control.editable = usable
			else:
				control.set("read_only", not usable)
			control.set_value_no_signal(float(value) if usable else float(spec["min"]))
	_syncing = false
	_update_status(available)


## A SpinBox puts the focus on its inner LineEdit, not on itself.
static func _has_focus_within(control: Control) -> bool:
	if control == null or not is_instance_valid(control):
		return false
	if control.has_focus():
		return true
	if control is SpinBox:
		var line: LineEdit = (control as SpinBox).get_line_edit()
		return line != null and line.has_focus()
	return false


func _update_status(available: int) -> void:
	if not _status:
		return
	if available == 0:
		_status.text = "No LevelRoot in the scene — these switches turn on once a level is open."
	else:
		_status.text = "Every HammerForge Next switch, grouped by what it affects."
	_status.add_theme_color_override("font_color", HFThemeUtils.muted_text(_base_control))


func _apply_caption_colors() -> void:
	var muted := HFThemeUtils.muted_text(_base_control)
	if _search and is_instance_valid(_search):
		var search_ic := HFEditorTheme.find_editor_icon(_base_control, self, ["Search"])
		if search_ic:
			_search.right_icon = search_ic
	var card_sb := HFEditorTheme.resolve_stylebox(_base_control, "panel", "Tree")
	if card_sb == null:
		card_sb = HFEditorTheme.resolve_stylebox(_base_control, "panel", "ItemList")
	for entry in _rows:
		entry["caption"].add_theme_color_override("font_color", muted)
	for group in _group_boxes:
		group["blurb"].add_theme_color_override("font_color", muted)
		var card := group["node"] as PanelContainer
		if card and card_sb:
			card.add_theme_stylebox_override("panel", card_sb)
	_update_status(1 if _level_root() else 0)


func _on_descriptions_toggled(pressed: bool) -> void:
	for entry in _rows:
		entry["caption"].visible = pressed
	for group in _group_boxes:
		group["blurb"].visible = pressed


func _on_search_changed(text: String) -> void:
	var needle := text.strip_edges().to_lower()
	for entry in _rows:
		entry["container"].visible = needle == "" or str(entry["haystack"]).contains(needle)
	for group in _group_boxes:
		var any_visible := false
		for entry in group["rows"]:
			if entry["container"].visible:
				any_visible = true
				break
		group["node"].visible = any_visible


func _on_toggled(pressed: bool, spec: Dictionary) -> void:
	if _syncing:
		return
	_write(spec, pressed)
	setting_changed.emit(str(spec["label"]), pressed)


func _on_number_changed(value: float, spec: Dictionary) -> void:
	if _syncing:
		return
	_write(spec, value)
	setting_changed.emit(str(spec["label"]), value)


# ---------------------------------------------------------------------------
# Reading and writing
# ---------------------------------------------------------------------------


func _level_root():
	if _dock == null or not is_instance_valid(_dock):
		return null
	var root = _dock.get("level_root")
	return root if root != null and is_instance_valid(root) else null


## Null means "this setting has nowhere to live right now" — usually no level
## open — and the control is disabled rather than shown at a made-up default.
func _read(spec: Dictionary, root):
	var key := str(spec.get("key", ""))
	if key != "" and root != null:
		var value = root.get(key)
		if value != null:
			return value
	var pref_key := str(spec.get("pref", ""))
	if pref_key != "" and _prefs != null:
		return _prefs.get_pref(pref_key)
	var control = _dock_control(spec)
	if control != null:
		if control is BaseButton:
			return control.button_pressed
		if control is Range:
			return control.value
	return null


func _write(spec: Dictionary, value) -> void:
	# Writing through the dock's own control runs the dock's handler, which is
	# what applies the side effects (rebuilding the grid, toggling the HUD,
	# saving preferences). Bypassing it would leave the dock showing the old
	# value and the side effect unapplied.
	var control = _dock_control(spec)
	if control != null:
		if control is BaseButton:
			control.button_pressed = bool(value)
			return
		if control is Range:
			control.value = float(value)
			return
	var key := str(spec.get("key", ""))
	var root = _level_root()
	if key != "" and root != null:
		root.set(key, value)
		return
	var pref_key := str(spec.get("pref", ""))
	if pref_key != "" and _prefs != null:
		_prefs.set_pref(pref_key, value)
		_prefs.save()
		if pref_key == "new_brush_default_nodraw" and root != null:
			root.set("new_brush_default_nodraw", bool(value))
		if pref_key == "new_brush_fallback_grid" and root != null:
			root.set("new_brush_fallback_grid", bool(value))
		if pref_key == "height_drag_legacy_pixel_mode" and root != null:
			root.set("height_drag_legacy_pixel_mode", bool(value))


func _dock_control(spec: Dictionary):
	var dock_name := str(spec.get("dock", ""))
	if dock_name == "" or _dock == null or not is_instance_valid(_dock):
		return null
	var control = _dock.get(dock_name)
	if control == null or not is_instance_valid(control):
		return null
	return control
