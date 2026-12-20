@tool
class_name HFViewportToast
extends VBoxContainer
## Bottom-left 3D viewport toast stack styled from Godot's native EditorTheme.

const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")
const HFEditorTheme = preload("res://addons/hammerforge/ui/hf_editor_theme.gd")
const HFAccessibility = preload("res://addons/hammerforge/hf_accessibility.gd")

const MAX_CARDS := 3
const DISPLAY_SECONDS := 2.6

var _base_control: Control = null


func _init() -> void:
	name = "HFViewportToast"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 6)
	alignment = BoxContainer.ALIGNMENT_END


func setup(base_control: Control = null) -> void:
	refresh_theme_colors(base_control)


func refresh_theme_colors(base_control: Control = null) -> void:
	if base_control:
		_base_control = base_control
	for child in get_children():
		if child is PanelContainer and child.has_meta("hf_toast_level"):
			_style_card(child as PanelContainer, int(child.get_meta("hf_toast_level", 0)))


func show_toast(message: String, level: int = 0) -> void:
	if message.is_empty():
		return
	while get_child_count() >= MAX_CARDS:
		var oldest := get_child(0)
		remove_child(oldest)
		oldest.queue_free()

	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.set_meta("hf_toast_level", level)

	var margin := MarginContainer.new()
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	card.add_child(margin)

	var label := Label.new()
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.text = HFTranslationType.shown(message)
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	margin.add_child(label)

	_style_card(card, level)
	add_child(card)
	_schedule_dismiss(card)


func _style_card(card: PanelContainer, level: int) -> void:
	var sb := HFEditorTheme.make_hud_surface_stylebox(_base_control, self, -1, 0.92)
	var font_col := HFEditorTheme.get_editor_color(_base_control, self, "font_color", Color.WHITE)
	var accent_col := font_col
	if level == 1:
		accent_col = HFEditorTheme.get_editor_color(_base_control, self, "warning_color", Color(0.92, 0.55, 0.2))
		sb.border_color = Color(accent_col.r, accent_col.g, accent_col.b, 0.65)
	elif level >= 2:
		accent_col = HFEditorTheme.get_editor_color(_base_control, self, "error_color", Color(0.92, 0.3, 0.3))
		sb.border_color = Color(accent_col.r, accent_col.g, accent_col.b, 0.72)
	sb.border_width_left = 3
	card.add_theme_stylebox_override("panel", sb)

	for lbl in card.find_children("*", "Label", true, false):
		if lbl is Label:
			(lbl as Label).add_theme_color_override("font_color", font_col if level == 0 else accent_col)


func _schedule_dismiss(card: PanelContainer) -> void:
	if not is_inside_tree():
		return
	var tw := card.create_tween()
	tw.tween_interval(DISPLAY_SECONDS)
	if not HFAccessibility.reduce_motion():
		tw.tween_property(card, "modulate:a", 0.0, 0.22)
	tw.tween_callback(func():
		if is_instance_valid(card):
			card.queue_free()
	)
