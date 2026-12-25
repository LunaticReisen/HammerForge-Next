@tool
extends SceneTree
## Headless probe verifying Patch 37 (v0.3.2-p37):
## - Unified calm HUD button template (0px border on active/warn/ok, hover-only danger/close)
## - Responsive density (< 980px compact)
## - Brush bar removed 4 duplicate buttons; Vertex/Edge bar auto-collapses & disables by count
## - Cut bar hides keep-side/cross-brush in Surface mode; uses Both Sides/Front Side/Back Side keys
## - Cut 3D preview geometry helper produces valid cap & discarded red polygons
## - HFKeymap keeps Ctrl+G on group and binds Shift+S without conflict warnings
## - Material browser hides SHD badge on non-blend ShaderMaterial & guards built-in rename
## - zh_CN disambiguated translations intact

const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFContextToolbar = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFShapeIcons = preload("res://addons/hammerforge/ui/hf_shape_icons.gd")
const HFKeymap = preload("res://addons/hammerforge/hf_keymap.gd")
const HFPluginKnifeTool = preload("res://addons/hammerforge/plugin_knife_tool.gd")
const HFMaterialBrowser = preload("res://addons/hammerforge/ui/hf_material_browser.gd")
const HFVersion = preload("res://addons/hammerforge/hf_version.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const DraftBrush = preload("res://addons/hammerforge/brush_instance.gd")
const HFBlendRecipeDrawer = preload("res://addons/hammerforge/ui/hf_blend_recipe_drawer.gd")
const LevelRootType = preload("res://addons/hammerforge/level_root.gd")
const HFBlendMaterialHelperType = preload("res://addons/hammerforge/systems/hf_blend_material_helper.gd")

var _checks := 0
var _failures := 0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_check(HFVersion.DEV_BUILD == "p37", "HFVersion.DEV_BUILD should be p37, got %s" % HFVersion.DEV_BUILD)

	# 0. Disambiguated zh_CN translations
	HFTranslationType.apply_language("zh_CN")
	_check(HFTranslationType.t("Both Sides") == "双方", "Both Sides -> 双方")
	_check(HFTranslationType.t("Front Side") == "正面", "Front Side -> 正面")
	_check(HFTranslationType.t("Back Side") == "背面", "Back Side -> 背面")
	_check(HFTranslationType.t("Back") == "返回", "Navigation Back stays 返回")
	_check(HFTranslationType.t("Erase Topology") == "消除", "Erase Topology -> 消除")

	# 1. HUD button template states
	var dummy_ctrl := Control.new()
	var btn_active := Button.new()
	btn_active.text = "Test"
	HFEditorTheme.style_hud_button(btn_active, dummy_ctrl, dummy_ctrl, "active")
	var act_sb := btn_active.get_theme_stylebox("normal") as StyleBoxFlat
	_check(act_sb != null and act_sb.border_width_left == 0 and act_sb.border_width_top == 0, "active HUD button has 0px border")

	var btn_danger := Button.new()
	HFEditorTheme.style_hud_button(btn_danger, dummy_ctrl, dummy_ctrl, "danger")
	_check(btn_danger.get_theme_stylebox("normal") is StyleBoxEmpty, "danger HUD button is calm/transparent at rest")

	var btn_close := Button.new()
	HFEditorTheme.style_hud_button(btn_close, dummy_ctrl, dummy_ctrl, "close")
	_check(btn_close.get_theme_stylebox("normal") is StyleBoxEmpty, "close HUD button is calm/transparent at rest")

	var tray_sb := HFEditorTheme.make_hud_segmented_tray_stylebox(dummy_ctrl, dummy_ctrl)
	_check(tray_sb != null and tray_sb.corner_radius_top_left == 5, "segmented tray stylebox valid")

	# 2. Procedural monochrome HUD icons
	for k in ["merge", "dissolve", "split", "connect", "loop_cut", "bevel", "snap_grid", "keep_both", "keep_front", "keep_back", "trash", "close_x", "pencil"]:
		_check(HFShapeIcons.get_hud_icon(k) != null, "HUD icon exists: %s" % k)

	# 3. Context toolbar sections & responsive density
	var tb := HFContextToolbar.new()
	tb.update_state({"has_root": true, "brush_count": 1, "grid_snap_size": 0.5, "grid_snap_enabled": true})
	var bsec = tb._sections.get(HFContextToolbar.Context.BRUSH_SELECTED)
	_check(bsec != null and bsec.get_node_or_null("BrushSnapGridBtn") != null, "Brush bar has SnapGridBtn")
	var brush_texts: Array[String] = []
	for ch in bsec.get_children():
		if ch is Button:
			brush_texts.append((ch as Button).text)
	for removed in ["Extrude", "Loop Cut", "Cut / Knife", "Dup"]:
		_check(not brush_texts.has(removed), "Brush bar removed redundant button: %s" % removed)

	# Responsive compact density < 980px
	tb.set_viewport_width(1280.0)
	_check(not tb.is_compact_density(), "1280px uses wide density")
	tb.set_viewport_width(820.0)
	_check(tb.is_compact_density(), "820px switches to compact density")

	# Cut bar hides keep-side & cross-brush in Surface mode and uses disambiguated keep labels
	tb.update_state({"has_root": true, "cut_mode": true, "knife_through": true, "knife_keep": 1, "knife_angle_snap": 15, "knife_cross_brush": false, "knife_points": 2})
	var csec = tb._sections.get(HFContextToolbar.Context.CUT)
	var keep_box := csec.get_node_or_null("KnifeKeepBox") as Control
	_check(keep_box != null and keep_box.visible, "KnifeKeepBox visible in Through mode")
	var kb2 := keep_box.find_child("KnifeKeepBtn2", true, false) as Button if keep_box else null
	_check(kb2 != null and str(kb2.get_meta("hf_full_text", "")) == "背面", "KnifeKeepBtn2 uses 背面 (not 返回)")
	_check((csec.get_node_or_null("KnifeCrossBrushBtn") as Control).visible, "CrossBrush visible in Through mode")
	tb.update_state({"has_root": true, "cut_mode": true, "knife_through": false, "knife_keep": 1, "knife_angle_snap": 15, "knife_cross_brush": false, "knife_points": 2})
	_check(not (csec.get_node_or_null("KnifeKeepBox") as Control).visible, "KnifeKeepBox hidden in Surface mode")
	_check(not (csec.get_node_or_null("KnifeCrossBrushBtn") as Control).visible, "CrossBrush hidden in Surface mode")

	# Vertex / Edge bar auto-collapse + count-based grey-out
	tb.update_state({"has_root": true, "vertex_mode": true, "vertex_sub_mode": 0, "vertex_sel_count": 1, "edge_sel_count": 0})
	var vsec = tb._sections.get(HFContextToolbar.Context.VERTEX_EDIT)
	_check((vsec.get_node_or_null("VtxMergeBtn") as Control).visible, "Merge visible in Vertex submode")
	_check((vsec.get_node_or_null("VtxMergeBtn") as Button).disabled, "Merge disabled when vertex_sel_count < 2")
	_check(not (vsec.get_node_or_null("VtxSplitBtn") as Control).visible, "Split hidden in Vertex submode")
	_check(not (vsec.get_node_or_null("VtxLoopCutBtn") as Control).visible, "Loop Cut hidden in Vertex submode")

	tb.update_state({"has_root": true, "vertex_mode": true, "vertex_sub_mode": 1, "vertex_sel_count": 0, "edge_sel_count": 0})
	_check(not (vsec.get_node_or_null("VtxMergeBtn") as Control).visible, "Merge hidden in Edge submode")
	_check(not (vsec.get_node_or_null("VtxConnectBtn") as Control).visible, "Connect hidden in Edge submode")
	_check((vsec.get_node_or_null("VtxSplitBtn") as Control).visible, "Split visible in Edge submode")
	_check((vsec.get_node_or_null("VtxSplitBtn") as Button).disabled, "Split disabled when edge_sel_count < 1")
	_check((vsec.get_node_or_null("VtxLoopCutBtn") as Control).visible, "Loop Cut visible in Edge submode")

	# 4. Keymap invariants: Ctrl+G stays group, Shift+S has zero conflicts
	var km := HFKeymap.load_or_default("")
	_check(km.get_display_string("group") == "Ctrl+G", "Ctrl+G remains bound to group")
	_check(km.get_display_string("snap_to_grid") == "Shift+S", "Shift+S bound to snap_to_grid")
	_check(km.conflicts_for("snap_to_grid").is_empty(), "snap_to_grid Shift+S has zero conflicts: %s" % [km.conflicts_for("snap_to_grid")])
	_check(km.conflicts_for("vertex_snap_to_grid").is_empty(), "vertex_snap_to_grid Shift+S has zero conflicts: %s" % [km.conflicts_for("vertex_snap_to_grid")])

	# 5. Cut 3D preview geometry helper (cap + discarded red half)
	var lr := LevelRootType.new()
	get_root().add_child(lr)
	if lr.material_manager == null or lr.draft_brushes_node == null:
		lr._ready()
	var b := DraftBrush.new()
	b.size = Vector3(2, 2, 2)
	b.shape = DraftBrush.BrushShape.BOX
	lr.draft_brushes_node.add_child(b)
	b.rebuild_preview()
	var geo_front := HFPluginKnifeTool.compute_preview_geometry(b.get_faces(), Plane(Vector3.RIGHT, 0.0), HFPluginKnifeTool.KEEP_FRONT)
	_check((geo_front["cap_polys"] as Array).size() >= 1, "Through preview generates cyan cap polygon")
	_check((geo_front["discarded_polys"] as Array).size() >= 1, "Keep Front generates discarded red polygons")
	var geo_both := HFPluginKnifeTool.compute_preview_geometry(b.get_faces(), Plane(Vector3.RIGHT, 0.0), HFPluginKnifeTool.KEEP_BOTH)
	_check((geo_both["discarded_polys"] as Array).is_empty(), "Keep Both generates no discarded red polygons")

	# 6. Material browser guards built-in read-only material rename & hides SHD badge (keeps BLEND)
	var builtin_mat := StandardMaterial3D.new()
	builtin_mat.resource_path = "res://addons/hammerforge/materials/prototype.tres"
	_check(not HFMaterialBrowser.is_writable_material(builtin_mat), "Built-in prototype material marked read-only")
	var empty_mat := StandardMaterial3D.new()
	_check(not HFMaterialBrowser.is_writable_material(empty_mat), "Unsaved empty-path material marked read-only")

	var plain_shd := Shader.new()
	plain_shd.code = "shader_type spatial; void fragment() { ALBEDO = vec3(0.4, 0.6, 0.8); }"
	var m_plain_shd := ShaderMaterial.new()
	m_plain_shd.resource_name = "plain_shader"
	m_plain_shd.shader = plain_shd
	var m_blend := HFBlendMaterialHelperType.create_blend_material()
	lr.material_manager.add_material(m_plain_shd)
	lr.material_manager.add_material(m_blend)

	var mb := HFMaterialBrowser.new()
	get_root().add_child(mb)
	mb.set_material_manager(lr.material_manager)
	await process_frame
	mb.rebuild()
	await process_frame
	var type_badges := mb.find_children("TypeBadge", "Label", true, false)
	var blend_badges := mb.find_children("BlendBadge", "Label", true, false)
	_check(type_badges.is_empty(), "Non-blend ShaderMaterial shows NO SHD TypeBadge")
	_check(not blend_badges.is_empty(), "Blend material still shows BlendBadge")

	# 7. Blend drawer has ScrollContainer and 36px slots
	var drawer := HFBlendRecipeDrawer.new()
	_check(drawer.find_child("BlendBodyScroll", true, false) is ScrollContainer, "Blend drawer wraps body in ScrollContainer")
	_check(drawer._slot_panels[0].custom_minimum_size.y <= 36.0, "Blend slot height compacted to <= 36px")

	# Cleanup
	mb.queue_free()
	lr.queue_free()
	tb.free()
	btn_active.free()
	btn_danger.free()
	btn_close.free()
	dummy_ctrl.free()
	drawer.free()
	await process_frame

	if _failures > 0:
		printerr("probe_patch37_ui_cut_snap: %d of %d check(s) FAILED" % [_failures, _checks])
		quit(1)
		return
	print("probe_patch37_ui_cut_snap: %d checks PASSED" % _checks)
	quit(0)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
		printerr("FAIL: " + what)
