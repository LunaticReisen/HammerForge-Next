@tool
extends Control
class_name HammerForgeDock

signal hud_visibility_changed(visible: bool)
signal builtin_tool_changed
signal vertex_mode_toggled(enabled: bool)
signal face_select_mode_toggled(enabled: bool)
## The Texture Gizmo was switched on or off in the UV Editor (#1420).
signal texture_gizmo_toggled(enabled: bool)
## Face Select's X-ray switch, from its checkbox or Alt+X: the HUD line and the
## marquee colour follow it.
signal face_xray_toggled(enabled: bool)
signal selection_clear_requested
signal grid_snap_applied(value: float)
## A button asking the plugin to run one of its commands, by the id the palette
## and the keys use, through the same guard. For a command whose result is the
## plugin's to keep, such as the selection Mirror Copy leaves.
signal command_requested(action: String)
# The tab builders and handlers emit some of these, which the unused warning
# cannot see.
@warning_ignore_start("unused_signal")
signal bake_state_changed(baking: bool, success: bool)
signal command_palette_requested
signal open_preferences_requested
signal detached_tab_requested(tab_name: String)
## Compare With... picked a file: compare the open level with it (#1701).
signal compare_requested(path: String)
signal power_user_overlays_changed(enabled: bool)
signal paint_options_changed
signal paint_raise_requested
signal paint_room_requested
signal paint_connector_confirm_requested
## Show selection size was switched (#1403).
signal selection_size_toggled(enabled: bool)
## A place was typed for the one selected vertex in Selection Info (#1404).
signal selection_vertex_typed(place: Vector3, local: bool)
## Keep only one kind of the selection, from Selection Info's kinds (#1698).
signal selection_narrow_requested(kind: String)
## An overlay colour, or all of them, changed under Settings > Colours (#1446).
signal overlay_colors_changed
## A command the dock ran with settings, for Adjust Last (#1867): its id, its
## settings, and how to make its step again (`HFPluginAdjustLast.note()`).
signal command_ran(id: String, settings: Dictionary, recipe: Dictionary)
## A row of the Groups list was clicked: select that group (#1723).
signal group_selection_requested(group_name: String)
@warning_ignore_restore("unused_signal")

const HFTranslationType = preload("hf_translation.gd")

static var _lazy_script_cache: Dictionary = {}

const _BRUSH_SHAPE := {
	"BOX": 0,
	"CYLINDER": 1,
	"SPHERE": 2,
	"CONE": 3,
	"WEDGE": 4,
	"PYRAMID": 5,
	"PRISM_TRI": 6,
	"PRISM_PENT": 7,
	"ELLIPSOID": 8,
	"CAPSULE": 9,
	"TORUS": 10,
	"TETRAHEDRON": 11,
	"OCTAHEDRON": 12,
	"DODECAHEDRON": 13,
	"ICOSAHEDRON": 14,
	"CUSTOM": 15,
}
const _DEFAULT_ROUND_SIDES := 16
const _MIN_ROUND_SIDES := 5
const _ROUND_SHAPES := [1, 3, 2, 8, 9, 10]


static func _lazy_script(path: String) -> Script:
	if _lazy_script_cache.has(path):
		return _lazy_script_cache[path]
	var s := load(path) as Script
	_lazy_script_cache[path] = s
	return s


static func _script_ends_with(obj: Variant, suffix: String) -> bool:
	if obj == null or not is_instance_valid(obj) or not (obj is Object):
		return false
	var sc := (obj as Object).get_script() as Script
	return sc != null and sc.resource_path.ends_with(suffix)


static func _is_level_root(obj: Variant) -> bool:
	return _script_ends_with(obj, "/level_root.gd")


static func _is_draft_brush(obj: Variant) -> bool:
	return _script_ends_with(obj, "/brush_instance.gd")


static func _is_brush_preset(obj: Variant) -> bool:
	return _script_ends_with(obj, "/brush_preset.gd")


static func _round_sides(sides_value: int) -> int:
	return sides_value if sides_value >= _MIN_ROUND_SIDES else _DEFAULT_ROUND_SIDES
# Preloaded under their global names so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const DraftEntity = preload("draft_entity.gd")
const FaceData = preload("face_data.gd")
const HFUndoHelper = preload("undo_helper.gd")
const HFCollapsibleSection = preload("ui/collapsible_section.gd")
const HFUIFactory = preload("ui/hf_ui_factory.gd")
const HFEditorTheme = preload("ui/hf_editor_theme.gd")
const HFThemeUtils = preload("ui/hf_theme_utils.gd")
const HFShapeIcons = preload("ui/hf_shape_icons.gd")
const HFAccessibility = preload("hf_accessibility.gd")
const HFEntityPropUtils = preload("ui/hf_entity_prop_utils.gd")
const HFTooltipText = preload("ui/hf_tooltip_text.gd")
const HFToast = preload("ui/hf_toast.gd")
const HFEntityDef = preload("hf_entity_def.gd")
const HFValidationChecks = preload("hf_validation_checks.gd")
const HFFileNames = preload("hf_file_names.gd")
## Where brush presets were saved before #930.
const LEGACY_PRESETS_DIR := "res://addons/hammerforge/presets"
## The Pivot option's Pick: `HFTransformSystem.PivotMode.CUSTOM`, the index the
## option writes straight into `transform_pivot_mode`.
const PIVOT_PICK := 3
const UVEditorScene = preload("uv_editor.tscn")
const HFDockConnections = preload("dock_connections.gd")
@warning_ignore_restore("shadowed_global_identifier")

const PRESET_MENU_RENAME := 0
const PRESET_MENU_DELETE := 1
const TAB_ALIASES := {"Brush": "Build", "Paint": "Materials", "Entities": "Objects", "Manage": "Level"}
const MIXED_SELECTION_MESSAGE := (
	"This action is unavailable for a mixed selection of HammerForge objects and ordinary Godot "
	+ "nodes. Use one selection type at a time; no nodes were changed."
)

enum DockSelectionScope { EMPTY, MANAGED, NATIVE, MIXED }
enum DockSelectionRequirement { MANAGED, BRUSHES_ONLY, ENTITIES_ONLY, NATIVE_ALLOWED }


class EntityPaletteButton:
	extends Button
	var entity_id: String = ""
	var entity_def: Dictionary = {}
	## The values a preset button places the entity with; empty for the class's own.
	var preset_values: Dictionary = {}
	var dock_ref: HammerForgeDock = null

	func _get_drag_data(_at_position: Vector2) -> Variant:
		if entity_id == "" or not dock_ref:
			return null
		return dock_ref._make_entity_drag_data(entity_id, entity_def, self, preset_values)


class BrushPresetButton:
	extends Button
	var preset_path: String = ""
	var dock_ref: HammerForgeDock = null

	func _get_drag_data(_at_position: Vector2) -> Variant:
		if preset_path == "" or not dock_ref:
			return null
		return dock_ref._make_brush_drag_data(preset_path, text, self)


@onready var main_tabs: TabContainer = $Margin/VBox/MainTabs
@onready var brush_tab: ScrollContainer = $Margin/VBox/MainTabs/Brush
@onready var paint_tab: ScrollContainer = $Margin/VBox/MainTabs/Paint
@onready var entity_tab: ScrollContainer = $Margin/VBox/MainTabs/Entities
@onready var manage_tab: ScrollContainer = $Margin/VBox/MainTabs/Manage
@onready var no_root_banner: PanelContainer = $Margin/VBox/NoRootBanner
@onready
var create_starter_btn: Button = $Margin/VBox/NoRootBanner/BannerContent/BannerActions/CreateStarter
@onready
var create_empty_root_btn: Button = $Margin/VBox/NoRootBanner/BannerContent/BannerActions/CreateEmpty
@onready var status_bar: HBoxContainer = $Margin/VBox/Footer/StatusFooter
@onready var progress_bar: ProgressBar = $Margin/VBox/Footer/StatusFooter/ProgressBar

@onready var tool_draw: Button = $Margin/VBox/Toolbar/ToolDraw
@onready var tool_select: Button = $Margin/VBox/Toolbar/ToolSelect
@onready var paint_mode: Button = $Margin/VBox/Toolbar/PaintMode
@onready
var mode_add: Button = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/OperationRow/ModeAdd
@onready
var mode_subtract: Button = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/OperationRow/ModeSubtract
@onready
var shape_select: OptionButton = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/ShapeRow/ShapeSelect
@onready var sides_row: HBoxContainer = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/SidesRow
@onready
var sides_spin: Range = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/SidesRow/SidesSpin
@onready
var active_material_button: Button = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/MaterialRow/ActiveMaterial
@onready
var clear_active_material_button: Button = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/MaterialRow/ClearActiveMaterial
@onready var material_dialog: FileDialog = $MaterialDialog
@onready var material_palette_dialog: FileDialog = $MaterialPaletteDialog
@onready var surface_paint_texture_dialog: FileDialog = $SurfacePaintTextureDialog
@onready var hflevel_save_dialog: FileDialog = $HFLevelSaveDialog
@onready var hflevel_load_dialog: FileDialog = $HFLevelLoadDialog
@onready var map_import_dialog: FileDialog = $MapImportDialog
@onready var map_export_dialog: FileDialog = $MapExportDialog
@onready var glb_export_dialog: FileDialog = $GLBExportDialog
@onready var autosave_path_dialog: FileDialog = $AutosavePathDialog
@onready var size_x: Range = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/SizeRow/SizeX
@onready var size_y: Range = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/SizeRow/SizeY
@onready var size_z: Range = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/SizeRow/SizeZ
# -- Paint tab controls (built programmatically in _build_paint_tab) --
var paint_tool_select: OptionButton = null
var paint_radius: Range = null
var brush_shape_select: OptionButton = null
var paint_inference_check: CheckBox = null
var paint_mirror_x_check: CheckBox = null
var paint_mirror_z_check: CheckBox = null
var paint_raise_btn: Button = null
var paint_room_btn: Button = null
var paint_connector_confirm_btn: Button = null
var paint_layer_select: OptionButton = null
var paint_layer_add: Button = null
var paint_layer_remove: Button = null
var paint_layer_rename: Button = null
var region_enable: CheckBox = null
var region_size_spin: Range = null
var region_radius_spin: Range = null
var region_memory_spin: Range = null
var region_grid_toggle: CheckBox = null
var heightmap_import: Button = null
var heightmap_generate: Button = null
var heightmap_convert_btn: Button = null
# -- Foliage & Scatter controls (built by paint_tab_builder) --
var scatter_mesh_btn: Button = null
var scatter_density_spin: Range = null
var scatter_radius_spin: Range = null
var scatter_min_height_spin: Range = null
var scatter_max_height_spin: Range = null
var scatter_max_slope_spin: Range = null
var scatter_scale_min_spin: Range = null
var scatter_scale_max_spin: Range = null
var scatter_align_normal: CheckBox = null
var scatter_random_rotation: CheckBox = null
var scatter_shape_select: OptionButton = null
var scatter_spline_width_spin: Range = null
var scatter_preview_select: OptionButton = null
var scatter_preview_btn: Button = null
var scatter_commit_btn: Button = null
var scatter_clear_btn: Button = null
# The dock_*_handler.gd modules and tab builders use many of the private fields
# below, which Godot's unused check cannot see. CI's
# tools/check_dead_declarations.py checks them across files instead.
@warning_ignore_start("unused_private_class_variable")
var _scatter_mesh_path: String = ""
var _scatter_preview_node: MultiMeshInstance3D = null
var _scatter_last_result: Array[Transform3D] = []
var height_scale_spin: Range = null
var noise_seed_spin: Range = null
var noise_scale_spin: Range = null
var noise_detail_spin: Range = null
var layer_y_spin: Range = null
var blend_strength_spin: Range = null
var blend_slot_select: OptionButton = null
var terrain_slot_a_button: Button = null
var terrain_slot_a_scale: Range = null
var terrain_slot_b_button: Button = null
var terrain_slot_b_scale: Range = null
var terrain_slot_c_button: Button = null
var terrain_slot_c_scale: Range = null
var terrain_slot_d_button: Button = null
var terrain_slot_d_scale: Range = null
@onready var terrain_slot_texture_dialog: FileDialog = $TerrainSlotTextureDialog
@onready var heightmap_import_dialog: FileDialog = $HeightmapImportDialog
@onready var grid_snap: Range = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/GridRow/GridSnap
@onready
var collision_layer_opt: OptionButton = $Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/PhysicsLayerRow/PhysicsLayerOption
# -- Bake options (built programmatically in _build_manage_tab) --
var bake_profile_opt: OptionButton = null
var bake_profile_name: LineEdit = null
var bake_profile_save_btn: Button = null
var bake_profile_delete_btn: Button = null
## Ticked, Save and Delete work on the project's shared profiles.
var bake_profile_project_check: CheckBox = null
## The saved profile a first press of Delete warned about; a second press of
## the same name deletes it.
var _bake_profile_delete_ack: String = ""
var bake_merge_meshes: CheckBox = null
var bake_generate_lods: CheckBox = null
var bake_unwrap_uv0: CheckBox = null
var bake_lightmap_uv2: CheckBox = null
var bake_use_face_materials: CheckBox = null
var bake_lightmap_texel_row: HBoxContainer = null
## The level's Cast Shadows, which every baked mesh takes unless a brush or a
## visgroup says otherwise (#1444).
var bake_cast_shadows_opt: OptionButton = null
var bake_lightmap_texel: Range = null
var bake_navmesh: CheckBox = null
var bake_navmesh_cell_row: HBoxContainer = null
var bake_navmesh_cell_size: Range = null
var bake_navmesh_cell_height: Range = null
var bake_navmesh_agent_row: HBoxContainer = null
var bake_navmesh_agent_height: Range = null
var bake_navmesh_agent_radius: Range = null
var bake_navmesh_agent_max_climb: Range = null
var bake_navmesh_agent_max_slope: Range = null
var bake_navmesh_limits_row: HBoxContainer = null
# -- Bake optimization controls (built programmatically) --
var bake_selected_btn: Button = null
var bake_changed_btn: Button = null
var bake_check_issues_btn: Button = null
var bake_preview_mode_opt: OptionButton = null
var bake_estimate_label: Label = null
var bake_chunk_size_spin: Range = null
var bake_visible_only_check: CheckBox = null
var bake_use_atlas_check: CheckBox = null
var bake_auto_connectors_check: CheckBox = null
var bake_generate_occluders_check: CheckBox = null
var bake_occluder_rows: Array = []
var bake_connector_rows: Array = []
var bake_occluder_min_area_spin: Range = null
var bake_connector_mode_opt: OptionButton = null
var bake_connector_stair_height_spin: Range = null
var bake_connector_width_spin: Range = null
var bake_connector_stair_threshold_spin: Range = null
# -- Quick Play mode controls --
var primary_quick_play_btn: Button = null
var quick_play_camera_btn: Button = null
var quick_play_area_btn: Button = null
var export_playtest_btn: Button = null
var export_game_scene_btn: Button = null
## The bake profile Export Game Scene bakes with, Shipping to start (#1003).
var export_profile_opt: OptionButton = null
## The rows Check Bake Issues fills, with Select and Fix buttons (#992).
var bake_issue_list: VBoxContainer = null
## Said while the level's scene was saved by a newer HammerForge, which this
## build would write the level without (#1638). The levels warned about already.
var format_banner: Label = null
var _format_warned: Dictionary = {}
## Below the rows: Show accepted, and the Checks menu of which kinds of check
## Validate runs for the project (#1731).
var findings_tools_row: HBoxContainer = null
var show_accepted_findings: CheckBox = null
var validate_checks_btn: MenuButton = null
## What the rows show, `{open, accepted, source}`, and what changed in the level
## since, waiting for a second without edits to be checked again (#1731).
var _shown_findings: Dictionary = {}
var _findings_changed_ids: Dictionary = {}
var _findings_entities_changed := false
var _findings_settle: Timer = null
var export_level_environment_check: CheckBox = null
# -- Editor toggles (built programmatically in _build_manage_tab) --
var commit_freeze: CheckBox = null
var show_hud: CheckBox = null
## How the interface moves, `HFAccessibility.Motion` (#1703).
var ui_motion: OptionButton = null
## The language the dock's words are shown in, `HFTranslation.LANGUAGE_CHOICES`.
var ui_language: OptionButton = null
## Whether the Console's Status board is translated too; off by default (#1702).
var translate_status: CheckBox = null
var power_user_overlays: CheckBox = null
var size_at_cursor: CheckBox = null
var show_selection_size: CheckBox = null
var draw_hover_preview: CheckBox = null
## The Colours block of Settings (`ui/hf_overlay_colors_panel.gd`).
var overlay_colors_panel: VBoxContainer = null
var show_grid: CheckBox = null
var follow_grid: CheckBox = null
var debug_logs: CheckBox = null
# -- Manage tab action buttons (built programmatically) --
var new_level_btn: Button = null
var floor_btn: Button = null
var apply_cuts_btn: Button = null
var clear_cuts_btn: Button = null
var commit_cuts_btn: Button = null
var restore_cuts_btn: Button = null
var bake_dry_run_btn: Button = null
var validate_btn: Button = null
var validate_fix_btn: Button = null
@onready
var create_entity_btn: Button = $Margin/VBox/MainTabs/Entities/EntitiesMargin/EntitiesVBox/CreateEntity
@onready
var entity_palette: GridContainer = $Margin/VBox/MainTabs/Entities/EntitiesMargin/EntitiesVBox/EntityPalette
var bake_btn: Button = null
var clear_btn: Button = null
# -- File buttons (built programmatically) --
var save_hflevel_btn: Button = null
var load_hflevel_btn: Button = null
var compare_hflevel_btn: Button = null
var _compare_dialog: FileDialog = null
var import_map_btn: Button = null
var export_map_btn: Button = null
var export_plan_btn: Button = null
var _plan_export_dialog: FileDialog = null  # Export Plan, made on first use (#1705)
var map_format_select: OptionButton = null
var map_scale_spin: Range = null
var export_glb_btn: Button = null
# -- Autosave controls (built programmatically) --
var autosave_enabled: CheckBox = null
var autosave_minutes: Range = null
var autosave_path_btn: Button = null
var autosave_keep: Range = null
@onready var _mode_indicator: PanelContainer = $Margin/VBox/ModeIndicator
@onready var _mode_label: Label = $Margin/VBox/ModeIndicator/ModeLabel
var _mode_style: StyleBoxFlat = null
var _mode_last_color := Color.TRANSPARENT
@onready var status_label: Label = $Margin/VBox/Footer/StatusFooter/StatusLabel
@onready var selection_label: Label = $Margin/VBox/Footer/StatusFooter/SelectionLabel
@onready var perf_label: Label = $Margin/VBox/Footer/StatusFooter/BrushCountLabel
# -- History (built programmatically) --
var undo_btn: Button = null
var redo_btn: Button = null
var history_list: ItemList = null  # Legacy — kept for compat, may be null
var history_browser: HFHistoryBrowser = null
@onready var quick_play_btn: Button = $Margin/VBox/Footer/QuickPlay
# -- Settings (built programmatically) --
var export_settings_btn: Button = null
var import_settings_btn: Button = null
var reset_tool_settings_btn: Button = null
## The Test tab's Agent Bridge panel. HFPluginMcp connects it.
var mcp_panel: Control = null
@onready var settings_export_dialog: FileDialog = $SettingsExportDialog
@onready var settings_import_dialog: FileDialog = $SettingsImportDialog
@onready var material_library_save_dialog: FileDialog = $MaterialLibrarySaveDialog
@onready var material_library_load_dialog: FileDialog = $MaterialLibraryLoadDialog
# -- Performance (built programmatically) --
var perf_brushes_value: Label = null
var perf_entity_value: Label = null
var perf_vertex_value: Label = null
var perf_paint_mem_value: Label = null
var perf_bake_chunks_value: Label = null
var perf_bake_time_value: Label = null
var perf_chunk_rec_value: Label = null
var perf_health_label: Label = null
var perf_brush_bar: ProgressBar = null
# -- Materials (built programmatically in _build_paint_tab) --
var material_browser: HFMaterialBrowser = null
var materials_list: ItemList = null
var material_add: Button = null
var material_add_texture_folder: Button = null
var _texture_folder_dialog: FileDialog = null
var material_remove: Button = null
var material_load_prototypes: Button = null
var material_remove_unused: Button = null
var material_replace: Button = null
var material_clear: Button = null
var material_save_library: Button = null
var material_load_library: Button = null
var material_assign: Button = null
var face_select_mode: CheckBox = null
var face_select_xray: BaseButton = null
var face_clear: Button = null
var _material_context_popup: PopupMenu = null
var _material_context_index: int = -1
var _hover_preview_faces: Array = []
# -- UV (built programmatically in _build_paint_tab) --
## Holds the UV Editor, Displacement and Face Inset: the tools for a picked face.
var _face_tools_section: HFCollapsibleSection = null
var uv_editor: UVEditor = null
var uv_reset: Button = null
var uv_projection_opt: OptionButton = null
var uv_reproject_btn: Button = null
var uv_scale_x: Range = null
var uv_scale_y: Range = null
var uv_offset_x: Range = null
var uv_offset_y: Range = null
var uv_rotation_spin: Range = null
var uv_scale_link: Button = null
var uv_scale_up_btn: Button = null
var uv_scale_down_btn: Button = null
var uv_flip_u_btn: Button = null
var uv_flip_v_btn: Button = null
var uv_rotate_90_btn: Button = null
## The selected faces' smoothing group (#1429).
var uv_smoothing_spin: Range = null
var uv_snap_check: CheckBox = null
## Shows the Texture Gizmo on the faces Face Select picked (#1420).
var uv_texture_gizmo_check: BaseButton = null
var uv_texture_lock_btn: Button = null
var uv_free_corner_btn: Button = null
var uv_snap_preset_opt: OptionButton = null
var uv_snap_step_spin: Range = null
# -- Surface paint (built programmatically in _build_paint_tab) --
var paint_target_select: OptionButton = null
var surface_paint_radius: Range = null
var surface_paint_strength: Range = null
var surface_paint_layer_select: OptionButton = null
var surface_paint_layer_add: Button = null
var surface_paint_layer_remove: Button = null
var surface_paint_texture: Button = null
# -- Presets (built programmatically) --
var save_preset_btn: Button = null
var preset_grid: GridContainer = null
@onready var preset_menu: PopupMenu = $PresetMenu
@onready var preset_rename_dialog: AcceptDialog = $PresetRenameDialog
@onready var preset_rename_line: LineEdit = $PresetRenameDialog/PresetRenameLine

@onready var snap_buttons: Array[Button] = [
	$Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/QuickSnapGrid/Snap0,
	$Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/QuickSnapGrid/Snap1,
	$Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/QuickSnapGrid/Snap2,
	$Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/QuickSnapGrid/Snap3,
	$Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/QuickSnapGrid/Snap4,
	$Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/QuickSnapGrid/Snap5,
	$Margin/VBox/MainTabs/Brush/BrushMargin/BrushVBox/QuickSnapGrid/Snap6
]
var snap_preset_values: Array = [0.1, 0.25, 0.5, 1.0, 2.0, 4.0, 8.0]

var level_root = null
var editor_interface: EditorInterface = null
var _plugin: EditorPlugin = null
var editor_base_control: Control = null
var undo_redo: Object = null
var connected_root: Node = null
var snap_button_group: ButtonGroup
var syncing_snap := false
## The floor grid's turn about up, beside its size (#1893).
var grid_angle_spin: Range = null
var snap_grid_btn: Button = null
var snap_vertex_btn: Button = null
var snap_center_btn: Button = null
var snap_edge_btn: Button = null
var snap_perp_btn: Button = null
## Draw on Face (#1401): a draw that starts on a brush face builds on its plane.
var draw_on_face_btn: Button = null
var _axis_lock_x: Button = null
var _axis_lock_y: Button = null
var _axis_lock_z: Button = null
var _show_io_lines: CheckBox = null
var io_wire_mode_opt: OptionButton = null  # All, Chain from selection, Selection only (#1730)
var _show_subtract_preview: CheckBox = null
var _show_spawn_debug: CheckBox = null
var _spawn_validate_btn: Button = null
var _spawn_auto_create_btn: Button = null
var _playtest_player_picker: Control = null  # HFScenePathPicker (PackedScene)
var _playtest_player_feet_check: CheckBox = null
var live_sync_bake_check: CheckBox = null
var lock_baked_check: CheckBox = null
var _lock_baked_btn: Button = null
var _baked_view_btn: Button = null
var _live_sync_enabled := false
var _lock_baked_enabled := true
var _live_sync_debounce := 0.0
var _live_sync_running := false
var _live_sync_was_active := false
var _baked_override_last_reason := ""
var _prefab_library = null  # HFPrefabLibrary
var _materials_module_section: Control = null
var _split_workspace: Control = null
var object_browser: Control = null
var object_logic_inspector: Control = null
var _objects_module_container: SplitContainer = null
var _objects_props_scroll: ScrollContainer = null
var _objects_props_box: VBoxContainer = null
var _example_library = null  # HFExampleLibrary
var _operation_replay = null  # HFOperationReplay
var _sculpt_raise_btn: Button = null
var _sculpt_lower_btn: Button = null
var _sculpt_smooth_btn: Button = null
var _sculpt_flatten_btn: Button = null
var _terrain_blend_btn: Button = null
var _sculpt_strength_spin: Range = null
var _sculpt_radius_spin: Range = null
var _sculpt_falloff_spin: Range = null
var debug_enabled := false
@onready var _autosave_warning: Label = $Margin/VBox/AutosaveWarning
var syncing_grid := false
## Brush presets are the project's, so they live in it rather than in the addon
## folder, which the upgrade steps replace outright (#930).
var presets_dir := "res://hammerforge_presets"
var entity_defs_path := "res://addons/hammerforge/entities.json"
var entity_defs: Array = []
## Path the palette was last built from, so a root swap can rebuild it.
var _loaded_entity_defs_path := ""
var preset_buttons: Array[Button] = []
var entity_palette_buttons: Array[Button] = []
var preset_context_button: Button = null
var active_shape: int = _BRUSH_SHAPE["BOX"]
## The Sides a pyramid and a round shape each last had, since one spin box serves
## both: a pyramid's 4 is not a count a round shape is built from, and a sphere's
## 32 is not the pyramid anybody draws next (#1085).
var _kept_sides := {"pyramid": 4, "round": _DEFAULT_ROUND_SIDES}
## What each Build tab setting kept between sessions starts at, for Reset Tool
## Settings (#1406). Noted by `HFDockToolMemory.watch()` once the controls exist.
var _build_defaults: Dictionary = {}
## True while kept settings are put back or reset, so the controls they land in
## are not heard as the mapper changing them.
var _restoring_tool_memory := false
## Structure type -> the fields last set for it this session, so switching type
## and back finds them (#1406).
var _structure_kept: Dictionary = {}
var shape_id_to_key: Dictionary = {}
var paint_layers_signature: String = ""
var materials_signature: String = ""
var root_properties: Dictionary = {}
var history_entries: Array = []
var history_max := 50
var shape_icon_candidates := {
	"BOX": ["BoxShape3D"],
	"CYLINDER": ["CylinderShape3D"],
	"SPHERE": ["SphereShape3D"],
	"CONE": ["ConeShape3D"],
	"CAPSULE": ["CapsuleShape3D"],
	"TORUS": ["TorusMesh"],
	"ELLIPSOID": ["SphereShape3D"]
}
var _selected_material_index := -1
## The look the Texture Picker (T) last read off a face, for Apply Picked Look.
## A copy, so the face can be edited or freed and this is still what was picked.
var _picked_look: FaceData = null
## Replace Material's dialog, made the first time it opens (#1726).
var _replace_material_dialog: ConfirmationDialog = null
## Whether that face drew a layout of its own, which the look does not carry.
var _picked_look_had_hand_layout := false
var _uv_active_brush: Node3D = null
var _uv_active_face: FaceData = null
var _surface_active_brush: Node3D = null
var _surface_active_face: FaceData = null
var _pending_surface_texture_layer := -1
var terrain_slot_buttons: Array[Button] = []
var terrain_slot_scales: Array[Range] = []
var _terrain_slot_pick_index: int = -1
var _terrain_slot_refreshing := false
var _region_settings_refreshing := false
var _bake_disabled := false
## When the running bake started, so the row can say how long it took (#773).
## Zero means this dock did not see the start and will not guess.
var _bake_started_msec: int = 0
## The level Export Game Scene is baking on the profile picked under Export with,
## or null. See `bake_options_held()`.
var _export_baking_level: Node = null
var _perf_frame_counter: int = 0
var _hints_dirty: bool = true
var _syncing_paint_tab: bool = false
var _prop_cache: Dictionary = {}
var tool_extrude_up: Button = null
var tool_extrude_down: Button = null
var tool_vertex: Button = null
var _edit_tools_separator: VSeparator = null
var _vertex_tool_separator: VSeparator = null
var _snap_mode_row: Container = null
var _draw_on_face_row: HBoxContainer = null
var _axis_lock_row: HBoxContainer = null
var _advanced_build_section: HFCollapsibleSection = null
var _tool_settings_section: HFCollapsibleSection = null

# Wave 1 UI controls
var _selection_nodes: Array = []
var _all_sections: Dictionary = {}
var _selection_tools_section: HFCollapsibleSection = null
## Where the selection is and how big, above Selection Tools (#1404).
var _selection_info_section: HFCollapsibleSection = null
var selection_info: Control = null
var _build_sidebar: Control = null
var _has_brush_selection: bool = false
var _has_selection_info: bool = false
var _sel_tools_hint_label: Label = null
var _uv_hint_label: Label = null
var _toast_container: VBoxContainer = null
var _clear_sel_btn: Button = null
var _command_palette_btn: Button = null
var _shortcuts_btn: Button = null
var _guide_btn: Button = null
## Shows the language in use and switches it on a press: the dock is rebuilt
## after a switch, so it cannot be an in-place toggle of this control's label.
var _language_btn: Button = null
var _hf_menu_btn: MenuButton = null
var _toolbar_bake_btn: Button = null
var _tab_bar_bg: PanelContainer = null
var _tab_bar: TabBar = null
var _nav_bar: HBoxContainer = null
var _nav_buttons: Array[Button] = []
var _tabs_host: Control = null
var _dock_scroll_shadow: TextureRect = null
var _entity_palette_panel: PanelContainer = null
var _syncing_tab_bar := false
var _refreshing_theme := false
var _theme_refresh_queued := false
var _category_headers: Array = []
var _dock_search_edit: LineEdit = null
var _pre_search_expanded: Dictionary = {}
var _pre_search_visible: Dictionary = {}
var settings_dialog: AcceptDialog = null
var agent_bridge_dialog: AcceptDialog = null
var examples_dialog: AcceptDialog = null
var _danger_dialog: ConfirmationDialog = null
var _danger_action: Callable = Callable()
var lm_target_opt: OptionButton = null
var lm_use_selected_btn: Button = null
var lm_preset_opt: OptionButton = null
var lm_bake_btn: Button = null
var lm_bake_geo_btn: Button = null
var lm_status_label: Label = null
var _lm_targets: Array = []
var _lm_create_armed: bool = false
## True while a tab is being restored from the prefs, so the restore is not
## written back as a change (and cannot fight the saved value).
var _restoring_tab: bool = false
var _tutorial_wizard = null
var _brush_hint: Label = null
var _paint_hint: Label = null
var _entity_hint: Label = null
var _entity_export_dialog: FileDialog = null  # Export Entities, made on first use (#1709)
var _manage_hint: Label = null
var texture_lock_check: CheckBox = null
var visgroup_list: ItemList = null
## The View Filters rows, and the footer chip that says how many kinds are hidden
## (#1720).
var view_filters_box: VBoxContainer = null
var _view_filter_chip: Button = null
## The classes the rows were last built for, to rebuild when the level's change.
var _view_filter_classes: Dictionary = {}
var visgroup_name_input: LineEdit = null
var visgroup_add_btn: Button = null
var visgroup_add_sel_btn: Button = null
var visgroup_rem_sel_btn: Button = null
var visgroup_rename_btn: Button = null
var visgroup_delete_btn: Button = null
## The highlighted visgroup's Cast Shadows (#1444).
var visgroup_cast_shadow_opt: OptionButton = null
## The highlighted visgroup as the one new work joins, and as left out of the
## bake (#1732).
var visgroup_current_check: CheckBox = null
var visgroup_bake_check: CheckBox = null
var visgroup_lock_check: CheckBox = null
## What is shown apart from the visgroups (#1697): the Hidden chip, the saved views
## and the name a view is saved under.
var view_hidden_label: Label = null
var view_saved_opt: OptionButton = null
var view_name_input: LineEdit = null
var group_sel_btn: Button = null
var ungroup_btn: Button = null
## The Groups list and its buttons (#1723).
var group_list: ItemList = null
var group_rename_btn: Button = null
var group_open_btn: Button = null
var group_add_sel_btn: Button = null
var group_remove_sel_btn: Button = null
var cordon_enabled_check: CheckBox = null
var cordon_region_opt: OptionButton = null
var cordon_remove_btn: Button = null
var cordon_active_check: CheckBox = null
var cordon_name_edit: LineEdit = null
var cordon_min_x: Range = null
var cordon_min_y: Range = null
var cordon_min_z: Range = null
var cordon_max_x: Range = null
var cordon_max_y: Range = null
var cordon_max_z: Range = null
var cordon_from_sel_btn: Button = null
var cordon_add_sel_btn: Button = null

# Wave 2 UI controls
var hollow_thickness: Range = null
var hollow_btn: Button = null
var hollow_detach_btn: Button = null
var hollow_overlap_check: CheckBox = null
var hollow_warning: Label = null
## The hollow the Hollow row is editing, empty while it is describing a new one.
var _active_hollow_id: String = ""
var _hollow_overwrite_ack: String = ""
var move_floor_btn: Button = null
var move_ceiling_btn: Button = null
var snap_to_grid_btn: Button = null
var tie_entity_btn: Button = null
var untie_entity_btn: Button = null
var brush_entity_class_opt: OptionButton = null
var brush_entity_name_edit: LineEdit = null
## The selected brushes' Cast Shadows and Lightmap Scale (#1444, #1438).
var brush_cast_shadow_opt: OptionButton = null
var brush_lightmap_scale_spin: Range = null
var justify_fit_btn: Button = null
var justify_fit_u_btn: Button = null
var justify_fit_v_btn: Button = null
var justify_center_btn: Button = null
var justify_left_btn: Button = null
var justify_right_btn: Button = null
var justify_top_btn: Button = null
var justify_bottom_btn: Button = null
var justify_treat_as_one: CheckBox = null
var uv_align_face_btn: Button = null
var uv_align_world_btn: Button = null
## Align to Edge, and the counts Fit Repeats and Fit Strip use (#1727).
var uv_align_edge_btn: Button = null
var fit_repeats_u: Range = null
var fit_repeats_v: Range = null
var fit_strip_index: Range = null
var fit_strip_count: Range = null
var uv_wrap_btn: Button = null
var uv_link_btn: Button = null
var uv_unlink_btn: Button = null
var uv_select_group_btn: Button = null
var uv_apply_look_btn: Button = null
var clip_btn: Button = null
# Duplicator controls
var dup_count_spin: Range = null
var dup_offset_x: Range = null
var dup_offset_y: Range = null
var dup_offset_z: Range = null
var dup_mode_opt: OptionButton = null
## What the array would make, said before it makes it, and the reason when it
## will not.
var dup_summary_label: Label = null
var dup_create_btn: Button = null
var dup_detach_btn: Button = null
var dup_warning: Label = null
## The array and numbers the user has already been warned about, so a second
## press of Update goes ahead. The counterpart of `_structure_overwrite_ack`.
var _array_overwrite_ack: String = ""
## The array the Duplicate Array section is editing, empty while it is describing
## a new one. The counterpart of `_active_generator_id` for the Structure section.
var _active_duplicator_id: String = ""
## Whether the array ghost has been asked for.
##
## Selecting a brush is not asking about arrays, and a ghost of three offset
## copies beside everything you click would be noise. Turning one of the array
## controls is asking; that arms it, and creating the array, emptying the
## selection or leaving the tab puts it away again.
var _array_ghost_armed: bool = false
var dup_linear_row: HBoxContainer = null
var dup_radial_row: HBoxContainer = null
var dup_grid_row: HBoxContainer = null
var dup_axis_opt: OptionButton = null
var dup_step_spin: Range = null
var dup_fill_check: CheckBox = null
var dup_grid_x: Range = null
var dup_grid_y: Range = null
var dup_grid_z: Range = null
var rotate_snap_spin: Range = null
var _structure_section: HFCollapsibleSection = null
var structure_type_option: OptionButton = null
var structure_fields_box: VBoxContainer = null
## Setting key -> the control that holds it. The dock knows the controls by the
## names the builder gave them rather than by members of its own, which is what
## lets one section serve every generator.
var structure_fields: Dictionary = {}
var structure_create_btn: Button = null
var structure_detach_btn: Button = null
## Re-pick, shown while the section is on a type built along faces (#1414).
var structure_repick_btn: Button = null
var structure_warning: Label = null
## What the settings come to where the builder works something out, such as the
## rise a stair's total height gives each step (#1410). Hidden when it says nothing.
var structure_summary: Label = null
## The Preset row: the presets saved for the chosen type, and Save and Delete.
var structure_preset_option: OptionButton = null
var structure_preset_save_btn: Button = null
var structure_preset_delete_btn: Button = null
## The preset last picked or saved, which the row keeps showing while the fields
## still hold it, even where another preset holds the same.
var _structure_preset_picked: String = ""
## The preset Delete has asked about, so a second press deletes it.
var _structure_preset_delete_ack: String = ""
## The name prompt Save opens, kept so it is not opened twice.
var _structure_preset_dialog: AcceptDialog = null
## The generator the selection belongs to, if any. Empty means the Arch
## section is creating rather than editing.
var _active_generator_id: String = ""
var _structure_custom_origin_set: bool = false
var _structure_custom_origin: Vector3 = Vector3.ZERO
var _structure_yaw_steps: int = 0
var _structure_placing: bool = false

## The structure and settings the user has already been warned about, so a second
## press of Update goes ahead rather than warning again forever.
var _structure_overwrite_ack: String = ""
var dup_rise_spin: Range = null
var rotate_ccw_btn: Button = null
var rotate_cw_btn: Button = null
var flip_btn: Button = null
var reset_rotation_btn: Button = null
var apply_rotation_scale_btn: Button = null
var transform_pivot_opt: OptionButton = null
var mirror_copy_x_check: CheckBox = null
var mirror_copy_y_check: CheckBox = null
var mirror_copy_z_check: CheckBox = null
var mirror_copy_edge_check: CheckBox = null
var mirror_copy_btn: Button = null
# Entity I/O controls
var io_output_name: LineEdit = null
var io_target_name: LineEdit = null
var io_input_name: LineEdit = null
var io_parameter: LineEdit = null
var io_delay: Range = null
var io_fire_once: CheckBox = null
var io_add_btn: Button = null
var _io_wiring_panel = null  # HFIOWiringPanel
## Level state from just before the wiring panel changed something. The panel
## does the work itself, so the undo step is registered after the fact.
var _wiring_before_state: Dictionary = {}
# Entity I/O sections (context-hidden when no entity selected)
var _entity_io_section: HFCollapsibleSection = null
var _io_wiring_section: HFCollapsibleSection = null
# Entity Properties controls
var _entity_props_section: HFCollapsibleSection = null
var _entity_props_controls: Array = []
## The picker a resource property's "..." opens, made on first use, and what the
## pick goes to.
var _entity_resource_dialog: FileDialog = null
var _entity_resource_target: Dictionary = {}
## Plays a sound property's file in the editor.
var _sound_preview: AudioStreamPlayer = null
@warning_ignore_restore("unused_private_class_variable")
# Displacement / Bevel UI controls
var _disp_section: HFCollapsibleSection = null
var _disp_power_spin: Range = null
var _disp_power_apply_btn: Button = null
var _disp_elevation_spin: Range = null
var _disp_create_btn: Button = null
var _disp_destroy_btn: Button = null
var _disp_smooth_btn: Button = null
var _disp_noise_btn: Button = null
var _disp_sew_btn: Button = null
var _disp_sew_group_spin: Range = null
var _disp_paint_mode_opt: OptionButton = null
var _disp_radius_spin: Range = null
var _disp_strength_spin: Range = null
var _bevel_section: HFCollapsibleSection = null
var _inset_section: HFCollapsibleSection = null
var _lightmap_section: HFCollapsibleSection = null
var _perf_summary_label: Label = null
var _bevel_edge_btn: Button = null
var _bevel_inset_btn: Button = null
var _bevel_segments_spin: Range = null
var _bevel_radius_spin: Range = null
var _bevel_inset_dist_spin: Range = null
var _bevel_inset_height_spin: Range = null


func _find_level_root_in(scene: Node) -> Node:
	if not scene:
		return null
	# Check scene root itself
	if _is_level_root(scene):
		return scene
	# Check direct child named "LevelRoot" (fast path)
	var candidate = scene.get_node_or_null("LevelRoot")
	if candidate:
		return candidate
	# Deep search — find any LevelRoot anywhere in the tree
	for child in scene.get_children():
		var found = _find_level_root_recursive(child)
		if found:
			return found
	return null


func _find_level_root_recursive(node: Node) -> Node:
	if _is_level_root(node):
		return node
	for child in node.get_children():
		var found = _find_level_root_recursive(child)
		if found:
			return found
	return null


func _cache_root_properties() -> void:
	root_properties.clear()
	if not connected_root:
		return
	for prop in connected_root.get_property_list():
		var prop_name = prop.get("name", "")
		if prop_name != "":
			root_properties[prop_name] = true


func _root_has_property(prop_name: String) -> bool:
	return root_properties.has(prop_name)


## A resync from the level sets each control in turn, and these three return
## early while it does, as the grid and texture lock handlers do. Writing the
## shown value back put a spin's rounding over the level's value, so a profile
## holding a value between two spin steps read as Custom the moment it was picked.
func _on_setting_toggled(pressed: bool, prop: String) -> void:
	if syncing_grid or _bake_option_held(prop):
		return
	_commit_root_property(prop, pressed, "Set %s" % prop.capitalize(), true)


func _on_setting_float_changed(value: float, prop: String) -> void:
	if syncing_grid or _bake_option_held(prop):
		return
	_commit_root_property(prop, value, "Set %s" % prop.capitalize(), true, UndoRedo.MERGE_ENDS)


func _on_setting_int_changed(value: float, prop: String) -> void:
	if syncing_grid or _bake_option_held(prop):
		return
	_commit_root_property(prop, int(value), "Set %s" % prop.capitalize(), true, UndoRedo.MERGE_ENDS)


func _commit_root_property(
	prop: String,
	new_value: Variant,
	action_name: String = "",
	tag_bake: bool = false,
	merge_mode: int = UndoRedo.MERGE_DISABLE
) -> void:
	if not level_root or not _root_has_property(prop):
		return
	var old_value: Variant = level_root.get(prop)
	if old_value == new_value:
		return
	var label := action_name if action_name != "" else ("Set %s" % prop.capitalize())
	if undo_redo:
		if undo_redo is UndoRedo:
			undo_redo.create_action(label, merge_mode, false)
			undo_redo.add_do_method(
				Callable(self, "_apply_root_property_from_undo").bind(
					level_root, prop, new_value, tag_bake
				)
			)
			undo_redo.add_undo_method(
				Callable(self, "_apply_root_property_from_undo").bind(
					level_root, prop, old_value, tag_bake
				)
			)
		else:
			undo_redo.create_action(label, merge_mode, level_root, false)
			undo_redo.add_do_method(
				self, "_apply_root_property_from_undo", level_root, prop, new_value, tag_bake
			)
			undo_redo.add_undo_method(
				self, "_apply_root_property_from_undo", level_root, prop, old_value, tag_bake
			)
		undo_redo.commit_action(true)
	else:
		_apply_root_property_from_undo(level_root, prop, new_value, tag_bake)


func _apply_root_property_from_undo(
	target_root: Node, prop: String, value: Variant, tag_bake: bool
) -> void:
	if not is_instance_valid(target_root):
		return
	target_root.set(prop, value)
	if tag_bake:
		_tag_bake_setting_change(prop)
	target_root.notify_property_list_changed()
	if target_root == connected_root:
		if prop == "active_material":
			_sync_active_material_from_root()
		else:
			_sync_grid_settings_from_root()
	if Engine.is_editor_hint():
		EditorInterface.mark_scene_as_unsaved()


## True while an export bakes this level on its own profile. The level is on that
## profile only for the bake, so its options are held until the bake ends: a
## change then reached the bake, was put back after it, and a profile pick left an
## undo step that put the export's options back on (#1011). Asking the level
## whether it is still baking means an export that never comes back from its bake
## cannot hold them for good.
func bake_options_held() -> bool:
	return (
		is_instance_valid(_export_baking_level)
		and _export_baking_level == level_root
		and _export_baking_level.is_bake_in_flight()
	)


## True when `prop` is a profile option an export is holding. The controls are
## set back from the level and the dock says why.
func _bake_option_held(prop: String) -> bool:
	if prop not in _lazy_script("res://addons/hammerforge/systems/hf_bake_system.gd").profile_setting_names() or not bake_options_held():
		return false
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").say_bake_options_held(self)
	_sync_grid_settings_from_root()
	return true


func _tag_bake_setting_change(prop: String) -> void:
	if level_root and _lazy_script("res://addons/hammerforge/systems/hf_bake_system.gd").is_bake_setting(prop):
		level_root.tag_full_reconcile()
	# A resync sets every control in turn, and lists the profiles once at its end.
	if prop.begins_with("bake_") and not syncing_grid:
		_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").sync_bake_profile_ui(self)


func _on_debug_toggled(pressed: bool) -> void:
	debug_enabled = pressed
	if level_root and _root_has_property("debug_logging"):
		level_root.set("debug_logging", pressed)


var _grid_command_buttons: Dictionary = {}
var _keymap: HFKeymap = null
var _user_prefs: HFUserPrefs = null


func _connect_setting_signals() -> void:
	HFDockConnections.connect_settings(self)


func set_user_prefs(prefs: HFUserPrefs) -> void:
	_user_prefs = prefs
	_apply_user_prefs()


## Read persisted prefs and apply them to dock controls.
func _apply_user_prefs() -> void:
	if not _user_prefs:
		return
	# Grid snap default
	var snap_val = _user_prefs.get_pref("grid_snap", 0.5)
	if grid_snap and float(snap_val) > 0.0:
		grid_snap.value = float(snap_val)
	# Show HUD
	var hud_vis = _user_prefs.get_pref("show_hud", true)
	if show_hud:
		show_hud.button_pressed = bool(hud_vis)
	if ui_motion:
		ui_motion.selected = clampi(int(_user_prefs.get_pref(HFAccessibility.MOTION_PREF, 0)), 0, 2)
	if ui_language:
		ui_language.selected = maxi(
			0,
			HFTranslationType.LANGUAGE_CHOICES.find(
				str(_user_prefs.get_pref(HFTranslationType.LANGUAGE_PREF, ""))
			)
		)
	_refresh_language_button()
	if translate_status:
		translate_status.set_pressed_no_signal(
			bool(_user_prefs.get_pref("translate_status", false))
		)
	_apply_status_translation()
	_restore_dock_tab()
	if power_user_overlays:
		power_user_overlays.set_pressed_no_signal(
			bool(_user_prefs.get_pref("power_user_overlays", false))
		)
	if size_at_cursor:
		size_at_cursor.set_pressed_no_signal(bool(_user_prefs.get_pref("size_at_cursor", true)))
	if draw_hover_preview:
		draw_hover_preview.set_pressed_no_signal(
			bool(_user_prefs.get_pref("draw_hover_preview", true))
		)
	if show_selection_size:
		show_selection_size.set_pressed_no_signal(
			bool(_user_prefs.get_pref("show_selection_size", false))
		)
	if io_wire_mode_opt:
		io_wire_mode_opt.select(clampi(int(_user_prefs.get_pref("io_wire_mode", 0)), 0, 2))
		_sync_io_wires()
	if material_browser:
		material_browser.set_user_prefs(_user_prefs)
	if overlay_colors_panel:
		overlay_colors_panel.set_user_prefs(_user_prefs)
	if uv_scale_link:
		uv_scale_link.set_pressed_no_signal(bool(_user_prefs.get_pref("uv_scale_linked", false)))
	_apply_uv_snap(
		bool(_user_prefs.get_pref("uv_snap_enabled", true)),
		float(_user_prefs.get_pref("uv_snap_step", UVEditor.DEFAULT_SNAP_STEP))
	)
	if lm_preset_opt:
		lm_preset_opt.select(clampi(int(_user_prefs.get_pref("lightmap_preset", 0)), 0, 3))
	_live_sync_enabled = bool(_user_prefs.get_pref("live_sync_bake", false))
	if live_sync_bake_check:
		live_sync_bake_check.set_pressed_no_signal(_live_sync_enabled)
	_refresh_baked_view_button()
	_lock_baked_enabled = bool(_user_prefs.get_pref("lock_baked_geometry", true))
	if lock_baked_check:
		lock_baked_check.set_pressed_no_signal(_lock_baked_enabled)
	_refresh_lock_baked_button()
	if level_root:
		level_root.set_meta(&"_hf_live_bake_sync_cb", Callable(self, "_resync_live_bake_display"))
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, _live_sync_enabled)
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_baked_lock(level_root, _lock_baked_enabled)
		level_root.set(
			"new_brush_default_nodraw", bool(_user_prefs.get_pref("new_brush_default_nodraw", false))
		)
		level_root.set(
			"new_brush_fallback_grid",
			bool(_user_prefs.get_pref("new_brush_fallback_grid", true))
		)
	# Each tool setting the mapper last used (#1406).
	_lazy_script("res://addons/hammerforge/dock_tool_memory.gd").apply(self)
	# Restore collapsed section state
	for sec_name in _all_sections:
		var collapsed = _user_prefs.get_section_collapsed(sec_name)
		if collapsed != null:
			_all_sections[sec_name].set_expanded(not bool(collapsed))
	# Show welcome panel on first launch
	if _user_prefs.get_pref("show_welcome", true) and not is_instance_valid(_tutorial_wizard):
		_show_welcome_panel()


func _make_context_hint() -> Label:
	var label = Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD
	label.set_meta("hf_theme_role", "muted")
	label.add_theme_color_override("font_color", HFThemeUtils.muted_text(editor_base_control))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.custom_minimum_size = Vector2.ZERO
	return label


func _setup_context_hints() -> void:
	var brush_vbox = brush_tab.get_node_or_null("BrushMargin/BrushVBox") if brush_tab else null
	if brush_vbox:
		_brush_hint = _make_context_hint()
		brush_vbox.add_child(_brush_hint)
		brush_vbox.move_child(_brush_hint, 0)

	var paint_vbox = paint_tab.get_node_or_null("PaintMargin/PaintVBox") if paint_tab else null
	if paint_vbox:
		_paint_hint = _make_context_hint()
		paint_vbox.add_child(_paint_hint)
		paint_vbox.move_child(_paint_hint, 0)

	var ent_vbox = entity_tab.get_node_or_null("EntitiesMargin/EntitiesVBox") if entity_tab else null
	if ent_vbox:
		_entity_hint = _make_context_hint()
		ent_vbox.add_child(_entity_hint)
		ent_vbox.move_child(_entity_hint, 0)

	var manage_vbox = manage_tab.get_node_or_null("ManageMargin/ManageVBox") if manage_tab else null
	if manage_vbox:
		_manage_hint = _make_context_hint()
		manage_vbox.add_child(_manage_hint)
		manage_vbox.move_child(_manage_hint, 0)

	_update_context_hints()


func _setup_simplified_workflow() -> void:
	# Keep the dock's primary path legible: Build -> Materials/Objects -> Level.
	if main_tabs:
		main_tabs.set_tab_title(brush_tab.get_index(), "Build")
		main_tabs.set_tab_title(paint_tab.get_index(), "Materials")
		main_tabs.set_tab_title(entity_tab.get_index(), "Objects")
		main_tabs.set_tab_title(manage_tab.get_index(), "Level")

	if quick_play_btn:
		quick_play_btn.text = "Test Level"
		quick_play_btn.flat = false
		quick_play_btn.theme_type_variation = "FlatButton"
		quick_play_btn.focus_mode = Control.FOCUS_NONE
		quick_play_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		quick_play_btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		quick_play_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		quick_play_btn.custom_minimum_size.y = HFEditorTheme.TOOLBAR_BUTTON_HEIGHT
		quick_play_btn.tooltip_text = "Bake and run the current level"

	if tool_draw:
		tool_draw.custom_minimum_size.x = 52
	if tool_select:
		tool_select.custom_minimum_size.x = 52
	if paint_mode:
		paint_mode.custom_minimum_size.x = 52

	if size_x:
		size_x.suffix = " X m"
		size_x.tooltip_text = "Brush width (X) in metres"
	if size_y:
		size_y.suffix = " Y m"
		size_y.tooltip_text = "Brush height (Y) in metres"
	if size_z:
		size_z.suffix = " Z m"
		size_z.tooltip_text = "Brush depth (Z) in metres"
	if grid_snap:
		grid_snap.step = 0.001
		grid_snap.suffix = " m"
		grid_snap.tooltip_text = "Movement and drawing grid size, in metres"

	# Put infrequent snapping and collision choices behind one collapsed disclosure.
	var brush_vbox := brush_tab.get_node_or_null("BrushMargin/BrushVBox") as VBoxContainer
	if not brush_vbox or _advanced_build_section:
		return
	# Where an active tool's declared settings are built. Hidden until a tool with
	# a schema is in hand, so it does not sit empty on the Build tab.
	_tool_settings_section = HFCollapsibleSection.create("Tool Settings", true)
	_tool_settings_section.visible = false
	brush_vbox.add_child(_tool_settings_section)
	_register_section(_tool_settings_section, "Tool Settings")
	_advanced_build_section = HFCollapsibleSection.create("More build settings", false)
	brush_vbox.add_child(_advanced_build_section)
	_register_section(_advanced_build_section, "More build settings")
	var advanced_content := _advanced_build_section.get_content()
	if not advanced_content:
		return

	var quick_snaps := brush_vbox.get_node_or_null("QuickSnapGrid")
	if quick_snaps:
		quick_snaps.reparent(advanced_content)
	var grid_pos_row := brush_vbox.get_node_or_null("GridPosition")
	if grid_pos_row:
		grid_pos_row.reparent(advanced_content)
	if _snap_mode_row:
		_snap_mode_row.reparent(advanced_content)
	if _draw_on_face_row:
		_draw_on_face_row.reparent(advanced_content)
	if _axis_lock_row:
		_axis_lock_row.reparent(advanced_content)
	var physics_row := brush_vbox.get_node_or_null("PhysicsLayerRow")
	if physics_row:
		physics_row.reparent(advanced_content)
	if _bevel_section:
		_bevel_section.reparent(advanced_content)

	var material_row := brush_vbox.get_node_or_null("MaterialRow")
	if material_row:
		brush_vbox.move_child(_advanced_build_section, material_row.get_index() + 1)

	if snap_grid_btn:
		snap_grid_btn.text = "Grid"
	if snap_vertex_btn:
		snap_vertex_btn.text = "Corners"
	if snap_center_btn:
		snap_center_btn.text = "Centers"
	if snap_edge_btn:
		snap_edge_btn.text = "Edges"
	if snap_perp_btn:
		snap_perp_btn.text = "Perp"


func _update_context_hints() -> void:
	var has_root = level_root != null
	var has_brushes = (
		has_root
		and level_root.has_method("get_live_brush_count")
		and level_root.get_live_brush_count() > 0
	)
	var selection_scope := _current_selection_scope()
	var managed_counts := _get_managed_selection_counts(_selection_nodes)
	var has_selection: bool = (
		selection_scope == DockSelectionScope.MANAGED
		and int(managed_counts["brushes"]) > 0
		and int(managed_counts["entities"]) == 0
	)
	var mixed_selection := selection_scope == DockSelectionScope.MIXED
	var heterogeneous_selection := (
		selection_scope == DockSelectionScope.MANAGED
		and int(managed_counts["brushes"]) > 0
		and int(managed_counts["entities"]) > 0
	)

	if _brush_hint:
		if not has_root:
			_brush_hint.text = "Start here: create the Starter Level above."
		elif not has_brushes:
			_brush_hint.text = "Drag in the 3D viewport to create a solid brush."
		elif mixed_selection:
			_brush_hint.text = "Mixed selection: select only HammerForge objects to edit brushes."
		elif heterogeneous_selection:
			_brush_hint.text = "Select only brushes to use brush editing tools."
		elif has_selection:
			_brush_hint.text = "Brush selected. Edit tools are shown below."
		else:
			_brush_hint.text = "Draw another brush, or choose Select to edit one."

	if _paint_hint:
		if not has_root:
			_paint_hint.text = ""
		elif has_brushes:
			_paint_hint.text = "Choose a paint tool, then drag across the level."
		else:
			_paint_hint.text = "Draw a brush first, then return here to texture and paint it."

	if _entity_hint:
		if has_root:
			_entity_hint.text = "Drag an object into the viewport, then select it to edit."
		else:
			_entity_hint.text = ""

	if _manage_hint:
		_manage_hint.text = (
			"Use Test Level for the one-click path. Check or Bake separately only when needed."
			if has_root
			else ""
		)

	for hint_label in [_brush_hint, _paint_hint, _entity_hint, _manage_hint]:
		if hint_label:
			hint_label.visible = false


func _show_welcome_panel() -> void:
	if is_instance_valid(_tutorial_wizard):
		return
	_tutorial_wizard = null
	var start_step: int = 0
	if _user_prefs:
		start_step = int(_user_prefs.get_pref("tutorial_step", 0))
	# If tutorial was already completed, don't show again
	if start_step >= _lazy_script("res://addons/hammerforge/ui/hf_tutorial_wizard.gd").get_step_count():
		return
	_tutorial_wizard = _lazy_script("res://addons/hammerforge/ui/hf_tutorial_wizard.gd").new()
	_tutorial_wizard.set_user_prefs(_user_prefs)
	_tutorial_wizard.dismissed.connect(_on_tutorial_dismissed)
	_tutorial_wizard.completed.connect(_on_tutorial_completed)
	_tutorial_wizard.action_requested.connect(_on_tutorial_action_requested)
	var vbox = $Margin/VBox
	var tabs: Control = _tabs_host if (_tabs_host and is_instance_valid(_tabs_host)) else main_tabs
	var idx = tabs.get_index()
	vbox.add_child(_tutorial_wizard)
	vbox.move_child(_tutorial_wizard, idx)
	# Always call start() so labels/progress are populated immediately.
	# If level_root is null, the wizard shows text but can't auto-advance
	# until set_root() connects signals later.
	_tutorial_wizard.start(level_root, self, start_step)


func _restart_tutorial() -> void:
	_close_tutorial()
	if _user_prefs:
		_user_prefs.set_pref("show_welcome", true)
		_user_prefs.set_pref("tutorial_step", 0)
		_user_prefs.save()
	_show_welcome_panel()


func _on_tutorial_action_requested(action: String) -> void:
	match action:
		"setup_draw":
			if not level_root:
				_on_create_level_root(true)
			highlight_tab("Brush")
			paint_mode.button_pressed = false
			mode_add.button_pressed = true
			tool_draw.button_pressed = true
			builtin_tool_changed.emit()
			show_toast("Draw is ready - drag in the 3D viewport", 0)
		"setup_subtract":
			highlight_tab("Brush")
			paint_mode.button_pressed = false
			mode_subtract.button_pressed = true
			tool_draw.button_pressed = true
			builtin_tool_changed.emit()
			show_toast("Cut mode is ready - draw through existing geometry", 0)
		"setup_paint":
			highlight_tab("Materials")
			show_toast("Choose a material or face tool", 0)
		"setup_entities":
			highlight_tab("Entities")
			show_toast("Drag an entity into the viewport", 0)
		"setup_bake":
			highlight_tab("Manage")
			var bake_section = _all_sections.get("Playtest & Bake")
			if bake_section:
				bake_section.set_expanded(true)
			show_toast("Validate first, then Bake or Quick Play", 0)
		"quick_play":
			highlight_tab("Manage")
			show_toast("Checking, baking, and starting the level", 0)
			call_deferred("_on_quick_play", true)


func _on_tutorial_dismissed(dont_show_again: bool) -> void:
	if dont_show_again and _user_prefs:
		_user_prefs.set_pref("show_welcome", false)
		_user_prefs.save()
	_close_tutorial()


func _on_tutorial_completed() -> void:
	# Auto-close after a brief delay so user sees the "Done!" message
	if is_instance_valid(_tutorial_wizard):
		var tree := get_tree()
		if tree:
			tree.create_timer(2.0).timeout.connect(
				func():
					if is_instance_valid(self):
						_close_tutorial()
			)


func _close_tutorial() -> void:
	if _tutorial_wizard and is_instance_valid(_tutorial_wizard):
		_tutorial_wizard.queue_free()
		_tutorial_wizard = null


## Highlight a dock tab by name (brief flash effect for tutorial).
func highlight_tab(tab_name: String) -> void:
	var display_name: String = str(TAB_ALIASES.get(tab_name, tab_name))
	if display_name == "Build" and _build_sidebar and is_instance_valid(_build_sidebar):
		if _build_sidebar.has_method("set_collapsed"):
			_build_sidebar.set_collapsed(false)
		return
	if _split_workspace and is_instance_valid(_split_workspace):
		var mod_id := ""
		match display_name:
			"Materials", "Paint":
				mod_id = "uv"
			"Objects", "Entities":
				mod_id = "objects"
			"Level", "Manage":
				mod_id = "level"
		if mod_id != "":
			if _split_workspace.has_method("focus_module") and _split_workspace.focus_module(mod_id):
				return
			detached_tab_requested.emit(display_name)
			return
	var tabs_node = main_tabs
	if not tabs_node:
		return
	for i in tabs_node.get_tab_count():
		if tabs_node.get_tab_title(i) == display_name:
			tabs_node.current_tab = i
			return
	detached_tab_requested.emit(display_name)


func install_split_workspace(ws: Control) -> void:
	_split_workspace = ws
	if _split_workspace == null or not is_instance_valid(_split_workspace):
		return
	if _tabs_host and is_instance_valid(_tabs_host):
		if _split_workspace.get_parent() != _tabs_host:
			if _split_workspace.get_parent():
				_split_workspace.get_parent().remove_child(_split_workspace)
			_tabs_host.add_child(_split_workspace)
		_split_workspace.set_anchors_preset(Control.PRESET_FULL_RECT)
		_split_workspace.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_split_workspace.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_split_workspace.visible = true
	if main_tabs and is_instance_valid(main_tabs):
		main_tabs.visible = false
	if _nav_bar and is_instance_valid(_nav_bar):
		_nav_bar.visible = false
	if _tab_bar and is_instance_valid(_tab_bar):
		_tab_bar.visible = false


func detach_material_browser() -> Control:
	return detach_materials_module()


func detach_materials_module() -> Control:
	if _materials_module_section and is_instance_valid(_materials_module_section):
		var content: Control = (
			_materials_module_section.get_content()
			if _materials_module_section.has_method("get_content")
			else _materials_module_section
		)
		if content and is_instance_valid(content):
			var p := content.get_parent()
			if p:
				p.remove_child(content)
			content.visible = true
			content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			content.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_materials_module_section.visible = false
		if material_browser and is_instance_valid(material_browser):
			material_browser.visible = true
			material_browser.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			material_browser.size_flags_vertical = Control.SIZE_EXPAND_FILL
		return content
	if material_browser and is_instance_valid(material_browser):
		var old_parent := material_browser.get_parent()
		if old_parent:
			old_parent.remove_child(material_browser)
		material_browser.visible = true
		material_browser.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		material_browser.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return material_browser


func detach_uv_tab() -> Control:
	if paint_tab and is_instance_valid(paint_tab):
		if main_tabs and paint_tab.get_parent() == main_tabs:
			main_tabs.remove_child(paint_tab)
		paint_tab.visible = true
		paint_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		paint_tab.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return paint_tab


func detach_objects_logic_tab() -> Control:
	if entity_tab and is_instance_valid(entity_tab):
		if main_tabs and entity_tab.get_parent() == main_tabs:
			main_tabs.remove_child(entity_tab)
		entity_tab.visible = true
		entity_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		entity_tab.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return entity_tab


func detach_object_browser() -> Control:
	var box := _objects_module_container
	if box == null or not is_instance_valid(box):
		box = get_node_or_null("HFObjectsModuleContainer") as SplitContainer
	if box == null or not is_instance_valid(box):
		var old_box := get_node_or_null("HFObjectsModuleContainer")
		if old_box and is_instance_valid(old_box):
			old_box.free()
		box = SplitContainer.new()
		box.name = "HFObjectsModuleContainer"
		box.vertical = true
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.size_flags_vertical = Control.SIZE_EXPAND_FILL
		box.resized.connect(func():
			if not is_instance_valid(box):
				return
			var prev_vert := box.vertical
			var want_horiz := box.size.x >= 620.0 and box.size.x > box.size.y * 1.15
			if box.vertical == want_horiz:
				box.vertical = not want_horiz
			if box.vertical != prev_vert:
				HFEditorTheme.style_split_container(box, editor_base_control)
			var ps := box.get_node_or_null("HFObjectsPropsScroll") as Control
			if ps:
				ps.custom_minimum_size = Vector2(260, 0) if want_horiz else Vector2(0, 120)
		)
	_objects_module_container = box
	HFEditorTheme.style_split_container(box, editor_base_control)
	var props_scroll := box.get_node_or_null("HFObjectsPropsScroll") as ScrollContainer
	var props_box: VBoxContainer = null
	if props_scroll == null or not is_instance_valid(props_scroll):
		props_scroll = ScrollContainer.new()
		props_scroll.name = "HFObjectsPropsScroll"
		props_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		props_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		props_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		props_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		props_scroll.custom_minimum_size = Vector2(0, 120)
		props_box = VBoxContainer.new()
		props_box.name = "HFObjectsPropsBox"
		props_box.add_theme_constant_override("separation", 6)
		props_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		props_scroll.add_child(props_box)
	else:
		props_box = props_scroll.get_node_or_null("HFObjectsPropsBox") as VBoxContainer
	props_scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_objects_props_scroll = props_scroll
	_objects_props_box = props_box
	if object_browser and is_instance_valid(object_browser):
		object_browser.suppress_bottom_grip = true
		if object_browser.get("_grip") is Control and is_instance_valid(object_browser.get("_grip")):
			(object_browser.get("_grip") as Control).visible = false
		var old_parent := object_browser.get_parent()
		if old_parent and old_parent != box:
			old_parent.remove_child(object_browser)
		if object_browser.get_parent() != box:
			box.add_child(object_browser)
		object_browser.visible = true
		object_browser.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		object_browser.size_flags_vertical = Control.SIZE_EXPAND_FILL
		object_browser.size_flags_stretch_ratio = 2.4
	if props_scroll.get_parent() != box:
		box.add_child(props_scroll)
	props_scroll.size_flags_stretch_ratio = 1.0
	props_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	props_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if object_logic_inspector and is_instance_valid(object_logic_inspector):
		var insp_parent := object_logic_inspector.get_parent()
		if insp_parent and insp_parent != props_box:
			insp_parent.remove_child(object_logic_inspector)
		if object_logic_inspector.get_parent() != props_box:
			props_box.add_child(object_logic_inspector)
		object_logic_inspector.setup(editor_base_control, undo_redo)
		object_logic_inspector.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		object_logic_inspector.size_flags_vertical = Control.SIZE_EXPAND_FILL
		if not object_logic_inspector.visibility_changed.is_connected(_sync_objects_props_visibility):
			object_logic_inspector.visibility_changed.connect(_sync_objects_props_visibility)
	for sec_node in [_entity_props_section, _entity_io_section]:
		if sec_node and is_instance_valid(sec_node):
			var sp := (sec_node as Node).get_parent()
			if sp and sp != props_box:
				sp.remove_child(sec_node)
			if (sec_node as Node).get_parent() != props_box:
				props_box.add_child(sec_node)
			(sec_node as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
			(sec_node as Control).size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			if not (sec_node as Control).visibility_changed.is_connected(_sync_objects_props_visibility):
				(sec_node as Control).visibility_changed.connect(_sync_objects_props_visibility)
	_sync_objects_props_visibility()
	return box


func _sync_objects_props_visibility() -> void:
	if _objects_props_scroll == null or not is_instance_valid(_objects_props_scroll):
		return
	var any_visible := false
	if _objects_props_box != null and is_instance_valid(_objects_props_box):
		for ch in _objects_props_box.get_children():
			if ch is Control and (ch as Control).visible:
				any_visible = true
				break
	_objects_props_scroll.visible = any_visible


func detach_level_tab() -> Control:
	if manage_tab and is_instance_valid(manage_tab):
		if main_tabs and manage_tab.get_parent() == main_tabs:
			main_tabs.remove_child(manage_tab)
		manage_tab.visible = true
		manage_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		manage_tab.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_rebuild_tab_bar()
	return manage_tab


## Detach the Build (`brush_tab`) container from `main_tabs` so `plugin.gd` can
## host it in the 3D viewport left sidebar while keeping every dock reference
## intact. Right-hand `main_tabs` retains Paint, Objects, and Level.
func detach_build_tab() -> Control:
	if brush_tab and is_instance_valid(brush_tab):
		if main_tabs and brush_tab.get_parent() == main_tabs:
			main_tabs.remove_child(brush_tab)
		brush_tab.visible = true
		sync_build_mode_visibility()
	_rebuild_tab_bar()
	return brush_tab


## Show Draw-mode controls or Select-mode controls inside the Build panel
## based on the active tool button (`tool_draw` vs `tool_select`).
func sync_build_mode_visibility(force_show_build: bool = false) -> void:
	if not brush_tab or not is_instance_valid(brush_tab):
		return
	var brush_vbox := brush_tab.get_node_or_null("BrushMargin/BrushVBox") as VBoxContainer
	if not brush_vbox:
		return
	var is_select := tool_select != null and tool_select.button_pressed
	var draw_mode := force_show_build or not is_select
	for node_name in [
		"OperationRow",
		"ShapeRow",
		"SidesRow",
		"SizeRow",
		"GridRow",
		"MaterialRow",
	]:
		var row := brush_vbox.get_node_or_null(node_name) as CanvasItem
		if row:
			row.visible = draw_mode
	if _advanced_build_section:
		_advanced_build_section.visible = draw_mode
	if _structure_section:
		var hosted_struct := (
			_build_sidebar != null
			and is_instance_valid(_build_sidebar)
			and _build_sidebar.has_method("is_structure_section_hosted")
			and bool(_build_sidebar.is_structure_section_hosted(_structure_section))
		)
		_structure_section.visible = false if hosted_struct else (draw_mode or str(_active_generator_id) != "")
	var presets_sec := _all_sections.get("Presets") as CanvasItem
	if presets_sec and presets_sec.get_parent() == brush_vbox:
		presets_sec.visible = draw_mode
	var show_sel := is_select and not force_show_build
	if _selection_info_section:
		_selection_info_section.visible = show_sel and _has_selection_info
	if _selection_tools_section:
		_selection_tools_section.visible = show_sel and _has_brush_selection
	if _disp_section:
		_disp_section.visible = show_sel and _has_brush_selection
	# Hide any empty legacy container rows so the floating popover never shows blank boxes.
	for child in brush_vbox.get_children():
		if child is BoxContainer and child.name not in [
			"OperationRow", "ShapeRow", "SidesRow", "SizeRow", "GridRow", "MaterialRow", "PhysicsLayerRow"
		]:
			var has_visible_child := false
			for sub in child.get_children():
				if sub is CanvasItem and (sub as CanvasItem).visible:
					has_visible_child = true
					break
			if not has_visible_child:
				(child as CanvasItem).visible = false


func _on_main_tab_changed(tab_index: int) -> void:
	if _tab_bar and is_instance_valid(_tab_bar) and not _syncing_tab_bar:
		if tab_index >= 0 and tab_index < _tab_bar.tab_count and _tab_bar.current_tab != tab_index:
			_syncing_tab_bar = true
			_tab_bar.current_tab = tab_index
			_syncing_tab_bar = false
	for i in range(_nav_buttons.size()):
		var btn := _nav_buttons[i]
		if btn and is_instance_valid(btn):
			btn.set_pressed_no_signal(i == tab_index)
	_update_dock_scroll_shadow()
	# The tab the mapper works in is where a rebuild — a language switch, an
	# editor restart — puts them back (#1702).
	if not _restoring_tab and _user_prefs and is_instance_valid(main_tabs):
		var opened := main_tabs.get_tab_control(tab_index)
		if opened:
			_save_user_pref("dock_tab", str(opened.name))
			if opened == manage_tab:
				_refresh_lightmap_targets()
	# The Build-tab ghosts leave with the tab. Ahead of the paint guards below,
	# which return early for their own reasons and would otherwise leave a
	# wireframe behind.
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").refresh_structure_preview(self)
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").refresh_array_preview(self)
	if _syncing_paint_tab or not main_tabs:
		return
	var mat_tab_active := main_tabs.get_tab_control(tab_index) == paint_tab
	if not mat_tab_active and face_select_mode and face_select_mode.button_pressed:
		face_select_mode.button_pressed = false
	if not mat_tab_active and has_active_terrain_brush():
		clear_terrain_brush_mode()
		builtin_tool_changed.emit()
	# Keep Floor Paint permanently off on tab switch so browsing Materials never
	# intercepts 3D viewport clicks or spawns paint grid boxes.
	if paint_mode and paint_mode.button_pressed:
		_syncing_paint_tab = true
		paint_mode.set_pressed_no_signal(false)
		_syncing_paint_tab = false
		builtin_tool_changed.emit()


func _on_paint_mode_toggled(_enabled: bool) -> void:
	if paint_mode and paint_mode.button_pressed:
		_syncing_paint_tab = true
		paint_mode.set_pressed_no_signal(false)
		_syncing_paint_tab = false


## A Build tab setting the mapper changed, kept for the next session (#1406).
func _on_build_setting_changed(_value: Variant, key: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_tool_memory.gd").remember(self, key)


## Test > Settings > Reset Tool Settings: every tool setting kept between
## sessions back to its default, the tools' own included (#1406).
func _on_reset_tool_settings() -> void:
	_lazy_script("res://addons/hammerforge/dock_tool_memory.gd").reset(self)
	if _tool_settings_section and _tool_settings_section.visible and _tool_settings_tool:
		show_tool_settings(_tool_settings_tool)
	show_toast("Tool settings are back to their defaults", 0)


## Persist a pref change to disk.
func _save_user_pref(key: String, value: Variant) -> void:
	if not _user_prefs:
		return
	_user_prefs.set_pref(key, value)
	_user_prefs.save()


func _register_section(section: HFCollapsibleSection, section_name: String) -> void:
	_all_sections[section_name] = section
	section.toggled.connect(_on_section_toggled.bind(section_name))


func _on_section_toggled(expanded: bool, section_name: String) -> void:
	if _user_prefs:
		_user_prefs.set_section_collapsed(section_name, not expanded)
		_user_prefs.save()
	if section_name == "Structure":
		# A pull may have changed the project's presets while it was shut.
		_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").sync_structure_presets(self)
		_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").refresh_structure_preview(self)
	if section_name == "Performance" and expanded:
		# Opened, so the numbers in it are however old the last look left them.
		_update_perf_panel()


## Is anybody actually looking at the Performance section?
##
## Its readouts are not label assignments. The vertex estimate walks every brush
## and every face, the paint figure walks every layer, and with chunking on the
## chunk count recollects the whole bake candidate set and the recommendation
## measures the level bounds again. The levels that make that expensive are the
## same ones that make the panel worth opening, so it used to cost the most on
## exactly the scenes that could least afford it, collapsed or not.
##
## Collapsed counts as not looking, and so does sitting on another tab or in a
## hidden dock.
func _is_perf_panel_visible() -> bool:
	var section = _all_sections.get("Performance")
	if not section or not is_instance_valid(section):
		return false
	return section.is_expanded() and section.is_visible_in_tree()


func set_keymap(km: HFKeymap) -> void:
	_keymap = km
	_update_grid_command_tooltips()
	_update_toolbar_shortcut_labels()
	# The tooltips name chords too, and they were applied in _ready(), before
	# the plugin got here with the real keymap.
	if is_node_ready():
		_apply_all_tooltips()


func _update_toolbar_shortcut_labels() -> void:
	if not _keymap:
		return
	if tool_draw:
		var key = _keymap.get_display_string("tool_draw")
		tool_draw.text = "Draw"
		tool_draw.tooltip_text = (
			HFTranslationType
			. t("Draw ({key})\nDrag in the viewport to create a brush")
			. format({"key": key})
		)
	if tool_select:
		var key = _keymap.get_display_string("tool_select")
		tool_select.text = "Select"
		tool_select.tooltip_text = (
			HFTranslationType
			. t("Select ({key})\nClick a brush; Shift adds to selection")
			. format({"key": key})
		)
	if tool_extrude_up:
		var key = _keymap.get_display_string("tool_extrude_up")
		tool_extrude_up.text = "Up"
		tool_extrude_up.tooltip_text = (
			HFTranslationType
			. t("Extrude Up ({key})\nClick face + drag to extrude upward")
			. format({"key": key})
		)
	if tool_extrude_down:
		var key = _keymap.get_display_string("tool_extrude_down")
		tool_extrude_down.text = "Down"
		tool_extrude_down.tooltip_text = (
			HFTranslationType
			. t("Extrude Down ({key})\nClick face + drag to extrude downward")
			. format({"key": key})
		)
	if tool_vertex:
		var key = _keymap.get_display_string("vertex_edit")
		tool_vertex.text = "Vertex"
		tool_vertex.tooltip_text = (
			HFTranslationType
			. t("Vertex Edit ({key})\nSelect and drag brush vertices")
			. format({"key": key})
		)
	if mode_add and mode_subtract:
		var key = _keymap.get_display_string("toggle_operation")
		mode_add.tooltip_text = HFTranslationType.t("Solid brush | Toggle Solid/Cut: {key}").format(
			{"key": key}
		)
		mode_subtract.tooltip_text = (
			HFTranslationType.t("Cut brush | Toggle Solid/Cut: {key}").format({"key": key})
		)
	if paint_mode:
		var key = _keymap.get_display_string("toggle_paint_mode")
		paint_mode.tooltip_text = HFTranslationType.t("Toggle Paint Mode ({key})").format(
			{"key": key}
		)
	if quick_play_btn:
		var key = _keymap.get_display_string("quick_play")
		quick_play_btn.tooltip_text = (
			HFTranslationType.t("Bake the level and run it ({key})").format({"key": key})
		)


func set_editor_interface(iface: EditorInterface) -> void:
	editor_interface = iface
	if editor_interface:
		editor_base_control = EditorInterface.get_base_control()
	_apply_pro_styles()


func set_plugin(p: EditorPlugin) -> void:
	_plugin = p


func set_undo_redo(manager: Object) -> void:
	if undo_redo == manager:
		return
	if undo_redo and undo_redo.has_signal("version_changed"):
		if undo_redo.is_connected(
			"version_changed", Callable(self, "_on_undo_redo_version_changed")
		):
			undo_redo.disconnect("version_changed", Callable(self, "_on_undo_redo_version_changed"))
	undo_redo = manager
	if undo_redo and undo_redo.has_signal("version_changed"):
		if not undo_redo.is_connected(
			"version_changed", Callable(self, "_on_undo_redo_version_changed")
		):
			undo_redo.connect("version_changed", Callable(self, "_on_undo_redo_version_changed"))
	_refresh_history_list()


func record_history(action_name: String) -> void:
	if action_name == "":
		return
	if not undo_redo:
		return
	var version = _get_undo_version()
	history_entries.append({"name": action_name, "version": version})
	if history_entries.size() > history_max:
		history_entries.pop_front()
	_refresh_history_list()
	# Also record into the rich history browser
	if history_browser:
		history_browser.record_entry(action_name, version)


func apply_editor_styles(base_control: Control) -> void:
	if not base_control:
		return
	editor_base_control = base_control
	var foreground_style = _resolve_stylebox(base_control, "PanelForeground", "EditorStyles")
	var panel_style = _resolve_stylebox(base_control, "panel", "PanelContainer")
	var inspector_style = _resolve_stylebox(base_control, "panel", "EditorInspector")
	var dock_sb: StyleBox = null
	if foreground_style:
		dock_sb = foreground_style.duplicate()
	elif inspector_style:
		dock_sb = inspector_style.duplicate()
	elif panel_style:
		dock_sb = panel_style.duplicate()
	if dock_sb:
		dock_sb.content_margin_left = 0.0
		dock_sb.content_margin_right = 0.0
		dock_sb.content_margin_top = 0.0
		dock_sb.content_margin_bottom = 0.0
		add_theme_stylebox_override("panel", dock_sb)
	if main_tabs:
		var tab_panel := _resolve_stylebox(base_control, "panel", "TabContainer")
		if tab_panel:
			var tight_tab := tab_panel.duplicate()
			tight_tab.content_margin_left = 0.0
			tight_tab.content_margin_right = 0.0
			tight_tab.content_margin_top = 2.0
			tight_tab.content_margin_bottom = 0.0
			main_tabs.add_theme_stylebox_override("panel", tight_tab)
	_apply_pro_styles()


func _resolve_stylebox(base_control: Control, style_name: String, type_name: String) -> StyleBox:
	return HFEditorTheme.resolve_stylebox(base_control, style_name, type_name)


func _apply_pro_styles() -> void:
	if not is_inside_tree():
		return
	_setup_toolbar_icons()
	_style_text_toolbar_buttons()
	_refresh_shape_palette_icons()
	_style_snap_buttons()
	refresh_theme_colors()


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED and is_inside_tree():
		if _refreshing_theme or _theme_refresh_queued:
			return
		_theme_refresh_queued = true
		call_deferred("refresh_theme_colors")


## Re-apply EditorTheme semantic colors and icons after theme/color/font changes.
func refresh_theme_colors() -> void:
	_theme_refresh_queued = false
	if not is_inside_tree() or _refreshing_theme:
		return
	_refreshing_theme = true
	var base := editor_base_control
	var err_col := HFThemeUtils.error_color(base)
	var warn_col := HFThemeUtils.warning_color(base)
	var accent_col := HFThemeUtils.accent(base)
	var muted_col := HFThemeUtils.muted_text(base)

	if _autosave_warning and is_instance_valid(_autosave_warning):
		_autosave_warning.add_theme_color_override("font_color", err_col)
	if clear_cuts_btn and is_instance_valid(clear_cuts_btn):
		clear_cuts_btn.add_theme_color_override("font_color", err_col)
	if _split_workspace and is_instance_valid(_split_workspace) and _split_workspace.has_method("refresh_theme"):
		_split_workspace.refresh_theme(base)
	if clear_btn and is_instance_valid(clear_btn):
		clear_btn.add_theme_color_override("font_color", err_col)
	if _axis_lock_x and is_instance_valid(_axis_lock_x):
		_axis_lock_x.add_theme_color_override(
			"font_pressed_color", _get_editor_color("axis_x_color", Color(1.0, 0.3, 0.3))
		)
	if _axis_lock_y and is_instance_valid(_axis_lock_y):
		_axis_lock_y.add_theme_color_override(
			"font_pressed_color", _get_editor_color("axis_y_color", Color(0.3, 1.0, 0.3))
		)
	if _axis_lock_z and is_instance_valid(_axis_lock_z):
		_axis_lock_z.add_theme_color_override(
			"font_pressed_color", _get_editor_color("axis_z_color", Color(0.3, 0.5, 1.0))
		)

	for root_node in [self, brush_tab]:
		if root_node and is_instance_valid(root_node):
			_apply_theme_roles_recursive(root_node, muted_col, accent_col, warn_col, err_col)

	_setup_toolbar_icons()
	_style_text_toolbar_buttons()
	_style_dock_tab_bar()
	_style_native_tab_spacing()
	_style_entity_palette_container()
	_refresh_category_headers()
	_rebuild_tab_bar()
	_update_perf_label()
	if level_root and is_instance_valid(level_root):
		_update_perf_panel()
	_refreshing_theme = false


func _apply_theme_roles_recursive(
	node: Node, muted_col: Color, accent_col: Color, warn_col: Color, err_col: Color
) -> void:
	if node is PanelContainer and node.has_meta("hf_check_pill"):
		HFUIFactory.refresh_check_row(node as PanelContainer, editor_base_control)
	if node is Button and node.has_meta("hf_svg_tint"):
		_lazy_script("res://addons/hammerforge/ui/paint_tab_builder.gd").apply_svg_tint(node as Button, editor_base_control)
	if node is Control and node.has_meta("hf_theme_role"):
		match str(node.get_meta("hf_theme_role")):
			"muted":
				(node as Control).add_theme_color_override("font_color", muted_col)
			"accent":
				(node as Control).add_theme_color_override("font_color", accent_col)
			"warning":
				(node as Control).add_theme_color_override("font_color", warn_col)
			"error":
				(node as Control).add_theme_color_override("font_color", err_col)
	for child in node.get_children():
		_apply_theme_roles_recursive(child, muted_col, accent_col, warn_col, err_col)


## "CN", "?" and the icon-less "i" carry a word instead of an editor icon, so
## _setup_toolbar_icons() never reaches them: they keep the editor Button font
## and a taller minimum height, and an HBoxContainer row is as tall as its
## tallest child. Give them the same type scale as the icon buttons, or the
## strip reads as two rows.
func _style_text_toolbar_buttons() -> void:
	if tool_draw == null:
		return
	var toolbar := tool_draw.get_parent()
	if toolbar == null:
		return
	for child in toolbar.get_children():
		var button := child as Button
		if button == null:
			continue
		button.flat = false
		if button is MenuButton:
			button.theme_type_variation = "FlatMenuButton"
		else:
			button.theme_type_variation = "FlatButton"
		button.remove_theme_font_size_override("font_size")
		button.custom_minimum_size.y = HFEditorTheme.TOOLBAR_BUTTON_HEIGHT


func _style_snap_buttons() -> void:
	for button in snap_buttons:
		if not button:
			continue
		button.flat = true
		button.focus_mode = Control.FOCUS_NONE


func _setup_toolbar_icons() -> void:
	_set_toolbar_button_icon(tool_draw, ["Edit", "ToolEdit"], "Draw")
	_set_toolbar_button_icon(tool_select, ["ToolSelect", "Select"], "Select")
	if paint_mode:
		_set_toolbar_button_icon(paint_mode, ["Paint", "Brush", "ToolPaint"], "Paint")
	if tool_extrude_up:
		_set_toolbar_button_icon(tool_extrude_up, ["MoveUp", "ArrowUp", "ToolMove"], "Up")
	if tool_extrude_down:
		_set_toolbar_button_icon(tool_extrude_down, ["MoveDown", "ArrowDown", "ToolMove"], "Down")
	if tool_vertex:
		_set_toolbar_button_icon(tool_vertex, ["EditPivot", "ToolMove"], "Vertex")
	if _command_palette_btn:
		_set_toolbar_button_icon(
			_command_palette_btn,
			["Keyboard", "Tools", "Search"],
			"⌘",
		)
		if _command_palette_btn.icon:
			_command_palette_btn.text = ""
	if quick_play_btn:
		quick_play_btn.flat = false
		quick_play_btn.theme_type_variation = "FlatButton"
		quick_play_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		quick_play_btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		quick_play_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		quick_play_btn.custom_minimum_size.y = HFEditorTheme.TOOLBAR_BUTTON_HEIGHT
		quick_play_btn.add_theme_constant_override("icon_max_width", 16)
		quick_play_btn.add_theme_constant_override("h_separation", 4)
		_set_toolbar_button_icon(quick_play_btn, ["Play", "MainPlay"], "▶")
		quick_play_btn.text = HFTranslationType.t("Test Level")
	if _toolbar_bake_btn and is_instance_valid(_toolbar_bake_btn):
		_toolbar_bake_btn.flat = false
		_toolbar_bake_btn.theme_type_variation = "FlatButton"
		_toolbar_bake_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_toolbar_bake_btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		_toolbar_bake_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_toolbar_bake_btn.custom_minimum_size.y = HFEditorTheme.TOOLBAR_BUTTON_HEIGHT
		_toolbar_bake_btn.add_theme_constant_override("icon_max_width", 16)
		_toolbar_bake_btn.add_theme_constant_override("h_separation", 4)
		_set_toolbar_button_icon(_toolbar_bake_btn, ["Bake", "BakedLightmap"], "")
		_toolbar_bake_btn.text = HFTranslationType.t("Bake")
	_refresh_lock_baked_button()
	if create_entity_btn:
		create_entity_btn.icon = _find_editor_icon(["Add", "New"])
		create_entity_btn.add_theme_constant_override("icon_max_width", 16)
	if rotate_ccw_btn:
		rotate_ccw_btn.icon = _find_editor_icon(["RotateLeft", "UndoRedo"])
		rotate_ccw_btn.add_theme_constant_override("icon_max_width", 16)
	if rotate_cw_btn:
		rotate_cw_btn.icon = _find_editor_icon(["RotateRight", "Redo"])
		rotate_cw_btn.add_theme_constant_override("icon_max_width", 16)
	for btn in entity_palette_buttons:
		if btn and is_instance_valid(btn) and "entity_def" in btn:
			var e_icon := _resolve_entity_icon(btn.entity_def)
			if e_icon:
				btn.icon = e_icon
	if _dock_search_edit:
		_dock_search_edit.right_icon = _find_editor_icon(["Search", "Zoom"])
	if _guide_btn:
		# The guide is the one toolbar button that is found beside an icon, not by
		# reading it, so it carries no word: the `i` is the fallback for a theme
		# with no icon under either name.
		_set_toolbar_button_icon(_guide_btn, ["Info", "Help"], "i")
		if _guide_btn.icon:
			_guide_btn.text = ""
	if _language_btn:
		_refresh_language_button()
	if _hf_menu_btn:
		_hf_menu_btn.flat = false
		_hf_menu_btn.theme_type_variation = "FlatMenuButton"
		_hf_menu_btn.custom_minimum_size.y = HFEditorTheme.TOOLBAR_BUTTON_HEIGHT
		var menu_icon := _find_editor_icon(["TripleBar", "GuiTabMenuHl", "CollapseMenu"])
		if menu_icon:
			_hf_menu_btn.icon = menu_icon
			_hf_menu_btn.text = ""
		else:
			_hf_menu_btn.text = "☰"
	_apply_toolbar_tooltips()


func _apply_toolbar_tooltips() -> void:
	var draw_key := _keymap.get_display_string("tool_draw") if _keymap else "D"
	var select_key := _keymap.get_display_string("tool_select") if _keymap else "S"
	var operation_key := _keymap.get_display_string("toggle_operation") if _keymap else "Q"
	var paint_key := _keymap.get_display_string("toggle_paint_mode") if _keymap else "Shift+P"
	_set_tooltip(tool_draw, "Draw (%s)\nDrag: create brush | Alt: height-only" % draw_key)
	_set_tooltip(tool_select, "Select (%s)\nClick: select | Shift: add | Ctrl: toggle" % select_key)
	_set_tooltip(mode_add, "Solid brush\nDrag to add geometry | Toggle: %s" % operation_key)
	_set_tooltip(
		mode_subtract, "Cut brush\nDrag through solids to carve | Toggle: %s" % operation_key
	)
	if paint_mode:
		_set_tooltip(
			paint_mode, "Paint Mode (%s)\nToggle between building and painting" % paint_key
		)
	if _command_palette_btn:
		_set_tooltip(_command_palette_btn, "Find any HammerForge action (Ctrl+K)")
	if _guide_btn:
		_set_tooltip(_guide_btn, "Restart the interactive getting-started guide")


func _set_tooltip(control: Control, text: String) -> void:
	HFTooltipText.set_tooltip(control, text)


func _apply_all_tooltips() -> void:
	_update_grid_command_tooltips()
	HFTooltipText.apply_all(self)
	HFTooltipText.apply_snap_buttons(snap_buttons)


func _set_toolbar_button_icon(button: Button, icon_names: Array, fallback_text: String) -> void:
	HFEditorTheme.style_toolbar_button(editor_base_control, self, button, icon_names, fallback_text)


func _refresh_shape_palette_icons() -> void:
	if not shape_select:
		return
	for index in range(shape_select.get_item_count()):
		var shape_id = shape_select.get_item_id(index)
		var shape_key = str(shape_id_to_key.get(shape_id, ""))
		if shape_key == "":
			continue
		var icon = _resolve_shape_icon(shape_key)
		if icon:
			shape_select.set_item_icon(index, icon)
		else:
			shape_select.set_item_icon(index, null)


func _resolve_shape_icon(shape_key: String) -> Texture2D:
	var hammerforge_icon := HFShapeIcons.get_icon(shape_key)
	if hammerforge_icon:
		return hammerforge_icon
	var candidates = shape_icon_candidates.get(shape_key, [])
	return _find_editor_icon(candidates)


func _find_editor_icon(icon_names: Array) -> Texture2D:
	return HFEditorTheme.find_editor_icon(editor_base_control, self, icon_names)


func _get_editor_color(color_name: String, fallback: Color) -> Color:
	return HFEditorTheme.get_editor_color(editor_base_control, self, color_name, fallback)


func _get_scene_undo_redo() -> UndoRedo:
	return _lazy_script("res://addons/hammerforge/ui/hf_undo_nav.gd").get_scene_undo_redo(undo_redo, level_root)


func _get_undo_version() -> int:
	var ur := _get_scene_undo_redo()
	if ur:
		return ur.get_version()
	return history_entries.size()


func _refresh_history_list() -> void:
	if history_list:
		history_list.clear()
		var current_version = _get_undo_version()
		for entry in history_entries:
			var entry_name = str(entry.get("name", ""))
			var version = int(entry.get("version", 0))
			var prefix = "• " if version <= current_version else "  "
			history_list.add_item(prefix + entry_name)
	_update_history_buttons()


func _update_history_buttons() -> void:
	if not undo_btn or not redo_btn:
		return
	var ur := _get_scene_undo_redo()
	if ur:
		undo_btn.disabled = not ur.has_undo()
		redo_btn.disabled = not ur.has_redo()
	else:
		undo_btn.disabled = true
		redo_btn.disabled = true


func _on_undo_redo_version_changed() -> void:
	_refresh_history_list()
	# A step taken or undone during a UV corner drag leaves what its press
	# recorded out of date, so the drag is called off rather than recorded.
	if uv_editor:
		uv_editor.cancel_drag()
	_refind_uv_face()


func _on_history_undo() -> void:
	var ur := _get_scene_undo_redo()
	if ur and ur.has_undo():
		ur.undo()


func _on_history_redo() -> void:
	var ur := _get_scene_undo_redo()
	if ur and ur.has_redo():
		ur.redo()


func _on_history_navigate(version: int) -> void:
	_lazy_script("res://addons/hammerforge/ui/hf_undo_nav.gd").navigate_to_version(_get_scene_undo_redo(), version)


# ===========================================================================
# UI builders — construct Paint and Manage tabs with collapsible sections
# ===========================================================================


func _make_label_row(label_text: String, control: Control) -> HBoxContainer:
	return HFUIFactory.make_label_row(label_text, control)


func _make_spin(min_val: float, max_val: float, step_val: float, default_val: float) -> Range:
	return HFUIFactory.make_spin(min_val, max_val, step_val, default_val)


func _make_check(label_text: String, default_on: bool = false) -> CheckBox:
	return HFUIFactory.make_check(label_text, default_on)


func _make_button(label_text: String) -> Button:
	return HFUIFactory.make_button(label_text)


func _build_paint_tab() -> void:
	var root_vbox = paint_tab.get_node_or_null("PaintMargin/PaintVBox") if paint_tab else null
	if not root_vbox:
		return
	var builder = _lazy_script("res://addons/hammerforge/ui/paint_tab_builder.gd").new(self)
	builder.build(root_vbox)


func _rebuild_entity_props(entity: Node3D) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").rebuild_entity_props(self, entity)


func _on_entities_prop_changed(value: Variant, entities: Array, prop_name: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entities_prop_changed(self, value, entities, prop_name)


func _on_entities_prop_enum_changed(
	index: int, entities: Array, prop_name: String, enum_vals: Array
) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entities_prop_enum_changed(self, index, entities, prop_name, enum_vals)


func _on_entities_prop_vec3_changed(
	value: float, entities: Array, prop_name: String, axis_index: int
) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entities_prop_vec3_changed(self, value, entities, prop_name, axis_index)


func _on_entity_prop_reset(entities: Array, prop_name: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").reset_to_default(self, entities, [prop_name])


func _on_entity_reset_all(entities: Array) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").reset_to_default(self, entities, [])


func _on_entity_write_defaults(entities: Array) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").write_defaults(self, entities)


func _on_entity_keep_toggled(keep: bool, entity: Node3D, prop_name: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entity_keep_toggled(self, keep, entity, prop_name)


func _on_entity_keep_wiring_toggled(keep: bool, entity: Node3D) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entity_keep_wiring_toggled(self, keep, entity)


func _on_entity_clear_kept(entity: Node3D) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entity_clear_kept(self, entity)


func _clear_entity_props() -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").clear_entity_props(self)


func _on_entity_resource_pick(
	entity: Node3D, prop_name: String, resource_type: String, field: LineEdit
) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").pick_entity_resource(self, entity, prop_name, resource_type, field)


func _on_entity_resource_picked(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entity_resource_picked(self, path)


func _on_entity_sound_preview(field: LineEdit) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").toggle_sound_preview(self, field.text)


func _on_bake_issue_select(node: Node, other: Node = null) -> void:
	if not is_instance_valid(node) or not editor_interface:
		return
	var selection = EditorInterface.get_selection()
	if selection:
		selection.clear()
		selection.add_node(node)
		if other != null and is_instance_valid(other):
			selection.add_node(other)


## Select every brush of one kind of finding (#1708).
func _on_bake_issue_select_all(nodes: Array) -> void:
	if not editor_interface:
		return
	var selection = EditorInterface.get_selection()
	if selection:
		selection.clear()
		for node in nodes:
			if node is Node and is_instance_valid(node):
				selection.add_node(node)


func _on_keep_first(later: Array) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").keep_first(self, later)


func _on_bake_issue_fix(fix: String, node: Variant) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_issue_fix(self, fix, node)


## The read-only banner, under the one that says there is no level.
func _build_format_banner() -> void:
	if format_banner != null or no_root_banner == null:
		return
	format_banner = Label.new()
	format_banner.name = "FormatBanner"
	format_banner.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	format_banner.set_meta("hf_theme_role", "warning")
	format_banner.add_theme_color_override("font_color", HFThemeUtils.warning_color(editor_base_control))
	format_banner.visible = false
	var holder := no_root_banner.get_parent()
	holder.add_child(format_banner)
	holder.move_child(format_banner, no_root_banner.get_index() + 1)


## What the banner says for the open level, or "" when it can be written.
func format_banner_text() -> String:
	if level_root == null or not is_instance_valid(level_root):
		return ""
	if not level_root.has_method("format_refusal"):
		return ""
	var reason: String = level_root.format_refusal()
	if reason == "":
		return ""
	return (
		(
			"Read only: this level %s. Save Level and autosave are off. Saving the scene with "
			+ "Ctrl+S will drop what that build added; open it there instead."
		)
		% reason
	)


func _refresh_format_banner() -> void:
	if format_banner == null:
		return
	var text := format_banner_text()
	format_banner.visible = text != ""
	if format_banner.text != text:
		format_banner.text = text


## Say so once, in a dialog, when a level a newer build saved is opened here.
func _warn_about_a_newer_level() -> void:
	var text := format_banner_text()
	if text == "" or _format_warned.has(level_root.get_instance_id()):
		return
	_format_warned[level_root.get_instance_id()] = true
	var dialog := AcceptDialog.new()
	dialog.title = "Level saved by a newer HammerForge"
	dialog.dialog_text = text
	dialog.confirmed.connect(dialog.queue_free)
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	if is_inside_tree():
		dialog.popup_centered()


func _on_finding_accept(finding: Dictionary) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").open_accept_dialog(self, finding)


func _on_finding_unaccept(key: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").unaccept_finding(self, key)


func _on_show_accepted_toggled(_pressed: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").render_findings(self)


func _on_validate_check_toggled(index: int) -> void:
	if validate_checks_btn == null:
		return
	var popup := validate_checks_btn.get_popup()
	var on := not popup.is_item_checked(index)
	popup.set_item_checked(index, on)
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").set_check_runs(self, str(popup.get_item_metadata(index)), on)


## Fill the Checks menu with each kind of check, ticked when the project runs it.
func _on_validate_checks_about_to_popup() -> void:
	if validate_checks_btn == null:
		return
	var popup := validate_checks_btn.get_popup()
	popup.clear()
	for kind in HFValidationChecks.KINDS:
		popup.add_check_item(str(HFValidationChecks.KINDS[kind]))
		var index := popup.item_count - 1
		popup.set_item_metadata(index, kind)
		popup.set_item_checked(index, HFValidationChecks.runs(kind))


## An edit to the level, for the findings list to check again once it settles.
func _on_root_brush_findings_changed(brush_id: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").note_findings_change(self, brush_id, false)


func _on_root_entity_findings_changed(_node: Node) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").note_findings_change(self, "", true)


func _on_findings_settled() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").settle_findings(self)


## Record a spawn the dock created or moved, as one undo step each.
func _commit_spawn_create(before_state: Dictionary) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").record_spawn_create_undo(self, before_state)


func _commit_spawn_move(before_state: Dictionary) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").record_spawn_move_undo(self, before_state)


func _on_entity_preset_selected(
	index: int, entity: Node3D, definition: Dictionary, presets: PackedStringArray
) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entity_preset_selected(self, index, entity, definition, presets)


func _on_entity_prop_changed(value: Variant, entity: Node3D, prop_name: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entity_prop_changed(self, value, entity, prop_name)


func _on_entity_prop_enum_changed(
	index: int, entity: Node3D, prop_name: String, enum_vals: Array
) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entity_prop_enum_changed(self, index, entity, prop_name, enum_vals)


func _on_entity_prop_vec3_changed(
	value: float, entity: Node3D, prop_name: String, axis_index: int
) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_entity_prop_vec3_changed(self, value, entity, prop_name, axis_index)


func _can_edit_selected_entity(entity: Node3D) -> bool:
	return _lazy_script("res://addons/hammerforge/dock_entity_handler.gd").can_edit_selected_entity(self, entity)


# ---------------------------------------------------------------------------
# External Tool Settings — auto-generated UI from HFEditorTool.get_settings_schema()
# ---------------------------------------------------------------------------

var _tool_settings_controls: Array = []
const HFEditorToolType = preload("hf_editor_tool.gd")
## The tool whose settings the section shows, so Reset Tool Settings can show
## them again at their defaults.
var _tool_settings_tool = null


## Show the active tool's declared settings, or nothing when it has none.
##
## `HFToolRegistry.activate_tool()` calls this through the callback it is handed,
## which is how `get_settings_schema()` - the one documented way a custom tool
## exposes anything adjustable - reaches the mapper. `set_setting()` has no other
## route from the UI, so before this the whole declaration produced no controls.
func show_tool_settings(tool) -> void:
	_tool_settings_tool = tool
	if not _tool_settings_section:
		return
	var content := _tool_settings_section.get_content()
	if not content:
		return
	rebuild_tool_settings(tool, content)
	_tool_settings_section.visible = not _tool_settings_controls.is_empty()


## Rebuild the tool settings panel from an external tool's schema.
func rebuild_tool_settings(tool: HFEditorToolType, parent: Control) -> void:
	_clear_tool_settings()
	if not tool:
		return
	var schema: Array = tool.get_settings_schema()
	if schema.is_empty():
		return
	for prop in schema:
		if not (prop is Dictionary):
			continue
		var prop_name: String = str(prop.get("name", ""))
		if prop_name == "" or bool(prop.get("hidden", false)):
			continue
		var prop_type: String = str(prop.get("type", "string"))
		var prop_label: String = str(prop.get("label", prop_name))
		var current_val: Variant = tool.get_setting(prop_name)
		var row = HBoxContainer.new()
		parent.add_child(row)
		_tool_settings_controls.append(row)
		var lbl = Label.new()
		lbl.text = prop_label + ":"
		lbl.custom_minimum_size.x = 70
		row.add_child(lbl)
		match prop_type:
			"bool":
				var cb = CheckBox.new()
				cb.button_pressed = bool(current_val) if current_val != null else false
				cb.toggled.connect(_on_tool_setting_changed.bind(tool, prop_name))
				row.add_child(cb)
			"int":
				var sb = SpinBox.new()
				sb.step = 1
				sb.min_value = float(prop.get("min", 0))
				sb.max_value = float(prop.get("max", 100))
				sb.value = int(current_val) if current_val != null else 0
				sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				sb.value_changed.connect(_on_tool_setting_changed.bind(tool, prop_name))
				row.add_child(sb)
			"float":
				var sb = SpinBox.new()
				sb.step = 0.01
				sb.min_value = float(prop.get("min", 0.0))
				sb.max_value = float(prop.get("max", 100.0))
				sb.value = float(current_val) if current_val != null else 0.0
				sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				sb.value_changed.connect(_on_tool_setting_changed.bind(tool, prop_name))
				row.add_child(sb)
			"string":
				var le = LineEdit.new()
				le.text = str(current_val) if current_val != null else ""
				le.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				le.text_changed.connect(_on_tool_setting_changed.bind(tool, prop_name))
				row.add_child(le)
			"enum":
				var ob = OptionButton.new()
				var options: Array = Array(prop.get("options", []))
				for opt in options:
					ob.add_item(str(opt))
				# The value is the option's index, as the tools read it.
				var idx: int = int(current_val) if current_val is int or current_val is float else 0
				if idx >= 0 and idx < options.size():
					ob.select(idx)
				ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				ob.item_selected.connect(_on_tool_setting_enum_changed.bind(tool, prop_name))
				row.add_child(ob)
			"color":
				var cp = ColorPickerButton.new()
				cp.color = current_val if current_val is Color else Color.WHITE
				cp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				cp.color_changed.connect(_on_tool_setting_changed.bind(tool, prop_name))
				row.add_child(cp)


func _clear_tool_settings() -> void:
	for ctrl in _tool_settings_controls:
		if is_instance_valid(ctrl):
			ctrl.queue_free()
	_tool_settings_controls.clear()


func _on_tool_setting_changed(value: Variant, tool: HFEditorToolType, prop_name: String) -> void:
	if tool:
		tool.set_setting(prop_name, value)


## The index, not the option's label: the tools read an enum into an int, so a
## label handed over here was an error on the next build that read it.
func _on_tool_setting_enum_changed(index: int, tool: HFEditorToolType, prop_name: String) -> void:
	if tool:
		tool.set_setting(prop_name, index)


func _build_entity_io_section() -> void:
	var entities_vbox = entity_tab.get_node_or_null("EntitiesMargin/EntitiesVBox") if entity_tab else null
	if not entities_vbox:
		return
	var builder = _lazy_script("res://addons/hammerforge/ui/entity_tab_builder.gd").new(self)
	builder.build(entities_vbox)


func _build_manage_tab() -> void:
	var root_vbox = manage_tab.get_node_or_null("ManageMargin/ManageVBox") if manage_tab else null
	if not root_vbox:
		return
	var builder = _lazy_script("res://addons/hammerforge/ui/manage_tab_builder.gd").new(self)
	builder.build(root_vbox)


func _build_selection_tools_section() -> void:
	var brush_vbox = brush_tab.get_node_or_null("BrushMargin/BrushVBox") if brush_tab else null
	if not brush_vbox:
		return
	var builder = _lazy_script("res://addons/hammerforge/ui/selection_tools_builder.gd").new(self)
	builder.build(brush_vbox)


func _build_displacement_bevel_section() -> void:
	var brush_vbox = brush_tab.get_node_or_null("BrushMargin/BrushVBox") if brush_tab else null
	if not brush_vbox:
		return
	# Displacement and Face Inset act on the face Face Select picked, so they sit
	# on the Paint tab beside it, under Face Tools. Face Select closes when the
	# mapper leaves that tab and drops its picks, so on the Build tab neither had
	# a face (#1527).
	var face_tools: VBoxContainer = (
		_face_tools_section.get_content() if _face_tools_section else brush_vbox
	)
	# --- Displacement Section ---
	_disp_section = HFCollapsibleSection.create("Displacement", false)
	face_tools.add_child(_disp_section)
	var dbox: VBoxContainer = _disp_section.get_content()
	# Create / Destroy row
	var cd_row = HBoxContainer.new()
	_disp_create_btn = Button.new()
	_disp_create_btn.text = "Create"
	_disp_create_btn.tooltip_text = "Create displacement on selected quad face"
	_disp_create_btn.pressed.connect(_on_disp_create)
	cd_row.add_child(_disp_create_btn)
	_disp_destroy_btn = Button.new()
	_disp_destroy_btn.text = "Destroy"
	_disp_destroy_btn.tooltip_text = "Remove displacement from selected face"
	_disp_destroy_btn.pressed.connect(_on_disp_destroy)
	cd_row.add_child(_disp_destroy_btn)
	dbox.add_child(cd_row)
	# Power
	var pow_ctrl := HBoxContainer.new()
	pow_ctrl.add_theme_constant_override("separation", 4)
	_disp_power_spin = HFUIFactory.make_editor_spin(2, 4, 1, 3)
	_disp_power_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_disp_power_spin.tooltip_text = (
		"Subdivision: 2=5x5, 3=9x9, 4=17x17"
		+ "\nUsed by Create, and by Apply for a face that already has a displacement"
	)
	pow_ctrl.add_child(_disp_power_spin)
	_disp_power_apply_btn = Button.new()
	_disp_power_apply_btn.text = "Apply"
	_disp_power_apply_btn.tooltip_text = ("Change the selected displacement to this power, keeping the sculpt")
	_disp_power_apply_btn.pressed.connect(_on_disp_set_power)
	pow_ctrl.add_child(_disp_power_apply_btn)
	dbox.add_child(HFUIFactory.make_label_row("Power", pow_ctrl))
	# Elevation
	_disp_elevation_spin = HFUIFactory.make_editor_spin(0.01, 100.0, 0.1, 1.0)
	_disp_elevation_spin.tooltip_text = "Scale multiplier for displacement heights"
	_disp_elevation_spin.value_changed.connect(_on_disp_elevation_changed)
	dbox.add_child(HFUIFactory.make_label_row("Elevation", _disp_elevation_spin))
	# Paint mode
	_disp_paint_mode_opt = HFUIFactory.fit_option(OptionButton.new())
	_disp_paint_mode_opt.add_item("Raise", 0)
	_disp_paint_mode_opt.add_item("Lower", 1)
	_disp_paint_mode_opt.add_item("Smooth", 2)
	_disp_paint_mode_opt.add_item("Noise", 3)
	_disp_paint_mode_opt.tooltip_text = "Displacement paint brush mode"
	dbox.add_child(HFUIFactory.make_label_row("Paint", _disp_paint_mode_opt))
	# Radius / Strength
	var rs_box := HBoxContainer.new()
	rs_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rs_box.add_theme_constant_override("separation", 4)
	_disp_radius_spin = HFUIFactory.make_editor_spin(0.1, 8.0, 0.1, 1.0, "m", "r")
	_disp_radius_spin.tooltip_text = "Displacement paint brush radius"
	rs_box.add_child(_disp_radius_spin)
	_disp_strength_spin = HFUIFactory.make_editor_spin(0.01, 10.0, 0.05, 0.5, "", "s")
	_disp_strength_spin.tooltip_text = "Displacement paint brush strength"
	rs_box.add_child(_disp_strength_spin)
	dbox.add_child(HFUIFactory.make_label_row("Radius / Strength", rs_box))
	# Smooth / Noise / Sew buttons
	var ops_row = HBoxContainer.new()
	ops_row.add_theme_constant_override("separation", 4)
	_disp_smooth_btn = Button.new()
	_disp_smooth_btn.text = "Smooth"
	_disp_smooth_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_disp_smooth_btn.tooltip_text = "Smooth entire displacement surface"
	_disp_smooth_btn.pressed.connect(_on_disp_smooth)
	ops_row.add_child(_disp_smooth_btn)
	_disp_noise_btn = Button.new()
	_disp_noise_btn.text = "Noise"
	_disp_noise_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_disp_noise_btn.tooltip_text = "Apply noise to displacement"
	_disp_noise_btn.pressed.connect(_on_disp_noise)
	ops_row.add_child(_disp_noise_btn)
	_disp_sew_btn = Button.new()
	_disp_sew_btn.text = "Sew"
	_disp_sew_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_disp_sew_btn.tooltip_text = "Sew adjacent displacements sharing a sew group"
	_disp_sew_btn.pressed.connect(_on_disp_sew)
	ops_row.add_child(_disp_sew_btn)
	dbox.add_child(ops_row)
	# Sew group
	_disp_sew_group_spin = HFUIFactory.make_editor_spin(-1, 99, 1, -1)
	_disp_sew_group_spin.tooltip_text = "Sew group ID (-1 = none)"
	_disp_sew_group_spin.value_changed.connect(_on_disp_sew_group_changed)
	dbox.add_child(HFUIFactory.make_label_row("Sew Group", _disp_sew_group_spin))
	_register_section(_disp_section, "Displacement")
	# --- Bevel Section ---
	_bevel_section = HFCollapsibleSection.create("Bevel", false)
	brush_vbox.add_child(_bevel_section)
	var bbox: VBoxContainer = _bevel_section.get_content()
	# Edge Bevel
	var eb_row = HBoxContainer.new()
	_bevel_edge_btn = Button.new()
	_bevel_edge_btn.text = "Bevel Edge"
	_bevel_edge_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bevel_edge_btn.tooltip_text = "Bevel the selected edge (vertex mode, edge sub-mode)"
	_bevel_edge_btn.pressed.connect(_on_bevel_edge)
	eb_row.add_child(_bevel_edge_btn)
	bbox.add_child(eb_row)
	# Segments / Radius
	_bevel_segments_spin = HFUIFactory.make_editor_spin(1, 16, 1, 2)
	_bevel_segments_spin.tooltip_text = "Number of bevel segments (1 = chamfer)"
	bbox.add_child(HFUIFactory.make_label_row("Segments", _bevel_segments_spin))
	# One label and field a line: two pairs side by side were wider than the dock.
	_bevel_radius_spin = HFUIFactory.make_editor_spin(0.05, 4.0, 0.05, 0.25, "m")
	_bevel_radius_spin.tooltip_text = "Bevel radius (how far the bevel extends)"
	bbox.add_child(HFUIFactory.make_label_row("Radius", _bevel_radius_spin))
	_register_section(_bevel_section, "Bevel")
	# --- Face Inset Section ---
	# Bevel Edge stays on the Build tab: it needs Vertex Edit, which the Paint tab
	# closes. Inset Face needs a picked face, which only the Paint tab keeps.
	_inset_section = HFCollapsibleSection.create("Face Inset", false)
	_inset_section.set_sub_section(true)
	face_tools.add_child(_inset_section)
	var ibox: VBoxContainer = _inset_section.get_content()
	_bevel_inset_dist_spin = HFUIFactory.make_editor_spin(0.05, 4.0, 0.05, 0.25, "m")
	_bevel_inset_dist_spin.tooltip_text = "Distance to inset the face boundary"
	ibox.add_child(HFUIFactory.make_label_row("Inset", _bevel_inset_dist_spin))
	_bevel_inset_height_spin = HFUIFactory.make_editor_spin(-4.0, 4.0, 0.05, 0.0, "m")
	_bevel_inset_height_spin.tooltip_text = "Extrude the inset face along its normal (0 = flat inset)"
	ibox.add_child(HFUIFactory.make_label_row("Height", _bevel_inset_height_spin))
	_bevel_inset_btn = Button.new()
	_bevel_inset_btn.text = "Inset Face"
	_bevel_inset_btn.tooltip_text = "Inset the selected face and create connecting side faces"
	_bevel_inset_btn.pressed.connect(_on_bevel_inset)
	ibox.add_child(_bevel_inset_btn)
	_register_section(_inset_section, "Face Inset")
	_build_structure_section(brush_vbox)


## A structure is described rather than drawn, so it gets a section of parameters
## and a button rather than a viewport tool.
##
## The parameters are not written here. Each builder describes its own settings
## and this builds the controls from that description, so adding a generator adds
## nothing to the dock at all.
func _build_structure_section(brush_vbox: VBoxContainer) -> void:
	_structure_section = HFCollapsibleSection.create("Structure", false)
	brush_vbox.add_child(_structure_section)
	var box: VBoxContainer = _structure_section.get_content()

	structure_type_option = HFUIFactory.make_option()
	for type in HFGeneratorSystem.structure_types():
		structure_type_option.add_item(HFGeneratorSystem.display_name(str(type)))
		structure_type_option.set_item_metadata(structure_type_option.item_count - 1, str(type))
	structure_type_option.selected = 0
	structure_type_option.tooltip_text = "What to build"
	structure_type_option.item_selected.connect(_on_structure_type_changed)
	box.add_child(HFUIFactory.make_label_row("Type:", structure_type_option))

	# Presets read the schema as the fields do, so this row has no type of its own.
	structure_preset_option = HFUIFactory.fit_option(HFUIFactory.make_option())
	structure_preset_option.tooltip_text = "Fill the settings from a preset saved for this type"
	structure_preset_option.item_selected.connect(_on_structure_preset_selected)
	var preset_row := HFUIFactory.make_label_row(HFTranslationType.t("Preset:"), structure_preset_option)
	structure_preset_save_btn = HFUIFactory.make_button(
		"Save", "Keep these settings as a preset for this type, in the project"
	)
	structure_preset_save_btn.pressed.connect(_on_structure_preset_save)
	preset_row.add_child(structure_preset_save_btn)
	structure_preset_delete_btn = HFUIFactory.make_button(
		"Delete", "Delete the chosen preset from the project"
	)
	structure_preset_delete_btn.pressed.connect(_on_structure_preset_delete)
	preset_row.add_child(structure_preset_delete_btn)
	box.add_child(preset_row)

	structure_fields_box = VBoxContainer.new()
	box.add_child(structure_fields_box)

	structure_summary = Label.new()
	structure_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	structure_summary.visible = false
	box.add_child(structure_summary)

	structure_warning = Label.new()
	structure_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	structure_warning.visible = false
	box.add_child(structure_warning)

	var buttons = HBoxContainer.new()
	box.add_child(buttons)
	structure_create_btn = (
		HFUIFactory
		. make_button(
			"Create Arch",
			"Build the structure centred on the selection and facing the way it faces, or on the world origin"
		)
	)
	structure_create_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	structure_create_btn.pressed.connect(_on_create_structure)
	buttons.add_child(structure_create_btn)
	structure_detach_btn = HFUIFactory.make_button(
		"Detach", "Stop this structure being rebuilt, and keep its brushes as ordinary geometry"
	)
	structure_detach_btn.visible = false
	structure_detach_btn.pressed.connect(_on_detach_structure)
	buttons.add_child(structure_detach_btn)
	structure_repick_btn = HFUIFactory.make_button(
		"Re-pick",
		"Lay the selected trim run along the faces picked now in Face Select, keeping its settings"
	)
	structure_repick_btn.visible = false
	structure_repick_btn.pressed.connect(_on_repick_structure)
	buttons.add_child(structure_repick_btn)
	_register_section(_structure_section, "Structure")
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").rebuild_structure_fields(self)


func _on_structure_type_changed(_index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_structure_type_changed(self)
	_lazy_script("res://addons/hammerforge/dock_tool_memory.gd").remember_structure_type(self)
	if _build_sidebar != null and is_instance_valid(_build_sidebar) and _build_sidebar.has_method("sync_structure_card_state"):
		_build_sidebar.sync_structure_card_state()


func _on_structure_advanced_toggled(_expanded: bool) -> void:
	if _build_sidebar != null and is_instance_valid(_build_sidebar) and _build_sidebar.has_method("on_structure_layout_changed"):
		_build_sidebar.on_structure_layout_changed()


## Any control in the Structure section, whatever its type. The ghost redraws
## from the whole section rather than from the one field that moved.
func _on_structure_setting_changed(_value: Variant = null) -> void:
	_lazy_script("res://addons/hammerforge/dock_tool_memory.gd").remember_structure_fields(self)
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").sync_structure_presets(self)
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").refresh_structure_preview(self)


func _on_structure_preset_selected(index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_structure_preset_selected(self, index)


func _on_structure_preset_save() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_structure_preset_save(self)


func _on_structure_preset_delete() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_structure_preset_delete(self)


## Point the Structure section at whatever is selected.
##
## Selecting a piece of a generated structure turns the section from a creator
## into an editor for that structure: its own type, its own settings, an Update
## button, and a way out.
func refresh_structure_section() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").refresh_structure_section(self)
	if _build_sidebar != null and is_instance_valid(_build_sidebar) and _build_sidebar.has_method("sync_structure_card_state"):
		_build_sidebar.sync_structure_card_state()


func _make_label(text: String) -> Label:
	var lbl = Label.new()
	lbl.text = text
	return lbl


# --- Displacement callbacks ---


func _get_selected_face_info() -> Dictionary:
	# Returns {brush_id, face_index} for the first selected face, or empty dict.
	# Face selection lives in level_root.face_selection: {brush_key: [face_indices]}.
	if not level_root:
		return {}
	if not level_root.get("face_selection") is Dictionary:
		return {}
	var fs: Dictionary = level_root.face_selection
	for key in fs.keys():
		var indices: Array = fs.get(key, [])
		if indices.is_empty():
			continue
		var brush_id: String = str(key)
		var brush: Node3D = (
			level_root._find_brush_by_key(brush_id)
			if level_root.has_method("_find_brush_by_key")
			else null
		)
		if not brush:
			continue
		var fi: int = int(indices[0])
		if fi >= 0 and fi < brush.faces.size():
			return {"brush_id": brush.brush_id, "face_index": fi}
	return {}


func _selected_face_has_displacement(info: Dictionary) -> bool:
	if info.is_empty() or not level_root:
		return false
	var brush: Node3D = level_root.find_brush_by_id(info["brush_id"])
	if not brush:
		return false
	var fi: int = info["face_index"]
	if fi < 0 or fi >= brush.faces.size():
		return false
	return brush.faces[fi].displacement != null


## Execute a LevelRoot method that returns bool, wrapping in undo + history
## only when the call succeeds. Returns the bool result.
##
## `scope_brush_ids` names the brushes the method changes, and nothing else --
## the same claim `HFUndoHelper.commit()` takes (#737, #761). Every displacement
## command comes through here and edits one face of one brush, so the undo step
## is that brush rather than the whole level. Sewing does not: it matches every
## displacement to its neighbours, so it passes nothing and keeps the whole
## snapshot. An id that cannot be a scope falls back to that snapshot too, so a
## wrong-looking claim costs speed and not correctness.
func _try_undoable_action(
	action_name: String, method_name: String, args: Array = [], scope_brush_ids: Array = []
) -> bool:
	if not level_root or not level_root.has_method(method_name):
		return false
	var before: Dictionary = HFUndoHelper.capture_scope_or_state(level_root, scope_brush_ids)
	var pre_state: Dictionary = before["state"]
	var scoped: Array = before["scope_ids"]
	var ok: bool = level_root.callv(method_name, args)
	if ok and undo_redo and not pre_state.is_empty():
		HFUndoHelper.commit_completed(
			undo_redo, level_root, action_name, pre_state, Callable(self, "record_history"), scoped
		)
	return ok


func _on_disp_create() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_disp_create(self)


func _on_disp_set_power() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_disp_set_power(self)


func _on_disp_destroy() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_disp_destroy(self)


func _on_disp_elevation_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_disp_elevation_changed(self, value)


func _on_disp_smooth() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_disp_smooth(self)


func _on_disp_noise() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_disp_noise(self)


func _on_disp_sew() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_disp_sew(self)


func _on_disp_sew_group_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_disp_sew_group_changed(self, value)


func _on_bevel_edge() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_bevel_edge(self)


func _on_bevel_inset() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_bevel_inset(self)


func _ready():
	# --- Build programmatic tabs first ---
	_build_paint_tab()
	_build_manage_tab()
	_build_entity_io_section()
	_build_selection_tools_section()
	_build_displacement_bevel_section()

	# --- Toolbar setup ---
	var tool_group = ButtonGroup.new()
	tool_group.pressed.connect(_on_builtin_tool_pressed)
	tool_draw.toggle_mode = true
	tool_select.toggle_mode = true
	tool_draw.button_group = tool_group
	tool_select.button_group = tool_group
	tool_draw.button_pressed = true
	tool_draw.text = "Draw"
	tool_draw.tooltip_text = "Draw (D)"
	tool_select.text = "Select"
	tool_select.tooltip_text = "Select (S)"
	if paint_mode:
		paint_mode.toggle_mode = true
		paint_mode.button_pressed = false
		paint_mode.toggled.connect(_on_paint_mode_toggled)
	if main_tabs:
		main_tabs.tab_changed.connect(_on_main_tab_changed)

	# Extrude tool buttons (added programmatically to toolbar)
	var toolbar = tool_draw.get_parent()
	if toolbar:
		_edit_tools_separator = VSeparator.new()
		_edit_tools_separator.visible = false
		toolbar.add_child(_edit_tools_separator)

		tool_extrude_up = Button.new()
		tool_extrude_up.toggle_mode = true
		tool_extrude_up.button_group = tool_group
		tool_extrude_up.flat = true
		tool_extrude_up.focus_mode = Control.FOCUS_NONE
		tool_extrude_up.text = "Up"
		tool_extrude_up.tooltip_text = "Extrude Up (U)\nClick face + drag to extrude upward"
		tool_extrude_up.visible = false
		toolbar.add_child(tool_extrude_up)

		tool_extrude_down = Button.new()
		tool_extrude_down.toggle_mode = true
		tool_extrude_down.button_group = tool_group
		tool_extrude_down.flat = true
		tool_extrude_down.focus_mode = Control.FOCUS_NONE
		tool_extrude_down.text = "Down"
		tool_extrude_down.tooltip_text = "Extrude Down (J)\nClick face + drag to extrude downward"
		tool_extrude_down.visible = false
		toolbar.add_child(tool_extrude_down)

		_vertex_tool_separator = VSeparator.new()
		_vertex_tool_separator.visible = false
		toolbar.add_child(_vertex_tool_separator)

		tool_vertex = Button.new()
		tool_vertex.toggle_mode = true
		tool_vertex.flat = true
		tool_vertex.focus_mode = Control.FOCUS_NONE
		tool_vertex.text = "Vertex"
		tool_vertex.tooltip_text = "Vertex Edit (V)\nSelect and drag brush vertices"
		tool_vertex.visible = false
		tool_vertex.toggled.connect(_on_vertex_tool_toggled)
		toolbar.add_child(tool_vertex)

	# --- Discoverability buttons ---
	if toolbar:
		var help_sep = VSeparator.new()
		toolbar.add_child(help_sep)

		_command_palette_btn = Button.new()
		_command_palette_btn.text = "More"
		_command_palette_btn.tooltip_text = "Find any HammerForge action (Ctrl+K)"
		_command_palette_btn.flat = true
		_command_palette_btn.focus_mode = Control.FOCUS_NONE
		_command_palette_btn.pressed.connect(func(): command_palette_requested.emit())
		toolbar.add_child(_command_palette_btn)

		# Right beside More, where a mapper who cannot read the interface goes
		# looking for a word they know (#1702). The button says the language in
		# use — CN or EN — and a press switches to the other one.
		_language_btn = Button.new()
		_language_btn.text = "CN"
		_language_btn.tooltip_text = "Interface language: CN / EN — click to switch"
		_language_btn.flat = true
		_language_btn.focus_mode = Control.FOCUS_NONE
		_language_btn.pressed.connect(_on_language_button_pressed)
		toolbar.add_child(_language_btn)

		_guide_btn = Button.new()
		_guide_btn.tooltip_text = "Restart the interactive getting-started guide"
		_guide_btn.flat = true
		_guide_btn.focus_mode = Control.FOCUS_NONE
		_guide_btn.pressed.connect(_restart_tutorial)
		toolbar.add_child(_guide_btn)

		# The user guide has told mappers to press this since the dialog was
		# written, and it did not exist, so `HFShortcutDialog` and the binding
		# conflict warning it is the only home for could not be opened (#606).
		_shortcuts_btn = Button.new()
		_shortcuts_btn.text = "?"
		_shortcuts_btn.tooltip_text = "Searchable keyboard shortcut reference"
		_shortcuts_btn.flat = true
		_shortcuts_btn.focus_mode = Control.FOCUS_NONE
		_shortcuts_btn.pressed.connect(_on_shortcuts_help)
		toolbar.add_child(_shortcuts_btn)

		# Keep legacy clutter hidden (retain creation order above for source-contract tests).
		if tool_draw:
			tool_draw.visible = false
		if tool_select:
			tool_select.visible = false
		if paint_mode:
			paint_mode.visible = false
		help_sep.visible = false
		_command_palette_btn.visible = true
		_language_btn.visible = true
		_guide_btn.visible = false
		_shortcuts_btn.visible = false

		_toolbar_bake_btn = Button.new()
		_toolbar_bake_btn.flat = true
		_toolbar_bake_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_toolbar_bake_btn.text = "Bake"
		_toolbar_bake_btn.tooltip_text = "Bake geometry for the current level"
		_toolbar_bake_btn.focus_mode = Control.FOCUS_NONE
		_toolbar_bake_btn.pressed.connect(_on_bake)
		toolbar.add_child(_toolbar_bake_btn)

		_lock_baked_btn = Button.new()
		_lock_baked_btn.toggle_mode = true
		_lock_baked_btn.button_pressed = _lock_baked_enabled
		_lock_baked_btn.flat = false
		_lock_baked_btn.theme_type_variation = "FlatButton"
		_lock_baked_btn.focus_mode = Control.FOCUS_NONE
		_lock_baked_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_lock_baked_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_lock_baked_btn.custom_minimum_size = Vector2(26, HFEditorTheme.TOOLBAR_BUTTON_HEIGHT)
		_lock_baked_btn.add_theme_constant_override("icon_max_width", 16)
		_lock_baked_btn.toggled.connect(_on_lock_baked_toggled)
		toolbar.add_child(_lock_baked_btn)

		_baked_view_btn = Button.new()
		_baked_view_btn.toggle_mode = true
		_baked_view_btn.button_pressed = _live_sync_enabled
		_baked_view_btn.flat = false
		_baked_view_btn.theme_type_variation = "FlatButton"
		_baked_view_btn.focus_mode = Control.FOCUS_NONE
		_baked_view_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		_baked_view_btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_baked_view_btn.custom_minimum_size = Vector2(26, HFEditorTheme.TOOLBAR_BUTTON_HEIGHT)
		_baked_view_btn.add_theme_constant_override("icon_max_width", 16)
		_baked_view_btn.toggled.connect(func(pressed: bool): _on_live_sync_bake_toggled(pressed))
		toolbar.add_child(_baked_view_btn)

		var toolbar_spacer := Control.new()
		toolbar_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		toolbar.add_child(toolbar_spacer)

		if quick_play_btn and quick_play_btn.get_parent():
			quick_play_btn.get_parent().remove_child(quick_play_btn)
			toolbar.add_child(quick_play_btn)

		_hf_menu_btn = MenuButton.new()
		_hf_menu_btn.flat = true
		_hf_menu_btn.focus_mode = Control.FOCUS_NONE
		_hf_menu_btn.tooltip_text = "HammerForge Next menu"
		var menu_popup := _hf_menu_btn.get_popup()
		menu_popup.add_item("Find Action… (Ctrl+K)", 0)
		menu_popup.add_item("Keyboard Shortcuts…", 1)
		menu_popup.add_item("Restart Guide", 2)
		menu_popup.add_separator("", 3)
		menu_popup.add_item("Language: 中文 (click for English)", 4)
		menu_popup.add_separator("", 5)
		menu_popup.add_item("Settings…", 6)
		menu_popup.add_item("Agent Bridge…", 7)
		menu_popup.add_item("Examples…", 8)
		menu_popup.add_separator("", 9)
		menu_popup.add_item("HammerForge Next", 10)
		menu_popup.set_item_disabled(menu_popup.get_item_index(10), true)
		menu_popup.id_pressed.connect(_on_hf_menu_id_pressed)
		_hf_menu_btn.about_to_popup.connect(_on_hf_menu_about_to_popup)
		toolbar.add_child(_hf_menu_btn)

		# Arrange left/right toolbar items: [Test Level] [Bake] [Lock] <---> [CN/EN] [⌘] [☰]
		var ordered := []
		if quick_play_btn:
			ordered.append(quick_play_btn)
		ordered.append(_toolbar_bake_btn)
		ordered.append(_baked_view_btn)
		ordered.append(_lock_baked_btn)
		ordered.append(toolbar_spacer)
		ordered.append(_language_btn)
		ordered.append(_command_palette_btn)
		ordered.append(_hf_menu_btn)
		var insert_at := toolbar.get_child_count() - ordered.size()
		for item in ordered:
			if item and item.get_parent() == toolbar:
				toolbar.move_child(item, mini(insert_at, toolbar.get_child_count() - 1))
				insert_at += 1

	if _mode_indicator:
		_mode_indicator.visible = false
	var top_sep := get_node_or_null("Margin/VBox/TopSeparator") as Control
	if top_sep:
		top_sep.visible = false

	var mode_group = ButtonGroup.new()
	mode_add.toggle_mode = true
	mode_subtract.toggle_mode = true
	mode_add.button_group = mode_group
	mode_subtract.button_group = mode_group
	mode_add.button_pressed = true

	# --- Populate dropdowns ---
	_populate_shape_palette()
	_populate_paint_tools()
	_populate_brush_shapes()
	_populate_paint_targets()
	_populate_blend_slots()
	_bind_terrain_slot_controls()

	# --- Connect signals (brush tab — non-builder) ---
	if shape_select:
		shape_select.item_selected.connect(_on_shape_selected)

	# --- Snap buttons ---
	snap_button_group = ButtonGroup.new()
	for index in range(snap_buttons.size()):
		var button = snap_buttons[index]
		if not button:
			continue
		var preset = (
			snap_preset_values[index]
			if index < snap_preset_values.size()
			else snap_preset_values[snap_preset_values.size() - 1]
		)
		button.toggle_mode = true
		button.flat = true
		button.button_group = snap_button_group
		button.set_meta("snap_value", preset)
		button.text = str(preset)
		button.toggled.connect(_on_snap_button_toggled.bind(button))

	# --- Snap mode buttons (Grid / Vertex / Center) ---
	_build_snap_mode_buttons()
	_setup_simplified_workflow()
	_setup_dock_search_bar()

	# --- Connect builder signals ---
	_lazy_script("res://addons/hammerforge/ui/paint_tab_builder.gd").new(self).connect_signals()
	_lazy_script("res://addons/hammerforge/ui/manage_tab_builder.gd").new(self).connect_signals()
	_lazy_script("res://addons/hammerforge/ui/selection_tools_builder.gd").new(self).connect_signals()
	_lazy_script("res://addons/hammerforge/ui/entity_tab_builder.gd").new(self).connect_signals()

	# --- Connect signals (brush tab — non-builder) ---
	grid_snap.value_changed.connect(_on_grid_snap_value_changed)
	if create_entity_btn:
		create_entity_btn.pressed.connect(_on_create_entity)
	if create_starter_btn:
		create_starter_btn.pressed.connect(_on_create_level_root.bind(true))
	if create_empty_root_btn:
		create_empty_root_btn.pressed.connect(_on_create_level_root.bind(false))
	if quick_play_btn:
		quick_play_btn.pressed.connect(_on_quick_play)
	if preset_menu:
		preset_menu.clear()
		preset_menu.add_item("Rename", PRESET_MENU_RENAME)
		preset_menu.add_item("Delete", PRESET_MENU_DELETE)
		preset_menu.id_pressed.connect(_on_preset_menu_id_pressed)
	if preset_rename_dialog:
		preset_rename_dialog.confirmed.connect(_on_preset_rename_confirmed)
	if active_material_button:
		active_material_button.pressed.connect(_on_active_material_pressed)
	if clear_active_material_button:
		clear_active_material_button.pressed.connect(_on_clear_active_material_pressed)
	_setup_storage_dialogs()
	if collision_layer_opt:
		collision_layer_opt.clear()
		# Named for what they cost, not for what they are called. Two of these bake
		# a world that nothing with default settings collides with: CharacterBody3D,
		# RigidBody3D and every ray in Godot look at layer 1, so a level baked onto
		# layer 2 or 3 is one the player falls through (#695).
		collision_layer_opt.add_item("Static World (Layer 1) - the player walks on it", 1)
		collision_layer_opt.add_item("Debris/Prop (Layer 2) - the player falls through", 2)
		collision_layer_opt.add_item("Trigger Only (Layer 3) - the player falls through", 4)
		collision_layer_opt.select(0)
		HFUIFactory.fit_option(collision_layer_opt)
		collision_layer_opt.tooltip_text = (
			"Which physics layer the baked world is on. Godot's own bodies and rays "
			+ "default to layer 1, so anything else needs a game that looks there."
		)

	# --- Final setup ---
	status_label.text = "Ready"
	if progress_bar:
		progress_bar.value = 0
		progress_bar.hide()
	if no_root_banner:
		no_root_banner.visible = true
		_build_format_banner()
	_sync_snap_buttons(grid_snap.value)
	var moved_presets := migrate_legacy_presets(LEGACY_PRESETS_DIR, presets_dir)
	if moved_presets > 0:
		var moved := HFTranslationType.tn(
			"Moved {count} brush preset to {folder}",
			"Moved {count} brush presets to {folder}",
			moved_presets
		)
		show_toast(moved.format({"count": moved_presets, "folder": presets_dir}), 0)
	_load_presets()
	_load_entity_definitions()
	_apply_pro_styles()
	_apply_all_tooltips()
	_sync_bake_option_visibility()
	_setup_texture_lock_ui()
	_setup_visgroup_ui()
	_setup_cordon_ui()
	_arrange_level_tab()
	_connect_setting_signals()
	_lazy_script("res://addons/hammerforge/dock_tool_memory.gd").watch(self)
	_setup_toast_container()
	_setup_clear_selection_button()
	_setup_view_filter_chip()
	_setup_context_hints()
	if selection_label:
		selection_label.visible = false
	if perf_label:
		perf_label.visible = false
	if _clear_sel_btn:
		_clear_sel_btn.visible = false
	if progress_bar and not progress_bar.visibility_changed.is_connected(_sync_footer_visibility):
		progress_bar.visibility_changed.connect(_sync_footer_visibility)
	if _view_filter_chip and not _view_filter_chip.visibility_changed.is_connected(_sync_footer_visibility):
		_view_filter_chip.visibility_changed.connect(_sync_footer_visibility)
	_sync_footer_visibility()
	# Every button in reach of Tab and every control named for a screen reader
	# (#1703).
	if preset_rename_line:
		preset_rename_line.accessibility_name = "Preset name"
	HFAccessibility.attach(self)
	call_deferred("_refresh_lightmap_targets")
	set_process(true)


func _process(delta: float):
	var scene = get_tree().edited_scene_root
	if not scene:
		scene = get_tree().get_current_scene()
	# Keep current root if it's still valid — avoids losing connection when
	# the user selects a non-LevelRoot node.
	if level_root and is_instance_valid(level_root) and level_root.is_inside_tree():
		pass  # keep it
	elif scene:
		level_root = _find_level_root_in(scene)
	else:
		level_root = null
	if level_root != connected_root:
		_disconnect_root_signals()
		connected_root = level_root
		_connect_root_signals()
		_warn_about_a_newer_level()
		# A level snaps to the grid alone until it is told otherwise.
		_lazy_script("res://addons/hammerforge/dock_tool_memory.gd").push_snap_modes(self)
		_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").sync_bake_state_to_root(self)
		if level_root:
			level_root.set_meta(&"_hf_live_bake_sync_cb", Callable(self, "_resync_live_bake_display"))
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, _live_sync_enabled)
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_baked_lock(level_root, _lock_baked_enabled)
		if level_root and _user_prefs:
			level_root.set(
				"new_brush_default_nodraw",
				bool(_user_prefs.get_pref("new_brush_default_nodraw", false))
			)
			level_root.set(
				"new_brush_fallback_grid",
				bool(_user_prefs.get_pref("new_brush_fallback_grid", true))
			)
		# A root can point at its own definitions file, so rebuild both entity
		# pickers when the one we loaded from is no longer the active one.
		if _effective_entity_defs_path() != _loaded_entity_defs_path:
			_load_entity_definitions()
		# Pass root to tutorial wizard if active
		if _tutorial_wizard and is_instance_valid(_tutorial_wizard) and level_root:
			_tutorial_wizard.set_root(level_root, self)
	_tick_live_sync_bake(delta)
	# Show/hide the "no root" banner
	if no_root_banner:
		no_root_banner.visible = level_root == null
	_refresh_format_banner()
	# Paint layers, materials, and surface paint sync are now signal-driven
	# (see _connect_root_signals for paint_layer_changed, material_list_changed,
	# selection_changed connections).
	# Throttled UI updates
	if _hints_dirty:
		_hints_dirty = false
		_update_disabled_hints()
		_update_context_hints()
	_perf_frame_counter += 1
	if _perf_frame_counter >= 30:
		_perf_frame_counter = 0
		_update_perf_label()
		# The browser's in-use marks follow the level's faces (#1725).
		if material_browser and material_browser.is_visible_in_tree():
			material_browser.refresh_use()
		# A class row for each class the level holds now (#1720).
		if level_root and view_filters_box and view_filters_box.is_visible_in_tree():
			if _lazy_script("res://addons/hammerforge/hf_view_filters.gd").classes_in(level_root) != _view_filter_classes:
				_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").refresh_view_filters(self)
		if _is_perf_panel_visible():
			_update_perf_panel()


func _sync_paint_layers_from_root() -> void:
	if not level_root:
		return
	var names: Array = level_root.get_paint_layer_names()
	var active_index = int(level_root.get_active_paint_layer_index())
	var joined := ""
	for i in range(names.size()):
		if i > 0:
			joined += "|"
		joined += str(names[i])
	var sig = "%s:%d" % [joined, active_index]
	if sig != paint_layers_signature:
		paint_layers_signature = sig
		_refresh_paint_layers()
	else:
		# An undo of Height Scale or of a terrain slot changes nothing a row says,
		# and the controls showing the value went on showing the one typed (#2030).
		_refresh_paint_layer_values()
	_sync_region_settings_from_root()


func _sync_region_settings_from_root() -> void:
	_region_settings_refreshing = true
	if not level_root:
		_region_settings_refreshing = false
		return
	var settings: Dictionary = level_root.get_region_settings()
	if settings.is_empty():
		_region_settings_refreshing = false
		return
	if region_enable:
		region_enable.button_pressed = bool(settings.get("enabled", false))
	if region_size_spin:
		region_size_spin.value = float(settings.get("region_size_cells", region_size_spin.value))
	if region_radius_spin:
		region_radius_spin.value = float(settings.get("streaming_radius", region_radius_spin.value))
	if region_memory_spin:
		region_memory_spin.value = float(settings.get("memory_budget_mb", region_memory_spin.value))
	if region_grid_toggle:
		region_grid_toggle.button_pressed = bool(settings.get("show_grid", false))
	_region_settings_refreshing = false


func _sync_materials_from_root() -> void:
	if not level_root:
		return
	var names: Array = level_root.get_material_names()
	var joined := ""
	for i in range(names.size()):
		if i > 0:
			joined += "|"
		joined += str(names[i])
	if joined != materials_signature:
		materials_signature = joined
		_refresh_materials_list(names)
		_refresh_material_browser()


func _refresh_material_browser() -> void:
	if not material_browser or not level_root:
		return
	# The browser is built fresh by the dock, so the stars have to be handed back
	# every time it is rebuilt or they last until the next theme change.
	if _user_prefs:
		material_browser.set_user_prefs(_user_prefs)
	material_browser.set_material_manager(level_root.material_manager)
	material_browser.set_selected_index(_selected_material_index)


func _sync_surface_paint_from_root() -> void:
	var picked := _primary_face()
	_set_uv_face(picked["brush"], picked["face"])
	_set_surface_face(picked["brush"], picked["face"])


## The face Face Select picked first and the brush holding it, as `{"brush",
## "face"}`, both null when there is none.
func _primary_face() -> Dictionary:
	var none := {"brush": null, "face": null, "whole_brush": false}
	if not level_root:
		return none
	var info: Dictionary = level_root.get_primary_selected_face()
	var brush = info.get("brush", null)
	var face_idx := int(info.get("face_idx", -1))
	if _is_draft_brush(brush) and face_idx >= 0 and face_idx < brush.faces.size():
		return {"brush": brush, "face": brush.faces[face_idx], "whole_brush": false}
	for n in _selection_nodes:
		if _is_draft_brush(n) and is_instance_valid(n) and not n.faces.is_empty():
			return {"brush": n, "face": n.faces[0], "whole_brush": true}
	return none


func get_operation() -> int:
	return (
		CSGShape3D.OPERATION_UNION if mode_add.button_pressed else CSGShape3D.OPERATION_SUBTRACTION
	)


func _on_builtin_tool_pressed(_button: BaseButton) -> void:
	clear_terrain_brush_mode()
	if paint_mode and paint_mode.button_pressed:
		_syncing_paint_tab = true
		paint_mode.set_pressed_no_signal(false)
		highlight_tab("Brush")
		_syncing_paint_tab = false
	sync_build_mode_visibility()
	builtin_tool_changed.emit()


func _on_shortcuts_help() -> void:
	var HFShortcutDialog = _lazy_script("res://addons/hammerforge/ui/hf_shortcut_dialog.gd")
	var dialog = HFShortcutDialog.new()
	add_child(dialog)
	dialog.populate(_keymap)
	dialog.popup_centered(Vector2i(460, 540))
	dialog.confirmed.connect(func(): dialog.queue_free())
	dialog.canceled.connect(func(): dialog.queue_free())


func get_tool() -> int:
	if tool_draw.button_pressed:
		return 0
	if tool_extrude_up and tool_extrude_up.button_pressed:
		return 2
	if tool_extrude_down and tool_extrude_down.button_pressed:
		return 3
	return 1


func set_tool_button(tool_id: int, emit_changed: bool = true) -> void:
	for btn in [tool_draw, tool_select, tool_extrude_up, tool_extrude_down]:
		if btn:
			btn.set_pressed_no_signal(false)
	var target: Button = tool_select
	match tool_id:
		0:
			target = tool_draw
		1:
			target = tool_select
		2:
			target = tool_extrude_up
		3:
			target = tool_extrude_down
	if target:
		target.set_pressed_no_signal(true)
	if emit_changed:
		_on_builtin_tool_pressed(target)
	else:
		sync_build_mode_visibility()


## The level's Active Material, which every new brush is made with (#1405).
func get_active_material() -> Material:
	return level_root.active_material if level_root else null


func has_active_terrain_brush() -> bool:
	return get_active_terrain_brush_tool() >= 0


func get_active_terrain_brush_tool() -> int:
	return -1


func clear_terrain_brush_mode() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").clear_terrain_brush_mode(self)


func is_paint_mode_enabled() -> bool:
	return has_active_terrain_brush()


func is_face_select_mode_enabled() -> bool:
	return face_select_mode and face_select_mode.button_pressed


## Whether the face marquee takes every face inside the box, covered or facing
## away, rather than only the ones a pick at their centre would hit (#1432).
func is_face_xray_enabled() -> bool:
	return face_select_xray != null and face_select_xray.button_pressed


## Whether the Displacement section is open, and Face Tools around it, so its
## brush settings are in view. Paint mode sculpts a displaced face only then: a
## section folded away inside a closed one must not leave sculpting armed.
func is_displacement_section_open() -> bool:
	if not _disp_section:
		return false
	var node: Node = _disp_section
	while node:
		if node is HFCollapsibleSection and not (node as HFCollapsibleSection).is_expanded():
			return false
		node = node.get_parent()
	return true


func _on_face_select_mode_toggled(enabled: bool) -> void:
	face_select_mode_toggled.emit(enabled)
	if enabled:
		highlight_tab("Paint")
	if _face_tools_section and is_instance_valid(_face_tools_section):
		_face_tools_section.set_expanded(enabled)


func is_texture_gizmo_enabled() -> bool:
	return uv_texture_gizmo_check != null and uv_texture_gizmo_check.button_pressed


## Switch the Texture Gizmo, as its box in the UV Editor and its button on the
## context toolbar do.
func set_texture_gizmo_enabled(enabled: bool) -> void:
	if uv_texture_gizmo_check:
		uv_texture_gizmo_check.button_pressed = enabled


func _on_texture_gizmo_toggled(enabled: bool) -> void:
	if enabled and not is_face_select_mode_enabled():
		show_toast("Texture Gizmo: pick faces in Face Select Mode to see it", 0)
	texture_gizmo_toggled.emit(enabled)


func _on_face_xray_toggled(enabled: bool) -> void:
	face_xray_toggled.emit(enabled)


func get_paint_target() -> int:
	if not paint_target_select:
		return 0
	return paint_target_select.get_selected_id()


func get_brush_size() -> Vector3:
	return Vector3(size_x.value, size_y.value, size_z.value)


func get_shape() -> int:
	return active_shape


func get_sides() -> int:
	if not sides_spin:
		return 4
	return int(sides_spin.value)


## The Sides count Ctrl+wheel steps in Draw, or 0 when the shape has none (#1891).
func wheel_sides() -> int:
	if not sides_spin or not _shape_requires_sides(active_shape):
		return 0
	return get_sides()


## Steps the Sides box by `step`, within its range, and returns the count it
## holds now (#1891).
func step_sides(step: int) -> int:
	if not sides_spin:
		return 4
	sides_spin.value = clampi(
		get_sides() + step, int(sides_spin.min_value), int(sides_spin.max_value)
	)
	return get_sides()


func get_grid_snap() -> float:
	return grid_snap.value


func get_paint_tool_id() -> int:
	if not paint_tool_select:
		return 0
	return paint_tool_select.get_selected_id()


func get_paint_radius_cells() -> int:
	if not paint_radius:
		return 1
	return int(paint_radius.value)


func get_brush_shape() -> int:
	if not brush_shape_select:
		return 1
	return brush_shape_select.get_selected_id()


func get_paint_inference_enabled() -> bool:
	return paint_inference_check != null and paint_inference_check.button_pressed


func get_paint_mirror_x_enabled() -> bool:
	return paint_mirror_x_check != null and paint_mirror_x_check.button_pressed


func get_paint_mirror_z_enabled() -> bool:
	return paint_mirror_z_check != null and paint_mirror_z_check.button_pressed


func toggle_paint_mirror_x() -> void:
	if paint_mirror_x_check:
		paint_mirror_x_check.button_pressed = not paint_mirror_x_check.button_pressed


func toggle_paint_mirror_z() -> void:
	if paint_mirror_z_check:
		paint_mirror_z_check.button_pressed = not paint_mirror_z_check.button_pressed


func get_surface_paint_radius() -> float:
	if not surface_paint_radius:
		return 0.1
	return float(surface_paint_radius.value)


func get_surface_paint_strength() -> float:
	if not surface_paint_strength:
		return 1.0
	return float(surface_paint_strength.value)


func get_surface_paint_layer() -> int:
	if not surface_paint_layer_select:
		return 0
	return surface_paint_layer_select.get_selected_id()


func get_collision_layer_mask() -> int:
	if not collision_layer_opt:
		return 0
	return collision_layer_opt.get_selected_id()


func get_show_hud() -> bool:
	return show_hud.button_pressed


func get_extrude_direction() -> int:
	if tool_extrude_up and tool_extrude_up.button_pressed:
		return 1  # UP
	if tool_extrude_down and tool_extrude_down.button_pressed:
		return -1  # DOWN
	return 1


func set_extrude_tool(direction: int) -> void:
	set_tool_button(2 if direction > 0 else 3, true)


func set_paint_tool(tool_id: int) -> void:
	if not paint_tool_select:
		return
	for i in range(paint_tool_select.get_item_count()):
		if paint_tool_select.get_item_id(i) == tool_id:
			paint_tool_select.select(i)
			return


## Update the prominent mode indicator with structured info.
## stage_hint: e.g. "Step 1/2: Draw base", numeric: e.g. "64"
func set_mode_indicator(mode_name: String, stage_hint: String = "", numeric: String = "") -> void:
	var display = mode_name
	if stage_hint != "":
		display += "  —  " + stage_hint
	if numeric != "":
		display += "  [" + numeric + "]"
	_update_mode_indicator_text(display, mode_name)


func _update_mode_indicator_text(display_text: String, mode_key: String) -> void:
	if not _mode_indicator or not _mode_label:
		return
	_mode_label.text = display_text
	var is_light := HFEditorTheme.is_light_editor(editor_base_control, self)
	var pal := HFEditorTheme.get_palette(editor_base_control, self)
	var sem_col := HFThemeUtils.muted_text(editor_base_control)
	if mode_key.begins_with("Draw"):
		sem_col = HFThemeUtils.accent(editor_base_control)
	elif mode_key.begins_with("Select"):
		sem_col = HFThemeUtils.success_color(editor_base_control)
	elif mode_key.begins_with("Extrude"):
		if "▲" in mode_key:
			sem_col = HFThemeUtils.success_color(editor_base_control)
		else:
			sem_col = HFThemeUtils.error_color(editor_base_control)
	elif mode_key.begins_with("Paint"):
		sem_col = HFThemeUtils.warning_color(editor_base_control)
	var color: Color
	if is_light:
		var card_bg: Color = pal["card"]
		color = card_bg.lerp(sem_col, 0.22)
		color.a = 1.0
	else:
		color = sem_col.darkened(0.58)
		color.a = 1.0
	var text_col := HFThemeUtils.primary_text(editor_base_control)
	_mode_label.add_theme_color_override("font_color", text_col)
	# Reuse cached StyleBoxFlat — only update bg_color if changed
	if not _mode_style:
		_mode_style = StyleBoxFlat.new()
		_mode_style.set_corner_radius_all(3)
		_mode_style.content_margin_left = 6
		_mode_style.content_margin_right = 6
		_mode_style.content_margin_top = 2
		_mode_style.content_margin_bottom = 2
		_mode_indicator.add_theme_stylebox_override("panel", _mode_style)
	if _mode_last_color != color:
		_mode_last_color = color
		_mode_style.bg_color = color


func _setup_toast_container() -> void:
	_toast_container = HFToast.new()
	# Insert above footer (BottomSeparator is 2nd-to-last in VBox)
	var vbox = $Margin/VBox
	var footer_idx = vbox.get_child_count() - 1  # Footer is last
	vbox.add_child(_toast_container)
	vbox.move_child(_toast_container, footer_idx)


func _setup_clear_selection_button() -> void:
	var footer = $Margin/VBox/Footer/StatusFooter
	if not footer:
		return
	_clear_sel_btn = Button.new()
	_clear_sel_btn.text = "x"
	_clear_sel_btn.tooltip_text = "Clear selection (Esc)"
	_clear_sel_btn.flat = true
	_clear_sel_btn.focus_mode = Control.FOCUS_NONE
	_clear_sel_btn.custom_minimum_size = Vector2(20, 0)
	_clear_sel_btn.visible = false
	_clear_sel_btn.pressed.connect(_on_clear_selection_pressed)
	# Insert right after the SelectionLabel
	var idx = footer.get_children().find(selection_label)
	if idx >= 0:
		footer.add_child(_clear_sel_btn)
		footer.move_child(_clear_sel_btn, idx + 1)
	else:
		footer.add_child(_clear_sel_btn)


## "Filtered: 3 kinds" in the footer while any view filter is on, so a level
## that looks half empty says why. A click shows everything again (#1720).
func _setup_view_filter_chip() -> void:
	var footer = get_node_or_null("Margin/VBox/Footer/StatusFooter")
	if not footer:
		return
	_view_filter_chip = Button.new()
	_view_filter_chip.name = "ViewFilterChip"
	_view_filter_chip.flat = false
	_view_filter_chip.theme_type_variation = "FlatButton"
	_view_filter_chip.focus_mode = Control.FOCUS_NONE
	_view_filter_chip.tooltip_text = "Some kinds are hidden by View Filters. Click to show them all"
	_view_filter_chip.visible = false
	_view_filter_chip.pressed.connect(_on_view_filters_show_all)
	footer.add_child(_view_filter_chip)


func _sync_footer_visibility() -> void:
	var baking := progress_bar != null and progress_bar.visible
	var filtered := _view_filter_chip != null and _view_filter_chip.visible
	if status_label:
		status_label.visible = baking
	var show_footer := baking or filtered
	var footer_box := get_node_or_null("Margin/VBox/Footer") as Control
	if footer_box:
		footer_box.visible = show_footer
	var bottom_sep := get_node_or_null("Margin/VBox/BottomSeparator") as Control
	if bottom_sep:
		bottom_sep.visible = show_footer


func _on_view_filter_toggled(shown: bool, key: String) -> void:
	if level_root:
		level_root.set_view_filter(key, not shown)


func _on_view_filters_show_all() -> void:
	if level_root:
		level_root.clear_view_filters()


func _on_root_view_filters_changed() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").refresh_view_filters(self)


## Whether the footer chip is up, and what it says.
func view_filter_chip_text() -> String:
	if _view_filter_chip == null or not _view_filter_chip.visible:
		return ""
	return _view_filter_chip.text


func _on_clear_selection_pressed() -> void:
	_selection_nodes = []
	set_selection_count(0)
	set_selection_nodes([])
	selection_clear_requested.emit()
	if editor_interface:
		var sel = EditorInterface.get_selection()
		if sel:
			sel.clear()


## Show a transient toast notification via EditorToaster (falling back to dock toast).
## level: 0=INFO, 1=WARNING, 2=ERROR
func show_toast(message: String, level: int = 0) -> void:
	if Engine.is_editor_hint():
		if _plugin and is_instance_valid(_plugin) and _plugin.has_method("show_viewport_toast"):
			if _plugin.show_viewport_toast(message, level):
				return
		var toaster = EditorInterface.get_editor_toaster()
		if toaster and toaster.has_method("push_toast"):
			toaster.push_toast(HFTranslationType.shown(message), level)
			return
	if _toast_container:
		_toast_container.show_toast(message, level)


func set_selection_count(_count: int) -> void:
	if not selection_label:
		return
	# `_count` is kept for API compatibility; selection labels are derived from
	# actual node types so cameras, entities, and LevelRoot are never called brushes.
	var counts := _get_selection_counts(_selection_nodes)
	var brush_count: int = counts["brushes"]
	var entity_count: int = counts["entities"]
	var other_count: int = counts["other"]
	var face_count := _count_selected_faces()
	var parts: PackedStringArray = []
	if brush_count > 0:
		parts.append("%d brush%s" % [brush_count, "" if brush_count == 1 else "es"])
	if entity_count > 0:
		parts.append("%d entit%s" % [entity_count, "y" if entity_count == 1 else "ies"])
	if other_count > 0:
		parts.append("%d other" % other_count)
	if face_count > 0:
		parts.append("%d face%s" % [face_count, "" if face_count == 1 else "s"])
	if parts.is_empty():
		selection_label.text = ""
	else:
		selection_label.text = "Sel: " + ", ".join(parts)
	if _clear_sel_btn:
		_clear_sel_btn.visible = false


func _get_selection_counts(nodes: Array) -> Dictionary:
	var brushes := 0
	var entities := 0
	var other := 0
	for node in nodes:
		if not is_instance_valid(node):
			continue
		if _is_draft_brush(node):
			brushes += 1
		elif node is DraftEntity or (level_root and level_root.is_entity_node(node)):
			entities += 1
		else:
			other += 1
	return {"brushes": brushes, "entities": entities, "other": other}


## Classify the editor selection without depending on the editor plugin. A node
## is managed only when the active LevelRoot recognizes it as one of its own
## brushes/entities; class names and metadata alone are not sufficient.
func _classify_selection_scope(nodes: Array) -> int:
	var has_managed := false
	var has_native := false
	for node in nodes:
		if not is_instance_valid(node):
			continue
		var is_managed := false
		if level_root:
			is_managed = level_root.is_brush_node(node) or level_root.is_entity_node(node)
		if is_managed:
			has_managed = true
		else:
			has_native = true
		if has_managed and has_native:
			return DockSelectionScope.MIXED
	if has_managed:
		return DockSelectionScope.MANAGED
	if has_native:
		return DockSelectionScope.NATIVE
	return DockSelectionScope.EMPTY


func _current_selection_scope() -> int:
	return _classify_selection_scope(_selection_nodes)


func _get_managed_selection_counts(nodes: Array) -> Dictionary:
	var brushes := 0
	var entities := 0
	if not level_root:
		return {"brushes": brushes, "entities": entities, "total": 0}
	for node in nodes:
		if not is_instance_valid(node):
			continue
		if level_root.is_brush_node(node):
			brushes += 1
		elif level_root.is_entity_node(node):
			entities += 1
	return {"brushes": brushes, "entities": entities, "total": brushes + entities}


func _first_selected_brush() -> Node:
	if not level_root:
		return null
	for node in _selection_nodes:
		if is_instance_valid(node) and level_root.is_brush_node(node):
			return node
	return null


## Fail closed before a dock action can silently filter the selection. Most
## actions accept any all-HammerForge selection, while brush/entity-specific
## handlers opt into a stricter all-members requirement. Scatter is the one
## dock workflow that intentionally consumes ordinary Node3D positions.
func _guard_selection_action(
	action_name: String,
	requirement: int = DockSelectionRequirement.MANAGED,
) -> bool:
	var scope := _current_selection_scope()
	if scope == DockSelectionScope.MIXED:
		var mixed_message := "%s: %s" % [action_name, MIXED_SELECTION_MESSAGE]
		show_toast(mixed_message, 1)
		return false
	if (
		scope == DockSelectionScope.NATIVE
		and requirement != DockSelectionRequirement.NATIVE_ALLOWED
	):
		var native_message := (
			"%s requires HammerForge brushes or entities; ordinary Godot nodes were left unchanged."
			% action_name
		)
		show_toast(native_message, 1)
		return false
	if scope == DockSelectionScope.MANAGED:
		var counts := _get_managed_selection_counts(_selection_nodes)
		if requirement == DockSelectionRequirement.BRUSHES_ONLY and int(counts["entities"]) > 0:
			var brushes_only := HFTranslationType.t(
				"{command} requires a brush-only selection; entities were left unchanged."
			)
			show_toast(brushes_only.format({"command": action_name}), 1)
			return false
		if requirement == DockSelectionRequirement.ENTITIES_ONLY and int(counts["brushes"]) > 0:
			var entities_only := HFTranslationType.t(
				"{command} requires an entity-only selection; brushes were left unchanged."
			)
			show_toast(entities_only.format({"command": action_name}), 1)
			return false
	return true


func set_selection_nodes(nodes: Array) -> void:
	_selection_nodes = nodes
	if not _live_sync_enabled and level_root != null and is_instance_valid(level_root):
		for n in nodes:
			if n is LightmapGI:
				var b_node := level_root.get("baked_container") as Node3D
				if b_node == null and level_root.has_method("get_node_or_null"):
					b_node = level_root.get_node_or_null("BakedGeometry") as Node3D
				if b_node != null and is_instance_valid(b_node) and not b_node.visible:
					b_node.visible = true
				break
	if selection_info and level_root:
		selection_info.set_kinds(_lazy_script("res://addons/hammerforge/hf_quick_select.gd").kind_counts(level_root, nodes))
	var selection_scope := _current_selection_scope()
	var managed_counts := _get_managed_selection_counts(_selection_nodes)
	var has_brush_selection := (
		selection_scope == DockSelectionScope.MANAGED
		and int(managed_counts["brushes"]) > 0
		and int(managed_counts["entities"]) == 0
	)
	_has_brush_selection = has_brush_selection
	sync_build_mode_visibility()
	# Extrude & Vertex modes live in the 3D viewport HUD; keep legacy toolbar copies hidden.
	if _edit_tools_separator:
		_edit_tools_separator.visible = false
	if tool_extrude_up:
		tool_extrude_up.visible = false
	if tool_extrude_down:
		tool_extrude_down.visible = false
	if _vertex_tool_separator:
		_vertex_tool_separator.visible = false
	if tool_vertex:
		tool_vertex.visible = false
	refresh_structure_section()
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").refresh_bake_settings(self)
	# Selecting part of an existing array turns the section into an editor for it;
	# this also redraws the ghost, which follows the selection.
	refresh_array_section()
	refresh_hollow_section()
	set_selection_count(nodes.size())
	# Mark hints dirty so selection-dependent buttons update
	_hints_dirty = true
	_update_context_hints()
	_update_disabled_hints()
	# Refresh Entity I/O list and property form when selection changes
	var selected_entity: Node = null
	var entity_only_selection := (
		selection_scope == DockSelectionScope.MANAGED
		and int(managed_counts["entities"]) > 0
		and int(managed_counts["brushes"]) == 0
	)
	if level_root and entity_only_selection:
		for node in nodes:
			if level_root.is_entity_node(node) and node is DraftEntity:
				selected_entity = node
				break
	# A brush tied to an entity class counts as a brush, so it never reached the
	# branch above and its properties and its wiring had nowhere to be edited
	# (#728). One subject, the first of them, the way a point entity selection
	# takes the first.
	if selected_entity == null and level_root:
		for node in nodes:
			if node is Node3D and HFEntityPropUtils.is_brush_entity(node):
				selected_entity = node
				break
	# Several entities, or doors and lights together, are edited as one (#1729).
	# A plain brush beside them still leaves one subject, whose edit it refuses.
	var subjects: Array = []
	if selected_entity and level_root:
		var plain_brush := false
		for node in nodes:
			if level_root.is_brush_node(node) and not HFEntityPropUtils.is_brush_entity(node):
				plain_brush = true
				break
		if not plain_brush:
			subjects = _lazy_script("res://addons/hammerforge/ui/hf_entity_multi_edit.gd").subjects(level_root, nodes)
	if subjects.size() > 1:
		selected_entity = subjects[0]
		_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").rebuild_multi_entity_props(self, subjects)
	elif selected_entity:
		_rebuild_entity_props(selected_entity)
	if selected_entity:
		if _entity_io_section:
			_entity_io_section.visible = true
		if _io_wiring_section:
			_io_wiring_section.visible = true
		if _io_wiring_panel:
			_io_wiring_panel.set_source_entity(selected_entity)
	else:
		_clear_entity_props()
		if _entity_io_section:
			_entity_io_section.visible = false
		if _io_wiring_section:
			_io_wiring_section.visible = false
		if _io_wiring_panel:
			_io_wiring_panel.set_source_entity(null)
	for cat_hdr in _category_headers:
		if is_instance_valid(cat_hdr) and str(cat_hdr.get_meta("hf_cat_title", "")) == "Entities & Prefabs":
			cat_hdr.visible = (selected_entity != null)
	_sync_objects_props_visibility()


## A typed Grid Angle turns the floor grid, its lines through where they ran.
func _on_grid_angle_changed(value: float) -> void:
	if not is_instance_valid(level_root) or not level_root.grid_system:
		return
	level_root.grid_system.set_turn(value)
	if is_instance_valid(_plugin):
		_plugin._update_hud_context()


## The level's grid turned, from the field, Align Grid or Reset Grid: the field
## shows the turn it took, between -45 and 45.
func _on_root_grid_turn_changed(degrees: float) -> void:
	if grid_angle_spin:
		grid_angle_spin.set_value_no_signal(degrees)


func _on_grid_position_command(action: String) -> void:
	if not is_instance_valid(level_root) or not level_root.grid_system:
		return
	level_root.grid_system.run_command(action, _selection_nodes)
	if is_instance_valid(_plugin):
		_plugin._update_hud_context()


func _update_grid_command_tooltips() -> void:
	var km := _keymap if _keymap else HFKeymap.load_or_default("")
	for action in _grid_command_buttons:
		var button: Button = _grid_command_buttons[action]
		button.tooltip_text = (
			HFCommandRegistry.label(action) + " (" + km.get_display_string(action) + ")"
		)


func _build_snap_mode_buttons() -> void:
	# Find the GridRow parent to add snap mode row after it
	var grid_row = grid_snap.get_parent() if grid_snap else null
	if not grid_row or not grid_row.get_parent():
		return
	var parent = grid_row.get_parent()
	var idx = grid_row.get_index() + 1
	var angle_label := Label.new()
	angle_label.text = "Angle"
	grid_row.add_child(angle_label)
	grid_angle_spin = SpinBox.new()
	grid_angle_spin.name = "GridAngle"
	grid_angle_spin.min_value = -180.0
	grid_angle_spin.max_value = 180.0
	grid_angle_spin.step = 0.01
	grid_angle_spin.custom_arrow_step = 15.0
	grid_angle_spin.suffix = "°"
	grid_angle_spin.accessibility_name = "Grid Angle"
	grid_angle_spin.tooltip_text = "Turn the floor grid about up. 0 is the world's grid"
	grid_angle_spin.value_changed.connect(_on_grid_angle_changed)
	grid_row.add_child(grid_angle_spin)
	var position_row := GridContainer.new()
	position_row.name = "GridPosition"
	position_row.columns = 2
	position_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	position_row.add_theme_constant_override("h_separation", 4)
	position_row.add_theme_constant_override("v_separation", 4)
	for pair in [
		["grid_up", "Grid Up"],
		["grid_down", "Grid Down"],
		["grid_reset", "Reset Grid"],
		["grid_align", "Align Grid"]
	]:
		var button := _make_button(pair[1])
		button.clip_text = false
		button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(_on_grid_position_command.bind(pair[0]))
		position_row.add_child(button)
		_grid_command_buttons[pair[0]] = button
	if _advanced_build_section and _advanced_build_section.get_content():
		_advanced_build_section.get_content().add_child(position_row)
	else:
		parent.add_child(position_row)
		parent.move_child(position_row, idx)
	_update_grid_command_tooltips()
	var row = HFUIFactory.make_wrap_row()
	row.name = "SnapTargets"
	_snap_mode_row = row
	var lbl = Label.new()
	lbl.text = "Snap:"
	lbl.custom_minimum_size.x = 70
	row.add_child(lbl)
	snap_grid_btn = Button.new()
	snap_grid_btn.text = "G"
	snap_grid_btn.tooltip_text = "Grid snap"
	snap_grid_btn.toggle_mode = true
	snap_grid_btn.button_pressed = true
	snap_grid_btn.custom_minimum_size.x = 32
	snap_grid_btn.toggled.connect(_on_snap_mode_toggled.bind(1))
	row.add_child(snap_grid_btn)
	snap_vertex_btn = Button.new()
	snap_vertex_btn.text = "V"
	snap_vertex_btn.tooltip_text = "Vertex snap (brush corners)"
	snap_vertex_btn.toggle_mode = true
	snap_vertex_btn.custom_minimum_size.x = 32
	snap_vertex_btn.toggled.connect(_on_snap_mode_toggled.bind(2))
	row.add_child(snap_vertex_btn)
	snap_center_btn = Button.new()
	snap_center_btn.text = "C"
	snap_center_btn.tooltip_text = "Center snap (brush centers)"
	snap_center_btn.toggle_mode = true
	snap_center_btn.custom_minimum_size.x = 32
	snap_center_btn.toggled.connect(_on_snap_mode_toggled.bind(4))
	row.add_child(snap_center_btn)
	snap_edge_btn = Button.new()
	snap_edge_btn.text = "E"
	snap_edge_btn.tooltip_text = "Edge snap (brush edge midpoints)"
	snap_edge_btn.toggle_mode = true
	snap_edge_btn.custom_minimum_size.x = 32
	snap_edge_btn.toggled.connect(_on_snap_mode_toggled.bind(8))
	row.add_child(snap_edge_btn)
	snap_perp_btn = Button.new()
	snap_perp_btn.text = "P"
	snap_perp_btn.tooltip_text = "Perpendicular snap (drop onto brush edges)"
	snap_perp_btn.toggle_mode = true
	snap_perp_btn.custom_minimum_size.x = 32
	snap_perp_btn.toggled.connect(_on_snap_mode_toggled.bind(16))
	row.add_child(snap_perp_btn)
	parent.add_child(row)
	parent.move_child(row, idx)
	_build_draw_on_face_row(parent, idx + 1)
	# Axis Lock row
	var axis_row = HBoxContainer.new()
	axis_row.name = "AxisLocks"
	_axis_lock_row = axis_row
	var axis_lbl = Label.new()
	axis_lbl.text = "Axis:"
	axis_lbl.custom_minimum_size.x = 70
	axis_row.add_child(axis_lbl)
	_axis_lock_x = Button.new()
	_axis_lock_x.text = "X"
	_axis_lock_x.tooltip_text = "Lock to X axis"
	_axis_lock_x.toggle_mode = true
	_axis_lock_x.custom_minimum_size.x = 32
	_axis_lock_x.add_theme_color_override(
		"font_pressed_color", _get_editor_color("axis_x_color", Color(1.0, 0.3, 0.3))
	)
	_axis_lock_x.toggled.connect(_on_axis_lock_toggled.bind(1))
	axis_row.add_child(_axis_lock_x)
	_axis_lock_y = Button.new()
	_axis_lock_y.text = "Y"
	_axis_lock_y.tooltip_text = "Lock to Y axis"
	_axis_lock_y.toggle_mode = true
	_axis_lock_y.custom_minimum_size.x = 32
	_axis_lock_y.add_theme_color_override(
		"font_pressed_color", _get_editor_color("axis_y_color", Color(0.3, 1.0, 0.3))
	)
	_axis_lock_y.toggled.connect(_on_axis_lock_toggled.bind(2))
	axis_row.add_child(_axis_lock_y)
	_axis_lock_z = Button.new()
	_axis_lock_z.text = "Z"
	_axis_lock_z.tooltip_text = "Lock to Z axis"
	_axis_lock_z.toggle_mode = true
	_axis_lock_z.custom_minimum_size.x = 32
	_axis_lock_z.add_theme_color_override(
		"font_pressed_color", _get_editor_color("axis_z_color", Color(0.3, 0.5, 1.0))
	)
	_axis_lock_z.toggled.connect(_on_axis_lock_toggled.bind(3))
	axis_row.add_child(_axis_lock_z)
	parent.add_child(axis_row)
	parent.move_child(axis_row, idx + 2)


## Beside the Snap row, as it decides where a draw's points go too (#1401).
func _build_draw_on_face_row(parent: Node, index: int) -> void:
	var face_row := HBoxContainer.new()
	face_row.name = "DrawOnFace"
	_draw_on_face_row = face_row
	var face_lbl := Label.new()
	face_lbl.text = "Draw:"
	face_lbl.custom_minimum_size.x = 70
	face_row.add_child(face_lbl)
	draw_on_face_btn = Button.new()
	draw_on_face_btn.text = "On Face"
	draw_on_face_btn.tooltip_text = (
		"Draw on Face: a draw that starts on a brush face builds on that face's plane."
		+ "\nA Solid grows out of the face and a Cut into it."
	)
	draw_on_face_btn.toggle_mode = true
	face_row.add_child(draw_on_face_btn)
	parent.add_child(face_row)
	parent.move_child(face_row, index)


func _on_axis_lock_toggled(pressed: bool, axis: int) -> void:
	if not level_root:
		return
	if pressed:
		# Unpress the other two buttons
		if axis != 1 and _axis_lock_x:
			_axis_lock_x.set_pressed_no_signal(false)
		if axis != 2 and _axis_lock_y:
			_axis_lock_y.set_pressed_no_signal(false)
		if axis != 3 and _axis_lock_z:
			_axis_lock_z.set_pressed_no_signal(false)
		level_root.set_axis_lock(axis, true)
	else:
		level_root.set_axis_lock(0, false)


func update_axis_lock_buttons(axis: int) -> void:
	if _axis_lock_x:
		_axis_lock_x.set_pressed_no_signal(axis == 1)
	if _axis_lock_y:
		_axis_lock_y.set_pressed_no_signal(axis == 2)
	if _axis_lock_z:
		_axis_lock_z.set_pressed_no_signal(axis == 3)


func _on_snap_mode_toggled(pressed: bool, mode: int) -> void:
	if level_root and level_root.get("snap_system"):
		level_root.snap_system.set_mode(mode, pressed)


func _on_grid_snap_value_changed(value: float) -> void:
	if syncing_snap:
		return
	_apply_grid_snap(value)


func _on_snap_button_toggled(pressed: bool, button: Button) -> void:
	if syncing_snap:
		return
	if not pressed:
		return
	var snap_value = float(button.get_meta("snap_value"))
	_apply_grid_snap(snap_value)


func _apply_grid_snap(value: float) -> void:
	syncing_snap = true
	grid_snap.value = value
	syncing_snap = false
	# The SpinBox clamps to the range the control declares. Everything below has
	# to use what it ended up holding rather than what it was handed, or an
	# imported 4096 leaves the dock reading 128 while the level snaps to 4096 and
	# the out-of-range number goes into the prefs file to come back next session.
	var applied: float = grid_snap.value
	_sync_snap_buttons(applied)
	if not syncing_grid:
		_commit_root_property("grid_snap", applied, "Set Grid Snap", false, UndoRedo.MERGE_ENDS)
	_save_user_pref("grid_snap", applied)
	grid_snap_applied.emit(applied)


func _sync_snap_buttons(value: float) -> void:
	syncing_snap = true
	var matched = false
	for button in snap_buttons:
		if not button:
			continue
		var snap_value = float(button.get_meta("snap_value"))
		var is_match = is_equal_approx(value, snap_value)
		button.button_pressed = is_match
		if is_match:
			matched = true
	if not matched:
		for button in snap_buttons:
			if button:
				button.button_pressed = false
	syncing_snap = false


func _on_ui_motion_selected(index: int) -> void:
	HFAccessibility.motion = index as HFAccessibility.Motion
	_save_user_pref(HFAccessibility.MOTION_PREF, index)


## The language switch (#1702). The pref is written first, then the plugin
## rebuilds this dock in place: a control looks its text up as it is built, so
## the words cannot change without new controls — but the rebuilt dock is put
## back where this one stands, so the tab keeps its place.
func _on_ui_language_selected(index: int) -> void:
	var choices := HFTranslationType.LANGUAGE_CHOICES
	var code := str(choices[clampi(index, 0, choices.size() - 1)])
	if ui_language and ui_language.selected != index:
		ui_language.select(clampi(index, 0, choices.size() - 1))
	if code == HFTranslationType.language:
		return
	_save_user_pref(HFTranslationType.LANGUAGE_PREF, code)
	# The plugin owns this dock's place in the editor layout, so only it can put
	# a rebuilt dock back there. Restarting the plugin instead would remove the
	# dock and let the editor re-add it at the layout's default spot (#1702).
	if _plugin and _plugin.has_method("apply_ui_language"):
		_plugin.apply_ui_language(code)
		return
	HFTranslationType.apply_language(code)
	HFTranslationType.schedule_reload()


## Whether the Console's Status board follows the language too (#1702). Its rows
## are diagnostics, so the page opens in English; the switch is the reader's
## call, and the page repaints at once rather than after a reload.
func _on_translate_status_toggled(pressed: bool) -> void:
	_save_user_pref("translate_status", pressed)
	_apply_status_translation()


## Hand the choice to the Console, which owns the Status page: it turns that
## page's auto-translation off or on and shows its rows again in the new words.
func _apply_status_translation() -> void:
	if _plugin and _plugin.has_method("apply_status_translation"):
		_plugin.apply_status_translation()


## The language the interface is drawn in now: the preference, or the editor's
## own language while the preference says to follow it.
func _effective_language() -> String:
	var code := ""
	if _user_prefs:
		code = str(_user_prefs.get_pref(HFTranslationType.LANGUAGE_PREF, ""))
	if code == "":
		code = TranslationServer.get_tool_locale()
	return code


## The toolbar switch reads the language in use and writes the other one, so a
## mapper who cannot read the words still knows which way the press goes.
func _refresh_language_button() -> void:
	if not _language_btn:
		return
	_language_btn.text = "EN" if _effective_language().begins_with("en") else "CN"


func _on_language_button_pressed() -> void:
	var want_en := _effective_language().begins_with("en")
	var index := HFTranslationType.LANGUAGE_CHOICES.find("zh_CN" if want_en else "en")
	if index >= 0:
		_on_ui_language_selected(index)


## Put the dock's tab back where the mapper left it. The saved value is the tab's
## node name, not its index or its title, both of which move.
func _restore_dock_tab() -> void:
	if not _user_prefs or not is_instance_valid(main_tabs):
		return
	var saved := str(_user_prefs.get_pref("dock_tab", ""))
	if saved == "":
		return
	for tab_index in range(main_tabs.get_tab_count()):
		var opened := main_tabs.get_tab_control(tab_index)
		if opened and str(opened.name) == saved:
			if tab_index == main_tabs.current_tab:
				return
			_restoring_tab = true
			main_tabs.current_tab = tab_index
			_restoring_tab = false
			return


func _on_show_hud_toggled(pressed: bool) -> void:
	hud_visibility_changed.emit(pressed)
	_save_user_pref("show_hud", pressed)
	_log("HUD visibility: %s" % ("on" if pressed else "off"))


func _on_power_user_overlays_toggled(pressed: bool) -> void:
	_save_user_pref("power_user_overlays", pressed)
	power_user_overlays_changed.emit(pressed)
	_log("Power-user overlays: %s" % ("on" if pressed else "off"))


## The plugin reads the preference as it draws, so saving it is the whole switch.
func _on_size_at_cursor_toggled(pressed: bool) -> void:
	_save_user_pref("size_at_cursor", pressed)
	_log("Size at cursor: %s" % ("on" if pressed else "off"))


## Show selection size from its key and the command palette, through the switch
## so the switch, the Console and the preference all agree.
func toggle_show_selection_size() -> void:
	if show_selection_size:
		show_selection_size.button_pressed = not show_selection_size.button_pressed
		show_toast(
			(
				HFTranslationType.t("Selection size shown")
				if show_selection_size.button_pressed
				else HFTranslationType.t("Selection size hidden")
			),
			0
		)


## Draw on Face from its key and the command palette, through the button so the
## button, the key and the palette all agree (#1401).
func toggle_draw_on_face() -> void:
	if draw_on_face_btn:
		draw_on_face_btn.button_pressed = not draw_on_face_btn.button_pressed
		show_toast(
			(
				HFTranslationType.t("Draw on Face on")
				if draw_on_face_btn.button_pressed
				else HFTranslationType.t("Draw on Face off")
			),
			0
		)


func is_draw_on_face_enabled() -> bool:
	return draw_on_face_btn != null and draw_on_face_btn.button_pressed


## The plugin reads the preference on every move, so saving it is the switch.
## Turned off, the preview on screen goes now rather than at the next move.
func _on_draw_hover_preview_toggled(pressed: bool) -> void:
	_save_user_pref("draw_hover_preview", pressed)
	if not pressed and level_root and level_root.get("draw_hover"):
		level_root.draw_hover.clear()
	_log("Draw hover preview: %s" % ("on" if pressed else "off"))


func _on_show_selection_size_toggled(pressed: bool) -> void:
	_save_user_pref("show_selection_size", pressed)
	selection_size_toggled.emit(pressed)
	_log("Show selection size: %s" % ("on" if pressed else "off"))


## The panel has written the preferences; the plugin draws from them.
func _on_overlay_colors_changed() -> void:
	overlay_colors_changed.emit()


## What the plugin's selection readout measured, for the Selection Info section,
## which shows only while there is something to describe.
func set_selection_info(summary: Dictionary) -> void:
	if selection_info:
		selection_info.set_summary(summary)
	_has_selection_info = str(summary.get("kind", "")) != ""
	sync_build_mode_visibility()


func _on_follow_grid_toggled(pressed: bool) -> void:
	if syncing_grid:
		return
	_commit_root_property("grid_follow_brush", pressed, "Toggle Follow Brush")
	_log("Grid follow: %s" % ("on" if pressed else "off"))


func _on_show_grid_toggled(pressed: bool) -> void:
	if syncing_grid:
		return
	_commit_root_property("grid_visible", pressed, "Toggle Show Grid")
	_log("Grid visible: %s" % ("on" if pressed else "off"))


func _on_show_io_lines_toggled(_pressed: bool) -> void:
	_sync_io_wires()


func _on_io_wire_mode_selected(index: int) -> void:
	_save_user_pref("io_wire_mode", index)
	_sync_io_wires()


## Hand the level whether wires are drawn and which (#1730). A level bound later
## gets them too, rather than starting with its lines off under a ticked box.
func _sync_io_wires() -> void:
	if not level_root or not level_root.get("io_visualizer"):
		return
	level_root.io_visualizer.set_wire_mode(io_wire_mode_opt.selected if io_wire_mode_opt else 0)
	level_root.io_visualizer.set_enabled(_show_io_lines.button_pressed if _show_io_lines else false)


const IO_WIRE_NAMES := ["All wires", "Chain from selection", "Selection only"]


## Step the wires through none, all, the selection's chain and its own (#1730).
func cycle_io_wires() -> void:
	if not _show_io_lines or not io_wire_mode_opt:
		return
	var showing := _show_io_lines.button_pressed
	var mode := io_wire_mode_opt.selected
	if not showing:
		showing = true
		mode = 0
	elif mode < 2:
		mode += 1
	else:
		showing = false
	io_wire_mode_opt.select(mode)
	_save_user_pref("io_wire_mode", mode)
	_show_io_lines.set_pressed_no_signal(showing)
	_sync_io_wires()
	var wires: String = IO_WIRE_NAMES[mode] if showing else HFTranslationType.t("none")
	show_toast(HFTranslationType.t("I/O wires: {mode}").format({"mode": wires}), 0)


func _on_show_subtract_preview_toggled(pressed: bool) -> void:
	if level_root:
		level_root.show_subtract_preview = pressed


func _on_prefab_save_requested(prefab_name: String) -> void:
	if not level_root:
		return
	if not _guard_selection_action("Save Prefab"):
		return
	_save_prefab_from_panel(prefab_name, _selection_nodes.duplicate(), false)


func _on_prefab_save_linked_requested(prefab_name: String) -> void:
	if not level_root:
		return
	if not _guard_selection_action("Save Linked Prefab"):
		return
	_save_prefab_from_panel(prefab_name, _selection_nodes.duplicate(), true)


## The panel's Save and Save Linked. Both go through the prefab system, so the
## name becomes a safe file name and a failure is reported (#667). The panel
## used to keep its own copy that skipped both. A name that is already a file
## asks before replacing it, because the instances linked to that file follow
## whatever is saved there (#929).
func _save_prefab_from_panel(prefab_name: String, nodes: Array, linked: bool) -> void:
	var split: Dictionary = _lazy_script("res://addons/hammerforge/systems/hf_prefab_system.gd").split_selection(level_root, nodes)
	if split["brushes"].is_empty() and split["entities"].is_empty():
		return
	var path: String = _lazy_script("res://addons/hammerforge/systems/hf_prefab_system.gd").prefab_path(prefab_name)
	if not FileAccess.file_exists(path):
		_write_panel_prefab(prefab_name, nodes, linked)
		return
	var dlg := ConfirmationDialog.new()
	dlg.name = "PrefabReplaceConfirm"
	dlg.title = "Replace Prefab"
	dlg.dialog_text = HFTranslationType.t("{file} already exists. Replace it?").format(
		{"file": path.get_file()}
	)
	dlg.ok_button_text = "Replace"
	dlg.min_size = Vector2i(320, 100)
	dlg.confirmed.connect(
		func():
			if is_instance_valid(self) and is_instance_valid(level_root):
				_write_panel_prefab(prefab_name, nodes, linked)
	)
	if _plugin and _plugin.has_method("_add_confirmable_dialog"):
		_plugin.call("_add_confirmable_dialog", dlg)
	else:
		dlg.confirmed.connect(dlg.queue_free)
		dlg.canceled.connect(dlg.queue_free)
		add_child(dlg)
		dlg.popup_centered()


## The same save as Quick Save's, so Save Linked here is an undo step too (#1451).
## The selection was taken before the question, and the save drops anything
## deleted since.
func _write_panel_prefab(prefab_name: String, nodes: Array, linked: bool) -> void:
	var path = _lazy_script("res://addons/hammerforge/plugin_prefab_commands.gd").save_selection(
		undo_redo, level_root, nodes, prefab_name, linked, Callable(self, "record_history")
	)
	if path != "" and _prefab_library:
		_prefab_library.on_prefab_saved()


func _on_prefab_delete_requested(prefab_path: String) -> void:
	if prefab_path == "" or not FileAccess.file_exists(prefab_path):
		return
	DirAccess.remove_absolute(prefab_path)
	if _prefab_library:
		_prefab_library.on_prefab_saved()


## Remove a variant from a prefab.
##
## `HFPrefab.remove_variant()` has always existed and refuses to remove `base`.
## Nothing outside the suite could call it (#615), so the list of variants on a
## prefab was append-only, while the library's own header comment claimed the
## context menu could delete one.
func _on_prefab_variant_remove_requested(prefab_path: String, variant_name: String) -> void:
	if prefab_path == "" or variant_name == "":
		return
	var prefab = _lazy_script("res://addons/hammerforge/hf_prefab.gd").load_from_file(prefab_path)
	if not prefab:
		return
	if not prefab.remove_variant(variant_name):
		show_toast('"%s" is not a variant that can be removed' % variant_name, 2)
		return
	prefab.save_to_file(prefab_path)
	if _prefab_library:
		_prefab_library.on_prefab_saved()
	show_toast('Removed variant "%s"' % variant_name, 0)


func _on_prefab_variant_add_requested(prefab_path: String, variant_name: String) -> void:
	if not level_root or prefab_path == "" or variant_name == "":
		return
	if not _guard_selection_action("Add Prefab Variant"):
		return
	var prefab = _lazy_script("res://addons/hammerforge/hf_prefab.gd").load_from_file(prefab_path)
	if not prefab:
		return
	var split: Dictionary = _lazy_script("res://addons/hammerforge/systems/hf_prefab_system.gd").split_selection(level_root, _selection_nodes)
	if split["brushes"].is_empty() and split["entities"].is_empty():
		return
	prefab.add_variant_from_selection(
		variant_name,
		level_root.brush_system,
		level_root.entity_system,
		split["brushes"],
		split["entities"]
	)
	prefab.save_to_file(prefab_path)
	if _prefab_library:
		_prefab_library.on_prefab_saved()


func _on_vertex_tool_toggled(pressed: bool) -> void:
	vertex_mode_toggled.emit(pressed)


## Called by plugin to sync vertex button state.
func set_vertex_mode(enabled: bool) -> void:
	if tool_vertex:
		tool_vertex.set_pressed_no_signal(enabled)


func _on_debug_logs_toggled(pressed: bool) -> void:
	if syncing_grid:
		return
	debug_enabled = pressed
	_commit_root_property("debug_logging", pressed, "Toggle Debug Logs")
	_log("Debug logs: %s" % ("on" if pressed else "off"), true)


func _on_bake_lightmap_uv2_toggled(_pressed: bool) -> void:
	_sync_bake_option_visibility()


func _on_bake_navmesh_toggled(_pressed: bool) -> void:
	_sync_bake_option_visibility()


func _sync_bake_option_visibility() -> void:
	if bake_lightmap_texel_row and bake_lightmap_uv2:
		bake_lightmap_texel_row.visible = bake_lightmap_uv2.button_pressed
	if bake_navmesh:
		var nav_on := bake_navmesh.button_pressed
		if bake_navmesh_cell_row:
			bake_navmesh_cell_row.visible = nav_on
		if bake_navmesh_agent_row:
			bake_navmesh_agent_row.visible = nav_on
		if bake_navmesh_limits_row:
			bake_navmesh_limits_row.visible = nav_on
	if bake_generate_occluders_check:
		var occl_on := bake_generate_occluders_check.button_pressed
		for row in bake_occluder_rows:
			if is_instance_valid(row):
				row.visible = occl_on
	if bake_auto_connectors_check:
		var conn_on := bake_auto_connectors_check.button_pressed
		for row in bake_connector_rows:
			if is_instance_valid(row):
				row.visible = conn_on


func _on_hf_menu_about_to_popup() -> void:
	if not _hf_menu_btn:
		return
	var popup := _hf_menu_btn.get_popup()
	var idx := popup.get_item_index(4)
	if idx >= 0:
		var is_en := _effective_language().begins_with("en")
		popup.set_item_text(
			idx,
			"Language: English (click for 中文)" if is_en else "Language: 中文 (click for English)"
		)
	var ver_idx := popup.get_item_index(10)
	if ver_idx >= 0:
		var ver: String = str(_lazy_script("res://addons/hammerforge/hf_version.gd").display())
		popup.set_item_text(ver_idx, "HammerForge Next v%s" % (ver if ver != "" else "?"))


func _on_hf_menu_id_pressed(id: int) -> void:
	match id:
		0:
			command_palette_requested.emit()
		1:
			_on_shortcuts_help()
		2:
			_restart_tutorial()
		4:
			_on_language_button_pressed()
		6:
			if open_preferences_requested.get_connections().size() > 0:
				open_preferences_requested.emit()
			elif settings_dialog:
				settings_dialog.popup_centered()
		7:
			if agent_bridge_dialog:
				agent_bridge_dialog.popup_centered()
		8:
			if examples_dialog:
				examples_dialog.popup_centered()


func _confirm_then(message: String, action: Callable) -> void:
	if not _danger_dialog:
		_danger_dialog = ConfirmationDialog.new()
		_danger_dialog.title = "Are you sure?"
		_danger_dialog.confirmed.connect(
			func() -> void:
				if _danger_action.is_valid():
					_danger_action.call()
		)
		add_child(_danger_dialog)
	_danger_action = action
	_danger_dialog.dialog_text = message
	_danger_dialog.popup_centered()


func _arrange_level_tab() -> void:
	var entities_vbox := entity_tab.get_node_or_null("EntitiesMargin/EntitiesVBox") as VBoxContainer if entity_tab else null
	var brush_vbox := brush_tab.get_node_or_null("BrushMargin/BrushVBox") as VBoxContainer if brush_tab else null
	var manage_vbox := manage_tab.get_node_or_null("ManageMargin/ManageVBox") as VBoxContainer if manage_tab else null

	if brush_vbox:
		var presets_sec = _all_sections.get("Presets")
		if presets_sec and presets_sec.get_parent():
			presets_sec.get_parent().remove_child(presets_sec)
			brush_vbox.add_child(presets_sec)
	sync_build_mode_visibility()

	if entities_vbox:
		for sec_name in ["Prefabs", "Visgroups & Groups", "View Filters"]:
			var sec = _all_sections.get(sec_name)
			if sec and sec.get_parent():
				sec.get_parent().remove_child(sec)
				entities_vbox.add_child(sec)
			if sec is Control:
				(sec as Control).visible = false

	if manage_vbox:
		var cordon_sec: Node = _all_sections.get("Cordon (Partial Bake)") as Node
		var play_sec: Node = _all_sections.get("Playtest & Bake") as Node
		if cordon_sec and cordon_sec.get_parent() == manage_vbox and play_sec and play_sec.get_parent() == manage_vbox:
			var target_idx: int = play_sec.get_index() + 1
			if cordon_sec.get_index() < target_idx:
				target_idx -= 1
			manage_vbox.move_child(cordon_sec, target_idx)

	if primary_quick_play_btn:
		primary_quick_play_btn.visible = false

	_setup_entity_palette_container()
	_setup_category_headers()


func _refresh_lightmap_targets() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").refresh_lightmap_targets(self)


func _on_lightmap_use_selected() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_lightmap_use_selected(self)


func _on_lightmap_bake(with_geometry: bool) -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_lightmap_bake(self, with_geometry)


## Auto-collapse the built-in LightmapGI section when an external lighting module
## is registered in HammerForge workspaces; stays fully expandable with zero hidden links.
func sync_external_lighting_collapse(has_external_lighting: bool) -> void:
	if _lightmap_section != null and is_instance_valid(_lightmap_section):
		_lightmap_section.set_expanded(not has_external_lighting)


func _log(message: String, force: bool = false) -> void:
	if not debug_enabled and not force:
		return
	HFConsoleLog.shared().debug(message, "dock")
	print("[HammerForge Dock] %s" % message)


## Register one level-changing command as an undo step.
##
## Set `absolute_redo` when any argument is a live node. `restore_state()` clears
## the brushes and entities and rebuilds them from their captured info, so a node
## an undo passed over is freed and the reference the redo holds is dangling. Set
## it too when the command makes brushes, whose ids a second run would not give
## back (#1275). With it on, the do operation becomes a snapshot of the result
## instead of the call.
##
## A spin box passes a `collation_tag` naming what it sets, so a run of changes
## to it within a second is one step, as the other spins are (#2012).
func _commit_state_action(
	action_name: String,
	method_name: String,
	args: Array = [],
	absolute_redo: bool = false,
	collation_tag: String = ""
) -> void:
	if not level_root:
		return
	HFUndoHelper.commit(
		undo_redo,
		level_root,
		action_name,
		method_name,
		args,
		false,
		Callable(self, "record_history"),
		collation_tag,
		absolute_redo
	)


## `_commit_state_action()` for a command that may change nothing: the step is
## recorded only when it did (#1303). True when one was.
func _commit_state_action_if_changed(
	action_name: String, method_name: String, args: Array = [], scope_brush_ids: Array = []
) -> bool:
	if not level_root:
		return false
	return HFUndoHelper.commit_if_changed(
		undo_redo,
		level_root,
		action_name,
		method_name,
		args,
		Callable(self, "record_history"),
		scope_brush_ids
	)


func _commit_full_state_action(action_name: String, method_name: String, args: Array = []) -> void:
	if not level_root:
		return
	HFUndoHelper.commit(
		undo_redo,
		level_root,
		action_name,
		method_name,
		args,
		true,
		Callable(self, "record_history")
	)


## Register a cordon edit the dock has just made as one undo step. The cordons
## are settings, which a state action neither carries nor restores (#969). A
## merged step is the entry the history already shows, so it adds no other.
func _commit_cordon_edit(action_name: String, before: Dictionary, merge: bool = false) -> void:
	if not _lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").record_cordon_edit(
		undo_redo, level_root, action_name, before, merge
	):
		return
	var last: String = "" if history_entries.is_empty() else str(history_entries[-1]["name"])
	if not (merge and last == action_name):
		record_history(action_name)


## Register a bake profile switch the dock has just made as one undo step. The
## bake options are settings, which a state action neither carries nor restores.
func _commit_bake_profile(action_name: String, before: Dictionary) -> void:
	if _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").record_bake_profile(undo_redo, level_root, action_name, before):
		record_history(action_name)


func _on_bake_profile_selected(index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_profile_selected(self, index)


func _on_bake_profile_name_changed(_text: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").sync_bake_profile_buttons(self)


func _on_bake_profile_project_toggled(_pressed: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").sync_bake_profile_buttons(self)


func _on_bake_profile_save() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_profile_save(self)


func _on_bake_profile_delete() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_profile_delete(self)


## Register work that has already happened as one undo step.
##
## The caller took `before_state` before it started; this takes the after state
## and commits without executing, so undo puts the whole thing back in one go.
func _commit_done_state_action(action_name: String, before_state: Dictionary) -> void:
	if not level_root:
		return
	if undo_redo:
		var after_state: Dictionary = level_root.capture_full_state()
		undo_redo.create_action(action_name, UndoRedo.MERGE_DISABLE, level_root, false)
		undo_redo.add_do_method(level_root, "restore_full_state", after_state)
		undo_redo.add_undo_method(level_root, "restore_full_state", before_state)
		undo_redo.commit_action(false)
	record_history(action_name)


func _commit_precomputed_state_action(
	action_name: String,
	before_state: Dictionary,
	after_state: Dictionary,
	before_baked: PackedScene,
	after_baked: PackedScene
) -> void:
	# Async work has already completed. Register two immutable synchronous
	# snapshots so Undo and Redo never resume a coroutine or consume transient
	# cutter references.
	if undo_redo:
		undo_redo.create_action(action_name, UndoRedo.MERGE_DISABLE, level_root, false)
		undo_redo.add_do_method(
			level_root, "restore_state_with_baked_snapshot", after_state, after_baked
		)
		undo_redo.add_undo_method(
			level_root, "restore_state_with_baked_snapshot", before_state, before_baked
		)
		undo_redo.commit_action(false)
	record_history(action_name)


func _on_bake():
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake(self)


func _on_bake_dry_run() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_dry_run(self)


func _on_bake_selected() -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_selected(self)


func _on_bake_changed() -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_changed(self)


func _on_bake_check_issues() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_check_issues(self)


func _on_validate_level() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_validate_level(self)


func _on_validate_fix() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_validate_fix(self)


func _on_clear():
	_log("Clear brushes requested")
	_commit_state_action("Clear Brushes", "clear_brushes")


func _on_new_level():
	_log("New HammerForge Level requested")
	_commit_state_action("New HammerForge Level", "create_new_level")
	show_toast("New level created — floor, sun, and player spawn added", 0)


func _on_create_level_root(create_starter: bool) -> void:
	if create_starter and _plugin and _plugin.has_method("create_starter_level"):
		# One undo step for the root and what goes in it, the same path the MCP
		# bridge takes, rather than one step to make the root and one to fill it.
		_log("New HammerForge Level requested")
		var made = _plugin.call("create_starter_level")
		if not made:
			show_toast("Open or create a 3D scene first", 2)
			return
		level_root = made
		record_history("New HammerForge Level")
		show_toast("New level created — floor, sun, and player spawn added", 0)
		_hints_dirty = true
		return
	if not _plugin or not _plugin.has_method("ensure_level_root"):
		show_toast("Open or create a 3D scene first", 2)
		return
	var root = _plugin.call("ensure_level_root")
	if not root:
		show_toast("Open or create a 3D scene first", 2)
		return
	# The history browser reads its versions through this node, so adopt it
	# before the starter fill is committed against it.
	level_root = root
	if create_starter:
		_on_new_level()
	else:
		show_toast("Empty LevelRoot created - Draw + Solid is ready", 0)
	_hints_dirty = true


func _on_floor():
	_log("Create floor requested")
	_commit_state_action("Create Floor", "create_floor")


func _on_apply_cuts():
	_log("Apply cuts requested")
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").apply_pending_cuts_as_a_step(self)


func _on_clear_cuts():
	_log("Clear pending cuts requested")
	_commit_state_action("Clear Pending Cuts", "clear_pending_cuts")


func _on_commit_cuts():
	_log("Commit cuts requested (freeze=%s)" % (commit_freeze.button_pressed))
	_warn_missing_dependencies()
	if not level_root or not _can_start_bake("Commit Cuts"):
		return
	var before_state: Dictionary = level_root.capture_state()
	var before_baked: PackedScene = level_root.capture_baked_geometry_snapshot()
	selection_clear_requested.emit()
	if editor_interface:
		var selection = EditorInterface.get_selection()
		if selection:
			selection.clear()
	_set_bake_buttons_disabled(true)
	var succeeded: bool = await level_root.prepare_commit_cuts()
	_set_bake_buttons_disabled(false)
	if succeeded:
		# Finalize once, then snapshot the exact successful state. Redo restores
		# this snapshot; it never consumes _prepared_commit_cutters a second time.
		level_root.finalize_commit_cuts()
		var after_state: Dictionary = level_root.capture_state()
		var after_baked: PackedScene = level_root.capture_baked_geometry_snapshot()
		_commit_precomputed_state_action(
			"Commit Cuts", before_state, after_state, before_baked, after_baked
		)


func _on_restore_cuts():
	_log("Restore committed cuts requested")
	_commit_state_action("Restore Committed Cuts", "restore_committed_cuts")


func _on_hollow() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_hollow(self)


func _on_detach_hollow() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_detach_hollow(self)


## Selecting a wall of a hollowed brush turns the Hollow row from a command into
## an editor for that hollow: its own thickness, a Re-hollow button, and Detach.
func refresh_hollow_section() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").refresh_hollow_section(self)


func _on_move_to_floor() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_move_to_floor(self)


func _on_move_to_ceiling() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_move_to_ceiling(self)


func _on_snap_to_grid() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_snap_to_grid(self)


func _on_create_duplicate_array() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_create_duplicate_array(self)


func _on_detach_duplicate_array() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_detach_duplicate_array(self)


## Selecting a piece of an array turns the Duplicate Array section from a creator
## into an editor for that array: its own layout, its own numbers, an Update
## button and a Detach beside it.
func refresh_array_section() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").refresh_array_section(self)


func _on_duplicate_array_mode_changed(index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_duplicate_array_mode_changed(self, index)


## Any control in the Duplicate Array section, whatever its type. The ghost
## redraws from the whole section rather than from the one field that moved.
func _on_array_setting_changed(_value: Variant = null) -> void:
	_array_ghost_armed = true
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").refresh_array_preview(self)


func _on_create_structure() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_create_structure(self)


func _on_update_structure() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_update_structure(self)


func _on_detach_structure() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_detach_generator(self)


## Re-pick reads the faces picked in Face Select and the piece selected on the
## way in, which the plugin holds, so the button runs its command (#1414).
func _on_repick_structure() -> void:
	if command_requested.get_connections().is_empty():
		_set_status("Re-pick needs the HammerForge plugin running", true)
		return
	command_requested.emit("repick_trim_run")


## The settings Run Trim Along Faces builds with (#1414).
func trim_run_settings() -> Dictionary:
	return _lazy_script("res://addons/hammerforge/dock_brush_handler.gd").trim_run_settings(self)


func _on_rotate_selection(direction: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_rotate_selection(self, direction)


func _on_flip_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_flip_selection(self)


func _on_reset_rotation() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_reset_rotation(self)


func _on_apply_rotation_scale() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_apply_rotation_scale(self)


func _on_rotate_snap_changed(value: float) -> void:
	if level_root:
		level_root.rotate_snap_degrees = value


func _on_transform_pivot_changed(index: int) -> void:
	if level_root:
		level_root.transform_pivot_mode = index
	# Pick wants a point, so choosing it arms the click that takes one. The pick
	# is the plugin's, as the viewport input is.
	if index == PIVOT_PICK and not command_requested.get_connections().is_empty():
		command_requested.emit("pick_pivot")


## A pick, Clear Pivot or a load changed the level's Pivot, so the option shows
## it. Without the signal: the level has it already, and choosing Pick here arms a
## pick that nobody asked for.
func _on_root_transform_pivot_changed() -> void:
	if transform_pivot_opt and _root_has_property("transform_pivot_mode"):
		transform_pivot_opt.select(int(connected_root.get("transform_pivot_mode")))


## Any of the Mirror Copy boxes. The level keeps the three as one set of bits,
## which is what Alt+M reads.
func _on_mirror_copy_axes_changed(_pressed: bool = false) -> void:
	if not level_root:
		return
	var checks := [mirror_copy_x_check, mirror_copy_y_check, mirror_copy_z_check]
	var axes := 0
	for i in checks.size():
		var check := checks[i] as CheckBox
		if check and check.button_pressed:
			axes |= 1 << i
	level_root.mirror_copy_axes = axes


func _on_mirror_copy_edge_toggled(pressed: bool) -> void:
	if level_root:
		level_root.mirror_copy_at_edge = pressed


## The button runs the command Alt+M and the palette run rather than a copy of
## it: the copies join the plugin's selection, which the dock cannot set.
func _on_mirror_copy() -> void:
	if command_requested.get_connections().is_empty():
		_set_status("Mirror Copy needs the HammerForge plugin running", true)
		return
	command_requested.emit("mirror_copy")


func _on_remove_duplicate_array() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_remove_duplicate_array(self)


func _on_tie_entity() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_tie_entity(self)


func _on_untie_entity() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_untie_entity(self)


func _on_brush_cast_shadow_selected(index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_brush_cast_shadow_selected(self, index)


func _on_brush_lightmap_scale_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_brush_lightmap_scale_changed(self, value)


func _on_visgroup_current_toggled(pressed: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_current_toggled(self, pressed)


func _on_visgroup_bake_toggled(left_out: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_bake_toggled(self, left_out)


func _on_visgroup_lock_toggled(locked: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_lock_toggled(self, locked)


func _on_view_isolate() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_view_isolate(self)


func _on_view_isolate_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_view_isolate_selection(self)


func _on_view_end_isolate() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_view_end_isolate(self)


func _on_view_hide_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_view_hide_selection(self)


func _on_view_show_hidden() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_view_show_hidden(self)


func _on_view_previous() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_view_previous(self)


func _on_view_save() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_view_save(self)


func _on_view_restore() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_view_restore(self)


func _on_view_delete() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_view_delete(self)


func _on_visgroup_cast_shadow_selected(index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_cast_shadow_selected(self, index)


func _on_justify(mode: String) -> void:
	if not level_root:
		return
	if not _guard_selection_action("Justify UV", DockSelectionRequirement.BRUSHES_ONLY):
		return
	var treat_as_one = justify_treat_as_one.button_pressed if justify_treat_as_one else false
	_commit_state_action_if_changed(
		"Justify UV (%s)" % mode, "justify_selected_faces", [mode, treat_as_one]
	)
	_resync_uv_face()


## Turn each selected face's texture to run along one of its edges, the next
## edge round the face each press, or the edge nearest `near` (#1727).
func _on_align_to_edge(near: Variant = null) -> void:
	if not _uv_faces_ready("Align to Edge"):
		return
	_commit_state_action_if_changed("Align to Edge", "align_selected_faces_to_edge", [near])
	_resync_uv_face()


## Fit the counts in Repeats: whole repeats across and down, 0 to keep the aspect.
func _on_fit_repeats() -> void:
	if not _uv_faces_ready("Fit Repeats"):
		return
	var u := int(fit_repeats_u.value) if fit_repeats_u else 1
	var v := int(fit_repeats_v.value) if fit_repeats_v else 0
	if u <= 0 and v <= 0:
		show_toast("Give Repeats a count across or down", 1)
		return
	_commit_state_action_if_changed("Fit Repeats", "fit_selected_faces_repeats", [u, v])
	_resync_uv_face()


## Fit the strip in Strip: strip k of N across V, stretched along U.
func _on_fit_strip() -> void:
	if not _uv_faces_ready("Fit Strip"):
		return
	var count := int(fit_strip_count.value) if fit_strip_count else 4
	var index := mini(int(fit_strip_index.value) if fit_strip_index else 1, count)
	_commit_state_action_if_changed("Fit Strip", "fit_selected_faces_strip", [index, count])
	_resync_uv_face()


## The strip number can go no higher than the strips there are.
func _on_fit_strip_count_changed(value: float) -> void:
	if fit_strip_index:
		fit_strip_index.max_value = value


func _uv_faces_ready(label: String) -> bool:
	if not level_root:
		return false
	if not _guard_selection_action(label, DockSelectionRequirement.BRUSHES_ONLY):
		return false
	if _count_selected_faces() == 0:
		show_toast(
			HFTranslationType.t("Select the faces for {command}").format({"command": label}), 1
		)
		return false
	return true


## Align to Face and Align to World, beside the Justify buttons (#1419): every
## face in the face selection laid on the Face projection or on Box UV, keeping
## its scale, offset and rotation, as one undo step.
func _on_uv_align(projection: int) -> void:
	if not level_root:
		return
	var action := "Align to Face" if projection == FaceData.UVProjection.FACE else "Align to World"
	if not _guard_selection_action(action, DockSelectionRequirement.BRUSHES_ONLY):
		return
	if _count_selected_faces() == 0:
		var first := HFTranslationType.t("{command}: select the faces to align first")
		show_toast(first.format({"command": action}), 1)
		return
	if not _commit_state_action_if_changed(
		action, "align_selected_faces", [projection], _face_selection_brush_ids()
	):
		var already := HFTranslationType.t(
			"{command}: the selected faces are aligned that way already"
		)
		show_toast(already.format({"command": action}), 0)
		return
	_resync_uv_face()


## Wrap (#1428): the button runs the command the palette runs, since Wrap's clicks
## land in the viewport, which the plugin owns.
func _on_uv_wrap() -> void:
	if command_requested.get_connections().is_empty():
		show_toast("Wrap needs the HammerForge plugin running", 1)
		return
	command_requested.emit("uv_wrap")


## Link (#1437), beside Treat as One: the selected faces become one surface, one
## texture group sharing one mapping, which an edit to one of them keeps, as one
## undo step.
func _on_uv_link() -> void:
	if not level_root:
		return
	if not _guard_selection_action("Link Faces", DockSelectionRequirement.BRUSHES_ONLY):
		return
	var face_count := _count_selected_faces()
	if face_count < 2:
		show_toast("Link: select two or more faces to make one surface of", 1)
		return
	if not _commit_state_action_if_changed(
		"Link Faces", "link_selected_faces", [], _face_selection_brush_ids()
	):
		show_toast("Link: the selected faces are one surface already", 0)
		return
	var linked := HFTranslationType.tn(
		"Linked {count} face into one surface", "Linked {count} faces into one surface", face_count
	)
	show_toast(linked.format({"count": face_count}), 0)
	_resync_uv_face()


## Unlink: the selected faces leave their surfaces, each showing what it showed.
func _on_uv_unlink() -> void:
	if not level_root:
		return
	if not _guard_selection_action("Unlink Faces", DockSelectionRequirement.BRUSHES_ONLY):
		return
	if _count_selected_faces() == 0:
		show_toast("Unlink: select the faces to unlink first", 1)
		return
	if not _commit_state_action_if_changed(
		"Unlink Faces", "unlink_selected_faces", [], _face_selection_brush_ids()
	):
		show_toast("Unlink: none of the selected faces is linked", 0)
		return
	show_toast("Unlinked the selected faces", 0)


## Select Group: every face linked with the selected face.
func _on_uv_select_group() -> void:
	if not level_root:
		return
	if _count_selected_faces() == 0:
		show_toast("Select Group: select a linked face first", 1)
		return
	var count: int = level_root.select_texture_group()
	if count == 0:
		show_toast("Select Group: the selected face is not linked to any other", 1)
		return
	var linked := HFTranslationType.tn(
		"Selected the {count} face linked with it",
		"Selected the {count} faces linked with it",
		count
	)
	show_toast(linked.format({"count": count}), 0)


## The brushes the face selection is on, as an undo step's scope.
func _face_selection_brush_ids() -> Array:
	var brush_ids: Array = []
	for key in level_root.face_selection.keys():
		brush_ids.append(str(key))
	return brush_ids


## The name each UV edit's undo step goes by.
const UV_EDIT_ACTIONS := {
	"scale_up": "UV Scale x2",
	"scale_down": "UV Scale /2",
	"flip_u": "UV Flip U",
	"flip_v": "UV Flip V",
	"rotate_90": "UV Rotate 90",
}


## x2, /2, Flip U, Flip V and Rotate 90 in Paint > UV Editor. Each changes every
## face in the face selection as one step, and a press that changes nothing, such
## as /2 on a scale already at the smallest step, leaves none.
func _on_uv_edit(edit: String) -> void:
	if not level_root or not UV_EDIT_ACTIONS.has(edit):
		return
	if not _guard_selection_action(UV_EDIT_ACTIONS[edit], DockSelectionRequirement.BRUSHES_ONLY):
		return
	_commit_state_action_if_changed(UV_EDIT_ACTIONS[edit], "edit_selected_face_uvs", [edit])
	_resync_uv_face()


func get_hollow_thickness() -> float:
	return _lazy_script("res://addons/hammerforge/dock_brush_handler.gd").get_hollow_thickness(self)


func _on_create_entity() -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_create_entity(self)


func _connect_root_signals() -> void:
	HFDockConnections.connect_root(self)
	_sync_io_wires()
	if level_root:
		level_root.set_meta(&"_hf_live_bake_sync_cb", Callable(self, "_resync_live_bake_display"))
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, _live_sync_enabled)
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_baked_lock(level_root, _lock_baked_enabled)


func _disconnect_root_signals() -> void:
	HFDockConnections.disconnect_root(self)


func _sync_grid_snap_from_root() -> void:
	if connected_root and _root_has_property("grid_snap"):
		var value = float(connected_root.get("grid_snap"))
		syncing_snap = true
		grid_snap.value = value
		syncing_snap = false
		_sync_snap_buttons(value)


func _on_root_grid_snap_changed(value: float) -> void:
	syncing_snap = true
	grid_snap.value = value
	syncing_snap = false
	_sync_snap_buttons(value)
	grid_snap_applied.emit(value)


func _on_root_settings_applied() -> void:
	_sync_grid_snap_from_root()
	_sync_grid_settings_from_root()


func _on_root_paint_layer_changed(_index: int) -> void:
	_sync_paint_layers_from_root()


func _on_root_material_list_changed() -> void:
	_sync_materials_from_root()


func _on_root_face_selection_changed() -> void:
	_sync_surface_paint_from_root()
	_show_mixed_uv_fields()
	set_selection_count(_selection_nodes.size())
	_hints_dirty = true


func _sync_grid_settings_from_root() -> void:
	if not connected_root:
		return
	syncing_grid = true
	if show_grid and _root_has_property("grid_visible"):
		show_grid.button_pressed = bool(connected_root.get("grid_visible"))
	if follow_grid and _root_has_property("grid_follow_brush"):
		follow_grid.button_pressed = bool(connected_root.get("grid_follow_brush"))
	if debug_logs and _root_has_property("debug_logging"):
		debug_enabled = bool(connected_root.get("debug_logging"))
		debug_logs.button_pressed = debug_enabled
	if commit_freeze and _root_has_property("commit_freeze"):
		commit_freeze.button_pressed = bool(connected_root.get("commit_freeze"))
	if bake_merge_meshes and _root_has_property("bake_merge_meshes"):
		bake_merge_meshes.button_pressed = bool(connected_root.get("bake_merge_meshes"))
	if bake_generate_lods and _root_has_property("bake_generate_lods"):
		bake_generate_lods.button_pressed = bool(connected_root.get("bake_generate_lods"))
	if bake_unwrap_uv0 and _root_has_property("bake_unwrap_uv0"):
		bake_unwrap_uv0.button_pressed = bool(connected_root.get("bake_unwrap_uv0"))
	if bake_lightmap_uv2 and _root_has_property("bake_lightmap_uv2"):
		bake_lightmap_uv2.button_pressed = bool(connected_root.get("bake_lightmap_uv2"))
	if bake_use_face_materials and _root_has_property("bake_use_face_materials"):
		bake_use_face_materials.button_pressed = bool(connected_root.get("bake_use_face_materials"))
	if bake_lightmap_texel and _root_has_property("bake_lightmap_texel_size"):
		bake_lightmap_texel.value = float(connected_root.get("bake_lightmap_texel_size"))
	if bake_visible_only_check and _root_has_property("bake_visible_only"):
		bake_visible_only_check.button_pressed = bool(connected_root.get("bake_visible_only"))
	if export_level_environment_check and _root_has_property("export_level_environment"):
		export_level_environment_check.button_pressed = bool(
			connected_root.get("export_level_environment")
		)
	if bake_use_atlas_check and _root_has_property("bake_use_atlas"):
		bake_use_atlas_check.button_pressed = bool(connected_root.get("bake_use_atlas"))
	if bake_auto_connectors_check and _root_has_property("bake_auto_connectors"):
		bake_auto_connectors_check.button_pressed = bool(connected_root.get("bake_auto_connectors"))
	if bake_generate_occluders_check and _root_has_property("bake_generate_occluders"):
		bake_generate_occluders_check.button_pressed = bool(
			connected_root.get("bake_generate_occluders")
		)
	if bake_occluder_min_area_spin and _root_has_property("bake_occluder_min_area"):
		bake_occluder_min_area_spin.value = float(connected_root.get("bake_occluder_min_area"))
	if bake_connector_mode_opt and _root_has_property("bake_connector_mode"):
		bake_connector_mode_opt.select(int(connected_root.get("bake_connector_mode")))
	if bake_cast_shadows_opt and _root_has_property("bake_cast_shadows"):
		HFUIFactory.select_cast_shadow(
			bake_cast_shadows_opt, int(connected_root.get("bake_cast_shadows"))
		)
	if bake_connector_stair_height_spin and _root_has_property("bake_connector_stair_height"):
		bake_connector_stair_height_spin.value = float(
			connected_root.get("bake_connector_stair_height")
		)
	if bake_connector_width_spin and _root_has_property("bake_connector_width"):
		bake_connector_width_spin.value = int(connected_root.get("bake_connector_width"))
	if bake_connector_stair_threshold_spin and _root_has_property("bake_connector_stair_threshold"):
		bake_connector_stair_threshold_spin.value = float(
			connected_root.get("bake_connector_stair_threshold")
		)
	if bake_chunk_size_spin and _root_has_property("bake_chunk_size"):
		bake_chunk_size_spin.value = float(connected_root.get("bake_chunk_size"))
	if bake_navmesh and _root_has_property("bake_navmesh"):
		bake_navmesh.button_pressed = bool(connected_root.get("bake_navmesh"))
	if bake_navmesh_cell_size and _root_has_property("bake_navmesh_cell_size"):
		bake_navmesh_cell_size.value = float(connected_root.get("bake_navmesh_cell_size"))
	if bake_navmesh_cell_height and _root_has_property("bake_navmesh_cell_height"):
		bake_navmesh_cell_height.value = float(connected_root.get("bake_navmesh_cell_height"))
	if bake_navmesh_agent_height and _root_has_property("bake_navmesh_agent_height"):
		bake_navmesh_agent_height.value = float(connected_root.get("bake_navmesh_agent_height"))
	if bake_navmesh_agent_radius and _root_has_property("bake_navmesh_agent_radius"):
		bake_navmesh_agent_radius.value = float(connected_root.get("bake_navmesh_agent_radius"))
	if bake_navmesh_agent_max_climb and _root_has_property("bake_navmesh_agent_max_climb"):
		bake_navmesh_agent_max_climb.value = float(
			connected_root.get("bake_navmesh_agent_max_climb")
		)
	if bake_navmesh_agent_max_slope and _root_has_property("bake_navmesh_agent_max_slope"):
		bake_navmesh_agent_max_slope.value = float(
			connected_root.get("bake_navmesh_agent_max_slope")
		)
	if autosave_enabled and _root_has_property("hflevel_autosave_enabled"):
		autosave_enabled.button_pressed = bool(connected_root.get("hflevel_autosave_enabled"))
	if autosave_minutes and _root_has_property("hflevel_autosave_minutes"):
		autosave_minutes.value = float(connected_root.get("hflevel_autosave_minutes"))
	if autosave_keep and _root_has_property("hflevel_autosave_keep"):
		autosave_keep.value = float(connected_root.get("hflevel_autosave_keep"))
	if texture_lock_check and _root_has_property("texture_lock"):
		texture_lock_check.button_pressed = bool(connected_root.get("texture_lock"))
	if uv_texture_lock_btn and _root_has_property("texture_lock"):
		uv_texture_lock_btn.set_pressed_no_signal(bool(connected_root.get("texture_lock")))
	if rotate_snap_spin and _root_has_property("rotate_snap_degrees"):
		rotate_snap_spin.value = float(connected_root.get("rotate_snap_degrees"))
	if transform_pivot_opt and _root_has_property("transform_pivot_mode"):
		transform_pivot_opt.select(int(connected_root.get("transform_pivot_mode")))
	# Without the signal: each box's handler reads all three, and the level's set
	# would pass through a mix of old and new on the way.
	if mirror_copy_x_check and _root_has_property("mirror_copy_axes"):
		var axes := int(connected_root.get("mirror_copy_axes"))
		mirror_copy_x_check.set_pressed_no_signal((axes & 1) != 0)
		mirror_copy_y_check.set_pressed_no_signal((axes & 2) != 0)
		mirror_copy_z_check.set_pressed_no_signal((axes & 4) != 0)
	if mirror_copy_edge_check and _root_has_property("mirror_copy_at_edge"):
		mirror_copy_edge_check.set_pressed_no_signal(
			bool(connected_root.get("mirror_copy_at_edge"))
		)
	if cordon_enabled_check and _root_has_property("cordon_enabled"):
		cordon_enabled_check.button_pressed = bool(connected_root.get("cordon_enabled"))
	if _playtest_player_picker and _root_has_property("playtest_player_scene"):
		_playtest_player_picker.set("edited_resource", connected_root.get("playtest_player_scene"))
	if _playtest_player_feet_check and _root_has_property("playtest_player_feet_at_origin"):
		_playtest_player_feet_check.set_pressed_no_signal(
			bool(connected_root.get("playtest_player_feet_at_origin"))
		)
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").sync_cordon_ui(self)
	refresh_visgroup_ui()
	syncing_grid = false
	_sync_bake_option_visibility()
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").sync_bake_profile_ui(self)


func _on_bake_started() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_started(self)


func _on_bake_progress(value: float, label: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_progress(self, value, label)


func _on_autosave_failed(error_message: String) -> void:
	push_warning("HammerForge autosave failed: %s" % error_message)
	show_toast(HFTranslationType.t("Autosave failed: {error}").format({"error": error_message}), 2)
	if _autosave_warning:
		_autosave_warning.text = "Autosave failed! Save manually."
		_autosave_warning.tooltip_text = error_message
		_autosave_warning.visible = true
		# Auto-hide after 30 seconds (will reappear if it fails again)
		if _autosave_warning.is_inside_tree():
			get_tree().create_timer(30.0).timeout.connect(
				func():
					if is_instance_valid(_autosave_warning):
						_autosave_warning.visible = false
			)


const AUTOSAVE_WAITING_TEXT := "Autosave waiting for a pause"


## The status line says when a timed autosave is put off until editing pauses,
## and lets go of the line when it runs (#1736).
func _on_autosave_waiting(waiting: bool) -> void:
	if waiting:
		_set_status(AUTOSAVE_WAITING_TEXT)
	elif status_label and status_label.text == AUTOSAVE_WAITING_TEXT:
		_set_status("Ready")


func _on_hflevel_save_completed(path: String) -> void:
	_set_status("Saved .hflevel", false, 3.0)
	show_toast(HFTranslationType.t("Saved: {file}").format({"file": path.get_file()}), 0)
	if _user_prefs:
		_user_prefs.add_recent_file(path)
		_user_prefs.save()


func _on_hflevel_save_failed(path: String, error_message: String) -> void:
	push_warning("HammerForge save failed for %s: %s" % [path, error_message])
	_set_status(
		HFTranslationType.message("Failed to save .hflevel: {file}", {"file": path}), true, 5.0
	)
	show_toast(HFTranslationType.t("Save failed: {file}").format({"file": path}), 2)


func _on_root_user_message(text: String, level: int) -> void:
	show_toast(text, level)
	# Toasts fade. The Console's log is where the same message stays readable
	# after the fact, which is the only place a failed bake can be reconstructed
	# from. LevelRoot's levels are 0 info / 1 warning / 2 error, matching
	# HFConsoleLog's first three.
	HFConsoleLog.shared().append(clampi(level, 0, 2), text, "level")


func _on_bake_finished(success: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_bake_finished(self, success)
	if level_root:
		level_root.set_meta(&"_hf_live_bake_sync_cb", Callable(self, "_resync_live_bake_display"))
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, _live_sync_enabled)
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_baked_lock(level_root, _lock_baked_enabled)


func _resync_live_bake_display() -> void:
	if level_root and is_instance_valid(level_root):
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, _live_sync_enabled)
		_notify_baked_override_if_needed()


func _notify_baked_override_if_needed() -> void:
	if not _live_sync_enabled or level_root == null or not is_instance_valid(level_root):
		_baked_override_last_reason = ""
		return
	var reason = _lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").override_reason(level_root)
	if reason in ["hide", "isolate", "visgroup"] and reason != _baked_override_last_reason:
		show_toast(
			HFTranslationType.t("Baked view paused while hiding/isolating — Alt+H or / restores Baked view"),
			0
		)
	_baked_override_last_reason = reason


func _on_live_sync_bake_toggled(pressed: bool) -> void:
	_live_sync_enabled = pressed
	_save_user_pref("live_sync_bake", pressed)
	_live_sync_debounce = 0.0
	if live_sync_bake_check and live_sync_bake_check.button_pressed != pressed:
		live_sync_bake_check.set_pressed_no_signal(pressed)
	_refresh_baked_view_button()
	if level_root:
		level_root.set_meta(&"_hf_live_bake_sync_cb", Callable(self, "_resync_live_bake_display"))
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, _live_sync_enabled)


func _refresh_baked_view_button() -> void:
	if _baked_view_btn == null or not is_instance_valid(_baked_view_btn):
		return
	_baked_view_btn.set_pressed_no_signal(_live_sync_enabled)
	_baked_view_btn.flat = false
	_baked_view_btn.theme_type_variation = "FlatButton"
	_baked_view_btn.custom_minimum_size = Vector2(0, HFEditorTheme.TOOLBAR_BUTTON_HEIGHT)
	_baked_view_btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_baked_view_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_baked_view_btn.add_theme_constant_override("h_separation", 4)
	var icon_names := ["BakedLightmap", "LightmapGI"] if _live_sync_enabled else ["MeshInstance3D", "Edit", "BoxMesh"]
	var ic := _find_editor_icon(icon_names)
	_baked_view_btn.icon = ic
	_baked_view_btn.text = HFTranslationType.t("Baked") if _live_sync_enabled else HFTranslationType.t("Draft")
	var accent := HFThemeUtils.accent(editor_base_control)
	var muted := HFThemeUtils.muted_text(editor_base_control)
	var icon_col := accent if _live_sync_enabled else muted
	_baked_view_btn.add_theme_color_override("icon_normal_color", icon_col)
	_baked_view_btn.add_theme_color_override("icon_pressed_color", accent)
	_baked_view_btn.add_theme_color_override("icon_hover_color", accent if _live_sync_enabled else HFEditorTheme.get_editor_color(editor_base_control, self, "font_color", Color.WHITE))
	_baked_view_btn.add_theme_color_override("icon_hover_pressed_color", accent)
	_baked_view_btn.tooltip_text = HFTranslationType.t(
		"Baked / Lightmap View — Click to return to 0ms Live Edit view"
		if _live_sync_enabled
		else "Edit View (Live 0ms Draft) — Click to preview Baked / Lightmap view"
	)


func _on_lock_baked_toggled(pressed: bool) -> void:
	_lock_baked_enabled = pressed
	_save_user_pref("lock_baked_geometry", pressed)
	if lock_baked_check and lock_baked_check.button_pressed != pressed:
		lock_baked_check.set_pressed_no_signal(pressed)
	_refresh_lock_baked_button()
	if level_root:
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_baked_lock(level_root, _lock_baked_enabled)


func _refresh_lock_baked_button() -> void:
	if _lock_baked_btn == null or not is_instance_valid(_lock_baked_btn):
		return
	_lock_baked_btn.set_pressed_no_signal(_lock_baked_enabled)
	_lock_baked_btn.flat = false
	_lock_baked_btn.theme_type_variation = "FlatButton"
	_lock_baked_btn.custom_minimum_size = Vector2(26, HFEditorTheme.TOOLBAR_BUTTON_HEIGHT)
	var icon_names := ["Lock", "GuiLocked"] if _lock_baked_enabled else ["Unlock", "GuiUnlocked"]
	var ic := _find_editor_icon(icon_names)
	_lock_baked_btn.icon = ic
	_lock_baked_btn.text = "" if ic != null else ("🔒" if _lock_baked_enabled else "🔓")
	var accent := HFThemeUtils.accent(editor_base_control)
	var muted := HFThemeUtils.muted_text(editor_base_control)
	var icon_col := accent if _lock_baked_enabled else muted
	_lock_baked_btn.add_theme_color_override("icon_normal_color", icon_col)
	_lock_baked_btn.add_theme_color_override("icon_pressed_color", accent)
	_lock_baked_btn.add_theme_color_override("icon_hover_color", accent if _lock_baked_enabled else HFEditorTheme.get_editor_color(editor_base_control, self, "font_color", Color.WHITE))
	_lock_baked_btn.add_theme_color_override("icon_hover_pressed_color", accent)
	_lock_baked_btn.tooltip_text = HFTranslationType.t(
		"BakedGeometry locked in 3D viewport — click to unlock"
		if _lock_baked_enabled
		else "BakedGeometry unlocked in 3D viewport — click to lock"
	)


func _tick_live_sync_bake(delta: float) -> void:
	if not Engine.is_editor_hint() or level_root == null or not is_instance_valid(level_root):
		return
	var baked := level_root.get("baked_container") as Node3D
	if baked == null or not is_instance_valid(baked):
		return
	if _lock_baked_enabled and not baked.has_meta("_edit_lock_"):
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_baked_lock(level_root, true)
	elif not _lock_baked_enabled and baked.has_meta("_edit_lock_"):
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_baked_lock(level_root, false)
	if not _live_sync_enabled:
		_live_sync_debounce = 0.28
		return
	var dirty = (
		not level_root._dirty_brush_ids.is_empty()
		or bool(level_root._full_reconcile_needed)
	)
	var has_preview := level_root.get("preview_brush") != null
	var has_override = _lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").has_visibility_override(level_root)
	if dirty or has_preview or _live_sync_was_active or (not baked.visible and not has_override) or (baked.visible and has_override):
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, true)
	_notify_baked_override_if_needed()
	_live_sync_was_active = dirty or has_preview
	if _live_sync_running or _bake_disabled:
		_live_sync_debounce = 0.28
		return
	if level_root.has_method("is_bake_in_flight") and level_root.is_bake_in_flight():
		_live_sync_debounce = 0.28
		return
	if not dirty:
		_live_sync_debounce = 0.28
		return
	if _lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").is_editor_interacting(self, level_root):
		_live_sync_debounce = 0.28
		return
	_live_sync_debounce -= delta
	if _live_sync_debounce <= 0.0:
		_run_live_sync_bake()


func _run_live_sync_bake() -> void:
	if _live_sync_running or level_root == null or not is_instance_valid(level_root):
		return
	_live_sync_running = true
	var root = level_root
	var mask := get_collision_layer_mask()
	var preview_mode = _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").get_bake_preview_mode(self)
	if not root._dirty_brush_ids.is_empty() and not root._full_reconcile_needed:
		await root.bake_dirty(mask, preview_mode)
	else:
		await root.bake(true, false, mask, preview_mode)
	_live_sync_running = false
	_live_sync_debounce = 0.28
	if is_instance_valid(root):
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(root, _live_sync_enabled)
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_baked_lock(root, _lock_baked_enabled)


func record_sanity_issues(issues: Array) -> void:
	if _plugin != null and is_instance_valid(_plugin):
		var panel = _plugin.get("console_panel")
		if panel != null and is_instance_valid(panel) and panel.has_method("record_sanity"):
			panel.record_sanity(issues)


func _set_bake_buttons_disabled(disabled: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").set_bake_buttons_disabled(self, disabled)


func _can_start_bake(action_label: String) -> bool:
	return _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").can_start_bake(self, action_label)


func _on_quick_play(show_start_hint := false) -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_quick_play(self, show_start_hint)


func _on_quick_play_from_camera() -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_quick_play_from_camera(self)


func _on_quick_play_selected_area() -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_quick_play_selected_area(self)


func _on_export_playtest() -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_export_playtest(self)


func _on_export_game_scene() -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_export_game_scene(self)


func _on_spawn_validate() -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_spawn_validate(self)


func _on_spawn_auto_create() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_spawn_auto_create(self)


func _on_show_spawn_debug_toggled(enabled: bool) -> void:
	await _lazy_script("res://addons/hammerforge/dock_manage_handler.gd").on_show_spawn_debug_toggled(self, enabled)


func _on_playtest_player_changed(resource: Resource) -> void:
	if syncing_grid:
		return
	var scene: PackedScene = resource as PackedScene
	_commit_root_property("playtest_player_scene", scene, "Set Playtest Player")
	_log(
		"Playtest player: %s"
		% (scene.resource_path if scene else "(built-in debug player)")
	)


func _on_playtest_player_feet_toggled(pressed: bool) -> void:
	if syncing_grid:
		return
	_commit_root_property(
		"playtest_player_feet_at_origin", pressed, "Toggle Playtest Player Feet at Origin"
	)
	_log("Playtest player feet at origin: %s" % ("on" if pressed else "off"))


func _warn_missing_dependencies() -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").warn_missing_dependencies(self)


func _run_validation(auto_fix: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_manage_handler.gd").run_validation(self, auto_fix)


func _update_perf_panel() -> void:
	if _perf_summary_label and is_instance_valid(_perf_summary_label):
		if not level_root:
			_perf_summary_label.text = HFTranslationType.t("Brushes: 0 · Entities: 0 · Bake: -")
		else:
			var bc := int(level_root.get_live_brush_count())
			var ec := int(level_root.get_entity_count())
			var ms := int(level_root.get_last_bake_duration_ms())
			var ms_txt := ("%d ms" % ms) if ms > 0 else "-"
			_perf_summary_label.text = HFTranslationType.t("Brushes: %d · Entities: %d · Bake: %s") % [bc, ec, ms_txt]
	if not perf_brushes_value or not perf_paint_mem_value or not perf_bake_chunks_value:
		return
	if not level_root:
		perf_brushes_value.text = "0"
		if perf_entity_value:
			perf_entity_value.text = "0"
		if perf_vertex_value:
			perf_vertex_value.text = "0"
		perf_paint_mem_value.text = "0 KB"
		perf_bake_chunks_value.text = "0"
		if perf_bake_time_value:
			perf_bake_time_value.text = "-"
		if perf_chunk_rec_value:
			perf_chunk_rec_value.text = "-"
		if perf_health_label:
			perf_health_label.text = "-"
			perf_health_label.remove_theme_color_override("font_color")
		if perf_brush_bar:
			perf_brush_bar.value = 0
		return

	var brush_count := int(level_root.get_live_brush_count())
	perf_brushes_value.text = str(brush_count)

	if perf_entity_value:
		perf_entity_value.text = str(level_root.get_entity_count())

	if perf_vertex_value:
		perf_vertex_value.text = str(level_root.get_total_vertex_estimate())

	var bytes = level_root.get_paint_memory_bytes()
	perf_paint_mem_value.text = _format_bytes(bytes)
	perf_bake_chunks_value.text = str(level_root.get_bake_chunk_count())

	if perf_bake_time_value:
		var ms = int(level_root.get_last_bake_duration_ms())
		var took := HFTranslationType.t("{ms} ms").format({"ms": ms})
		perf_bake_time_value.text = took if ms > 0 else "-"

	if perf_chunk_rec_value:
		var rec: float = level_root.get_recommended_chunk_size()
		var recommended := "%.0f" % rec
		perf_chunk_rec_value.text = recommended if rec > 0.0 else "N/A"

	# Brush count progress bar
	if perf_brush_bar:
		perf_brush_bar.value = mini(brush_count, int(perf_brush_bar.max_value))

	# Health summary with color coding
	if perf_health_label:
		var health: Dictionary = level_root.get_level_health()
		perf_health_label.text = health.get("label", "-")
		perf_health_label.tooltip_text = str(health.get("detail", ""))
		var severity: int = health.get("severity", 0)
		var ok_color = HFThemeUtils.success_color(editor_base_control)
		var warn_color = HFThemeUtils.warning_color(editor_base_control)
		var danger_color = HFThemeUtils.error_color(editor_base_control)
		match severity:
			0:
				perf_health_label.add_theme_color_override("font_color", ok_color)
			1:
				perf_health_label.add_theme_color_override("font_color", warn_color)
			_:
				perf_health_label.add_theme_color_override("font_color", danger_color)

	# Coloured by the level's health rather than thresholds of its own, which
	# turned the count red at a size the health label still called fine.
	var ok_c = HFThemeUtils.success_color(editor_base_control)
	var warn_c = HFThemeUtils.warning_color(editor_base_control)
	var danger_c = HFThemeUtils.error_color(editor_base_control)
	var count_severity := int(level_root.get_level_health().get("severity", 0))
	if count_severity == 0:
		perf_brushes_value.add_theme_color_override("font_color", ok_c)
	elif count_severity == 1:
		perf_brushes_value.add_theme_color_override("font_color", warn_c)
	else:
		perf_brushes_value.add_theme_color_override("font_color", danger_c)


func _format_bytes(count: int) -> String:
	var value = float(count)
	if value >= 1024.0 * 1024.0:
		return "%.2f MB" % (value / (1024.0 * 1024.0))
	if value >= 1024.0:
		return "%.1f KB" % (value / 1024.0)
	return "%d B" % int(value)


func _update_disabled_hints() -> void:
	var has_root = level_root != null
	var need_root_hint = "Requires a LevelRoot — use Create Starter or Create Empty above"
	var quick_play_hint = (
		"Wait for the current bake to finish" if has_root and _bake_disabled else need_root_hint
	)
	_set_control_disabled_hint(
		primary_quick_play_btn, not has_root or _bake_disabled, quick_play_hint
	)
	_set_control_disabled_hint(quick_play_btn, not has_root or _bake_disabled, quick_play_hint)
	_set_control_disabled_hint(_toolbar_bake_btn, not has_root or _bake_disabled, need_root_hint)
	_set_control_disabled_hint(bake_btn, not has_root or _bake_disabled, need_root_hint)
	_set_control_disabled_hint(bake_dry_run_btn, not has_root or _bake_disabled, need_root_hint)
	_set_control_disabled_hint(validate_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(validate_fix_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(clear_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(save_hflevel_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(load_hflevel_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(import_map_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(export_map_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(compare_hflevel_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(export_plan_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(autosave_enabled, not has_root, need_root_hint)
	_set_control_disabled_hint(autosave_minutes, not has_root, need_root_hint)
	_set_control_disabled_hint(autosave_keep, not has_root, need_root_hint)
	_set_control_disabled_hint(autosave_path_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(floor_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(apply_cuts_btn, not has_root or _bake_disabled, need_root_hint)
	_set_control_disabled_hint(clear_cuts_btn, not has_root, need_root_hint)
	_set_control_disabled_hint(commit_cuts_btn, not has_root or _bake_disabled, need_root_hint)
	_set_control_disabled_hint(restore_cuts_btn, not has_root, need_root_hint)
	var has_face = _uv_active_face != null or _surface_active_face != null
	var selection_scope := _current_selection_scope()
	var mixed_selection := selection_scope == DockSelectionScope.MIXED
	var native_selection := selection_scope == DockSelectionScope.NATIVE
	var unsafe_managed_action := mixed_selection or native_selection
	var managed_counts := _get_managed_selection_counts(_selection_nodes)
	var managed_brushes := int(managed_counts["brushes"])
	if _uv_active_face == null and managed_brushes > 0:
		_sync_surface_paint_from_root()
	has_face = _uv_active_face != null or _surface_active_face != null or managed_brushes > 0
	var managed_entities := int(managed_counts["entities"])
	var managed_total := int(managed_counts["total"])
	var mixed_hint := MIXED_SELECTION_MESSAGE
	var unsafe_hint: String = (
		mixed_hint
		if mixed_selection
		else "Select HammerForge brushes/entities; ordinary Godot nodes are left unchanged."
	)
	var brush_scope_hint: String = (
		"Select only HammerForge brushes for this action." if managed_entities > 0 else unsafe_hint
	)
	var unsafe_brush_action := unsafe_managed_action or managed_entities > 0
	var unsafe_entity_action := unsafe_managed_action or managed_brushes > 0
	var face_hint: String = brush_scope_hint if unsafe_brush_action else "Requires a selected face"
	_set_control_disabled_hint(
		material_assign, not has_root or not has_face or unsafe_brush_action, face_hint
	)
	_set_control_disabled_hint(face_clear, not has_root or not has_face, face_hint)
	for face_control in [
		uv_reset,
		uv_reproject_btn,
		uv_projection_opt,
		uv_scale_x,
		uv_scale_y,
		uv_offset_x,
		uv_offset_y,
		uv_rotation_spin,
		uv_scale_up_btn,
		uv_scale_down_btn,
		uv_flip_u_btn,
		uv_flip_v_btn,
		uv_rotate_90_btn,
		uv_smoothing_spin,
		surface_paint_layer_add,
		surface_paint_layer_remove,
		surface_paint_texture,
		justify_fit_btn,
		justify_fit_u_btn,
		justify_fit_v_btn,
		justify_center_btn,
		justify_left_btn,
		justify_right_btn,
		justify_top_btn,
		justify_bottom_btn,
		uv_apply_look_btn,
		_disp_create_btn,
		_disp_destroy_btn,
		_disp_smooth_btn,
		_disp_noise_btn,
		_disp_elevation_spin,
		_disp_sew_group_spin,
		_bevel_inset_btn,
		_bevel_inset_dist_spin,
		_bevel_inset_height_spin,
	]:
		_set_control_disabled_hint(
			face_control, not has_root or not has_face or unsafe_brush_action, face_hint
		)
	var edge_hint: String = brush_scope_hint if unsafe_brush_action else need_root_hint
	for edge_control in [_bevel_edge_btn, _bevel_segments_spin, _bevel_radius_spin]:
		_set_control_disabled_hint(edge_control, not has_root or unsafe_brush_action, edge_hint)
	# Sewing all displacement boundaries is deliberately selection-independent.
	_set_control_disabled_hint(_disp_sew_btn, not has_root, need_root_hint)
	var baked_ready = has_root and level_root.baked_container != null
	_set_control_disabled_hint(export_glb_btn, not baked_ready, "Requires a successful bake")
	# Selection-dependent tools fail closed when ordinary Godot nodes are mixed
	# with HammerForge objects. This mirrors the handler guard, so stale button
	# callbacks cannot partially mutate the managed subset either.
	var has_selection := (
		selection_scope == DockSelectionScope.MANAGED
		and managed_brushes > 0
		and managed_entities == 0
	)
	var need_sel_hint: String = (
		brush_scope_hint if unsafe_brush_action else "Requires a selected brush"
	)
	for brush_control in [
		hollow_btn,
		clip_btn,
		move_floor_btn,
		move_ceiling_btn,
		snap_to_grid_btn,
		tie_entity_btn,
		untie_entity_btn,
		heightmap_convert_btn,
	]:
		_set_control_disabled_hint(brush_control, not has_root or not has_selection, need_sel_hint)
	_set_control_disabled_hint(
		bake_selected_btn, not has_root or not has_selection or _bake_disabled, need_sel_hint
	)
	_set_control_disabled_hint(
		quick_play_area_btn, not has_root or not has_selection or _bake_disabled, need_sel_hint
	)
	var has_managed_selection := selection_scope == DockSelectionScope.MANAGED and managed_total > 0
	var managed_hint: String = (
		unsafe_hint if unsafe_managed_action else "Requires selected HammerForge objects"
	)
	var entity_scope_hint: String = (
		"Select only HammerForge entities for this action." if managed_brushes > 0 else managed_hint
	)
	_set_control_disabled_hint(
		visgroup_add_sel_btn, not has_root or not has_managed_selection, managed_hint
	)
	_set_control_disabled_hint(
		visgroup_rem_sel_btn, not has_root or not has_managed_selection, managed_hint
	)
	_set_control_disabled_hint(
		group_sel_btn,
		not has_root or selection_scope != DockSelectionScope.MANAGED or managed_total < 2,
		managed_hint
	)
	_set_control_disabled_hint(ungroup_btn, not has_root or not has_managed_selection, managed_hint)
	_set_control_disabled_hint(
		cordon_from_sel_btn, not has_root or not has_selection, need_sel_hint
	)
	_set_control_disabled_hint(cordon_add_sel_btn, not has_root or not has_selection, need_sel_hint)
	_set_control_disabled_hint(
		io_add_btn,
		(
			not has_root
			or selection_scope != DockSelectionScope.MANAGED
			or managed_entities < 1
			or unsafe_entity_action
		),
		entity_scope_hint
	)
	var scatter_mixed := selection_scope == DockSelectionScope.MIXED
	var scatter_hint: String = mixed_hint if scatter_mixed else need_root_hint
	_set_control_disabled_hint(scatter_preview_btn, not has_root or scatter_mixed, scatter_hint)
	_set_control_disabled_hint(scatter_commit_btn, not has_root or scatter_mixed, scatter_hint)
	# Inline hint labels
	if _sel_tools_hint_label:
		_sel_tools_hint_label.visible = not has_selection
		if unsafe_brush_action:
			_sel_tools_hint_label.text = brush_scope_hint
		else:
			_sel_tools_hint_label.text = "Select a brush to use these tools"
	if _uv_hint_label:
		_uv_hint_label.visible = not has_face or unsafe_brush_action


func _set_control_disabled_hint(control: Control, disabled: bool, hint: String) -> void:
	if not control:
		return
	_set_control_disabled(control, disabled)
	var default_tip = control.get_meta("default_tooltip", "")
	if disabled:
		control.tooltip_text = HFTranslationType.t(hint)
	elif default_tip != "":
		control.tooltip_text = HFTranslationType.t(str(default_tip))


func _set_control_disabled(control: Control, disabled: bool) -> void:
	if control is SpinBox:
		control.editable = not disabled
		control.focus_mode = Control.FOCUS_NONE if disabled else Control.FOCUS_ALL
		control.mouse_filter = (
			Control.MOUSE_FILTER_IGNORE if disabled else Control.MOUSE_FILTER_STOP
		)
		return
	if control is Range and not (control is ProgressBar) and not (control is ScrollBar):
		control.set("read_only", disabled)
		control.focus_mode = Control.FOCUS_NONE if disabled else Control.FOCUS_ALL
		control.mouse_filter = (
			Control.MOUSE_FILTER_IGNORE if disabled else Control.MOUSE_FILTER_STOP
		)
		return
	if control is BaseButton:
		control.disabled = disabled
		return
	if _control_has_property(control, "disabled"):
		control.set("disabled", disabled)
	elif _control_has_property(control, "editable"):
		control.set("editable", not disabled)


func _control_has_property(control: Object, property_name: String) -> bool:
	if not control or property_name == "":
		return false
	var key = "%d_%s" % [control.get_instance_id(), property_name]
	if _prop_cache.has(key):
		return _prop_cache[key]
	for prop in control.get_property_list():
		if prop.get("name", "") == property_name:
			_prop_cache[key] = true
			return true
	_prop_cache[key] = false
	return false


func _populate_shape_palette() -> void:
	if not shape_select:
		return
	shape_select.clear()
	shape_id_to_key.clear()
	for shape_key in _BRUSH_SHAPE.keys():
		# CUSTOM is generated by polygon/path tools, not a drawable primitive.
		if shape_key == "CUSTOM":
			continue
		var shape_value = _BRUSH_SHAPE[shape_key]
		shape_id_to_key[shape_value] = shape_key
		var label = _shape_label(shape_key)
		var icon = _resolve_shape_icon(shape_key)
		if icon:
			shape_select.add_icon_item(icon, label, shape_value)
		else:
			shape_select.add_item(label, shape_value)
	_set_active_shape(active_shape)


func _populate_paint_tools() -> void:
	if not paint_tool_select:
		return
	paint_tool_select.clear()
	paint_tool_select.add_item("Paint", 0)
	paint_tool_select.add_item("Erase", 1)
	paint_tool_select.add_item("Rect", 2)
	paint_tool_select.add_item("Line", 3)
	paint_tool_select.add_item("Bucket", 4)
	paint_tool_select.add_item("Blend", 5)
	paint_tool_select.select(0)


func _populate_brush_shapes() -> void:
	if not brush_shape_select:
		return
	brush_shape_select.clear()
	brush_shape_select.add_item("Square", 1)
	brush_shape_select.add_item("Circle", 0)
	brush_shape_select.select(0)


func _populate_paint_targets() -> void:
	if not paint_target_select:
		return
	paint_target_select.clear()
	paint_target_select.add_item("Floor", 0)
	paint_target_select.add_item("Surface", 1)
	paint_target_select.select(0)


func _populate_blend_slots() -> void:
	if not blend_slot_select:
		return
	blend_slot_select.clear()
	blend_slot_select.add_item("Slot B", 1)
	blend_slot_select.add_item("Slot C", 2)
	blend_slot_select.add_item("Slot D", 3)
	blend_slot_select.select(0)


func _bind_terrain_slot_controls() -> void:
	terrain_slot_buttons = [
		terrain_slot_a_button, terrain_slot_b_button, terrain_slot_c_button, terrain_slot_d_button
	]
	terrain_slot_scales = [
		terrain_slot_a_scale, terrain_slot_b_scale, terrain_slot_c_scale, terrain_slot_d_scale
	]


func _refresh_paint_layers() -> void:
	if not paint_layer_select:
		return
	paint_layer_select.clear()
	if not level_root:
		paint_layer_select.add_item("Layer 0", 0)
		paint_layer_select.select(0)
		paint_layer_select.disabled = true
		if paint_layer_add:
			paint_layer_add.disabled = true
		if paint_layer_remove:
			paint_layer_remove.disabled = true
		_refresh_terrain_slots()
		return
	var names: Array = level_root.get_paint_layer_names()
	var active_index = int(level_root.get_active_paint_layer_index())
	paint_layer_select.disabled = false
	if paint_layer_add:
		paint_layer_add.disabled = false
	if paint_layer_remove:
		paint_layer_remove.disabled = names.size() <= 1
	for i in range(names.size()):
		var label = str(names[i])
		paint_layer_select.add_item(label, i)
	if names.size() > 0:
		paint_layer_select.select(clamp(active_index, 0, names.size() - 1))
	_refresh_paint_layer_values()


## What the Paint tab shows of the active layer: its terrain slots, its Height
## Scale and its Layer Y.
func _refresh_paint_layer_values() -> void:
	_refresh_terrain_slots()
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").refresh_layer_spins(self)


func _refresh_materials_list(names: Array) -> void:
	if not materials_list:
		return
	materials_list.clear()
	for i in range(names.size()):
		materials_list.add_item(str(names[i]), null, true)
	if names.is_empty():
		_selected_material_index = -1
	else:
		var target = clamp(_selected_material_index, 0, names.size() - 1)
		materials_list.select(target)
		_selected_material_index = target


func _set_uv_face(brush: Node3D, face: FaceData) -> void:
	if _uv_active_face == face and _uv_active_brush == brush:
		return
	_uv_active_brush = brush
	_uv_active_face = face
	_refresh_uv_face()


## After a command on the face selection: the face on show is looked up again,
## because an undo since it was picked may have rebuilt its brush, and is then
## shown as the command left it.
func _resync_uv_face() -> void:
	_sync_surface_paint_from_root()
	_refresh_uv_face()


## An undo or redo that puts a brush back from its record gives it new faces, so
## a face on show that its brush no longer holds is looked up again. The canvas
## went on drawing it, and a corner drag went on moving it, while the level had
## gone back (#1544).
func _refind_uv_face() -> void:
	if _uv_active_face == null:
		return
	if is_instance_valid(_uv_active_brush) and _uv_active_brush.faces.has(_uv_active_face):
		return
	var picked := _primary_face()
	_set_uv_face(picked["brush"], picked["face"])


## Show the face on show again, after a command changed it rather than its own
## boxes: the canvas refitted to it, its texture under it, and its boxes.
func _refresh_uv_face() -> void:
	_refresh_uv_canvas()
	if _uv_active_face:
		_sync_uv_params_to_face(_uv_active_face)
		if material_browser and _uv_active_face.material_idx >= 0:
			_selected_material_index = _uv_active_face.material_idx
			material_browser.set_selected_index(_uv_active_face.material_idx)


## The canvas holds the face's UV bounds from when it was handed the face, so
## after a change it is handed the face again.
func _refresh_uv_canvas() -> void:
	if not uv_editor:
		return
	var picked := _primary_face()
	uv_editor.whole_brush_mode = bool(picked.get("whole_brush", false))
	uv_editor.set_texture(_uv_face_texture(_uv_active_brush, _uv_active_face))
	uv_editor.set_face(_uv_active_face)


## The albedo texture `face` draws with, as the brush preview resolves its
## material, without the surface paint laid over it. Null when there is none, or
## when the material is a shader, which keeps the canvas blank.
var _uv_solid_tex_cache: Dictionary = {}


func _uv_solid_color_texture(col: Color) -> Texture2D:
	var key := col.to_html(true)
	if _uv_solid_tex_cache.has(key):
		return _uv_solid_tex_cache[key]
	var img := Image.create(16, 16, false, Image.FORMAT_RGBA8)
	img.fill(col)
	var tex := ImageTexture.create_from_image(img)
	_uv_solid_tex_cache[key] = tex
	return tex


func _uv_face_texture(brush: Node3D, face: FaceData) -> Texture2D:
	if not is_instance_valid(brush) or face == null:
		return null
	var manager: MaterialManager = level_root.material_manager if level_root else null
	var mat := face.resolved_material(
		manager, brush.material_override, brush.editor_material, false
	)
	if mat is BaseMaterial3D:
		var bm := mat as BaseMaterial3D
		if bm.albedo_texture != null:
			return bm.albedo_texture
		return _uv_solid_color_texture(bm.albedo_color)
	if mat is ShaderMaterial:
		var sm := mat as ShaderMaterial
		for p in ["albedo_texture", "texture_albedo", "main_tex", "base_texture", "albedo_tex"]:
			var v = sm.get_shader_parameter(p)
			if v is Texture2D:
				return v as Texture2D
		var col_v = sm.get_shader_parameter("albedo_color")
		if col_v is Color:
			return _uv_solid_color_texture(col_v as Color)
	return null


func _set_surface_face(brush: Node3D, face: FaceData) -> void:
	if _surface_active_face == face and _surface_active_brush == brush:
		return
	_surface_active_brush = brush
	_surface_active_face = face
	if _surface_active_face != null and paint_target_select and paint_target_select.selected != 1:
		paint_target_select.select(1)
	_refresh_surface_paint_layers()


func _refresh_surface_paint_layers() -> void:
	if not surface_paint_layer_select:
		return
	surface_paint_layer_select.clear()
	if _surface_active_face == null:
		surface_paint_layer_select.add_item("No Face", 0)
		surface_paint_layer_select.select(0)
		surface_paint_layer_select.disabled = true
		if surface_paint_layer_add:
			surface_paint_layer_add.disabled = true
		if surface_paint_layer_remove:
			surface_paint_layer_remove.disabled = true
		if surface_paint_texture:
			surface_paint_texture.disabled = true
		return
	var layer_count = _surface_active_face.paint_layers.size()
	var label_count = max(layer_count, 1)
	for i in range(label_count):
		var named := HFTranslationType.t("Layer {number}").format({"number": i})
		surface_paint_layer_select.add_item(named, i)
	surface_paint_layer_select.disabled = false
	if surface_paint_layer_add:
		surface_paint_layer_add.disabled = false
	if surface_paint_layer_remove:
		surface_paint_layer_remove.disabled = layer_count <= 1
	if surface_paint_texture:
		surface_paint_texture.disabled = false
	var target = clamp(surface_paint_layer_select.selected, 0, label_count - 1)
	surface_paint_layer_select.select(target)


func _on_paint_layer_selected(index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_paint_layer_selected(self, index)


func _on_paint_layer_add() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_paint_layer_add(self)


func _on_paint_layer_rename() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_paint_layer_rename(self)


func _on_paint_layer_remove() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_paint_layer_remove(self)


func _on_heightmap_import() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_heightmap_import(self)


func _on_heightmap_import_selected(path: String) -> void:
	if level_root:
		level_root.paint_system.prepare_heightmap_replacement()
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_heightmap_import_selected(self, path)


func _on_heightmap_generate() -> void:
	if level_root:
		level_root.paint_system.prepare_heightmap_replacement()
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_heightmap_generate(self)


func _on_heightmap_convert() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_heightmap_convert(self)


func _on_scatter_mesh_pick() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_scatter_mesh_pick(self)


func _build_scatter_settings() -> Variant:
	return _lazy_script("res://addons/hammerforge/dock_paint_handler.gd").build_scatter_settings(self)


func _get_active_paint_layer() -> Node:
	return _lazy_script("res://addons/hammerforge/dock_paint_handler.gd").get_active_paint_layer(self)


func _on_scatter_preview() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_scatter_preview(self)


func _on_scatter_commit() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_scatter_commit(self)


func _on_scatter_clear() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_scatter_clear(self)


func _scatter_clear_preview() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").scatter_clear_preview(self)


func _on_sculpt_tool_toggled(pressed: bool, tool_id: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_sculpt_tool_toggled(self, pressed, tool_id)


func _on_sculpt_strength_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_sculpt_strength_changed(self, value)


func _on_sculpt_radius_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_sculpt_radius_changed(self, value)


func _on_sculpt_falloff_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_sculpt_falloff_changed(self, value)


func _on_height_scale_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_height_scale_changed(self, value)


func _on_layer_y_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_layer_y_changed(self, value)


func _on_blend_strength_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_blend_strength_changed(self, value)


func _on_region_enable_toggled(enabled: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_region_enable_toggled(self, enabled)


func _on_region_size_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_region_size_changed(self, value)


func _on_region_radius_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_region_radius_changed(self, value)


func _on_region_memory_changed(value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_region_memory_changed(self, value)


func _on_region_grid_toggled(enabled: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_region_grid_toggled(self, enabled)


func _on_blend_slot_selected(index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_blend_slot_selected(self, index)


func _on_terrain_slot_pressed(slot: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_terrain_slot_pressed(self, slot)


func _on_terrain_slot_texture_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_terrain_slot_texture_selected(self, path)


func _on_terrain_slot_scale_changed(value: float, slot: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").on_terrain_slot_scale_changed(self, value, slot)


func _refresh_terrain_slots() -> void:
	_lazy_script("res://addons/hammerforge/dock_paint_handler.gd").refresh_terrain_slots(self)


func _on_material_selected(index: int) -> void:
	_selected_material_index = index


func _on_material_add() -> void:
	if material_palette_dialog:
		material_palette_dialog.popup_centered_ratio(0.6)


## Ask for a folder of textures, and add it (#1884).
func _on_material_add_texture_folder() -> void:
	if _texture_folder_dialog == null:
		_texture_folder_dialog = FileDialog.new()
		_texture_folder_dialog.access = FileDialog.ACCESS_RESOURCES
		_texture_folder_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
		_texture_folder_dialog.title = "Add Texture Folder"
		_texture_folder_dialog.dir_selected.connect(add_texture_folder)
		add_child(_texture_folder_dialog)
	_texture_folder_dialog.popup_centered_ratio(0.6)


## Add Texture Folder (#1884): every set of images in `folder` as a palette
## material, its normal, roughness, metallic and occlusion maps found by name,
## as one undo step, and a toast saying what came of it. A material written
## before is used again, so a second run adds only the new sets. What
## `HFTextureFolder.build()` returned.
func add_texture_folder(folder: String) -> Dictionary:
	if not level_root:
		return {}
	var built = _lazy_script("res://addons/hammerforge/hf_texture_folder.gd").build(folder)
	if Engine.is_editor_hint() and int(built["made"]) > 0:
		var file_system := EditorInterface.get_resource_filesystem()
		if file_system:
			file_system.scan()
	_commit_state_action_if_changed(
		"Add Texture Folder", "add_materials_to_palette", [built["materials"]]
	)
	_sync_materials_from_root()
	var trouble := str(built["error"]) != "" or not (built["unplaced"] as Array).is_empty()
	show_toast(_lazy_script("res://addons/hammerforge/hf_texture_folder.gd").report(built), 1 if trouble else 0)
	return built


func _on_material_palette_selected(path: String) -> void:
	if path == "":
		return
	if not level_root:
		return
	var resource = ResourceLoader.load(path)
	if resource and resource is Material:
		_commit_state_action("Add Material", "add_material_to_palette", [resource])
		_sync_materials_from_root()
	else:
		_log("Selected resource is not a material: %s" % path, true)


func _on_material_remove() -> void:
	if _selected_material_index < 0:
		return
	if not level_root:
		return
	if material_browser != null and int(material_browser.get("_view_mode")) == HFMaterialBrowser.ViewMode.IMPORTED:
		var mm = level_root.get("material_manager")
		if mm != null:
			var sel_mat: Material = mm.get_material(_selected_material_index)
			var sel_path := sel_mat.resource_path if sel_mat != null else ""
			if sel_path != "" and not sel_path.begins_with("res://addons/hammerforge/"):
				if material_browser.has_signal("material_delete_requested"):
					material_browser.material_delete_requested.emit(_selected_material_index)
					return
	_commit_state_action(
		"Remove Material", "remove_material_from_palette", [_selected_material_index]
	)
	_selected_material_index = -1
	_sync_materials_from_root()
	show_toast(HFTranslationType.t("Removed material from scene palette"), 0)


func _on_material_remove_unused() -> void:
	if not level_root:
		return
	var dead: int = level_root.unused_material_slots().size()
	if dead <= 0:
		show_toast("Every palette slot is in use", 0)
		return
	_commit_state_action("Remove Unused Materials", "remove_unused_materials")
	_selected_material_index = -1
	_sync_materials_from_root()
	var removed := HFTranslationType.tn(
		"Removed {count} unused material", "Removed {count} unused materials", dead
	)
	show_toast(removed.format({"count": dead}), 0)


func _on_material_clear() -> void:
	if not level_root:
		return
	var held: int = level_root.get_materials().size()
	if held <= 0:
		show_toast("The palette is already empty", 0)
		return
	_commit_state_action("Clear Palette", "clear_palette")
	_selected_material_index = -1
	_sync_materials_from_root()
	var cleared := HFTranslationType.tn(
		"Cleared {count} material; faces that used it are unset",
		"Cleared {count} materials; faces that used them are unset",
		held
	)
	show_toast(cleared.format({"count": held}), 0)


func _on_material_load_prototypes() -> void:
	if not level_root:
		return
	_commit_state_action("Load Prototypes", "add_prototype_materials")
	_sync_materials_from_root()
	show_toast("Prototype materials loaded", 0)


func _on_material_save_library() -> void:
	if not level_root:
		return
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(material_library_save_dialog)


func _on_material_load_library() -> void:
	if not level_root:
		return
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(material_library_load_dialog)


func _on_material_library_save_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_material_library_save_selected(self, path)


func _on_material_library_load_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_material_library_load_selected(self, path)


func _on_material_assign() -> void:
	if _selected_material_index < 0:
		return
	if not level_root:
		return
	var decision := resolve_material_assign_action(_selected_material_index)
	if decision.action == "":
		show_toast(decision.toast, 1)
		return
	_commit_state_action(decision.action, decision.method, decision.args)
	_note_material_used(_selected_material_index)
	show_toast(decision.toast, 0)
	# The face on show may have a new texture to lay under its outline.
	_refresh_uv_canvas()


## Pure decision helper for material assignment.  Returns a Dictionary with
## keys: action (String — empty on error), method (String), args (Array),
## toast (String).  Separated from side-effects so tests can exercise the
## face-vs-brush fallback without undo/redo infrastructure.
func resolve_material_assign_action(mat_index: int) -> Dictionary:
	var selection_scope := _current_selection_scope()
	if selection_scope == DockSelectionScope.MIXED:
		return {"action": "", "method": "", "args": [], "toast": MIXED_SELECTION_MESSAGE}
	if selection_scope == DockSelectionScope.NATIVE:
		return {
			"action": "",
			"method": "",
			"args": [],
			"toast": "Material assignment requires a HammerForge brush or selected face."
		}
	if selection_scope == DockSelectionScope.MANAGED:
		var managed_counts := _get_managed_selection_counts(_selection_nodes)
		if int(managed_counts["entities"]) > 0:
			return {
				"action": "",
				"method": "",
				"args": [],
				"toast": "Material assignment requires a brush-only selection."
			}
	var face_count := _count_selected_faces()
	if face_count > 0:
		var face_mat_name := _material_display_name(mat_index)
		return {
			"action": "Assign Face Material",
			"method": "assign_material_to_selected_faces",
			"args": [mat_index],
			"toast":
			"Applied %s to %d face%s" % [face_mat_name, face_count, "" if face_count == 1 else "s"],
		}
	var brush_ids := _get_selected_brush_ids()
	if brush_ids.is_empty():
		return {
			"action": "",
			"method": "",
			"args": [],
			"toast": "No brushes selected — select a brush first"
		}
	var mat_name := _material_display_name(mat_index)
	return {
		"action": "Assign Brush Material",
		"method": "assign_material_to_whole_brushes",
		"args": [mat_index, brush_ids],
		"toast":
		(
			"Applied %s to %d brush%s"
			% [mat_name, brush_ids.size(), "" if brush_ids.size() == 1 else "es"]
		),
	}


func _count_selected_faces() -> int:
	return level_root.picked_face_count() if level_root else 0


func _material_display_name(index: int) -> String:
	if not level_root or not level_root.material_manager:
		return MaterialManager.material_label(null)
	return MaterialManager.material_label(level_root.material_manager.get_material(index))


## Say the material in palette slot `index` was just applied. Through the level's
## `material_used`, which the agent bridge and the viewport's own routes emit as
## well, so the Recent row is filled in one place (#1422).
func _note_material_used(index: int) -> void:
	if not level_root or not level_root.material_manager:
		return
	var mat: Material = level_root.material_manager.get_material(index)
	if mat:
		level_root.material_used.emit(mat)


## A material was applied by any route: first in the browser's Recent row, which
## is kept with the favourites. One that is first already writes nothing.
func _on_root_material_used(mat: Material) -> void:
	if mat == null or not _user_prefs:
		return
	if _user_prefs.add_recent_material(mat.resource_path) and material_browser:
		material_browser.refresh_recent()


func _on_face_clear() -> void:
	if level_root:
		_commit_state_action("Clear Face Selection", "clear_face_selection")


# ---------------------------------------------------------------------------
# Material Browser handlers
# ---------------------------------------------------------------------------


## Bring the Paint tab forward with `index` selected in the browser's palette,
## from the viewport menu's Show Material in Browser (#1724).
func show_material_in_browser(index: int) -> void:
	highlight_tab("Paint")
	if material_browser:
		material_browser.show_palette()
	_on_browser_material_selected(index)


func _on_browser_material_selected(index: int) -> void:
	_selected_material_index = index
	if material_browser:
		material_browser.set_selected_index(index)
	if level_root:
		if index >= 0 and level_root.material_manager != null:
			var picked_mat: Material = level_root.material_manager.get_material(index)
			if picked_mat != null:
				level_root.active_material = picked_mat
				_sync_active_material_from_root()
		elif index < 0:
			level_root.active_material = null
			_sync_active_material_from_root()
	if level_root and index >= 0:
		var decision := resolve_material_assign_action(index)
		if decision.action != "":
			if level_root.material_manager != null:
				var _BlendHelper = _lazy_script("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
				var assign_mat = level_root.material_manager.get_material(index)
				if assign_mat is ShaderMaterial and _BlendHelper.is_ephemeral(assign_mat):
					_BlendHelper.ensure_persisted(assign_mat as ShaderMaterial)
					if material_browser and material_browser.has_method("refresh_blend_drawer"):
						material_browser.refresh_blend_drawer()
			_commit_state_action(decision.action, decision.method, decision.args)
			_note_material_used(index)
			_refresh_uv_canvas()
			show_toast(decision.toast, 0)


func _on_browser_material_double_clicked(index: int) -> void:
	_selected_material_index = index
	if material_browser:
		material_browser.set_selected_index(index)


## A Recent or Imported material this level's palette does not hold: added as
## the Add button adds one, as one undo step, WITHOUT synchronously rebuilding
## the browser grid (rebuilding mid-click or mid-drag destroys the active button).
func _ensure_material_palette_slot(path: String) -> int:
	if not level_root or path == "":
		return -1
	var existing: int = material_browser.palette_slot_of(path) if material_browser else -1
	if existing >= 0:
		return existing
	var resource = ResourceLoader.load(path)
	if resource and resource is Material:
		_commit_state_action("Add Material", "add_material_to_palette", [resource])
		var mm = level_root.get("material_manager")
		if mm != null and material_browser != null:
			material_browser.set("_material_manager", mm)
			if mm.has_method("find_material_index"):
				return int(mm.find_material_index(resource))
			for i in range(mm.materials.size()):
				var m: Material = mm.materials[i]
				if m == resource or (m != null and m.resource_path == path):
					return i
		return material_browser.palette_slot_of(path) if material_browser else -1
	_log("Selected resource is not a material: %s" % path, true)
	return -1


func _on_browser_material_add_requested(path: String) -> void:
	if not level_root or not material_browser:
		return
	_on_material_palette_selected(path)
	var slot: int = material_browser.palette_slot_of(path)
	if slot < 0:
		var refused := HFTranslationType.t("{file} could not be added to the palette")
		show_toast(refused.format({"file": path.get_file()}), 1)
		return
	_on_browser_material_selected(slot)
	var added := HFTranslationType.t("Added {material} to the palette")
	show_toast(added.format({"material": _material_display_name(slot)}), 0)


func _on_material_files_dropped(paths: PackedStringArray) -> void:
	if not level_root or paths.is_empty():
		return
	var last_slot := -1
	var added_count := 0
	for p in paths:
		if DirAccess.dir_exists_absolute(p):
			if level_root.has_method("import_texture_folder"):
				level_root.import_texture_folder(p)
				added_count += 1
			continue
		var low := p.to_lower()
		var mat: Material = null
		if low.ends_with(".tres") or low.ends_with(".material"):
			var res := ResourceLoader.load(p)
			if res is Material:
				mat = res as Material
		elif low.ends_with(".png") or low.ends_with(".jpg") or low.ends_with(".jpeg") or low.ends_with(".webp"):
			var tex := ResourceLoader.load(p)
			if tex is Texture2D:
				var sm := StandardMaterial3D.new()
				sm.albedo_texture = tex as Texture2D
				sm.resource_name = p.get_file().get_basename()
				mat = sm
		if mat != null:
			last_slot = level_root.add_material_to_palette(mat)
			if last_slot >= 0:
				added_count += 1
	if added_count > 0:
		_refresh_material_browser()
		if last_slot >= 0:
			_on_browser_material_selected(last_slot)
		show_toast(HFTranslationType.t("Added %d material(s)") % added_count, 0)


func _on_browser_context_menu(index: int, global_pos: Vector2) -> void:
	_material_context_index = index
	if not _material_context_popup:
		_material_context_popup = (
			material_browser.create_context_popup() if material_browser else PopupMenu.new()
		)
		add_child(_material_context_popup)
		_material_context_popup.id_pressed.connect(_on_material_context_action)
	# Refresh dynamic rename/delete entries for the clicked material.
	for dyn_id in [9, 10, 11, 99]:
		var dyn_pos := _material_context_popup.get_item_index(dyn_id)
		if dyn_pos >= 0:
			_material_context_popup.remove_item(dyn_pos)
	if level_root and level_root.get("material_manager") != null:
		var _CtxBlendHelper = _lazy_script("res://addons/hammerforge/systems/hf_blend_material_helper.gd")
		var mat = level_root.material_manager.get_material(index)
		var is_user_blend: bool = (
			mat is ShaderMaterial
			and _CtxBlendHelper.is_blend_material(mat)
			and not mat.resource_path.begins_with("res://addons/hammerforge/")
		)
		if mat is Material and (HFMaterialBrowser.is_writable_material(mat) or is_user_blend):
			_material_context_popup.add_separator("", 99)
			_material_context_popup.add_item(HFTranslationType.t("Rename..."), 10)
			if is_user_blend:
				_material_context_popup.add_item(HFTranslationType.t("Delete Blend Material..."), 9)
			else:
				_material_context_popup.add_item(HFTranslationType.t("Delete Material File..."), 11)
	if material_browser and material_browser.has_method("populate_tag_submenu"):
		var target_paths: Array = material_browser.get_context_target_paths(index)
		material_browser.populate_tag_submenu(_material_context_popup, target_paths)
	_material_context_popup.position = Vector2i(int(global_pos.x), int(global_pos.y))
	_material_context_popup.popup()


## How many faces of the open level use each palette slot (#1725).
func material_use_counts() -> Dictionary:
	if not level_root or not is_instance_valid(level_root):
		return {}
	return _lazy_script("res://addons/hammerforge/hf_material_use.gd").counts(level_root)


## Face Select on, with the visible, unlocked faces using `slot` picked. Returns
## how many.
func select_faces_using(slot: int) -> int:
	if not level_root:
		return 0
	var picked = _lazy_script("res://addons/hammerforge/hf_material_use.gd").faces_using(level_root, slot)
	var total := 0
	for key in picked:
		total += (picked[key] as Array).size()
	if total == 0:
		var no_face := HFTranslationType.t("No visible face uses {material}")
		show_toast(no_face.format({"material": _material_display_name(slot)}), 1)
		return 0
	if face_select_mode and not face_select_mode.button_pressed:
		face_select_mode.button_pressed = true
	level_root.face_selection = picked
	level_root.face_selection_changed.emit()
	var faces_using := HFTranslationType.tn(
		"Selected {count} face using {material}", "Selected {count} faces using {material}", total
	)
	show_toast(faces_using.format({"count": total, "material": _material_display_name(slot)}), 0)
	return total


## The visible, unlocked brushes with a face using `slot`, selected. Returns them.
func select_brushes_using(slot: int) -> Array:
	if not level_root:
		return []
	var picked = _lazy_script("res://addons/hammerforge/hf_material_use.gd").brushes_using(level_root, slot)
	if picked.is_empty():
		var no_brush := HFTranslationType.t("No visible brush uses {material}")
		show_toast(no_brush.format({"material": _material_display_name(slot)}), 1)
		return picked
	if face_select_mode and face_select_mode.button_pressed:
		face_select_mode.button_pressed = false
	if editor_interface:
		var selection = EditorInterface.get_selection()
		if selection:
			selection.clear()
			for brush in picked:
				selection.add_node(brush)
	var brushes_using := HFTranslationType.tn(
		"Selected {count} brush using {material}",
		"Selected {count} brushes using {material}",
		picked.size()
	)
	show_toast(
		brushes_using.format({"count": picked.size(), "material": _material_display_name(slot)}), 0
	)
	return picked


func _on_material_context_action(id: int) -> void:
	if not level_root:
		return
	var idx = _material_context_index
	if idx < 0:
		return
	var mat_name := _material_display_name(idx)
	match id:
		0:  # Apply to Selected Faces
			if not _guard_selection_action(
				"Apply Face Material", DockSelectionRequirement.BRUSHES_ONLY
			):
				return
			_selected_material_index = idx
			var face_count := _count_selected_faces()
			if face_count == 0:
				show_toast("No faces selected — select faces first", 1)
				return
			_commit_state_action("Assign Face Material", "assign_material_to_selected_faces", [idx])
			_note_material_used(idx)
			var applied := HFTranslationType.tn(
				"Applied {material} to {count} face",
				"Applied {material} to {count} faces",
				face_count
			)
			show_toast(applied.format({"material": mat_name, "count": face_count}), 0)
		1:  # Apply to Whole Brush — assign material to ALL faces on selected brushes
			if not _guard_selection_action(
				"Apply Brush Material", DockSelectionRequirement.BRUSHES_ONLY
			):
				return
			_selected_material_index = idx
			var brush_ids := _get_selected_brush_ids()
			if brush_ids.is_empty():
				show_toast("No brushes selected", 1)
				return
			_commit_state_action(
				"Assign Brush Material", "assign_material_to_whole_brushes", [idx, brush_ids]
			)
			_note_material_used(idx)
			_say_applied_to_brushes(mat_name, brush_ids.size())
		7:  # Select Faces Using This
			select_faces_using(idx)
		8:  # Select Brushes Using This
			select_brushes_using(idx)
		2:  # Toggle Favorite
			if material_browser:
				var mat = level_root.material_manager.get_material(idx)
				if mat:
					if material_browser.is_favorite(mat.resource_path):
						material_browser.remove_favorite(mat.resource_path)
						material_browser.rebuild()
					elif material_browser.add_favorite(mat.resource_path):
						material_browser.rebuild()
					else:
						# Every material made in the session shares one empty
						# path, so starring one would star the lot.
						show_toast("Save the material to disk before starring it", 1)
		3:  # Copy Name
			var mat = level_root.material_manager.get_material(idx)
			if mat:
				var label := MaterialManager.material_label(mat)
				DisplayServer.clipboard_set(label)
				show_toast("Copied: " + label, 0)
		4:  # Apply + Re-project (Box UV)
			if not _guard_selection_action(
				"Apply and Re-project Material", DockSelectionRequirement.BRUSHES_ONLY
			):
				return
			_selected_material_index = idx
			var face_count := _count_selected_faces()
			if face_count == 0:
				show_toast("No faces selected — select faces first", 1)
				return
			_commit_state_action(
				"Assign + Re-project",
				"assign_material_and_reproject",
				[idx, FaceData.UVProjection.BOX_UV]
			)
			_note_material_used(idx)
			var boxed := HFTranslationType.tn(
				"Applied {material} + Box UV to {count} face",
				"Applied {material} + Box UV to {count} faces",
				face_count
			)
			show_toast(boxed.format({"material": mat_name, "count": face_count}), 0)
		5:  # Set as Active Material, what Paint Mode puts on a clicked brush
			var active = level_root.material_manager.get_material(idx)
			if active:
				level_root.active_material = active
				_sync_active_material_from_root()
				show_toast(
					HFTranslationType.t("Active Material: {material}").format(
						{"material": mat_name}
					),
					0
				)
		6:  # Replace Material, finding this one
			open_replace_material(idx)
		9:  # Delete Blend Material
			var mat = level_root.material_manager.get_material(idx)
			if mat is ShaderMaterial and material_browser != null and material_browser.has_signal("blend_delete_requested"):
				material_browser.blend_delete_requested.emit(mat)
		10:  # Rename material inline
			if material_browser != null and material_browser.has_method("begin_inline_rename_for_palette"):
				material_browser.begin_inline_rename_for_palette(idx)
		11:  # Delete ordinary .tres material file safely
			if material_browser != null and material_browser.has_signal("material_delete_requested"):
				material_browser.material_delete_requested.emit(idx)


## Replace Material (#1726), from the palette, the Material Library and the
## browser's right-click menu: Find starts on slot `find_index`, or on the first
## material in use for -1.
func open_replace_material(find_index := -1) -> void:
	if not level_root:
		show_toast("Replace Material needs a level", 1)
		return
	if _replace_material_dialog == null:
		_replace_material_dialog = _lazy_script("res://addons/hammerforge/ui/hf_replace_material_dialog.gd").new()
		add_child(_replace_material_dialog)
		_replace_material_dialog.replace_requested.connect(_on_replace_material_requested)
	var picked := _picked_look.material_idx if _picked_look else -1
	_replace_material_dialog.open_for(
		level_root,
		_replace_material_scope(),
		find_index,
		picked,
		_material_display_name,
		_material_thumbnail
	)


## The selection as Replace Material's Selected scope takes it: the picked faces,
## and every face of the selected brushes.
func _replace_material_scope() -> Dictionary:
	var scope := {}
	var faces: Dictionary = (level_root.face_selection as Dictionary).duplicate(true)
	if not faces.is_empty():
		scope["faces"] = faces
	var brush_ids := _get_selected_brush_ids()
	if not brush_ids.is_empty():
		scope["brush_ids"] = brush_ids
	return scope


func _material_thumbnail(slot: int) -> Texture2D:
	if not level_root or not level_root.material_manager or not material_browser:
		return null
	var mat = level_root.material_manager.get_material(slot)
	return material_browser.thumbnail_of(mat) if mat else null


func _on_replace_material_requested(
	from_index: int, to_index: int, scope: Dictionary, reset_uv: bool
) -> void:
	if not level_root:
		return
	var found: Dictionary = level_root.faces_wearing_material(from_index, scope)
	# Every brush either scope reaches, read before the replace, for the step Adjust
	# Last makes again: one on the whole level after one on what is shown undoes
	# the hidden brushes it changed too (#1930).
	var wider := scope.duplicate(true)
	wider.erase("visible_only")
	var either: Dictionary = level_root.faces_wearing_material(from_index, wider)
	var faces := 0
	for key in found:
		faces += (found[key] as Array).size()
	var changed := _commit_state_action_if_changed(
		"Replace Material",
		"replace_material",
		[from_index, to_index, scope, reset_uv],
		found.keys()
	)
	if not changed:
		show_toast("Nothing to replace", 1)
		return
	_note_material_used(to_index)
	var replaced := HFTranslationType.tn(
		"Replaced {from} with {to} on {count} face",
		"Replaced {from} with {to} on {count} faces",
		faces
	)
	show_toast(
		(
			replaced
			. format(
				{
					"from": _material_display_name(from_index),
					"to": _material_display_name(to_index),
					"count": faces,
				}
			)
		),
		0
	)
	_refresh_uv_canvas()
	# What it swapped, as the bridge's replace_material takes it, so the Adjust
	# panel shows it and Repeat Run swaps it on the next selection (#1896).
	var settings := {
		"from": _material_param(from_index),
		"to": _material_param(to_index),
		"scope": "shown" if bool(scope.get("visible_only", false)) else "level",
		"reset_uv": reset_uv,
	}
	var again := func(s: Dictionary) -> Array:
		var kept := scope.duplicate(true)
		kept.erase("visible_only")
		if str(s.get("scope", "level")) in ["shown", "1"]:
			kept["visible_only"] = true
		return [from_index, to_index, kept, bool(s.get("reset_uv", false))]
	var recipe := {
		"action": "Replace Material",
		"method": "replace_material",
		"args": again,
		"scope_ids": either.keys(),
		"check": _replace_check.bind(again, found),
	}
	command_ran.emit("replace_material", settings, recipe)


## Whether Replace Material made again with `settings` finds a face, asked before
## Adjust Last undoes the step (#2036). After the undo, the faces the step changed,
## `replaced`, wear the old material again, so they count where the new scope
## reaches them, beside those that wore it all along. A scope that finds none
## undid the replace and left an empty step in its place.
static func _replace_check(
	settings: Dictionary, level: Node, again: Callable, replaced: Dictionary
) -> HFOpResult:
	var args: Array = again.call(settings)
	var from_index: int = args[0]
	var scope: Dictionary = args[2]
	for hits in level.faces_wearing_material(from_index, scope).values():
		if not (hits as Array).is_empty():
			return HFOpResult.success()
	var wearing_new: Dictionary = level.faces_wearing_material(int(args[1]), scope)
	for key in replaced:
		for index in replaced[key]:
			if (wearing_new.get(key, []) as Array).has(index):
				return HFOpResult.success()
	return HFOpResult.fail("Nothing to replace", "No face in that scope wears the material")


## A palette slot as the bridge names a material: by its name when no other slot
## has that name, or as `palette:N` (`HFMcpTools._resolve_material()`).
func _material_param(slot: int) -> String:
	var names: Array = level_root.get_material_names() if level_root else []
	var own := str(names[slot]).to_lower() if slot >= 0 and slot < names.size() else ""
	if own != "":
		var same := 0
		for other in names:
			if str(other).to_lower() == own:
				same += 1
		if same == 1:
			return str(names[slot])
	return "palette:%d" % slot


func _get_selected_brush_ids() -> Array:
	if not level_root or _current_selection_scope() != DockSelectionScope.MANAGED:
		return []
	if int(_get_managed_selection_counts(_selection_nodes)["entities"]) > 0:
		return []
	return Array(_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").selection_brush_ids(self))


func _on_browser_material_hovered(index: int) -> void:
	if not level_root:
		return
	var mat_idx: int = index
	if mat_idx < 0:
		return
	_apply_hover_preview(mat_idx)


func _on_browser_material_hover_ended() -> void:
	_revert_hover_preview()


func _apply_hover_preview(mat_idx: int) -> void:
	if not level_root or not level_root.brush_system:
		return
	var face_sel: Dictionary = level_root.face_selection
	if face_sel.is_empty():
		return
	_revert_hover_preview()
	var mat_mgr: MaterialManager = level_root.get_material_manager()
	var preview_mat: Material = mat_mgr.get_material(mat_idx) if mat_mgr else null
	if preview_mat == null:
		return
	for key in face_sel.keys():
		var brush: Node3D = level_root.brush_system.find_brush_by_id(str(key))
		if not brush or not is_instance_valid(brush):
			continue
		var indices: Array = face_sel.get(key, [])
		if indices.is_empty():
			continue
		# Build an overlay mesh from just the selected faces.
		var overlay_mesh := _build_face_overlay_mesh(brush, indices, preview_mat)
		if overlay_mesh == null:
			continue
		var overlay := MeshInstance3D.new()
		overlay.name = "_HoverPreview"
		overlay.mesh = overlay_mesh
		overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		brush.add_child(overlay)
		overlay.owner = null
		_hover_preview_faces.append({"brush": brush, "overlay": overlay})


func _build_face_overlay_mesh(brush: Node3D, face_indices: Array, mat: Material) -> ArrayMesh:
	const NORMAL_OFFSET := 0.001
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_material(mat)
	var vert_count := 0
	for face_idx in face_indices:
		var fi: int = int(face_idx)
		if fi < 0 or fi >= brush.faces.size():
			continue
		var face: FaceData = brush.faces[fi]
		if face == null:
			continue
		face.ensure_geometry()
		var tri: Dictionary = face.triangulate()
		var verts: PackedVector3Array = tri.get("verts", PackedVector3Array())
		var uvs: PackedVector2Array = tri.get("uvs", PackedVector2Array())
		var offset: Vector3 = face.normal.normalized() * NORMAL_OFFSET
		for i in range(verts.size()):
			st.set_normal(face.normal)
			if uvs.size() > i:
				st.set_uv(uvs[i])
			st.add_vertex(verts[i] + offset)
			vert_count += 1
	if vert_count == 0:
		return null
	var mesh := ArrayMesh.new()
	st.commit(mesh)
	return mesh


func _revert_hover_preview() -> void:
	for entry in _hover_preview_faces:
		var brush: Node3D = entry.get("brush")
		var overlay: MeshInstance3D = entry.get("overlay")
		if is_instance_valid(overlay):
			if is_instance_valid(brush):
				brush.remove_child(overlay)
			overlay.queue_free()
	_hover_preview_faces.clear()


func _on_uv_reset() -> void:
	if _uv_active_face == null or _uv_active_brush == null:
		return
	if not level_root:
		return
	if not _guard_selection_action("Reset UV", DockSelectionRequirement.BRUSHES_ONLY):
		return
	if _uv_active_brush.brush_id == "":
		level_root.get_brush_info_from_node(_uv_active_brush)
	var brush_id = _uv_active_brush.brush_id
	var face_idx = _uv_active_brush.faces.find(_uv_active_face)
	if brush_id == "" or face_idx < 0:
		return
	_commit_state_action("Reset UV", "reset_uv_on_face", [brush_id, face_idx])


func _on_uv_reproject() -> void:
	if _uv_active_face == null or _uv_active_brush == null:
		return
	if not level_root:
		return
	if not _guard_selection_action("Re-project UV", DockSelectionRequirement.BRUSHES_ONLY):
		return
	if _uv_active_brush.brush_id == "":
		level_root.get_brush_info_from_node(_uv_active_brush)
	var brush_id = _uv_active_brush.brush_id
	var face_idx = _uv_active_brush.faces.find(_uv_active_face)
	if brush_id == "" or face_idx < 0:
		return
	var proj: int = (
		uv_projection_opt.selected if uv_projection_opt else FaceData.UVProjection.BOX_UV
	)
	_commit_state_action("Re-project UV", "reproject_face_uvs", [brush_id, face_idx, proj])


var _uv_param_updating := false


func _on_uv_param_changed(value: float, param: String) -> void:
	if _uv_param_updating:
		return
	if not level_root or not _lazy_script("res://addons/hammerforge/hf_uv_multi.gd").FIELDS.has(param):
		return
	if not _guard_selection_action("Edit UV", DockSelectionRequirement.BRUSHES_ONLY):
		return
	# The box typed goes to every selected face, and only that box: each face
	# keeps its own values for the rest (#1728). It used to reach the face on
	# show alone, which still takes it with no face selected. Reading every box
	# rounded the others to their steps: a scale of 0.125 that /2 made went back
	# as 0.13 the moment the offset was touched.
	var records = _lazy_script("res://addons/hammerforge/hf_uv_multi.gd").picked(level_root)
	if records.is_empty():
		if _uv_active_face == null or _uv_active_brush == null:
			return
		if _uv_active_brush.brush_id == "":
			level_root.get_brush_info_from_node(_uv_active_brush)
		var face_idx: int = _uv_active_brush.faces.find(_uv_active_face)
		if _uv_active_brush.brush_id == "" or face_idx < 0:
			return
		records = [
			{
				"brush_id": str(_uv_active_brush.brush_id),
				"index": face_idx,
				"face": _uv_active_face,
			}
		]
	var changes = _lazy_script("res://addons/hammerforge/hf_uv_multi.gd").field_changes(records, param, value, _uv_scale_linked())
	var keys := PackedStringArray()
	for change in changes:
		keys.append("%s:%d" % [change[0], change[1]])
	# Through the undo system with collation, so a run of spinbox changes to the
	# same faces merges. The scope is the brushes the faces are on (#761).
	HFUndoHelper.commit(
		undo_redo,
		level_root,
		"Set UV Params",
		"set_uv_params_on_faces",
		[changes],
		false,
		Callable(self, "record_history"),
		"uv_param_%s_%s" % [param, ",".join(keys)],
		true,
		_lazy_script("res://addons/hammerforge/hf_uv_multi.gd").brush_ids_of(changes)
	)
	# A linked scale set the other box too, and the faces agree on the box now.
	if _uv_active_face:
		_sync_uv_params_to_face(_uv_active_face)
	_refresh_uv_canvas()


## The Smoothing box (#1429): every selected face into the group typed, as one
## undo step. 0 shades them flat; faces in one group above 0 shade round where
## they meet, in the bake and in a textured brush's preview.
func _on_uv_smoothing_changed(value: float) -> void:
	if _uv_param_updating or not level_root:
		return
	if not _guard_selection_action("Set Smoothing Group", DockSelectionRequirement.BRUSHES_ONLY):
		return
	if _count_selected_faces() == 0:
		show_toast("Select the faces to put in a smoothing group", 1)
		return
	var brush_ids: Array = []
	for key in level_root.face_selection.keys():
		brush_ids.append(str(key))
	_commit_state_action_if_changed(
		"Set Smoothing Group", "set_smoothing_group_on_selected_faces", [int(value)], brush_ids
	)


## The Hidden swatch (#1719): the selected faces made Hidden, as one undo step.
func _on_hidden_swatch_applied() -> void:
	make_selected_faces_hidden(true)


## Make the selected faces Hidden, or Normal again, as one undo step (#1719). A
## Hidden face wears stripes in the editor, and the bake leaves it out of the mesh
## and the lightmap while it still holds the brush.
func make_selected_faces_hidden(make_hidden: bool) -> bool:
	var action := "Make Faces Hidden" if make_hidden else "Make Faces Normal"
	if not level_root:
		return false
	if not _guard_selection_action(action, DockSelectionRequirement.BRUSHES_ONLY):
		return false
	var count := _count_selected_faces()
	if count == 0:
		var brush_ids: Array = []
		var seen := {}
		var total_faces := 0
		for n in _selection_nodes:
			if _is_draft_brush(n) and is_instance_valid(n):
				var b: Node3D = n
				var bid := str(b.brush_id)
				if bid == "" or seen.has(bid):
					continue
				seen[bid] = true
				brush_ids.append(bid)
				if b.faces.is_empty():
					b.get_faces()
				for f in b.faces:
					if f != null:
						total_faces += 1
		if brush_ids.is_empty():
			show_toast(
				(
					HFTranslationType.t("Select a brush or faces to make Hidden")
					if make_hidden
					else HFTranslationType.t("Select a brush or faces to make Normal")
				),
				1
			)
			return false
		var brush_action := "Make Brushes Hidden" if make_hidden else "Make Brushes Normal"
		if not _commit_state_action_if_changed(
			brush_action, "set_brushes_hidden", [brush_ids, make_hidden], brush_ids
		):
			show_toast(
				(
					HFTranslationType.t("Those faces are Hidden already")
					if make_hidden
					else HFTranslationType.t("Those faces are Normal already")
				),
				0
			)
			return false
		var made_brushes := (
			HFTranslationType.tn("{count} face made Hidden", "{count} faces made Hidden", total_faces)
			if make_hidden
			else HFTranslationType.tn("{count} face made Normal", "{count} faces made Normal", total_faces)
		)
		show_toast(made_brushes.format({"count": total_faces}), 0)
		return true
	var brush_ids: Array = []
	for key in level_root.face_selection.keys():
		brush_ids.append(str(key))
	if not _commit_state_action_if_changed(
		action, "set_selected_faces_hidden", [make_hidden], brush_ids
	):
		show_toast(
			(
				HFTranslationType.t("Those faces are Hidden already")
				if make_hidden
				else HFTranslationType.t("Those faces are Normal already")
			),
			0
		)
		return false
	var made := (
		HFTranslationType.tn("{count} face made Hidden", "{count} faces made Hidden", count)
		if make_hidden
		else HFTranslationType.tn("{count} face made Normal", "{count} faces made Normal", count)
	)
	show_toast(made.format({"count": count}), 0)
	return true


## Whether U and V are linked in the Scale row (#1418).
func _uv_scale_linked() -> bool:
	return uv_scale_link != null and uv_scale_link.button_pressed


func _on_uv_scale_link_toggled(pressed: bool) -> void:
	_save_user_pref("uv_scale_linked", pressed)


## UV Snap (#1445): the checkbox, the step presets and the typed step all land in
## the canvas and in the user prefs.
func _on_uv_snap_toggled(pressed: bool) -> void:
	if uv_editor:
		uv_editor.set_snap(pressed, uv_editor.snap_step)
	_save_user_pref("uv_snap_enabled", pressed)


func _on_uv_snap_preset_selected(index: int) -> void:
	if index < 0 or index >= UVEditor.SNAP_PRESETS.size() or not uv_snap_step_spin:
		return
	var p := float(UVEditor.SNAP_PRESETS[index])
	_sync_uv_snap_slider_bounds(p)
	# The typed box carries it on, so the canvas and the prefs hear it once.
	uv_snap_step_spin.value = p


func _on_uv_snap_step_changed(value: float) -> void:
	if uv_editor:
		uv_editor.set_snap(uv_editor.snap_enabled, value)
	_show_uv_snap_preset(value)
	_save_user_pref("uv_snap_step", value)


## Show the snap settings without writing them back.
func _apply_uv_snap(enabled: bool, step: float) -> void:
	if uv_editor:
		uv_editor.set_snap(enabled, step)
	if uv_snap_check:
		uv_snap_check.set_pressed_no_signal(enabled)
	_sync_uv_snap_slider_bounds(step)
	if uv_snap_step_spin:
		uv_snap_step_spin.set_value_no_signal(step)
	_show_uv_snap_preset(step)


func _sync_uv_snap_slider_bounds(step: float) -> void:
	if not uv_snap_step_spin:
		return
	var base := clampf(step, 0.03125, 1.0)
	var min_v := maxf(0.015625, base * 0.25)
	var max_v := minf(2.0, base * 4.0)
	uv_snap_step_spin.min_value = min_v
	uv_snap_step_spin.max_value = max_v
	uv_snap_step_spin.step = min_v
	HFUIFactory.set_spin_arrow_step(uv_snap_step_spin, min_v)


## The preset a typed step matches, or none.
func _show_uv_snap_preset(step: float) -> void:
	if not uv_snap_preset_opt:
		return
	var index := -1
	for i in UVEditor.SNAP_PRESETS.size():
		if is_equal_approx(float(UVEditor.SNAP_PRESETS[i]), step):
			index = i
	uv_snap_preset_opt.select(index)


func _sync_uv_params_to_face(face: FaceData) -> void:
	_uv_param_updating = true
	if uv_projection_opt:
		uv_projection_opt.selected = face.uv_projection
	if uv_scale_x:
		uv_scale_x.value = face.uv_scale.x
	if uv_scale_y:
		uv_scale_y.value = face.uv_scale.y
	if uv_offset_x:
		uv_offset_x.value = face.uv_offset.x
	if uv_offset_y:
		uv_offset_y.value = face.uv_offset.y
	if uv_rotation_spin:
		uv_rotation_spin.value = rad_to_deg(face.uv_rotation)
	if uv_smoothing_spin:
		uv_smoothing_spin.value = face.smoothing_group
	_uv_param_updating = false
	_show_mixed_uv_fields()


## A box the selected faces disagree on shows "mixed" rather than the face on
## show's number, which read as if they all matched (#1728). Typing in it sets
## all of them.
func _show_mixed_uv_fields() -> void:
	var records = _lazy_script("res://addons/hammerforge/hf_uv_multi.gd").picked(level_root) if level_root else []
	var boxes := [uv_scale_x, uv_scale_y, uv_offset_x, uv_offset_y, uv_rotation_spin]
	for i in boxes.size():
		var spin: Range = boxes[i] as Range
		if spin == null:
			continue
		var is_mixed = _lazy_script("res://addons/hammerforge/hf_uv_multi.gd").mixed(records, _lazy_script("res://addons/hammerforge/hf_uv_multi.gd").FIELDS[i])
		if spin is SpinBox:
			var line := (spin as SpinBox).get_line_edit()
			if is_mixed:
				line.text = ""
				line.placeholder_text = "mixed"
			elif line.placeholder_text != "":
				line.placeholder_text = ""
				_refresh_spin_text(spin)
		else:
			spin.set_meta("hf_mixed", is_mixed)
			if is_mixed:
				spin.set_meta("hf_orig_tooltip", spin.tooltip_text) if not spin.has_meta("hf_orig_tooltip") else null
				spin.tooltip_text = HFTranslationType.t("Mixed values")
			elif spin.has_meta("hf_orig_tooltip"):
				spin.tooltip_text = str(spin.get_meta("hf_orig_tooltip"))


## Write a box's number back into its text, after "mixed" cleared it. Setting the
## value it already has writes nothing, so it goes a step away and back.
static func _refresh_spin_text(spin: Range) -> void:
	var held := spin.value
	var away := held - spin.step if held + spin.step > spin.max_value else held + spin.step
	spin.set_value_no_signal(away)
	spin.set_value_no_signal(held)


## Which UV boxes show "mixed" now, by field.
func mixed_uv_fields() -> Array:
	var out: Array = []
	var boxes := [uv_scale_x, uv_scale_y, uv_offset_x, uv_offset_y, uv_rotation_spin]
	for i in boxes.size():
		var spin: Variant = boxes[i]
		if spin == null:
			continue
		if spin is SpinBox:
			if (spin as SpinBox).get_line_edit().placeholder_text == "mixed":
				out.append(_lazy_script("res://addons/hammerforge/hf_uv_multi.gd").FIELDS[i])
		elif bool((spin as Object).get_meta("hf_mixed", false)):
			out.append(_lazy_script("res://addons/hammerforge/hf_uv_multi.gd").FIELDS[i])
	return out


func _on_uv_changed(face: FaceData) -> void:
	if level_root and _uv_active_brush:
		if uv_editor and uv_editor.whole_brush_mode and face != null:
			for n in _selection_nodes:
				if _is_draft_brush(n) and is_instance_valid(n):
					for f in n.faces:
						if f != null and f != face:
							f.custom_uvs = PackedVector2Array()
							f.uv_offset = face.uv_offset
							f.uv_scale = face.uv_scale
							f.uv_rotation = face.uv_rotation
					level_root.rebuild_brush_preview(n)
		else:
			level_root.rebuild_brush_preview(_uv_active_brush)
		if face:
			_sync_uv_params_to_face(face)
		if level_root.has_method("mark_dirty"):
			level_root.mark_dirty(_uv_active_brush)


## The level as a corner drag on the UV canvas found it at the press, from
## `HFUndoHelper.capture_scope_or_state()`. Empty while no drag is under way.
var _uv_drag_before: Dictionary = {}


## A corner drag, press to release, is one undo step (#1544). The canvas moves the
## corner as the cursor goes, so the brush is recorded here at the press and the
## step is committed at the release, as work already done.
func _on_uv_drag_started(face: FaceData) -> void:
	_uv_drag_before = {}
	var brush_id := _uv_face_brush_id(face)
	if brush_id == "":
		# No brush of this level holds the face, so no step could take the drag
		# back. It is called off and the face on show looked up again.
		uv_editor.cancel_drag()
		_refind_uv_face()
		show_toast("The face on show had changed; drag the corner again", 1)
		return
	if _live_sync_enabled and level_root:
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, false)
	if is_instance_valid(_uv_active_brush):
		_uv_active_brush.visible = true
	_uv_drag_before = HFUndoHelper.capture_scope_or_state(level_root, [brush_id])


## Let go: one step when the corner moved, none when it did not.
func _on_uv_drag_finished(_face: FaceData) -> void:
	var before := _uv_drag_before
	_uv_drag_before = {}
	if not before.is_empty() and level_root:
		HFUndoHelper.commit_completed_if_changed(
			undo_redo,
			level_root,
			"Move UV Corner",
			before["state"],
			Callable(self, "record_history"),
			before["scope_ids"]
		)
	if level_root and _live_sync_enabled:
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, true)
		_live_sync_debounce = 0.02
		call_deferred("_run_live_sync_bake")


## The canvas put the face back as the press found it, so there is nothing to
## record.
func _on_uv_drag_canceled(_face: FaceData) -> void:
	_uv_drag_before = {}
	if level_root and _live_sync_enabled:
		_lazy_script("res://addons/hammerforge/hf_live_bake_sync.gd").sync_display(level_root, true)


## The id of the brush holding `face`, the face on show, or "" when it is not on
## show or no brush of this level holds it.
func _uv_face_brush_id(face: FaceData) -> String:
	if not level_root or face == null or face != _uv_active_face:
		return ""
	if not is_instance_valid(_uv_active_brush) or not _uv_active_brush.faces.has(face):
		return ""
	if _uv_active_brush.brush_id == "":
		level_root.get_brush_info_from_node(_uv_active_brush)
	return str(_uv_active_brush.brush_id)


func _on_surface_paint_layer_selected(_index: int) -> void:
	pass


func _on_surface_paint_layer_add() -> void:
	if _surface_active_face == null or _surface_active_brush == null:
		return
	if not level_root:
		return
	if not _guard_selection_action(
		"Add Surface Paint Layer", DockSelectionRequirement.BRUSHES_ONLY
	):
		return
	if _surface_active_brush.brush_id == "":
		level_root.get_brush_info_from_node(_surface_active_brush)
	var brush_id = _surface_active_brush.brush_id
	var face_idx = _surface_active_brush.faces.find(_surface_active_face)
	if brush_id == "" or face_idx < 0:
		return
	if _surface_active_face.paint_layers.size() >= level_root.MAX_SURFACE_PAINT_LAYERS:
		# Checked before the undo action opens, so Add does not report success
		# over a layer the face cannot blend.
		_set_status(
			HFTranslationType.message(
				"A face blends at most {count} surface paint layers",
				{"count": level_root.MAX_SURFACE_PAINT_LAYERS}
			),
			true
		)
		return
	_commit_state_action("Add Surface Paint Layer", "add_surface_paint_layer", [brush_id, face_idx])
	_refresh_surface_paint_layers()


func _on_surface_paint_layer_remove() -> void:
	if _surface_active_face == null or _surface_active_brush == null:
		return
	var idx = surface_paint_layer_select.selected if surface_paint_layer_select else 0
	if idx < 0 or idx >= _surface_active_face.paint_layers.size():
		return
	if not level_root:
		return
	if not _guard_selection_action(
		"Remove Surface Paint Layer", DockSelectionRequirement.BRUSHES_ONLY
	):
		return
	if _surface_active_brush.brush_id == "":
		level_root.get_brush_info_from_node(_surface_active_brush)
	var brush_id = _surface_active_brush.brush_id
	var face_idx = _surface_active_brush.faces.find(_surface_active_face)
	if brush_id == "" or face_idx < 0:
		return
	_commit_state_action(
		"Remove Surface Paint Layer", "remove_surface_paint_layer", [brush_id, face_idx, idx]
	)
	_refresh_surface_paint_layers()


func _on_surface_paint_texture() -> void:
	if not level_root or _surface_active_face == null or not surface_paint_texture_dialog:
		return
	if not _guard_selection_action(
		"Set Surface Paint Texture", DockSelectionRequirement.BRUSHES_ONLY
	):
		return
	_pending_surface_texture_layer = (
		surface_paint_layer_select.selected if surface_paint_layer_select else 0
	)
	surface_paint_texture_dialog.popup_centered_ratio(0.6)


func _on_surface_paint_texture_selected(path: String) -> void:
	if path == "":
		return
	if _surface_active_face == null or _surface_active_brush == null:
		return
	var resource = ResourceLoader.load(path)
	if not resource or not (resource is Texture2D):
		_log("Selected resource is not a texture: %s" % path, true)
		return
	var idx = _pending_surface_texture_layer
	if idx < 0 or idx >= _surface_active_face.paint_layers.size():
		return
	if not level_root:
		return
	if not _guard_selection_action(
		"Set Surface Paint Texture", DockSelectionRequirement.BRUSHES_ONLY
	):
		return
	if _surface_active_brush.brush_id == "":
		level_root.get_brush_info_from_node(_surface_active_brush)
	var brush_id = _surface_active_brush.brush_id
	var face_idx = _surface_active_brush.faces.find(_surface_active_face)
	if brush_id == "" or face_idx < 0:
		return
	_commit_state_action(
		"Set Surface Paint Texture",
		"set_surface_paint_layer_texture",
		[brush_id, Vector2i(face_idx, idx), resource]
	)


func _shape_label(shape_key: String) -> String:
	var parts = shape_key.to_lower().split("_")
	var label := ""
	for part in parts:
		label += "%s " % part.capitalize()
	return label.strip_edges()


func _on_shape_selected(index: int) -> void:
	if not shape_select:
		return
	var shape_value = shape_select.get_item_id(index)
	_set_active_shape(shape_value)


func _set_active_shape(shape_value: int) -> void:
	if sides_spin:
		var leaving := _sides_kind(active_shape)
		if leaving != "":
			_kept_sides[leaving] = int(sides_spin.value)
		var entering := _sides_kind(shape_value)
		if entering != "":
			_show_sides(entering, _kept_sides[entering])
	active_shape = shape_value
	if shape_select:
		var target_index = -1
		for index in range(shape_select.get_item_count()):
			if shape_select.get_item_id(index) == shape_value:
				target_index = index
				break
		if target_index >= 0 and shape_select.selected != target_index:
			shape_select.select(target_index)
	_update_sides_visibility()
	_lazy_script("res://addons/hammerforge/dock_tool_memory.gd").remember(self, _lazy_script("res://addons/hammerforge/dock_tool_memory.gd").SHAPE)


func _shape_requires_sides(shape_value: int) -> bool:
	return _sides_kind(shape_value) != ""


## Which Sides value a shape takes, or "" for none. Tri/Pent are intentionally
## fixed prism variants.
func _sides_kind(shape_value: int) -> String:
	if shape_value == _BRUSH_SHAPE["PYRAMID"]:
		return "pyramid"
	if shape_value in _ROUND_SHAPES:
		return "round"
	return ""


## Shows `count` in the Sides row for a shape of `kind`, as the count it is built
## from. A round shape below `DraftBrush.MIN_ROUND_SIDES` is built at 16, so the
## row cannot go under 5 for one, and shows 16 for less (#1097).
func _show_sides(kind: String, count: int) -> void:
	var is_round := kind == "round"
	sides_spin.min_value = _MIN_ROUND_SIDES if is_round else 3
	sides_spin.set_value_no_signal(_round_sides(count) if is_round else count)


func _update_sides_visibility() -> void:
	if sides_row:
		sides_row.visible = _shape_requires_sides(active_shape)


func _update_perf_label() -> void:
	if not perf_label:
		return
	if not level_root:
		perf_label.text = "Live Brushes: 0"
		perf_label.remove_theme_color_override("font_color")
		return
	var count = int(level_root.get_live_brush_count())
	perf_label.text = HFTranslationType.t("Live Brushes: {count}").format({"count": count})
	var ok_color = HFThemeUtils.success_color(editor_base_control)
	var warn_color = HFThemeUtils.warning_color(editor_base_control)
	var danger_color = HFThemeUtils.error_color(editor_base_control)
	if count <= 50:
		perf_label.add_theme_color_override("font_color", ok_color)
	elif count <= 100:
		perf_label.add_theme_color_override("font_color", warn_color)
	else:
		perf_label.add_theme_color_override("font_color", danger_color)


func _on_active_material_pressed() -> void:
	if not material_dialog:
		return
	# The level keeps the pick, so with no level there is nowhere to keep it.
	if not level_root:
		_set_status("No LevelRoot to keep an Active Material", true)
		return
	material_dialog.popup_centered_ratio(0.6)


func _on_material_file_selected(path: String) -> void:
	if path == "":
		return
	# The scene can change while the file dialog is open.
	if not level_root:
		_set_status("No LevelRoot to keep an Active Material", true)
		return
	var resource = ResourceLoader.load(path)
	if resource and resource is Material:
		_commit_root_property("active_material", resource, "Set Active Material")
	else:
		_log("Selected resource is not a material: %s" % path, true)


## New brushes go back to the translucent default. Brushes already made keep
## the material they were made with.
func _on_clear_active_material_pressed() -> void:
	_commit_root_property("active_material", null, "Clear Active Material")


## Show the level's Active Material on its button, and offer Clear only while
## there is one. Run when the dock takes up a level, so a scene switch shows
## that level's, and whenever the level says it changed.
func _sync_active_material_from_root() -> void:
	var mat := get_active_material()
	if active_material_button:
		if mat:
			var display_name := MaterialManager.material_label(mat)
			active_material_button.text = HFTranslationType.t("Active Material: {material}").format(
				{"material": display_name}
			)
		else:
			active_material_button.text = "Active Material"
	if clear_active_material_button:
		clear_active_material_button.disabled = mat == null


func _setup_storage_dialogs() -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").setup_storage_dialogs(self)


func _on_save_hflevel() -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(hflevel_save_dialog)


func _on_load_hflevel() -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(hflevel_load_dialog)


## Ask for a `.hflevel` to compare the open level with (#1701). Only looks: the
## plugin draws and lists what changed and the open level stays as it is.
func open_compare_dialog() -> void:
	if _compare_dialog == null:
		_compare_dialog = FileDialog.new()
		_compare_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_compare_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		_compare_dialog.filters = PackedStringArray(["*.hflevel ; HammerForge level"])
		_compare_dialog.title = "Compare With"
		_compare_dialog.file_selected.connect(func(path: String): compare_requested.emit(path))
		add_child(_compare_dialog)
	_compare_dialog.popup_centered_ratio(0.6)


func _on_import_map() -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(map_import_dialog)


## Ask where to write the entity table, then write it (#1709).
func open_entity_export(scope: String = "") -> void:
	if _entity_export_dialog == null:
		_entity_export_dialog = FileDialog.new()
		_entity_export_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_entity_export_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		_entity_export_dialog.filters = PackedStringArray(["*.csv ; Comma separated values"])
		_entity_export_dialog.title = "Export Entities"
		add_child(_entity_export_dialog)
	for connection in _entity_export_dialog.file_selected.get_connections():
		_entity_export_dialog.file_selected.disconnect(connection["callable"])
	_entity_export_dialog.file_selected.connect(export_entities_to.bind(scope))
	_entity_export_dialog.popup_centered_ratio(0.6)


## Write every entity in `scope` to `path` as a CSV, and say how it went.
func export_entities_to(path: String, scope: String = "") -> int:
	if not level_root:
		return ERR_UNCONFIGURED
	var count = _lazy_script("res://addons/hammerforge/hf_entity_census.gd").entities(level_root, scope).size()
	var err = _lazy_script("res://addons/hammerforge/hf_entity_census.gd").write_csv(level_root, path, scope)
	if err == OK:
		var exported := HFTranslationType.tn(
			"Exported {count} entity to {file}", "Exported {count} entities to {file}", count
		)
		show_toast(exported.format({"count": count, "file": path.get_file()}), 0)
	else:
		var unwritten := HFTranslationType.t("Could not write {file}: {error}")
		show_toast(unwritten.format({"file": path.get_file(), "error": error_string(err)}), 2)
	return err


func _on_export_map() -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(map_export_dialog)


## Ask where to write the plan, then write it as an .svg and a .png (#1705).
func _on_export_plan() -> void:
	if _plan_export_dialog == null:
		_plan_export_dialog = FileDialog.new()
		_plan_export_dialog.access = FileDialog.ACCESS_FILESYSTEM
		_plan_export_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		_plan_export_dialog.filters = PackedStringArray(["*.svg ; Plan, with a .png beside it"])
		_plan_export_dialog.title = "Export Plan"
		_plan_export_dialog.file_selected.connect(export_plan_to)
		add_child(_plan_export_dialog)
	_plan_export_dialog.popup_centered_ratio(0.6)


## Write the level's plan to `path` as SVG and beside it as PNG, and say so.
func export_plan_to(path: String) -> int:
	if not level_root:
		return ERR_UNCONFIGURED
	var err = _lazy_script("res://addons/hammerforge/hf_level_plan.gd").write_files(level_root, path.get_basename())
	if err == OK:
		var base := path.get_basename().get_file()
		show_toast(
			HFTranslationType.t("Plan written: {base}.svg and {base}.png").format({"base": base}), 0
		)
	else:
		var no_plan := HFTranslationType.t("Could not write the plan: {error}")
		show_toast(no_plan.format({"error": error_string(err)}), 2)
	return err


func _on_export_glb() -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(glb_export_dialog)


func _on_set_autosave_path() -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(autosave_path_dialog)


func _on_hflevel_save_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_hflevel_save_selected(self, path)


func _on_hflevel_load_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_hflevel_load_selected(self, path)


func _on_map_import_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_map_import_selected(self, path)


func _on_map_export_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_map_export_selected(self, path)


func _on_glb_export_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_glb_export_selected(self, path)


func _on_autosave_path_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_autosave_path_selected(self, path)


func _on_export_settings() -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(settings_export_dialog)


func _on_import_settings() -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").show_dialog(settings_import_dialog)


func _on_settings_export_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_settings_export_selected(self, path)


func _on_settings_import_selected(path: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_file_handler.gd").on_settings_import_selected(self, path)


func _collect_editor_settings() -> Dictionary:
	var snap_values: Array = []
	for button in snap_buttons:
		if button and button.has_meta("snap_value"):
			snap_values.append(int(button.get_meta("snap_value")))
	var brush_size = {"x": size_x.value, "y": size_y.value, "z": size_z.value}
	var bake_settings: Dictionary = {}
	if level_root:
		for setting_name in _lazy_script("res://addons/hammerforge/systems/hf_bake_system.gd").profile_setting_names():
			bake_settings[setting_name] = level_root.get(setting_name)
		if _root_has_property("bake_visible_only"):
			bake_settings["bake_visible_only"] = level_root.get("bake_visible_only")
	return {
		"version": 1,
		"saved_at": Time.get_datetime_string_from_system(),
		"grid_snap": float(grid_snap.value),
		"snap_presets": snap_values,
		"brush_size": brush_size,
		"bake": bake_settings
	}


## A number out of a settings file, or the setting that is already in force.
##
## `float("sixteen")` is 0.0 in GDScript and `int({})` raises at the cast, so a
## hand-edited file, or one from a writer that quotes its numbers, used to turn a
## setting off in silence or abort the import part way through. A value that is
## not a number is reported once, naming the key, and the current setting is kept.
func _setting_number(source: Dictionary, key: String, fallback: float) -> float:
	if not source.has(key):
		return fallback
	var value: Variant = source[key]
	if (value is float or value is int) and is_finite(float(value)):
		return float(value)
	_reject_setting(key, value)
	return fallback


func _setting_int(source: Dictionary, key: String, fallback: int) -> int:
	return int(round(_setting_number(source, key, float(fallback))))


## A flag out of a settings file. A writer that stores 0 and 1 is not a writer
## getting it wrong, so a number counts; anything else does not.
func _setting_bool(source: Dictionary, key: String, fallback: bool) -> bool:
	if not source.has(key):
		return fallback
	var value: Variant = source[key]
	if value is bool:
		return value
	if value is float or value is int:
		return float(value) != 0.0
	_reject_setting(key, value)
	return fallback


func _reject_setting(key: String, value: Variant) -> void:
	var message := HFTranslationType.message(
		"Settings: '{key}' is a {type}, not a value this setting takes. The current one is kept.",
		{"key": key, "type": type_string(typeof(value))}
	)
	HFLog.warn(message)
	_set_status_warning(message)


func _apply_editor_settings(data: Dictionary) -> void:
	if data.has("grid_snap"):
		_apply_grid_snap(_setting_number(data, "grid_snap", grid_snap.value))
	if data.has("snap_presets") and data["snap_presets"] is Array:
		_apply_snap_presets(data["snap_presets"])
	if data.has("brush_size") and data["brush_size"] is Dictionary:
		var brush_size = data["brush_size"]
		size_x.value = _setting_number(brush_size, "x", size_x.value)
		size_y.value = _setting_number(brush_size, "y", size_y.value)
		size_z.value = _setting_number(brush_size, "z", size_z.value)
		if level_root:
			level_root.drag_size_default = Vector3(size_x.value, size_y.value, size_z.value)
			if _root_has_property("brush_size_default"):
				level_root.set(
					"brush_size_default", Vector3(size_x.value, size_y.value, size_z.value)
				)
	if data.has("bake") and data["bake"] is Dictionary:
		var bake: Dictionary = data["bake"].duplicate()
		var bake_options: Dictionary = {}
		for setting_name in _lazy_script("res://addons/hammerforge/systems/hf_bake_system.gd").profile_setting_names():
			if bake.has(setting_name):
				bake_options[setting_name] = bake[setting_name]
		var visible_only_applied := false
		if level_root and bake.has("bake_visible_only"):
			level_root.set(
				"bake_visible_only",
				_setting_bool(bake, "bake_visible_only", level_root.bake_visible_only)
			)
			visible_only_applied = true
		if level_root and not bake_options.is_empty():
			level_root.apply_bake_options(bake_options)
		elif level_root and visible_only_applied:
			level_root.settings_applied.emit()
		var legacy_names := {
			"bake_merge_meshes": "merge_meshes",
			"bake_generate_lods": "generate_lods",
			"bake_unwrap_uv0": "unwrap_uv0",
			"bake_lightmap_uv2": "lightmap_uv2",
			"bake_lightmap_texel_size": "lightmap_texel_size",
			"bake_use_face_materials": "use_face_materials",
			"bake_navmesh": "navmesh",
			"bake_navmesh_cell_size": "navmesh_cell_size",
			"bake_navmesh_cell_height": "navmesh_cell_height",
			"bake_navmesh_agent_height": "navmesh_agent_height",
			"bake_navmesh_agent_radius": "navmesh_agent_radius",
			"bake_collision_layer_index": "collision_mask",
			"bake_chunk_size": "chunk_size",
			"bake_use_atlas": "use_atlas",
			"bake_auto_connectors": "auto_connectors",
			"bake_generate_occluders": "generate_occluders",
			"bake_occluder_min_area": "occluder_min_area",
			"bake_connector_mode": "connector_mode",
			"bake_connector_stair_height": "connector_stair_height",
			"bake_connector_width": "connector_width",
			"bake_connector_stair_threshold": "connector_stair_threshold",
			"bake_visible_only": "visible_only",
		}
		for current_name in legacy_names:
			if bake.has(current_name):
				bake.erase(legacy_names[current_name])
		if bake_merge_meshes:
			bake_merge_meshes.button_pressed = _setting_bool(
				bake, "merge_meshes", bake_merge_meshes.button_pressed
			)
		if bake_generate_lods:
			bake_generate_lods.button_pressed = _setting_bool(
				bake, "generate_lods", bake_generate_lods.button_pressed
			)
		if bake_unwrap_uv0:
			bake_unwrap_uv0.button_pressed = _setting_bool(
				bake, "unwrap_uv0", bake_unwrap_uv0.button_pressed
			)
		if bake_lightmap_uv2:
			bake_lightmap_uv2.button_pressed = _setting_bool(
				bake, "lightmap_uv2", bake_lightmap_uv2.button_pressed
			)
		if bake_lightmap_texel:
			bake_lightmap_texel.value = _setting_number(
				bake, "lightmap_texel_size", bake_lightmap_texel.value
			)
		if bake_use_face_materials:
			bake_use_face_materials.button_pressed = _setting_bool(
				bake, "use_face_materials", bake_use_face_materials.button_pressed
			)
		if bake_navmesh:
			bake_navmesh.button_pressed = _setting_bool(
				bake, "navmesh", bake_navmesh.button_pressed
			)
		if bake_navmesh_cell_size:
			bake_navmesh_cell_size.value = _setting_number(
				bake, "navmesh_cell_size", bake_navmesh_cell_size.value
			)
		if bake_navmesh_cell_height:
			bake_navmesh_cell_height.value = _setting_number(
				bake, "navmesh_cell_height", bake_navmesh_cell_height.value
			)
		if bake_navmesh_agent_height:
			bake_navmesh_agent_height.value = _setting_number(
				bake, "navmesh_agent_height", bake_navmesh_agent_height.value
			)
		if bake_navmesh_agent_radius:
			bake_navmesh_agent_radius.value = _setting_number(
				bake, "navmesh_agent_radius", bake_navmesh_agent_radius.value
			)
		if collision_layer_opt and bake.has("collision_mask"):
			_select_option_by_id(collision_layer_opt, _setting_int(bake, "collision_mask", 1))
		if bake.has("chunk_size"):
			# Read once and let the spin clamp it, then give the level what the
			# control ended up holding. Read twice with different fallbacks, a
			# value the file could not supply left the two saying different
			# things about the chunking, which is the fault this pair had.
			var chunk_size := _setting_number(
				bake, "chunk_size", bake_chunk_size_spin.value if bake_chunk_size_spin else 0.0
			)
			if bake_chunk_size_spin:
				bake_chunk_size_spin.value = chunk_size
				chunk_size = bake_chunk_size_spin.value
			if level_root and _root_has_property("bake_chunk_size"):
				level_root.set("bake_chunk_size", chunk_size)
		if bake_visible_only_check and bake.has("visible_only"):
			bake_visible_only_check.button_pressed = _setting_bool(bake, "visible_only", false)
		if bake_use_atlas_check and bake.has("use_atlas"):
			bake_use_atlas_check.button_pressed = _setting_bool(bake, "use_atlas", false)
		if bake_auto_connectors_check and bake.has("auto_connectors"):
			bake_auto_connectors_check.button_pressed = _setting_bool(
				bake, "auto_connectors", false
			)
		if bake_generate_occluders_check and bake.has("generate_occluders"):
			bake_generate_occluders_check.button_pressed = _setting_bool(
				bake, "generate_occluders", false
			)
		if bake_occluder_min_area_spin and bake.has("occluder_min_area"):
			bake_occluder_min_area_spin.value = _setting_number(bake, "occluder_min_area", 4.0)
		if bake_connector_mode_opt and bake.has("connector_mode"):
			_select_option_notifying(
				bake_connector_mode_opt, _setting_int(bake, "connector_mode", 0)
			)
		if bake_connector_stair_height_spin and bake.has("connector_stair_height"):
			bake_connector_stair_height_spin.value = _setting_number(
				bake, "connector_stair_height", 0.25
			)
		if bake_connector_width_spin and bake.has("connector_width"):
			bake_connector_width_spin.value = _setting_int(bake, "connector_width", 2)
		if bake_connector_stair_threshold_spin and bake.has("connector_stair_threshold"):
			# 2.0 because that is the property's default and the constant #570 turned
			# into it. Every other fallback in this block matches its property; this
			# one said 32, which is a pre-#625 number.
			bake_connector_stair_threshold_spin.value = _setting_number(
				bake, "connector_stair_threshold", 2.0
			)
		_sync_bake_option_visibility()


func _apply_snap_presets(values: Array) -> void:
	if values.is_empty():
		return
	snap_preset_values.clear()
	for value in values:
		var v = float(value)
		if v <= 0.0:
			continue
		snap_preset_values.append(v)
	if snap_preset_values.is_empty():
		snap_preset_values = Array(_lazy_script("res://addons/hammerforge/hf_snap_system.gd").GRID_PRESETS)
	for index in range(snap_buttons.size()):
		var button = snap_buttons[index]
		if not button:
			continue
		var preset = (
			snap_preset_values[index]
			if index < snap_preset_values.size()
			else snap_preset_values[snap_preset_values.size() - 1]
		)
		button.set_meta("snap_value", preset)
		button.text = str(preset)
	_sync_snap_buttons(grid_snap.value)
	_apply_all_tooltips()


## Select an item and tell the listeners, which `OptionButton.select()` does not.
##
## `item_selected` is documented as emitted when the item is changed *by the
## user*, so a programmatic select leaves every listener holding the old value.
## For the connector mode that listener is the only thing that writes
## `bake_connector_mode`, so the dropdown said Auto and the bake ran Ramp.
func _select_option_notifying(option: OptionButton, index: int) -> void:
	if not option or index < 0 or index >= option.get_item_count():
		return
	option.select(index)
	option.item_selected.emit(index)


func _select_option_by_id(option: OptionButton, id: int) -> void:
	if not option:
		return
	for i in range(option.get_item_count()):
		if option.get_item_id(i) == id:
			option.select(i)
			return


var _status_timer: Timer = null


func _set_status(message: String, is_error: bool = false, timeout: float = 0.0) -> void:
	if status_label:
		status_label.text = HFTranslationType.shown(message)
		if is_error:
			var error_color = HFThemeUtils.error_color(editor_base_control)
			status_label.add_theme_color_override("font_color", error_color)
		else:
			status_label.remove_theme_color_override("font_color")
	if is_error:
		_log(message, true)
	var clear_time = timeout if timeout > 0.0 else (5.0 if is_error else 0.0)
	if clear_time > 0.0:
		_start_status_timer(clear_time)
	else:
		_stop_status_timer()


## A result worth noticing rather than a line of body text. The plain branch of
## `_set_status()` deliberately *removes* the colour override, so a success that
## wants to be seen has to ask for one (#773).
func _set_status_success(message: String, timeout: float = 0.0) -> void:
	if status_label:
		status_label.text = HFTranslationType.shown(message)
		var ok_color = HFThemeUtils.success_color(editor_base_control)
		status_label.add_theme_color_override("font_color", ok_color)
	if timeout > 0.0:
		_start_status_timer(timeout)
	else:
		_stop_status_timer()


func _set_status_warning(message: String, timeout: float = 5.0) -> void:
	if status_label:
		status_label.text = HFTranslationType.shown(message)
		var warn_color = HFThemeUtils.warning_color(editor_base_control)
		status_label.add_theme_color_override("font_color", warn_color)
	_log(message, true)
	if timeout > 0.0:
		_start_status_timer(timeout)


func _start_status_timer(seconds: float) -> void:
	if not _status_timer:
		_status_timer = Timer.new()
		_status_timer.one_shot = true
		_status_timer.timeout.connect(_on_status_timer_timeout)
		add_child(_status_timer)
	_status_timer.stop()
	_status_timer.wait_time = seconds
	_status_timer.start()


func _stop_status_timer() -> void:
	if _status_timer:
		_status_timer.stop()


func _on_status_timer_timeout() -> void:
	if status_label:
		status_label.text = "Ready"
		status_label.remove_theme_color_override("font_color")


## Move presets saved inside the addon folder to `target_dir`, once: only while
## `target_dir` does not exist yet, so a project that has moved is never touched
## again. Returns how many moved. The old folder goes once it is empty, which
## also clears the empty one every earlier version made on load.
static func migrate_legacy_presets(legacy_dir: String, target_dir: String) -> int:
	if not DirAccess.dir_exists_absolute(legacy_dir):
		return 0
	var moved := 0
	if not DirAccess.dir_exists_absolute(target_dir):
		var files: Array = []
		for file_name in DirAccess.get_files_at(legacy_dir):
			if file_name.ends_with(".tres"):
				files.append(file_name)
		if not files.is_empty():
			DirAccess.make_dir_recursive_absolute(target_dir)
		for file_name in files:
			var from := ProjectSettings.globalize_path(legacy_dir.path_join(file_name))
			var to := ProjectSettings.globalize_path(target_dir.path_join(file_name))
			if DirAccess.rename_absolute(from, to) == OK:
				moved += 1
	if (
		DirAccess.get_files_at(legacy_dir).is_empty()
		and DirAccess.get_directories_at(legacy_dir).is_empty()
	):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(legacy_dir))
	return moved


func _ensure_presets_dir() -> void:
	var abs_path = ProjectSettings.globalize_path(presets_dir)
	if not DirAccess.dir_exists_absolute(abs_path):
		DirAccess.make_dir_recursive_absolute(abs_path)


func _load_presets() -> void:
	_clear_preset_buttons()
	var dir = DirAccess.open(presets_dir)
	if not dir:
		return
	var files: Array[String] = []
	dir.list_dir_begin()
	var file_name = dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.ends_with(".tres"):
			files.append(file_name)
		file_name = dir.get_next()
	dir.list_dir_end()
	files.sort()
	for file in files:
		var path = "%s/%s" % [presets_dir, file]
		var preset = load(path)
		if _is_brush_preset(preset):
			_create_preset_button(preset, path)


## The definitions file this dock should read. The active LevelRoot owns the
## path, so a project pointing its root somewhere custom is honoured here too.
func _effective_entity_defs_path() -> String:
	if level_root and is_instance_valid(level_root):
		var root_path := str(level_root.get("entity_definitions_path"))
		if root_path != "":
			return root_path
	return entity_defs_path


func _load_entity_definitions() -> void:
	entity_defs = HFEntityDef.load_merged_raw_entries(_effective_entity_defs_path())
	_loaded_entity_defs_path = _effective_entity_defs_path()
	_populate_entity_palette()
	_populate_brush_entity_classes()


func get_entity_definitions() -> Array:
	return entity_defs.duplicate()


func _populate_brush_entity_classes() -> void:
	if not brush_entity_class_opt:
		return
	brush_entity_class_opt.clear()
	var defs = HFEntityDef.load_merged_definitions(_effective_entity_defs_path())
	var brush_defs = HFEntityDef.filter_brush_entities(defs)
	if brush_defs.is_empty():
		# Fallback: ensure at least the built-in brush entity classes are available.
		brush_entity_class_opt.add_item("func_detail", 0)
		brush_entity_class_opt.add_item("func_wall", 1)
		brush_entity_class_opt.add_item("trigger_once", 2)
		brush_entity_class_opt.add_item("trigger_multiple", 3)
	else:
		for i in range(brush_defs.size()):
			brush_entity_class_opt.add_item(brush_defs[i].classname, i)
			if brush_defs[i].description != "":
				brush_entity_class_opt.set_item_tooltip(i, brush_defs[i].description)


func _populate_entity_palette() -> void:
	if object_browser and is_instance_valid(object_browser):
		object_browser.set_definitions(entity_defs)
	_clear_entity_palette()
	if not entity_palette:
		return
	for entry in entity_defs:
		if not (entry is Dictionary):
			continue
		# Brush entities are placed by assigning a class to a brush, not from
		# this palette. They belong to the brush entity dropdown.
		if bool(entry.get("is_brush_entity", false)):
			continue
		var entity_id = str(entry.get("id", entry.get("class", "")))
		if entity_id == "":
			continue
		var button = EntityPaletteButton.new()
		button.entity_id = entity_id
		button.entity_def = entry
		button.dock_ref = self
		button.text = _entity_display_name(entry, entity_id)
		button.tooltip_text = entity_id
		button.focus_mode = Control.FOCUS_NONE
		var icon = _resolve_entity_icon(entry)
		if icon:
			button.icon = icon
		_fit_palette_button(button)
		entity_palette.add_child(button)
		entity_palette_buttons.append(button)
		# One more button per preset, so a light can be placed as a warm ceiling
		# lamp rather than placed white and set afterwards (#990).
		for preset_name in HFEntityPropUtils.preset_names(entry):
			var preset_button = EntityPaletteButton.new()
			preset_button.entity_id = entity_id
			preset_button.entity_def = entry
			preset_button.preset_values = HFEntityPropUtils.preset_values(entry, preset_name)
			preset_button.dock_ref = self
			preset_button.text = button.text + ": " + preset_name
			preset_button.tooltip_text = (
				HFTranslationType
				. t("{entity}, placed with the {preset} preset")
				. format({"entity": entity_id, "preset": preset_name})
			)
			preset_button.focus_mode = Control.FOCUS_NONE
			if icon:
				preset_button.icon = icon
			_fit_palette_button(preset_button)
			entity_palette.add_child(preset_button)
			entity_palette_buttons.append(preset_button)


## One entity a line, icon and name on the left. Three to a row made the Objects
## tab as wide as three of the longest names, so the dock scrolled sideways.
func _fit_palette_button(button: Button) -> void:
	button.flat = false
	button.theme_type_variation = "FlatButton"
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size.y = 24
	button.add_theme_constant_override("icon_max_width", 16)
	button.add_theme_constant_override("h_separation", 6)
	HFUIFactory.wrap_text(button)
	button.size_flags_vertical = Control.SIZE_FILL


func _setup_entity_palette_container() -> void:
	if not entity_palette or not is_instance_valid(entity_palette):
		return
	var entities_vbox := entity_tab.get_node_or_null("EntitiesMargin/EntitiesVBox") as VBoxContainer if entity_tab else null
	if entities_vbox:
		entities_vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
		var pal_lbl := entities_vbox.get_node_or_null("PaletteLabel") as Label
		if pal_lbl:
			pal_lbl.visible = false
		var create_btn := entities_vbox.get_node_or_null("CreateEntity") as Control
		if create_btn:
			create_btn.visible = false
	if object_browser == null or not is_instance_valid(object_browser):
		object_browser = _lazy_script("res://addons/hammerforge/ui/hf_object_browser.gd").new()
		object_browser.name = "HFObjectBrowser"
		object_browser.object_stamp_requested.connect(func(drag_data: Dictionary):
			if is_instance_valid(_plugin) and _plugin.has_method("start_object_stamp"):
				_plugin.start_object_stamp(drag_data)
		)
		if entities_vbox:
			entities_vbox.add_child(object_browser)
			entities_vbox.move_child(object_browser, 0)
		object_browser.setup(editor_base_control, _user_prefs)
		object_browser.set_definitions(entity_defs)
	if object_logic_inspector == null or not is_instance_valid(object_logic_inspector):
		object_logic_inspector = _lazy_script("res://addons/hammerforge/ui/hf_object_logic_inspector.gd").new()
		object_logic_inspector.setup(editor_base_control, undo_redo)
		if entities_vbox:
			entities_vbox.add_child(object_logic_inspector)
			entities_vbox.move_child(object_logic_inspector, 1)
	if _entity_palette_panel == null or not is_instance_valid(_entity_palette_panel):
		var parent := entity_palette.get_parent()
		if parent and parent != _entity_palette_panel:
			var idx := entity_palette.get_index()
			_entity_palette_panel = PanelContainer.new()
			_entity_palette_panel.name = "EntityPalettePanel"
			_entity_palette_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			parent.add_child(_entity_palette_panel)
			parent.move_child(_entity_palette_panel, idx)
			parent.remove_child(entity_palette)
			_entity_palette_panel.add_child(entity_palette)
	_entity_palette_panel.visible = false
	entity_palette.visible = false
	_style_entity_palette_container()


func _style_entity_palette_container() -> void:
	var base := editor_base_control
	if object_browser and is_instance_valid(object_browser):
		object_browser.setup(base, _user_prefs)
	if object_logic_inspector and is_instance_valid(object_logic_inspector):
		object_logic_inspector.setup(base, undo_redo)
	var entities_vbox := entity_tab.get_node_or_null("EntitiesMargin/EntitiesVBox") as VBoxContainer if entity_tab else null
	if entities_vbox:
		var pal_lbl := entities_vbox.get_node_or_null("PaletteLabel") as Label
		if pal_lbl:
			pal_lbl.text = HFTranslationType.t("Object Templates")
			pal_lbl.remove_theme_font_override("font")
			pal_lbl.set_meta("hf_theme_role", "muted")
			pal_lbl.add_theme_color_override("font_color", HFThemeUtils.muted_text(base))
	if _entity_palette_panel == null or not is_instance_valid(_entity_palette_panel):
		return
	var tree_sb := HFEditorTheme.resolve_stylebox(base, "panel", "Tree")
	var sb: StyleBoxFlat = null
	if tree_sb is StyleBoxFlat:
		sb = (tree_sb as StyleBoxFlat).duplicate()
	else:
		sb = StyleBoxFlat.new()
		sb.bg_color = HFEditorTheme.get_editor_color(base, self, "dark_color_1", Color(0.14, 0.16, 0.19))
		sb.set_corner_radius_all(HFEditorTheme.get_button_corner_radius(base, self, 4))
	sb.content_margin_left = 4
	sb.content_margin_right = 4
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	_entity_palette_panel.add_theme_stylebox_override("panel", sb)


func refresh_selected_object_inspector(node: Node) -> void:
	if object_logic_inspector and is_instance_valid(object_logic_inspector):
		object_logic_inspector.set_target(node)
	_sync_objects_props_visibility()


func _clear_entity_palette() -> void:
	for button in entity_palette_buttons:
		if button and button.get_parent():
			button.get_parent().remove_child(button)
			button.queue_free()
	entity_palette_buttons.clear()


func _entity_display_name(definition: Dictionary, fallback: String) -> String:
	if definition.has("label"):
		return str(definition.get("label", fallback))
	if definition.has("name"):
		return str(definition.get("name", fallback))
	if definition.has("title"):
		return str(definition.get("title", fallback))
	return fallback


func _resolve_entity_icon(definition: Dictionary) -> Texture2D:
	var id_str := str(definition.get("id", "")).to_lower()
	var class_id := str(definition.get("class", "")).to_lower()
	var key := id_str + " " + class_id
	if key.find("light_point") >= 0 or key.find("omnilight") >= 0:
		var ic := _find_editor_icon(["OmniLight3D", "Light3D"])
		if ic:
			return ic
	elif key.find("light_spot") >= 0 or key.find("spotlight") >= 0:
		var ic := _find_editor_icon(["SpotLight3D", "Light3D"])
		if ic:
			return ic
	elif key.find("light_directional") >= 0 or key.find("directionallight") >= 0:
		var ic := _find_editor_icon(["DirectionalLight3D", "Light3D"])
		if ic:
			return ic
	elif key.find("light") >= 0:
		var ic := _find_editor_icon(["Light3D", "OmniLight3D"])
		if ic:
			return ic
	elif key.find("sound") >= 0 or key.find("audio") >= 0:
		var ic := _find_editor_icon(["AudioStreamPlayer3D", "AudioStreamPlayer"])
		if ic:
			return ic
	elif key.find("player_start") >= 0 or key.find("spawn") >= 0:
		var ic := _find_editor_icon(["CharacterBody3D", "Marker3D", "Node3D"])
		if ic:
			return ic
	elif key.find("prop") >= 0 or key.find("mesh") >= 0:
		var ic := _find_editor_icon(["MeshInstance3D", "StaticBody3D"])
		if ic:
			return ic
	elif key.find("target") >= 0:
		var ic := _find_editor_icon(["Marker3D", "Node3D"])
		if ic:
			return ic
	elif key.find("timer") >= 0:
		var ic := _find_editor_icon(["Timer", "Node"])
		if ic:
			return ic
	elif key.find("relay") >= 0 or key.find("logic") >= 0:
		var ic := _find_editor_icon(["Signals", "Node"])
		if ic:
			return ic
	elif key.find("trigger") >= 0:
		var ic := _find_editor_icon(["Area3D", "CollisionShape3D"])
		if ic:
			return ic
	elif key.find("door") >= 0 or key.find("mover") >= 0 or key.find("func_") >= 0:
		var ic := _find_editor_icon(["AnimatableBody3D", "StaticBody3D"])
		if ic:
			return ic
	elif key.find("dimension") >= 0:
		var ic := _find_editor_icon(["Ruler", "Grid", "Node3D"])
		if ic:
			return ic
	elif key.find("note") >= 0:
		var ic := _find_editor_icon(["Label3D", "TextFile", "Node3D"])
		if ic:
			return ic
	elif key.find("camera") >= 0:
		var ic := _find_editor_icon(["Camera3D", "Camera"])
		if ic:
			return ic

	var icon_path = str(definition.get("preview_icon", definition.get("icon", "")))
	if icon_path == "":
		var preview = definition.get("preview", {})
		if preview is Dictionary:
			if str(preview.get("type", "")) == "billboard":
				icon_path = str(preview.get("path", ""))
	if icon_path != "" and not icon_path.ends_with("hammerforge/icon.svg") and not icon_path.ends_with("/icon.svg"):
		if ResourceLoader.exists(icon_path):
			var tex = load(icon_path)
			if tex is Texture2D:
				return tex
	return _find_editor_icon(["Node3D", "Node"])


## `properties` are values the placed entity starts with, such as a preset's.
func _make_entity_drag_data(
	entity_id: String, definition: Dictionary, source: Control, properties: Dictionary = {}
) -> Variant:
	if entity_id == "":
		return null
	var data = {"type": "hammerforge_entity", "entity_id": entity_id}
	if not properties.is_empty():
		data["properties"] = properties.duplicate()
	if source:
		var preview = _build_entity_drag_preview(definition, entity_id)
		if preview:
			source.set_drag_preview(preview)
	return data


func _build_entity_drag_preview(definition: Dictionary, entity_id: String) -> Control:
	var container = HBoxContainer.new()
	container.custom_minimum_size = Vector2(140, 28)
	container.size_flags_horizontal = Control.SIZE_FILL
	container.size_flags_vertical = Control.SIZE_FILL
	var icon = _resolve_entity_icon(definition)
	if icon:
		var icon_rect = TextureRect.new()
		icon_rect.texture = icon
		icon_rect.custom_minimum_size = Vector2(20, 20)
		icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		container.add_child(icon_rect)
	var label = Label.new()
	label.text = _entity_display_name(definition, entity_id)
	container.add_child(label)
	return container


func _make_brush_drag_data(preset_path: String, display_name: String, source: Control) -> Variant:
	if preset_path == "":
		return null
	var data = {"type": "hammerforge_brush_preset", "preset_path": preset_path}
	if source:
		var preview = _build_brush_drag_preview(display_name)
		if preview:
			source.set_drag_preview(preview)
	return data


func _build_brush_drag_preview(display_name: String) -> Control:
	var container = HBoxContainer.new()
	container.custom_minimum_size = Vector2(140, 28)
	container.size_flags_horizontal = Control.SIZE_FILL
	container.size_flags_vertical = Control.SIZE_FILL
	var label = Label.new()
	label.text = display_name
	container.add_child(label)
	return container


func _clear_preset_buttons() -> void:
	for button in preset_buttons:
		if button and button.get_parent():
			button.get_parent().remove_child(button)
			button.queue_free()
	preset_buttons.clear()


func _create_preset_button(preset: Resource, path: String) -> void:
	if not preset_grid:
		return
	var button := BrushPresetButton.new()
	button.preset_path = path
	button.dock_ref = self
	button.text = _preset_display_name(preset, path)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.set_meta("preset_path", path)
	button.pressed.connect(_on_preset_button_pressed.bind(button))
	button.gui_input.connect(_on_preset_button_gui_input.bind(button))
	preset_grid.add_child(button)
	preset_buttons.append(button)


func _preset_display_name(preset: Resource, path: String) -> String:
	if preset and preset.resource_name != "":
		return preset.resource_name
	var file_name = path.get_file().get_basename()
	return file_name.replace("_", " ")


func _on_save_preset() -> void:
	_ensure_presets_dir()
	var preset = _lazy_script("res://addons/hammerforge/brush_preset.gd").new()
	preset.shape = get_shape()
	preset.size = get_brush_size()
	preset.sides = get_sides()
	preset.operation = get_operation()
	var display_name = _suggest_preset_name()
	var path = _unique_preset_path(display_name)
	preset.resource_name = display_name
	var err = ResourceSaver.save(preset, path)
	if err != OK:
		_log("Failed to save preset (%s)" % err, true)
		return
	_load_presets()


## A name no preset on screen is already using.
##
## Counting the buttons was enough only while none had ever been deleted. Delete
## one from the middle and the count no longer matches the highest name in use,
## so the next save collides: three saves, delete the middle, two more saves, and
## two buttons read "Preset 3". `_unique_preset_path()` made the file unique and
## left `resource_name` alone, and `_preset_display_name()` returns
## `resource_name` when it is set, so the label is the only thing that collided -
## and the label is the only thing telling two presets apart in the Build tab.
func _suggest_preset_name() -> String:
	var base = "Preset"
	var taken := {}
	for button in preset_buttons:
		if is_instance_valid(button):
			taken[str(button.text)] = true
	var index = preset_buttons.size() + 1
	while taken.has("%s %s" % [base, index]):
		index += 1
	return "%s %s" % [base, index]


## The label a preset shows: the name as typed, or "Preset" when that is blank.
func _preset_label(preset_name: String) -> String:
	var label := preset_name.strip_edges()
	return label if label != "" else "Preset"


## The file stem for a preset of this name. Spaces become underscores and the
## case is kept, as preset files always have; the rest are the rules every file
## a mapper names keeps. A copy of its own here let `CON` through to a file
## Godot will not open, and `..x` to a hidden one (#1464).
func _preset_file_stem(preset_name: String) -> String:
	var spaced := preset_name.strip_edges().replace(" ", "_")
	return HFFileNames.safe_file_stem(spaced, "Preset", "preset")


## Where a new preset of this name goes: its own file, or the first of name_2,
## name_3 and so on that is free, as a prefab's (#1464).
func _unique_preset_path(preset_name: String) -> String:
	return HFFileNames.unused_path(presets_dir, _preset_file_stem(preset_name), "tres")


func _on_preset_button_pressed(button: Button) -> void:
	if not button:
		return
	var path = button.get_meta("preset_path", "")
	if path == "":
		return
	var preset = load(path)
	if _is_brush_preset(preset):
		_apply_preset(preset)


func _apply_preset(preset: Resource) -> void:
	if not preset:
		return
	size_x.value = preset.size.x
	size_y.value = preset.size.y
	size_z.value = preset.size.z
	_set_active_shape(preset.shape)
	if sides_spin:
		var kind := _sides_kind(preset.shape)
		if kind == "":
			sides_spin.value = preset.sides
		else:
			_show_sides(kind, preset.sides)
	if preset.operation == CSGShape3D.OPERATION_SUBTRACTION:
		mode_subtract.button_pressed = true
	else:
		mode_add.button_pressed = true


func _on_preset_button_gui_input(event: InputEvent, button: Button) -> void:
	if not (event is InputEventMouseButton):
		return
	var mouse_event := event as InputEventMouseButton
	if mouse_event.button_index == MOUSE_BUTTON_RIGHT and mouse_event.pressed:
		preset_context_button = button
		if preset_menu:
			preset_menu.position = get_global_mouse_position()
			preset_menu.popup()
		button.accept_event()


func _on_preset_menu_id_pressed(id: int) -> void:
	if not preset_context_button:
		return
	match id:
		PRESET_MENU_RENAME:
			_show_preset_rename_dialog(preset_context_button)
		PRESET_MENU_DELETE:
			_delete_preset(preset_context_button)


func _show_preset_rename_dialog(button: Button) -> void:
	if not preset_rename_dialog or not preset_rename_line:
		return
	preset_rename_line.text = button.text
	preset_rename_line.select_all()
	preset_rename_dialog.popup_centered()


func _on_preset_rename_confirmed() -> void:
	if not preset_context_button:
		return
	var new_name = preset_rename_line.text
	_rename_preset(preset_context_button, new_name)
	preset_context_button = null


func _rename_preset(button: Button, new_name: String) -> void:
	var current_path = button.get_meta("preset_path", "")
	if current_path == "":
		return
	var display_name := _preset_label(new_name)
	var candidate_path := presets_dir.path_join(_preset_file_stem(display_name) + ".tres")
	var target_path := (
		candidate_path if candidate_path == current_path else _unique_preset_path(display_name)
	)
	var abs_current = ProjectSettings.globalize_path(current_path)
	var abs_target = ProjectSettings.globalize_path(target_path)
	if abs_current != abs_target:
		var rename_err = DirAccess.rename_absolute(abs_current, abs_target)
		if rename_err != OK:
			_log("Failed to rename preset (%s)" % rename_err, true)
			return
	var preset = load(target_path)
	if _is_brush_preset(preset):
		preset.resource_name = display_name
		ResourceSaver.save(preset, target_path)
	_load_presets()
	preset_context_button = null


func _delete_preset(button: Button) -> void:
	var path = button.get_meta("preset_path", "")
	if path == "":
		return
	var abs_path = ProjectSettings.globalize_path(path)
	var remove_err = DirAccess.remove_absolute(abs_path)
	if remove_err != OK:
		_log("Failed to delete preset (%s)" % remove_err, true)
		return
	_load_presets()
	preset_context_button = null


# ===========================================================================
# Wave 1: Texture Lock UI
# ===========================================================================


func _setup_texture_lock_ui() -> void:
	var brush_vbox = brush_tab.get_node_or_null("BrushMargin/BrushVBox")
	if not brush_vbox:
		return
	texture_lock_check = CheckBox.new()
	texture_lock_check.text = "Texture Lock"
	texture_lock_check.button_pressed = true
	texture_lock_check.tooltip_text = "Keep texture alignment while moving, resizing, hollowing, or clipping brushes"
	texture_lock_check.toggled.connect(_on_texture_lock_toggled)
	var target: Control = brush_vbox
	if _advanced_build_section and _advanced_build_section.get_content():
		target = _advanced_build_section.get_content()
	target.add_child(texture_lock_check)


func _on_texture_lock_toggled(pressed: bool) -> void:
	if syncing_grid:
		return
	if texture_lock_check and texture_lock_check.button_pressed != pressed:
		texture_lock_check.set_pressed_no_signal(pressed)
	if uv_texture_lock_btn and uv_texture_lock_btn.button_pressed != pressed:
		uv_texture_lock_btn.set_pressed_no_signal(pressed)
	_commit_root_property("texture_lock", pressed, "Toggle Texture Lock")


# ===========================================================================
# Wave 1: Visgroups & Groups UI
# ===========================================================================


func _setup_visgroup_ui() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").setup_visgroup_ui(self)
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").setup_view_filters_ui(self)


func refresh_visgroup_ui() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").refresh_visgroup_ui(self)


func _on_visgroup_add() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_add(self)


func _on_visgroup_item_clicked(index: int, _at_position: Vector2, mouse_button_index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_item_clicked(self, index, _at_position, mouse_button_index)


func _on_visgroup_add_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_add_selection(self)


func _on_group_item_clicked(index: int, _at_position: Vector2, mouse_button_index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_group_item_clicked(self, index, mouse_button_index)


func _on_group_rename() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_group_rename(self)


## The group highlighted in the Groups list, or "" (#1723).
func highlighted_group() -> String:
	return _lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").selected_group_name(self)


func _on_group_open() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_group_open(self)


func _on_group_add_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_group_add_selection(self)


func _on_group_remove_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_group_remove_selection(self)


func _on_visgroup_remove_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_remove_selection(self)


func _on_visgroup_rename() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_rename(self)


func _on_visgroup_delete() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_visgroup_delete(self)


func _on_group_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_group_selection(self)


func _on_ungroup_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_ungroup_selection(self)


# ===========================================================================
# Wave 1: Cordon (Partial Bake) UI
# ===========================================================================


func _setup_cordon_ui() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").setup_cordon_ui(self)


func _on_cordon_toggled(pressed: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_cordon_toggled(self, pressed)


func _on_cordon_value_changed(_value: float) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_cordon_value_changed(self, _value)


func _on_cordon_from_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_cordon_from_selection(self)


func _on_cordon_add_from_selection() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_cordon_add_from_selection(self)


func _on_cordon_region_selected(index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_cordon_region_selected(self, index)


func _on_cordon_remove() -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_cordon_remove(self)


func _on_cordon_active_toggled(pressed: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_cordon_active_toggled(self, pressed)


func _on_cordon_name_submitted(text: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_visgroup_handler.gd").on_cordon_name_submitted(self, text)


func _on_clip() -> void:
	_lazy_script("res://addons/hammerforge/dock_brush_handler.gd").on_clip(self)


func _on_io_add() -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_io_add(self)


func _setup_io_wiring_panel() -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").setup_io_wiring_panel(self)


func _on_wiring_connection_removed(source: Node, index: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_wiring_connection_removed(self, source, index)


func _on_wiring_connection_added(
	source: Node,
	output_name: String,
	target_name: String,
	input_name: String,
	_parameter: String,
	_delay: float,
	_fire_once: bool,
) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_wiring_connection_added(
		self, source, output_name, target_name, input_name, _parameter, _delay, _fire_once
	)


func _on_wiring_preset_applied(source: Node, preset_name: String, count: int) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_wiring_preset_applied(self, source, preset_name, count)


func _on_wiring_will_change(action_name: String) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_wiring_will_change(self, action_name)


func _on_wiring_change_abandoned() -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_wiring_change_abandoned(self)


func _on_wiring_highlight_toggled(enabled: bool) -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").on_wiring_highlight_toggled(self, enabled)


func sync_wiring_highlight_state() -> void:
	_lazy_script("res://addons/hammerforge/dock_entity_handler.gd").sync_wiring_highlight_state(self)


# ---------------------------------------------------------------------------
# Context toolbar helper methods
# ---------------------------------------------------------------------------


## Apply the currently selected material to ALL faces on selected brushes.
func _apply_material_to_whole_brush() -> void:
	if not level_root or _selected_material_index < 0:
		show_toast("No material selected", 1)
		return
	if not _guard_selection_action("Apply Brush Material", DockSelectionRequirement.BRUSHES_ONLY):
		return
	var brush_ids := _get_selected_brush_ids()
	if brush_ids.is_empty():
		show_toast("No brushes selected", 1)
		return
	_commit_state_action(
		"Assign Brush Material",
		"assign_material_to_whole_brushes",
		[_selected_material_index, brush_ids]
	)
	_note_material_used(_selected_material_index)
	var mat_name := _material_display_name(_selected_material_index)
	_say_applied_to_brushes(mat_name, brush_ids.size())


func _say_applied_to_brushes(mat_name: String, count: int) -> void:
	var applied := HFTranslationType.tn(
		"Applied {material} to {count} brush", "Applied {material} to {count} brushes", count
	)
	show_toast(applied.format({"material": mat_name, "count": count}), 0)


## Assign face material — called by context toolbar for quick material apply.
func _on_face_assign_material() -> void:
	_on_material_assign()


## Keep the look of `face` for Apply Picked Look: the Texture Picker calls this.
func remember_picked_look(face: FaceData) -> void:
	if face == null:
		return
	_picked_look = FaceData.new()
	_picked_look.copy_appearance_from(face)
	_picked_look_had_hand_layout = face.has_hand_layout()


## Apply Picked Look (Alt+T, the hotkey palette, Paint > UV Editor): give every
## selected face the material and the projection, scale, offset and rotation the
## Texture Picker last read, as one undo step. Apply Last Texture is the material
## alone. The selection is judged here rather than by the shared guard, whose
## counts are of brushes and could not say that this one wants faces.
func _on_apply_picked_look() -> void:
	if not level_root:
		return
	if _picked_look == null:
		show_toast("No look picked yet — use T to pick a face first", 1)
		return
	if not _guard_selection_action("Apply Picked Look", DockSelectionRequirement.BRUSHES_ONLY):
		return
	# A picked Hidden face's look is Hidden, and each face keeps its own slot under
	# it for when it is shown again (#1719).
	if _picked_look.is_hidden():
		make_selected_faces_hidden(true)
		return
	var face_count := _count_selected_faces()
	if face_count == 0:
		show_toast("Select the faces to give the picked look to", 1)
		return
	if not level_root.is_usable_material_slot(_picked_look.material_idx):
		show_toast("The picked material is no longer in the palette — pick it again with T", 1)
		return
	if (
		not FaceData.is_valid_projection(_picked_look.uv_projection)
		or not level_root.is_usable_uv_transform(
			_picked_look.uv_scale, _picked_look.uv_offset, _picked_look.uv_rotation
		)
	):
		show_toast("The picked face's texture alignment cannot be laid on another face", 1)
		return
	var brush_ids: Array = []
	for key in level_root.face_selection.keys():
		brush_ids.append(str(key))
	var changed := _commit_state_action_if_changed(
		"Apply Picked Look", "apply_look_to_selected_faces", [_picked_look], brush_ids
	)
	# Used either way: the faces carry the material now.
	_note_material_used(_picked_look.material_idx)
	if not changed:
		show_toast("The selected faces already have the picked look", 0)
		return
	# The face on show may be one of them, changed where it stands, so its boxes
	# and canvas are told rather than waiting for a new pick.
	_sync_surface_paint_from_root()
	if _uv_active_face:
		_sync_uv_params_to_face(_uv_active_face)
		if uv_editor:
			uv_editor.set_face(_uv_active_face)
	var faces_text := HFTranslationType.tn("{count} face", "{count} faces", face_count).format(
		{"count": face_count}
	)
	if _picked_look_had_hand_layout:
		var copied := (
			HFTranslationType
			. t(
				"Copied only the picked face's settings to {faces}: its hand-made UV layout does not travel"
			)
		)
		show_toast(copied.format({"faces": faces_text}), 0)
	else:
		show_toast(
			HFTranslationType.t("Applied the picked look to {faces}").format({"faces": faces_text}),
			0
		)


## Set the operation replay control (passed from plugin.gd).
func set_operation_replay(replay) -> void:
	_operation_replay = replay


## Handle example level load request from the example library.
func _on_example_load_requested(example_id: String) -> void:
	if not _example_library:
		return
	var data: Dictionary = _example_library.get_example_data(example_id)
	if data.is_empty():
		show_toast(
			HFTranslationType.t("Example not found: {example}").format({"example": example_id}), 2
		)
		return
	if not level_root:
		show_toast("No LevelRoot in scene — add one first", 1)
		return
	_load_example_data(data)


## Load an example, asking first when there is work in the level to replace.
##
## The load clears the open level, so it gets the same treatment the Clear
## Brushes button two sections up already had: a confirmation naming what goes,
## and one undo step covering the whole thing.
func _load_example_data(data: Dictionary) -> void:
	var title: String = data.get("title", "Example")
	var brush_count: int = level_root.get_live_brush_count()
	var entity_count: int = level_root.get_entity_count()
	if brush_count == 0 and entity_count == 0:
		_apply_example_data(data)
		return

	var dlg := ConfirmationDialog.new()
	dlg.name = "ExampleLoadConfirm"
	dlg.title = "Load Example Level"
	var brushes := HFTranslationType.tn("{count} brush", "{count} brushes", brush_count)
	var entities := HFTranslationType.tn("{count} entity", "{count} entities", entity_count)
	dlg.dialog_text = (
		HFTranslationType
		. t("Replace {brushes} and {entities} with '{title}'?")
		. format(
			{
				"brushes": brushes.format({"count": brush_count}),
				"entities": entities.format({"count": entity_count}),
				"title": title,
			}
		)
	)
	dlg.ok_button_text = "Replace"
	dlg.min_size = Vector2i(320, 100)
	dlg.confirmed.connect(
		func():
			if is_instance_valid(self) and is_instance_valid(level_root):
				_apply_example_data(data)
	)
	if _plugin and _plugin.has_method("_add_confirmable_dialog"):
		_plugin.call("_add_confirmable_dialog", dlg)
	else:
		# No plugin to own it, so it cleans up after itself rather than piling
		# up one dead dialog per press.
		dlg.confirmed.connect(dlg.queue_free)
		dlg.canceled.connect(dlg.queue_free)
		add_child(dlg)
		dlg.popup_centered()


func _apply_example_data(data: Dictionary) -> void:
	var brushes: Array = data.get("brushes", [])
	var entities: Array = data.get("entities", [])
	var title: String = data.get("title", "Example")
	var before_state: Dictionary = level_root.capture_full_state()

	# Clear existing content before loading
	if level_root.has_method("clear_brushes"):
		level_root.clear_brushes()
	if level_root.entity_system and level_root.entity_system.has_method("clear_entities"):
		level_root.entity_system.clear_entities()

	var loaded_count := 0
	for brush_data in brushes:
		var pos_arr: Array = brush_data.get("position", [0, 0, 0])
		var size_arr: Array = brush_data.get("size", [4, 4, 4])
		var shape: int = brush_data.get("shape", 0)
		var operation: int = brush_data.get("operation", 0)
		var pos := Vector3(pos_arr[0], pos_arr[1], pos_arr[2])
		var brush_size := Vector3(size_arr[0], size_arr[1], size_arr[2])

		# hf_brush_system reads "center" for position (not "position")
		var info := {
			"center": pos,
			"size": brush_size,
			"shape": shape,
			"operation": operation,
		}
		if level_root.has_method("create_brush_from_info"):
			level_root.create_brush_from_info(info)
			loaded_count += 1

	for entity_data in entities:
		var etype: String = entity_data.get("type", "point_light")
		var epos_arr: Array = entity_data.get("position", [0, 0, 0])
		var epos := Vector3(epos_arr[0], epos_arr[1], epos_arr[2])
		var entity = DraftEntity.new()
		entity.name = "DraftEntity"
		entity.entity_type = etype
		entity.entity_class = etype
		if level_root.has_method("add_entity"):
			level_root.add_entity(entity)
			entity.global_position = epos
			loaded_count += 1

	_commit_done_state_action("Load Example: %s" % title, before_state)
	var loaded := HFTranslationType.tn(
		"Loaded '{title}': {count} object", "Loaded '{title}': {count} objects", loaded_count
	)
	show_toast(loaded.format({"title": title, "count": loaded_count}), 0)


func _setup_dock_search_bar() -> void:
	var vbox := get_node_or_null("Margin/VBox") as VBoxContainer
	if vbox == null or main_tabs == null:
		return
	vbox.add_theme_constant_override("separation", 3)
	main_tabs.tabs_visible = false
	if _tab_bar_bg == null or not is_instance_valid(_tab_bar_bg):
		_tab_bar_bg = PanelContainer.new()
		_tab_bar_bg.name = "DockTabBarBg"
		_tab_bar_bg.visible = false
		vbox.add_child(_tab_bar_bg)
	if _tab_bar == null or not is_instance_valid(_tab_bar):
		_tab_bar = TabBar.new()
		_tab_bar.name = "DockTabBar"
		_tab_bar.tab_changed.connect(_on_tab_bar_changed)
		_tab_bar_bg.add_child(_tab_bar)
	if _tabs_host == null or not is_instance_valid(_tabs_host):
		var tab_idx := main_tabs.get_index()
		_tabs_host = Control.new()
		_tabs_host.name = "MainTabsHost"
		_tabs_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_tabs_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_tabs_host.clip_contents = true
		vbox.add_child(_tabs_host)
		vbox.move_child(_tabs_host, tab_idx)
		main_tabs.reparent(_tabs_host)
		main_tabs.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if _dock_scroll_shadow == null or not is_instance_valid(_dock_scroll_shadow):
		_dock_scroll_shadow = TextureRect.new()
		_dock_scroll_shadow.name = "DockScrollShadow"
		_dock_scroll_shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_dock_scroll_shadow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_dock_scroll_shadow.stretch_mode = TextureRect.STRETCH_SCALE
		_dock_scroll_shadow.anchor_left = 0.0
		_dock_scroll_shadow.anchor_right = 1.0
		_dock_scroll_shadow.anchor_top = 0.0
		_dock_scroll_shadow.anchor_bottom = 0.0
		_dock_scroll_shadow.offset_top = 0.0
		_dock_scroll_shadow.offset_bottom = 10.0
		_dock_scroll_shadow.visible = false
		_tabs_host.add_child(_dock_scroll_shadow)
	for tab_ctrl in [brush_tab, paint_tab, entity_tab, manage_tab]:
		if tab_ctrl is ScrollContainer and is_instance_valid(tab_ctrl):
			(tab_ctrl as ScrollContainer).vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
			var vbar := (tab_ctrl as ScrollContainer).get_v_scroll_bar()
			if vbar and not vbar.value_changed.is_connected(_on_dock_tab_scrolled):
				vbar.value_changed.connect(_on_dock_tab_scrolled)
	var host_idx := _tabs_host.get_index()
	if _nav_bar == null or not is_instance_valid(_nav_bar):
		_nav_bar = HBoxContainer.new()
		_nav_bar.name = "DockNavBar"
		_nav_bar.add_theme_constant_override("separation", 2)
		_nav_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbox.add_child(_nav_bar)
		vbox.move_child(_nav_bar, host_idx)
	if _dock_search_edit == null or not is_instance_valid(_dock_search_edit):
		_dock_search_edit = LineEdit.new()
		_dock_search_edit.name = "DockSearchFilter"
		_dock_search_edit.placeholder_text = "Filter (中文 / English)"
		_dock_search_edit.clear_button_enabled = true
		_dock_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_dock_search_edit.text_changed.connect(_on_dock_search_changed)
		vbox.add_child(_dock_search_edit)
		vbox.move_child(_dock_search_edit, _tabs_host.get_index())
	if _dock_search_edit:
		_dock_search_edit.right_icon = _find_editor_icon(["Search", "Zoom"])
	_style_dock_tab_bar()
	_style_native_tab_spacing()
	_rebuild_tab_bar()
	_update_dock_scroll_shadow()


func _style_native_tab_spacing() -> void:
	var v_sep := 6
	var tab_vboxes := [
		brush_tab.get_node_or_null("BrushMargin/BrushVBox") if brush_tab else null,
		paint_tab.get_node_or_null("PaintMargin/PaintVBox") if paint_tab else null,
		entity_tab.get_node_or_null("EntitiesMargin/EntitiesVBox") if entity_tab else null,
		manage_tab.get_node_or_null("ManageMargin/ManageVBox") if manage_tab else null,
	]
	for tv in tab_vboxes:
		if tv is VBoxContainer and is_instance_valid(tv):
			(tv as VBoxContainer).add_theme_constant_override("separation", v_sep)
	var brush_vbox := tab_vboxes[0] as VBoxContainer
	if brush_vbox:
		for row_name in [
			"OperationRow",
			"ShapeRow",
			"SidesRow",
			"SizeRow",
			"GridRow",
			"MaterialRow",
			"PhysicsLayerRow",
		]:
			var row := brush_vbox.get_node_or_null(row_name) as HBoxContainer
			if row == null:
				continue
			row.add_theme_constant_override("separation", 4)
			if row.get_child_count() > 0 and row.get_child(0) is Label:
				var lbl := row.get_child(0) as Label
				lbl.custom_minimum_size.x = 58
				lbl.clip_text = false
				lbl.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	for target_ctrl in [main_tabs, paint_tab, entity_tab, manage_tab, object_browser, object_logic_inspector]:
		if target_ctrl and is_instance_valid(target_ctrl):
			HFUIFactory.apply_slim_inspector_button_theme(target_ctrl, editor_base_control)


func _style_dock_tab_bar() -> void:
	var base := editor_base_control
	var font_col := HFEditorTheme.get_editor_color(base, self, "font_color", Color(0.85, 0.85, 0.85))
	var muted_col := HFThemeUtils.muted_text(base)
	var accent_col := HFThemeUtils.accent(base)
	var base_col := HFEditorTheme.get_editor_color(base, self, "base_color", Color(0.22, 0.24, 0.28))
	var is_light := base_col.get_luminance() > 0.45
	var radius := HFEditorTheme.get_button_corner_radius(base, self, 4)

	var sel := StyleBoxFlat.new()
	sel.bg_color = Color(accent_col.r, accent_col.g, accent_col.b, 0.13 if is_light else 0.17)
	sel.set_corner_radius_all(radius)
	sel.content_margin_left = 8
	sel.content_margin_right = 8
	sel.content_margin_top = 3
	sel.content_margin_bottom = 3

	var unsel := StyleBoxEmpty.new()
	unsel.content_margin_left = 8
	unsel.content_margin_right = 8
	unsel.content_margin_top = 3
	unsel.content_margin_bottom = 3

	var hov := StyleBoxFlat.new()
	hov.bg_color = Color(font_col.r, font_col.g, font_col.b, 0.07)
	hov.set_corner_radius_all(radius)
	hov.content_margin_left = 8
	hov.content_margin_right = 8
	hov.content_margin_top = 3
	hov.content_margin_bottom = 3

	for btn in _nav_buttons:
		if not (btn and is_instance_valid(btn)):
			continue
		btn.add_theme_stylebox_override("normal", unsel)
		btn.add_theme_stylebox_override("hover", hov)
		btn.add_theme_stylebox_override("pressed", sel)
		btn.add_theme_stylebox_override("hover_pressed", sel)
		btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
		btn.add_theme_color_override("font_color", muted_col)
		btn.add_theme_color_override("font_hover_color", font_col)
		btn.add_theme_color_override("font_pressed_color", accent_col)
		btn.add_theme_color_override("font_hover_pressed_color", accent_col)
		btn.add_theme_color_override("icon_normal_color", muted_col)
		btn.add_theme_color_override("icon_hover_color", font_col)
		btn.add_theme_color_override("icon_pressed_color", accent_col)
		btn.add_theme_color_override("icon_hover_pressed_color", accent_col)

	if _dock_scroll_shadow and is_instance_valid(_dock_scroll_shadow):
		var grad := Gradient.new()
		var top_alpha := 0.20 if is_light else 0.34
		var mid_alpha := 0.06 if is_light else 0.11
		grad.set_color(0, Color(0.0, 0.0, 0.0, top_alpha))
		grad.add_point(0.42, Color(0.0, 0.0, 0.0, mid_alpha))
		grad.set_color(grad.get_point_count() - 1, Color(0.0, 0.0, 0.0, 0.0))
		var gtex := GradientTexture2D.new()
		gtex.gradient = grad
		gtex.width = 4
		gtex.height = 16
		gtex.fill_from = Vector2(0.0, 0.0)
		gtex.fill_to = Vector2(0.0, 1.0)
		_dock_scroll_shadow.texture = gtex


func _on_dock_tab_scrolled(_val: float) -> void:
	_update_dock_scroll_shadow()


func _update_dock_scroll_shadow() -> void:
	if _dock_scroll_shadow == null or not is_instance_valid(_dock_scroll_shadow):
		return
	if main_tabs == null or not is_instance_valid(main_tabs):
		_dock_scroll_shadow.visible = false
		return
	var cur := main_tabs.get_current_tab_control()
	if cur is ScrollContainer:
		_dock_scroll_shadow.visible = (cur as ScrollContainer).scroll_vertical > 2
	else:
		_dock_scroll_shadow.visible = false


func _nav_icon_for_tab(ctrl: Control, base_title: String) -> Texture2D:
	if ctrl == paint_tab or base_title == "Materials" or base_title == "Paint":
		return _find_editor_icon(["CanvasItem", "Paint", "MaterialPreviewSphere", "ShaderMaterial"])
	if ctrl == entity_tab or base_title == "Objects" or base_title == "Entities":
		return _find_editor_icon(["Node3D", "PackedScene", "Object"])
	if ctrl == manage_tab or base_title == "Level" or base_title == "Manage":
		return _find_editor_icon(["GridMap", "World3D", "MainPlay"])
	return _find_editor_icon(["Tools", "Edit"])


func _on_tab_bar_changed(tab_index: int) -> void:
	if _syncing_tab_bar or main_tabs == null or not is_instance_valid(main_tabs):
		return
	if tab_index >= 0 and tab_index < main_tabs.get_tab_count() and main_tabs.current_tab != tab_index:
		_syncing_tab_bar = true
		main_tabs.current_tab = tab_index
		_syncing_tab_bar = false
	for i in range(_nav_buttons.size()):
		var btn := _nav_buttons[i]
		if btn and is_instance_valid(btn):
			btn.set_pressed_no_signal(i == tab_index)
	_update_dock_scroll_shadow()


func _rebuild_tab_bar(hit_counts: Dictionary = {}) -> void:
	if main_tabs == null or not is_instance_valid(main_tabs):
		return
	_syncing_tab_bar = true
	if _tab_bar and is_instance_valid(_tab_bar):
		_tab_bar.clear_tabs()
	if _nav_bar and is_instance_valid(_nav_bar):
		for child in _nav_bar.get_children():
			_nav_bar.remove_child(child)
			child.queue_free()
	_nav_buttons.clear()
	var cur := main_tabs.current_tab
	for i in range(main_tabs.get_tab_count()):
		var ctrl := main_tabs.get_tab_control(i)
		var base_title := main_tabs.get_tab_title(i)
		var label := HFTranslationType.t(base_title)
		var cnt := int(hit_counts.get(ctrl, 0))
		if cnt > 0:
			label = "%s (%d)" % [label, cnt]
		if _tab_bar and is_instance_valid(_tab_bar):
			_tab_bar.add_tab(label)
		if _nav_bar and is_instance_valid(_nav_bar):
			var btn := Button.new()
			btn.text = label
			btn.icon = _nav_icon_for_tab(ctrl, base_title)
			btn.flat = false
			btn.theme_type_variation = "FlatButton"
			btn.toggle_mode = true
			btn.focus_mode = Control.FOCUS_NONE
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			btn.custom_minimum_size.y = 28
			btn.add_theme_constant_override("icon_max_width", 15)
			btn.add_theme_constant_override("h_separation", 5)
			btn.button_pressed = (i == cur)
			btn.pressed.connect(_on_tab_bar_changed.bind(i))
			_nav_bar.add_child(btn)
			_nav_buttons.append(btn)
	if _tab_bar and is_instance_valid(_tab_bar) and cur >= 0 and cur < _tab_bar.tab_count:
		_tab_bar.current_tab = cur
	_style_dock_tab_bar()
	_syncing_tab_bar = false
	_update_dock_scroll_shadow()


var _search_highlights: Array[Dictionary] = []


func _clear_search_highlights() -> void:
	for rec in _search_highlights:
		var ctrl = rec.get("node")
		if not (ctrl is Control) or not is_instance_valid(ctrl):
			continue
		var c := ctrl as Control
		if bool(rec.get("had_font_col", false)):
			c.add_theme_color_override("font_color", rec["prev_font_col"])
		else:
			c.remove_theme_color_override("font_color")
		c.self_modulate = rec.get("prev_mod", Color.WHITE)
	_search_highlights.clear()


func _highlight_matching_controls(root_node: Node, q: String, accent: Color, first_hit_out: Array) -> void:
	if root_node == null or not is_instance_valid(root_node):
		return
	if root_node is Control and not (root_node as Control).visible:
		return
	var text_val := ""
	if root_node is Label:
		text_val = (root_node as Label).text
	elif root_node is Button:
		text_val = (root_node as Button).text
	if root_node is Control:
		var tip := (root_node as Control).tooltip_text
		var combined := (text_val + " " + tip).to_lower()
		if (text_val != "" or tip != "") and combined.contains(q):
			var c := root_node as Control
			var had_fc := c.has_theme_color_override("font_color")
			var prev_fc := c.get_theme_color("font_color") if had_fc else Color.WHITE
			_search_highlights.append({
				"node": c,
				"had_font_col": had_fc,
				"prev_font_col": prev_fc,
				"prev_mod": c.self_modulate,
			})
			c.add_theme_color_override("font_color", accent)
			if c is Button:
				c.self_modulate = accent.lerp(Color.WHITE, 0.35)
			if first_hit_out.is_empty():
				first_hit_out.append(c)
	for ch in root_node.get_children():
		_highlight_matching_controls(ch, q, accent, first_hit_out)


func _collect_collapsible_sections(root: Node, out: Array) -> void:
	if root == null or not is_instance_valid(root):
		return
	for ch in root.get_children():
		if ch is HFCollapsibleSection:
			out.append(ch)
		_collect_collapsible_sections(ch, out)


func _expand_ancestor_sections(node: Node) -> void:
	var p := node.get_parent() if node else null
	while p != null:
		if p is HFCollapsibleSection:
			(p as Control).visible = true
			if p.has_method("set_expanded"):
				p.set_expanded(true)
		p = p.get_parent()


func _on_dock_search_changed(query: String) -> void:
	var q := query.strip_edges().to_lower()
	_clear_search_highlights()
	var tab_specs := [
		[paint_tab, "Materials"],
		[entity_tab, "Objects"],
		[manage_tab, "Level"],
		[object_browser, "Objects"],
		[brush_tab, "Build"],
	]
	if q.is_empty():
		var all_secs: Array = []
		for pair in tab_specs:
			_collect_collapsible_sections(pair[0], all_secs)
		for sec in all_secs:
			if sec is Control:
				(sec as Control).visible = bool(_pre_search_visible.get(sec, true))
		for sec in _pre_search_expanded:
			if sec and is_instance_valid(sec) and sec.has_method("set_expanded"):
				sec.set_expanded(bool(_pre_search_expanded[sec]))
		_pre_search_expanded.clear()
		_pre_search_visible.clear()
		_rebuild_tab_bar()
		return

	if _pre_search_expanded.is_empty():
		var snap_secs: Array = []
		for pair in tab_specs:
			_collect_collapsible_sections(pair[0], snap_secs)
		for sec in snap_secs:
			if sec.has_method("is_expanded"):
				_pre_search_expanded[sec] = sec.is_expanded()
			if sec is Control:
				_pre_search_visible[sec] = (sec as Control).visible

	var hit_counts := {}
	var accent_col := HFThemeUtils.accent(editor_base_control)
	var cur_tab_ctrl := main_tabs.get_current_tab_control() if (main_tabs and is_instance_valid(main_tabs)) else null
	var first_hit: Array = []
	for pair in tab_specs:
		var tab_ctrl: Control = pair[0]
		if not (tab_ctrl and is_instance_valid(tab_ctrl)):
			continue
		var hits := 0
		var secs: Array = []
		_collect_collapsible_sections(tab_ctrl, secs)
		for sec in secs:
			var matched := _section_matches_query(sec, q)
			if sec is Control:
				(sec as Control).visible = matched
			if matched:
				hits += 1
				if sec.has_method("set_expanded"):
					sec.set_expanded(true)
				_expand_ancestor_sections(sec)
				var hit_ref := first_hit if (tab_ctrl == cur_tab_ctrl or cur_tab_ctrl == null) else []
				_highlight_matching_controls(sec, q, accent_col, hit_ref)
		hit_counts[tab_ctrl] = int(hit_counts.get(tab_ctrl, 0)) + hits
	if not first_hit.is_empty() and is_instance_valid(first_hit[0]):
		var scroller: Node = first_hit[0]
		while scroller != null and not (scroller is ScrollContainer):
			scroller = scroller.get_parent()
		if scroller is ScrollContainer:
			(scroller as ScrollContainer).call_deferred("ensure_control_visible", first_hit[0])
	_rebuild_tab_bar(hit_counts)


func _setup_category_headers() -> void:
	# V3 flat nested layout omits legacy full-width grey category banners.
	return


func _insert_category_before(
	container: VBoxContainer,
	target_section_key: String,
	title_key: String,
	icon_names: Array,
	section_keys: Array
) -> void:
	var sec := _all_sections.get(target_section_key) as Node
	if sec == null or sec.get_parent() != container:
		return
	var header := _make_inspector_category(title_key, icon_names, section_keys)
	container.add_child(header)
	container.move_child(header, sec.get_index())
	_category_headers.append(header)


func _make_inspector_category(title_key: String, icon_names: Array, section_keys: Array) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pc.set_meta("hf_cat_title", title_key)
	pc.set_meta("hf_cat_icons", icon_names)
	pc.set_meta("hf_cat_sections", section_keys)
	var hbox := HBoxContainer.new()
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	hbox.add_theme_constant_override("separation", 6)
	pc.add_child(hbox)
	var icon_rect := TextureRect.new()
	icon_rect.name = "CatIcon"
	icon_rect.custom_minimum_size = Vector2(14, 14)
	icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	hbox.add_child(icon_rect)
	var lbl := Label.new()
	lbl.name = "CatLabel"
	lbl.text = HFTranslationType.t(title_key)
	hbox.add_child(lbl)
	return pc


func _refresh_category_headers() -> void:
	var base := editor_base_control
	var font_col := HFEditorTheme.get_editor_color(base, self, "font_color", Color(0.85, 0.85, 0.85))
	var resolved_cat := HFEditorTheme.resolve_stylebox(base, "bg", "EditorInspectorCategory")
	var cat_bg: StyleBox = resolved_cat.duplicate() if resolved_cat != null else null
	if cat_bg == null:
		var fb := StyleBoxFlat.new()
		fb.bg_color = Color(font_col.r, font_col.g, font_col.b, 0.10)
		fb.set_corner_radius_all(HFEditorTheme.get_button_corner_radius(base, self, 4))
		cat_bg = fb
	if cat_bg:
		cat_bg.content_margin_left = 6
		cat_bg.content_margin_right = 6
		cat_bg.content_margin_top = 1
		cat_bg.content_margin_bottom = 1
	for pc in _category_headers:
		if not (pc is PanelContainer and is_instance_valid(pc)):
			continue
		(pc as PanelContainer).add_theme_stylebox_override("panel", cat_bg)
		var icon_names: Array = pc.get_meta("hf_cat_icons", [])
		var icon_rect := (pc as Node).find_child("CatIcon", true, false) as TextureRect
		if icon_rect:
			var ic := _find_editor_icon(icon_names)
			icon_rect.texture = ic
			icon_rect.visible = ic != null
			icon_rect.modulate = Color(font_col.r, font_col.g, font_col.b, 0.85)
		var lbl := (pc as Node).find_child("CatLabel", true, false) as Label
		if lbl:
			lbl.text = HFTranslationType.t(str(pc.get_meta("hf_cat_title", "")))
			if base and base.has_theme_font("bold", "EditorFonts"):
				lbl.add_theme_font_override("font", base.get_theme_font("bold", "EditorFonts"))


func _section_matches_query(sec: Node, q: String) -> bool:
	if sec == null:
		return false
	if sec.has_method("get_section_key"):
		var raw_key := str(sec.get_section_key())
		if (raw_key + " " + HFTranslationType.t(raw_key)).to_lower().contains(q):
			return true
	if sec.has_method("get_search_haystack"):
		if str(sec.get_search_haystack()).contains(q):
			return true
	return _subtree_matches_query(sec, q)


func _subtree_matches_query(node: Node, q: String) -> bool:
	if node is Control:
		var tip := (node as Control).tooltip_text
		if tip != "" and (tip + " " + HFTranslationType.t(tip)).to_lower().contains(q):
			return true
	if node is Label or node is Button or node is RichTextLabel:
		var raw := str(node.get("text"))
		if raw != "" and (raw + " " + HFTranslationType.t(raw)).to_lower().contains(q):
			return true
	for child in node.get_children():
		if _subtree_matches_query(child, q):
			return true
	return false
