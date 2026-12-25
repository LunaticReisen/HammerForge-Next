@tool
class_name HFPluginHud
extends RefCounted

const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
## HUD and mode banner extracted from plugin.gd, and the command state handed to
## the context toolbar and the palette.

const HFInputStateType = preload("input_state.gd")
# Preloaded under their global names so the script parses before Godot has
# registered the global classes, as on a fresh clone.
@warning_ignore_start("shadowed_global_identifier")
const HFPluginCommands = preload("plugin_commands.gd")
const HFPluginOverlays = preload("plugin_overlays.gd")
const HFPluginPointerTools = preload("plugin_pointer_tools.gd")
const HFNumberFormat = preload("hf_number_format.gd")
const HFSizeLabels = preload("hf_size_labels.gd")
const HFPluginTextureKeysType = preload("plugin_texture_keys.gd")
const HFShortcutOverlayType = preload("ui/hf_shortcut_overlay.gd")
@warning_ignore_restore("shadowed_global_identifier")


## "Snap off" or "Snap on", whichever the drag under way now does, while the
## invert key is held in it (#1431); "" otherwise.
static func drag_snap_text(plugin: Object, root: Node) -> String:
	var snap = root.get("snap_system") if root else null
	if snap == null or not snap.invert_held:
		return ""
	var dragging: bool = (
		(root.input_state != null and root.input_state.is_dragging())
		or plugin.get("_vertex_drag_active") == true
		or (plugin.has_method("_brush_gizmo_action_active") and plugin._brush_gizmo_action_active())
	)
	if not dragging:
		return ""
	return "Snap on" if snap.drag_grid_on() else "Snap off"


## Rebuild the HUD when the snap line it shows is no longer the one it should,
## so the line comes and goes with the key and the drag, not only with motion.
static func refresh_drag_snap(plugin: Object, root: Node) -> void:
	var hud = plugin.get("hud")
	if hud == null or not hud.has_method("shown_drag_snap"):
		return
	if hud.shown_drag_snap() != drag_snap_text(plugin, root):
		update_hud_context(plugin)


## How long the HUD shows where the last arrow press moved the selection.
const NUDGE_READOUT_MSEC := 1500


static func update_hud_context(plugin: Object) -> void:
	if plugin == null:
		return
	var hud = plugin.get("hud")
	var dock = plugin.get("dock")
	var ctx := {}
	var tool_id_ctx = dock.get_tool() if dock else 0
	ctx["tool"] = tool_id_ctx
	ctx["paint_mode"] = dock.is_paint_mode_enabled() if dock else false
	ctx["paint_target"] = dock.get_paint_target() if dock else 0
	# X-ray only changes the face marquee, so the HUD names it in Face Select.
	ctx["face_xray"] = (
		dock != null and dock.is_face_select_mode_enabled() and dock.is_face_xray_enabled()
	)
	var vp_shading = plugin.get("_viewport_shading")
	ctx["viewport_xray"] = vp_shading != null and bool(vp_shading.get("xray_enabled"))
	ctx["viewport_wireframe"] = vp_shading != null and bool(vp_shading.get("wireframe_enabled"))
	ctx["viewport_wireframe_overlay"] = vp_shading != null and bool(vp_shading.get("wireframe_overlay_enabled"))
	ctx["texture_keys"] = PackedStringArray()
	ctx["mode"] = 0
	ctx["axis_lock"] = 0
	ctx["external_tool_name"] = ""
	ctx["external_shortcuts"] = PackedStringArray()
	var root = plugin.active_root if plugin.active_root else plugin._get_level_root()
	_follow_cursor_size(plugin, root)
	if root and root.input_state:
		ctx["mode"] = root.input_state.mode
		ctx["axis_lock"] = root.input_state.axis_lock
	# What the arrows do to the picked faces' textures, with the steps (#1728).
	if root and HFPluginTextureKeysType.active(plugin, root):
		ctx["texture_keys"] = HFPluginTextureKeysType.hud_lines(root)
	# Where the last arrow press went, for a moment after it (#1716).
	var readout = plugin.get("_nudge_readout")
	if readout is Array and readout.size() == 2:
		if Time.get_ticks_msec() - int(readout[1]) < NUDGE_READOUT_MSEC:
			ctx["nudge"] = str(readout[0])
	ctx["current_visgroup"] = (
		root.visgroup_system.get_current_visgroup() if root and root.get("visgroup_system") else ""
	)
	# The count Ctrl+wheel steps, for a shape with Sides (#1891).
	ctx["draw_sides"] = dock.wheel_sides() if dock else 0
	# Update dock mode indicator banner
	if dock:
		var mode_name := "Draw"
		var registry = plugin.get("_tool_registry")
		var active_external = registry.get_active_tool() if registry else null
		if active_external and registry.has_active_external_tool():
			mode_name = active_external.tool_name()
			ctx["external_tool_name"] = mode_name
			ctx["external_shortcuts"] = active_external.get_shortcut_hud_lines()
		elif plugin._vertex_mode:
			mode_name = "Vertex"
		elif ctx.get("paint_mode", false):
			mode_name = "Paint"
		else:
			match tool_id_ctx:
				1:
					mode_name = "Select"
				2:
					mode_name = "Extrude ▲"
				3:
					mode_name = "Extrude ▼"
		var stage_hint := ""
		if root and root.input_state:
			if root.input_state.is_drag_base():
				var dims = root.input_state.get_drag_display_dimensions()
				var dim_str = HFInputStateType.format_dimensions(dims, root.grid_snap)
				stage_hint = "Step 1/2: Draw base"
				if dim_str != "":
					stage_hint += " — " + dim_str
			elif root.input_state.is_drag_height():
				var height_dims = root.input_state.get_drag_display_dimensions()
				var height_str = HFInputStateType.format_dimensions(height_dims, root.grid_snap)
				stage_hint = "Step 2/2: Set height"
				if height_str != "":
					stage_hint += " — " + height_str
			elif root.input_state.is_extruding():
				stage_hint = "Extruding..."
				var tool = root.get("extrude_tool")
				if tool != null and tool.pushing:
					stage_hint = "Moving the face"
					if tool.push_note != "":
						stage_hint += " — " + tool.push_note
			elif root.input_state.is_surface_painting():
				stage_hint = "Painting..."
		if (
			ctx.get("paint_mode", false)
			and int(ctx.get("paint_target", 0)) == 0
			and root
			and root.get("paint_tool")
		):
			var paint_status: String = root.paint_tool.get_stroke_hud_text()
			if paint_status.is_empty():
				paint_status = root.paint_tool.get_hover_hud_text()
			if not paint_status.is_empty():
				stage_hint = paint_status
		# An armed pick is a mode with no tool of its own, so the banner says so.
		if plugin._pivot_pick_armed:
			stage_hint = "Pick Pivot: click a vertex, edge or face. Esc cancels"
		if plugin.has_method("is_loop_cut_tool_active") and bool(plugin.is_loop_cut_tool_active()):
			mode_name = "Loop Cut"
			stage_hint = plugin._loop_cut_tool.get_hud_status()
		elif plugin.has_method("is_bevel_tool_active") and bool(plugin.is_bevel_tool_active()):
			mode_name = "Bevel"
			stage_hint = plugin._bevel_tool.get_hud_status()
		elif plugin.has_method("is_knife_tool_active") and bool(plugin.is_knife_tool_active()):
			mode_name = "Knife"
			stage_hint = plugin._knife_tool.get_hud_status()
		var num_display := ""
		if plugin.numeric_buffer.length() > 0:
			num_display = plugin.numeric_buffer
		dock.set_mode_indicator(mode_name, stage_hint, num_display)
	# Clear stale face hover highlight when not in extrude mode
	if root and tool_id_ctx != 2 and tool_id_ctx != 3:
		if root.has_method("clear_face_hover_highlight"):
			root.clear_face_hover_highlight()
	# And the Draw preview with a tool change, a drag starting or its switch (#1400).
	if root and not HFPluginPointerTools.draw_hover_wanted(plugin, root):
		HFPluginPointerTools.clear_draw_hover(root)
	if plugin.numeric_buffer.length() > 0:
		ctx["numeric"] = plugin.numeric_buffer
	ctx["drag_snap"] = drag_snap_text(plugin, root)
	ctx["vertex_mode"] = bool(plugin.get("_vertex_mode"))
	var vs_obj = root.get("vertex_system") if root else null
	var vs_sub: Variant = vs_obj.get("sub_mode") if vs_obj != null else 0
	ctx["vertex_sub_mode"] = int(vs_sub) if vs_sub != null else 0
	ctx["face_select_mode"] = dock != null and dock.is_face_select_mode_enabled()
	ctx["knife_active"] = plugin.has_method("is_knife_tool_active") and bool(plugin.is_knife_tool_active())
	var kt = plugin.get("_knife_tool")
	ctx["knife_through"] = (kt != null and kt.get("cut_through") == true)
	var bt_hud = plugin.get("_blend_paint_tool")
	ctx["blend_paint_active"] = bt_hud != null and bt_hud.get("active") == true
	ctx["bevel_active"] = plugin.has_method("is_bevel_tool_active") and bool(plugin.is_bevel_tool_active())
	ctx["loop_cut_active"] = plugin.has_method("is_loop_cut_tool_active") and bool(plugin.is_loop_cut_tool_active())
	var km_hud = plugin.get("_keymap")
	var hud_key_str := "F2"
	if km_hud != null and km_hud.has_method("get_display_string"):
		var ks := str(km_hud.get_display_string("toggle_shortcut_hud"))
		if ks != "":
			hud_key_str = ks
	ctx["hud_toggle_key"] = hud_key_str
	if hud and hud.has_method("update_context"):
		hud.update_context(ctx)
	var banner = plugin.get("_mode_banner")
	if banner != null and is_instance_valid(banner) and banner.has_method("flash_mode"):
		var desc := HFShortcutOverlayType.mode_descriptor(ctx)
		banner.flash_mode(str(desc["key"]), HFTranslationType.t(str(desc["title"])), desc["color"])
	# Feed grid snap to HUD indicator and bottom context island
	if root:
		var axis: int = root.grid_system.effective_grid_axis()
		var turn: float = root.grid_system.turn_degrees if root.grid_system.is_turned() else 0.0
		var axis_name: String = ["X", "Y", "Z"][axis - 1]
		var plane_origin: float = root.grid_plane_origin[axis - 1]
		if hud and hud.has_method("update_grid_snap"):
			hud.update_grid_snap(root.grid_snap, axis_name, plane_origin, turn)
		if plugin._context_toolbar and plugin._context_toolbar.has_method("update_grid_info"):
			plugin._context_toolbar.update_grid_info(root.grid_snap, axis_name, plane_origin)
		# Keep dot grid visibility/tint aligned immediately on mode/tool switches.
		var grid_ctx = root.get("grid_system")
		if grid_ctx != null and grid_ctx.has_method("set_context_visual"):
			var d = plugin.get("dock")
			var face_m: bool = d != null and d.is_face_select_mode_enabled()
			var paint_m: bool = d != null and d.is_paint_mode_enabled() and not face_m
			var vert_m: bool = plugin.get("_vertex_mode") == true and not face_m
			var blend_t = plugin.get("_blend_paint_tool")
			var blend_m: bool = blend_t != null and blend_t.get("active") == true
			var reg_ctx = plugin.get("_tool_registry")
			var has_ext: bool = reg_ctx != null and reg_ctx.has_active_external_tool()
			var is_draw: bool = not face_m and not vert_m and not paint_m and not blend_m and (tool_id_ctx == 0 or has_ext)
			var is_edit: bool = (vert_m or face_m) and not blend_m
			var is_drag: bool = root.get("input_state") != null and root.input_state.is_dragging()
			var prefs_ctx = plugin.get("_user_prefs")
			var always_dot: bool = (
				bool(prefs_ctx.get_pref("dot_grid_always_on", true))
				if prefs_ctx != null and prefs_ctx.has_method("get_pref")
				else true
			)
			var dot_on: bool = (is_draw and (always_dot or is_drag)) or (is_edit and (
				is_drag
				or plugin.get("_vertex_drag_active") == true
				or (root.get("vertex_system") != null and root.vertex_system.has_method("is_dragging") and bool(root.vertex_system.is_dragging()))
				or (root.get("extrude_tool") != null and root.extrude_tool.get("active") == true and root.extrude_tool.get("modal_active") == true)
				or (plugin.has_method("is_inset_tool_active") and bool(plugin.is_inset_tool_active()))
			))
			var dot_tint: Color = grid_ctx.DOT_COLOR_EDIT
			if is_draw:
				var is_cut_op := false
				if is_drag:
					is_cut_op = int(root.input_state.drag_operation) == CSGShape3D.OPERATION_SUBTRACTION
				elif d != null and d.has_method("get_operation"):
					is_cut_op = int(d.get_operation()) == CSGShape3D.OPERATION_SUBTRACTION
				dot_tint = grid_ctx.DOT_COLOR_CUT if is_cut_op else grid_ctx.DOT_COLOR_SOLID
			grid_ctx.set_context_visual(dot_on, dot_tint)
			var snap_ctx = root.get("snap_system")
			if snap_ctx != null and snap_ctx.has_method("set_smart_guide_context") and not (is_draw or is_edit):
				snap_ctx.set_smart_guide_context(false)
	# Update context toolbar and hotkey palette state
	update_context_toolbar_state(plugin, root, tool_id_ctx)


static func update_context_toolbar_state(plugin: Object, root: Node, tool_id: int) -> void:
	if plugin == null:
		return
	var left_rail = plugin.get("_build_left_rail")
	if not plugin._context_toolbar and not plugin._hotkey_palette and not left_rail:
		return
	var dock = plugin.get("dock")
	var state := HFPluginCommands.build_command_state(plugin, root, tool_id)
	if plugin.has_method("is_object_stamp_active") and plugin.is_object_stamp_active():
		var opts: Dictionary = plugin.get_object_stamp_options()
		var sdata: Dictionary = plugin._stamp_object_data
		state["object_stamp_active"] = true
		state["object_stamp_label"] = str(sdata.get("display_name", sdata.get("entity_id", "Object")))
		state["object_stamp_continuous"] = bool(opts.get("continuous", true))
		state["object_stamp_align"] = bool(opts.get("align_normal", false))
		state["object_stamp_random_yaw"] = bool(opts.get("random_yaw", false))
		state["object_stamp_yaw"] = float(opts.get("yaw_deg", 0.0))
	if left_rail and is_instance_valid(left_rail) and left_rail.has_method("sync_state"):
		left_rail.sync_state(state)
	if plugin._context_toolbar:
		plugin._context_toolbar.update_state(state)
		# Feed the favourites to the strip a face or a brush selection shows
		var selected := int(state.get("face_count", 0)) + int(state.get("brush_count", 0))
		if selected > 0 and dock and dock.material_browser:
			plugin._context_toolbar.set_favorite_materials(
				dock.material_browser.get_favorite_infos()
			)
		# Placed only on the viewport's draw-over, the toolbar kept the old
		# context's width after a selection made in the Scene dock, which gives
		# the viewport nothing to redraw for, and its new buttons wrapped into a
		# column down the viewport (#1375).
		HFPluginOverlays.refresh_viewport_overlay_placement(plugin)
	if plugin._hotkey_palette and plugin._hotkey_palette.visible:
		var palette_state := state.duplicate()
		palette_state["tool"] = plugin.hotkey_palette_tool_context(tool_id, plugin._vertex_mode)
		plugin._hotkey_palette.update_state(palette_state)


# ---------------------------------------------------------------------------
# Size at the cursor (#1402)
# ---------------------------------------------------------------------------


## What the label beside the cursor says: the size the banner shows during a Draw
## drag, the depth during an Extrude, with a typed number in brackets as the
## banner has it. "" with no drag, or with the Size at cursor switch off.
static func cursor_size_text(plugin: Object, root: Node) -> String:
	if plugin == null or root == null or not is_instance_valid(root):
		return ""
	var input_state = root.get("input_state")
	if input_state == null:
		return ""
	var prefs = plugin.get("_user_prefs")
	if prefs != null and not bool(prefs.get_pref("size_at_cursor", true)):
		return ""
	var text := ""
	if input_state.is_dragging():
		text = HFInputStateType.format_dimensions(input_state.get_drag_display_dimensions(), root.grid_snap)
	elif input_state.is_extruding() and root.get("extrude_tool") != null:
		text = HFTranslationType.t("Depth %s") % HFNumberFormat.number(root.extrude_tool.get_height(), root.grid_snap)
		if root.extrude_tool.pushing:
			text = HFTranslationType.t("Face %s") % HFNumberFormat.number(root.extrude_tool.get_height(), root.grid_snap)
	if text.is_empty():
		return ""
	var typed: String = plugin.get("numeric_buffer")
	if typed.contains(",") and input_state.is_drag_base():
		return typed_fields_text(input_state.get_drag_display_dimensions(), typed, root.grid_snap)
	if not typed.is_empty():
		text += "  [%s]" % typed
	return text


## Width, depth and height of a base being typed as `6,4,3` (#1693), each the
## typed value or the drag's, with the one being typed in brackets.
static func typed_fields_text(dims: Vector3, typed: String, step: float) -> String:
	var parts := typed.split(",")
	var labels := ["W", "D", "H"]
	var shown := [dims.x, dims.z, dims.y]
	var out := PackedStringArray()
	for i in 3:
		var value := parts[i] if i < parts.size() else ""
		var text := value if value != "" else HFNumberFormat.number(float(shown[i]), step)
		if i == parts.size() - 1:
			text = "[%s]" % value
		out.append("%s %s" % [labels[i], text])
	return "  ".join(out)


## Draw the size beside the cursor on the viewport Godot is drawing, when it is
## the one the pointer is in. A split layout draws every viewport.
static func draw_cursor_size(plugin: Object, viewport_control: Control) -> void:
	if plugin == null or viewport_control == null or not is_instance_valid(viewport_control):
		return
	var root = plugin.active_root if plugin.active_root else plugin._get_level_root()
	var text := cursor_size_text(plugin, root)
	if text.is_empty():
		return
	var local_mouse := viewport_control.get_local_mouse_position()
	if not Rect2(Vector2.ZERO, viewport_control.size).has_point(local_mouse):
		return
	HFSizeLabels.draw_2d(viewport_control, plugin.last_3d_mouse_pos, text)


## Every pointer move in a drag and every typed digit comes through the HUD
## update, so the label is redrawn from here, and once more when it goes.
static func _follow_cursor_size(plugin: Object, root: Node) -> void:
	var text := cursor_size_text(plugin, root)
	if text.is_empty() and str(plugin.get("_cursor_size_text")).is_empty():
		return
	plugin.set("_cursor_size_text", text)
	plugin.update_overlays()
