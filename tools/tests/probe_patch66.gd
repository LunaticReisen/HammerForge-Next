@tool
extends SceneTree
## Patch 66 regression probe (v0.3.5-pre-alpha, AME-183):
## - HFBuildLeftRail exposes a flat, compact, draggable, resizable V8.1 Structure Generator card
## - No nested HFCollapsibleSection wrapping the card content; low-frequency options collapse into sub-band
## - Core fields sit in a 2-column GridContainer with fixed 46px right-aligned labels
## - Numeric spin controls use soft max_value with allow_greater = true (never 4096 runaway drags)
## - Preset Save/Delete buttons are fixed 26x26 icon/fallback buttons
## - Custom ghost origin & yaw rotation update create_placement(dock)
## - is_point_over_interactive_ui() covers open Structure card
## - _structure_preview_wanted() tracks live is_visible_in_tree() state on open/close
## - HFGeneratorSystem builds stairs, arch, spiral_stairs, and door_frame (with cutter)
## - HFStairsBuilder.summary() returns a valid summary string
## - HFFaceSelectionOverlay default orange fill alpha softened to 0.10

const HFBuildLeftRailScript = preload("res://addons/hammerforge/ui/hf_build_left_rail.gd")
const HFBrushHandlerScript = preload("res://addons/hammerforge/dock_brush_handler.gd")
const HFGeneratorSystemScript = preload("res://addons/hammerforge/systems/hf_generator_system.gd")
const HFStairsBuilderScript = preload("res://addons/hammerforge/hf_stairs_builder.gd")
const HFCollapsibleSectionScript = preload("res://addons/hammerforge/ui/collapsible_section.gd")
const LevelRootScript = preload("res://addons/hammerforge/level_root.gd")
const DockScene = preload("res://addons/hammerforge/dock.tscn")

var _pass := 0
var _fail := 0


func _check(cond: bool, msg: String) -> void:
	if cond:
		_pass += 1
		print("[PASS] ", msg)
	else:
		_fail += 1
		print("[FAIL] ", msg)


func _init() -> void:
	call_deferred("_run")


class _FakePlugin:
	extends RefCounted
	var dock: Object = null
	var _vertex_mode := false
	var active_root: Node = null
	var last_3d_camera: Camera3D = null
	func _get_level_root() -> Node:
		return active_root


func _run() -> void:
	var host := Control.new()
	host.size = Vector2(1280, 720)
	get_root().add_child(host)

	var dock: Control = DockScene.instantiate()
	host.add_child(dock)
	await process_frame

	var plugin := _FakePlugin.new()
	plugin.dock = dock

	var rail: Control = HFBuildLeftRailScript.new()
	host.add_child(rail)
	rail.setup(plugin, null)
	dock._build_sidebar = rail
	var content: Control = dock.detach_build_tab()
	rail.attach_content(content)
	await process_frame

	_check(rail._struct_btn != null and is_instance_valid(rail._struct_btn), "Left rail has _struct_btn")
	_check(rail._struct_popup != null and is_instance_valid(rail._struct_popup), "Left rail has _struct_popup")
	_check(rail._struct_header.mouse_default_cursor_shape == Control.CURSOR_MOVE, "Header is draggable (CURSOR_MOVE)")
	_check(rail._struct_resize_grip != null and rail._struct_resize_grip.mouse_default_cursor_shape == Control.CURSOR_FDIAGSIZE, "Bottom-right resize grip present")
	_check(rail._struct_popup.get_parent() == rail and rail._popup_backdrop != rail._struct_popup.get_parent(), "Structure popup is non-modal (no fullscreen backdrop)")
	_check(rail.is_structure_section_hosted(dock._structure_section), "dock._structure_section content is hosted in Structure card")
	_check(not dock._structure_section.visible, "Original _structure_section stays hidden in ... popover")

	# Initially closed -> preview must NOT be wanted
	_check(not rail._struct_popup.visible, "Structure popup starts hidden")
	_check(not HFBrushHandlerScript._structure_preview_wanted(dock), "_structure_preview_wanted() is false while card closed")

	# Select mode must keep hosted structure section hidden in ... popover
	if dock.tool_select:
		dock.tool_select.button_pressed = true
	dock.sync_build_mode_visibility()
	_check(not dock._structure_section.visible, "Hosted _structure_section stays hidden in ... popover even in Select mode")
	var bvbox: Node = dock.brush_tab.get_node_or_null("BrushMargin/BrushVBox")
	_check(bvbox != null and bvbox.get_node_or_null("GridPosition") == null, "GridPosition is tucked out of BrushVBox into More build settings")
	var gp_row: Node = dock._advanced_build_section.get_content().get_node_or_null("GridPosition") if dock._advanced_build_section else null
	var gp_ok: bool = gp_row is GridContainer and (gp_row as GridContainer).columns == 2 and gp_row.get_child_count() == 4
	if gp_ok:
		for ch in gp_row.get_children():
			if ch is Button and ((ch as Button).clip_text or (ch as Button).text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING):
				gp_ok = false
	_check(gp_ok, "GridPosition is a 2-col GridContainer in More build settings with no text trimming")

	# Open card -> visible in tree, preview wanted, compact auto-fit height
	rail.open_structure_popover()
	await process_frame
	await process_frame
	_check(rail._struct_popup.visible, "open_structure_popover() shows floating card")
	_check(rail._struct_popup.get_parent() == host, "Open Structure card attaches to viewport overlay host")
	_check(dock.structure_fields_box.is_visible_in_tree(), "structure_fields_box is_visible_in_tree() when card open")
	_check(HFBrushHandlerScript._structure_preview_wanted(dock), "_structure_preview_wanted() is true when card open")
	_check(rail._struct_popup.size.x <= 340.0, "Default card width is compact (got %.1f; headless SpinBox fallback)" % rail._struct_popup.size.x)
	_check(rail._struct_popup.size.y < 360.0, "Auto-fit height for Arch is compact (got %.1f)" % rail._struct_popup.size.y)

	# Switch to Stairs: verify aligned 2-col GridContainer, collapsed Advanced sub-band, and soft spin ranges
	rail._select_structure_type("stairs")
	await process_frame
	await process_frame
	var core_grid := dock.structure_fields_box.get_child(0) as GridContainer
	_check(core_grid != null and core_grid.columns == 2, "Stairs core fields use 2-column GridContainer")
	var first_pair := core_grid.get_child(0) as HBoxContainer if core_grid and core_grid.get_child_count() > 0 else null
	var first_lbl := first_pair.get_child(0) as Label if first_pair else null
	_check(first_lbl != null and is_equal_approx(first_lbl.custom_minimum_size.x, 46.0), "Core label width is fixed at 46px")
	var adv_sec: Node = dock.structure_fields_box.get_node_or_null("StructureAdvancedSection")
	_check(adv_sec != null and adv_sec is HFCollapsibleSectionScript and not adv_sec.is_expanded(), "Stairs Advanced & Turn sub-band starts collapsed")
	_check(rail._struct_popup.size.y < 360.0, "Auto-fit height for Stairs (collapsed) is compact (got %.1f)" % rail._struct_popup.size.y)
	var width_spin := dock.structure_fields.get("width") as Range
	_check(width_spin != null and width_spin.max_value <= 32.0 and width_spin.allow_greater, "Stairs width uses soft max (%.1f) with allow_greater=true" % (width_spin.max_value if width_spin else -1.0))

	# Switch back to Arch
	rail._select_structure_type("arch")
	await process_frame
	_check(HFBrushHandlerScript.structure_type(dock) == "arch", "Quick-type switches back to 'arch'")

	# Interactive UI hit test
	var inside_pt: Vector2 = rail._struct_popup.position + Vector2(20, 20)
	var outside_pt := Vector2(900, 300)
	_check(rail.is_point_over_interactive_ui(inside_pt), "is_point_over_interactive_ui() true inside open Structure card")
	_check(not rail.is_point_over_interactive_ui(outside_pt), "is_point_over_interactive_ui() false in open 3D viewport")

	# Preset Save/Delete buttons fixed 26x26 with icon or fallback
	var sbtn: Button = dock.structure_preset_save_btn
	var dbtn: Button = dock.structure_preset_delete_btn
	_check(sbtn.custom_minimum_size == Vector2(26, 26) and (sbtn.icon != null or sbtn.text != ""), "Preset Save button is fixed 26x26 with icon/fallback")
	_check(dbtn.custom_minimum_size == Vector2(26, 26) and (dbtn.icon != null or dbtn.text != ""), "Preset Delete button is fixed 26x26 with icon/fallback")

	# Custom origin & 90-degree yaw rotation
	dock._structure_custom_origin = Vector3(4.0, 1.0, -3.0)
	dock._structure_custom_origin_set = true
	dock._structure_yaw_steps = 1
	var pl: Transform3D = HFBrushHandlerScript.create_placement(dock)
	_check(is_equal_approx(pl.origin.x, 4.0) and is_equal_approx(pl.origin.z, -3.0), "create_placement() applies custom origin")
	_check(is_equal_approx(pl.basis.get_euler().y, -PI * 0.5), "create_placement() applies 90-deg yaw rotation")

	# Opening build popover closes structure popover
	rail.open_build_popover()
	await process_frame
	_check(not rail._struct_popup.visible, "open_build_popover() closes Structure card")
	rail.close_build_popover()

	# Re-open then close -> preview cleared & placing turned off
	rail.open_structure_popover()
	dock._structure_placing = true
	await process_frame
	rail.close_structure_popover()
	await process_frame
	_check(not rail._struct_popup.visible, "close_structure_popover() hides card")
	_check(not dock._structure_placing, "close_structure_popover() disables placing mode")
	_check(not HFBrushHandlerScript._structure_preview_wanted(dock), "_structure_preview_wanted() returns false after close")

	# Verify core generators build faces cleanly + summary
	for t in ["stairs", "arch", "spiral_stairs", "door_frame"]:
		var defs: Dictionary = HFGeneratorSystemScript.default_settings(t)
		var faces: Array = HFGeneratorSystemScript.build_faces(t, defs)
		_check(faces.size() > 0, "Generator '%s' builds %d pieces" % [t, faces.size()])
	var door_cutters: PackedInt32Array = HFGeneratorSystemScript.cutter_pieces("door_frame", HFGeneratorSystemScript.default_settings("door_frame"))
	_check(door_cutters.size() > 0, "door_frame generator includes cutter piece(s)")
	_check(HFStairsBuilderScript.summary(HFStairsBuilderScript.default_settings()) != "", "HFStairsBuilder.summary() non-empty")
	var turn_ramp_cfg := HFStairsBuilderScript.default_settings()
	turn_ramp_cfg["turn"] = 1
	turn_ramp_cfg["collision"] = 1
	var turn_ramp_sum := HFStairsBuilderScript.summary(turn_ramp_cfg)
	_check(turn_ramp_sum.contains(",") or turn_ramp_sum.contains("，"), "HFStairsBuilder.summary() includes turn & ramp clauses")

	# Auto-grouping on structure creation
	var lvl: Node3D = LevelRootScript.new()
	get_root().add_child(lvl)
	await process_frame
	var cres = lvl.create_generator("stairs", HFStairsBuilderScript.default_settings(), Transform3D.IDENTITY, null)
	_check(cres != null and bool(cres.ok), "LevelRoot.create_generator('stairs') succeeded")
	var gnames := {}
	var stair_nodes: Array = []
	for child in lvl.draft_brushes_node.get_children():
		stair_nodes.append(child)
		gnames[str(lvl.visgroup_system.get_group_of(child))] = true
	_check(stair_nodes.size() == 8 and gnames.size() == 1 and not gnames.has(""), "All 8 stair brushes are auto-grouped together (%s)" % str(gnames.keys()))
	lvl.queue_free()
	await process_frame

	# Face fill alpha softened to 0.10
	var ov_txt := FileAccess.get_file_as_string("res://addons/hammerforge/hf_face_selection_overlay.gd")
	_check(ov_txt.contains("Color(1.0, 0.78, 0.20, 0.10)"), "Default face fill alpha softened to 0.10")

	# Objects module SplitContainer stays vertical in wide portrait dock, horizontal in landscape bottom dock
	var obj_box: SplitContainer = dock.detach_object_browser() as SplitContainer
	if obj_box:
		obj_box.size = Vector2(540.0, 700.0)
		obj_box.resized.emit()
		_check(obj_box.vertical == true, "Objects module stays vertical in 540x700 portrait dock")
		obj_box.size = Vector2(900.0, 260.0)
		obj_box.resized.emit()
		_check(obj_box.vertical == false, "Objects module switches horizontal in 900x260 bottom dock")

	host.queue_free()
	await process_frame
	print("=== probe_patch66: %d/%d PASS ===" % [_pass, _pass + _fail])
	quit(0 if _fail == 0 else 1)
