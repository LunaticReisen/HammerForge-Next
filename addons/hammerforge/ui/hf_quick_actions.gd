@tool
extends HBoxContainer
## 3D 视口顶部 hotbar 上的模式组：绘制 / 选择 / 画笔（只有图标）+ 实心/切割。
##
## 2026-12-10 用户口径：只要图标、不要文字；高度和图标尺寸向 hotbar 看齐、
## 不要额外背景；当前模式用编辑器主题的 accent 色点亮；dock 顶部那三个同名
## 按钮保持可见，两边状态双向回灌。
##
## 点击走 HFPluginToolModes.switch_to_tool() / toggle_paint_mode()，和 dock 按钮、
## 快捷键是同一个入口（含 prepare_transition 收手势）。

const HFPluginToolModesType = preload("res://addons/hammerforge/plugin_tool_modes.gd")
const HFEditorThemeType = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const SHAPE_BOX_ICON: Texture2D = preload("res://addons/hammerforge/icons/shapes/shape_box.svg")

## 视口 hotbar 上的模式组：图标比编辑器自带的 16px 大一档（20px），按钮 26px。
const BUTTON_SIDE := 26
const ICON_SIDE := 20

var _plugin: Object
var _draw: Button = null
var _select: Button = null
var _paint: Button = null
var _solid: Button = null
var _syncing := false
var _accent := Color(0.47, 0.68, 1.0)
## 未选中的图标是纯白（0.78 的白在深色工具条上偏灰，用户看不清）；选中的用
## 编辑器自己的 accent 色，和 Godot 那边的高亮一致。
var _plain := Color(1.0, 1.0, 1.0, 1.0)


## Called before the control joins the tree, so it only remembers the plugin;
## buttons and icons are built in _ready(), where a theme is available.
func setup(plugin: Object) -> void:
	_plugin = plugin
	name = "HFQuickActions"
	add_theme_constant_override("separation", 2)


func _ready() -> void:
	# 这条控件挂在编辑器 3D 视口的工具行里，默认拿不到 EditorIcons；
	# HUD 在 plugin.gd 里也是手动补主题，这里同样补一次，否则查图标全是 null。
	if Engine.is_editor_hint():
		var base := EditorInterface.get_base_control()
		if base != null and base.theme != null:
			theme = base.theme
		# 用编辑器主题里的 accent 色（Godot 自己那档浅蓝），和「用户高亮」同一色，
		# 不再用写死的深蓝。
		if base != null and base.has_theme_color("accent_color", "Editor"):
			_accent = base.get_theme_color("accent_color", "Editor")
	_accent = HFEditorThemeType.get_editor_color(self, self, "accent_color", _accent)
	_build()
	call_deferred("_wire_dock")


func _build() -> void:
	_draw = _mode_button(["Edit", "ToolEdit"], "Draw", "D")
	_select = _mode_button(["ToolSelect", "Select"], "Select", "S")
	_paint = _mode_button(["Paint", "Brush", "ToolPaint"], "Paint mode", "P")
	var group := ButtonGroup.new()
	group.allow_unpress = false
	for button in [_draw, _select]:
		button.button_group = group
	_draw.button_pressed = true
	_draw.pressed.connect(_on_draw_pressed)
	_select.pressed.connect(_on_select_pressed)
	_paint.pressed.connect(_on_paint_pressed)
	# 实心/切割：dock 里是「Solid / Cut」两个文字按钮，这里合成一个图标开关。
	_solid = _mode_button([], "Solid brush / Cut brush (toggle)", "◼")
	_solid.toggle_mode = false
	# 用编辑器自带的白色线框盒子；开（切割）= accent 浅蓝，关（实心）= 白。
	var box_icon := HFEditorThemeType.find_editor_icon(
		self, self, ["BoxShape3D", "BoxMesh", "MeshInstance3D", "CSGBox3D"]
	)
	_solid.icon = box_icon if box_icon != null else SHAPE_BOX_ICON
	_solid.pressed.connect(_on_solid_pressed)
	for button in [_draw, _select, _paint]:
		button.toggled.connect(_on_button_toggled)
	_paint_state()


func _mode_button(icon_names: Array, tip: String, fallback_text: String) -> Button:
	var button := Button.new()
	button.flat = true
	button.focus_mode = Control.FOCUS_NONE
	button.tooltip_text = tip
	button.toggle_mode = true
	button.custom_minimum_size = Vector2(BUTTON_SIDE, BUTTON_SIDE)
	# Godot 4.7 的 Button 没有 icon_max_width 属性（设了会直接报错），
	# 16px 上限得走主题常量。
	button.add_theme_constant_override("icon_max_width", ICON_SIDE)
	if not icon_names.is_empty():
		var icon := HFEditorThemeType.find_editor_icon(self, self, icon_names)
		if icon:
			button.icon = icon
	# 图标名拿不到时退回极短字形，避免整条按钮变成隐形的空按钮。
	if button.icon == null:
		button.text = fallback_text
	add_child(button)
	return button


func _on_button_toggled(_pressed: bool) -> void:
	# 用户先点的那一下已经翻过状态，这里只负责把颜色点亮/熄灭；
	# 真正的工具切换由 pressed 信号驱动。
	_paint_state()


func _paint_state() -> void:
	for button in [_draw, _select, _paint]:
		if button:
			button.modulate = _accent if button.button_pressed else _plain
	if _solid == null:
		return
	var cut := false
	var dock = _plugin.get("dock") if _plugin else null
	if dock and dock.mode_subtract:
		cut = bool(dock.mode_subtract.button_pressed)
	# 实心/切割：同一个方框图标，开（切割）= accent 浅蓝，关（实心）= 白。
	var tint: Color = _accent if cut else _plain
	_solid.modulate = tint


func _wire_dock() -> void:
	var dock = _dock()
	var tries := 0
	while dock == null and tries < 120:
		await get_tree().process_frame
		tries += 1
		dock = _dock()
	if dock == null:
		print("[HF] quick actions: dock never appeared, strip stays text-only")
		return
	for src in [dock.tool_draw, dock.tool_select, dock.paint_mode, dock.mode_add, dock.mode_subtract]:
		if src and not src.toggled.is_connected(_on_dock_toggled):
			src.toggled.connect(_on_dock_toggled)
	# dock 的图标是它自己 ready 之后才补的，这里等它补完直接拷过来，
	# 不再按图标名自己查（查不到就是一条空白）。
	tries = 0
	while tries < 120 and not _dock_icons_ready(dock):
		await get_tree().process_frame
		tries += 1
	_copy_dock_icons(dock)
	_sync_from_dock()
	print(
		"[HF] quick actions: children=", get_child_count(),
		" draw_icon=", _draw.icon != null,
		" select_icon=", _select.icon != null,
		" paint_icon=", _paint.icon != null,
		" dock_icons=", _dock_icons_ready(dock)
	)


func _dock() -> Object:
	if _plugin == null:
		return null
	return _plugin.get("dock")


func _dock_icons_ready(dock: Object) -> bool:
	if dock == null:
		return false
	var seen := 0
	for button in [dock.tool_draw, dock.tool_select, dock.paint_mode]:
		if button == null:
			continue
		seen += 1
		if button.icon == null:
			return false
	return seen > 0


func _copy_dock_icons(dock: Object) -> void:
	var pairs := [
		[_draw, dock.tool_draw],
		[_select, dock.tool_select],
		[_paint, dock.paint_mode],
	]
	for pair in pairs:
		var ours: Button = pair[0]
		var theirs: Button = pair[1]
		if ours == null or theirs == null or theirs.icon == null:
			continue
		ours.icon = theirs.icon
		ours.text = ""
		ours.icon_max_width = ICON_SIDE


func _on_dock_toggled(_pressed: bool) -> void:
	_sync_from_dock()


func _sync_from_dock() -> void:
	if _syncing or _plugin == null:
		return
	var dock = _plugin.get("dock")
	if dock == null:
		return
	_syncing = true
	if dock.tool_draw:
		_draw.set_pressed_no_signal(bool(dock.tool_draw.button_pressed))
	if dock.tool_select:
		_select.set_pressed_no_signal(bool(dock.tool_select.button_pressed))
	if dock.paint_mode:
		_paint.set_pressed_no_signal(bool(dock.paint_mode.button_pressed))
	_syncing = false
	_paint_state()


func _on_draw_pressed() -> void:
	var dock = _plugin.get("dock") if _plugin else null
	if (
		_plugin == null
		or (
			dock
			and dock.get_tool() == 0
			and not dock.is_face_select_mode_enabled()
			and not bool(_plugin.get("_vertex_mode"))
		)
	):
		return
	HFPluginToolModesType.switch_to_tool(_plugin, 0)


func _on_select_pressed() -> void:
	var dock = _plugin.get("dock") if _plugin else null
	if (
		_plugin == null
		or (
			dock
			and dock.get_tool() == 1
			and not dock.is_face_select_mode_enabled()
			and not bool(_plugin.get("_vertex_mode"))
		)
	):
		return
	HFPluginToolModesType.switch_to_tool(_plugin, 1)


func _on_paint_pressed() -> void:
	if _plugin == null:
		return
	var dock = _plugin.get("dock")
	if dock and dock.paint_mode and dock.paint_mode.button_pressed == _paint.button_pressed:
		return
	HFPluginToolModesType.toggle_paint_mode(_plugin)


func _on_solid_pressed() -> void:
	if _plugin:
		_plugin.call("_on_context_toggle_operation")
		_paint_state()
