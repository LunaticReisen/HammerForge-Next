@tool
extends SceneTree

const HFContextToolbarType = preload("res://addons/hammerforge/ui/hf_context_toolbar.gd")
const HFEditorThemeType = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFVersionType = preload("res://addons/hammerforge/hf_version.gd")

var _passed := 0
var _failed := 0


func _check(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: " + label)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1. Version
	_check(HFVersionType.DEV_BUILD == "p48", "HFVersion.DEV_BUILD == p48")

	# 2. Segmented tray stylebox concentric metrics (22 + 4 + 2 = 28px)
	var tray_sb := HFEditorThemeType.make_hud_segmented_tray_stylebox(null, null)
	_check(tray_sb.corner_radius_top_left == 6, "Tray corner_radius == 6")
	_check(tray_sb.content_margin_top == 2 and tray_sb.content_margin_bottom == 2, "Tray vertical padding == 2px")

	var host := Control.new()
	host.size = Vector2(1280, 720)
	root.add_child(host)
	var tb := HFContextToolbarType.new()
	host.add_child(tb)

	# 3. DRAW_IDLE: 28x28 square icon chip + monochrome HUD icons + 28px buttons
	tb.update_state({"has_root": true, "tool": 0, "is_subtract": false, "draw_on_face": false})
	_check(tb._mode_chip.text == "" and tb._mode_chip.icon != null, "DRAW_IDLE _mode_chip is icon-only")
	_check(tb._mode_chip.custom_minimum_size == Vector2(28, 28), "DRAW_IDLE _mode_chip is 28x28")
	var draw_sec = tb._sections.get(HFContextToolbarType.Context.DRAW_IDLE)
	var op_btn := draw_sec.get_node_or_null("OpToggle") as Button
	var grid_btn := draw_sec.get_node_or_null("GridBtn") as Button
	var dof_btn := draw_sec.get_node_or_null("DrawOnFaceBtn") as Button
	_check(op_btn != null and str(op_btn.get_meta("hf_hud_icon", "")) == "brush_mode", "OpToggle uses monochrome brush_mode icon")
	_check(op_btn != null and is_equal_approx(op_btn.custom_minimum_size.y, 28.0), "OpToggle height is 28px")
	_check(grid_btn != null and str(grid_btn.get_meta("hf_hud_icon", "")) == "snap_grid", "GridBtn uses monochrome snap_grid icon")
	_check(grid_btn != null and is_equal_approx(grid_btn.custom_minimum_size.y, 28.0), "GridBtn height is 28px")
	_check(dof_btn != null and is_equal_approx(dof_btn.custom_minimum_size.y, 28.0), "DrawOnFaceBtn height is 28px")
	tb.update_state({"has_root": true, "tool": 0, "is_subtract": true, "draw_on_face": true})
	_check(str(op_btn.get_meta("hf_hud_icon", "")) == "cut_through", "OpToggle switches to cut_through icon in Cut mode")

	# 4. CUT: 28x28 idle chip, expands on angle, 22px tray buttons, 28x28 icon buttons
	tb.update_state({"has_root": true, "cut_mode": true, "knife_points": 0, "knife_live_angle": -1.0, "knife_keep": 0})
	_check(tb._mode_chip.custom_minimum_size == Vector2(28, 28), "CUT idle _mode_chip is exact 28x28")
	tb.update_knife_live_angle(45.0)
	_check(tb._mode_chip.text == "45°" and is_equal_approx(tb._mode_chip.custom_minimum_size.y, 28.0) and is_equal_approx(tb._mode_chip.custom_minimum_size.x, 0.0), "CUT live angle chip hugs text at 28px height")
	var cut_sec = tb._sections.get(HFContextToolbarType.Context.CUT)
	for i in range(3):
		var kb := cut_sec.find_child("KnifeKeepBtn%d" % i, true, false) as Button
		_check(kb != null and bool(kb.get_meta("hf_in_tray", false)) and is_equal_approx(kb.custom_minimum_size.y, 22.0), "KnifeKeepBtn%d is 22px inside tray" % i)
	var ku := cut_sec.get_node_or_null("KnifeUndoPtBtn") as Button
	var ke := cut_sec.get_node_or_null("CutExitBtn") as Button
	_check(ku != null and ku.custom_minimum_size == Vector2(28, 28), "KnifeUndoPtBtn is 28x28")
	_check(ke != null and ke.custom_minimum_size == Vector2(28, 28), "CutExitBtn is 28x28")

	# 5. BLEND_PAINT: 28x28 chip, 40x22 tray buttons, 28x28 right icons
	tb.update_state({"has_root": true, "blend_paint_mode": true, "blend_paint_channel": 1})
	_check(tb._mode_chip.custom_minimum_size == Vector2(28, 28), "BLEND_PAINT _mode_chip is 28x28")
	var bsec = tb._sections.get(HFContextToolbarType.Context.BLEND_PAINT)
	for i in range(4):
		var bb := bsec.find_child("BlendChBtn%d" % i, true, false) as Button
		_check(bb != null and bool(bb.get_meta("hf_in_tray", false)) and bb.custom_minimum_size == Vector2(40, 22), "BlendChBtn%d is 40x22 in tray" % i)
	for nm in ["BlendWeightsBtn", "BlendResetBtn", "BlendDoneBtn"]:
		var ib := bsec.get_node_or_null(nm) as Button
		_check(ib != null and ib.custom_minimum_size == Vector2(28, 28), nm + " is 28x28")

	# 6. BRUSH_SELECTED: 28px labeled buttons & 28x28 icon buttons
	tb.update_state({"has_root": true, "brush_count": 1, "tool": 1, "grid_snap_size": 0.5, "grid_snap_enabled": true})
	var brsec = tb._sections.get(HFContextToolbarType.Context.BRUSH_SELECTED)
	for nm in ["BoolBtn", "VolumeBtn", "BrushSnapGridBtn"]:
		var b := brsec.get_node_or_null(nm) as Button
		_check(b != null and is_equal_approx(b.custom_minimum_size.y, 28.0), nm + " height is 28px")
	for nm in ["BrushDelBtn", "BrushMoreBtn"]:
		var bi := brsec.get_node_or_null(nm) as Button
		_check(bi != null and bi.custom_minimum_size == Vector2(28, 28), nm + " is 28x28")

	host.free()
	print("PROBE_PATCH48: passed=%d failed=%d" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)
