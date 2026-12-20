@tool
class_name HFMcpUiInspector
extends RefCounted
## Read-only editor UI and viewport diagnostic inspector for the MCP bridge.
##
## Used by `hf_audit_ui` and `hf_ui_screenshot` to inspect live editor Control
## state, workspace split persistence, Node3D tool mode buttons, subtract
## preview state, and capture cropped editor UI/viewport screenshots.

const HFMcpProtocol = preload("hf_mcp_protocol.gd")
const DraftBrush = preload("../brush_instance.gd")
const HFSubtractPreview = preload("../systems/hf_subtract_preview.gd")
const HFBakeSystem = preload("../systems/hf_bake_system.gd")

const VALID_TARGETS := [
	"editor",
	"dock",
	"main_workspace",
	"bottom_workspace",
	"console",
	"objects_props",
	"viewport_3d",
]

const MAX_TRUNCATION_WARNINGS := 30


static func audit(plugin: Object, root: Node, base_control: Control) -> Dictionary:
	var editor_available := Engine.is_editor_hint() and base_control != null
	var dock: Object = plugin.get("dock") if plugin != null else null
	return {
		"editor_available": editor_available,
		"workspaces": _audit_workspaces(plugin),
		"console": _audit_console(plugin),
		"objects_props": _audit_objects_props(dock),
		"node3d_modes": _audit_node3d_modes(plugin, base_control),
		"subtract_preview": _audit_subtract_preview(root),
		"ui_truncation_warnings": _scan_truncation_warnings(plugin, dock),
	}


static func _audit_workspaces(plugin: Object) -> Dictionary:
	var out := {
		"main": _inspect_workspace(plugin.get("_workspace") if plugin != null else null),
		"bottom": _inspect_workspace(plugin.get("_bottom_workspace") if plugin != null else null),
		"saved_prefs": {},
	}
	if plugin != null:
		var prefs: Object = plugin.get("_user_prefs")
		if prefs != null:
			var saved := {}
			if prefs.has_method("get_workspace_layout"):
				saved["main"] = prefs.call("get_workspace_layout")
			if prefs.has_method("get_bottom_workspace_layout"):
				saved["bottom"] = prefs.call("get_bottom_workspace_layout")
			out["saved_prefs"] = saved
	return out


static func _inspect_workspace(ws: Object) -> Dictionary:
	if ws == null or not is_instance_valid(ws):
		return {"present": false}
	var split_node = ws.get("_split")
	var pane_a = ws.get("_pane_a")
	var pane_b = ws.get("_pane_b")
	var pane_a_header_vis := false
	var pane_b_header_vis := false
	var card_a_border := -1
	var card_b_border := -1
	if pane_a != null and is_instance_valid(pane_a):
		var hb_a = pane_a.get("header_bg")
		if hb_a is Control:
			pane_a_header_vis = (hb_a as Control).visible
		card_a_border = _panel_border_width(pane_a.get("card_frame"))
	if pane_b != null and is_instance_valid(pane_b):
		var hb_b = pane_b.get("header_bg")
		if hb_b is Control:
			pane_b_header_vis = (hb_b as Control).visible
		card_b_border = _panel_border_width(pane_b.get("card_frame"))
	var split_offset := 0
	var split_autohide := -1
	if split_node is SplitContainer:
		var sc := split_node as SplitContainer
		split_offset = sc.split_offset
		split_autohide = sc.get_theme_constant("autohide")
	return {
		"present": true,
		"visible_in_tree": (ws as Control).is_visible_in_tree() if ws is Control else false,
		"split_mode": int(ws.get("_split_mode")) if ws.get("_split_mode") != null else 0,
		"pane_a_ids": Array(ws.get("_pane_a_ids")) if ws.get("_pane_a_ids") != null else [],
		"pane_b_ids": Array(ws.get("_pane_b_ids")) if ws.get("_pane_b_ids") != null else [],
		"active_a": str(ws.get("_active_a")) if ws.get("_active_a") != null else "",
		"active_b": str(ws.get("_active_b")) if ws.get("_active_b") != null else "",
		"split_offset": split_offset,
		"split_autohide": split_autohide,
		"auto_hide_single_header": bool(ws.get("auto_hide_single_header")),
		"pane_a_header_visible": pane_a_header_vis,
		"pane_b_header_visible": pane_b_header_vis,
		"card_a_border_width": card_a_border,
		"card_b_border_width": card_b_border,
	}


static func _panel_border_width(panel_ctrl) -> int:
	if not (panel_ctrl is Control):
		return -1
	var sb := (panel_ctrl as Control).get_theme_stylebox("panel")
	if sb is StyleBoxFlat:
		return (sb as StyleBoxFlat).border_width_left
	return 0


static func _audit_console(plugin: Object) -> Dictionary:
	var console = plugin.get("console_panel") if plugin != null else null
	if console == null or not is_instance_valid(console):
		return {"present": false}
	var tabs = console.get("_tabs")
	var current_tab_name := ""
	if tabs is TabContainer:
		var ctrl := (tabs as TabContainer).get_current_tab_control()
		if ctrl:
			current_tab_name = str(ctrl.name)
	var attention = console.get("_attention_only")
	var attention_visible := false
	var attention_parent := ""
	var attention_in_header := false
	if attention is Control and is_instance_valid(attention):
		var att_ctrl := attention as Control
		attention_visible = att_ctrl.visible
		var p := att_ctrl.get_parent()
		if p:
			attention_parent = "%s (%s)" % [str(p.name), p.get_class()]
			var recheck = console.get("_recheck_btn")
			if recheck is Node and (recheck as Node).get_parent() == p:
				attention_in_header = true
	return {
		"present": true,
		"visible_in_tree": (console as Control).is_visible_in_tree() if console is Control else false,
		"current_tab": current_tab_name,
		"attention_only_visible": attention_visible,
		"attention_only_parent": attention_parent,
		"attention_only_in_header": attention_in_header,
	}


static func _audit_objects_props(dock: Object) -> Dictionary:
	var selected_names: Array[String] = []
	if Engine.is_editor_hint():
		var sel := EditorInterface.get_selection()
		if sel:
			for n in sel.get_selected_nodes():
				if is_instance_valid(n):
					selected_names.append(str(n.name))
	if dock == null or not is_instance_valid(dock):
		return {"present": false, "selected_nodes": selected_names}

	var scroll = dock.get("_objects_props_scroll")
	var logic_insp = dock.get("object_logic_inspector")
	var ent_props = dock.get("_entity_props_section")
	var ent_io = dock.get("_entity_io_section")

	var scroll_panel_class := ""
	if scroll is Control:
		var sb := (scroll as Control).get_theme_stylebox("panel")
		if sb:
			scroll_panel_class = sb.get_class()

	var logic_labels: Array = []
	var logic_sliders: Array = []
	if logic_insp is Control and is_instance_valid(logic_insp):
		_collect_logic_controls(logic_insp as Control, logic_labels, logic_sliders)

	return {
		"present": true,
		"selected_nodes": selected_names,
		"props_scroll_visible": (scroll as Control).visible if scroll is Control else false,
		"props_scroll_panel_class": scroll_panel_class,
		"logic_inspector_visible": (logic_insp as Control).visible if logic_insp is Control else false,
		"entity_props_visible": (ent_props as Control).visible if ent_props is Control else false,
		"entity_io_visible": (ent_io as Control).visible if ent_io is Control else false,
		"logic_labels": logic_labels,
		"logic_sliders": logic_sliders,
	}


static func _collect_logic_controls(root_ctrl: Control, labels: Array, sliders: Array) -> void:
	var stack: Array[Node] = [root_ctrl]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Label:
			var lbl := node as Label
			if lbl.visible and not lbl.text.is_empty():
				var info := _measure_label(lbl)
				labels.append(info)
		elif node is SpinBox:
			var sb := node as SpinBox
			if sb.visible:
				sliders.append({
					"class": sb.get_class(),
					"value": sb.value,
					"min_value": sb.min_value,
					"max_value": sb.max_value,
					"allow_greater": sb.allow_greater,
					"allow_lesser": sb.allow_lesser,
					"hide_slider": bool(sb.get("hide_slider")),
				})
		for child in node.get_children():
			stack.append(child)


static func _measure_label(lbl: Label) -> Dictionary:
	var font: Font = lbl.get_theme_font("font")
	var font_size: int = lbl.get_theme_font_size("font_size")
	var text_w := 0.0
	if font:
		text_w = font.get_string_size(lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var avail_w := lbl.size.x
	var truncated := (
		avail_w > 4.0
		and lbl.autowrap_mode == TextServer.AUTOWRAP_OFF
		and text_w > avail_w + 2.0
	)
	return {
		"text": lbl.text,
		"width": snappedf(avail_w, 0.1),
		"text_width": snappedf(text_w, 0.1),
		"truncated": truncated,
	}


static func _audit_node3d_modes(plugin: Object, base_control: Control) -> Dictionary:
	if plugin == null or base_control == null:
		return {"found_node3d_editor": false}
	var script = plugin.get_script()
	if script == null:
		return {"found_node3d_editor": false}
	var n3d = script.call("_find_node3d_editor", base_control) if plugin.has_method("_find_node3d_editor") or script != null else null
	var btns: Array = []
	if n3d != null:
		var raw = script.call("_resolve_godot_3d_mode_buttons_in", n3d, base_control)
		if raw is Array:
			btns = raw
	var s_btn = btns[0] if btns.size() >= 1 else null
	var t_btn = btns[1] if btns.size() >= 2 else null
	return {
		"found_node3d_editor": n3d != null,
		"transform_btn": _button_info(t_btn),
		"select_btn": _button_info(s_btn),
		"preferred_mode": str(plugin.get("_preferred_godot_3d_mode")) if plugin.get("_preferred_godot_3d_mode") != null else "",
	}


static func _button_info(btn) -> Dictionary:
	if not (btn is BaseButton) or not is_instance_valid(btn):
		return {"found": false}
	var b := btn as BaseButton
	return {
		"found": true,
		"name": str(b.name),
		"tooltip": b.tooltip_text,
		"pressed": b.button_pressed,
		"visible": b.visible,
	}


static func _audit_subtract_preview(root: Node) -> Dictionary:
	if root == null or not is_instance_valid(root):
		return {"present": false}
	var preview = root.get("subtract_preview")
	var show_prop := bool(root.get("show_subtract_preview"))
	var preview_enabled := bool(preview.get("_enabled")) if preview != null else false
	var carved_cache: Dictionary = preview.get("_carved_cache") if preview != null and preview.get("_carved_cache") is Dictionary else {}
	var csg_scratch: Array = preview.get("_csg_scratch") if preview != null and preview.get("_csg_scratch") is Array else []
	var pending_queue: Array = preview.get("_pending_carve_queue") if preview != null and preview.get("_pending_carve_queue") is Array else []

	var sub_brushes: Array = []
	var sub_aabbs: Array[AABB] = []
	var intersecting_adds: Array = []
	var pending_subtract_count := 0

	var preview_nodes: Array = preview.call("_iter_preview_brush_nodes") if preview != null and preview.has_method("_iter_preview_brush_nodes") else []
	if preview_nodes.is_empty():
		for container in [root.get("draft_brushes_node"), root.get("pending_node")]:
			if container is Node:
				preview_nodes.append_array((container as Node).get_children())

	var pending_node = root.get("pending_node")
	for child in preview_nodes:
		if not (child is DraftBrush):
			continue
		var brush := child as DraftBrush
		if not HFBakeSystem.is_structural_brush(brush):
			continue
		if HFSubtractPreview.preview_operation(brush) == CSGShape3D.OPERATION_SUBTRACTION:
			if pending_node is Node and brush.get_parent() == pending_node:
				pending_subtract_count += 1
			sub_aabbs.append(HFSubtractPreview.world_aabb(brush))
			var mi = brush.mesh_instance
			var has_mat := false
			var transparency := 0.0
			var has_overlay := false
			if mi is MeshInstance3D:
				var mesh_inst := mi as MeshInstance3D
				transparency = mesh_inst.transparency
				has_overlay = mesh_inst.material_overlay != null
				if mesh_inst.mesh and mesh_inst.mesh.get_surface_count() > 0:
					has_mat = mesh_inst.get_active_material(0) != null
			sub_brushes.append({
				"name": str(brush.name),
				"brush_id": brush.brush_id,
				"pending": pending_node is Node and brush.get_parent() == pending_node,
				"visible": brush.visible,
				"has_material": has_mat,
				"preview_transparency": snappedf(transparency, 0.01),
				"has_material_overlay": has_overlay,
			})

	if not sub_aabbs.is_empty():
		for child in preview_nodes:
			if not (child is DraftBrush):
				continue
			var brush := child as DraftBrush
			if not HFBakeSystem.is_structural_brush(brush):
				continue
			if HFSubtractPreview.preview_operation(brush) != CSGShape3D.OPERATION_UNION:
				continue
			var add_aabb := HFSubtractPreview.world_aabb(brush)
			var overlaps := false
			for sa in sub_aabbs:
				if HFSubtractPreview.is_valid_aabb(HFSubtractPreview.get_intersection_aabb(add_aabb, sa)):
					overlaps = true
					break
			if overlaps:
				var key := brush.get_instance_id()
				var has_carved := carved_cache.has(key)
				var mi = brush.mesh_instance
				var hidden_by_preview := bool((mi as Node).get_meta(HFSubtractPreview.HIDDEN_BY_PREVIEW_META, false)) if mi is Node else false
				intersecting_adds.append({
					"name": str(brush.name),
					"brush_id": brush.brush_id,
					"has_carved_mesh": has_carved,
					"orig_hidden_by_preview": hidden_by_preview,
				})

	return {
		"present": true,
		"show_subtract_preview": show_prop,
		"preview_enabled": preview_enabled,
		"carved_cache_count": carved_cache.size(),
		"csg_scratch_count": csg_scratch.size(),
		"pending_carve_count": pending_queue.size(),
		"pending_subtract_count": pending_subtract_count,
		"subtract_brushes": sub_brushes,
		"intersecting_additive_brushes": intersecting_adds,
	}


static func _scan_truncation_warnings(plugin: Object, dock: Object) -> Array:
	var warnings: Array = []
	var roots: Array = []
	if dock is Control and is_instance_valid(dock):
		roots.append(dock)
	if plugin != null:
		var bot = plugin.get("_bottom_workspace")
		if bot is Control and is_instance_valid(bot):
			roots.append(bot)
	for r in roots:
		var stack: Array[Node] = [r]
		while not stack.is_empty() and warnings.size() < MAX_TRUNCATION_WARNINGS:
			var n: Node = stack.pop_back()
			if n is Label:
				var lbl := n as Label
				if lbl.is_visible_in_tree() and not lbl.text.is_empty():
					var info := _measure_label(lbl)
					if info["truncated"]:
						info["node"] = str(lbl.name)
						warnings.append(info)
			for child in n.get_children():
				stack.append(child)
	return warnings


static func capture_ui(host, plugin: Object, params: Dictionary) -> Dictionary:
	var target_read := HFMcpProtocol.read_string(params, "target", false, "editor")
	if not target_read["ok"]:
		return target_read
	var target := str(target_read["value"])
	if not (target in VALID_TARGETS):
		return HFMcpProtocol.invalid(
			"target", "target must be one of: %s" % ", ".join(VALID_TARGETS)
		)
	var max_w_read := HFMcpProtocol.read_int(params, "max_width", false, 1920, 64, 2560)
	if not max_w_read["ok"]:
		return max_w_read
	var max_h_read := HFMcpProtocol.read_int(params, "max_height", false, 1080, 64, 1440)
	if not max_h_read["ok"]:
		return max_h_read
	var pad_read := HFMcpProtocol.read_int(params, "padding", false, 6, 0, 64)
	if not pad_read["ok"]:
		return pad_read
	var focus_read := HFMcpProtocol.read_string(params, "focus_module", false, "")
	if not focus_read["ok"]:
		return focus_read
	var console_tab_read := HFMcpProtocol.read_string(params, "console_tab", false, "")
	if not console_tab_read["ok"]:
		return console_tab_read
	var select_read := HFMcpProtocol.read_string(params, "select_node", false, "")
	if not select_read["ok"]:
		return select_read
	var restore_read := HFMcpProtocol.read_bool(params, "restore_after", true)
	if not restore_read["ok"]:
		return restore_read

	if DisplayServer.get_name() == "headless":
		return _unavailable()

	var base_control: Control = host.editor_base_control() if host != null and host.has_method("editor_base_control") else null
	if target == "viewport_3d":
		var vp3d: Viewport = host.viewport_3d() if host != null else null
		if vp3d == null:
			return _unavailable()
	elif base_control == null or not is_instance_valid(base_control) or base_control.get_viewport() == null:
		return _unavailable()

	var snapshot := _snapshot_ui_state(plugin)
	_apply_temporary_ui_state(
		plugin,
		str(focus_read["value"]),
		str(console_tab_read["value"]),
		str(select_read["value"])
	)

	var drawn: bool = await host.frame_drawn()
	drawn = drawn and await host.frame_drawn()
	if not drawn:
		if bool(restore_read["value"]):
			_restore_ui_state(plugin, snapshot)
		return _unavailable()

	var image: Image = null
	var crop_rect := {}
	if target == "viewport_3d":
		var vp3d: Viewport = host.viewport_3d()
		var tex := vp3d.get_texture() if vp3d else null
		image = tex.get_image() if tex else null
	else:
		var root_vp := base_control.get_viewport()
		var tex := root_vp.get_texture() if root_vp else null
		image = tex.get_image() if tex else null
		if image != null and not image.is_empty() and target != "editor":
			var ctrl := _resolve_target_control(plugin, base_control, target)
			if ctrl == null or not is_instance_valid(ctrl) or not ctrl.is_visible_in_tree():
				if bool(restore_read["value"]):
					_restore_ui_state(plugin, snapshot)
				return {
					"ok": false,
					"error": HFMcpProtocol.error_body(
						HFMcpProtocol.E_OPERATION_FAILED,
						"Target UI control '%s' is not visible" % target,
						{"target": target}
					),
				}
			var img_sz := image.get_size()
			var vp_sz := root_vp.get_visible_rect().size
			var scale_x := float(img_sz.x) / maxf(1.0, vp_sz.x)
			var scale_y := float(img_sz.y) / maxf(1.0, vp_sz.y)
			var rect := ctrl.get_global_rect()
			var pad := int(pad_read["value"])
			var x0 := clampi(int(floorf(rect.position.x * scale_x)) - pad, 0, img_sz.x - 1)
			var y0 := clampi(int(floorf(rect.position.y * scale_y)) - pad, 0, img_sz.y - 1)
			var x1 := clampi(int(ceilf(rect.end.x * scale_x)) + pad, x0 + 1, img_sz.x)
			var y1 := clampi(int(ceilf(rect.end.y * scale_y)) + pad, y0 + 1, img_sz.y)
			var region := Rect2i(x0, y0, x1 - x0, y1 - y0)
			crop_rect = {"x": region.position.x, "y": region.position.y, "w": region.size.x, "h": region.size.y}
			image = image.get_region(region)

	if bool(restore_read["value"]):
		_restore_ui_state(plugin, snapshot)

	if image == null or image.is_empty():
		return _unavailable()

	var max_w := int(max_w_read["value"])
	var max_h := int(max_h_read["value"])
	var src_sz := image.get_size()
	var scale := minf(1.0, minf(float(max_w) / float(src_sz.x), float(max_h) / float(src_sz.y)))
	var dst_sz := Vector2i(maxi(1, int(src_sz.x * scale)), maxi(1, int(src_sz.y * scale)))
	if dst_sz != src_sz:
		image.resize(dst_sz.x, dst_sz.y, Image.INTERPOLATE_LANCZOS)

	var png := image.save_png_to_buffer()
	return {
		"ok": true,
		"result": {
			"image": {"mime_type": "image/png", "data": Marshalls.raw_to_base64(png)},
			"width": image.get_width(),
			"height": image.get_height(),
			"target": target,
			"crop_rect": crop_rect,
		},
	}


static func _unavailable() -> Dictionary:
	return {
		"ok": false,
		"error": HFMcpProtocol.error_body(
			HFMcpProtocol.E_SCREENSHOT_UNAVAILABLE,
			"UI screenshot is unavailable in headless mode or without an editor viewport."
		),
	}


static func _resolve_target_control(plugin: Object, base_control: Control, target: String) -> Control:
	if target == "editor":
		return base_control
	if plugin == null:
		return null
	match target:
		"dock":
			return plugin.get("dock") as Control
		"main_workspace":
			return plugin.get("_workspace") as Control
		"bottom_workspace":
			return plugin.get("_bottom_workspace") as Control
		"console":
			return plugin.get("console_panel") as Control
		"objects_props":
			var dock = plugin.get("dock")
			if dock != null and is_instance_valid(dock):
				return dock.get("_objects_props_scroll") as Control
	return null


static func _snapshot_ui_state(plugin: Object) -> Dictionary:
	var snap := {
		"main_active_a": "",
		"main_active_b": "",
		"bottom_active_a": "",
		"bottom_active_b": "",
		"console_tab": -1,
		"selection": [],
	}
	if plugin != null:
		var main_ws = plugin.get("_workspace")
		if main_ws != null and is_instance_valid(main_ws):
			snap["main_active_a"] = str(main_ws.get("_active_a"))
			snap["main_active_b"] = str(main_ws.get("_active_b"))
		var bot_ws = plugin.get("_bottom_workspace")
		if bot_ws != null and is_instance_valid(bot_ws):
			snap["bottom_active_a"] = str(bot_ws.get("_active_a"))
			snap["bottom_active_b"] = str(bot_ws.get("_active_b"))
		var console = plugin.get("console_panel")
		if console != null and is_instance_valid(console):
			var tabs = console.get("_tabs")
			if tabs is TabContainer:
				snap["console_tab"] = (tabs as TabContainer).current_tab
	if Engine.is_editor_hint():
		var sel := EditorInterface.get_selection()
		if sel:
			snap["selection"] = sel.get_selected_nodes()
	return snap


static func _apply_temporary_ui_state(
	plugin: Object, focus_module: String, console_tab: String, select_node: String
) -> void:
	if plugin != null and focus_module != "":
		if plugin.has_method("focus_workspace_module"):
			plugin.call("focus_workspace_module", focus_module)
	if plugin != null and console_tab != "":
		var console = plugin.get("console_panel")
		if console != null and is_instance_valid(console):
			var tabs = console.get("_tabs")
			if tabs is TabContainer:
				var tc := tabs as TabContainer
				for i in tc.get_tab_count():
					var child := tc.get_tab_control(i)
					if child and (str(child.name).to_lower() == console_tab.to_lower() or tc.get_tab_title(i).to_lower() == console_tab.to_lower()):
						tc.current_tab = i
						break
	if select_node != "" and Engine.is_editor_hint():
		var sel := EditorInterface.get_selection()
		if sel:
			var picked: Array[Node] = []
			if select_node == "__clear__":
				sel.clear()
			elif select_node == "__first_logic_prop__":
				var scene_root := EditorInterface.get_edited_scene_root()
				var found := _find_first_logic_prop(scene_root)
				if found:
					sel.clear()
					sel.add_node(found)
					picked.append(found)
			else:
				var scene_root := EditorInterface.get_edited_scene_root()
				if scene_root:
					var found := scene_root.find_child(select_node, true, false)
					if found:
						sel.clear()
						sel.add_node(found)
						picked.append(found)
			if plugin != null:
				var dock = plugin.get("dock")
				if dock != null and is_instance_valid(dock) and dock.has_method("set_selection_nodes"):
					dock.call("set_selection_nodes", picked)


static func _restore_ui_state(plugin: Object, snap: Dictionary) -> void:
	if plugin != null:
		var main_ws = plugin.get("_workspace")
		if main_ws != null and is_instance_valid(main_ws):
			if str(snap.get("main_active_a", "")) != "" and main_ws.has_method("focus_module"):
				main_ws.call("focus_module", str(snap["main_active_a"]))
			if str(snap.get("main_active_b", "")) != "" and main_ws.has_method("focus_module"):
				main_ws.call("focus_module", str(snap["main_active_b"]))
		var bot_ws = plugin.get("_bottom_workspace")
		if bot_ws != null and is_instance_valid(bot_ws):
			if str(snap.get("bottom_active_a", "")) != "" and bot_ws.has_method("focus_module"):
				bot_ws.call("focus_module", str(snap["bottom_active_a"]))
			if str(snap.get("bottom_active_b", "")) != "" and bot_ws.has_method("focus_module"):
				bot_ws.call("focus_module", str(snap["bottom_active_b"]))
		var console = plugin.get("console_panel")
		if console != null and is_instance_valid(console):
			var tabs = console.get("_tabs")
			var old_tab := int(snap.get("console_tab", -1))
			if tabs is TabContainer and old_tab >= 0 and old_tab < (tabs as TabContainer).get_tab_count():
				(tabs as TabContainer).current_tab = old_tab
	if Engine.is_editor_hint():
		var sel := EditorInterface.get_selection()
		if sel:
			var restored: Array[Node] = []
			sel.clear()
			for n in snap.get("selection", []):
				if n is Node and is_instance_valid(n):
					sel.add_node(n)
					restored.append(n)
			if plugin != null:
				var dock = plugin.get("dock")
				if dock != null and is_instance_valid(dock) and dock.has_method("set_selection_nodes"):
					dock.call("set_selection_nodes", restored)


static func _find_first_logic_prop(root_node: Node) -> Node:
	if root_node == null:
		return null
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is StaticBody3D:
			var scr = n.get_script()
			if scr is Script:
				var path := str((scr as Script).resource_path)
				if path.contains("puzzles/") or path.contains("interact_"):
					return n
		for child in n.get_children():
			stack.append(child)
	return null
