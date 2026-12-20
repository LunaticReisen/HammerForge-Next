@tool
extends EditorPlugin

const DockType = preload("dock.gd")
# Preloaded under their global names so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const HFPluginBakePreview = preload("plugin_bake_preview.gd")
const HFPluginCommands = preload("plugin_commands.gd")
const HFPluginConsoleType = preload("plugin_console.gd")
const HFPluginCommandLineType = preload("plugin_command_line.gd")
const HFBuildLeftRailType = preload("ui/hf_build_left_rail.gd")
const HFViewportToastType = preload("ui/hf_viewport_toast.gd")
const HFPluginMcpType = preload("plugin_mcp.gd")
const HFPluginCompareType = preload("plugin_compare.gd")
const HFAccessibilityType = preload("hf_accessibility.gd")
const HFOverlayColorsType = preload("hf_overlay_colors.gd")
const HFPluginAdjustLastType = preload("plugin_adjust_last.gd")
const HFPluginDimensionsType = preload("plugin_dimensions.gd")
const HFPluginRunType = preload("plugin_run.gd")
const HFPluginCrashJournalType = preload("plugin_crash_journal.gd")
const HFPluginDropHandler = preload("plugin_drop_handler.gd")
const HFPluginEditActions = preload("plugin_edit_actions.gd")
const HFViewAxes = preload("hf_view_axes.gd")
const HFPluginInputRouter = preload("plugin_input_router.gd")
const HFPluginNumericInput = preload("plugin_numeric_input.gd")
const HFPluginVertexInput = preload("plugin_vertex_input.gd")
const HFPluginVertexOps = preload("plugin_vertex_ops.gd")
const HFPluginHud = preload("plugin_hud.gd")
const HFPluginViewportInput = preload("plugin_viewport_input.gd")
const HFPluginOverlays = preload("plugin_overlays.gd")
const HFPluginPaintInput = preload("plugin_paint_input.gd")
const HFPluginPointerTools = preload("plugin_pointer_tools.gd")
const HFPluginPrefabCommands = preload("plugin_prefab_commands.gd")
const HFPluginSelectionInput = preload("plugin_selection_input.gd")
const HFPluginSelectionCommands = preload("plugin_selection_commands.gd")
const HFPluginSelectionState = preload("plugin_selection_state.gd")
const HFPluginShortcuts = preload("plugin_shortcuts.gd")
const HFPluginSnapFeedback = preload("plugin_snap_feedback.gd")
const HFPluginGestureRecovery = preload("plugin_gesture_recovery.gd")
const HFPluginMaterialCommands = preload("plugin_material_commands.gd")
const HFPluginToolModes = preload("plugin_tool_modes.gd")
const HFPluginTransformTools = preload("plugin_transform_tools.gd")
const HFPluginUndoEvents = preload("plugin_undo_events.gd")
@warning_ignore_restore("shadowed_global_identifier")
const HFPathToolType = preload("hf_path_tool.gd")
const HFAutosaveSchedulerType = preload("systems/hf_autosave_scheduler.gd")
const HFPluginUpdateCheckType = preload("plugin_update_check.gd")
const HFClipToolType = preload("hf_clip_tool.gd")
const HFHullToolType = preload("hf_hull_tool.gd")
const HFShearToolType = preload("hf_shear_tool.gd")
const HFSelectionGestureType = preload("hf_selection_gesture.gd")
const HFSweepSelectType = preload("hf_sweep_select.gd")
const HFBrushChangeTrackerType = preload("hf_brush_change_tracker.gd")
const HFFaceSelectionOverlayType = preload("hf_face_selection_overlay.gd")
const HFPivotMarkerType = preload("hf_pivot_marker.gd")
const HFSelectionReadoutType = preload("hf_selection_readout.gd")
const HFTextureGizmoType = preload("hf_texture_gizmo.gd")
const HFPluginBrushStampType = preload("plugin_brush_stamp.gd")
const HFPluginSweepHandlesType = preload("plugin_sweep_handles.gd")
const HFBlendMaterialHelperType = preload("systems/hf_blend_material_helper.gd")
const HFBlendPaintToolType = preload("systems/hf_blend_paint_tool.gd")
var _blend_paint_tool: RefCounted = HFBlendPaintToolType.new()
var dock: DockType
## The Console bottom panel and the lamp that opens it from the 3D toolbar.
## Optional surface: if the editor refuses either, the rest of the plugin
## carries on without them.
var console_panel: Control = null
var console_strip: Control = null
var _build_sidebar: Control = null
var _build_left_rail: Control = null
var _viewport_toast: Control = null
## Repositions the viewport lamp against the Console's bottom-panel page: the
## page's visibility_changed misses a collapsed bottom row, so this slow poll
## keeps the lamp honest. Owned here so teardown can free it.
var console_sync_timer: Timer = null
## The MCP bridge: the dispatcher for the editor session, and the listener while
## the Test tab's Agent Bridge box is ticked. See plugin_mcp.gd.
var mcp_dispatcher: RefCounted = null
var mcp_listener: Node = null
## What this session did, on disk until a clean close (#1654).
var crash_journal: RefCounted = null
var hud: Control
var base_control: Control
var active_root: LevelRoot = null
var undo_redo_manager: Object = null
var brush_gizmo_plugin: EditorNode3DGizmoPlugin = null
var hf_selection: Array = []
## The scene the "no level here" hint was last shown for, so it shows once each.
var _no_level_hint_scene_id := 0
var _selection_gesture := HFSelectionGestureType.new()
## A drag with the sweep key held, from its press to its release (#1886). Read by
## the selection input and the Escape ladder.
@warning_ignore("unused_private_class_variable")
var _sweep_select := HFSweepSelectType.new()
var _brush_change_tracker := HFBrushChangeTrackerType.new()
var _brush_reconcile_queued := false
## The queued check looks at every brush rather than at those the steps since
## the last one can have touched (#1619).
var _brush_reconcile_full := false
## Marks the faces picked in Face Select on the level the plugin is editing.
var _face_selection_overlay := HFFaceSelectionOverlayType.new()
## The cross at that level's picked pivot, while its Pivot is Pick.
var _pivot_marker := HFPivotMarkerType.new()
## Measures the selection for its size labels and the dock's Selection Info.
var _selection_readout := HFSelectionReadoutType.new()
## Slides, stretches and turns the texture on the faces Face Select picked (#1420).
var _texture_gizmo := HFTextureGizmoType.new()
## Repeat's stamp of the brush the last Draw made (#1407).
var _brush_stamp := HFPluginBrushStampType.new()
## The Sweep dialog's pivot and end handles while it is open on an Arc (#1885).
## Read by name, from the viewport router and the Escape ladder.
@warning_ignore("unused_private_class_variable")
var _sweep_handles := HFPluginSweepHandlesType.new()
## The Control Godot draws the 3D viewport overlay through, captured the first
## time _forward_3d_force_draw_over_viewport runs. Viewport overlays are
## parented here rather than into the toolbar row, which is a layout container
## that reserved each of them a slot the width of its whole panel.
var _viewport_overlay_host: Control = null
# The plugin_*.gd modules use many of the private fields below, which Godot's
# unused check cannot see. CI's tools/check_dead_declarations.py checks them
# across files instead.
@warning_ignore_start("unused_private_class_variable")
var _marquee_overlay_origin := Vector2.ZERO
var _marquee_overlay_current := Vector2.ZERO
var _marquee_overlay_active := false
var _native_selection_active := false
var _native_selection_before: Array = []
var _native_selection_additive := false
var _native_selection_toggle := false
var _focus_recovery_queued := false
var _applying_hf_selection := false
var _face_mode_saved_object_selection: Array = []
## The size last drawn beside the cursor, so the overlay is redrawn once more
## when it goes.
var _cursor_size_text := ""
const SELECT_DRAG_THRESHOLD := 6.0
## Two places carry this switch, and the toast names both. The dock is the
## shorter trip from the viewport the reader just pressed a key in; the
## Console is where every other HammerForge setting now lives.
## The menu path is joined with non-breaking spaces so the toast never wraps
## between "Test" and "Settings" and leaves the arrow dangling at a line end.
const POWER_USER_OVERLAYS_HINT := (
	"Power-user overlays are off \u2014 turn them on in"
	+ " Test\u00a0\u2192\u00a0Settings, or the Console's Controls tab"
)
var last_3d_camera: Camera3D = null
var last_3d_mouse_pos := Vector2.ZERO
var _rmb_camera_navigation := HFPluginViewportInput.RmbCameraNavigationSession.new()
var numeric_buffer := ""
var _tool_registry: HFToolRegistry = null
var _keymap: HFKeymap = null
var _user_prefs: HFUserPrefs = null
## The overlay palette each level was last drawn under, by the level's instance
## id, so one in another scene tab is redrawn when it comes back to the front.
var _overlay_colors_drawn: Dictionary = {}
var _vertex_mode := false
var _last_edit_submode := "vertex"
var _vertex_drag_active := false
var _vertex_drag_start := Vector2.ZERO
## A box over the corners in vertex mode, and how it selects: 0 replaces, 1 adds,
## 2 takes away (#1713). How many brushes the last corner picked is shared by.
var _vertex_marquee_active := false
var _vertex_marquee_start := Vector2.ZERO
var _vertex_marquee_mode := 0
var _vertex_shared_count := 0
var _vertex_overlay_mesh: MeshInstance3D = null
var _vertex_overlay_imesh: ImmediateMesh = null
var _texture_picker_active := false
## Wrap mode's face, `{brush_id, face_idx}`, or empty when Wrap is off (#1428).
var _wrap_source: Dictionary = {}
## Pick Pivot is waiting for its one click (plugin_transform_tools.gd).
var _pivot_pick_armed := false
## What the Offset popup opens with: the last offset and axes Enter applied.
var _offset_last := Vector3.ZERO
var _offset_local := false
var _last_picked_material_index := -1
var _disp_paint_active := false
var _disp_paint_brush_id := ""
var _disp_paint_face_idx := -1
var _disp_paint_pre_state: Dictionary = {}
## The brushes `_disp_paint_pre_state` records, when it is a brush scope rather
## than the whole level. Empty means the whole level, which is what a stroke on a
## brush that cannot be scoped still takes (#761).
var _disp_paint_scope_ids: Array = []
var _floor_paint_pre_state: Dictionary = {}
var _paint_overlay_mesh: MeshInstance3D = null
var _paint_overlay_imesh: ImmediateMesh = null
var _paint_connector_overlay_meshes: Array[MeshInstance3D] = []
var _context_toolbar: Control = null
var _quick_actions: Control = null
var _hotkey_palette: Control = null
## A compare's outlines in the viewport while one is shown (#1701). See
## plugin_compare.gd.
var _compare_overlay = null
## The command line over the viewport, and the file dialog its scripts come
## from, built when first asked for (#1696). See plugin_command_line.gd.
var _command_line_overlay: Control = null
## The last command run with settings, for Adjust Last (#1867):
## `{id, settings, version, recipe, targets}`. See `plugin_adjust_last.gd`.
var last_run: Dictionary = {}
var _adjust_last_panel: Control = null
## Set while Adjust Last makes a step again, so its own undo and step do not close
## the panel.
var _adjusting_last := false
var _command_script_dialog: FileDialog = null
## The lines run on either command line this session, oldest first.
var command_line_history: Array = []
var _selection_filter: Window = null
var _coach_marks: Control = null
var _operation_replay: Control = null
var _viewport_context_menu: PopupMenu = null
var _radial_menu: Control = null
var _quick_property: Control = null
## Takes drags over the viewport for `_can_drop_data()` and `_drop_data()`, which
## Godot never calls on a plugin itself (#1417).
var _viewport_drop_target: Control = null
## A drop target for each viewport of a split layout, by its host's id, and each
## viewport's host by its camera's id, so a click can bring the overlays (#1627).
var _viewport_drop_targets: Dictionary = {}
var _viewport_hosts_by_camera: Dictionary = {}
var _dialog_manager  # HFDialogManager — tracks confirmation dialogs for cleanup
# Object Stamp placement state (click-to-place native nodes/scenes/entities)
var _stamp_object_data: Dictionary = {}
var _stamp_continuous: bool = false
var _stamp_align_normal: bool = false
var _stamp_random_yaw: bool = false
var _stamp_yaw_deg: float = 0.0
var _viewport_corner_bar: Control = null
const HFViewportDragPreviewType = preload("ui/hf_viewport_drag_preview.gd")
const HFPluginInsetToolType = preload("plugin_inset_tool.gd")
var _drag_preview: HFViewportDragPreviewType = null
var _inset_tool: HFPluginInsetToolType = null
var _quick_place_popup: Control = null
# Double-tap detection for quick property popups
var _last_tap_keycode := 0
var _last_tap_time := 0
@warning_ignore_restore("unused_private_class_variable")
const _DOUBLE_TAP_MS := 350
const LevelRootType = preload("level_root.gd")
const HFDialogManagerType = preload("plugin_dialogs.gd")
const HFTranslationType = preload("hf_translation.gd")
const HFContextToolbar = preload("ui/hf_context_toolbar.gd")
const HFHotkeyPalette = preload("ui/hf_hotkey_palette.gd")
const HFSelectionFilter = preload("ui/hf_selection_filter.gd")
const HFViewportContextMenu = preload("ui/hf_viewport_context_menu.gd")
const HFQuickProperty = preload("ui/hf_quick_property.gd")
const DraftEntityType = preload("draft_entity.gd")
const IconRes = preload("icon.png")
# Preloaded under its global name so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const HFUndoHelper = preload("undo_helper.gd")
@warning_ignore_restore("shadowed_global_identifier")
const HFInputStateType = preload("input_state.gd")
const QUICK_PROPERTY_DISMISS_CONTINUE := -1
const SELECT_INPUT_CONTINUE := -2
const HF_SHORTCUT_APPLY := -3

enum SelectionScope { EMPTY, NATIVE_ONLY, HAMMERFORGE_ONLY, MIXED }


func _notification(what: int) -> void:
	if (
		what in [NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT]
		and is_inside_tree()
		and not _focus_recovery_queued
	):
		_focus_recovery_queued = true
		call_deferred("_recover_after_application_focus_loss")


func _recover_after_application_focus_loss() -> void:
	HFPluginGestureRecovery.after_application_focus_loss(self)


func _enter_tree():
	# First, so a crash while the rest starts up still leaves a journal.
	HFPluginCrashJournalType.setup(self)
	# HammerForge raycasts in the 3D viewport regardless of which editor object
	# is selected. Keep that input forwarding independent from _handles(), which
	# should describe only the object types this plugin actually edits.
	set_input_event_forwarding_always_enabled()
	set_force_draw_over_forwarding_enabled()
	call_deferred("_prime_managed_brush_tracker")
	call_deferred("_watch_face_selection_root")
	if not scene_changed.is_connected(_on_scene_changed):
		scene_changed.connect(_on_scene_changed)
	add_custom_type("LevelRoot", "Node3D", LevelRootType, IconRes)
	add_custom_type("DraftEntity", "Node3D", DraftEntityType, IconRes)
	_dialog_manager = HFDialogManagerType.new()
	# Before any control is built: a control looks its words up as it enters the
	# tree, in the domain each surface is given below (#1702). The language is a
	# preference too, so it is read here ahead of the rest, and set on the
	# catalogs before the first control exists.
	_user_prefs = HFUserPrefs.load_prefs()
	HFTranslationType.language = str(
		_user_prefs.get_pref(HFTranslationType.LANGUAGE_PREF, "")
	)
	HFTranslationType.load_catalogs()
	dock = _make_dock()
	undo_redo_manager = get_undo_redo()
	brush_gizmo_plugin = preload("brush_gizmo_plugin.gd").new()
	if brush_gizmo_plugin:
		brush_gizmo_plugin.set_undo_redo(undo_redo_manager)
		if brush_gizmo_plugin.has_signal("handle_action_started"):
			brush_gizmo_plugin.connect(
				"handle_action_started", Callable(self, "_on_brush_gizmo_action_started")
			)
		if brush_gizmo_plugin.has_signal("handle_action_finished"):
			brush_gizmo_plugin.connect(
				"handle_action_finished", Callable(self, "_on_brush_gizmo_action_finished")
			)
		add_node_3d_gizmo_plugin(brush_gizmo_plugin)
	base_control = EditorInterface.get_base_control()
	if base_control and dock:
		dock.theme = base_control.theme
		dock.apply_editor_styles(base_control)
		if not base_control.is_connected(
			"theme_changed", Callable(self, "_on_editor_theme_changed")
		):
			base_control.connect("theme_changed", Callable(self, "_on_editor_theme_changed"))
	_tool_registry = HFToolRegistry.new()
	_tool_registry.register_tool(HFMeasureTool.new())
	_tool_registry.register_tool(HFDecalTool.new())
	_tool_registry.register_tool(HFPolygonTool.new())
	_tool_registry.register_tool(HFPathToolType.new())
	_tool_registry.register_tool(HFClipToolType.new())
	_tool_registry.register_tool(HFHullToolType.new())
	_tool_registry.register_tool(HFShearToolType.new())
	# A project's own tools go outside the addon, the way HFEntityDef already looks
	# for `res://hammerforge_entities.json`. The in-addon path is the folder the
	# upgrade instructions tell you to replace, so every custom tool a project
	# wrote was destroyed by the documented upgrade, silently (#612). It is kept as
	# a secondary scan so an existing install does not lose anything today.
	_tool_registry.load_external_tools(HFToolRegistry.PROJECT_TOOLS_PATH)
	_tool_registry.load_external_tools("res://addons/hammerforge/tools/")
	_keymap = HFKeymap.load_or_default("user://hammerforge_keymap.json")
	# `_user_prefs` was read before the catalogs, so the language switch applied.
	# What the system asks of the interface: less motion, more contrast, less
	# transparency (#1703).
	HFAccessibilityType.motion = (
		int(_user_prefs.get_pref(HFAccessibilityType.MOTION_PREF, 0)) as HFAccessibilityType.Motion
	)
	HFOverlayColorsType.less_transparency = HFAccessibilityType.wants_less_transparency()
	HFOverlayColorsType.follow_system_contrast = HFAccessibilityType.wants_more_contrast()
	# A new note is signed with the last author, across sessions (#1700).
	DraftEntityType.last_note_author = str(_user_prefs.get_pref("note_author", ""))
	# Each tool comes back with the settings it was last used with (#1406).
	_tool_registry.keep_settings_in(_user_prefs)
	add_dock_to_editor()
	HFPluginCrashJournalType.stage(self, "dock")
	_wire_dock()
	_setup_build_sidebar()
	HFPluginOverlays.apply_overlay_colors(self)
	if (
		HFOverlayColorsType.follow_system_contrast
		and not HFOverlayColorsType.any_picked(_user_prefs)
	):
		HFConsoleLog.shared().info(
			"Overlay colours start in High Contrast, as the system asks for more contrast", "ui"
		)

	HFPluginCrashJournalType.stage(self, "console")
	HFPluginConsoleType.setup(self)
	_wire_dual_workspaces()
	HFPluginMcpType.setup(self)
	HFPluginCommandLineType.setup(self)
	# Whether a newer HammerForge is out, asked once a day when allowed (#1656).
	HFPluginUpdateCheckType.setup(self)
	# The timed autosave waits for a pause in editing, and asks here (#1736).
	HFAutosaveSchedulerType.editor_state = HFPluginGestureRecovery.editing_state.bind(self)
	HFPluginCrashJournalType.stage(self, "overlays")
	# The dock lands in its TabContainer during this frame, so the tab icon is
	# stamped again once the editor has finished parenting it.
	call_deferred("_reapply_console_icons")

	hud = null
	_quick_actions = null
	# Context toolbar (unified translucent bottom floating island over 3D viewport)
	_context_toolbar = HFContextToolbar.new()
	if base_control:
		_context_toolbar.theme = base_control.theme
	_context_toolbar.set_keymap(_keymap)
	_context_toolbar.set_popover_callback(Callable(self, "_open_build_popover"))
	_context_toolbar.refresh_theme_colors(base_control)
	_context_toolbar.action_requested.connect(_on_context_toolbar_action)
	_context_toolbar.operation_toggle_requested.connect(_on_context_toggle_operation)
	_context_toolbar.material_quick_apply.connect(_on_context_material_apply)
	_context_toolbar.layout_changed.connect(_on_context_toolbar_layout_changed)
	HFPluginOverlays.attach_viewport_overlay(self, _context_toolbar)
	_viewport_toast = HFViewportToastType.new()
	if base_control:
		_viewport_toast.theme = base_control.theme
	_viewport_toast.setup(base_control)
	HFPluginOverlays.attach_viewport_overlay(self, _viewport_toast)

	const HFCornerBarType = preload("ui/hf_viewport_corner_bar.gd")
	_viewport_corner_bar = HFCornerBarType.new()
	if base_control:
		_viewport_corner_bar.theme = base_control.theme
	_viewport_corner_bar.setup(self, base_control)
	HFPluginOverlays.attach_viewport_overlay(self, _viewport_corner_bar)

	const HFQuickPlaceType = preload("ui/hf_quick_place_popup.gd")
	_quick_place_popup = HFQuickPlaceType.new()
	if base_control:
		_quick_place_popup.theme = base_control.theme
	_quick_place_popup.setup(self, base_control)
	HFPluginOverlays.attach_viewport_overlay(self, _quick_place_popup)
	# Hotkey palette (command palette overlay)
	_hotkey_palette = HFHotkeyPalette.new()
	if base_control:
		_hotkey_palette.theme = base_control.theme
	_hotkey_palette.populate(_keymap)
	_hotkey_palette.action_invoked.connect(_on_hotkey_palette_action)
	# A key changed in the shortcut dialog shows on every surface at once (#1733).
	_keymap.changed.connect(_on_keymap_changed)
	HFPluginOverlays.attach_viewport_overlay(self, _hotkey_palette)
	# Selection filter popover (Window-based — not a Control, so managed manually)
	_selection_filter = HFSelectionFilter.new()
	HFTranslationType.adopt(_selection_filter)
	_selection_filter.filter_applied.connect(_on_selection_filter_applied)
	_selection_filter.filter_reported.connect(_on_selection_filter_reported)
	EditorInterface.get_base_control().add_child(_selection_filter)
	if should_install_power_user_overlays(_user_prefs):
		_install_power_user_overlays()
	# Space-key context menu (PopupMenu — added as child of base_control, not container)
	_viewport_context_menu = HFViewportContextMenu.new()
	HFTranslationType.adopt(_viewport_context_menu)
	if base_control:
		_viewport_context_menu.theme = base_control.theme
	_viewport_context_menu.action_requested.connect(_on_viewport_action)
	if base_control:
		base_control.add_child(_viewport_context_menu)
	# Quick property popup (double-tap G/B/R)
	_quick_property = HFQuickProperty.new()
	if base_control:
		_quick_property.theme = base_control.theme
	_quick_property.value_committed.connect(_on_quick_property_committed)
	HFPluginOverlays.attach_viewport_overlay(self, _quick_property)
	var selection = EditorInterface.get_selection()
	if selection:
		if not selection.is_connected(
			"selection_changed", Callable(self, "_on_editor_selection_changed")
		):
			selection.connect("selection_changed", Callable(self, "_on_editor_selection_changed"))
		hf_selection = selection.get_selected_nodes()
		if dock and hf_selection.size() > 0:
			dock.set_selection_count(hf_selection.size())
			dock.set_selection_nodes(hf_selection)
	# Listen for undo/redo to cancel in-flight tool previews and avoid orphaned nodes
	if undo_redo_manager and undo_redo_manager.has_signal("version_changed"):
		if not undo_redo_manager.is_connected(
			"version_changed", Callable(self, "_on_undo_redo_version_changed")
		):
			undo_redo_manager.connect(
				"version_changed", Callable(self, "_on_undo_redo_version_changed")
			)
	set_process(false)
	HFPluginCrashJournalType.started(self)


## The dock as it starts, in HammerForge's words and the editor's theme.
func _make_dock():
	var fresh = preload("dock.tscn").instantiate()
	HFTranslationType.adopt(fresh)
	return fresh


## Hand `dock` the plugin, the editor and every signal the plugin answers. Run
## on the dock the plugin starts with, and on each one a rebuild makes.
func _wire_dock() -> void:
	if dock == null:
		return
	if dock:
		dock.set_editor_interface(get_editor_interface())
		dock.set_undo_redo(undo_redo_manager)
		dock.set_plugin(self)
		dock.set_keymap(_keymap)
		dock.set_user_prefs(_user_prefs)
		if dock.has_signal("hud_visibility_changed"):
			dock.connect("hud_visibility_changed", Callable(self, "_on_hud_visibility_changed"))
		if dock.has_signal("builtin_tool_changed"):
			dock.connect("builtin_tool_changed", Callable(self, "_on_builtin_tool_changed"))
		if dock.has_signal("vertex_mode_toggled"):
			dock.connect("vertex_mode_toggled", Callable(self, "_on_vertex_mode_toggled"))
		if dock.has_signal("face_select_mode_toggled"):
			dock.connect("face_select_mode_toggled", Callable(self, "_on_face_select_mode_toggled"))
		if dock.has_signal("texture_gizmo_toggled"):
			dock.connect("texture_gizmo_toggled", Callable(self, "_sync_texture_gizmo"))
		if dock.has_signal("face_xray_toggled"):
			dock.connect("face_xray_toggled", Callable(self, "_on_face_xray_toggled"))
		if dock.has_signal("selection_clear_requested"):
			dock.connect("selection_clear_requested", Callable(self, "_on_dock_selection_clear"))
		if dock.has_signal("grid_snap_applied"):
			dock.connect("grid_snap_applied", Callable(self, "_on_dock_grid_snap_applied"))
		if dock.has_signal("command_requested"):
			dock.connect("command_requested", Callable(self, "_dispatch_viewport_action"))
		if dock.has_signal("bake_state_changed"):
			dock.connect("bake_state_changed", Callable(self, "_on_dock_bake_state_changed"))
		if dock.has_signal("command_palette_requested"):
			dock.connect("command_palette_requested", Callable(self, "_on_toggle_hotkey_palette"))
		if dock.has_signal("open_preferences_requested"):
			dock.connect(
				"open_preferences_requested",
				Callable(HFPluginConsoleType, "open_preferences").bind(self)
			)
		if dock.has_signal("detached_tab_requested"):
			dock.connect("detached_tab_requested", Callable(self, "_on_detached_tab_requested"))
		if dock.has_signal("compare_requested"):
			dock.connect("compare_requested", Callable(self, "_on_compare_requested"))
		if dock.has_signal("power_user_overlays_changed"):
			dock.connect(
				"power_user_overlays_changed",
				Callable(self, "_on_dock_power_user_overlays_changed")
			)
		if dock.has_signal("paint_options_changed"):
			dock.connect("paint_options_changed", Callable(self, "_on_paint_options_changed"))
		if dock.has_signal("paint_raise_requested"):
			dock.connect("paint_raise_requested", Callable(self, "_on_paint_raise_requested"))
		if dock.has_signal("paint_room_requested"):
			dock.connect("paint_room_requested", Callable(self, "_on_paint_room_requested"))
		if dock.has_signal("paint_connector_confirm_requested"):
			dock.connect(
				"paint_connector_confirm_requested",
				Callable(self, "_on_paint_connector_confirm_requested")
			)
		if dock.has_signal("selection_size_toggled"):
			dock.connect(
				"selection_size_toggled", Callable(self, "_on_dock_selection_size_toggled")
			)
		if dock.has_signal("selection_vertex_typed"):
			dock.connect("selection_vertex_typed", Callable(self, "_on_selection_vertex_typed"))
		if dock.has_signal("command_ran"):
			dock.connect("command_ran", Callable(self, "_note_last_run"))
		if dock.has_signal("group_selection_requested"):
			dock.connect("group_selection_requested", Callable(self, "_select_group"))
		if dock.has_signal("selection_narrow_requested"):
			dock.connect(
				"selection_narrow_requested", Callable(self, "_on_selection_narrow_requested")
			)
		if dock.has_signal("overlay_colors_changed"):
			dock.connect("overlay_colors_changed", Callable(self, "_on_overlay_colors_changed"))
		if not _ensure_selection_readout().refreshed.is_connected(dock.set_selection_info):
			_selection_readout.refreshed.connect(dock.set_selection_info)
		if dock.material_browser and is_instance_valid(dock.material_browser):
			var mb = dock.material_browser
			if mb.has_signal("blend_material_create_requested") and not mb.blend_material_create_requested.is_connected(Callable(self, "_on_blend_material_create_requested")):
				mb.blend_material_create_requested.connect(Callable(self, "_on_blend_material_create_requested"))
			if mb.has_signal("blend_paint_requested") and not mb.blend_paint_requested.is_connected(Callable(self, "_on_blend_paint_requested")):
				mb.blend_paint_requested.connect(Callable(self, "_on_blend_paint_requested"))
			if mb.has_signal("blend_inspect_requested") and not mb.blend_inspect_requested.is_connected(Callable(self, "_on_blend_inspect_requested")):
				mb.blend_inspect_requested.connect(Callable(self, "_on_blend_inspect_requested"))
			if mb.has_signal("blend_slot_changed") and not mb.blend_slot_changed.is_connected(Callable(self, "_on_blend_slot_changed")):
				mb.blend_slot_changed.connect(Callable(self, "_on_blend_slot_changed"))
	_ensure_selection_readout().set_source(_selection_readout_source)
	_selection_readout.set_show_size(bool(_user_prefs.get_pref("show_selection_size", false)))


## The dock remembers where the user dragged it only when it is an `EditorDock`
## (Godot 4.6+): the editor writes that dock's slot and tab position into its
## layout file under `layout_key` and puts it back on the next start. A control
## handed to `add_control_to_dock()` is dropped at the slot the plugin names,
## every start, which is why the tab used to jump back (#…). Older editors keep
## the old path.
var _dock_holder = null
var console_dock_holder = null
var _workspace = null  # HFSplitWorkspace ("main")
var _bottom_workspace = null  # HFSplitWorkspace ("bottom")
var _popped_windows: Dictionary = {}  # module_id -> {"window": Window, "bg_panel": PanelContainer, "header_panel": PanelContainer, "ctrl": Control, "title_key": String}
const HFSplitWorkspaceType = preload("ui/hf_split_workspace.gd")
const HFEditorThemeType = preload("ui/hf_editor_theme.gd")

const MODULE_TITLES := {
	"uv": "UV",
	"materials": "Materials",
	"objects": "Objects",
	"level": "Level",
	"console": "Console",
}

const FLOATING_TITLES := {
	"uv": "HF UV",
	"materials": "HF Materials",
	"objects": "HF Objects",
	"level": "HF Level",
	"console": "HF Console",
}


func _install_workspace(target_dock) -> void:
	if target_dock == null or not is_instance_valid(target_dock):
		return
	var ws = HFSplitWorkspaceType.new()
	ws.name = "HFSplitWorkspace"
	ws.workspace_id = "main"
	ws.setup(base_control)
	target_dock.install_split_workspace(ws)
	_workspace = ws

	var modules := {
		"uv": target_dock.detach_uv_tab(),
		"materials": target_dock.detach_materials_module(),
		"objects": target_dock.detach_object_browser(),
		"level": target_dock.detach_level_tab(),
	}
	for mod_id in ["uv", "materials", "objects", "level"]:
		var ctrl: Control = modules.get(mod_id)
		if ctrl == null or not is_instance_valid(ctrl):
			continue
		var title_key: String = str(MODULE_TITLES.get(mod_id, mod_id))
		ws.register_module(mod_id, title_key, ctrl)


func _wire_dual_workspaces() -> void:
	var saved_main_layout: Dictionary = (
		_user_prefs.get_workspace_layout()
		if (_user_prefs and _user_prefs.has_method("get_workspace_layout"))
		else {}
	)
	var saved_bottom_layout: Dictionary = (
		_user_prefs.get_bottom_workspace_layout()
		if (_user_prefs and _user_prefs.has_method("get_bottom_workspace_layout"))
		else {}
	)
	if _workspace and is_instance_valid(_workspace):
		_workspace._restoring = true
	if _bottom_workspace and is_instance_valid(_bottom_workspace):
		_bottom_workspace._restoring = true

	if _user_prefs:
		var bottom_mods: Array = _user_prefs.get_bottom_modules() if _user_prefs.has_method("get_bottom_modules") else []
		for raw_id in bottom_mods:
			var mod_id := str(raw_id)
			if mod_id == "" or mod_id == "console":
				continue
			if _workspace and _workspace.has_module(mod_id):
				_move_module_between_workspaces(mod_id, "main", "bottom", 0, "merge", false, false)
		var popped: Array = _user_prefs.get_popped_modules() if _user_prefs.has_method("get_popped_modules") else []
		if DisplayServer.get_name() != "headless":
			for raw_id in popped:
				var mod_id := str(raw_id)
				var src_ws := _find_module_workspace(mod_id)
				if src_ws != "":
					var ws_node = _workspace if src_ws == "main" else _bottom_workspace
					var ctrl: Control = ws_node.unregister_module(mod_id)
					if ctrl:
						_spawn_floating_window(mod_id, str(MODULE_TITLES.get(mod_id, mod_id)), ctrl)
		if _workspace and not saved_main_layout.is_empty():
			_workspace.apply_state(saved_main_layout)
		if _bottom_workspace and not saved_bottom_layout.is_empty():
			_bottom_workspace.apply_state(saved_bottom_layout)

	if _workspace and is_instance_valid(_workspace):
		_workspace._restoring = false
		if not _workspace.layout_changed.is_connected(_on_main_workspace_layout_changed):
			_workspace.layout_changed.connect(_on_main_workspace_layout_changed)
		if not _workspace.popout_requested.is_connected(_on_main_workspace_popout):
			_workspace.popout_requested.connect(_on_main_workspace_popout)
		if not _workspace.cross_drop_requested.is_connected(_on_workspace_cross_drop):
			_workspace.cross_drop_requested.connect(_on_workspace_cross_drop)
		if not _workspace.dock_move_requested.is_connected(_on_main_workspace_move_req):
			_workspace.dock_move_requested.connect(_on_main_workspace_move_req)
		if not _workspace.reset_layout_requested.is_connected(_reset_all_workspaces_layout):
			_workspace.reset_layout_requested.connect(_reset_all_workspaces_layout)

	if _bottom_workspace and is_instance_valid(_bottom_workspace):
		_bottom_workspace._restoring = false
		if not _bottom_workspace.layout_changed.is_connected(_on_bottom_workspace_layout_changed):
			_bottom_workspace.layout_changed.connect(_on_bottom_workspace_layout_changed)
		if not _bottom_workspace.popout_requested.is_connected(_on_bottom_workspace_popout):
			_bottom_workspace.popout_requested.connect(_on_bottom_workspace_popout)
		if not _bottom_workspace.cross_drop_requested.is_connected(_on_workspace_cross_drop):
			_bottom_workspace.cross_drop_requested.connect(_on_workspace_cross_drop)
		if not _bottom_workspace.dock_move_requested.is_connected(_on_bottom_workspace_move_req):
			_bottom_workspace.dock_move_requested.connect(_on_bottom_workspace_move_req)
		if not _bottom_workspace.reset_layout_requested.is_connected(_reset_all_workspaces_layout):
			_bottom_workspace.reset_layout_requested.connect(_reset_all_workspaces_layout)

	if dock and is_instance_valid(dock) and dock.has_method("_refresh_lightmap_targets"):
		dock.call_deferred("_refresh_lightmap_targets")


func _on_main_workspace_layout_changed(st: Dictionary) -> void:
	if _user_prefs and _user_prefs.has_method("set_workspace_layout"):
		_user_prefs.set_workspace_layout(st)


func _on_bottom_workspace_layout_changed(st: Dictionary) -> void:
	if _user_prefs and _user_prefs.has_method("set_bottom_workspace_layout"):
		_user_prefs.set_bottom_workspace_layout(st)


func _on_main_workspace_popout(mod_id: String, screen_pos: Vector2) -> void:
	_on_workspace_popout_requested("main", mod_id, screen_pos)


func _on_bottom_workspace_popout(mod_id: String, screen_pos: Vector2) -> void:
	_on_workspace_popout_requested("bottom", mod_id, screen_pos)


func _on_main_workspace_move_req(mod_id: String, target_ws: String) -> void:
	_move_module_between_workspaces(mod_id, "main", target_ws, 0, "merge", true)


func _on_bottom_workspace_move_req(mod_id: String, target_ws: String) -> void:
	_move_module_between_workspaces(mod_id, "bottom", target_ws, 0, "merge", true)


func _on_workspace_cross_drop(
	mod_id: String, from_ws: String, to_ws: String, target_pane: int, zone: String
) -> void:
	_move_module_between_workspaces(mod_id, from_ws, to_ws, target_pane, zone, true)


func _find_module_workspace(mod_id: String) -> String:
	if _workspace and is_instance_valid(_workspace) and _workspace.has_module(mod_id):
		return "main"
	if _bottom_workspace and is_instance_valid(_bottom_workspace) and _bottom_workspace.has_module(mod_id):
		return "bottom"
	if _popped_windows.has(mod_id):
		return "floating"
	return ""


func _take_module_control(mod_id: String, from_ws_id: String) -> Control:
	if from_ws_id == "main" and _workspace and is_instance_valid(_workspace):
		return _workspace.unregister_module(mod_id)
	if from_ws_id == "bottom" and _bottom_workspace and is_instance_valid(_bottom_workspace):
		return _bottom_workspace.unregister_module(mod_id)
	if from_ws_id == "floating" and _popped_windows.has(mod_id):
		var entry: Dictionary = _popped_windows[mod_id]
		var win: Window = entry.get("window")
		var ctrl: Control = entry.get("ctrl")
		if ctrl and is_instance_valid(ctrl) and ctrl.get_parent():
			ctrl.get_parent().remove_child(ctrl)
		if win and is_instance_valid(win):
			win.queue_free()
		_popped_windows.erase(mod_id)
		return ctrl
	return null


func _move_module_between_workspaces(
	mod_id: String,
	from_ws_id: String,
	to_ws_id: String,
	target_pane: int = 0,
	zone: String = "merge",
	reveal_target: bool = true,
	persist: bool = true
) -> void:
	if from_ws_id == to_ws_id:
		return
	var ctrl := _take_module_control(mod_id, from_ws_id)
	if ctrl == null or not is_instance_valid(ctrl):
		return
	var title_key: String = str(MODULE_TITLES.get(mod_id, mod_id))
	var dest_ws = _bottom_workspace if to_ws_id == "bottom" else _workspace
	if dest_ws and is_instance_valid(dest_ws):
		dest_ws.reclaim_module(mod_id, title_key, ctrl, target_pane)
		if zone != "merge":
			dest_ws.apply_drop(mod_id, target_pane, target_pane, zone)
	if reveal_target:
		if to_ws_id == "bottom":
			HFPluginConsoleType.open_console(self)
		else:
			HFPluginConsoleType.focus_dock(self)
	if persist:
		_save_workspace_module_prefs()


func _on_workspace_popout_requested(
	from_ws_id: String, mod_id: String, screen_pos: Vector2 = Vector2.ZERO
) -> void:
	if _popped_windows.has(mod_id):
		return
	if screen_pos != Vector2.ZERO and DisplayServer.get_name() != "headless":
		var ed_win := base_control.get_window() if base_control else null
		var win_pos := Vector2(ed_win.position) if ed_win else Vector2(DisplayServer.window_get_position())
		var win_sz := Vector2(ed_win.size) if ed_win else Vector2(DisplayServer.window_get_size())
		if win_sz.x > 100.0 and win_sz.y > 100.0:
			var rel := (screen_pos - win_pos) / win_sz
			if from_ws_id == "main" and rel.y >= 0.74 and rel.x >= 0.0 and rel.x <= 1.0:
				var split_zone := "merge"
				if _bottom_workspace and _bottom_workspace.get_module_count() >= 1:
					split_zone = "left" if rel.x < 0.45 else "right"
				_move_module_between_workspaces(mod_id, "main", "bottom", 0, split_zone, true)
				return
			if from_ws_id == "bottom" and rel.x >= 0.74 and rel.y < 0.74 and rel.y >= 0.0:
				var main_zone := "top" if rel.y < 0.40 else "merge"
				_move_module_between_workspaces(mod_id, "bottom", "main", 0, main_zone, true)
				return

	var ctrl := _take_module_control(mod_id, from_ws_id)
	if ctrl == null or not is_instance_valid(ctrl):
		return
	var title_key: String = str(MODULE_TITLES.get(mod_id, mod_id))
	_spawn_floating_window(mod_id, title_key, ctrl, screen_pos)
	_save_workspace_module_prefs()


func _spawn_floating_window(
	mod_id: String, title_key: String, ctrl: Control, screen_pos: Vector2 = Vector2.ZERO
) -> void:
	if ctrl == null or not is_instance_valid(ctrl):
		return
	if ctrl.get_parent():
		ctrl.get_parent().remove_child(ctrl)

	var win := Window.new()
	win.name = "HFFloat_" + mod_id
	win.title = HFTranslationType.t(str(FLOATING_TITLES.get(mod_id, title_key)))
	win.visible = false
	win.transient = true
	win.size = Vector2i(440, 500)
	win.min_size = Vector2i(280, 220)
	win.wrap_controls = false
	HFTranslationType.adopt(win)
	HFTranslationType.adopt(ctrl)
	if base_control:
		win.theme = base_control.theme

	var bg_panel := PanelContainer.new()
	bg_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bg_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	win.add_child(bg_panel)

	var outer := VBoxContainer.new()
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_theme_constant_override("separation", 0)
	bg_panel.add_child(outer)

	var header_panel := PanelContainer.new()
	header_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.add_child(header_panel)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 2)
	header_panel.add_child(bar)

	var drag_label := HFTranslationType.t(title_key)
	var drag_tab = HFSplitWorkspaceType.FloatDragButton.new()
	drag_tab.module_id = mod_id
	drag_tab.label_text = drag_label
	drag_tab.base_control = base_control
	drag_tab.text = drag_label
	drag_tab.flat = true
	drag_tab.focus_mode = Control.FOCUS_NONE
	drag_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	drag_tab.alignment = HORIZONTAL_ALIGNMENT_LEFT
	drag_tab.custom_minimum_size.y = 28
	var icon_list: Array = HFSplitWorkspaceType.MODULE_ICONS.get(mod_id, [])
	if not icon_list.is_empty():
		var tab_ic := HFEditorThemeType.find_editor_icon(base_control, null, icon_list)
		if tab_ic:
			drag_tab.icon = tab_ic
	drag_tab.add_theme_constant_override("icon_max_width", 14)
	drag_tab.add_theme_constant_override("h_separation", 6)
	drag_tab.tooltip_text = HFTranslationType.t("Drag back onto HammerForge Next to merge or split")
	drag_tab.drag_ended_unconsumed.connect(_on_floating_drag_ended)
	bar.add_child(drag_tab)

	var to_bottom_btn := Button.new()
	to_bottom_btn.flat = true
	to_bottom_btn.focus_mode = Control.FOCUS_NONE
	to_bottom_btn.custom_minimum_size = Vector2(24, 24)
	to_bottom_btn.add_theme_constant_override("icon_max_width", 14)
	to_bottom_btn.tooltip_text = HFTranslationType.t("Move to Bottom Workspace")
	var bot_ic := HFEditorThemeType.find_editor_icon(
		base_control, null, ["PanelBottom", "ControlAlignBottomWide", "MoveDown"]
	)
	if bot_ic:
		to_bottom_btn.icon = bot_ic
	else:
		to_bottom_btn.text = "▼"
	to_bottom_btn.pressed.connect(
		_move_module_between_workspaces.bind(mod_id, "floating", "bottom", 0, "merge", true)
	)
	bar.add_child(to_bottom_btn)

	var back_btn := Button.new()
	back_btn.flat = true
	back_btn.focus_mode = Control.FOCUS_NONE
	back_btn.custom_minimum_size = Vector2(24, 24)
	back_btn.add_theme_constant_override("icon_max_width", 14)
	back_btn.tooltip_text = HFTranslationType.t("Dock Back")
	var back_ic := HFEditorThemeType.find_editor_icon(
		base_control, null, ["MoveLeft", "Back", "Close"]
	)
	if back_ic:
		back_btn.icon = back_ic
	else:
		back_btn.text = "↩"
	back_btn.pressed.connect(
		_move_module_between_workspaces.bind(mod_id, "floating", "main", 0, "merge", true)
	)
	bar.add_child(back_btn)

	ctrl.visible = true
	ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctrl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_child(ctrl)

	var default_target := "bottom" if mod_id == "console" else "main"
	win.close_requested.connect(
		_move_module_between_workspaces.bind(mod_id, "floating", default_target, 0, "merge", true)
	)

	if base_control:
		base_control.add_child(win)
	else:
		add_child(win)

	_apply_floating_window_theme(win, bg_panel, header_panel)

	if DisplayServer.get_name() != "headless":
		var usable := DisplayServer.screen_get_usable_rect()
		var target_pos := Vector2i(screen_pos - Vector2(220.0, 24.0))
		if screen_pos == Vector2.ZERO:
			target_pos = usable.position + (usable.size - win.size) / 2
		target_pos.x = clampi(
			target_pos.x, usable.position.x + 12, maxi(usable.position.x + 12, usable.end.x - win.size.x - 12)
		)
		target_pos.y = clampi(
			target_pos.y, usable.position.y + 32, maxi(usable.position.y + 32, usable.end.y - win.size.y - 12)
		)
		win.position = target_pos
		win.call_deferred("show")

	_popped_windows[mod_id] = {
		"window": win,
		"bg_panel": bg_panel,
		"header_panel": header_panel,
		"ctrl": ctrl,
		"title_key": title_key,
	}


func _on_floating_drag_ended(mod_id: String, screen_pos: Vector2) -> void:
	if not _popped_windows.has(mod_id) or DisplayServer.get_name() == "headless":
		return
	var ed_win := base_control.get_window() if base_control else null
	var win_pos := Vector2(ed_win.position) if ed_win else Vector2(DisplayServer.window_get_position())
	var win_sz := Vector2(ed_win.size) if ed_win else Vector2(DisplayServer.window_get_size())
	if win_sz.x > 100.0 and win_sz.y > 100.0:
		var rel := (screen_pos - win_pos) / win_sz
		if rel.x >= 0.0 and rel.x <= 1.0 and rel.y >= 0.0 and rel.y <= 1.0:
			if rel.y >= 0.72:
				var bot_zone := "merge"
				if _bottom_workspace and _bottom_workspace.get_module_count() >= 1:
					bot_zone = "left" if rel.x < 0.45 else "right"
				_move_module_between_workspaces(mod_id, "floating", "bottom", 0, bot_zone, true)
				return
			if rel.x >= 0.68 and rel.y < 0.72:
				var main_zone := "top" if rel.y < 0.36 else ("bottom" if rel.y > 0.56 else "merge")
				_move_module_between_workspaces(mod_id, "floating", "main", 0, main_zone, true)
				return
	var win: Window = _popped_windows[mod_id].get("window")
	if win and is_instance_valid(win):
		var usable := DisplayServer.screen_get_usable_rect()
		var target_pos := Vector2i(screen_pos - Vector2(float(win.size.x) * 0.5, 16.0))
		target_pos.x = clampi(
			target_pos.x, usable.position.x + 12, maxi(usable.position.x + 12, usable.end.x - win.size.x - 12)
		)
		target_pos.y = clampi(
			target_pos.y, usable.position.y + 32, maxi(usable.position.y + 32, usable.end.y - win.size.y - 12)
		)
		win.position = target_pos


func _reset_all_workspaces_layout() -> void:
	for mod_id in _popped_windows.keys().duplicate():
		var mid := str(mod_id)
		var dst := "bottom" if (mid == "console" or mid in HFUserPrefs.DEFAULT_BOTTOM_MODULES) else "main"
		_move_module_between_workspaces(mid, "floating", dst, 0, "merge", false)
	if _bottom_workspace and is_instance_valid(_bottom_workspace):
		for mod_id in ["uv", "materials", "objects", "level"]:
			if _bottom_workspace.has_module(mod_id) and not (mod_id in HFUserPrefs.DEFAULT_BOTTOM_MODULES):
				_move_module_between_workspaces(mod_id, "bottom", "main", 0, "merge", false)
	if _workspace and is_instance_valid(_workspace):
		for mod_id in HFUserPrefs.DEFAULT_BOTTOM_MODULES:
			if _workspace.has_module(mod_id):
				_move_module_between_workspaces(mod_id, "main", "bottom", 0, "merge", false)
	if _bottom_workspace and is_instance_valid(_bottom_workspace):
		_bottom_workspace.apply_state(HFUserPrefs.DEFAULT_BOTTOM_WORKSPACE_LAYOUT.duplicate(true))
	if _workspace and is_instance_valid(_workspace):
		_workspace.apply_state(HFUserPrefs.DEFAULT_WORKSPACE_LAYOUT.duplicate(true))
	_save_workspace_module_prefs()
	HFPluginConsoleType.focus_dock(self)


func _apply_floating_window_theme(
	win: Window, bg_panel: PanelContainer, header_panel: PanelContainer
) -> void:
	if base_control:
		win.theme = base_control.theme
	var light := HFEditorThemeType.is_light_editor(base_control, null)
	var base_col := HFEditorThemeType.get_editor_color(
		base_control,
		null,
		"base_color",
		Color(0.894, 0.894, 0.894) if light else Color(0.145, 0.169, 0.204)
	)
	var bg_sb := StyleBoxFlat.new()
	bg_sb.bg_color = base_col
	bg_sb.content_margin_left = 6
	bg_sb.content_margin_right = 6
	bg_sb.content_margin_top = 6
	bg_sb.content_margin_bottom = 6
	bg_panel.add_theme_stylebox_override("panel", bg_sb)

	var slot_col := Color(0.969, 0.969, 0.969) if light else HFEditorThemeType.get_editor_color(
		base_control, null, "dark_color_2", Color(0.094, 0.110, 0.133)
	)
	var tab_sb := HFEditorThemeType.resolve_stylebox(base_control, "tabbar_background", "TabContainer")
	if tab_sb is StyleBoxFlat:
		slot_col = (tab_sb as StyleBoxFlat).bg_color
	var hdr_sb := StyleBoxFlat.new()
	hdr_sb.bg_color = slot_col
	hdr_sb.set_corner_radius_all(4)
	hdr_sb.content_margin_left = 4
	hdr_sb.content_margin_right = 4
	hdr_sb.content_margin_top = 2
	hdr_sb.content_margin_bottom = 2
	header_panel.add_theme_stylebox_override("panel", hdr_sb)


func focus_workspace_module(mod_id: String) -> void:
	if _workspace and is_instance_valid(_workspace) and _workspace.has_module(mod_id):
		_workspace.focus_module(mod_id)
		HFPluginConsoleType.focus_dock(self)
		return
	if _bottom_workspace and is_instance_valid(_bottom_workspace) and _bottom_workspace.has_module(mod_id):
		_bottom_workspace.focus_module(mod_id)
		return
	if _popped_windows.has(mod_id):
		var win: Window = _popped_windows[mod_id].get("window")
		if win and is_instance_valid(win) and DisplayServer.get_name() != "headless":
			win.grab_focus()


func _save_workspace_module_prefs() -> void:
	if not _user_prefs:
		return
	if _user_prefs.has_method("set_popped_modules"):
		_user_prefs.set_popped_modules(_popped_windows.keys())
	if _user_prefs.has_method("set_bottom_modules"):
		var bot_list: Array = []
		for mod_id in ["uv", "materials", "objects", "level"]:
			if _bottom_workspace and is_instance_valid(_bottom_workspace) and _bottom_workspace.has_module(mod_id):
				bot_list.append(mod_id)
		_user_prefs.set_bottom_modules(bot_list)


func _swap_sub_docks(fresh_dock, wire_dual: bool = true) -> void:
	_remove_sub_docks()
	_install_workspace(fresh_dock)
	if wire_dual:
		_wire_dual_workspaces()


func _remove_sub_docks() -> void:
	for mod_id in _popped_windows.keys():
		var entry: Dictionary = _popped_windows[mod_id]
		var win: Window = entry.get("window")
		var ctrl: Control = entry.get("ctrl")
		if ctrl and is_instance_valid(ctrl) and ctrl.get_parent():
			ctrl.get_parent().remove_child(ctrl)
		if win and is_instance_valid(win):
			win.queue_free()
	_popped_windows.clear()
	_workspace = null


func _on_detached_tab_requested(tab_name: String) -> void:
	var key := ""
	match tab_name:
		"Materials", "Paint":
			key = "materials"
		"Objects", "Entities":
			key = "objects"
		"Level", "Manage":
			key = "level"
	if key != "":
		focus_workspace_module(key)


func add_dock_to_editor() -> void:
	if dock == null:
		return
	if ClassDB.class_exists("EditorDock"):
		var holder = ClassDB.instantiate("EditorDock")
		if holder != null:
			holder.name = "HammerForgeDock"
			holder.set("title", "HammerForge Next")
			holder.set("layout_key", "hammerforge")
			holder.set("default_slot", DOCK_SLOT_RIGHT_UL)
			holder.set("available_layouts", 7)
			holder.set("closable", false)
			holder.set("dock_icon", IconRes)
			holder.add_child(dock)
			_dock_holder = holder
			add_dock(holder)
			_install_workspace(dock)
			return
	add_control_to_dock(DOCK_SLOT_LEFT_UL, dock)
	_install_workspace(dock)


func _rebuild_viewport_overlays_for_language() -> void:
	if _context_toolbar:
		if is_instance_valid(_context_toolbar):
			if _context_toolbar.action_requested.is_connected(_on_context_toolbar_action):
				_context_toolbar.action_requested.disconnect(_on_context_toolbar_action)
			if _context_toolbar.operation_toggle_requested.is_connected(_on_context_toggle_operation):
				_context_toolbar.operation_toggle_requested.disconnect(_on_context_toggle_operation)
			if _context_toolbar.material_quick_apply.is_connected(_on_context_material_apply):
				_context_toolbar.material_quick_apply.disconnect(_on_context_material_apply)
			if _context_toolbar.layout_changed.is_connected(_on_context_toolbar_layout_changed):
				_context_toolbar.layout_changed.disconnect(_on_context_toolbar_layout_changed)
		HFPluginOverlays.detach_viewport_overlay(self, _context_toolbar)
		if is_instance_valid(_context_toolbar):
			_context_toolbar.queue_free()
		_context_toolbar = null
	_context_toolbar = HFContextToolbar.new()
	if base_control:
		_context_toolbar.theme = base_control.theme
	_context_toolbar.set_keymap(_keymap)
	_context_toolbar.set_popover_callback(Callable(self, "_open_build_popover"))
	_context_toolbar.refresh_theme_colors(base_control)
	_context_toolbar.action_requested.connect(_on_context_toolbar_action)
	_context_toolbar.operation_toggle_requested.connect(_on_context_toggle_operation)
	_context_toolbar.material_quick_apply.connect(_on_context_material_apply)
	_context_toolbar.layout_changed.connect(_on_context_toolbar_layout_changed)
	HFPluginOverlays.attach_viewport_overlay(self, _context_toolbar)

	if _viewport_corner_bar:
		HFPluginOverlays.detach_viewport_overlay(self, _viewport_corner_bar)
		if is_instance_valid(_viewport_corner_bar):
			_viewport_corner_bar.queue_free()
		_viewport_corner_bar = null
	const HFCornerBarType = preload("ui/hf_viewport_corner_bar.gd")
	_viewport_corner_bar = HFCornerBarType.new()
	if base_control:
		_viewport_corner_bar.theme = base_control.theme
	_viewport_corner_bar.setup(self, base_control)
	HFPluginOverlays.attach_viewport_overlay(self, _viewport_corner_bar)

	if _quick_place_popup:
		HFPluginOverlays.detach_viewport_overlay(self, _quick_place_popup)
		if is_instance_valid(_quick_place_popup):
			_quick_place_popup.queue_free()
		_quick_place_popup = null
	const HFQuickPlaceType = preload("ui/hf_quick_place_popup.gd")
	_quick_place_popup = HFQuickPlaceType.new()
	if base_control:
		_quick_place_popup.theme = base_control.theme
	_quick_place_popup.setup(self, base_control)
	HFPluginOverlays.attach_viewport_overlay(self, _quick_place_popup)

	if _hotkey_palette:
		if is_instance_valid(_hotkey_palette) and _hotkey_palette.action_invoked.is_connected(_on_hotkey_palette_action):
			_hotkey_palette.action_invoked.disconnect(_on_hotkey_palette_action)
		HFPluginOverlays.detach_viewport_overlay(self, _hotkey_palette)
		if is_instance_valid(_hotkey_palette):
			_hotkey_palette.queue_free()
		_hotkey_palette = null
	_hotkey_palette = HFHotkeyPalette.new()
	if base_control:
		_hotkey_palette.theme = base_control.theme
	_hotkey_palette.populate(_keymap)
	_hotkey_palette.action_invoked.connect(_on_hotkey_palette_action)
	HFPluginOverlays.attach_viewport_overlay(self, _hotkey_palette)

	if _selection_filter:
		if is_instance_valid(_selection_filter):
			if _selection_filter.filter_applied.is_connected(_on_selection_filter_applied):
				_selection_filter.filter_applied.disconnect(_on_selection_filter_applied)
			if _selection_filter.filter_reported.is_connected(_on_selection_filter_reported):
				_selection_filter.filter_reported.disconnect(_on_selection_filter_reported)
			if _selection_filter.get_parent():
				_selection_filter.get_parent().remove_child(_selection_filter)
			_selection_filter.queue_free()
		_selection_filter = null
	_selection_filter = HFSelectionFilter.new()
	HFTranslationType.adopt(_selection_filter)
	_selection_filter.filter_applied.connect(_on_selection_filter_applied)
	_selection_filter.filter_reported.connect(_on_selection_filter_reported)
	EditorInterface.get_base_control().add_child(_selection_filter)

	if _viewport_context_menu:
		if is_instance_valid(_viewport_context_menu):
			if _viewport_context_menu.action_requested.is_connected(_on_viewport_action):
				_viewport_context_menu.action_requested.disconnect(_on_viewport_action)
			if _viewport_context_menu.get_parent():
				_viewport_context_menu.get_parent().remove_child(_viewport_context_menu)
			_viewport_context_menu.queue_free()
		_viewport_context_menu = null
	_viewport_context_menu = HFViewportContextMenu.new()
	HFTranslationType.adopt(_viewport_context_menu)
	if base_control:
		_viewport_context_menu.theme = base_control.theme
	_viewport_context_menu.action_requested.connect(_on_viewport_action)
	if base_control:
		base_control.add_child(_viewport_context_menu)

	if _quick_property:
		if is_instance_valid(_quick_property) and _quick_property.value_committed.is_connected(_on_quick_property_committed):
			_quick_property.value_committed.disconnect(_on_quick_property_committed)
		HFPluginOverlays.detach_viewport_overlay(self, _quick_property)
		if is_instance_valid(_quick_property):
			_quick_property.queue_free()
		_quick_property = null
	_quick_property = HFQuickProperty.new()
	if base_control:
		_quick_property.theme = base_control.theme
	_quick_property.value_committed.connect(_on_quick_property_committed)
	HFPluginOverlays.attach_viewport_overlay(self, _quick_property)

	if should_install_power_user_overlays(_user_prefs):
		_teardown_power_user_overlays()
		_install_power_user_overlays()


## Build every surface the plugin put words into again, after the language
## switch. The dock and bottom console holder stay registered with the editor,
## so tabs and splits keep their place while inner controls and 3D overlays
## rebuild in the new language.
func rebuild_for_language() -> void:
	if not is_inside_tree() or dock == null or not is_instance_valid(dock):
		return
	_save_workspace_module_prefs()
	if _workspace and is_instance_valid(_workspace) and _workspace.has_method("export_state"):
		_on_main_workspace_layout_changed(_workspace.export_state())
	if _bottom_workspace and is_instance_valid(_bottom_workspace) and _bottom_workspace.has_method("export_state"):
		_on_bottom_workspace_layout_changed(_bottom_workspace.export_state())
	var console_was_open := false
	if console_panel != null and is_instance_valid(console_panel):
		console_was_open = console_panel.is_visible_in_tree()
	elif _bottom_workspace != null and is_instance_valid(_bottom_workspace):
		console_was_open = _bottom_workspace.is_visible_in_tree()
	HFPluginConsoleType.teardown(self, true)
	_teardown_build_sidebar()
	var held_by = dock.get_parent()
	var tab := -1
	if held_by is TabContainer:
		tab = (held_by as TabContainer).current_tab
	var fresh = _make_dock()
	if base_control:
		fresh.theme = base_control.theme
		fresh.apply_editor_styles(base_control)
	if _dock_holder:
		_dock_holder.remove_child(dock)
		dock.queue_free()
		_dock_holder.add_child(fresh)
	elif held_by:
		held_by.remove_child(dock)
		dock.queue_free()
		held_by.add_child(fresh)
		if tab >= 0 and held_by is TabContainer:
			(held_by as TabContainer).current_tab = tab
	else:
		# No wrapper to swap the content in: take the old dock out of the editor
		# first, then let it put the new one where a dock usually lands.
		remove_control_from_docks(dock)
		dock.queue_free()
		add_control_to_dock(DOCK_SLOT_LEFT_UL, fresh)
	dock = fresh
	_swap_sub_docks(dock, false)
	HFPluginCrashJournalType.stage(self, "dock")
	_wire_dock()
	_setup_build_sidebar()
	HFPluginConsoleType.setup(self)
	_wire_dual_workspaces()
	_rebuild_viewport_overlays_for_language()
	_update_hud_context()
	HFPluginOverlays.refresh_viewport_overlay_placement(self)
	if console_was_open:
		# Raise the Console tab if it was open before rebuilding.
		HFPluginConsoleType.open_console(self)
	_reapply_console_icons()


## Switch HammerForge's words to `code`, one of `HFTranslation.LANGUAGE_CHOICES`:
## `""` follows the editor's own language. The choice is saved, so the next
## editor opens in it, and the dock and the Console are built again after this
## call, since the words a control was built with cannot be changed in place.
func apply_ui_language(code: String) -> void:
	if not _user_prefs:
		return
	_user_prefs.set_pref(HFTranslationType.LANGUAGE_PREF, code)
	_user_prefs.save()
	HFTranslationType.apply_language(code)
	if is_inside_tree() and dock != null and is_instance_valid(dock):
		call_deferred("rebuild_for_language")
	else:
		HFTranslationType.schedule_reload()


## The Console's Status board follows `translate_status` from the settings
## (#1702). Nothing is rebuilt here: the page itself turns its auto-translation
## off or on, so the switch is instant and leaves the rest of the dock alone.
func apply_status_translation() -> void:
	HFPluginConsoleType.apply_status_translation(self)


func _exit_tree():
	HFPluginCrashJournalType.stage(self, "exit_tree")
	HFAutosaveSchedulerType.editor_state = Callable()
	if _keymap and _keymap.changed.is_connected(_on_keymap_changed):
		_keymap.changed.disconnect(_on_keymap_changed)
	HFPluginCompareType.end(self)
	HFPluginCommandLineType.teardown(self)
	HFPluginAdjustLastType.teardown(self)
	HFPluginConsoleType.teardown(self)
	# Before the dock goes: the Console panel is the warning sink, and the
	# listener has a file to delete and a socket to close.
	HFPluginMcpType.teardown(self)
	_clear_drag_preview()
	cancel_inset_tool()
	if _blend_paint_tool != null:
		_blend_paint_tool.cleanup(active_root)
	_clear_paint_overlay()
	_cancel_selection_gesture()
	_brush_reconcile_queued = false
	_brush_reconcile_full = false
	_ensure_brush_change_tracker().reset()
	if scene_changed.is_connected(_on_scene_changed):
		scene_changed.disconnect(_on_scene_changed)
	_ensure_face_selection_overlay().reset()
	_ensure_texture_gizmo().reset()
	_ensure_pivot_marker().reset()
	_pivot_pick_armed = false
	if dock and _ensure_selection_readout().refreshed.is_connected(dock.set_selection_info):
		_selection_readout.refreshed.disconnect(dock.set_selection_info)
	_ensure_selection_readout().reset()
	if _tool_registry and _tool_registry.has_active_external_tool():
		_tool_registry.deactivate_current()
	_cleanup_pending_dialogs()
	remove_custom_type("LevelRoot")
	remove_custom_type("DraftEntity")
	if (
		undo_redo_manager
		and undo_redo_manager.is_connected(
			"version_changed", Callable(self, "_on_undo_redo_version_changed")
		)
	):
		undo_redo_manager.disconnect(
			"version_changed", Callable(self, "_on_undo_redo_version_changed")
		)
	undo_redo_manager = null
	if brush_gizmo_plugin:
		if (
			_brush_gizmo_action_active()
			and brush_gizmo_plugin.has_method("cancel_active_handle_action")
		):
			brush_gizmo_plugin.call("cancel_active_handle_action")
		if brush_gizmo_plugin.is_connected(
			"handle_action_started", Callable(self, "_on_brush_gizmo_action_started")
		):
			brush_gizmo_plugin.disconnect(
				"handle_action_started", Callable(self, "_on_brush_gizmo_action_started")
			)
		if brush_gizmo_plugin.is_connected(
			"handle_action_finished", Callable(self, "_on_brush_gizmo_action_finished")
		):
			brush_gizmo_plugin.disconnect(
				"handle_action_finished", Callable(self, "_on_brush_gizmo_action_finished")
			)
		remove_node_3d_gizmo_plugin(brush_gizmo_plugin)
		brush_gizmo_plugin = null
	if (
		base_control
		and base_control.is_connected("theme_changed", Callable(self, "_on_editor_theme_changed"))
	):
		base_control.disconnect("theme_changed", Callable(self, "_on_editor_theme_changed"))
	_teardown_build_sidebar()
	if dock:
		if dock.is_connected(
			"hud_visibility_changed", Callable(self, "_on_hud_visibility_changed")
		):
			dock.disconnect("hud_visibility_changed", Callable(self, "_on_hud_visibility_changed"))
		if dock.is_connected("builtin_tool_changed", Callable(self, "_on_builtin_tool_changed")):
			dock.disconnect("builtin_tool_changed", Callable(self, "_on_builtin_tool_changed"))
		if dock.is_connected("vertex_mode_toggled", Callable(self, "_on_vertex_mode_toggled")):
			dock.disconnect("vertex_mode_toggled", Callable(self, "_on_vertex_mode_toggled"))
		if dock.is_connected("face_xray_toggled", Callable(self, "_on_face_xray_toggled")):
			dock.disconnect("face_xray_toggled", Callable(self, "_on_face_xray_toggled"))
		if dock.is_connected(
			"selection_clear_requested", Callable(self, "_on_dock_selection_clear")
		):
			dock.disconnect("selection_clear_requested", Callable(self, "_on_dock_selection_clear"))
		if dock.is_connected("grid_snap_applied", Callable(self, "_on_dock_grid_snap_applied")):
			dock.disconnect("grid_snap_applied", Callable(self, "_on_dock_grid_snap_applied"))
		if dock.is_connected("command_requested", Callable(self, "_dispatch_viewport_action")):
			dock.disconnect("command_requested", Callable(self, "_dispatch_viewport_action"))
		if dock.is_connected("bake_state_changed", Callable(self, "_on_dock_bake_state_changed")):
			dock.disconnect("bake_state_changed", Callable(self, "_on_dock_bake_state_changed"))
		if dock.is_connected(
			"command_palette_requested", Callable(self, "_on_toggle_hotkey_palette")
		):
			dock.disconnect(
				"command_palette_requested", Callable(self, "_on_toggle_hotkey_palette")
			)
		if dock.is_connected("compare_requested", Callable(self, "_on_compare_requested")):
			dock.disconnect("compare_requested", Callable(self, "_on_compare_requested"))
		if dock.is_connected(
			"power_user_overlays_changed", Callable(self, "_on_dock_power_user_overlays_changed")
		):
			dock.disconnect(
				"power_user_overlays_changed",
				Callable(self, "_on_dock_power_user_overlays_changed")
			)
		if dock.is_connected("paint_options_changed", Callable(self, "_on_paint_options_changed")):
			dock.disconnect("paint_options_changed", Callable(self, "_on_paint_options_changed"))
		if dock.is_connected("paint_raise_requested", Callable(self, "_on_paint_raise_requested")):
			dock.disconnect("paint_raise_requested", Callable(self, "_on_paint_raise_requested"))
		if dock.is_connected("paint_room_requested", Callable(self, "_on_paint_room_requested")):
			dock.disconnect("paint_room_requested", Callable(self, "_on_paint_room_requested"))
		if dock.is_connected(
			"paint_connector_confirm_requested",
			Callable(self, "_on_paint_connector_confirm_requested")
		):
			dock.disconnect(
				"paint_connector_confirm_requested",
				Callable(self, "_on_paint_connector_confirm_requested")
			)
		if dock.is_connected(
			"selection_size_toggled", Callable(self, "_on_dock_selection_size_toggled")
		):
			dock.disconnect(
				"selection_size_toggled", Callable(self, "_on_dock_selection_size_toggled")
			)
		if dock.is_connected(
			"selection_vertex_typed", Callable(self, "_on_selection_vertex_typed")
		):
			dock.disconnect("selection_vertex_typed", Callable(self, "_on_selection_vertex_typed"))
		if dock.is_connected(
			"selection_narrow_requested", Callable(self, "_on_selection_narrow_requested")
		):
			dock.disconnect(
				"selection_narrow_requested", Callable(self, "_on_selection_narrow_requested")
			)
		if dock.is_connected(
			"overlay_colors_changed", Callable(self, "_on_overlay_colors_changed")
		):
			dock.disconnect("overlay_colors_changed", Callable(self, "_on_overlay_colors_changed"))
		if dock.is_connected("command_ran", Callable(self, "_note_last_run")):
			dock.disconnect("command_ran", Callable(self, "_note_last_run"))
		if dock.is_connected("group_selection_requested", Callable(self, "_select_group")):
			dock.disconnect("group_selection_requested", Callable(self, "_select_group"))
		_remove_sub_docks()
		if _dock_holder:
			remove_dock(_dock_holder)
			if is_instance_valid(_dock_holder):
				_dock_holder.queue_free()
			_dock_holder = null
		else:
			remove_control_from_docks(dock)
		if is_instance_valid(dock):
			dock.queue_free()
		dock = null
	if hud:
		remove_control_from_container(CONTAINER_SPATIAL_EDITOR_MENU, hud)
		if is_instance_valid(hud):
			hud.queue_free()
		hud = null
	if _quick_actions:
		remove_control_from_container(CONTAINER_SPATIAL_EDITOR_MENU, _quick_actions)
		if is_instance_valid(_quick_actions):
			_quick_actions.queue_free()
		_quick_actions = null
	if _context_toolbar:
		if is_instance_valid(_context_toolbar):
			_context_toolbar.action_requested.disconnect(_on_context_toolbar_action)
			_context_toolbar.operation_toggle_requested.disconnect(_on_context_toggle_operation)
			_context_toolbar.material_quick_apply.disconnect(_on_context_material_apply)
			_context_toolbar.layout_changed.disconnect(_on_context_toolbar_layout_changed)
		HFPluginOverlays.detach_viewport_overlay(self, _context_toolbar)
		if is_instance_valid(_context_toolbar):
			_context_toolbar.queue_free()
		_context_toolbar = null
	if _viewport_toast:
		HFPluginOverlays.detach_viewport_overlay(self, _viewport_toast)
		if is_instance_valid(_viewport_toast):
			_viewport_toast.queue_free()
		_viewport_toast = null
	if _viewport_corner_bar:
		HFPluginOverlays.detach_viewport_overlay(self, _viewport_corner_bar)
		if is_instance_valid(_viewport_corner_bar):
			_viewport_corner_bar.queue_free()
		_viewport_corner_bar = null
	if _quick_place_popup:
		HFPluginOverlays.detach_viewport_overlay(self, _quick_place_popup)
		if is_instance_valid(_quick_place_popup):
			_quick_place_popup.queue_free()
		_quick_place_popup = null
	if _hotkey_palette:
		if is_instance_valid(_hotkey_palette):
			_hotkey_palette.action_invoked.disconnect(_on_hotkey_palette_action)
		HFPluginOverlays.detach_viewport_overlay(self, _hotkey_palette)
		if is_instance_valid(_hotkey_palette):
			_hotkey_palette.queue_free()
		_hotkey_palette = null
	if _selection_filter:
		if is_instance_valid(_selection_filter):
			_selection_filter.filter_applied.disconnect(_on_selection_filter_applied)
			_selection_filter.filter_reported.disconnect(_on_selection_filter_reported)
			if _selection_filter.get_parent():
				_selection_filter.get_parent().remove_child(_selection_filter)
			_selection_filter.queue_free()
		_selection_filter = null
	if _coach_marks:
		if is_instance_valid(_coach_marks):
			_coach_marks.guide_dismissed.disconnect(_on_coach_mark_dismissed)
		HFPluginOverlays.detach_viewport_overlay(self, _coach_marks)
		if is_instance_valid(_coach_marks):
			_coach_marks.queue_free()
		_coach_marks = null
	if _operation_replay:
		if is_instance_valid(_operation_replay):
			_operation_replay.replay_requested.disconnect(_on_replay_requested)
		HFPluginOverlays.detach_viewport_overlay(self, _operation_replay)
		if is_instance_valid(_operation_replay):
			_operation_replay.queue_free()
		_operation_replay = null
	if _viewport_context_menu:
		if is_instance_valid(_viewport_context_menu):
			_viewport_context_menu.action_requested.disconnect(_on_viewport_action)
			if _viewport_context_menu.get_parent():
				_viewport_context_menu.get_parent().remove_child(_viewport_context_menu)
			_viewport_context_menu.queue_free()
		_viewport_context_menu = null
	if _radial_menu:
		if is_instance_valid(_radial_menu):
			_radial_menu.action_selected.disconnect(_on_radial_action)
		HFPluginOverlays.detach_viewport_overlay(self, _radial_menu)
		if is_instance_valid(_radial_menu):
			_radial_menu.queue_free()
		_radial_menu = null
	if _quick_property:
		if is_instance_valid(_quick_property):
			_quick_property.value_committed.disconnect(_on_quick_property_committed)
		HFPluginOverlays.detach_viewport_overlay(self, _quick_property)
		if is_instance_valid(_quick_property):
			_quick_property.queue_free()
		_quick_property = null
	HFPluginOverlays.free_viewport_drop_target(self)
	# Dropped last: detach_viewport_overlay reads it to know which of the two
	# parents each overlay went onto.
	_viewport_overlay_host = null
	var selection = EditorInterface.get_selection()
	if (
		selection
		and selection.is_connected(
			"selection_changed", Callable(self, "_on_editor_selection_changed")
		)
	):
		selection.disconnect("selection_changed", Callable(self, "_on_editor_selection_changed"))
	if _tool_registry:
		_tool_registry.keep_settings_in(null)
	_tool_registry = null
	if _user_prefs and _user_prefs.get_pref("note_author", "") != DraftEntityType.last_note_author:
		_user_prefs.set_pref("note_author", DraftEntityType.last_note_author)
		_user_prefs.save()
	_ensure_brush_stamp().disarm()
	set_process(false)
	HFTranslationType.unload()
	# Last: a crash while closing leaves the journal too.
	HFPluginCrashJournalType.teardown(self)


## The Test tab's Agent Bridge box. HFPluginMcp starts or stops the listener.
func _on_mcp_enable_toggled(enabled: bool) -> void:
	HFPluginMcpType.set_enabled(self, enabled)


## The listener's state, shown on the panel.
func _on_mcp_state_changed(state: int, detail: String) -> void:
	HFPluginMcpType.show_state(self, state, detail)


## What the agent's last command did, shown on the panel.
func _on_mcp_command_finished(method: String, ok: bool, code: String, ms: int) -> void:
	HFPluginCrashJournalType.note_bridge(self, method, ok, code)
	HFPluginMcpType.show_last(self, method, ok, code, ms)


## What the agent changed, outlined for a moment, and what the panel's Last line
## selects (#1653).
var _agent_highlight = null
var _mcp_last_changed: Dictionary = {}


func _on_mcp_last_pressed() -> void:
	HFPluginMcpType.select_last_changed(self, _mcp_last_changed)


## Routed from the Console's status rows and header buttons. Every action is
## carried out by a handler that already exists on the dock — see
## HFPluginConsole.handle_action.
func _on_console_action(action_id: String) -> void:
	HFPluginConsoleType.handle_action(self, action_id)


## The dock's Compare With... picked a file.
func _on_compare_requested(path: String) -> void:
	HFPluginCompareType.start(self, path)


## The viewport lamp was clicked.
func _on_console_requested() -> void:
	HFPluginConsoleType.open_console(self)


# HammerForge is a bottom panel, not a main screen. It used to sit in the top
# switcher beside 2D, 3D and Script, which meant leaving the 3D view to read a
# status board — and Godot switches to a plugin's main screen the moment that
# plugin handles the selected object, so the Console kept stealing focus from
# the viewport (#592). The bottom panel row is where a diagnostic readout
# belongs: beside the work, not instead of it.


func _has_main_screen() -> bool:
	return false


func _get_plugin_name() -> String:
	return "HammerForge Next"


func _reapply_console_icons() -> void:
	if is_inside_tree():
		HFPluginConsoleType.apply_icons(self)


func _on_editor_theme_changed() -> void:
	if not base_control:
		return
	if console_panel and is_instance_valid(console_panel):
		console_panel.set_theme_source(base_control)
	# The editor rebuilds its tab bars around a theme change, dropping icons
	# that were set from outside it.
	HFPluginConsoleType.apply_icons(self)
	if dock:
		dock.theme = base_control.theme
		dock.apply_editor_styles(base_control)
	if _bottom_workspace and is_instance_valid(_bottom_workspace):
		_bottom_workspace.theme = base_control.theme
		_bottom_workspace.refresh_theme(base_control)
	for mod_id in _popped_windows.keys():
		var entry: Dictionary = _popped_windows[mod_id]
		var win: Window = entry.get("window")
		var bg_p: PanelContainer = entry.get("bg_panel")
		var hdr_p: PanelContainer = entry.get("header_panel")
		if win and is_instance_valid(win) and bg_p and hdr_p:
			_apply_floating_window_theme(win, bg_p, hdr_p)
	if _build_left_rail and is_instance_valid(_build_left_rail):
		_build_left_rail.theme = base_control.theme if base_control else null
		if _build_left_rail.has_method("refresh_theme_colors"):
			_build_left_rail.refresh_theme_colors(base_control)
	if hud:
		hud.theme = base_control.theme
	if _context_toolbar:
		_context_toolbar.theme = base_control.theme
		if _context_toolbar.has_method("refresh_theme_colors"):
			_context_toolbar.refresh_theme_colors(base_control)
	if _viewport_corner_bar and is_instance_valid(_viewport_corner_bar):
		_viewport_corner_bar.theme = base_control.theme
		if _viewport_corner_bar.has_method("refresh_theme_colors"):
			_viewport_corner_bar.refresh_theme_colors(base_control)
	if _quick_place_popup and is_instance_valid(_quick_place_popup):
		_quick_place_popup.theme = base_control.theme
		if _quick_place_popup.has_method("refresh_theme_colors"):
			_quick_place_popup.refresh_theme_colors(base_control)
	if _viewport_toast and is_instance_valid(_viewport_toast):
		_viewport_toast.theme = base_control.theme
		if _viewport_toast.has_method("refresh_theme_colors"):
			_viewport_toast.refresh_theme_colors(base_control)
	if _hotkey_palette:
		_hotkey_palette.theme = base_control.theme
		if _hotkey_palette.has_method("refresh_theme_colors"):
			_hotkey_palette.refresh_theme_colors()
	if _coach_marks:
		_coach_marks.theme = base_control.theme
		if _coach_marks.has_method("refresh_theme_colors"):
			_coach_marks.refresh_theme_colors()
	if _operation_replay:
		_operation_replay.theme = base_control.theme
		if _operation_replay.has_method("refresh_theme_colors"):
			_operation_replay.refresh_theme_colors()
	if _viewport_context_menu:
		_viewport_context_menu.theme = base_control.theme
	if _radial_menu:
		_radial_menu.theme = base_control.theme
	if _quick_property:
		_quick_property.theme = base_control.theme
		if _quick_property.has_method("refresh_theme_colors"):
			_quick_property.refresh_theme_colors()


func _setup_build_sidebar() -> void:
	if _build_left_rail != null and is_instance_valid(_build_left_rail):
		return
	if dock == null or not is_instance_valid(dock):
		return
	var content: Control = dock.detach_build_tab()
	if content == null:
		return
	var rail := HFBuildLeftRailType.new()
	HFTranslationType.adopt(rail)
	if base_control:
		rail.theme = base_control.theme
	rail.setup(self, base_control)
	rail.attach_content(content)
	dock._build_sidebar = rail
	_build_left_rail = rail
	HFPluginOverlays.attach_viewport_overlay(self, _build_left_rail)


func _teardown_build_sidebar() -> void:
	if dock and is_instance_valid(dock):
		dock._build_sidebar = null
	if _build_left_rail and is_instance_valid(_build_left_rail):
		HFPluginOverlays.detach_viewport_overlay(self, _build_left_rail)
		_build_left_rail.queue_free()
	_build_left_rail = null


func _open_build_popover() -> void:
	if _build_left_rail and is_instance_valid(_build_left_rail) and _build_left_rail.has_method("open_build_popover"):
		_build_left_rail.open_build_popover()


func show_viewport_toast(message: String, level: int = 0) -> bool:
	if _viewport_toast == null or not is_instance_valid(_viewport_toast):
		return false
	if _viewport_overlay_host == null or not is_instance_valid(_viewport_overlay_host):
		return false
	_viewport_toast.show_toast(message, level)
	HFPluginOverlays.refresh_viewport_overlay_placement(self)
	return true


func _on_hud_visibility_changed(visible: bool) -> void:
	if hud:
		hud.visible = visible


func _update_hud_context() -> void:
	HFPluginHud.update_hud_context(self)


func _update_context_toolbar_state(root: Node, tool_id: int) -> void:
	HFPluginHud.update_context_toolbar_state(self, root, tool_id)


## Deprecated compatibility seam retained for older source-contract tests and
## downstream integrations. Visible EditorSelection state is authoritative;
## an empty native selection must never leave a hidden HammerForge selection.
static func should_suppress_empty_selection(
	_incoming_nodes: Array, _current_hf_selection: Array
) -> bool:
	# Deprecated compatibility helper. EditorSelection is now authoritative;
	# retaining a hidden cache after a visible deselect is unsafe and surprising.
	return false


static func power_user_overlay_unavailable_message() -> String:
	return POWER_USER_OVERLAYS_HINT


static func should_install_power_user_overlays(prefs) -> bool:
	if prefs == null:
		return false
	if prefs.has_method("is_power_user_overlays_enabled"):
		return bool(prefs.is_power_user_overlays_enabled())
	return bool(prefs.get_pref("power_user_overlays", false))


func _toast_power_user_overlay_hint() -> void:
	if dock and dock.has_method("show_toast"):
		dock.show_toast(power_user_overlay_unavailable_message(), 0)


func _on_dock_power_user_overlays_changed(enabled: bool) -> void:
	if enabled:
		_install_power_user_overlays()
	else:
		_teardown_power_user_overlays()


func _install_power_user_overlays() -> void:
	HFPluginOverlays.install_power_user_overlays(self)


func _teardown_power_user_overlays() -> void:
	HFPluginOverlays.teardown_power_user_overlays(self)


func _on_editor_selection_changed() -> void:
	_ensure_selection_readout().queue_refresh()
	HFPluginSelectionState.on_editor_selection_changed(self)
	HFPluginRunType.on_selection_changed(self)
	if dock and is_instance_valid(dock) and dock.has_method("refresh_selected_object_inspector"):
		var sel := get_editor_interface().get_selection() if Engine.is_editor_hint() else null
		var primary: Node = null
		if sel:
			var nodes := sel.get_selected_nodes()
			if not nodes.is_empty():
				primary = nodes[0]
		dock.refresh_selected_object_inspector(primary)


static func should_handle_editor_object(object: Object) -> bool:
	if not object or not (object is Node):
		return false
	if object is LevelRootType or object is DraftBrush or object is DraftEntityType:
		return true
	var current := (object as Node).get_parent()
	while current:
		if current is LevelRootType:
			return current.has_method("is_entity_node") and current.is_entity_node(object)
		current = current.get_parent()
	return false


## Viewport Select captures its modifier contract at LMB-down. Scene-tree
## selection has no equivalent callback payload, so sample its standard
## multi-selection modifiers while the synchronous selection_changed signal is
## being delivered. An ambient Ctrl key must never reinterpret a native
## viewport press that HammerForge already recorded as unmodified.
static func group_removal_requested(
	native_session_active: bool,
	native_additive: bool,
	native_toggle: bool,
	shift_pressed: bool,
	ctrl_pressed: bool,
	meta_pressed: bool,
) -> bool:
	if native_session_active:
		return native_additive or native_toggle
	return shift_pressed or ctrl_pressed or meta_pressed


## Always false, and it stays false now that HammerForge has no main screen at
## all. Godot resolves the pair in EditorData::get_handling_main_editor(): a
## plugin that has a main screen and handles the selected object becomes the
## main screen. That loop runs the plugin list backwards so an addon beats the
## built-in editors, so claiming a DraftBrush here threw the user off the 3D
## view and onto the Console on every brush click (#592).
##
## Refusing costs nothing. Viewport input comes from the force-forwarding lists
## set up in _enter_tree(), which Node3DEditorViewport dispatches separately
## from the handled-object list, so _forward_3d_gui_input() is unaffected. The
## only other thing a true here bought was _edit(), and that is now
## sync_active_root_from_selection() driven off selection_changed.
func _handles(_object: Object) -> bool:
	return false


## Point active_root at the LevelRoot that owns the current selection. This is
## what _edit() used to do, moved onto EditorSelection so the plugin never has
## to claim the objects it draws for.
func sync_active_root_from_selection(nodes: Array) -> void:
	var root := resolve_active_root_for_selection(nodes)
	if root:
		active_root = root
		_ensure_brush_change_tracker().ensure_root(root)
		_watch_face_selection_root()
		return
	# Don't null active_root — keep the previous root alive as long as it still
	# exists in the scene. This prevents losing the dock/3D connection when the
	# user clicks a Camera, Light, or other non-LevelRoot node.
	if active_root and is_instance_valid(active_root) and active_root.is_inside_tree():
		_watch_face_selection_root()
		return
	active_root = null
	_ensure_brush_change_tracker().reset()
	_watch_face_selection_root()


## The LevelRoot a selection should make active, or null to keep the current
## one. Only nodes this plugin owns may retarget it, which is the same bar
## _handles() used to set before Godot stopped asking.
static func resolve_active_root_for_selection(nodes: Array) -> Node:
	for node in nodes:
		if not is_instance_valid(node) or not should_handle_editor_object(node):
			continue
		var root := level_root_from_node(node as Node)
		if root:
			return root
	return null


## Whether a first Draw click may create a level in the open scene (#932).
func _edited_scene_awaits_a_level() -> bool:
	return HFPluginViewportInput.scene_awaits_a_level(EditorInterface.get_edited_scene_root())


## A Draw click in a scene with no level points at the dock's banner, once per
## scene, rather than doing nothing without a word.
func _hint_create_level_from_banner() -> void:
	var scene := EditorInterface.get_edited_scene_root()
	var scene_id := scene.get_instance_id() if scene else 0
	if scene_id == 0 or scene_id == _no_level_hint_scene_id:
		return
	_no_level_hint_scene_id = scene_id
	if dock:
		dock.show_toast(
			"This scene has no HammerForge level. Use Create Starter or Create Empty in the dock.",
			0
		)


## Passive viewport input must not create scene content.  Keep this predicate
## side-effect free so its input-ownership contract can be regression tested.
static func should_create_root_for_viewport_input(
	event: InputEvent, tool_id: int, paint_mode: bool
) -> bool:
	return HFPluginViewportInput.should_create_root(event, tool_id, paint_mode)


## Clicking outside a quick-property editor protects against accidental LMB
## edits. RMB continues to the active gesture owner; other navigation passes.
static func classify_quick_property_dismiss(event: InputEventMouseButton) -> int:
	return HFPluginViewportInput.classify_quick_property_dismiss(event)


## A live LMB paint stroke keeps pointer ownership until LMB release. Starting
## native camera look midway through the stroke would paint while the view moves.
static func should_block_rmb_during_paint_stroke(
	surface_painting: bool,
	floor_painting: bool,
	displacement_painting: bool,
	left_button_held: bool
) -> bool:
	return HFPluginViewportInput.should_block_rmb_during_paint_stroke(
		surface_painting, floor_painting, displacement_painting, left_button_held
	)


static func is_lmb_release_recovery_motion(event: InputEvent) -> bool:
	return HFPluginViewportInput.is_lmb_release_recovery_motion(event)


func _forward_3d_gui_input(camera: Camera3D, event: InputEvent) -> int:
	HFPluginSnapFeedback.begin(self, event)
	var answer := HFPluginViewportInput.handle(self, camera, event)
	HFPluginSnapFeedback.end(self, event)
	return answer


func _should_start_disp_paint(event: InputEvent, root: Node, cam: Camera3D) -> bool:
	return HFPluginPaintInput.should_start_displacement(self, event, root, cam)


func _handle_disp_paint_input(event: InputEvent, root: Node, cam: Camera3D, pos: Vector2) -> int:
	return HFPluginPaintInput.handle_displacement(self, event, root, cam, pos)


func _commit_disp_paint_undo(root: Node) -> void:
	HFPluginPaintInput.commit_displacement_undo(self, root)


func _commit_floor_paint_undo(root: Node) -> void:
	HFPluginPaintInput.commit_floor_paint_undo(self, root)


func _begin_floor_paint_raise(root: Node) -> bool:
	return HFPluginPaintInput.begin_floor_paint_raise(self, root, last_3d_mouse_pos.y)


func _stamp_floor_paint_room(root: Node) -> bool:
	return HFPluginPaintInput.stamp_floor_paint_room(self, root)


func _confirm_floor_paint_connector(root: Node) -> bool:
	return HFPluginPaintInput.confirm_floor_paint_connector(self, root)


func _on_paint_options_changed() -> void:
	var root = active_root if active_root else _get_level_root()
	if root and root.get("paint_tool") and dock:
		root.paint_tool.inference = (
			preload("paint/hf_inference_engine.gd").new()
			if dock.get_paint_inference_enabled()
			else null
		)
		root.paint_tool.mirror_x_enabled = dock.get_paint_mirror_x_enabled()
		root.paint_tool.mirror_z_enabled = dock.get_paint_mirror_z_enabled()
	_update_hud_context()
	_update_paint_overlay(root)


func _on_paint_raise_requested() -> void:
	var root = active_root if active_root else _get_level_root()
	if root:
		_begin_floor_paint_raise(root)


func _on_paint_room_requested() -> void:
	var root = active_root if active_root else _get_level_root()
	if root:
		_stamp_floor_paint_room(root)


func _on_paint_connector_confirm_requested() -> void:
	var root = active_root if active_root else _get_level_root()
	if root:
		_confirm_floor_paint_connector(root)


func _handle_paint_input(event: InputEvent, root: Node, cam: Camera3D, pos: Vector2) -> int:
	return HFPluginPaintInput.handle_paint(self, event, root, cam, pos)


## The way an arrow or Page key moves the selection: along the world axis
## nearest its direction in the view it was pressed in, unless the mapper keeps
## the fixed mapping (#1716). On a turned grid, its axes (#1893).
func _get_nudge_direction(keycode: int) -> Vector3:
	var follow := _user_prefs == null or bool(_user_prefs.get_pref("nudge_follows_view", true))
	var root = _get_level_root()
	var grid = root.get("grid_system") if root else null
	var turn: Basis = grid.grid_frame().basis if grid else Basis.IDENTITY
	return HFViewAxes.nudge_direction(keycode, last_3d_camera if follow else null, turn)


## The last move, as the HUD shows it for a moment: [text, when].
var _nudge_readout: Array = []


## Show a move on the HUD for a moment, as "+Y 0.25 m".
func read_out_move(text: String) -> void:
	_nudge_readout = [text, Time.get_ticks_msec()]


func _handle_numeric_input(event: InputEventKey, root: Node) -> int:
	return HFPluginNumericInput.handle(self, event, root)


func _cancel_selection_gesture() -> bool:
	var gesture = _ensure_selection_runtime_state()
	var was_active: bool = bool(gesture.is_active())
	gesture.reset()
	_reset_native_selection_session()
	_marquee_overlay_origin = Vector2.ZERO
	_update_marquee_overlay(Vector2.ZERO, Vector2.ZERO, false)
	return was_active


## Tool scripts can be hot-reloaded onto the existing EditorPlugin instance.
## Godot does not guarantee that newly-added object initializers have run on
## that instance, so selection ownership repairs itself before every entry
## point rather than failing halfway through a pointer gesture.
func _ensure_selection_runtime_state():
	if _selection_gesture == null:
		_selection_gesture = HFSelectionGestureType.new()
	if _native_selection_before == null:
		_native_selection_before = []
	if _face_mode_saved_object_selection == null:
		_face_mode_saved_object_selection = []
	_ensure_brush_change_tracker()
	return _selection_gesture


func _ensure_brush_change_tracker():
	if _brush_change_tracker == null:
		_brush_change_tracker = HFBrushChangeTrackerType.new()
	return _brush_change_tracker


func _prime_managed_brush_tracker(root: Node = null) -> void:
	var target := root if root else (active_root if active_root else _get_level_root())
	if target:
		_ensure_brush_change_tracker().ensure_root(target)


func _ensure_face_selection_overlay():
	if _face_selection_overlay == null:
		_face_selection_overlay = HFFaceSelectionOverlayType.new()
	return _face_selection_overlay


func _ensure_pivot_marker():
	if _pivot_marker == null:
		_pivot_marker = HFPivotMarkerType.new()
	return _pivot_marker


## Mark the picked faces, and the picked pivot, of the level the plugin is editing
## now, and only those, and measure its selection.
func _watch_face_selection_root() -> void:
	var root: Node = active_root if active_root else _get_level_root()
	_ensure_face_selection_overlay().watch(root)
	_ensure_pivot_marker().watch(root)
	_ensure_selection_readout().watch(root)
	_ensure_texture_gizmo().watch(root)
	HFPluginOverlays.refresh_overlay_colors(self, root)


## A tab switch leaves active_root on the level that was in front until something
## else is selected, so the marks go by the scene now open instead. A pick armed
## on the scene that went is put away rather than left to catch a click here.
func _on_scene_changed(_scene_root: Node) -> void:
	HFPluginTransformTools.cancel_pivot_pick(self)
	_ensure_face_selection_overlay().watch(_get_level_root())
	_ensure_pivot_marker().watch(_get_level_root())
	_ensure_selection_readout().watch(_get_level_root())
	_ensure_texture_gizmo().watch(_get_level_root())
	# A stamp belongs to the level it was armed in.
	_ensure_brush_stamp().disarm()
	HFPluginOverlays.refresh_overlay_colors(self, _get_level_root())
	cancel_inset_tool()
	var cur_root := _get_level_root()
	if cur_root and is_instance_valid(cur_root) and cur_root.has_method("refresh_all_draft_brush_previews"):
		cur_root.call_deferred("refresh_all_draft_brush_previews")
	if dock and is_instance_valid(dock) and dock.has_method("_refresh_lightmap_targets"):
		dock.call_deferred("_refresh_lightmap_targets")


func _ensure_texture_gizmo():
	if _texture_gizmo == null:
		_texture_gizmo = HFTextureGizmoType.new()
	return _texture_gizmo


## Show the Texture Gizmo while its toggle is on and Face Select is open (#1420).
func _sync_texture_gizmo(_enabled := false) -> void:
	var gizmo = _ensure_texture_gizmo()
	gizmo.set_camera(last_3d_camera)
	gizmo.set_shown(
		dock != null and dock.is_face_select_mode_enabled() and dock.is_texture_gizmo_enabled()
	)


## A colour picked under Test > Settings > Colours, or a preset or Reset there.
func _on_overlay_colors_changed() -> void:
	HFPluginOverlays.apply_overlay_colors(self)


func _ensure_selection_readout():
	if _selection_readout == null:
		_selection_readout = HFSelectionReadoutType.new()
	return _selection_readout


func _ensure_brush_stamp():
	if _brush_stamp == null:
		_brush_stamp = HFPluginBrushStampType.new()
	return _brush_stamp


## What the readout measures: the selection, and whether it is vertices of it.
func _selection_readout_source() -> Dictionary:
	return {"nodes": hf_selection, "vertex_mode": _vertex_mode}


func _on_dock_selection_size_toggled(enabled: bool) -> void:
	_ensure_selection_readout().set_show_size(enabled)


## A place typed for the one selected vertex in the dock's Selection Info.
func _on_selection_narrow_requested(kind: String) -> void:
	var root := active_root if active_root else _get_level_root()
	if root:
		HFPluginSelectionCommands.narrow_selection(self, root, kind)


func _on_selection_vertex_typed(place: Vector3, local: bool) -> void:
	var root := active_root if active_root else _get_level_root()
	if root:
		HFPluginVertexOps.move_selected_vertex_to(self, root, place, local)
	# Measured now rather than next frame, so a refused place goes back at once.
	_ensure_selection_readout().refresh()


## Check the level's brushes for what Godot changed, once this frame is done.
## `full` looks at every brush, for a change nothing can narrow, such as one made
## while the editor was out of focus.
## Every surface that names a chord reads the keymap again: the dock, the HUD,
## the context toolbar and the command palette.
func _on_keymap_changed() -> void:
	if dock:
		dock.set_keymap(_keymap)
	if hud and hud.has_method("set_keymap"):
		hud.set_keymap(_keymap)
	if _context_toolbar:
		_context_toolbar.set_keymap(_keymap)
	if _hotkey_palette:
		_hotkey_palette.populate(_keymap)


func _queue_managed_brush_reconcile(full := false) -> void:
	_brush_reconcile_full = _brush_reconcile_full or full
	if _brush_reconcile_queued:
		return
	_brush_reconcile_queued = true
	call_deferred("_reconcile_managed_brush_changes")


func _reconcile_managed_brush_changes() -> void:
	_brush_reconcile_queued = false
	var full := _brush_reconcile_full or undo_redo_manager == null
	_brush_reconcile_full = false
	var root := active_root if active_root else _get_level_root()
	if root:
		var selection = EditorInterface.get_selection()
		var selected: Array = selection.get_selected_nodes() if selection else []
		_ensure_brush_change_tracker().reconcile_step(root, selected, full)
	else:
		_ensure_brush_change_tracker().reset()


## Tell the change check where the level's undo history now stands, so the check
## after this step looks at the brushes the step can have touched (#1619).
func _note_history_step(root: Node) -> void:
	if not undo_redo_manager or not root:
		return
	var history_id: int = undo_redo_manager.get_object_history_id(root)
	var history: UndoRedo = undo_redo_manager.get_history_undo_redo(history_id)
	if history:
		_ensure_brush_change_tracker().note_step(
			history.get_version(), history.has_redo(), history.get_current_action_name()
		)
		HFPluginCrashJournalType.note_step(self, root, history)


func _begin_native_selection_session(selected_nodes: Array, additive: bool, toggle: bool) -> void:
	_ensure_selection_runtime_state()
	_prime_managed_brush_tracker()
	_native_selection_active = true
	_native_selection_before = selected_nodes.duplicate()
	_native_selection_additive = additive
	_native_selection_toggle = toggle


func _reset_native_selection_session() -> void:
	_ensure_selection_runtime_state()
	_native_selection_active = false
	_native_selection_before.clear()
	_native_selection_additive = false
	_native_selection_toggle = false


func _brush_gizmo_action_active() -> bool:
	return (
		brush_gizmo_plugin != null
		and brush_gizmo_plugin.has_method("is_handle_action_active")
		and bool(brush_gizmo_plugin.call("is_handle_action_active"))
	)


func _on_brush_gizmo_action_started(
	_gizmo: Variant = null, _handle_id: int = -1, _secondary: bool = false
) -> void:
	_ensure_selection_runtime_state().claim_native_gizmo()
	_update_marquee_overlay(Vector2.ZERO, Vector2.ZERO, false)
	var root := active_root if active_root else _get_level_root()
	if root:
		root.clear_hover()


func _on_brush_gizmo_action_finished(_cancelled: bool = false) -> void:
	_cancel_selection_gesture()


func _prepare_tool_transition(
	root: Node, notify_user: bool = true, settle_custom_gizmo: bool = true
) -> void:
	cancel_object_stamp()
	cancel_inset_tool()
	HFPluginToolModes.prepare_transition(self, root, notify_user, settle_custom_gizmo)


func is_inset_tool_active() -> bool:
	return _inset_tool != null and _inset_tool.active


func start_inset_tool(root: Node3D) -> void:
	if root == null:
		return
	var sel: Dictionary = root.get("face_selection") if root.get("face_selection") is Dictionary else {}
	if sel.is_empty():
		if dock:
			dock.show_toast(HFTranslationType.t("Select a face first to Inset"), 1)
		return
	var target_bid := ""
	var target_fi := -1
	for k in sel.keys():
		var arr: Array = sel[k]
		if not arr.is_empty():
			target_bid = str(k)
			target_fi = int(arr[0])
			break
	var brush = root._find_brush_by_id(target_bid) if root.has_method("_find_brush_by_id") else null
	if brush == null:
		if dock:
			dock.show_toast(HFTranslationType.t("Select a face first to Inset"), 1)
		return
	if _inset_tool == null:
		_inset_tool = HFPluginInsetToolType.new()
	_inset_tool.start(self, root, brush, target_fi, last_3d_camera, last_3d_mouse_pos)


func cancel_inset_tool() -> void:
	if _inset_tool != null:
		_inset_tool.cancel(self)


func set_inset_split_convex(val: bool) -> void:
	if _inset_tool == null:
		_inset_tool = HFPluginInsetToolType.new()
	_inset_tool.split_convex_recess = val
	if _inset_tool.active:
		_inset_tool._redraw_preview()
		_update_hud_context()


func is_object_stamp_active() -> bool:
	return not _stamp_object_data.is_empty()


func start_object_stamp(data: Dictionary) -> void:
	if data.is_empty():
		cancel_object_stamp()
		return
	var root = active_root if active_root else _get_level_root()
	HFPluginToolModes.prepare_transition(self, root, false, true)
	_close_face_select_mode()
	if _vertex_mode and root:
		_toggle_vertex_mode(root)
	_stamp_object_data = data.duplicate(true)
	_stamp_yaw_deg = 0.0
	_update_hud_context()


func cancel_object_stamp() -> void:
	_clear_drag_preview()
	if _stamp_object_data.is_empty():
		return
	_stamp_object_data = {}
	_update_hud_context()


func rotate_object_stamp(delta_deg: float = 90.0) -> void:
	if _stamp_object_data.is_empty():
		return
	_stamp_yaw_deg = fmod(_stamp_yaw_deg + delta_deg, 360.0)
	if _stamp_yaw_deg < 0.0:
		_stamp_yaw_deg += 360.0
	_update_hud_context()
	_update_stamp_ghost_preview(last_3d_mouse_pos)


func _ensure_drag_preview() -> HFViewportDragPreviewType:
	if _drag_preview == null:
		_drag_preview = HFViewportDragPreviewType.new()
	return _drag_preview


func _update_material_drag_preview(screen_pos: Vector2, data: Variant) -> void:
	var root = active_root if active_root else _get_level_root()
	if root:
		_ensure_drag_preview().update_material_hover(self, root, screen_pos, data)


func _update_object_drag_preview(screen_pos: Vector2, data: Dictionary) -> void:
	var root = active_root if active_root else _get_level_root()
	if root:
		_ensure_drag_preview().update_object_ghost(self, root, screen_pos, data, get_object_stamp_options())


func _update_stamp_ghost_preview(screen_pos: Vector2) -> void:
	if _stamp_object_data.is_empty():
		return
	var root = active_root if active_root else _get_level_root()
	if root:
		_ensure_drag_preview().update_object_ghost(self, root, screen_pos, _stamp_object_data, get_object_stamp_options())


func _clear_drag_preview() -> void:
	if _drag_preview != null:
		_drag_preview.clear()


func set_stamp_option(key: String, value: bool) -> void:
	match key:
		"continuous":
			_stamp_continuous = value
		"align_normal":
			_stamp_align_normal = value
		"random_yaw":
			_stamp_random_yaw = value
	_update_hud_context()


func get_object_stamp_options() -> Dictionary:
	return {
		"continuous": _stamp_continuous,
		"align_normal": _stamp_align_normal,
		"random_yaw": _stamp_random_yaw,
		"yaw_deg": _stamp_yaw_deg,
	}


func _deactivate_external_tool() -> void:
	HFPluginToolModes.deactivate_external(self)


func _activate_external_tool(tool_id: int, root: Node) -> void:
	HFPluginToolModes.activate_external(self, tool_id, root)


func _on_builtin_tool_changed() -> void:
	HFPluginToolModes.on_builtin_tool_changed(self)


func _on_vertex_mode_toggled(enabled: bool) -> void:
	HFPluginToolModes.on_vertex_mode_toggled(self, enabled)


func _on_face_select_mode_toggled(enabled: bool) -> void:
	HFPluginToolModes.on_face_select_mode_toggled(self, enabled)
	_sync_texture_gizmo()


## The HUD line and the marquee's colour say whether X-ray is on.
func _on_face_xray_toggled(_enabled: bool) -> void:
	_update_hud_context()
	if is_inside_tree():
		update_overlays()


func _close_face_select_mode(message: String = "") -> bool:
	return HFPluginToolModes.close_face_select(self, message)


func _on_dock_selection_clear() -> void:
	hf_selection.clear()


func _on_dock_grid_snap_applied(value: float) -> void:
	if hud and hud.has_method("update_grid_snap"):
		hud.update_grid_snap(value)
	_update_hud_context()


## Vertex editing is entered from Select, but its move operation still needs the
## same X/Y/Z constraints as the construction tools.
static func axis_lock_shortcuts_available(tool_id: int, vertex_mode: bool) -> bool:
	return tool_id != 1 or vertex_mode


## The palette currently derives axis availability from its tool context. Use a
## distinct modal context for vertex editing without misreporting Select to the
## context toolbar or changing the user's selected tool.
static func hotkey_palette_tool_context(tool_id: int, vertex_mode: bool) -> int:
	return -1 if tool_id == 1 and vertex_mode else tool_id


static func is_canceled_vertex_drag_release(event: InputEvent) -> bool:
	if not event is InputEventMouseButton:
		return false
	var mouse_event := event as InputEventMouseButton
	return (
		mouse_event.button_index == MOUSE_BUTTON_LEFT
		and not mouse_event.pressed
		and mouse_event.canceled
	)


func _handle_keyboard_input(
	event: InputEventKey, root: Node, tool_id: int, paint_mode: bool
) -> int:
	return HFPluginInputRouter.handle_keyboard(self, event, root, tool_id, paint_mode)


## RMB belongs to Godot camera navigation unless HammerForge currently owns a
## transient gesture.  Persistent modes such as vertex editing are not enough.
static func has_cancelable_rmb_gesture(input_state: Variant, marquee_active: bool) -> bool:
	if marquee_active:
		return true
	return input_state != null and (input_state.is_dragging() or input_state.is_extruding())


func _finish_stale_paint_strokes(root: Node, input_state: Variant, paint_tool: Variant) -> bool:
	return HFPluginGestureRecovery.finish_stale_paint_strokes(self, root, input_state, paint_tool)


func _recover_stale_lmb_gestures(root: Node) -> void:
	HFPluginGestureRecovery.recover_stale_lmb_gestures(self, root)


func _handle_rmb_cancel(root: Node, _tool_id: int, event: InputEventMouseButton) -> int:
	return HFPluginGestureRecovery.handle_rmb_cancel(self, root, event)


func _show_viewport_context_menu(root: Node, tool_id: int) -> void:
	HFPluginOverlays.show_viewport_context_menu(self, root, tool_id)


func _get_current_overlay_mouse_pos() -> Vector2:
	return last_3d_mouse_pos


func _handle_select_mouse(
	event: InputEventMouseButton,
	root: Node,
	cam: Camera3D,
	pos: Vector2,
	paint_mode: bool,
) -> int:
	return HFPluginSelectionInput.handle_press(self, event, root, cam, pos, paint_mode)


static func custom_selection_release_result(face_selection: bool) -> int:
	return HFPluginSelectionInput.custom_release_result(face_selection)


func _selection_contains_native_node(nodes: Array, root: Node) -> bool:
	for candidate in nodes:
		if not is_instance_valid(candidate) or not (candidate is Node):
			continue
		var hf_owner := _hammerforge_selection_owner(candidate as Node, root)
		if hf_owner is DraftBrush or hf_owner is DraftEntityType:
			continue
		if root and root.has_method("is_entity_node") and root.is_entity_node(hf_owner):
			continue
		return true
	return false


func _handle_active_selection_input(
	event: InputEvent, root: Node, cam: Camera3D, pos: Vector2
) -> int:
	return HFPluginSelectionInput.handle_active(self, event, root, cam, pos)


func _handle_extrude_mouse(
	event: InputEventMouseButton, root: Node, cam: Camera3D, pos: Vector2
) -> int:
	return HFPluginPointerTools.handle_extrude(self, event, root, cam, pos)


func _handle_draw_mouse(
	event: InputEventMouseButton, root: Node, cam: Camera3D, pos: Vector2
) -> int:
	return HFPluginPointerTools.handle_draw(self, event, root, cam, pos)


func _handle_mouse_motion(
	event: InputEventMouseMotion,
	root: Node,
	cam: Camera3D,
	pos: Vector2,
	tool_id: int,
) -> int:
	return HFPluginPointerTools.handle_motion(self, event, root, cam, pos, tool_id)


# ---------------------------------------------------------------------------
# Vertex editing mode
# ---------------------------------------------------------------------------


func _toggle_vertex_mode(root: Node) -> void:
	HFPluginVertexOps.toggle_mode(self, root)
	if not _vertex_mode:
		_sync_vertex_gizmo_visibility(false)
		_apply_godot_object_mode(_preferred_godot_object_mode)
	_ensure_selection_readout().queue_refresh()


var _preferred_godot_object_mode: int = 1  # 0 = Select (V, no gizmo), 1 = Transform (Q, combined gizmo) or Move (W) on Godot <=4.5
var _cached_godot_3d_mode_btns: Array = []


static func _find_node3d_editor(root_ctrl: Node) -> Node:
	if root_ctrl == null:
		return null
	var stack: Array = [root_ctrl]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur.get_class() == "Node3DEditor" or cur.name.begins_with("Node3DEditor"):
			return cur
		for ch in cur.get_children(true):
			stack.append(ch)
	return null


static func _button_matches_shortcut_key(btn: Button, key: int) -> bool:
	if btn == null or btn.shortcut == null:
		return false
	for ev in btn.shortcut.events:
		if ev is InputEventKey:
			var kev := ev as InputEventKey
			if (
				(kev.keycode == key or kev.physical_keycode == key)
				and not kev.ctrl_pressed
				and not kev.alt_pressed
				and not kev.shift_pressed
			):
				return true
	return false


static func _resolve_godot_3d_mode_buttons_in(search_root: Node, base: Control = null) -> Array:
	if search_root == null:
		return []
	var editor_3d: Node = _find_node3d_editor(search_root)
	if editor_3d == null:
		editor_3d = search_root
	var icon_select: Texture2D = (
		base.get_theme_icon("ToolSelect", "EditorIcons")
		if (base and base.has_theme_icon("ToolSelect", "EditorIcons"))
		else null
	)
	var icon_transform: Texture2D = (
		base.get_theme_icon("ToolTransform", "EditorIcons")
		if (base and base.has_theme_icon("ToolTransform", "EditorIcons"))
		else null
	)
	var icon_move: Texture2D = (
		base.get_theme_icon("ToolMove", "EditorIcons")
		if (base and base.has_theme_icon("ToolMove", "EditorIcons"))
		else null
	)
	var stack: Array = [editor_3d]
	var select_btn: Button = null
	var transform_btn: Button = null
	var move_btn: Button = null
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is Button and (cur as Button).toggle_mode:
			var btn := cur as Button
			var tip := btn.tooltip_text.to_lower()
			if (
				select_btn == null
				and (
					_button_matches_shortcut_key(btn, KEY_V)
					or (icon_select != null and btn.icon == icon_select)
					or tip.contains("select mode")
					or tip.contains("选择模式")
				)
			):
				select_btn = btn
			elif (
				transform_btn == null
				and (
					_button_matches_shortcut_key(btn, KEY_Q)
					or (icon_transform != null and btn.icon == icon_transform)
					or tip.contains("transform mode")
					or tip.contains("变换模式")
				)
			):
				transform_btn = btn
			elif (
				move_btn == null
				and (
					_button_matches_shortcut_key(btn, KEY_W)
					or (icon_move != null and btn.icon == icon_move)
					or tip.contains("move mode")
					or tip.contains("移动模式")
				)
			):
				move_btn = btn
		for ch in cur.get_children(true):
			stack.append(ch)
	if select_btn != null and transform_btn != null and select_btn != transform_btn:
		return [select_btn, transform_btn]
	if select_btn != null and move_btn != null and select_btn != move_btn:
		return [select_btn, move_btn]
	return []


func _resolve_godot_3d_mode_buttons() -> Array:
	if not Engine.is_editor_hint():
		return []
	if _cached_godot_3d_mode_btns.size() == 2:
		var ok := true
		for b in _cached_godot_3d_mode_btns:
			if not (b is Button and is_instance_valid(b) and (b as Button).is_inside_tree()):
				ok = false
				break
		if ok:
			return _cached_godot_3d_mode_btns
	var main_screen: Control = EditorInterface.get_editor_main_screen()
	var base := EditorInterface.get_base_control()
	var found := _resolve_godot_3d_mode_buttons_in(main_screen, base)
	if found.is_empty() and base != null:
		found = _resolve_godot_3d_mode_buttons_in(base, base)
	if found.size() == 2:
		_cached_godot_3d_mode_btns = found
		return _cached_godot_3d_mode_btns
	return []


func _sync_preferred_godot_object_mode() -> void:
	var btns := _resolve_godot_3d_mode_buttons()
	if btns.size() == 2:
		if (btns[1] as Button).button_pressed:
			_preferred_godot_object_mode = 1
		elif (btns[0] as Button).button_pressed:
			_preferred_godot_object_mode = 0


static func _press_godot_mode_button(btn: Button) -> void:
	if btn == null or not is_instance_valid(btn):
		return
	btn.set_pressed_no_signal(true)
	btn.pressed.emit()


func _apply_godot_object_mode(mode_idx: int) -> void:
	_preferred_godot_object_mode = clampi(mode_idx, 0, 1)
	var btns := _resolve_godot_3d_mode_buttons()
	if btns.size() == 2:
		_press_godot_mode_button(btns[_preferred_godot_object_mode] as Button)


func _set_godot_3d_mode_temporary(mode_idx: int) -> void:
	var btns := _resolve_godot_3d_mode_buttons()
	if btns.size() == 2:
		_press_godot_mode_button(btns[clampi(mode_idx, 0, 1)] as Button)


func _sync_vertex_gizmo_visibility(hide_handles: bool) -> void:
	if brush_gizmo_plugin != null and "vertex_edit_hide_handles" in brush_gizmo_plugin:
		brush_gizmo_plugin.set("vertex_edit_hide_handles", hide_handles)
	var seen: Dictionary = {}
	for node in hf_selection:
		if is_instance_valid(node) and node is Node3D:
			var id: int = node.get_instance_id()
			if not seen.has(id):
				seen[id] = true
				(node as Node3D).update_gizmos()
	if Engine.is_editor_hint():
		var ei := EditorInterface.get_selection()
		if ei != null:
			for node in ei.get_selected_nodes():
				if is_instance_valid(node) and node is Node3D:
					var id: int = node.get_instance_id()
					if not seen.has(id):
						seen[id] = true
						(node as Node3D).update_gizmos()


func set_edit_submode(
	mode_name: String, root: Node = null, toggle_native_if_already_object: bool = false
) -> void:
	if root == null:
		root = active_root if active_root else _get_level_root()
	if has_method("cancel_object_stamp"):
		cancel_object_stamp()
	var already_object := (
		not _vertex_mode
		and (_blend_paint_tool == null or not bool(_blend_paint_tool.active))
		and (dock == null or (not dock.is_face_select_mode_enabled() and dock.get_tool() == 1))
	)
	if already_object and mode_name != "object":
		_sync_preferred_godot_object_mode()
	if mode_name != "blend_paint" and _blend_paint_tool != null and bool(_blend_paint_tool.active):
		_blend_paint_tool.set_active(false, root, self)
	match mode_name:
		"object":
			if already_object and toggle_native_if_already_object:
				_sync_preferred_godot_object_mode()
				_apply_godot_object_mode(1 - _preferred_godot_object_mode)
				_update_hud_context()
				return
			HFPluginToolModes.close_face_select(self)
			if _vertex_mode and root:
				_toggle_vertex_mode(root)
			_sync_vertex_gizmo_visibility(false)
			HFPluginToolModes.switch_to_tool(self, 1)
			_apply_godot_object_mode(_preferred_godot_object_mode)
		"vertex", "edge":
			_last_edit_submode = mode_name
			HFPluginToolModes.close_face_select(self)
			HFPluginToolModes.deactivate_external(self)
			if dock and dock.has_method("set_tool_button"):
				dock.set_tool_button(1, false)
			if not _vertex_mode and root:
				_toggle_vertex_mode(root)
			_set_godot_3d_mode_temporary(0)
			_sync_vertex_gizmo_visibility(true)
			if _vertex_mode and root and root.vertex_system:
				root.vertex_system.sub_mode = (
					root.vertex_system.VertexSubMode.EDGE
					if mode_name == "edge"
					else root.vertex_system.VertexSubMode.VERTEX
				)
				root.vertex_system.clear_selection()
				_update_vertex_overlay(root, last_3d_camera)
		"face":
			_last_edit_submode = "face"
			if _vertex_mode and root:
				_toggle_vertex_mode(root)
			_sync_vertex_gizmo_visibility(false)
			if dock and dock.face_select_mode:
				if not dock.face_select_mode.button_pressed:
					dock.face_select_mode.button_pressed = true
		"blend_paint":
			var already_blend := _blend_paint_tool != null and bool(_blend_paint_tool.active)
			if brush_gizmo_plugin != null and brush_gizmo_plugin.has_method("cancel_active_handle_action"):
				brush_gizmo_plugin.call("cancel_active_handle_action")
			HFPluginToolModes.close_face_select(self)
			HFPluginToolModes.deactivate_external(self)
			if _vertex_mode and root:
				_toggle_vertex_mode(root)
			_sync_vertex_gizmo_visibility(true)
			if dock and dock.has_method("set_tool_button"):
				dock.set_tool_button(1, false)
			_set_godot_3d_mode_temporary(0)
			if _blend_paint_tool == null:
				_blend_paint_tool = HFBlendPaintToolType.new()
			_blend_paint_tool.set_active(true, root, self)
			if not already_blend and dock:
				dock.show_toast(
					"Blend Paint: LMB paint · Shift erase · 1-4 channel · B/V/Esc exit", 0
				)
	_update_hud_context()


func _vertex_merge_selected(root: Node) -> void:
	HFPluginVertexOps.merge_selected(self, root)


func _vertex_split_selected_edge(root: Node) -> void:
	HFPluginVertexOps.split_selected_edge(self, root)


func _vertex_clip_to_convex(root: Node) -> void:
	HFPluginVertexOps.clip_to_convex(self, root)


func _handle_vertex_input(event: InputEvent, root: Node, cam: Camera3D, pos: Vector2) -> int:
	return HFPluginVertexInput.handle(self, event, root, cam, pos)


func _commit_vertex_move(root: Node, pre_drag_snapshots: Dictionary) -> void:
	HFPluginVertexOps.commit_move(self, root, pre_drag_snapshots)


func _update_vertex_overlay(root: Node, _cam: Camera3D) -> void:
	HFPluginOverlays.update_vertex_overlay(self, root)
	# Every vertex pick, drag step and edit redraws the overlay, and none of the
	# drag steps tags the brush.
	_ensure_selection_readout().queue_refresh()


func _clear_vertex_overlay() -> void:
	HFPluginOverlays.clear_vertex_overlay(self)


func _update_paint_overlay(root: Node) -> void:
	HFPluginOverlays.update_paint_overlay(self, root)


func _clear_paint_overlay() -> void:
	HFPluginOverlays.clear_paint_overlay(self)


func _shortcut_input(event: InputEvent) -> void:
	HFPluginShortcuts.handle(self, event)


## Retained because tests and downstream integrations call this by name.
static func should_yield_global_shortcut_to_focus(focus_owner: Control) -> bool:
	return HFPluginShortcuts.should_yield_to_focus(focus_owner)


func _cancel_escape_step(root: Node) -> bool:
	return HFPluginShortcuts.cancel_escape_step(self, root)


## Godot finishes native selection after _forward_3d_gui_input() returns. Do
## group normalization one deferred tick later so its exact gizmo and region
## hit-testing remains authoritative, then map internal visual children back to
## their HammerForge owner and apply grouped brushes as one selection unit.
func _finalize_native_selection(selection_before: Array, additive: bool, toggle: bool) -> void:
	HFPluginSelectionState.finalize_native_selection(self, selection_before, additive, toggle)


func _hammerforge_selection_owner(node: Node, root: Node) -> Node:
	return HFPluginSelectionState.normalize_managed_selection_owner(node, root)


static func normalize_managed_selection_owner(node: Node, root: Node) -> Node:
	return HFPluginSelectionState.normalize_managed_selection_owner(node, root)


static func expand_native_group_members(
	selection_before: Array, current_selection: Array, toggle: bool, groups: Dictionary
) -> Array:
	return HFPluginSelectionState.expand_native_group_members(
		selection_before, current_selection, toggle, groups
	)


func _apply_selection_list(nodes: Array, additive: bool, toggle: bool = false) -> void:
	HFPluginSelectionState.apply_selection_list(self, nodes, additive, toggle)


func _apply_hf_selection(selection: Object) -> void:
	HFPluginSelectionState.apply_hf_selection(self, selection)


func _reapply_selection_nodes(nodes: Array) -> void:
	var valid: Array = []
	for n in nodes:
		if is_instance_valid(n) and n is Node and (n as Node).is_inside_tree():
			valid.append(n)
	if valid.is_empty():
		return
	hf_selection = valid
	var ei := get_editor_interface()
	if ei:
		_apply_hf_selection(ei.get_selection())


static func classify_selection_scope(nodes: Array, root: Node) -> int:
	return HFPluginSelectionState.classify_selection_scope(nodes, root)


func _guard_hammerforge_shortcut(
	root: Node, brushes_only: bool, minimum_count: int, action_label: String
) -> int:
	return HFPluginSelectionState.guard_hammerforge_shortcut(
		self, root, brushes_only, minimum_count, action_label
	)


static func managed_surface_action_requirement(action: String) -> Dictionary:
	return HFPluginSelectionState.managed_surface_action_requirement(action)


func _managed_action_surface_allowed(root: Node, action: String) -> bool:
	return HFPluginSelectionState.managed_action_surface_allowed(self, root, action)


func _hammerforge_selection_nodes(root: Node, brushes_only: bool = false) -> Array:
	return HFPluginSelectionState.hammerforge_selection_nodes(self, root, brushes_only)


func _managed_entity_owner(root: Node, node: Node) -> Node:
	return HFPluginSelectionState.managed_entity_owner(root, node)


func _current_selection_nodes() -> Array:
	return HFPluginSelectionState.current_selection_nodes(self)


func _get_undo_redo() -> Object:
	return undo_redo_manager if undo_redo_manager else get_undo_redo()


func _record_history(action_name: String) -> void:
	if dock:
		dock.record_history(action_name)
	if _operation_replay and is_instance_valid(_operation_replay):
		var version := -1
		if undo_redo_manager:
			var history_id: int = (
				undo_redo_manager.get_object_history_id(active_root) if active_root else 0
			)
			var undo_redo_obj: UndoRedo = undo_redo_manager.get_history_undo_redo(history_id)
			if undo_redo_obj:
				version = undo_redo_obj.get_version()
		_operation_replay.record_operation(action_name, version)


func _paint_brush_with_undo(root: Node, brush: Node, mat: Material) -> void:
	HFPluginMaterialCommands.paint_brush_with_undo(self, root, brush, mat)


func _paint_brushes_with_undo(root: Node, brushes: Array, mat: Material) -> int:
	return HFPluginMaterialCommands.paint_brushes_with_undo(self, root, brushes, mat)


func _commit_brush_placement(root: Node, info: Dictionary) -> void:
	if info.is_empty():
		return
	if _user_prefs != null and root != null:
		root.set(
			"new_brush_default_nodraw", bool(_user_prefs.get_pref("new_brush_default_nodraw", false))
		)
	# New work joins the current visgroup, as part of the step so a redo does too
	# (#1732).
	var copied := false
	var current: String = (
		root.visgroup_system.get_current_visgroup() if root.get("visgroup_system") else ""
	)
	if current != "" and not info.has("visgroups"):
		info = info.duplicate()
		copied = true
		info["visgroups"] = [current]
	if (
		not info.has("faces")
		and not info.has("default_nodraw")
		and int(info.get("operation", CSGShape3D.OPERATION_UNION)) == CSGShape3D.OPERATION_UNION
		and not bool(info.get("committed", false))
		and not bool(info.get("pending", false))
		and bool(root.get("new_brush_default_nodraw"))
	):
		if not copied:
			info = info.duplicate()
		info["default_nodraw"] = true
	HFUndoHelper.commit(
		_get_undo_redo(),
		root,
		"Place Brush",
		"create_brush_from_info",
		[info],
		false,
		Callable(self, "_record_history")
	)


func _pick_face_material(root: Node) -> void:
	HFPluginMaterialCommands.pick_face_material(self, root)


# ---------------------------------------------------------------------------
# Marquee & face rect selection
# ---------------------------------------------------------------------------


func _face_key_for(brush: DraftBrush) -> String:
	return HFPluginSelectionCommands.face_key_for(brush)


func _apply_face_selection(root: Node, face_sel: Dictionary) -> void:
	HFPluginSelectionCommands.apply_face_selection(self, root, face_sel)


# ---------------------------------------------------------------------------
# Apply Last Texture
# ---------------------------------------------------------------------------


func _apply_last_texture(root: Node) -> void:
	HFPluginSelectionCommands.apply_last_texture(self, root)


# ---------------------------------------------------------------------------
# Select All / Deselect All
# ---------------------------------------------------------------------------


func _select_all_nodes(root: Node) -> void:
	HFPluginSelectionCommands.select_all(self, root)


func _deselect_all_nodes(root: Node) -> void:
	HFPluginSelectionCommands.deselect_all(self, root)


# ---------------------------------------------------------------------------
# Select Similar
# ---------------------------------------------------------------------------


func _select_similar(root: Node) -> void:
	HFPluginSelectionCommands.select_similar(self, root)


# ---------------------------------------------------------------------------
# Selection Filter popup
# ---------------------------------------------------------------------------


func _show_selection_filter() -> void:
	HFPluginSelectionCommands.show_selection_filter(self)


func _on_selection_filter_applied(nodes: Array, faces: Dictionary) -> void:
	HFPluginSelectionCommands.on_filter_applied(self, nodes, faces)


## A filter that matched nothing says so, rather than closing in silence.
func _on_selection_filter_reported(message: String) -> void:
	if dock:
		dock.show_toast(message, 1)


# ---------------------------------------------------------------------------
# Marquee overlay
# ---------------------------------------------------------------------------


func _update_marquee_overlay(from: Vector2, to: Vector2, active: bool) -> void:
	HFPluginOverlays.update_marquee_overlay(self, from, to, active)


## Draw through Godot's real 3D overlay so viewport-local event coordinates
## remain correct under split views, editor scaling, and dock rearrangement.
func _forward_3d_force_draw_over_viewport(viewport_control: Control) -> void:
	HFPluginOverlays.adopt_viewport_overlay_host(self, viewport_control)
	HFPluginOverlays.ensure_viewport_drop_target(self, viewport_control)
	HFPluginOverlays.refresh_viewport_overlay_placement(self)
	HFPluginOverlays.draw_marquee_overlay(self, viewport_control)
	HFPluginHud.draw_cursor_size(self, viewport_control)
	HFPluginSnapFeedback.draw(self, viewport_control)
	HFPluginDimensionsType.draw(self, viewport_control)
	if _agent_highlight:
		_agent_highlight.draw_edge_arrow(viewport_control, last_3d_camera)


func _add_confirmable_dialog(dlg: ConfirmationDialog) -> void:
	if _dialog_manager:
		_dialog_manager.add(dlg, EditorInterface.get_base_control())


func _cleanup_pending_dialogs() -> void:
	if _dialog_manager:
		_dialog_manager.cleanup()


func _delete_selected(root: Node) -> bool:
	return HFPluginEditActions.delete_selected(self, root)


func _duplicate_selected(root: Node) -> bool:
	return HFPluginEditActions.duplicate_selected(self, root)


func _copy_selection(root: Node) -> bool:
	return HFPluginEditActions.copy_selection(self, root)


func _paste_clipboard(root: Node) -> bool:
	return HFPluginEditActions.paste_clipboard(self, root)


func _nudge_selected(root: Node, dir: Vector3) -> bool:
	return HFPluginEditActions.nudge_selected(self, root, dir)


func _adjust_grid_snap(root: Node, factor: float) -> void:
	if not root:
		return
	var current: float = root.grid_snap if root.grid_snap > 0.0 else 16.0
	var new_val: float = clampf(current * factor, 0.125, 512.0)
	if dock:
		dock._apply_grid_snap(new_val)
	else:
		root.grid_snap = new_val
	_update_hud_context()


func _group_selected(root: Node) -> bool:
	return HFPluginEditActions.group_selected(self, root)


func _ungroup_selected(root: Node) -> bool:
	return HFPluginEditActions.ungroup_selected(self, root)


## Keep what a command with settings ran with, for Adjust Last (#1867). See
## `HFPluginAdjustLast.note()`.
func _note_last_run(id: String, settings: Dictionary, recipe: Dictionary) -> void:
	HFPluginAdjustLastType.note(self, id, settings, recipe)
	HFPluginRunType.note(self, id, settings)


## Adjust Last made the last step again with `settings`, for the run's step for
## it (#1735).
func _note_run_adjusted(id: String, settings: Dictionary, version: int) -> void:
	HFPluginRunType.adjusted(self, id, settings, version)


## A drag of the gizmo moved `moved`, for Repeat Run (#1735). See
## `HFPluginRun.note_moved()`.
func _note_run_moved(moved: Array) -> void:
	HFPluginRunType.note_moved(self, moved)


## Select every member of `group_name`, for a row of the dock's Groups list
## (#1723).
func _select_group(group_name: String) -> void:
	var root: Node = _get_level_root()
	if root and root.visgroup_system:
		hf_selection = root.visgroup_system.group_members_deep(group_name)
		_apply_hf_selection(EditorInterface.get_selection())


func _hollow_selected(root: Node) -> bool:
	return HFPluginEditActions.hollow_selected(self, root)


func _merge_selected(root: Node) -> bool:
	return HFPluginEditActions.merge_selected(self, root)


func _rotate_selected(root: Node, direction: int) -> bool:
	return HFPluginEditActions.rotate_selected(self, root, direction)


func _flip_selected(root: Node) -> bool:
	return HFPluginEditActions.flip_selected(self, root)


func _reset_rotation_selected(root: Node) -> bool:
	return HFPluginEditActions.reset_rotation_selected(self, root)


func _move_selected_to_floor(root: Node) -> bool:
	return HFPluginEditActions.move_selected_to_floor(self, root)


func _move_selected_to_ceiling(root: Node) -> bool:
	return HFPluginEditActions.move_selected_to_ceiling(self, root)


func _clip_selected(root: Node) -> bool:
	return HFPluginEditActions.clip_selected(self, root)


func _clip_to_face_plane_selected(root: Node) -> bool:
	return HFPluginEditActions.clip_to_face_plane_selected(self, root)


func _carve_selected(root: Node) -> bool:
	return HFPluginEditActions.carve_selected(self, root)


func _intersect_selected(root: Node) -> bool:
	return HFPluginEditActions.intersect_selected(self, root)


## Called by `_viewport_drop_target` for a drag over the viewport.
func _can_drop_data(position: Vector2, data: Variant) -> bool:
	return HFPluginDropHandler.can_drop(self, position, data)


func _drop_data(position: Vector2, data: Variant) -> void:
	HFPluginDropHandler.drop_data(self, position, data)


## The same for a drag over the viewport `host` draws over, which is the one whose
## camera says what is under the cursor (#1627).
func _can_drop_data_on(position: Vector2, data: Variant, host: Control) -> bool:
	_look_through(host)
	return _can_drop_data(position, data)


func _drop_data_on(position: Vector2, data: Variant, host: Control) -> void:
	_look_through(host)
	_drop_data(position, data)


func _look_through(host: Control) -> void:
	var camera := HFPluginOverlays.camera_for_host(host)
	if camera:
		last_3d_camera = camera


# ---------------------------------------------------------------------------
# Prefab enhancement helpers
# ---------------------------------------------------------------------------


func _quick_save_prefab(root, linked: bool) -> void:
	HFPluginPrefabCommands.quick_save(self, root, linked)


func _cycle_prefab_variant(root) -> void:
	HFPluginPrefabCommands.cycle_variant(self, root)


func _push_prefab_to_source(root) -> void:
	HFPluginPrefabCommands.push_to_source(self, root)


func _propagate_prefab(root) -> void:
	HFPluginPrefabCommands.propagate(self, root)


# ---------------------------------------------------------------------------
# Context Toolbar + Hotkey Palette handlers
# ---------------------------------------------------------------------------


func _on_context_toolbar_layout_changed() -> void:
	HFPluginOverlays.refresh_viewport_overlay_placement(self)


func _on_context_toolbar_action(action: String, args: Array) -> void:
	match action:
		"stamp_toggle_continuous":
			set_stamp_option("continuous", bool(args[0]) if not args.is_empty() else true)
			return
		"stamp_toggle_align":
			set_stamp_option("align_normal", bool(args[0]) if not args.is_empty() else false)
			return
		"stamp_toggle_random_yaw":
			set_stamp_option("random_yaw", bool(args[0]) if not args.is_empty() else false)
			return
		"stamp_rotate_90":
			rotate_object_stamp(90.0)
			return
		"stamp_exit":
			cancel_object_stamp()
			return
		"blend_paint_channel":
			if _blend_paint_tool != null:
				_blend_paint_tool.set_channel(int(args[0]) if not args.is_empty() else 1)
				_update_hud_context()
			return
		"blend_paint_radius":
			if _blend_paint_tool != null:
				_blend_paint_tool.set_radius(float(args[0]) if not args.is_empty() else 1.5)
			return
		"blend_paint_strength":
			if _blend_paint_tool != null:
				_blend_paint_tool.set_strength(float(args[0]) if not args.is_empty() else 0.65)
			return
		"blend_paint_toggle_preview":
			if _blend_paint_tool != null:
				var r_prev = active_root if active_root else _get_level_root()
				_blend_paint_tool.set_weight_preview(
					bool(args[0]) if not args.is_empty() else false, r_prev
				)
				_update_hud_context()
			return
		"blend_paint_reset":
			if _blend_paint_tool != null:
				var r_rst = active_root if active_root else _get_level_root()
				if _blend_paint_tool.reset_selected_or_hovered(self, r_rst) and dock:
					dock.show_toast("Blend weights reset to Base", 0)
			return
		"blend_paint_exit":
			var r_ex = active_root if active_root else _get_level_root()
			set_edit_submode("object", r_ex)
			return
	var root = active_root if active_root else _get_level_root()
	if not root:
		return
	if not _managed_action_surface_allowed(root, action):
		return
	HFPluginCommands.execute(self, action, args)


func _on_blend_material_create_requested() -> void:
	var slots: Array = []
	var root = active_root if active_root else _get_level_root()
	if dock and root and root.get("material_manager") != null:
		var sel_idx: int = int(dock.get("_selected_material_index"))
		if sel_idx >= 0 and sel_idx < root.material_manager.materials.size():
			var sel_mat: Material = root.material_manager.get_material(sel_idx)
			if sel_mat != null and not HFBlendMaterialHelperType.is_blend_material(sel_mat):
				slots.append(sel_mat)
	var blend_mat := HFBlendMaterialHelperType.create_blend_material("", slots)
	if blend_mat == null:
		if dock:
			dock.show_toast("Failed to create Blend Material", 2)
		return
	if root and root.get("material_manager") != null:
		var new_idx: int = root.material_manager.materials.size()
		root.material_manager.materials.append(blend_mat)
		if dock and dock.has_method("_refresh_material_browser"):
			dock._refresh_material_browser()
		if dock and dock.material_browser:
			dock.material_browser.show_palette()
			dock.material_browser.set_selected_index(new_idx)
	elif dock and dock.material_browser:
		dock.material_browser.show_blend_drawer_for(blend_mat)
	if _blend_paint_tool != null:
		_blend_paint_tool.set_active_blend_material(blend_mat)
	if dock:
		dock.show_toast("Created Blend Material: %s" % blend_mat.resource_path.get_file(), 0)


func _on_blend_paint_requested(mat: Material) -> void:
	var root = active_root if active_root else _get_level_root()
	if mat is ShaderMaterial and _blend_paint_tool != null:
		var sm := mat as ShaderMaterial
		_blend_paint_tool.set_active_blend_material(sm)
		_blend_paint_tool.set_channel(_blend_paint_tool.pick_default_paint_channel(sm))
	# Auto-apply the blend material to selected faces/brushes that don't wear a blend material yet.
	if root != null and mat is ShaderMaterial and root.get("material_manager") != null:
		var mat_idx := -1
		for i in range(root.material_manager.materials.size()):
			if root.material_manager.materials[i] == mat:
				mat_idx = i
				break
		if mat_idx < 0:
			mat_idx = root.material_manager.materials.size()
			root.material_manager.materials.append(mat)
			if dock and dock.has_method("_refresh_material_browser"):
				dock._refresh_material_browser()
		var has_sel_faces: bool = root.get("face_selection") is Dictionary and not root.face_selection.is_empty()
		var has_sel_brushes := false
		var needs_apply := false
		if has_sel_faces:
			for key in root.face_selection.keys():
				var fb = root._find_brush_by_id(str(key)) if root.has_method("_find_brush_by_id") else null
				if fb == null:
					continue
				for fi in root.face_selection[key]:
					var idx_i := int(fi)
					if idx_i >= 0 and idx_i < fb.faces.size() and fb.faces[idx_i] != null:
						var cur_m = root.material_manager.get_material(fb.faces[idx_i].material_idx) if fb.faces[idx_i].material_idx >= 0 else null
						if cur_m == null or not HFBlendMaterialHelperType.is_blend_material(cur_m):
							needs_apply = true
		else:
			for node in hf_selection:
				if is_instance_valid(node) and node.get("faces") is Array:
					has_sel_brushes = true
					for f in node.faces:
						if f == null:
							continue
						var cur_mb = root.material_manager.get_material(f.material_idx) if f.material_idx >= 0 else null
						if cur_mb == null or not HFBlendMaterialHelperType.is_blend_material(cur_mb):
							needs_apply = true
							break
		if needs_apply and (has_sel_faces or has_sel_brushes) and dock and dock.has_method("_on_browser_material_selected"):
			dock._on_browser_material_selected(mat_idx)
	if root:
		set_edit_submode("blend_paint", root)


func _on_blend_inspect_requested(mat: Material) -> void:
	if mat != null and Engine.is_editor_hint():
		EditorInterface.inspect_object(mat)


func _on_blend_slot_changed(_mat: Material, _slot_idx: int) -> void:
	var root = active_root if active_root else _get_level_root()
	if root == null:
		return
	for node in root._iter_managed_brush_nodes():
		if is_instance_valid(node) and node.has_method("rebuild_preview"):
			node.rebuild_preview()


func _on_context_toggle_operation() -> void:
	if dock:
		if dock.mode_add.button_pressed:
			dock.mode_subtract.button_pressed = true
		else:
			dock.mode_add.button_pressed = true
		_update_hud_context()


func _toggle_paint_mode() -> void:
	HFPluginToolModes.toggle_paint_mode(self)


# plugin_bake_preview.gd keeps these.
@warning_ignore_start("unused_private_class_variable")
var _bake_preview_active := false
var _bake_preview_in_flight := false
@warning_ignore_restore("unused_private_class_variable")


func _on_dock_bake_state_changed(baking: bool, success: bool) -> void:
	HFPluginBakePreview.on_bake_state_changed(self, baking, success)


func _toggle_bake_preview(root: Node, pressed: bool) -> void:
	await HFPluginBakePreview.toggle(self, root, pressed)


func _on_context_material_apply(mat_index: int) -> void:
	HFPluginMaterialCommands.apply_context_material(self, mat_index)


func _on_toggle_hotkey_palette() -> void:
	if _hotkey_palette:
		_hotkey_palette.toggle_visible()
		if _hotkey_palette.visible:
			var root = active_root if active_root else _get_level_root()
			var tool_id = dock.get_tool() if dock else 0
			_update_context_toolbar_state(root, tool_id)


## Retained because tests and downstream integrations call this by name.
static func hotkey_palette_action_requires_existing_root(action: String) -> bool:
	return HFPluginCommands.requires_existing_root(action)


## The last command run that changed the level or the selection, which Repeat
## Last Command runs again, and the commands run lately, newest first (#1694).
var last_repeatable_command := ""
var recent_commands: Array = []
## The commands run since the selection last changed by hand, which Repeat Run
## plays again (#1735): each `{id, settings, version}`. See `plugin_run.gd`.
var run_steps: Array = []
## The selection the run's last step left, by instance id, and whether one made
## by hand since has the next command start a new run.
var run_selection: Array = []
var run_restart := false
## The level the run was made in.
var run_root := 0
## Set while Repeat Run plays, so what it does is not taken into the run.
var playing_run := false


func _on_hotkey_palette_action(action: String) -> void:
	var root = active_root if active_root else _get_level_root()
	if hotkey_palette_action_requires_existing_root(action) and not root:
		if dock:
			dock.show_toast("Create a HammerForge level first", 1)
		return
	if root and not _managed_action_surface_allowed(root, action):
		return
	HFPluginCommands.execute(self, action)


## Unified action dispatch for viewport context menu and radial menu.
## Routes actions to the same handlers used by context toolbar and hotkey palette.
func _dispatch_viewport_action(action: String, args: Array = []) -> void:
	var root = active_root if active_root else _get_level_root()
	if not root:
		return
	if not _managed_action_surface_allowed(root, action):
		return
	HFPluginCommands.execute(self, action, args)


func _on_viewport_action(action: String, args: Array) -> void:
	_dispatch_viewport_action(action, args)


func _on_radial_action(action: String) -> void:
	_dispatch_viewport_action(action)


## Double-tap handler for quick property popups.
func _handle_double_tap(keycode: int, root: Node, paint_mode: bool) -> bool:
	return HFPluginOverlays.handle_double_tap(self, keycode, root, paint_mode)


func _on_quick_property_committed(property_type: int, values: Array) -> void:
	HFPluginOverlays.on_quick_property_committed(self, property_type, values)


func _show_coach_mark_for_action(action: String) -> void:
	HFPluginOverlays.show_coach_mark_for_action(self, action)


func _show_coach_mark_for_tool_id(tool_id: int) -> void:
	HFPluginOverlays.show_coach_mark_for_tool_id(self, tool_id)


func _on_coach_mark_dismissed(_tool_key: String, _dont_show: bool) -> void:
	pass  # Persistence is handled internally by HFCoachMarks


func _on_undo_redo_version_changed() -> void:
	HFPluginUndoEvents.on_version_changed(self)
	HFPluginRunType.on_version_changed(self)
	# A Godot undo moves a brush with no signal until the brush tracker tags it,
	# and the first reconcile of a level the tracker was not watching tags nothing.
	_ensure_face_selection_overlay().queue_refresh()
	_ensure_selection_readout().queue_refresh()
	_ensure_texture_gizmo().queue_refresh()
	# An undo can end a drag, and the size beside the cursor with it.
	update_overlays()


func _on_replay_requested(entry_index: int) -> void:
	HFPluginUndoEvents.on_replay_requested(self, entry_index)


func _get_level_root() -> Node:
	var scene = EditorInterface.get_edited_scene_root()
	if scene:
		if scene.get_script() == LevelRootType or scene.name == "LevelRoot":
			return scene
		# Check direct child (fast path)
		var node = scene.get_node_or_null("LevelRoot")
		if node:
			return node
		# Deep search — find any LevelRoot anywhere in the scene tree
		var found = _find_level_root_deep(scene)
		if found:
			return found
	var current = get_tree().get_current_scene()
	if current:
		var node = current.get_node_or_null("LevelRoot")
		if node:
			return node
		return _find_level_root_deep(current)
	return null


func _find_level_root_deep(node: Node) -> Node:
	for child in node.get_children():
		if child.get_script() == LevelRootType or child is LevelRoot:
			return child
		var found = _find_level_root_deep(child)
		if found:
			return found
	return null


static func level_root_from_node(node: Node) -> Node:
	var current: Node = node
	while current:
		if current.get_script() == LevelRootType or current.name == "LevelRoot":
			return current
		current = current.get_parent()
	return null


## Return the current LevelRoot, creating one in the edited scene when needed.
## This is the public, dock-safe path for explicit empty-state actions.
func ensure_level_root() -> Node:
	var root = active_root if active_root else _get_level_root()
	if root:
		return root
	return _create_level_root()


## Create a starter level in the edited scene and return its LevelRoot: a
## floor, an angled sun light and a player spawn. One undo entry, named
## `action_name`, whether or not the scene had a LevelRoot already.
##
## This is Create Starter without the dock. For a scene that is not the one open
## in the editor, use `HFLevelFactory.create_starter()` instead.
func create_starter_level(action_name: String = "New HammerForge Level") -> Node:
	var scene = EditorInterface.get_edited_scene_root()
	if not scene:
		return null
	# The edited scene's own level, not active_root, which can still name a level
	# on another tab.
	var root = _get_level_root()
	if root:
		HFUndoHelper.commit(undo_redo_manager, root, action_name, "create_new_level")
		return root
	return HFLevelFactory.create_starter_undoable(undo_redo_manager, scene, action_name, self)


func _create_level_root() -> Node:
	var scene = EditorInterface.get_edited_scene_root()
	if not scene:
		return null
	var root = HFLevelFactory.make_level_root()
	if undo_redo_manager:
		undo_redo_manager.create_action("Create HammerForge Level")
		undo_redo_manager.add_do_method(scene, "add_child", root)
		undo_redo_manager.add_do_method(root, "set_owner", scene)
		undo_redo_manager.add_do_method(self, "_activate_created_level_root", root)
		undo_redo_manager.add_do_reference(root)
		undo_redo_manager.add_undo_method(self, "_deactivate_created_level_root", root)
		undo_redo_manager.add_undo_method(scene, "remove_child", root)
		undo_redo_manager.commit_action()
	else:
		scene.add_child(root)
		root.owner = scene
		_activate_created_level_root(root)
	return root


func _activate_created_level_root(root: Node) -> void:
	active_root = root
	_ensure_brush_change_tracker().prime(root)
	var selection = EditorInterface.get_selection()
	selection.clear()
	selection.add_node(root)
	hf_selection.clear()
	hf_selection.append(root)


func _deactivate_created_level_root(root: Node) -> void:
	if active_root == root:
		active_root = null
		_ensure_brush_change_tracker().reset()
	hf_selection.erase(root)
	var selection = EditorInterface.get_selection()
	if selection and root in selection.get_selected_nodes():
		selection.remove_node(root)
